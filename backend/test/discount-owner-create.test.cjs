'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const engine = require('../functions/shared/discount-engine');

// Exercise the real handler functions without AWS credentials or installed SDKs.
function fixture(env = {}, actor, legacyCodes = []) {
    class TransactWriteCommand { constructor(input) { this.input = input; } }
    class PutCommand { constructor(input) { this.input = input; } }
    class GetCommand { constructor(input) { this.input = input; } }
    class ScanCommand { constructor(input) { this.input = input; } }
    class QueryCommand { constructor(input) { this.input = input; } }
    class UpdateCommand { constructor(input) { this.input = input; } }
    const modules = {
        '../shared/discount-engine': engine,
        '../shared/buy-get-benefit': require('../functions/shared/buy-get-benefit'),
        '../shared/branch-product-pricing': require('../functions/shared/branch-product-pricing'),
        '../shared/discount-contract': require('../functions/shared/discount-contract'),
        '../shared/campaign-version': require('../functions/shared/campaign-version'),
        './gift-offer': require('../functions/discounts/gift-offer'),
        './published-buy-get': require('../functions/discounts/published-buy-get'),
        './merchant_offer_codes': require('../functions/discounts/merchant_offer_codes'),
        './owner_offer_drafts': require('../functions/discounts/owner_offer_drafts'),
        './merchant_offer_regions': require('../functions/discounts/merchant_offer_regions'),
        '../shared/shared-discount-lock': require('../functions/shared/shared-discount-lock'),
        '../shared/goods-campaign-budget': require('../functions/shared/goods-campaign-budget'),
        '../shared/merchant-lifecycle': {merchantRequestContext: {getStore: () => actor}},
        '@aws-sdk/client-dynamodb': {},
        '@aws-sdk/lib-dynamodb': { PutCommand, GetCommand, ScanCommand, QueryCommand, UpdateCommand, TransactWriteCommand },
        '@aws-sdk/client-cognito-identity-provider': {},
        'node:crypto': { randomUUID: () => 'test-discount' },
    };
    const exports = {};
    const source = fs.readFileSync(require.resolve('../functions/discounts/discount_management_handler'), 'utf8');
    vm.runInNewContext(source.split('module.exports.handler=merchantHandler')[0] +
        '\nexports.create = handleCreateDiscount; exports.edit = handleUpdateDiscount; exports.validate = handleValidateDiscount; exports.list = handleGetDiscounts; exports.stats = handleGetDiscountStats;', {
        exports, require: name => { assert.ok(name in modules, name); return modules[name]; },
        process: { env }, console: { log() {}, error() {} }, Buffer,
    });
    const writes = [];
    const saved = new Map();
    const claims = new Map();
    return {
        writes,
        edit: (row, patch) => exports.edit({ async send(command) {
            if (!command.input.UpdateExpression) {
                return command.input.Key.discountId === row.discountId ? { Item: row } : {};
            }
            assert.ok(command instanceof UpdateCommand);
            writes.push(command.input);
            return { Attributes: { ...row, title: patch.title } };
        } }, 'branch', row.discountId, patch),
        read: async (kind, pages, proposal) => {
            const calls = [];
            const db = { async send(command) {
                if (command.input.Key) {
                    return command.input.Key.sk === 'GOODS_FUNDING_PROPOSAL#offer' ? {Item: proposal} : {};
                }
                calls.push(command.input);
                const page = typeof pages === 'function' ? pages(calls.length) : pages[calls.length - 1];
                if (page instanceof Error) throw page;
                return page;
            } };
            return { response: await exports[kind](db, 'branch'), calls };
        },
        validate: (row, patch = {}) => exports.validate({ async send(command) {
            if (patch.giftCatalog) {
                const key = command.input.Key;
                assert.equal(command.input.ConsistentRead, true);
                if (key.sk === 'MENU_VERSION#ACTIVE') return {Item: {publishedVersion:'v1'}};
                if (key.sk?.startsWith('MENU_VERSION#v1#PRODUCT#')) {
                    const product = patch.giftCatalog[key.sk.split('#').at(-1)];
                    return product ? {Item:{version:'v1',product}} : {};
                }
                if (key.productId) return {Item: patch.giftCatalog[key.productId]};
                if (key.categoryId) return {Item:{categoryId:'category',businessId:'branch',isActive:true}};
            }
            if (patch.publishedProduct && command.input.Key.sk === 'MENU_VERSION#ACTIVE') {
                return { Item: { publishedVersion: 'v1' } };
            }
            if (patch.publishedProduct && command.input.Key.sk === 'MENU_VERSION#v1#PRODUCT#product') {
                return { Item: { version: 'v1', product: patch.publishedProduct } };
            }
            if(command.input.Key.productId)return {Item:{productId:command.input.Key.productId,businessId:'branch',price:10007,categoryId:'category',isAvailable:true,...patch.catalogProduct}};
            if(command.input.Key.categoryId)return {Item:{categoryId:command.input.Key.categoryId,isActive:true}};
            return { Item: row }; } }, 'branch', {
            discountId: row.discountId, orderTotal: 10007,
            items: [{ id: 'product', price: 10007, quantity: 1 }], deliveryFee: 0, ...patch,
        }),
        create: data => exports.create({ async send(command) {
            if (command.input.TableName === 'WizzCentral_Platform_Discounts') return {Items: legacyCodes.map(code => ({code}))};
            if (env.OFFERS_BUY_GET_ENABLED === 'true') {
                const product = {productId: 'product', businessId: 'branch',
                    price: 1000, categoryId:'category', isAvailable: true};
                if (command.input.Key?.sk === 'MENU_VERSION#ACTIVE') return {Item: {publishedVersion:'v1'}};
                if (command.input.Key?.sk === 'MENU_VERSION#v1#PRODUCT#product') return {Item: {version:'v1', product}};
                if (command.input.Key?.productId === 'product') return {Item: product};
                if (command.input.Key?.categoryId === 'category') return {Item:{categoryId:'category', businessId:'branch', isActive:true}};
            }
            if (command.input.Key?.pk) return {Item: claims.get(command.input.Key.pk)};
            if (command.input.Key) return {Item: saved.get(command.input.Key.discountId)};
            const claim = command.input.TransactItems?.find(op => op.Update?.Key.pk?.startsWith('OFFER_CODE#'))?.Update;
            if (claim) {
                const offerId = claim.ExpressionAttributeValues[':id'];
                const existing = claims.get(claim.Key.pk);
                if (existing && existing.offerId !== offerId) {
                    throw Object.assign(Error('duplicate'), {name:'TransactionCanceledException'});
                }
                claims.set(claim.Key.pk,{offerId});
            }
            writes.push(command.input);
            const item = command.input.Item ?? command.input.TransactItems[0].Put.Item;
            saved.set(item.discountId, item);
            return {};
        } }, 'branch', {
            title: 'Offer', type: 'percentage', value: 10,
            validFrom: '2020-01-01T00:00:00.000Z', validTo: '2090-01-01T00:00:00.000Z',
            ...data,
        }),
    };
}

