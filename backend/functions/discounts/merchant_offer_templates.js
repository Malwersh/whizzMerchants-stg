'use strict';

const { GetCommand, QueryCommand } = require('@aws-sdk/lib-dynamodb');

const { S3Client, GetObjectCommand } = require('@aws-sdk/client-s3');
const { getSignedUrl } = require('@aws-sdk/s3-request-presigner');

const coverSuffix = /^[0-9a-f-]{36}\.jpg$/;
let s3;
async function publishedCoverUrl(bucket, templateId, key) {
  const prefix = 'offer-template-covers/' + templateId + '/';
  if (!bucket || typeof key !== 'string' || !key.startsWith(prefix) ||
      !coverSuffix.test(key.slice(prefix.length))) return undefined;
  try {
    s3 ??= new S3Client({});
    return await getSignedUrl(s3, new GetObjectCommand({ Bucket: bucket, Key: key }), { expiresIn: 3600 });
  } catch {
    return undefined;
  }
}

const partition = 'OFFER_TEMPLATE_CATALOG';
const idPattern = /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$/;
const goals = new Set(['acquisition', 'sales', 'delivery']);
const templateKey = id => ({ pk: partition, sk: 'TEMPLATE#' + id });
const versionKey = (id, version) => ({ pk: 'OFFER_TEMPLATE#' + id, sk: 'VERSION#' + version });
const fail = (message, status = 400) => { throw Object.assign(new Error(message), { status }); };
const validId = value => typeof value === 'string' && idPattern.test(value);
const text = (value, max) => typeof value === 'string' && value.trim().length > 0 && value.length <= max;
const integerIn = (value, [min, max]) => Number.isSafeInteger(value) && value >= min && value <= max;

function isAvailable(definition, env) {
  const advancedEnvironment = env.ENVIRONMENT === 'staging' ||
    (env.ENVIRONMENT === 'production' && env.OFFERS_PRODUCTION_ADVANCED_ENABLED === 'true');
  const privateCodesEnabled = advancedEnvironment && env.OFFERS_PRIVATE_CODES_ENABLED === 'true';
  const advancedEnabled = privateCodesEnabled && env.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED === 'true';
  if (definition.fields?.privateCodeRequired?.default === true && !privateCodesEnabled) return false;
  switch (definition.benefitKind) {
    case 'percentage':
    case 'fixed':
      return true;
    case 'cappedUnit':
      return advancedEnvironment && env.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED === 'true';
    case 'buyGet':
      return advancedEnabled && env.OFFERS_BUY_GET_ENABLED === 'true';
    case 'gift':
      return advancedEnabled && env.OFFERS_MERCHANT_GIFT_ENABLED === 'true';
    case 'mealBundle':
      return advancedEnabled && env.OFFERS_MEAL_BUNDLE_ENABLED === 'true';
    default:
      return false;
  }
}

