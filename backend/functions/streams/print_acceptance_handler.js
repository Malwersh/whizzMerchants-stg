'use strict';

const { createHash } = require('node:crypto');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, GetCommand, TransactWriteCommand } = require('@aws-sdk/lib-dynamodb');
const { unmarshall } = require('@aws-sdk/util-dynamodb');

const printerTypes = ['kitchen', 'customer'];
const acceptedForPrinting = new Set([
  'confirmed', 'accepted', 'preparing', 'in_kitchen', 'ready',
  'ready_for_pickup', 'assigned', 'heading_to_store', 'arrived_at_store',
]);
const scopeFields = ['businessId', 'storeId', 'merchantId'];
const branchIdOf = order => scopeFields.map(field => order[field]).find(Boolean);
const scheduled = order => order.scheduled === true ||
  Boolean(order.scheduledAt || order.scheduledDate_gsi || order.scheduledTime || order.scheduledSlotId);
const hash = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');

function create({
  db,
  orders = 'WizzOrders',
  platform = 'staging-MerchantPlatform',
  businesses = 'WhizzMerchants_Businesses',
  lifecycle = 'staging-AccountDeletion',
  decode = unmarshall,
  now = Date.now,
  scheduledPreparationEnabled = false,
}) {
  const get = async (table, key) =>
    (await db.send(new GetCommand({ TableName: table, Key: key, ConsistentRead: true }))).Item;

  async function processAccepted(before, after) {
    const scheduledOrder = scheduled(before) || scheduled(after);
    const preparationRelease = scheduledPreparationEnabled && scheduledOrder &&
      scheduled(before) && scheduled(after) &&
      ['confirmed', 'accepted'].includes(before.status) &&
      ['preparing', 'in_kitchen'].includes(after.status) &&
      before.inKitchenAt !== after.inKitchenAt;
    const immediateAcceptance = !scheduledOrder &&
      before.status === 'pending' && after.status === 'confirmed';
    if (!preparationRelease && !immediateAcceptance) return;
    const branchId = branchIdOf(after);
    const orderId = after.PK?.startsWith('ORDER#') ? after.PK.slice(6) : null;
    const acceptedAt = Date.parse(after.confirmedAt);
    const triggerAt = preparationRelease ? Date.parse(after.inKitchenAt) : acceptedAt;
    if (!branchId || branchId !== branchIdOf(before) || !orderId || after.SK !== 'META' ||
        before.PK !== after.PK || before.SK !== after.SK || !Number.isFinite(acceptedAt) ||
        !Number.isFinite(triggerAt) || triggerAt < acceptedAt ||
        (preparationRelease && before.confirmedAt !== after.confirmedAt)) return;

    const pk = 'BRANCH#' + branchId;
    const policyKey = { pk, sk: 'PRINT_POLICY' };
    const policy = await get(platform, policyKey);
    if (!policy?.automatic || policy.printCutover?.mode !== 'CENTRAL' || !policy.deviceId || !policy.ownerId ||
        !Number.isFinite(Date.parse(policy.automationActivatedAt)) ||
        triggerAt < Date.parse(policy.automationActivatedAt)) return;

    const orderKey = { PK: after.PK, SK: after.SK };
    const [branch, order] = await Promise.all([
      get(businesses, { businessId: branchId }),
      get(orders, orderKey),
    ]);
    if (!branch || branch.ownerId !== policy.ownerId || branch.cognitoUserId !== branch.ownerId ||
        branch.deletionRequestId || String(branch.status).toLowerCase() !== 'approved' ||
        !order || branchIdOf(order) !== branchId || order.confirmedAt !== after.confirmedAt ||
        !acceptedForPrinting.has(order.status) || scheduled(order) !== scheduledOrder ||
        (preparationRelease && order.inKitchenAt !== after.inKitchenAt)) return;
    const lifecycleKeys = [
      { pk: 'BUSINESS_LIFECYCLE#MERCHANT#' + branchId, sk: 'META' },
      { pk: 'ACCOUNT_LIFECYCLE#MERCHANT#' + branch.ownerId, sk: 'META' },
    ];
    if ((await Promise.all(lifecycleKeys.map(key => get(lifecycle, key)))).some(Boolean)) return;

    const targets = printerTypes.filter(type => policy.targets?.[type] && policy.receipts?.[type] > 0);
    if (!targets.length) return;
    const marker = { pk, sk: 'PRINT_AUTO#' + hash([branch.ownerId, orderId, after.confirmedAt]) };
    if (await get(platform, marker)) return;

    const actor = after.merchantResponseActor;
    const requestedAt = Math.floor(now() / 1000);
    const jobs = targets.map(type => {
      const printerId = policy.targets[type];
      const jobId = hash([marker.sk, type, printerId]);
      return {
        pk, sk: 'PRINT_JOB#' + jobId, jobId, businessId: branchId,
        ownerId: branch.ownerId, orderId, receiptType: type,
        ...(typeof order.orderNumber==='string'?{orderNumber:order.orderNumber}:{}),
        printerId, requestedPrinterId: printerId, copies: policy.receipts[type],
        operation: 'AUTOMATIC', status: 'QUEUED', version: 1,
        requestedAt, acceptedAt: after.confirmedAt, requestedBy: 'SYSTEM',
        ...(preparationRelease ? { preparationReleasedAt: after.inKitchenAt } : {}),
        ...(typeof actor?.subjectId === 'string' && actor.kind === 'MERCHANT'
          ? { acceptedBy: actor.subjectId } : {}),
      };
    });
    const put = Item => ({ Put: { TableName: platform, Item, ConditionExpression: 'attribute_not_exists(pk)' } });
    const orderNames = { '#status': 'status' };
    const orderValues = { ':status': order.status, ':at': order.confirmedAt };
    let orderCondition = '#status=:status AND confirmedAt=:at';
    if (preparationRelease) {
      orderCondition += ' AND inKitchenAt=:released';
      orderValues[':released'] = after.inKitchenAt;
    }
    for (const [index, field] of scopeFields.entries()) {
      const name = '#scope' + index;
      orderNames[name] = field;
      if (order[field] === undefined) orderCondition += ' AND attribute_not_exists(' + name + ')';
      else {
        const value = ':scope' + index;
        orderCondition += ' AND ' + name + '=' + value;
        orderValues[value] = order[field];
      }
    }
    try {
      await db.send(new TransactWriteCommand({ TransactItems: [
        { ConditionCheck: { TableName: platform, Key: policyKey,
          ConditionExpression: '#v=:v AND ownerId=:owner',
          ExpressionAttributeNames: { '#v': 'version' },
          ExpressionAttributeValues: { ':v': policy.version, ':owner': branch.ownerId } } },
        { ConditionCheck: { TableName: businesses, Key: { businessId: branchId },
          ConditionExpression: 'ownerId=:owner AND cognitoUserId=:owner AND #status=:status AND attribute_not_exists(deletionRequestId)',
          ExpressionAttributeNames: { '#status': 'status' },
          ExpressionAttributeValues: { ':owner': branch.ownerId, ':status': branch.status } } },
        ...lifecycleKeys.map(Key => ({ ConditionCheck: {
          TableName: lifecycle, Key, ConditionExpression: 'attribute_not_exists(pk)',
        } })),
        { ConditionCheck: { TableName: orders, Key: orderKey,
          ConditionExpression: orderCondition, ExpressionAttributeNames: orderNames,
          ExpressionAttributeValues: orderValues } },
        put({ ...marker, version: 1, ownerId: branch.ownerId, orderId,
          acceptedAt: after.confirmedAt, jobIds: jobs.map(job => job.jobId) }),
        ...jobs.map(put),
      ] }));
    } catch (error) {
      if (error.name !== 'TransactionCanceledException' || !await get(platform, marker)) throw error;
    }
  }

  return async event => {
    const batchItemFailures = [];
    for (const record of event.Records ?? []) {
      if (record.eventName !== 'MODIFY' || !record.dynamodb?.OldImage || !record.dynamodb?.NewImage) continue;
      const sequence = record.dynamodb.SequenceNumber;
      try {
        await processAccepted(decode(record.dynamodb.OldImage), decode(record.dynamodb.NewImage));
      } catch (error) {
        if (!sequence) throw error;
        console.error('Automatic print enqueue failed', { sequence, code: error.name });
        batchItemFailures.push({ itemIdentifier: sequence });
        break;
      }
    }
    return { batchItemFailures };
  };
}

let handler;
exports.handler = event => {
  handler ??= create({ db: DynamoDBDocumentClient.from(new DynamoDBClient({})),
    orders: process.env.ORDERS_TABLE, platform: process.env.PRINT_PLATFORM_TABLE,
    businesses: process.env.BUSINESSES_TABLE, lifecycle: process.env.PRINT_LIFECYCLE_TABLE });
  return handler(event);
};
exports.create = create;