test('verified legacy owner scope sees the current funding proposal for its own offer', async () => {
    const row = {discountId:'offer', businessId:'branch', status:'active', version:2};
    const owner = {sub:'owner', businessId:'branch'};
    const proposal = {ownerId:'owner', businessId:'branch', campaignId:'offer', campaignVersion:2};
    async function fundingState(actor, current) {
        const {response} = await fixture({}, actor).read('list', [{Items:[row]}], current);
        assert.equal(response.statusCode, 200, response.body);
        return JSON.parse(response.body).discounts[0].fundingState;
    }
    assert.equal(await fundingState(owner, {...proposal, status:'SUBMITTED'}), 'REQUEST_UNDER_REVIEW');
    assert.equal(await fundingState(owner, {...proposal, status:'COUNTER_OFFERED'}), 'TERMS_PROPOSED');
    assert.equal(await fundingState(owner, {...proposal, campaignVersion:1, status:'COUNTER_OFFERED'}), 'TERMS_CHANGED');
    assert.equal(await fundingState(owner, {...proposal, ownerId:'former-owner', status:'SUBMITTED'}), 'SELF_FUNDED');
    assert.equal(await fundingState({...owner, ownerId:'other', administrationGuards:[]},
        {...proposal, status:'SUBMITTED'}), 'SELF_FUNDED');
});

test('saving terms with a stale editor status leaves the lifecycle unchanged', async () => {
    const f = fixture();
    const response = await f.edit({
        discountId: 'offer', businessId: 'branch', status: 'paused',
        title: 'Old title', type: 'percentage', value: 10,
    }, { title: 'New title', status: 'active' });
    assert.equal(response.statusCode, 200, response.body);
    assert.equal(JSON.parse(response.body).discount.status, 'paused');
    assert.equal(JSON.parse(response.body).discount.title, 'New title');
    assert.equal(f.writes.length, 1);
    assert.doesNotMatch(f.writes[0].UpdateExpression, /status/);
});

