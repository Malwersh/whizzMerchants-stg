'use strict';

const { GetCommand, PutCommand, QueryCommand, TransactWriteCommand } = require('@aws-sdk/lib-dynamodb');
const { validWeeklySchedule } = require('../shared/discount-engine');
const { normalizePrivateOfferCode } = require('./merchant_offer_codes');
const { parseTemplateRef, verifyTemplateWrite } = require('./merchant_offer_templates');
const { digest } = require('../shared/campaign-version');

const tableName = 'staging-MerchantPlatform';
const draftIdPattern = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const fields = {
    title: 200, value: 32, minimum: 32, usageLimit: 32, customerLimit: 32,
    cap: 32, selfBudgetIqd: 32,
};

const invalid = code => Object.assign(Error(code), { status: 400 });

function draftTerms(value, id) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) {
        throw invalid('INVALID_OFFER_DRAFT');
    }
    const templateRef = parseTemplateRef(value.templateRef);
    const terms = { requestId: id, ...(templateRef && { templateRef }) };
    for (const [name, max] of Object.entries(fields)) {
        if (typeof value[name] !== 'string' || value[name].length > max) {
            throw invalid('INVALID_OFFER_DRAFT');
        }
        terms[name] = value[name];
    }
    for (const name of ['requiresSharedFunding', 'savePausedOffer', 'perItem']) {
        if (typeof value[name] !== 'boolean') throw invalid('INVALID_OFFER_DRAFT');
        terms[name] = value[name];
    }
    if (!['percentage', 'fixedAmount'].includes(value.type) ||
        !['allItems', 'specificItems', 'specificCategories', 'minimumOrder'].includes(value.scope)) {
        throw invalid('INVALID_OFFER_DRAFT');
    }
    if (value.privateCode !== undefined) terms.privateCode = normalizePrivateOfferCode(value.privateCode);
    terms.type = value.type;
    terms.scope = value.scope;
    for (const name of ['items', 'categories']) {
        const ids = value[name];
        if (!Array.isArray(ids) || ids.length > 250 ||
            ids.some(item => typeof item !== 'string' || item.length === 0 || item.length > 150)) {
            throw invalid('INVALID_OFFER_DRAFT');
        }
        terms[name] = [...new Set(ids)];
    }
    if (value.cappedUnitLimit !== undefined) {
        if (typeof value.cappedUnitLimit !== 'string' || value.cappedUnitLimit.length > 32 ||
            value.type !== 'fixedAmount' || !value.perItem || value.scope !== 'specificItems' ||
            value.requiresSharedFunding || value.gift !== undefined || value.buyGet !== undefined || value.mealBundle !== undefined) {
            throw invalid('INVALID_OFFER_DRAFT');
        }
        terms.cappedUnitLimit = value.cappedUnitLimit;
    }
    if (value.gift !== undefined) {
        if (value.buyGet !== undefined || value.type !== 'fixedAmount' || value.perItem ||
            value.scope !== 'allItems' || terms.items.length || terms.categories.length ||
            value.cap.trim() || value.value.trim()) throw invalid('INVALID_OFFER_DRAFT');
        terms.gift = require('./gift-offer').giftTerms(value.gift);
    }
    if (value.mealBundle !== undefined) {
        if (value.gift !== undefined || value.buyGet !== undefined || value.type !== 'fixedAmount' ||
            value.perItem || value.requiresSharedFunding || value.scope !== 'allItems' ||
            terms.items.length || terms.categories.length || value.cap.trim() || value.value.trim())
            throw invalid('INVALID_OFFER_DRAFT');
        try {
            terms.mealBundle = require('../shared/branch-product-pricing').mealBundleTerms(value.mealBundle);
        } catch (error) {
            if (error.message !== 'OFFER_MEAL_BUNDLE_UNAVAILABLE') throw error;
            throw invalid('INVALID_OFFER_DRAFT');
        }
    }
    if (value.buyGet !== undefined) {
        const benefit = value.buyGet;
        if (!benefit || typeof benefit !== 'object' || Array.isArray(benefit) ||
            benefit.version !== 1 || value.type !== 'fixedAmount' || value.perItem ||
            value.scope !== 'specificItems' || terms.items.length !== 1 ||
            terms.items[0] !== benefit.productId || typeof benefit.lineId !== 'string' ||
            (benefit.lineId !== benefit.productId && !/^CONFIG#[a-f0-9]{64}$/.test(benefit.lineId)) ||
            ![benefit.buyQuantity, benefit.freeQuantity, benefit.maxGroups]
                .every(number => Number.isSafeInteger(number) && number > 0) ||
            !Number.isSafeInteger(benefit.buyQuantity + benefit.freeQuantity) || value.cap.trim()) {
            throw invalid('INVALID_OFFER_DRAFT');
        }
        const { version, productId, lineId, buyQuantity, freeQuantity, maxGroups } = benefit;
        terms.buyGet = { version, productId, lineId, buyQuantity, freeQuantity, maxGroups };
    }
    for (const name of ['from', 'to']) {
        if (typeof value[name] !== 'string' || value[name].length > 30 ||
            !Number.isFinite(Date.parse(value[name]))) throw invalid('INVALID_OFFER_DRAFT');
        terms[name] = new Date(value[name]).toISOString();
    }
    if (value.weeklySchedule !== undefined) {
        if (!Array.isArray(value.weeklySchedule) ||
            (value.weeklySchedule.length && !validWeeklySchedule(value.weeklySchedule))) {
            throw invalid('INVALID_OFFER_DRAFT');
        }
        terms.weeklySchedule = value.weeklySchedule.map(({day,startMinute,endMinute}) => ({day,startMinute,endMinute}));
    }
    if (value.firstOrderAtOrganization !== undefined) {
        if (typeof value.firstOrderAtOrganization !== 'boolean') throw invalid('INVALID_OFFER_DRAFT');
        terms.firstOrderAtOrganization = value.firstOrderAtOrganization;
    }
    if (value.merchantAudience !== undefined) {
        if (!['all','returning_v1','frequent_v1','lapsed_v1'].includes(value.merchantAudience))
            throw invalid('INVALID_OFFER_DRAFT');
        terms.merchantAudience = value.merchantAudience;
    }
    for (const name of ['targetRegionIds','excludedRegionIds']) {
        if (value[name] === undefined) continue;
        if (!Array.isArray(value[name]) || value[name].length > 30 ||
            value[name].some(id => typeof id !== 'string' || !id.trim() || id.length > 150))
            throw invalid('INVALID_OFFER_DRAFT');
        terms[name] = [...new Set(value[name])].sort();
    }
    return terms;
}