// Branch membership and catalog capabilities come from the merchant service.
// Never accept either from the client's request body.
async function merchantRead(db, actor, query, env, { includeCover = true } = {}) {
  if (env.OFFERS_TEMPLATE_CATALOG_ENABLED !== 'true') fail('TEMPLATE_CATALOG_DISABLED', 404);
  if (!env.OFFER_TEMPLATE_CATALOG_TABLE) {
    fail('TEMPLATE_CATALOG_UNCONFIGURED', 503);
  }
  const { businessId = actor?.businessId, templateId, after, goalId, search } = query;
  const version = typeof query.version === 'string' && /^[1-9][0-9]*$/.test(query.version)
    ? Number(query.version) : query.version;
  if (!text(businessId, 150) || (templateId !== undefined && !validId(templateId)) ||
      (version !== undefined && (!templateId || !integerIn(version, [1, Number.MAX_SAFE_INTEGER]))) ||
      (after !== undefined && (!validId(after) || templateId)) ||
      (goalId !== undefined && !goals.has(goalId)) ||
      (search !== undefined && (typeof search !== 'string' || search.length > 150))) {
    fail('TEMPLATE_REQUEST_INVALID');
  }
  // The legacy owner-only wrapper has already verified ownership and omits ownerId.
  if (!actor?.sub || actor.businessId !== businessId || (actor.ownerId && actor.sub !== actor.ownerId) ||
      actor.deviceGuards || actor.administrationGuards) fail('PERMISSION_REQUIRED', 403);

  const get = async Key => (await db.send(new GetCommand({
    TableName: env.OFFER_TEMPLATE_CATALOG_TABLE, Key, ConsistentRead: true,
  }))).Item;
  async function project(item) {
    if (item?.state !== 'published' || !item.publishedVersion) return null;
    const published = await get(versionKey(item.templateId, item.publishedVersion));
    if (!published) fail('TEMPLATE_VERSION_UNAVAILABLE', 503);
    const definition = published.definition;
    if (definition?.schemaVersion !== 1 || !isAvailable(definition, env)) return null;
    const { title, description, goalId, benefitKind, schemaVersion } = definition;
    const coverUrl = includeCover
      ? await publishedCoverUrl(env.OFFER_TEMPLATE_COVER_BUCKET, item.templateId, definition.coverKey)
      : undefined;
    return { summary: { templateId: item.templateId, version: item.publishedVersion,
      title, description, goalId, benefitKind, schemaVersion, available: true, ...(coverUrl ? { coverUrl } : {}) }, fields: definition.fields };
  }
  if (templateId) {
    const entry = await project(await get(templateKey(templateId)));
    if (!entry) fail('TEMPLATE_NOT_FOUND', 404);
    if (version !== undefined && version !== entry.summary.version) fail('TEMPLATE_VERSION_CHANGED', 409);
    const defaults = {};
    const requiredSelections = [];
    for (const [field, policy] of Object.entries(entry.fields)) {
      if (policy.mode === 'requiredSelection') requiredSelections.push(field);
      else defaults[field] = policy.default;
    }
    return {
      template: { ...entry.summary, fields: entry.fields },
      editor: { businessId, defaults, requiredSelections },
    };
  }
  const result = await db.send(new QueryCommand({
    TableName: env.OFFER_TEMPLATE_CATALOG_TABLE, ConsistentRead: true,
    KeyConditionExpression: 'pk = :pk AND begins_with(sk, :prefix)',
    ExpressionAttributeValues: { ':pk': partition, ':prefix': 'TEMPLATE#' },
    Limit: 30, ...(after ? { ExclusiveStartKey: templateKey(after) } : {}),
  }));
  const needle = search?.trim().toLowerCase();
  const entries = await Promise.all((result.Items || []).map(project));
  const templates = entries.map(entry => entry?.summary).filter(template =>
    template && (!goalId || template.goalId === goalId) &&
    (!needle || [template.title, template.templateId].some(value => value.toLowerCase().includes(needle))));
  return { templates, next: result.LastEvaluatedKey?.sk.slice('TEMPLATE#'.length) ?? null };
}


function parseTemplateRef(ref) {
  if (ref === undefined) return undefined;
  if (!ref || typeof ref !== 'object' || Array.isArray(ref) ||
      Object.keys(ref).sort().join(',') !== 'schemaVersion,templateId,version' ||
      ref.schemaVersion !== 1 || !validId(ref.templateId) ||
      !integerIn(ref.version, [1, Number.MAX_SAFE_INTEGER])) fail('TEMPLATE_REQUEST_INVALID');
  return { schemaVersion: 1, templateId: ref.templateId, version: ref.version };
}