test('owner listing and statistics include later pages and enforce branch scope', async () => {
    const first = { discountId: 'one', businessId: 'branch', status: 'active', type: 'percentage', usage_count: 2 };
    const second = { discountId: 'two', businessId: 'branch', status: 'paused', type: 'fixedAmount', usageCount: 3, valid_to: '2000-01-01' };
    const cursor1 = { discountId: 'one', businessId: 'branch' }, cursor2 = { discountId: 'empty', businessId: 'branch' };
    const pages = [
        { Items: [first], LastEvaluatedKey: cursor1 },
        { Items: [], LastEvaluatedKey: cursor2 },
        { Items: [second, { ...first, businessId: 'foreign', usage_count: 99 }] },
    ];
    for (const kind of ['list', 'stats']) {
        const { response, calls } = await fixture().read(kind, pages);
        assert.equal(response.statusCode, 200);
        assert.equal(calls.length, 3);
        assert.equal(calls[0].ExclusiveStartKey, undefined);
        assert.equal(calls[1].ExclusiveStartKey, cursor1);
        assert.equal(calls[2].ExclusiveStartKey, cursor2);
        for (const call of calls) {
            assert.equal(call.IndexName, 'BusinessIdIndex');
            assert.equal(call.ExpressionAttributeValues[':business'], 'branch');
            assert.equal(call.FilterExpression, undefined);
        }
        const body = JSON.parse(response.body);
        if (kind === 'list') {
            assert.equal(body.count, 2);
            assert.deepEqual(body.discounts.map(d => d.discountId), ['one', 'two']);
            assert.ok(body.discounts.every(d => typeof d.revision === 'string'));
        } else {
            assert.equal(body.stats.totalDiscounts, 2);
            assert.equal(body.stats.totalUsage, 5);
            assert.equal(body.stats.activeDiscounts, 1);
            assert.equal(body.stats.expiredDiscounts, 1);
            assert.equal(body.stats.discountsByType.fixedAmount, 1);
        }
    }
});

test('owner reads fail rather than returning successful partial lists or totals', async () => {
    for (const kind of ['list', 'stats']) {
        const { response } = await fixture().read(kind, [
            { Items: [{ discountId: 'one', businessId: 'branch' }], LastEvaluatedKey: { discountId: 'one' } },
            Error('later page unavailable'),
        ]);
        const body = JSON.parse(response.body);
        assert.equal(response.statusCode, 500);
        assert.equal(body.success, false);
        assert.equal(body.discounts, undefined);
        assert.equal(body.stats, undefined);
    }
});

test('owner reads reject incomplete traversal at the page bound', async () => {
    for (const kind of ['list', 'stats']) {
        const { response, calls } = await fixture().read(kind, page => ({ Items: [], LastEvaluatedKey: { discountId: String(page) } }));
        assert.equal(response.statusCode, 503);
        assert.equal(JSON.parse(response.body).success, false);
        assert.equal(calls.length, 100);
    }
});

test('merchant preview uses the same whole-IQD savings as customer checkout', async () => {
    const f = fixture();
    const row = { discountId: 'preview', businessId: 'branch', type: 'percentage', value: 12.5,
        status: 'active', usage_count: 0, maxDiscountAmount: 1000.999 };
    const response = await f.validate(row);
    assert.equal(response.statusCode, 200);
    const preview = JSON.parse(response.body);
    assert.equal(preview.discountAmount, 1000);
    assert.equal(preview.discountAmount * 1000,
        engine.calculateCheckoutDiscountAmount(engine.normalizeDiscount(row), 10007000, [], 0));
});

test('owner creation rejects unsupported conditional rules before writing', async () => {
    const f = fixture();
    const response = await f.create({ conditionalParameters: { buyQuantity: 1, getQuantity: 1 } });
    assert.equal(response.statusCode, 400);
    assert.equal(JSON.parse(response.body).message, 'INVALID_DISCOUNT_TERMS');
    assert.equal(f.writes.length, 0);
});

test('owner creation rejects malformed product/category scopes before writing', async () => {
    for (const data of [
        { applicability: 'specificItems', applicableItemIds: 'product' },
        { applicability: 'specificCategories', applicableCategoryIds: [42] },
        { applicability: 'specificItems' },
        { applicability: 'specificItems', applicableItemIds: [] },
        { applicability: 'specificCategories', applicableCategoryIds: [] },
        { applicability: 'specificCategories', applicableCategoryIds: ['   '] },
    ]) {
        const f = fixture();
        assert.equal((await f.create(data)).statusCode, 400);
        assert.equal(f.writes.length, 0);
    }
});

