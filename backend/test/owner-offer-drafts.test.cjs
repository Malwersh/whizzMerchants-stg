'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { randomUUID } = require('node:crypto');
const { DynamoDBClient, CreateTableCommand } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, PutCommand } = require('@aws-sdk/lib-dynamodb');
const { authorizedHandler } = require('../functions/discounts/discount_management_handler');
const { merchantRequestContext } = require('../functions/shared/merchant-lifecycle');

const port = Number(process.env.WIZZ_LOCAL_DYNAMODB_PORT);

test('owner drafts stay private and support versioned saves, copies and archive', { skip: !port }, async t => {
    assert.ok(Number.isInteger(port) && port > 1024 && port < 65536);
    const raw = new DynamoDBClient({
        endpoint: 'http://127.0.0.1:' + port,
        region: 'us-east-1',
        credentials: { accessKeyId: 'localTest', secretAccessKey: 'localTest' },
    });
    t.after(() => raw.destroy());
    const previous = process.env.OFFERS_STUDIO_DRAFTS_ENABLED;
    process.env.OFFERS_STUDIO_DRAFTS_ENABLED = 'true';
    t.after(() => {
        if (previous === undefined) delete process.env.OFFERS_STUDIO_DRAFTS_ENABLED;
        else process.env.OFFERS_STUDIO_DRAFTS_ENABLED = previous;
    });
    async function table(name, partition, sort) {
        const keys = sort ? [partition, sort] : [partition];
        try {
            await raw.send(new CreateTableCommand({
                TableName: name,
                BillingMode: 'PAY_PER_REQUEST',
                KeySchema: keys.map((AttributeName, index) => ({
                    AttributeName, KeyType: index === 0 ? 'HASH' : 'RANGE',
                })),
                AttributeDefinitions: keys.map(AttributeName => ({
                    AttributeName, AttributeType: 'S',
                })),
            }));
        } catch (error) {
            if (error.name !== 'ResourceInUseException') throw error;
        }
    }
    await table('staging-MerchantPlatform', 'pk', 'sk');
    await table('staging-AccountDeletion', 'pk', 'sk');
    await table('WhizzMerchants_Businesses', 'businessId');
    const db = DynamoDBDocumentClient.from(raw);
    const owner = 'draft-owner-' + randomUUID();
    const branch = 'draft-branch-' + randomUUID();
    const otherBranch = 'draft-branch-' + randomUUID();
    await db.send(new PutCommand({
        TableName: 'WhizzMerchants_Businesses',
        Item: { businessId: branch, ownerId: owner, cognitoUserId: owner },
    }));
    function request(method, body, actor = { sub: owner, ownerId: owner, businessId: branch }) {
        return merchantRequestContext.run(actor, async () => {
            const result = await authorizedHandler(db, {
                path: '/discounts', httpMethod: method,
                queryStringParameters: { view: 'drafts' },
                body: JSON.stringify(body),
            });
            return { status: result.statusCode, body: JSON.parse(result.body) };
        });
    }
    const id = randomUUID();
    const terms = {
        title: 'خصم الفرع', value: '٢٠٠٠', minimum: '20000',
        usageLimit: '', customerLimit: '', cap: '', selfBudgetIqd: '',
        type: 'fixedAmount', scope: 'allItems', perItem: false,
        requiresSharedFunding: false, savePausedOffer: false,
        items: [], categories: [],
        from: '2026-12-01T00:00:00.000Z', to: '2026-12-25T00:00:00.000Z',
        extra: 'excluded',
    };
    const save = { id, action: 'SAVE', version: 0, terms };
    const first = await request('POST', save);
    assert.equal(first.status, 200);
    assert.equal(first.body.draft.version, 1);
    assert.equal(first.body.draft.terms.value, '٢٠٠٠');
    assert.equal(first.body.draft.terms.extra, undefined);
    assert.deepEqual(await request('POST', save), first);
    const changed = await Promise.all(['أ', 'ب'].map(title => request('POST', {
        ...save, version: 1, terms: { ...terms, title },
    })));
    assert.deepEqual(changed.map(item => item.status).sort(), [200, 409]);
    assert.equal(changed.find(item => item.status === 409).body.draft.version, 2);
    const other = await request('GET', null, { sub: owner, ownerId: owner, businessId: otherBranch });
    assert.deepEqual(other.body.drafts, []);
    const delegate = await request('GET', null, { sub: 'staff', ownerId: owner, businessId: branch });
    assert.equal(delegate.status, 403);
    const gift = {version:1,productId:'juice',minimumPaidIqd:20000};
    const copy = await request('POST', { ...save, id: randomUUID(),
        terms: {...terms,value:'',gift} });
    assert.equal(copy.status, 200);
    assert.deepEqual(copy.body.draft.terms.gift,gift);
    assert.equal((await request('GET')).body.drafts.length, 2);
    assert.equal((await request('POST', { action: 'ARCHIVE', id, version: 2 })).status, 200);
    assert.equal((await request('POST', save)).status, 409);
    assert.equal((await request('GET')).body.drafts.length, 1);
});