function project(row) {
    return { id: row.id, version: row.version, updatedAt: row.updatedAt, terms: row.terms };
}

async function manageOwnerOfferDrafts(db, actor, method, request, env = process.env) {
    const { sub, businessId } = actor;
    const keyPart = value => Buffer.from(value).toString('base64url');
    const pk = 'OFFER_STUDIO_DRAFT#' + keyPart(sub) + '#' + keyPart(businessId);
    if (method === 'GET') {
        const items = [];
        let cursor;
        do {
            const result = await db.send(new QueryCommand({
                TableName: tableName, ConsistentRead: true,
                KeyConditionExpression: 'pk = :ownerBranch',
                ExpressionAttributeValues: { ':ownerBranch': pk },
                ExclusiveStartKey: cursor,
            }));
            items.push(...(result.Items || []).filter(row => !row.archived));
            cursor = result.LastEvaluatedKey;
        } while (cursor);
        return {
            drafts: items.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt)).map(project),
        };
    }

    const { action, id, version } = request || {};
    if (method !== 'POST' || !['SAVE', 'ARCHIVE'].includes(action) ||
        !draftIdPattern.test(id) || !Number.isSafeInteger(version) || version < 0 ||
        (action === 'ARCHIVE' && version === 0)) {
        throw invalid('INVALID_OFFER_DRAFT');
    }
    const key = { pk, sk: 'DRAFT#' + id };
    const archived = action === 'ARCHIVE';
    const terms = archived ? null : draftTerms(request.terms, id);
    const contentDigest = digest({ archived, terms });
    const load = async () => (await db.send(new GetCommand({
        TableName: tableName, Key: key, ConsistentRead: true,
    }))).Item;
    const replay = row => row?.version === version + 1 && row.contentDigest === contentDigest;
    const result = row => row.archived ? {} : { draft: project(row) };
    let current = await load();
    if (replay(current)) return result(current);
    if ((current?.version ?? 0) !== version || current?.archived) {
        return { conflict: true, draft: current && !current.archived ? project(current) : null };
    }
    if (!archived && current && digest(current.terms?.templateRef ?? null) !== digest(terms.templateRef ?? null)) {
        throw Object.assign(Error('TEMPLATE_VERSION_CHANGED'), { status: 409 });
    }
    const template = terms?.templateRef && await verifyTemplateWrite(
        db, actor, terms.templateRef, terms, env, { draft: true },
    );
    const row = {
        ...key, id, version: version + 1, updatedAt: new Date().toISOString(),
        archived, contentDigest,
        ...(terms && { terms: template ? { ...terms, templateSnapshot: template.snapshot } : terms }),
    };
    const put = {
        TableName: tableName, Item: row,
        ConditionExpression: version === 0 ? 'attribute_not_exists(pk)' : '#version = :version',
        ...(version > 0 && {
            ExpressionAttributeNames: { '#version': 'version' },
            ExpressionAttributeValues: { ':version': version },
        }),
    };
    try {
        await db.send(template
            ? new TransactWriteCommand({ TransactItems: [template.condition, { Put: put }] })
            : new PutCommand(put));
    } catch (error) {
        if (template && error.CancellationReasons?.[0]?.Code === 'ConditionalCheckFailed') {
            throw Object.assign(Error('TEMPLATE_VERSION_CHANGED'), { status: 409 });
        }
        if (!['ConditionalCheckFailedException', 'TransactionCanceledException'].includes(error.name)) {
            throw error;
        }
        if (error.CancellationReasons?.slice(0, -1).some(reason => reason.Code !== 'None')) {
            throw error;
        }
        current = await load();
        if (replay(current)) return result(current);
        return { conflict: true, draft: current && !current.archived ? project(current) : null };
    }
    return result(row);
}

module.exports = { manageOwnerOfferDrafts };