test('scoped owner offers with selected products or categories remain redeemable', async () => {
    for (const data of [
        { applicability: 'specificItems', applicableItemIds: ['product'] },
        { applicability: 'specificCategories', applicableCategoryIds: ['category'] },
    ]) {
        const f = fixture();
        assert.equal((await f.create(data)).statusCode, 201);
        const discount = engine.normalizeDiscount(f.writes[0].Item);
        assert.equal(engine.validateDiscount(discount, 1000000).valid, true);
        assert.equal(engine.calculateDiscountAmount(discount, 1000000,
            [{ itemId: 'product', categoryId: 'category', price: 1000000, quantity: 1 }], 0), 100000);
    }
});

test('supported owner offers remain redeemable and preserve image metadata', async () => {
    for (const type of ['percentage', 'fixedAmount', 'freeDelivery']) {
        const f = fixture();
        const response = await f.create({ type, value: type === 'freeDelivery' ? 0 : 10, imageUrl: 'https://example.com/offer.jpg' });
        assert.equal(response.statusCode, 201);
        assert.equal(f.writes.length, 1);
        const saved = f.writes[0].Item;
        assert.equal(saved.businessId, 'branch');
        assert.equal(saved.imageUrl, 'https://example.com/offer.jpg');
        assert.equal(engine.validateDiscount(engine.normalizeDiscount(saved), 1000000).valid, true);
    }
});

test('merchant preview rejects option selections rather than pricing the base item', async () => {
    for (const alias of ['selected_options', 'selectedOptions', 'customizations', 'modifiers']) {
        const response = await fixture().validate({discountId:'offer'}, {items:[{id:'product',quantity:1,[alias]:[{id:'free',price:0}]}]});
        assert.equal(response.statusCode,409,response.body);
        assert.equal(JSON.parse(response.body).message,'UNSUPPORTED_DISCOUNT_ITEMS');
    }
});

test('merchant preview rejects a rounded zero saving',async()=>{
 const r=await fixture().validate({discountId:'offer',businessId:'branch',status:'active',type:'percentage',value:0.001,usage_count:0});
 assert.equal(r.statusCode,409,r.body);assert.equal(JSON.parse(r.body).message,'OFFER_NO_SAVINGS');
});

test('owner preview ignores submitted prices and categories for branch option pricing',async()=>{
 const row={discountId:'offer',businessId:'branch',status:'active',type:'percentage',value:10,usage_count:0,applicability:'specificCategories',applicable_category_ids:['category']};
 const options=[{id:'sides',title:'Sides',required:true,maxSelections:1,options:[{id:'salad',name:'Salad',extraPrice:500,isAvailable:true}]}];
 const r=await fixture().validate(row,{orderTotal:999999,items:[{id:'product',price:1,categoryId:'forged',quantity:1,selected_options:{sides:['salad']}}],catalogProduct:{price:10000,optionGroups:options}});
 assert.equal(r.statusCode,200,r.body);assert.equal(JSON.parse(r.body).discountAmount,1000);
 const invalid=await fixture().validate(row,{items:[{id:'product',price:1,quantity:1}],catalogProduct:{optionGroups:options}});
 assert.equal(invalid.statusCode,409);assert.equal(JSON.parse(invalid.body).message,'INVALID_GOODS_SELECTION');
});

test('owner preview prices category offers from the published menu snapshot', async () => {
    const row = { discountId: 'offer', businessId: 'branch', status: 'active',
        type: 'percentage', value: 25, usage_count: 0, applicability: 'specificCategories',
        applicable_category_ids: ['published-category'] };
    const selection = {
        items: [{ id: 'product', price: 1, categoryId: 'untrusted', quantity: 1 }],
        catalogProduct: { categoryId: 'live-category' },
        publishedProduct: { productId: 'product', businessId: 'branch', categoryId: 'published-category',
            price: 8000, isAvailable: true },
    };
    const preview = await fixture().validate(row, selection);
    assert.equal(preview.statusCode, 200, preview.body);
    assert.equal(JSON.parse(preview.body).discountAmount, 2000);
    const wrongCategory = await fixture().validate({ ...row, applicable_category_ids: ['live-category'] }, selection);
    assert.equal(wrongCategory.statusCode, 400);
    assert.equal(JSON.parse(wrongCategory.body).message, 'NO_ELIGIBLE_ITEMS');
});