test('private draft code is normalized, restored and removable', async () => {
    const { manageOwnerOfferDrafts } = require('../functions/discounts/owner_offer_drafts');
    const actor = { sub: 'owner', businessId: 'branch' };
    let row;
    const db = { async send(command) {
        if (command.input.Item) row = command.input.Item;
        return { Item: row, Items: row ? [row] : [] };
    } };
    const terms = {
        title: 'خصم', value: '10', minimum: '', usageLimit: '', customerLimit: '',
        cap: '', selfBudgetIqd: '', type: 'percentage', scope: 'allItems',
        perItem: false, requiresSharedFunding: false, savePausedOffer: false,
        items: [], categories: [], from: '2026-12-01', to: '2026-12-25',
    };
    const request = { action: 'SAVE', id: randomUUID(), version: 0 };
    const save = (version, fields) => manageOwnerOfferDrafts(db, actor, 'POST', {
        ...request, version, terms: { ...terms, ...fields },
    });
    await assert.rejects(save(0, { privateCode: 'SIZE 10' }), /INVALID_MERCHANT_OFFER_CODE/);
    assert.equal((await save(0, { privateCode: ' wizz-١۲ ' })).draft.terms.privateCode, 'WIZZ-12');
    assert.equal((await manageOwnerOfferDrafts(db, actor, 'GET')).drafts[0].terms.privateCode, 'WIZZ-12');
    assert.equal((await save(1, {})).draft.terms.privateCode, undefined);
});

test('buy-get draft restores only validated benefit terms', async () => {
    const { manageOwnerOfferDrafts } = require('../functions/discounts/owner_offer_drafts');
    const actor = { sub: 'owner', businessId: 'branch' };
    let row;
    const db = { async send(command) {
        if (command.input.Item) row = command.input.Item;
        return { Item: row, Items: row ? [row] : [] };
    } };
    const buyGet = { version: 1, productId: 'product', lineId: 'product',
        buyQuantity: 2, freeQuantity: 1, maxGroups: 3 };
    const terms = {
        title: 'الثالث مجانًا', value: '250', minimum: '', usageLimit: '', customerLimit: '',
        cap: '', selfBudgetIqd: '', type: 'fixedAmount', scope: 'specificItems',
        perItem: false, requiresSharedFunding: false, savePausedOffer: false,
        items: ['product'], categories: [], from: '2026-12-01', to: '2026-12-25',
    };
    const id = randomUUID();
    const save = fields => manageOwnerOfferDrafts(db, actor, 'POST', {
        action: 'SAVE', id, version: 0, terms: { ...terms, ...fields },
    });
    await assert.rejects(save({buyGet: {...buyGet, freeQuantity: 0}}), /INVALID_OFFER_DRAFT/);
    await assert.rejects(save({buyGet, items: ['different']}), /INVALID_OFFER_DRAFT/);
    assert.equal(row, undefined);
    const saved = await save({buyGet: {...buyGet, price: 1}});
    assert.deepEqual(saved.draft.terms.buyGet, buyGet);
    const restored = await manageOwnerOfferDrafts(db, actor, 'GET');
    assert.deepEqual(restored.drafts[0].terms.buyGet, buyGet);
});