async function verifyTemplateWrite(db, actor, ref, terms, env, { draft = false } = {}) {
  const { template } = await merchantRead(db, actor, ref, env, { includeCover: false });
  const { buyGet, gift, mealBundle } = terms;
  const kind = buyGet ? 'buyGet' : gift ? 'gift' : mealBundle ? 'mealBundle' :
    (draft ? terms.cappedUnitLimit !== undefined : terms.unitDiscount != null) ? 'cappedUnit' :
    ({ percentage: 'percentage', fixedAmount: 'fixed' })[terms.type];
  if (template.benefitKind !== kind) fail('TEMPLATE_BENEFIT_MISMATCH');

  const schedule = terms.weeklySchedule || [];
  const scope = draft ? terms.scope : terms.applicability;
  if (kind === 'cappedUnit' &&
      (terms.type !== 'fixedAmount' || scope !== 'specificItems' ||
       !(draft ? terms.perItem : terms.calculationMode === 'perItem'))) {
    fail('TEMPLATE_BENEFIT_MISMATCH');
  }
  const number = value => value == null || value === '' ? undefined : Number(value);
  const values = {
    value: number(terms.value),
    minimumOrder: gift?.minimumPaidIqd ?? number(draft ? terms.minimum : terms.minimum_order_amount) ?? 0,
    discountCap: number(draft ? terms.cap : terms.maxDiscountAmount),
    customerUses: number(draft ? terms.customerLimit : terms.perCustomerLimit),
    repetitions: buyGet?.maxGroups ?? number(draft ? terms.cappedUnitLimit : terms.unitDiscount?.maxUnits),
    buyQuantity: buyGet?.buyQuantity,
    freeQuantity: buyGet?.freeQuantity,
    bundlePrice: mealBundle?.priceIqd,
    audience: (draft ? terms.firstOrderAtOrganization : terms.firstOrderOnly &&
      terms.firstOrderScope === 'organization') ? 'firstOrder' : terms.merchantAudience ?? 'all',
    privateCodeRequired: Boolean(terms.privateCode),
    days: [...new Set(schedule.map(window => window.day))].sort(),
    items: scope === 'specificItems' ? (draft ? terms.items : terms.applicable_item_ids) : [],
    categories: scope === 'specificCategories' ? (draft ? terms.categories : terms.applicable_category_ids) : [],
    giftItem: gift?.productId ? [gift.productId] : [],
    bundleItems: mealBundle?.components ?? [],
  };
  if (kind === 'percentage' || kind === 'fixed') {
    if ((draft ? terms.perItem : terms.calculationMode === 'perItem') ||
        (!draft && terms.conditional_rule != null)) fail('TEMPLATE_BENEFIT_MISMATCH');
  }
  for (const [field, policy] of Object.entries(template.fields)) {
    const windowField = field === 'startMinute' || field === 'endMinute';
    if (!windowField && !Object.hasOwn(values, field)) fail('TEMPLATE_FIELD_INVALID');
    const inputs = windowField ? schedule.map(window => window[field]) : [values[field]];
    const valid = value => {
      switch (policy.mode) {
        case 'fixed':
          return field === 'days'
            ? JSON.stringify(value) === JSON.stringify([...policy.default].sort())
            : value === policy.default;
        case 'bounded': return integerIn(value, [policy.min, policy.max]);
        case 'editable': return true;
        case 'requiredSelection': return draft || (Array.isArray(value) && value.length > 0);
        default: return false;
      }
    };
    if ((!draft && windowField && inputs.length === 0) ||
        !inputs.every(value => valid(value) ||
          (draft && policy.mode === 'bounded' && value === undefined))) {
      fail('TEMPLATE_FIELD_INVALID');
    }
  }
  const { available, ...snapshot } = template;
  return {
    snapshot,
    condition: { ConditionCheck: {
      TableName: env.OFFER_TEMPLATE_CATALOG_TABLE,
      Key: templateKey(ref.templateId),
      ConditionExpression: '#state = :published AND publishedVersion = :version',
      ExpressionAttributeNames: { '#state': 'state' },
      ExpressionAttributeValues: { ':published': 'published', ':version': ref.version },
    }},
  };
}

module.exports = { merchantRead, parseTemplateRef, verifyTemplateWrite };