test('owner preview refuses foreign or unavailable catalog products',async()=>{
 const row={discountId:'offer',businessId:'branch',status:'active',type:'percentage',value:10,usage_count:0};
 for(const catalogProduct of [{businessId:'foreign'},{isAvailable:false}]){
  const response=await fixture().validate(row,{catalogProduct});
  assert.equal(response.statusCode,409,response.body);assert.equal(JSON.parse(response.body).message,'GOODS_UNAVAILABLE');
 }
});

test('owner creation persists independent global/customer limits and percentage cap, rejecting malformed counts',async()=>{const f=fixture();const response=await f.create({usageLimit:100,perCustomerLimit:1,maxDiscountAmount:1500});assert.equal(response.statusCode,201);assert.equal(f.writes[0].Item.usage_limit,100);assert.equal(f.writes[0].Item.perCustomerLimit,1);assert.equal(f.writes[0].Item.singleUse,true);assert.equal(f.writes[0].Item.maxDiscountAmount,1500);for(const data of [{usageLimit:0},{perCustomerLimit:-1},{perCustomerLimit:1.5},{usageLimit:'100'}])assert.equal((await fixture().create(data)).statusCode,400);});

test('owner explicitly creates per-piece markdowns while legacy offers keep order calculation', async () => {
  for (const mode of ['order','perItem']) {
    const f=fixture(),response=await f.create({calculationMode:mode,applicability:'specificItems',applicableItemIds:['product'],value:20});
    assert.equal(response.statusCode,201);assert.equal(f.writes[0].Item.calculationMode,mode);
  }
  for(const patch of [{minimumOrderAmount:1000},{perCustomerLimit:1},{maxDiscountAmount:1000}]){
    const f=fixture(),response=await f.create({calculationMode:'perItem',applicability:'specificItems',applicableItemIds:['product'],...patch});
    assert.equal(response.statusCode,400);assert.equal(f.writes.length,0);
  }
});


test('owner retries a create request without a second write or changing its terms', async () => {
    const f = fixture();
    const args = {clientRequestId: '12345678-1234-4567-8899-123456789abc'};
    const first = await f.create(args);
    const retry = await f.create(args);
    const changed = await f.create({...args, value: 15});
    assert.equal(first.statusCode, 201);
    assert.equal(retry.statusCode, 201);
    assert.equal(JSON.parse(retry.body).discount.discountId, JSON.parse(first.body).discount.discountId);
    assert.equal(changed.statusCode, 409);
    assert.equal(f.writes.length, 1);
    assert.equal(f.writes[0].ConditionExpression, 'attribute_not_exists(discountId)');
});

test('owner can price an unsaved offer with server catalog quantities and checkout rounding', async () => {
    const f = fixture();
    const reply = await f.validate({discountId: 'unused'}, {
        items: [{ productId: 'product', quantity: 2, price: 1 }],
        previewTerms: {type: 'percentage', value: 13, calculationMode: 'perItem',
            applicability: 'specificItems', applicableItemIds: ['product']},
    });
    assert.equal(reply.statusCode, 200);
    assert.deepEqual(JSON.parse(reply.body), {success: true, previewOnly: true,
        goodsGrossMinor: 20014000, discountMinor: 2500000, customerGoodsMinor: 17514000});
    assert.equal(f.writes.length, 0);
});

test('a self-funded allocation is created with the offer once, only while creation is enabled', async () => {
    const flag = { OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED: 'true' };
    const f = fixture(flag);
    const data = { clientRequestId:'51ab9065-3910-4321-8331-d1eb31753c3e', selfBudgetIqd:200000 };
    const created = await f.create(data);
    assert.equal(created.statusCode, 201, created.body);
    const {discount} = JSON.parse(created.body);
    assert.equal(discount.selfBudgetIqd, 200000);
    const writes = f.writes[0].TransactItems.map(operation => operation.Put);
    assert.equal(writes[1].Item.policyId, 'SELF#'+discount.discountId);
    assert.equal(writes[1].Item.merchant.allocatedIqd, 200000);
    assert.equal(writes[1].Item.platform.allocatedIqd, 0);
    flag.OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED = 'false';
    assert.equal((await f.create(data)).statusCode, 201);
    assert.equal((await f.create({...data, selfBudgetIqd:210000})).statusCode, 409);
    assert.equal((await f.create({...data, clientRequestId:'51ab9065-3910-4321-8331-d1eb31753c3f'})).statusCode, 409);
    assert.equal(f.writes.length, 1);
});

test('an offer that requires sharing starts inactive and cannot include a self-funded allocation', async () => {
    const f = fixture();
    const response = await f.create({requiresSharedFunding:true, status:'active'});
    assert.equal(response.statusCode, 201);
    assert.equal(JSON.parse(response.body).discount.status, 'inactive');
    assert.equal((await f.create({requiresSharedFunding:true, selfBudgetIqd:200000})).statusCode, 400);
    assert.equal(f.writes.length, 1);
});

test('owner creates a capped unit offer waiting for bounded shared funding',async()=>{
 const f=fixture();
 const data={type:'fixedAmount',value:1000,calculationMode:'perItem',applicability:'specificItems',
  applicableItemIds:['product'],unitDiscount:{version:1,maxUnits:2},maxDiscountAmount:1500,
  requiresSharedFunding:true,status:'active',clientRequestId:'12345678-1234-4234-8234-123456789abc'};
 assert.equal((await f.create(data)).statusCode,400);
 assert.deepEqual(f.writes,[]);
 const response=await f.create({...data,usageLimit:5});
 assert.equal(response.statusCode,201,response.body);
 const {discount}=JSON.parse(response.body);
 assert.equal(discount.status,'inactive');
 assert.equal(discount.requiresSharedFunding,true);
 assert.equal(discount.maxDiscountAmount,1500);
 assert.deepEqual(discount.unitDiscount,data.unitDiscount);
});

test('owner creation persists valid weekly windows and rejects equal endpoints', async () => {
    const weeklySchedule = [{day: 4, startMinute: 1320, endMinute: 120}];
    const f = fixture();
    assert.equal((await f.create({weeklySchedule})).statusCode, 201);
    assert.deepEqual(JSON.parse(JSON.stringify(f.writes[0].Item.weeklySchedule)), weeklySchedule);
    const invalid = fixture();
    assert.equal((await invalid.create({
        weeklySchedule: [{day: 4, startMinute: 120, endMinute: 120}],
    })).statusCode, 400);
    assert.equal(invalid.writes.length, 0);
});

test('owner enables organization-scoped first order without changing legacy offers', async () => {
    const targeted = fixture();
    assert.equal((await targeted.create({firstOrderAtOrganization: true})).statusCode, 201);
    assert.equal(targeted.writes[0].Item.firstOrderOnly, true);
    assert.equal(targeted.writes[0].Item.firstOrderScope, 'organization');
    const open = fixture();
    assert.equal((await open.create({firstOrderAtOrganization: false})).statusCode, 201);
    assert.equal(Object.hasOwn(open.writes[0].Item, 'firstOrderScope'), false);
    const invalid = fixture();
    assert.equal((await invalid.create({firstOrderAtOrganization: 'true'})).statusCode, 400);
    assert.equal(invalid.writes.length, 0);
});

test('owner saves a merchant audience and rejects conflicting first-order rules', async () => {
    for (const merchantAudience of ['returning_v1', 'frequent_v1', 'lapsed_v1']) {
        const f = fixture();
        assert.equal((await f.create({merchantAudience})).statusCode, 201);
        assert.equal(f.writes[0].Item.merchantAudience, merchantAudience);
    }
    const conflict = fixture();
    assert.equal((await conflict.create({
        merchantAudience: 'returning_v1', firstOrderAtOrganization: true,
    })).statusCode, 400);
    assert.equal(conflict.writes.length, 0);
});

test('private offer creation shares the platform code lock and rejects legacy or concurrent duplicates',async()=>{
    const env={OFFERS_PRIVATE_CODES_ENABLED:'true'};
    const owner={sub:'owner',ownerId:'owner',businessId:'branch'};
    const f=fixture(env,owner,['Old-١']);
    const create=(id,privateCode)=>f.create({clientRequestId:id,privateCode});
    const first='c75bb01f-ae40-4fee-aad6-735ec1e1de9c';
    const second='c75bb01f-ae40-4fee-aad6-735ec1e1de9d';
    assert.equal(JSON.parse((await create(first,'OLD-1')).body).code,'OFFER_CODE_IN_USE');
    const out=await Promise.all([create(first,' save-١۲ '),create(second,'SAVE-12')]);
    assert.deepEqual(out.map(result=>result.statusCode).sort(),[201,409]);
    assert.equal(JSON.parse(out.find(result=>result.statusCode===409).body).code,'OFFER_CODE_IN_USE');
    const [offer,claim]=f.writes[0].TransactItems;
    assert.equal(offer.Put.Item.privateCode,'SAVE-12');
    assert.equal(claim.Update.TableName,'staging-PlatformStaff');
    assert.equal(claim.Update.Key.pk,'OFFER_CODE#SAVE-12');
    assert.equal(claim.Update.Key.sk,'OWNER');
    assert.equal((await fixture({},owner).create({privateCode:'SAVE'})).statusCode,409);
});

test('draft-only buy-get terms cannot fall through to ordinary discounts', async () => {
    const f = fixture();
    const buyGet = {version: 1, productId: 'product', lineId: 'product',
        buyQuantity: 2, freeQuantity: 1, maxGroups: 3};
    const row = {discountId: 'offer', businessId: 'branch', type: 'fixedAmount',
        value: 250, status: 'active'};
    const results = await Promise.all([
        f.create({...row, buyGet}),
        f.edit(row, {buyGet, value: 250}),
        f.validate(row, {previewTerms: {...row, buyGet}}),
        f.validate({...row, buyGet}),
    ]);
    for (const response of results) {
        assert.equal(response.statusCode, 409);
        assert.equal(JSON.parse(response.body).message, 'OFFER_BUY_GET_UNAVAILABLE');
    }
    assert.deepEqual(f.writes, []);
});

test('owner previews free units at the server catalog price without writing', async () => {
    const f = fixture();
    const row = {discountId: 'offer'};
    const previewTerms = {type: 'fixedAmount', value: 250, applicability: 'specificItems',
        applicableItemIds: ['product'], buyGet: {version: 1, productId: 'product',
            lineId: 'product', buyQuantity: 2, freeQuantity: 1, maxGroups: 1}};
    const inputs = {previewTerms, catalogProduct: {price: 1000}};
    const preview = quantity => f.validate(row, {...inputs, items: [{id: 'product', quantity, price: 1}]});
    const result = await preview(6);
    assert.equal(result.statusCode, 200, result.body);
    const body = JSON.parse(result.body);
    assert.equal(body.goodsGrossMinor, 6000000);
    assert.equal(body.discountMinor, 1000000);
    assert.equal(body.customerGoodsMinor, 5000000);
    for (const [quantity, expectedSavings] of [[3, 1000000], [4, 1000000],
        [6, 2000000], [9, 2000000]]) {
        const merchant = await f.validate(row, {
            ...inputs,
            previewTerms: {...previewTerms, buyGet: {...previewTerms.buyGet, maxGroups: 2}},
            items: [{id: 'product', quantity, price: 1}],
        });
        assert.equal(merchant.statusCode, 200, merchant.body);
        assert.equal(JSON.parse(merchant.body).discountMinor, expectedSavings);
    }
    const insufficient = await preview(2);
    assert.equal(insufficient.statusCode, 409);
    assert.equal(JSON.parse(insufficient.body).message, 'OFFER_NO_SAVINGS');
    assert.deepEqual(f.writes, []);
});

test('owner preview caps per-unit savings at authoritative menu prices', async () => {
    const f = fixture();
    const result = await f.validate({discountId:'offer'}, {
        previewTerms:{type:'fixedAmount',value:1000,calculationMode:'perItem',applicability:'specificItems',
            applicableItemIds:['product'],unitDiscount:{version:1,maxUnits:2},maxDiscountAmount:1500},
        catalogProduct:{price:1000},items:[{id:'product',quantity:3,price:1}],
    });
    assert.equal(result.statusCode,200,result.body);
    assert.equal(JSON.parse(result.body).discountMinor,1500000);
    assert.equal(JSON.parse(result.body).customerGoodsMinor,1500000);
    assert.deepEqual(f.writes,[]);
});

test('staging buy-get publication pins the menu, private code and self-funded allocation together', async () => {
    const f = fixture({ENVIRONMENT:'staging', OFFERS_BUY_GET_ENABLED:'true',
        OFFERS_PRIVATE_CODES_ENABLED:'true', OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED:'true'},
    {sub:'owner', ownerId:'owner', businessId:'branch'});
    const benefit = {version:1, productId:'product', lineId:'product', buyQuantity:2,
        freeQuantity:1, maxGroups:2};
    const result = await f.create({type:'fixedAmount', value:250, applicability:'specificItems',
        applicableItemIds:['product'], buyGet:benefit, privateCode:'BUYGET',
        selfBudgetIqd:2000, clientRequestId:'12345678-1234-4234-8234-123456789abc'});
    assert.equal(result.statusCode, 201, result.body);
    const operations = f.writes[0].TransactItems;
    assert.deepEqual(JSON.parse(JSON.stringify(operations[0].Put.Item.buyGet)), benefit);
    assert.ok(operations.some(op => op.ConditionCheck?.Key.sk === 'MENU_VERSION#ACTIVE'));
    assert.ok(operations.some(op => op.Update?.Key.pk.startsWith('OFFER_CODE#')));
    assert.ok(operations.some(op => op.Put?.Item.merchant?.allocatedIqd === 2000));
});

test('owner gift preview checks the paid base, priced gift and remaining stock without creating an offer', async () => {
    const f = fixture();
    const makeProduct = (productId, price, extra = {}) =>
        ({productId, price, businessId:'branch', categoryId:'category', isAvailable:true,...extra});
    const catalog = {
        meal: makeProduct('meal',19500,{optionGroups:[
            {id:'extra',title:'Extra',required:false,maxSelections:1,
                options:[{id:'paid',name:'Paid option',extraPrice:500,isAvailable:true}]},
        ]}),
        gift: makeProduct('gift',2500,{stock:2}),
    };
    const row = {discountId:'offer'};
    const terms = {type:'fixedAmount', calculationMode:'order', applicability:'allItems',
        gift:{version:1,productId:'gift',minimumPaidIqd:20000}};
    const preview = async (items, giftCatalog = catalog, previewTerms = terms) => {
        const result = await f.validate(row,{items,giftCatalog,previewTerms});
        return {status:result.statusCode, ...JSON.parse(result.body)};
    };
    const below = await preview([{id:'meal',quantity:1,selectedOptions:{extra:['paid']}}]);
    assert.equal(below.status,200,JSON.stringify(below));
    assert.deepEqual(below.giftPreview,{eligible:false,minimumMinor:20000000,paidBaseMinor:19500000});
    assert.equal(below.customerGoodsMinor,20000000);

    const exactCatalog = {...catalog,meal:makeProduct('meal',20000)};
    const eligible = await preview([{id:'meal',quantity:1,price:1}],exactCatalog);
    assert.equal(eligible.status,200,JSON.stringify(eligible));
    assert.equal(eligible.goodsGrossMinor,22500000);
    assert.equal(eligible.discountMinor,2500000);
    assert.equal(eligible.customerGoodsMinor,20000000);
    assert.equal(eligible.giftPreview.quantity,1);

    const lastUnit = await preview([{id:'meal',quantity:1},{id:'gift',quantity:1}],exactCatalog);
    assert.equal(lastUnit.status,200,JSON.stringify(lastUnit));
    assert.equal(lastUnit.customerGoodsMinor,22500000);
    assert.equal(lastUnit.giftPreview.quantity,1);
    const noStock = await preview([{id:'meal',quantity:1},{id:'gift',quantity:2}],exactCatalog);
    assert.equal(noStock.message,'GIFT_STOCK_UNAVAILABLE');
    const untracked = await preview([{id:'meal',quantity:1}],{...exactCatalog,gift:makeProduct('gift',2500)});
    assert.equal(untracked.message,'GIFT_STOCK_UNAVAILABLE');
    const noMenu = await f.validate(row,{catalogProduct:{price:20000},previewTerms:terms});
    assert.equal(JSON.parse(noMenu.body).message,'GIFT_PUBLISHED_MENU_REQUIRED');
    const create = await f.create({gift:terms.gift});
    assert.equal(create.statusCode,409);
    assert.equal(JSON.parse(create.body).message,'OFFER_GIFT_PREVIEW_ONLY');
    const update = await f.edit(row,{gift:terms.gift});
    assert.equal(update.statusCode,409);
    assert.deepEqual(f.writes,[]);
});

test('owner previews the complete meal bundle at published prices and cannot publish through the legacy writer', async () => {
    const f = fixture();
    const product = (productId, price) => ({
        productId, price, businessId:'branch', categoryId:'category', isAvailable:true,
    });
    const giftCatalog = {main:product('main',7000), side:product('side',4000)};
    const mealBundle = {version:1,priceIqd:9000,components:[
        {productId:'main',quantity:1},{productId:'side',quantity:1},
    ]};
    const previewTerms = {type:'fixedAmount',calculationMode:'order',applicability:'allItems',mealBundle};
    const preview = async items => {
        const reply = await f.validate({discountId:'offer'}, {items,giftCatalog,previewTerms});
        assert.equal(reply.statusCode,200,reply.body);
        return JSON.parse(reply.body);
    };
    const full = await preview([{id:'main',quantity:2,price:1},{id:'side',quantity:1,price:1}]);
    assert.equal(full.goodsGrossMinor,18000000);
    assert.equal(full.customerGoodsMinor,16000000);
    assert.equal(full.discountMinor,2000000);
    assert.equal(full.eligible,true);
    assert.equal((await preview([{id:'main',quantity:2}])).eligible,false);
    assert.equal((await f.create({mealBundle})).statusCode,409);
});
