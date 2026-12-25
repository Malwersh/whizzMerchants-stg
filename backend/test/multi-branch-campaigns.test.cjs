'use strict';

const assert = require('node:assert/strict');
const {test} = require('node:test');
const {readFileSync, writeFileSync} = require('node:fs');
const {join} = require('node:path');
const {randomUUID} = require('node:crypto');
const {resolve} = require('node:path');
const {createServer} = require('node:http');
const {execFile} = require('node:child_process');
const {promisify} = require('node:util');
const {DynamoDBClient, CreateTableCommand} = require('@aws-sdk/client-dynamodb');
const {DynamoDBDocumentClient, GetCommand, PutCommand, TransactWriteCommand, UpdateCommand} = require('@aws-sdk/lib-dynamodb');
const {authorizedHandler} = require('../functions/discounts/discount_management_handler');
const {merchantLifecycleClient, merchantRequestContext} = require('../functions/shared/merchant-lifecycle');
const {createCampaignService} = require('../functions/discounts/multi_branch_campaigns');
const budget = require('../functions/shared/goods-campaign-budget');
const {revision} = require('../functions/shared/campaign-version');
const workspace = resolve(__dirname, '../../..');
const customer = resolve(workspace, 'wizzuser-stg/backend/src/functions');
const central = resolve(workspace, 'whizzCentralPlatform-stg/backend/staff-service');
const wallet = resolve(central, '../wallet-service');
const {createMerchantPendingResponse} = require(resolve(wallet, 'dist/merchantPendingResponse'));
const {exactCheck} = require(resolve(wallet, 'dist/driverFinancialTransaction'));
const {pendingFields} = require('../functions/shared/merchant-response-policy');
const driverRuntime = name => require(resolve(wallet, 'dist', name));
const {financialDispatchTables} = driverRuntime('walletBindings');
const {createStagingDriverOfferContext} = driverRuntime('driverOfferContext');
const {createStagingDriverFinancialWave} = driverRuntime('driverFinancialWave');
const {createStagingDriverOfferAcceptance} = driverRuntime('driverOfferAcceptance');
const {createFullCashCompletion} = driverRuntime('fullCashCompletion');
const {createMerchantSettlementPreviewReader} = driverRuntime('merchantSettlementPreview');
const {createMerchantSettlementBatchService} = driverRuntime('merchantSettlementBatch');
const {createMerchantStatementApproval} = driverRuntime('merchantStatementApproval');
const {verifyConnectedCashReturn} = require('./helpers/connected-cash-return.cjs');
const {createOrderExceptionPolicy} = driverRuntime('orderExceptionPolicy');
const {runDriverProgress} = require(resolve(wallet, 'test/helpers/driver-progress-handlers.cjs'));
const {route: driverRoute, input: driverFixture} = require(resolve(wallet, 'test/helpers/driver-offer-fixture.cjs'));
const runtime = name => require(resolve(customer, 'create-order/quote-runtime', name));
const {checkoutTables} = runtime('checkoutTables');
const {parseIqd} = runtime('money');
const {commercialPreview, requireCommercialConsent} = require(resolve(customer, 'create-order/commercial-review'));
const {quoteHash} = runtime('deliveryQuoteRecord');
const {createStagingQuoteOrder} = runtime('deliveryQuoteOrder');
const {createStagingDeliveryPromotionSelection} = runtime('deliveryPromotionSelection');
const {createStagingCommercialSource} = runtime('orderCommercialSource');
const {createStagingOrderGoodsPricing} = runtime('orderGoodsPricing');
const {resolveGoodsCampaignBudget} = runtime('goodsCampaignBudget');
const {prepareOfferUsageRelease, offerUsageOrderFence} = runtime('offerUsageRelease');
const {resolveDiscount} = require(resolve(customer, 'shared/discount-reservation'));
const {catalogItems, customerState} = require(resolve(customer, 'shared/offer-eligibility'));
const {fixture, staff, call} = require(resolve(central, 'test/helpers/commercial-fixture.cjs'));
const {service} = require(resolve(central, 'commercial-management.js'));
const port = Number(process.env.WIZZ_LOCAL_DYNAMODB_PORT);
const revisionAcceptance = process.env.WIZZ_CAMPAIGN_REVISION_ACCEPTANCE === 'true';
const customerFlutter = process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER;

test('multi-branch campaign services share real local DynamoDB transactions', {skip: !port}, async t => {
  assert.ok(Number.isInteger(port) && port > 1024 && port < 65536);
  const client = new DynamoDBClient({
    endpoint: 'http://127.0.0.1:' + port,
    region: 'us-east-1',
    credentials: {accessKeyId: 'localTest', secretAccessKey: 'localTest'},
  });
  t.after(() => client.destroy());
  const db = DynamoDBDocumentClient.from(client);
  const tables = checkoutTables({PLATFORM_ENVIRONMENT: 'staging'});
  assert.equal(tables.platform, 'staging-MerchantPlatform');
  const dispatchTables = financialDispatchTables({PLATFORM_ENVIRONMENT:'staging'});
  const P = tables.platform, S = tables.policy, B = tables.branches, D = tables.merchantDiscounts;
  const orderKey = orderId => ({PK:'ORDER#' + orderId, SK:'META'});
  const orderRow = (table, item) => table === tables.orders ? {...item, ...orderKey(item.orderId)} : item;
  const put = (table, item) => db.send(new PutCommand({TableName: table, Item: orderRow(table, item)}));
  const get = async (table, key) => (await db.send(new GetCommand({
    TableName: table, Key: table === tables.orders ? orderKey(key.orderId) : key, ConsistentRead: true,
  }))).Item;
  const transact = items => db.send(new TransactWriteCommand({TransactItems:items.map(operation => {
    const write = operation.Put;
    return write?.TableName === tables.orders
      ? {Put:{...write, Item:orderRow(write.TableName, write.Item)}} : operation;
  })}));
  const schemas = {[P]: ['pk', 'sk'], [S]: ['pk', 'sk'], [B]: ['businessId'],
    [D]: ['discountId'], WizzCentral_Platform_Discounts: ['discountId'], [tables.deletion]: ['pk', 'sk'],
    [tables.orders]: ['PK', 'SK'], [tables.journey]: ['pk', 'sk'],
    [tables.holds]: ['orderId', 'sk'], [tables.regions]: ['regionId'],
    [tables.quotes]: ['pk', 'sk'], [tables.customers]: ['userId'],
    [tables.dispatchJobs]: ['orderId', 'SK'], [tables.lifecycle]: ['operationId'],
    [tables.audit]: ['datePartition', 'sk'], [dispatchTables.offers]: ['orderId', 'SK'],
    [dispatchTables.driver]: ['driverId'], [dispatchTables.live]: ['driverId'],
    [tables.wallets]: ['walletId', 'sk'], [tables.ledger]: ['walletId', 'sk'],
    [tables.products]: ['productId'], [tables.categories]: ['categoryId'],
    'chat-sessions-staging':['sessionId'], 'staging-WalletNotifications':['eventId']};
  for (const [TableName, keys] of Object.entries(schemas)) {
    try {
      await client.send(new CreateTableCommand({
        TableName, BillingMode: 'PAY_PER_REQUEST',
        KeySchema: keys.map((name, index) => ({AttributeName: name, KeyType: index ? 'RANGE' : 'HASH'})),
        AttributeDefinitions: [...keys, ...(TableName === D ? ['businessId'] : [])]
          .map(name => ({AttributeName: name, AttributeType: 'S'})),
        ...(TableName === D ? {GlobalSecondaryIndexes:[{
          IndexName:'BusinessIdIndex',
          KeySchema:[{AttributeName:'businessId',KeyType:'HASH'}],
          Projection:{ProjectionType:'ALL'},
        }]} : {}),
      }));
    } catch (error) {
      if (error.name !== 'ResourceInUseException') throw error;
    }
  }

  for (const [key, value] of Object.entries({
    OFFERS_MULTI_BRANCH_CAMPAIGNS_ENABLED: 'true',
    OFFERS_CAMPAIGN_TERMS_REVISION_ENABLED: 'true',
    OFFERS_PRIVATE_CODES_ENABLED: 'true',
    OFFERS_GOODS_CAMPAIGN_BUDGET_ENABLED: 'true',
    OFFERS_OWNER_FUNDING_REQUESTS_ENABLED: 'true',
    POST_DELIVERY_GOODS_RETURNS_ENABLED: 'true',
    OFFERS_POST_PAYOUT_GOODS_REFUND_ENABLED: 'true',
    OFFERS_INDEPENDENT_FUNDING_REVIEW_ENABLED: 'false',
    PLATFORM_ENVIRONMENT: 'staging',
    FINANCIAL_SETTLEMENT_MODEL: 'FULL_CASH_AT_DELIVERY_V1',
    PLATFORM_WRITE_MODE: 'DIRECT',
    PLATFORM_DIRECT_OPERATOR_IDS: '11111111-1111-4111-8111-111111111111',
  })) {
    const original = process.env[key];
    process.env[key] = value;
    t.after(() => { if (original === undefined) delete process.env[key]; else process.env[key] = original; });
  }
  const suffix = randomUUID().slice(0, 8);
  const ownerId = 'owner-' + suffix, org = 'org-' + suffix;
  const k = 'karrada-' + suffix, m = 'mansour-' + suffix;
  const from = new Date(Date.now() - 3600000).toISOString();
  const to = new Date(Date.now() + 86400000).toISOString();
  const agreement = 'agreement-' + suffix;
  const agreementKey = 'COMMERCIAL_AGREEMENT#' + agreement;
  const zero = parseIqd('0');
  const rounding = {incrementIqd: 1, mode: 'TOWARD_ZERO'};
  const terms = {id: agreement, version: 1, merchantId: org, branchId: null,
    status: 'ACTIVE', effectiveFrom: from, effectiveTo: null, acceptedAt: from, approvedAt: from,
    commission: {kind: 'PERCENT', basis: 'AFTER_MERCHANT_DISCOUNT', fixed: null,
      rate: {numerator: 75, denominator: 1000}, rounding: 'TOWARD_ZERO', finalRounding: rounding},
    serviceFee: {kind: 'FIXED', basis: null, rate: null, fixed: zero, rounding: 'EXACT', finalRounding: rounding}};
  const agreementPayload = {terms, otherCharges: {merchant: zero, platform: zero, thirdParty: zero},
    allowedFundingPolicyIds: []};
  const termsHash = quoteHash(agreementPayload);
  await put(P, {pk: agreementKey, sk: 'CURRENT', status: 'ACTIVE', version: 1, termsHash});
  await put(P, {pk: agreementKey, sk: 'VERSION#1', termsHash, schemaVersion: 1, ...agreementPayload});
  await put(P, {pk: agreementKey, sk: 'ACCEPTANCE#1', subjectId: ownerId, status: 'ACCEPTED', termsHash, acceptedAt: from});
  await put(S, {pk: agreementKey, sk: 'APPROVAL#1', staffId: 'platform-admin', status: 'APPROVED', termsHash, approvedAt: from});
  await put(P, {pk: 'PERSON#' + ownerId, sk: 'ORGANIZATION#' + org, organizationId: org, subjectId: ownerId});
  const zone = 'zone-' + suffix, city = 'city-' + suffix, governorate = 'gov-' + suffix;
  await put(tables.regions, {regionId: zone, level: 3, parent_id: city, is_active: true});
  await put(tables.regions, {regionId: city, level: 2, parent_id: governorate, is_active: true});
  await put(tables.regions, {regionId: governorate, level: 1, is_active: true});
  for (const [businessId, businessName] of [[k, 'الكرادة'], [m, 'المنصور']]) {
    await put(B, {businessId, businessName, ownerId, cognitoUserId: ownerId, organizationId: org,
      status: 'approved', isActive: true, commercialAgreementId: agreement, commercialAgreementVersion: 1});
    await put(P, {pk: 'BRANCH#' + businessId, sk: 'MENU_VERSION#ACTIVE',
      publishedVersion: 'v1', businessId, productCount: 1});
    const productId = 'meal-' + businessId, categoryId = 'menu-' + businessId;
    const product = {productId, categoryId, businessId, name: 'وجبة اختبار', price: 20000, isAvailable: true};
    await put(tables.products, product);
    await put(tables.categories, {categoryId, businessId, isActive: true});
    for (const version of ['v1', 'v2']) {
      await put(P, {pk: 'BRANCH#' + businessId, sk: 'MENU_VERSION#' + version + '#PRODUCT#' + productId,
        version, product});
    }
  }
  const {ctx} = fixture();
  const manager = staff('platform-admin', 'platform_manager');
  manager.actor.roles.push('commercial_editor', 'commercial_approver');
  await put(S, {pk: 'EMPLOYEE#platform-admin', sk: 'PROFILE', ...manager.actor});
  Object.assign(ctx, {db, goodsFundingEnabled: true, employee: async () => manager.actor, now: () => new Date().toISOString()});
  const owner = {kind: 'OWNER', sub: ownerId};
  const staffAction = (principal, businessId, body) => call({ctx}, principal, {businessId, requestId: randomUUID(), ...body});

  await t.test('gift competes atomically for the last unit of the paid SKU', async () => {
    const productId = 'meal-' + k;
    const original = await get(tables.products, {productId});
    await put(tables.products, {...original, stock: 2});
    try {
      const pricing = createStagingOrderGoodsPricing({db});
      const paid = await pricing.price({branchId: k, items: [{productId, quantity: 1}]});
      const quote = await pricing.quoteGift(paid, {productId, minimumPaidIqd: 20000});
      assert.equal(quote.customerGoodsMinor, 20_000_000);
      assert.equal(quote.giftLine.referenceMinor, 20_000_000);
      assert.equal(quote.giftLine.netMinor, 0);
      assert.equal(quote.giftLine.unitPrice, 0);
      assert.equal(quote.giftLine.lineId, 'GIFT#' + productId);
      const {reserveProductInventory} = runtime('productInventory');
      const orders = [randomUUID(), randomUUID()].map(orderId => ({
        orderId, storeId: k, items: [{itemId: productId, quantity: 1}, quote.giftLine],
      }));
      const batches = await Promise.all(orders.map(async order => [
        ...await reserveProductInventory(db, order, [...paid.conditions, ...quote.conditions]),
        {Put: {TableName: tables.orders, Item: order, ConditionExpression: 'attribute_not_exists(orderId)'}},
      ]));
      assert.equal(batches[0].filter(op => op.Update?.TableName === tables.products).length, 1);
      const menuKey = {pk: 'BRANCH#' + k, sk: 'MENU_VERSION#ACTIVE'};
      const menu = await get(P, menuKey);
      const changedVersion = 'gift-stock-race';
      await put(P, {pk: menuKey.pk, sk: 'MENU_VERSION#' + changedVersion + '#PRODUCT#' + productId,
        version: changedVersion, product: original});
      await put(P, {...menu, publishedVersion: changedVersion});
      try {
        await assert.rejects(transact(batches[0]), {name: 'TransactionCanceledException'});
        await assert.rejects(pricing.quoteGift(paid, {productId, minimumPaidIqd: 20000}),
          /GIFT_PUBLISHED_MENU_REQUIRED/);
        assert.equal((await get(tables.products, {productId})).stock, 2);
      } finally {
        await put(P, menu);
      }
      assert.equal((await get(P, menuKey)).publishedVersion, menu.publishedVersion);
      const results = await Promise.allSettled(batches.map(transact));
      assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
      assert.equal(results.find(result => result.status === 'rejected').reason.name, 'TransactionCanceledException');
      for (const [index, order] of orders.entries()) {
        const saved = await get(tables.orders, {orderId: order.orderId});
        const reservation = await get(P, {pk: 'BRANCH#' + k, sk: 'INVENTORY_RESERVATION#' + order.orderId});
        if (results[index].status === 'fulfilled') {
          assert.equal(saved.items.filter(line => line.lineId === quote.giftLine.lineId).length, 1);
          assert.deepEqual(reservation.lines, [{productId, quantity: 2}]);
        } else {
          assert.equal(saved, undefined);
          assert.equal(reservation, undefined);
        }
      }
      assert.equal((await get(tables.products, {productId})).stock, 0);
    } finally {
      await put(tables.products, original);
    }
  });

  async function merchant(method, input, actor = {sub: ownerId, ownerId, businessId: k}, query = {}) {
    const result = await merchantRequestContext.run(actor, () => authorizedHandler(db, {
      path: '/discounts', httpMethod: method, queryStringParameters: {view: 'campaigns', businessId: k, ...query},
      ...(input ? {body: JSON.stringify(input)} : {}),
    }));
    return {status: result.statusCode, ...JSON.parse(result.body)};
  }
  const read = async id => {
    const result = await merchant('GET');
    if (result.status !== 200) await (await createCampaignService(db, ownerId, k)).list();
    assert.equal(result.status, 200, JSON.stringify(result));
    return result.campaigns.find(row => row.id === id);
  };
  const draft = (shared, usageLimit, perCustomerLimit) => ({
    action: 'CREATE', title: 'حملة الفرعين', requestId: randomUUID(), type: 'percentage',
    value: 15, maxDiscountIqd: 3000, validFrom: from, validTo: to, usageLimit, perCustomerLimit,
    merchantCapIqd: 90000, platformCapIqd: shared ? 60000 : 0,
    branches: [{businessId: k, merchantIqd: 54000, platformIqd: shared ? 36000 : 0, itemIds: []},
      {businessId: m, merchantIqd: 36000, platformIqd: shared ? 24000 : 0, itemIds: []}],
  });
  const branches = campaign => Object.fromEntries(campaign.branches.map(row => [row.businessId, row]));
  const action = (campaign, command, selected, extra = {}) => ({
    action: command, id: campaign.id, requestId: randomUUID(), ...extra,
    branches: selected.map(branch => ({
      businessId: branch.businessId, review: command.startsWith('END') ? branch.endReview : branch.review,
    })),
  });
  async function apply(input) {
    const result = await merchant('POST', input);
    assert.equal(result.status, 200, JSON.stringify(result));
    return result;
  }

  await t.test('one private code is claimed once for all branches without changing their allocations', async () => {
    const code = 'PAIR-' + randomUUID().slice(0,8).toUpperCase();
    const created = await apply({...draft(false, 10, 1), privateCode:code.toLowerCase()});
    const campaign = await read(created.id);
    for (const child of campaign.branches) {
      const row = await get(D,{discountId:child.discountId});
      assert.equal(row.privateCode,code);
      assert.equal(row.campaignGroupId,created.id);
      assert.equal(row.selfBudgetIqd,child.merchantIqd);
    }
    const claim = await get('staging-PlatformStaff',{pk:'OFFER_CODE#'+code,sk:'OWNER'});
    assert.equal(claim.offerId,'MERCHANT#'+created.id);
    const duplicate = await merchant('POST',{...draft(false,10,1),privateCode:code});
    assert.equal(duplicate.status,409);
    assert.equal(duplicate.code,'OFFER_CODE_IN_USE');
  });

  async function findDelegatedOffer(execute, scope, discountId) {
    let cursor;
    do {
      const page=await execute(db,scope,{action:'discounts_list',...(cursor?{cursor}:{})});
      const offer=page.discounts.find(row=>row.discountId===discountId);
      if(offer)return offer;
      cursor=page.nextCursor;
    }while(cursor);
  }

  await t.test('delegated budget and extension keep existing reservations and honor branch and grant revocation', async () => {
    const {execute, revision} = require('../functions/auth/branch_device_discounts');
    const delegation = require('../functions/shared/offer-spending-delegation');
    const subjectId = 'manager-' + suffix;
    const memberKey = {pk: 'BRANCH#' + k, sk: 'MEMBER#' + subjectId};
    const grantKey = delegation.keyFor(ownerId, subjectId);
    const endsAt = new Date(Date.now() + 4 * 86400000).toISOString();
    const scope = {
      b: {businessId: k, ownerId}, s: {subjectId}, m: {role: 'MANAGER', version: 1},
      authorization: {permissions: ['discounts.read', 'discounts.edit', 'discounts.activate'], policy: {version: 1}},
      common: [{ConditionCheck: {TableName: P, Key: memberKey,
        ConditionExpression: '#v=:v', ExpressionAttributeNames: {'#v':'version'},
        ExpressionAttributeValues: {':v':1}}}],
    };
    await put(P, {...memberKey, version: 1});
    const grant = {...grantKey, ownerId, subjectId, status: 'ACTIVE', version: 1,
      committedIqd: 0, branchIds: [k], actions: ['PUBLISH', 'INCREASE_BUDGET', 'EXTEND'],
      startsAt: from, endsAt, perOrderIqd: 1500, perCampaignIqd: 8000, totalIqd: 9000};
    await put(P, grant);
    const discountId = 'delegated-' + suffix;
    const row = {discountId, businessId: k, title: 'عرض اختبار التفويض', description: '',
      type: 'fixedAmount', value: 1000, applicability: 'allItems', minimum_order_amount: 0,
      valid_from: from, valid_to: to, status: 'inactive', version: 1, selfBudgetIqd: 4000};
    await put(D, row);
    const budgetScope = budget.selfScope(k, discountId);
    const ledgerKey = budget.keyFor(budgetScope.policyId);
    const ledger = budget.initialize({...budgetScope, id: budgetScope.policyId, version: 1},
      {merchantIqd: 4000, platformIqd: 0}, from);
    await put(P, ledger);
    const current = () => get(D, {discountId});
    const command = async (action, data) => ({
      action, requestId: randomUUID(), discountId, baseRevision: revision(await current()), ...data,
    });
    await execute(db, scope, await command('discounts_status', {active: true}));
    await transact([budget.movement(P, ledger, budgetScope, 'RESERVE',
      {merchantIqd: 4000, platformIqd: 0}, from)]);
    const listed=await findDelegatedOffer(execute,scope,discountId);
    assert.ok(listed, 'The delegated offer must become visible in the branch index');
    assert.equal(listed.budgetIncreaseLimitIqd, 8000);
    assert.equal(listed.extensionLimit, endsAt);
    await assert.rejects(execute(db, scope, await command('discounts_increase_budget',
      {budgetIqd: 8001})), /OFFER_SPENDING_LIMIT_EXCEEDED/);
    const increase = await command('discounts_increase_budget', {budgetIqd: 6000});
    await assert.rejects(execute(db, {...scope, b: {...scope.b, businessId: m}}, increase), /DISCOUNT_UNAVAILABLE/);
    const race = await Promise.allSettled([
      execute(db, scope, increase),
      execute(db, scope, {...increase, requestId: randomUUID(), budgetIqd: 6500}),
    ]);
    assert.equal(race.filter(result => result.status === 'fulfilled').length, 1);
    const latest = await current();
    assert.ok([6000,6500].includes(latest.selfBudgetIqd));
    if (latest.selfBudgetIqd === 6000) assert.equal((await execute(db, scope, increase)).replayed, true);
    const saved = await get(P, ledgerKey);
    assert.equal(saved.merchant.allocatedIqd, latest.selfBudgetIqd);
    assert.equal(saved.merchant.reservedIqd, 4000);
    assert.equal(saved.platform.allocatedIqd, 0);
    assert.equal((await get(P, grantKey)).committedIqd, latest.selfBudgetIqd);
    const end = new Date(Date.now() + 2 * 86400000).toISOString();
    await execute(db, scope, await command('discounts_extend', {validTo: end}));
    const extended = await current();
    assert.equal(extended.valid_to, end);
    assert.equal(extended.validTo, end);
    assert.equal(extended.selfBudgetIqd, latest.selfBudgetIqd);
    assert.deepEqual(await get(P, ledgerKey), saved);
    const live = await get(P, grantKey);
    await put(P, {...live, status: 'REVOKED', version: live.version + 1});
    await assert.rejects(execute(db, scope, await command('discounts_increase_budget',
      {budgetIqd: 7000})), /OWNER_FINANCIAL_AUTHORIZATION_REQUIRED/);
    await put(P, {...memberKey, version: 2});
    await assert.rejects(execute(db, scope, {action: 'discounts_list'}), /VERSION_OR_STATE_CONFLICT/);
  });

  await t.test('a manager extends only the delegated self-funded branch of a campaign', async () => {
    const {execute, revision} = require('../functions/auth/branch_device_discounts');
    const groupId = (await apply(draft(false, 100, 1))).id;
    const campaign = await read(groupId);
    await apply(action(campaign, 'PUBLISH', campaign.branches));
    const byBranch = branches(await read(groupId));
    const discountId = byBranch[k].discountId;
    const subjectId = 'extension-manager-' + suffix;
    const endsAt = new Date(Date.now() + 4 * 86400000).toISOString();
    await put(P, {pk: 'PERSON#' + ownerId, sk: 'OFFER_SPEND#' + subjectId,
      ownerId, subjectId, status: 'ACTIVE', version: 1, committedIqd: 0,
      branchIds: [k], actions: ['EXTEND'], startsAt: from, endsAt,
      perOrderIqd: 3000, perCampaignIqd: 54000, totalIqd: 54000});
    const scope = {b: await get(B,{businessId:k}), s:{subjectId}, m:{role:'MANAGER'},
      authorization:{permissions:['discounts.read','discounts.edit'],policy:{version:1}},
      common:[{ConditionCheck:{TableName:B,Key:{businessId:k},
        ConditionExpression:'ownerId=:owner',ExpressionAttributeValues:{':owner':ownerId}}}]};
    const child=await get(D,{discountId});
    const ledgerKey=budget.keyFor(budget.selfScope(k,discountId).policyId);
    const before=await get(P,ledgerKey);
    const listed=await findDelegatedOffer(execute,scope,discountId);
    assert.equal(listed?.extensionLimit,endsAt);
    const validTo=new Date(Date.now()+2*86400000).toISOString();
    await execute(db,scope,{action:'discounts_extend',requestId:randomUUID(),discountId,baseRevision:revision(child),validTo});
    const extended=branches(await read(groupId));
    assert.equal(extended[k].validTo,validTo);
    assert.equal(extended[m].validTo,to);
    assert.deepEqual(await get(P,ledgerKey),before);
  });

  let connectedCampaign;
  let connectedBuyGet;
  let connectedFirstOrder;
  const weeklyTemplates = [
    {key:'lunch', title:'غداء أيام العمل من Flutter', days:[1,2,3,4,7],
      startMinute:720, endMinute:960, utcHour:12, discountIqd:3000, commissionIqd:2775,
      settlement:'selfFundedPercentage'},
    {key:'night', title:'ليالي الخميس من Flutter', days:[4],
      startMinute:1320, endMinute:120, utcHour:22, discountIqd:6000, commissionIqd:2550,
      settlement:'thursdayNight'},
  ];
  let publishedBuyGet;
  let publishedBundle;
  let publishedGift;
  const buyGetCode = 'THIRD-' + suffix;
  let runOwnerFlutter;
  let acceptedInFlutter;
  const publishRequests = [];
  if (process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER) {
    const ownerToken = randomUUID();
    const bridge = createServer(async (request, response) => {
      try {
        if (request.headers.authorization !== 'Bearer ' + ownerToken) {
          response.writeHead(403).end('{}');
          return;
        }
        if (request.url === '/businesses' && request.method === 'GET') {
          const businesses = await Promise.all([k, m].map(businessId => get(B, {businessId})));
          response.writeHead(200).end(JSON.stringify({businesses}));
          return;
        }
        const url = new URL(request.url, 'http://127.0.0.1');
        if (!['/campaigns', '/commercial-agreements'].includes(url.pathname) ||
            !['GET', 'POST'].includes(request.method)) {
          response.writeHead(404).end('{}');
          return;
        }
        const chunks = [];
        for await (const chunk of request) chunks.push(chunk);
        const input = request.method === 'POST'
          ? JSON.parse(Buffer.concat(chunks))
          : Object.fromEntries(url.searchParams);
        if (url.pathname === '/commercial-agreements') {
          const result = await service(ctx, owner, request.method, input);
          if (input.action === 'ACCEPT_FUNDING') {
            if (!acceptedInFlutter) {
              acceptedInFlutter = {input, result, attempts: 1};
              response.writeHead(503).end(JSON.stringify({code: 'LOCAL_RESPONSE_LOST'}));
              return;
            }
            assert.deepEqual(input, acceptedInFlutter.input);
            acceptedInFlutter = {input, result, attempts: acceptedInFlutter.attempts + 1};
          }
          response.writeHead(200).end(JSON.stringify(result));
          return;
        }
        const result = await merchant(request.method, request.method === 'POST' ? input : undefined,
          undefined, Object.fromEntries(url.searchParams));
        if (input.action === 'PUBLISH') publishRequests.push({input, result});
        response.writeHead(result.status).end(JSON.stringify(result));
      } catch {
        response.writeHead(500).end('{}');
      }
    });
    await new Promise((ready, reject) => {
      bridge.once('error', reject);
      bridge.listen(0, '127.0.0.1', ready);
    });
    t.after(async () => {
      bridge.closeAllConnections();
      await new Promise(resolve => bridge.close(resolve));
    });
    runOwnerFlutter = async (defines = []) => {
      try {
        await promisify(execFile)(process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER, [
          'test', '--no-pub', '-r', 'expanded',
          '--dart-define=WIZZ_CAMPAIGN_OWNER_LOCAL_PORT=' + bridge.address().port,
          '--dart-define=WIZZ_CAMPAIGN_OWNER_LOCAL_TOKEN=' + ownerToken,
          ...defines.map(value => '--dart-define=' + value),
          'test/multi_branch_campaign_owner_connected_test.dart',
        ], {cwd: resolve(__dirname, '../../frontend'), timeout: 90_000});
      } catch (error) {
        throw Error(error.stdout || error.message);
      }
    };
  }
  if (runOwnerFlutter && !revisionAcceptance) {
    await runOwnerFlutter();
    const rows = (await merchant('GET')).campaigns;
    const created = rows.find(row => row.title === 'حملة محفوظة من Flutter');
    assert.ok(created);
    assert.deepEqual(created.branches.map(row => [row.businessId, row.merchantIqd]),
      [[k, 54000], [m, 36000]]);
    assert.equal(created.activeBranches, 0);
    connectedCampaign = created;
    assert.deepEqual(created.branches.map(row => row.itemIds), [['meal-' + k], ['meal-' + m]]);
    if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
      await runOwnerFlutter(['WIZZ_CAMPAIGN_FIRST_ORDER=true']);
      connectedFirstOrder = (await merchant('GET')).campaigns.find(row => row.title === 'ترحيب بأول طلب من Flutter');
      assert.ok(connectedFirstOrder);
      assert.equal(connectedFirstOrder.firstOrderAtOrganization,true);
      assert.equal(connectedFirstOrder.activeBranches,0);
      for (const template of weeklyTemplates) {
        await runOwnerFlutter(['WIZZ_CAMPAIGN_WEEKLY=' + template.key]);
        const campaigns = (await merchant('GET')).campaigns;
        template.campaign = campaigns.find(row => row.title === template.title);
        assert.ok(template.campaign);
        assert.equal(template.campaign.activeBranches,0);
      }
    }
    const originalFlag = process.env.OFFERS_BUY_GET_ENABLED;
    process.env.OFFERS_BUY_GET_ENABLED = 'true';
    try {
      await runOwnerFlutter(['OFFERS_BUY_GET_ENABLED=true', 'WIZZ_CAMPAIGN_BUY_GET_CODE=' + buyGetCode]);
      connectedBuyGet = (await merchant('GET')).campaigns.find(row => row.title === 'الثالث مجانًا من Flutter');
      assert.ok(connectedBuyGet);
      assert.equal(connectedBuyGet.buyGet.maxGroups,1);
      assert.deepEqual(connectedBuyGet.branches.map(row => row.itemIds), [['meal-' + k], ['meal-' + m]]);
    } finally {
      if (originalFlag === undefined) delete process.env.OFFERS_BUY_GET_ENABLED;
      else process.env.OFFERS_BUY_GET_ENABLED = originalFlag;
    }
    if (process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR)
      writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR, 'campaign-owner-connected.json'),
        JSON.stringify({id: created.id, branches: created.branches.map(({businessId, discountId}) => ({businessId, discountId}))}, null, 2));
  }

  assert.deepEqual((await merchant('GET',undefined,undefined,{menuBranchId:m})).items,
    [{productId:'meal-'+m,name:'وجبة اختبار'}]);
  const foreignMenu=await merchant('GET',undefined,undefined,{menuBranchId:'foreign-'+suffix});
  assert.equal(foreignMenu.status,403);
  assert.equal(foreignMenu.items,undefined);
  const frequentCode = 'FREQUENT-' + suffix;
  const audienceTemplates = [
    {audience:'lapsed_v1', title:'عودة بطعم أحلى من Flutter', historyDays:[61], rejectionDays:[59],
      productPrefix:'meal-', minimum:18000, discountIqd:3000, commissionIqd:2775, settlement:'selfFundedPercentage'},
    {audience:'frequent_v1', title:'مكافأة الزبائن المتكررين من Flutter', historyDays:[2,10,20], rejectionDays:[2,10],
      productPrefix:'drink-', code:frequentCode, discountIqd:10000, commissionIqd:2250, settlement:'frequentDrinks'},
  ];
  if (customerFlutter && !revisionAcceptance) {
    for (const businessId of [k,m]) {
      const productId = 'drink-' + businessId;
      const meal = await get(tables.products,{productId:'meal-'+businessId});
      const product = {...meal,productId,name:'مشروب اختبار'};
      await put(tables.products,product);
      await put(P,{pk:'BRANCH#'+businessId,sk:'MENU_VERSION#v1#PRODUCT#'+productId,version:'v1',product});
      const key = {pk:'BRANCH#'+businessId,sk:'MENU_VERSION#ACTIVE'};
      const menu = await get(P,key);
      await put(P,{...menu,productCount:menu.productCount+1});
    }
    for (const template of audienceTemplates) {
      await runOwnerFlutter(['WIZZ_CAMPAIGN_AUDIENCE='+template.audience,
        ...(template.code ? ['WIZZ_CAMPAIGN_FREQUENT_CODE='+template.code] : [])]);
      template.campaign = (await merchant('GET')).campaigns.find(row => row.title === template.title);
      assert.ok(template.campaign);
      assert.equal(template.campaign.activeBranches,0);
    }
  }

  const pricing = createStagingCommercialSource({db, enableFullCash: true});
  const products = createStagingOrderGoodsPricing({db});
  await t.test('self-funded gift commits stock and budget, then cancellation releases campaign usage once', async t => {
    for (const [key, value] of Object.entries({ENVIRONMENT:'staging', OFFERS_MERCHANT_GIFT_ENABLED:'true',
      COMMERCIAL_PRICING_MODE:'REQUIRED', FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'})) {
      const previous = process.env[key];
      process.env[key] = value;
      t.after(() => { if (previous === undefined) delete process.env[key]; else process.env[key] = previous; });
    }
    const productId = 'gift-meal-' + k;
    const original = {...await get(tables.products, {productId: 'meal-' + k}), productId};
    for (const version of ['v1', 'v2']) {
      await put(P, {pk: 'BRANCH#' + k, sk: 'MENU_VERSION#' + version + '#PRODUCT#' + productId,
        version, product: original});
    }
    await put(tables.products, {...original, stock: 2});
    try {
      const code = 'GIFT-' + suffix;
      const publish = {
        title: 'هدية مع الوجبة', type: 'fixedAmount', value: 1, applicability: 'allItems',
        validFrom: from, validTo: to, selfBudgetIqd: 20000, clientRequestId: randomUUID(),
        privateCode: code, usageLimit: 2, gift: {version: 1, productId, minimumPaidIqd: 20000},
      };
      const createOffer = body => merchant('POST', body, undefined, {view: undefined});
      assert.equal((await createOffer({...publish, privateCode: undefined})).status, 400);
      assert.equal((await createOffer({...publish, selfBudgetIqd: 19999})).code, 'INVALID_GOODS_CAMPAIGN_BUDGET');
      await put(tables.products, {...original, stock: 0});
      assert.equal((await createOffer(publish)).code, 'GIFT_PRODUCT_UNAVAILABLE');
      await put(tables.products, {...original, stock: 2});
      const created = await createOffer(publish);
      assert.equal(created.status, 201, JSON.stringify(created));
      const campaign = created.discount;
      const {discountId} = campaign;
      publishedGift = {discountId, code, productId};
      const scope = budget.selfScope(k, discountId);
      const ledgerKey = budget.keyFor(scope.policyId);
      await put(tables.products, {...original, stock: 0});
      assert.equal((await createOffer(publish)).discount.discountId, discountId);
      assert.equal((await createOffer({...publish, title: 'شروط مختلفة'})).status, 409);
      await put(tables.products, {...original, stock: 2});
      const items = [{productId, quantity: 1}];
      const goods = await products.price({branchId: k, items});
      const timestamp = Date.now();
      const input = {
        orderId: randomUUID(), branchId: k, items, tip: zero,
        quote: {createdAt: new Date(timestamp - 1000).toISOString(),
          expiresAt: new Date(timestamp + 60000).toISOString(), deliveryFeeMinor: 0,
          origin: {latitude: 32, longitude: 44}, destination: {latitude: 32.01, longitude: 44.01},
          destinationRegionId: zone},
        discount: null,
      };
      const regular = await pricing.prepare(input);
      const userSub = 'gift-customer-' + suffix;
      const identity = {sub:userSub,userId:userSub};
      const checkout = {db, branchId:k, merchantOfferCode:code, subtotal:20000000,
        items:catalogItems(goods), allocationFingerprint:goods.fingerprint, pricedGoods:goods,
        deliveryFee:0, identity, customer:await customerState(db,identity)};
      let preview;
      const menuReads = [];
      try {
        preview = await resolveDiscount({...checkout, preview:true, db:{
          async send(command) {
            const result = await db.send(command);
            if (command.input.Key?.sk === 'MENU_VERSION#ACTIVE')
              menuReads.push({key:command.input.Key, table:command.input.TableName, version:result.Item?.publishedVersion});
            return result;
          },
        }});
      } catch (error) {
        const menuKey = {pk:'BRANCH#' + k, sk:'MENU_VERSION#ACTIVE'};
        const paidVersion = goods.conditions.find(op => op.ConditionCheck.Key.sk === menuKey.sk)
          ?.ConditionCheck.ExpressionAttributeValues[':version'];
        const activeMenu = await get(P, menuKey);
        throw Error(`${error.message} (paid menu: ${paidVersion}, current menu: ${activeMenu?.publishedVersion}, reads: ${JSON.stringify(menuReads)})`,
          {cause:error});
      }
      assert.equal(preview.amount, 0);
      assert.equal(preview.merchantGift.itemId, productId);
      await assert.rejects(resolveDiscount({...checkout, discountId, merchantOfferCode:undefined}),
        /DISCOUNT_UNAVAILABLE/);
      const offer = await resolveDiscount({...checkout, discountId, orderId:input.orderId});
      const discount = {campaign:offer.campaign, snapshot:offer.snapshot, allocation:offer.allocation};
      await assert.rejects(pricing.prepare({...input, discount: {...discount,
        snapshot: {...discount.snapshot, amount: 1000}}}), /OFFER_GIFT_PRICE_CHANGED/);
      await assert.rejects(pricing.prepare({...input, discount: {...discount,
        campaign: {...campaign, requiresSharedFunding: true}}}), /OFFER_GIFT_UNAVAILABLE/);
      const prepared = await pricing.prepare({...input, discount});
      assert.deepEqual(prepared.calculation.customerTotal, regular.calculation.customerTotal);
      assert.deepEqual(prepared.calculation.merchantPayableOnSuccessfulDelivery,
        regular.calculation.merchantPayableOnSuccessfulDelivery);
      assert.notEqual(prepared.digest, regular.digest);
      const unit = prepared.goodsDiscountAllocation.groups.find(line => line.lineId === 'GIFT#' + productId);
      assert.equal(unit.customerIqd, 0);
      assert.equal(unit.merchantIqd, 20000);
      assert.equal(unit.platformIqd, 0);
      assert.equal(prepared.funding.campaignBudget.policyId, scope.policyId);
      const calculate = runtime('orderCommercialPricing').calculateOrderCommercialPricing;
      const grossBased = {...terms, commission: {...terms.commission, basis: 'GOODS_GROSS'},
        serviceFee: {...terms.commission, basis: 'GOODS_GROSS'}};
      const withGift = calculate({schemaVersion: 1, at: input.quote.createdAt, branchId: k, merchantId: org,
        agreement: grossBased, goodsGross: parseIqd('40000'), goodsDiscounts: [{id: discountId, version: 1,
          target: 'GOODS', amount: parseIqd('20000'), merchantShare: parseIqd('20000'), platformShare: zero}],
        merchantGift: {discountId, reference: parseIqd('20000')}, paymentMethod: 'COD',
        customerDeliveryFee: zero, driverTip: zero, merchantOtherCharges: zero, platformOtherCharges: zero,
        thirdPartyOtherCharges: zero});
      assert.equal(withGift.commission.amount.minorAmount, 1500000);
      assert.equal(withGift.serviceFee.amount.minorAmount, 1500000);
      const order = {orderId:input.orderId, storeId:k, status:'pending', userSub, offerSnapshot:offer.snapshot,
        offerUsageReservation:{schemaVersion:1,userSub,accountReserved:false,customerReserved:false,
          campaign:{id:discountId,source:'MERCHANT',createdAt:campaign.created_at}},
        items:[{itemId:productId, quantity:1},prepared.merchantGift.line]};
      const operations = await runtime('productInventory').reserveProductInventory(db, order, [...offer.operations,...prepared.operations]);
      await transact([...operations, {Put: {TableName: tables.orders,
        Item: order, ConditionExpression: 'attribute_not_exists(orderId)'}}]);
      assert.equal((await get(P, ledgerKey)).merchant.reservedIqd, 20000);
      assert.equal((await get(tables.products, {productId})).stock, 0);
      await put(tables.products, {...original, stock: 2});
      await assert.rejects(pricing.prepare({...input, orderId: randomUUID(), discount}),
        /GOODS_CAMPAIGN_BUDGET_EXHAUSTED/);
      assert.equal((await get(tables.products, {productId})).stock, 2);
      const saved = await get(tables.orders,{orderId:input.orderId});
      const timestampAtCancel = new Date().toISOString();
      const released = await prepareOfferUsageRelease(db,saved,timestampAtCancel);
      const pin = prepared.funding.campaignBudget;
      const cancellation = [
        ...await resolveGoodsCampaignBudget(db,pin,pin,k,'RELEASE',timestampAtCancel,
          undefined,{orderId:input.orderId}), ...released.operations,
        {Put:{TableName:tables.orders,Item:{...saved,status:'cancelled',...released.fields},...offerUsageOrderFence(saved)}},
      ];
      await transact(cancellation);
      await assert.rejects(transact(cancellation),{name:'TransactionCanceledException'});
      assert.equal((await get(D,{discountId})).usage_count,0);
      const balance = await get(P,ledgerKey);
      assert.equal(balance.merchant.reservedIqd,0);
      assert.equal(balance.merchant.consumedIqd,0);
      const oneDay = new Date(Date.parse(timestampAtCancel)+10800000).toISOString().slice(0,10);
      const bookedDay = new Date(timestamp+10800000).toISOString().slice(0,10);
      const query = {view:'budget-movements', id:discountId, source:'self', from:bookedDay, to:oneDay};
      const ledgerView = await merchant('GET',undefined,undefined,query);
      assert.equal(ledgerView.status,200,JSON.stringify(ledgerView));
      assert.deepEqual(ledgerView.items.map(row=>[row.operation,row.orderId,row.merchantIqd,row.platformIqd]),
        [['RELEASE',input.orderId,20000,0],['RESERVE',input.orderId,20000,0]]);
      const foreignBranch={sub:ownerId,ownerId,businessId:m};
      assert.equal((await merchant('GET',undefined,foreignBranch,{...query,businessId:m})).status,404);
      const manager={sub:'manager-'+suffix,ownerId,businessId:k};
      assert.equal((await merchant('GET',undefined,manager,query)).status,403);
    } finally {
      await put(tables.products, original);
    }
  });
  await t.test('meal bundle prices one complete group and binds its unit allocation to checkout', async t => {
    for (const [key, value] of Object.entries({ENVIRONMENT:'staging',OFFERS_MEAL_BUNDLE_ENABLED:'true',OFFERS_STUDIO_DRAFTS_ENABLED:'true',
      COMMERCIAL_PRICING_MODE:'REQUIRED', FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'})) {
      const previous = process.env[key];
      process.env[key] = value;
      t.after(() => { if (previous === undefined) delete process.env[key]; else process.env[key] = previous; });
    }
    const sideId = 'side-' + k;
    const upgradeId = 'premium-side-' + k;
    const mainId = 'meal-' + k;
    const publishedMenu = await get(P, {pk:'BRANCH#' + k,sk:'MENU_VERSION#ACTIVE'});
    const side = {productId:sideId,categoryId:'menu-' + k,businessId:k,price:10000,
      name:'طبق جانبي اختباري',isAvailable:true};
    await put(tables.products, side);
    const upgrade = {...side,productId:upgradeId,price:15000};
    await put(tables.products, upgrade);
    for (const product of [side,upgrade]) {
      await put(P, {pk:publishedMenu.pk,sk:'MENU_VERSION#' + publishedMenu.publishedVersion + '#PRODUCT#' + product.productId,
        version:publishedMenu.publishedVersion,product});
    }
    const code = 'MEAL-' + suffix;
    const terms = {title:'وجبة بسعر خاص',type:'fixedAmount',calculationMode:'order',
      applicability:'allItems',value:1,validFrom:from,validTo:to,privateCode:code,clientRequestId:randomUUID(),
      selfBudgetIqd:13000,mealBundle:{version:1,priceIqd:20000,
        components:[{productId:mainId,quantity:1},{productId:sideId,quantity:1,
          alternatives:[{productId:upgradeId,upgradeIqd:2000}]}]}};
    const draftId = randomUUID();
    const draftValues = {title:terms.title,type:'fixedAmount',scope:'allItems',
      items:[],categories:[],from,to,value:'',minimum:'',usageLimit:'',customerLimit:'',cap:'',
      selfBudgetIqd:'10000',requiresSharedFunding:false,savePausedOffer:false,perItem:false,mealBundle:terms.mealBundle};
    const savedDraft = await merchant('POST',{action:'SAVE',id:draftId,version:0,terms:draftValues},
      undefined,{view:'drafts'});
    assert.equal(savedDraft.status,200,JSON.stringify(savedDraft));
    const restored = (await merchant('GET',undefined,undefined,{view:'drafts'})).drafts.find(row=>row.id===draftId);
    assert.deepEqual(restored.terms.mealBundle,savedDraft.draft.terms.mealBundle);
    const foreignDrafts = await merchant('GET',undefined,{sub:ownerId,ownerId,businessId:m},{view:'drafts'});
    assert.ok(foreignDrafts.drafts.every(row=>row.id!==draftId));
    const requestPreview = () => merchantRequestContext.run({sub:ownerId,ownerId,businessId:k},
      ()=>authorizedHandler(db,{path:'/discounts/validate-discount',httpMethod:'POST',
        body:JSON.stringify({previewTerms:terms,items:terms.mealBundle.components})}));
    const previewed = await requestPreview();
    assert.equal(previewed.statusCode,200,previewed.body);
    assert.equal(JSON.parse(previewed.body).mealBundleMaximumDiscountMinor,13000000);
    terms.mealBundleReview = JSON.parse(previewed.body).mealBundleReview;
    const publish = data=>merchant('POST',data,undefined,{view:undefined});
    assert.equal((await publish({...terms,privateCode:undefined})).status,400);
    assert.equal((await publish({...terms,mealBundleReview:'old-review'})).code,'OFFER_MEAL_BUNDLE_REVIEW_CHANGED');
    const upgradeMenuKey = {pk:publishedMenu.pk,
      sk:'MENU_VERSION#' + publishedMenu.publishedVersion + '#PRODUCT#' + upgradeId};
    const originalUpgrade = await get(P,upgradeMenuKey);
    await put(P,{...originalUpgrade,product:{...upgrade,price:15250}});
    assert.equal((await publish(terms)).code,'OFFER_MEAL_BUNDLE_REVIEW_CHANGED');
    await put(P,originalUpgrade);
    assert.equal((await publish({...terms,selfBudgetIqd:12999})).code,'INVALID_GOODS_CAMPAIGN_BUDGET');
    const created = await publish(terms);
    assert.equal(created.status,201,JSON.stringify(created));
    const id = created.discount.discountId;
    const scope = budget.selfScope(k,id);
    publishedBundle = {discountId:id, code, sideId};
    const reversedComponents = {...terms,mealBundle:{...terms.mealBundle,components:[...terms.mealBundle.components].reverse()}};
    assert.equal((await publish(reversedComponents)).discount.discountId,id);
    const identity = {sub:'meal-' + suffix,userId:'meal-' + suffix};
    const items = [{productId:mainId,quantity:2},{productId:sideId,quantity:1}];
    const goods = await products.price({branchId:k,items});
    const args = {db,branchId:k,merchantOfferCode:code,identity,customer:await customerState(db,identity),
      subtotal:goods.goodsGross.minorAmount,items:catalogItems(goods),deliveryFee:0,
      allocationFingerprint:goods.fingerprint,pricedGoods:goods};
    const preview = await resolveDiscount({...args,preview:true});
    assert.equal(preview.amount,10000000);
    assert.deepEqual(preview.lines.map(line=>line.savingsFils),[6667000,3333000]);
    const orderId = randomUUID();
    const offer = await resolveDiscount({...args,discountId:id,orderId});
    const quote = {createdAt:new Date().toISOString(),expiresAt:new Date(Date.now()+60000).toISOString(),
      deliveryFeeMinor:0,origin:{latitude:32,longitude:44},destination:{latitude:32.01,longitude:44.01},
      destinationRegionId:zone};
    const request = {orderId,branchId:k,items,quote,tip:zero};
    const discount = {campaign:offer.campaign,snapshot:offer.snapshot,allocation:offer.allocation};
    const upgradedItems = [{productId:mainId,quantity:1},{productId:upgradeId,quantity:1}];
    const upgraded = await products.price({branchId:k,items:upgradedItems});
    const upgradedOffer = await resolveDiscount({...args,discountId:id,orderId,
      items:catalogItems(upgraded),subtotal:upgraded.goodsGross.minorAmount,
      allocationFingerprint:upgraded.fingerprint,pricedGoods:upgraded});
    assert.equal(upgradedOffer.amount,13000000);
    const upgradedOrder = await pricing.prepare({...request,items:upgradedItems,
      discount:{campaign:upgradedOffer.campaign,snapshot:upgradedOffer.snapshot,allocation:upgradedOffer.allocation}});
    assert.deepEqual(upgradedOrder.goodsDiscountAllocation.groups.map(line=>line.customerIqd),[12571,9429]);
    const prepared = await pricing.prepare({...request,discount});
    assert.equal(prepared.goodsDiscountAllocation.discountIqd,10000);
    assert.deepEqual(prepared.goodsDiscountAllocation.groups.filter(line=>line.lineId===mainId)
      .map(line=>[line.firstUnit,line.customerIqd]),[[1,13333],[2,20000]]);
    await assert.rejects(pricing.prepare({...request,discount:{...discount,
      allocation:{...discount.allocation,weights:[]}}}),/OFFER_MEAL_BUNDLE_PRICE_CHANGED/);
    const order = {orderId,storeId:k,status:'pending',userSub:identity.sub,offerSnapshot:offer.snapshot,
      offerUsageReservation:{schemaVersion:1,userSub:identity.sub,accountReserved:false,
        customerReserved:false,campaign:{id,source:'MERCHANT',createdAt:created.discount.created_at}}};
    await transact([...offer.operations,...prepared.operations,prepared.branchCondition,
      {Put:{TableName:tables.orders,Item:order,ConditionExpression:'attribute_not_exists(orderId)'}}]);
    const key = budget.keyFor(scope.policyId);
    assert.equal((await get(P,key)).merchant.reservedIqd,10000);
    assert.equal((await get(D,{discountId:id})).usage_count,1);
    const saved = await get(tables.orders,{orderId});
    const canceledAt = new Date().toISOString();
    const usage = await prepareOfferUsageRelease(db,saved,canceledAt);
    const pin = prepared.funding.campaignBudget;
    const cancellation = [...await resolveGoodsCampaignBudget(db,pin,pin,k,'RELEASE',canceledAt),
      ...usage.operations,{Put:{TableName:tables.orders,Item:{...saved,status:'cancelled',...usage.fields},
        ...offerUsageOrderFence(saved)}}];
    await transact(cancellation);
    await assert.rejects(transact(cancellation),{name:'TransactionCanceledException'});
    assert.equal((await get(P,key)).merchant.reservedIqd,0);
    assert.equal((await get(D,{discountId:id})).usage_count,0);
  });

  async function orderPlan(campaign, businessId, userId, policyId, merchantOfferCode, checkout) {
    const branch = branches(campaign)[businessId];
    const orderId = checkout?.orderId ?? randomUUID();
    const identity = {sub: userId, userId};
    const selections = checkout?.items ?? [{productId: 'meal-' + businessId, quantity: 1}];
    const goods = await products.price({branchId: businessId, items: selections});
    const discountRequest = {
      db, identity, customer: await customerState(db, identity), branchId: businessId, orderId,
      discountId: branch.discountId, merchantOfferCode, subtotal: goods.goodsGross.minorAmount, deliveryFee: 0,
      items: catalogItems(goods), allocationFingerprint: goods.fingerprint, pricedGoods:goods,
    };
    let offer;
    if (checkout?.offerTime !== undefined) {
      // Pin only the offer's clock. The cash ledger and delivery use the local test clock.
      t.mock.timers.enable({apis:['Date'], now:checkout.offerTime});
      try {
        offer = await resolveDiscount(discountRequest);
      } finally {
        t.mock.timers.reset();
      }
    } else {
      offer = await resolveDiscount(discountRequest);
    }
    assert.equal(offer.amount, checkout?.discountMinor ?? 3000000);
    if (campaign.id) assert.equal(offer.snapshot.campaignGroupId, campaign.id);
    const snapshotTime = Date.now();
    const prepared = await pricing.prepare({
      orderId, branchId: businessId, items: selections, tip: zero,
      quote: checkout?.quote ?? {createdAt: new Date(snapshotTime - 1000).toISOString(),
        expiresAt: new Date(snapshotTime + 60000).toISOString(),
        deliveryFeeMinor: 0, origin: {latitude: 32, longitude: 44},
        destination: {latitude: 32.01, longitude: 44.01}, destinationRegionId: zone},
      discount: {campaign: offer.campaign, snapshot: offer.snapshot, allocation: offer.allocation},
    });
    const pin = prepared.funding.campaignBudget;
    assert.equal(pin.policyId, policyId ?? budget.selfScope(businessId, branch.discountId).policyId);
    const expectedSelfFunding = prepared.merchantGift?.line.referenceMinor ?? checkout?.discountMinor ?? 3000000;
    assert.equal(pin.merchantIqd, policyId ? (checkout?.sharedFunding?.merchantIqd ?? 1800) : expectedSelfFunding / 1000);
    assert.equal(pin.platformIqd, policyId ? (checkout?.sharedFunding?.platformIqd ?? 1200) : 0);
    return {orderId, reservation: {pin}, prepared, offer, selections, items: [
      ...offer.operations, ...prepared.operations, prepared.branchCondition,
      ...(userId.startsWith('managed-') ? [{Put: {TableName: tables.journey,
        Item: {pk:'USER#'+userId, sk:'ORDERS', version: 1, count: 1},
        ConditionExpression: 'attribute_not_exists(pk)'}}] : []),
      {Put: {TableName: tables.orders, Item: {orderId, userId, offerSnapshot: offer.snapshot,
        storeId: businessId, userSub: userId, status: 'pending',
        financialSnapshot: prepared.financialSnapshot,
        offerUsageReservation: {schemaVersion:1, userSub:userId, accountReserved:true, customerReserved:true,
          campaign:{id:branch.discountId, ...(campaign.id ? {groupId:campaign.id} : {}),
            source:'MERCHANT', createdAt:offer.campaign.created_at}}},
        ConditionExpression: 'attribute_not_exists(orderId)'}},
    ]};
  }

  await t.test('revises live terms without changing reserved orders or resetting the campaign', async t => {
    const flags = {ENVIRONMENT:'staging',COMMERCIAL_PRICING_MODE:'REQUIRED',
      FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous = Object.fromEntries(Object.keys(flags).map(key => [key, process.env[key]]));
    Object.assign(process.env, flags);
    t.after(() => {
      for(const [key,value] of Object.entries(previous)){
        if(value===undefined)delete process.env[key];
        else process.env[key]=value;
      }
    });
    const {id} = await apply(draft(false, 10, 2));
    const unpublished = await read(id);
    await apply(action(unpublished, 'PUBLISH', unpublished.branches));
    const original = await read(id);
    const committed = await orderPlan(original, k, 'managed-revision-committed-' + id);
    await transact(committed.items);
    const stale = await orderPlan(original, m, 'managed-revision-stale-' + id);
    const revision = (campaign, action, extra = {}) => ({action, id:campaign.id,
      review:campaign.revisionReview, pendingId:campaign.pendingRevision?.id,
      requestId:randomUUID(), ...extra});
    const save = revision(original, 'SAVE_REVISION', {terms:{title:'خصم محدّث',value:10}});
    const revisionFlag = process.env.OFFERS_CAMPAIGN_TERMS_REVISION_ENABLED;
    try {
      delete process.env.OFFERS_CAMPAIGN_TERMS_REVISION_ENABLED;
      assert.equal((await read(id)).canRevise, false);
      assert.equal((await merchant('POST', save)).code, 'CAMPAIGN_REVISION_UNAVAILABLE');
      assert.equal((await read(id)).pendingRevision, undefined);
    } finally {
      process.env.OFFERS_CAMPAIGN_TERMS_REVISION_ENABLED = revisionFlag;
    }
    await apply(save);
    await apply(save);
    const withDraft = await read(id);
    assert.equal(withDraft.value, 15);
    assert.equal(withDraft.pendingRevision.terms.value, 10);
    assert.equal((await get(D,{discountId:branches(withDraft)[m].discountId})).value, 15);
    const publish = revision(withDraft, 'PUBLISH_REVISION');
    await apply(publish);
    await apply(publish);
    const revised = await read(id);
    assert.equal(revised.version, 2);
    assert.equal(revised.pendingRevision, undefined);
    assert.equal(revised.activeBranches, 2);
    assert.deepEqual(revised.branches.map(branch => branch.discountId), original.branches.map(branch => branch.discountId));
    assert.equal((await get(P,{pk:'OFFER_CAMPAIGN_OWNER#'+ownerId,sk:'REVISION#'+id+'#1'})).terms.value, 15);
    await assert.rejects(transact(stale.items), {name:'TransactionCanceledException'});
    const current = await orderPlan(revised, m, 'managed-revision-current-' + id, undefined, undefined, {discountMinor:2000000});
    await transact(current.items);
    const saved = await get(tables.orders, {orderId:committed.orderId});
    assert.equal(saved.offerSnapshot.amount, 3000000);
    const counter = await get(tables.journey, {pk:'CAMPAIGN#'+id,sk:'ORDERS'});
    assert.equal(counter.count, 2);
    const canceledAt = new Date().toISOString();
    const release = await prepareOfferUsageRelease(db,saved,canceledAt);
    const pin = committed.reservation.pin;
    await transact([...await resolveGoodsCampaignBudget(db,pin,pin,k,'RELEASE',canceledAt),
      ...release.operations,{Put:{TableName:tables.orders,Item:{...saved,status:'cancelled',...release.fields},
        ...offerUsageOrderFence(saved)}}]);
    assert.equal((await get(P,budget.keyFor(pin.policyId))).merchant.reservedIqd,0);
    assert.equal((await get(tables.journey,{pk:'CAMPAIGN#'+id,sk:'ORDERS'})).count,1);

    const sharedDraft = draft(true,10,2);
    sharedDraft.branches[0].platformIqd = 0;
    const shared = await apply(sharedDraft);
    const sharedUnpublished = await read(shared.id);
    await apply(action(sharedUnpublished,'PUBLISH',[branches(sharedUnpublished)[k]],{partialConfirmed:true}));
    const sharedCurrent = await read(shared.id);
    await apply(revision(sharedCurrent,'SAVE_REVISION',{terms:{value:10}}));
    const pendingShared = await read(shared.id);
    assert.equal((await merchant('POST',revision(pendingShared,'PUBLISH_REVISION'))).code,'CAMPAIGN_REVISION_NEEDS_FUNDING');
    assert.equal((await read(shared.id)).value,15);
    await apply(revision(pendingShared,'DISCARD_REVISION'));
    assert.equal((await read(shared.id)).pendingRevision,undefined);
  });

  await t.test('multi-branch capped unit offers retain the shared use limit and separate budgets', async () => {
    const flags={ENVIRONMENT:'staging',COMMERCIAL_PRICING_MODE:'REQUIRED',
      FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous=Object.fromEntries(Object.keys(flags).map(key=>[key,process.env[key]]));
    Object.assign(process.env,flags);
    try {
      const data={...draft(false,1,1),type:'fixedAmount',value:1000,maxDiscountIqd:1500,
        unitDiscount:{version:1,maxUnits:2}};
      data.branches=data.branches.map(branch=>({...branch,itemIds:['meal-'+branch.businessId]}));
      const invalid=await merchant('POST',{...data,branches:data.branches.map(branch=>({...branch,itemIds:[]}))});
      assert.equal(invalid.status,400);
      const created=await apply(data);
      const campaign=await read(created.id);
      await apply(action(campaign,'PUBLISH',[branches(campaign)[k]],{partialConfirmed:true}));
      const partial=await read(created.id);
      await apply(action(partial,'PUBLISH',[branches(partial)[m]]));
      const active=await read(created.id);
      assert.equal(active.activeBranches,2,JSON.stringify(active.branches));
      const planFor=branch=>orderPlan(active,branch,'managed-unit-'+branch,undefined,undefined,{
        items:[{productId:'meal-'+branch,quantity:3}],discountMinor:1500000});
      const [first,second]=await Promise.all([planFor(k),planFor(m)]);
      const committed=await Promise.allSettled([transact(first.items),transact(second.items)]);
      assert.equal(committed.filter(result=>result.status==='fulfilled').length,1);
      const reserved=await Promise.all([first,second].map(async plan=>
        (await get(P,budget.keyFor(plan.reservation.pin.policyId))).merchant.reservedIqd));
      assert.deepEqual(reserved.sort((a,b)=>a-b),[0,1500]);
      await assert.rejects(planFor(m),/OFFER_EXHAUSTED|DISCOUNT_UNAVAILABLE/);
    } finally {
      for(const [key,value] of Object.entries(previous)){
        if(value===undefined)delete process.env[key];
        else process.env[key]=value;
      }
    }
  });

  await t.test('shared capped unit offer uses the approved branch budget in DynamoDB Local', async () => {
    const flags = {ENVIRONMENT:'staging', COMMERCIAL_PRICING_MODE:'REQUIRED',
      FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous = Object.fromEntries(Object.keys(flags).map(key => [key, process.env[key]]));
    Object.assign(process.env, flags);
    try {
      const productId = 'meal-' + k;
      const created = await merchant('POST', {
        title:'خصم القطعة بتمويل مشترك', type:'fixedAmount', value:1000, calculationMode:'perItem',
        applicability:'specificItems', applicableItemIds:[productId],
        unitDiscount:{version:1,maxUnits:2}, maxDiscountAmount:1500, usageLimit:5,
        requiresSharedFunding:true, validFrom:from, validTo:to, clientRequestId:randomUUID(),
      }, undefined, {view:undefined});
      assert.equal(created.status,201,JSON.stringify(created));
      const {discountId} = created.discount;
      const actor = {sub:ownerId,ownerId,businessId:k};
      const readOffer = () => get(tables.merchantDiscounts,{discountId});
      const activate = async () => {
        const baseRevision = revision(await readOffer());
        return merchantRequestContext.run(actor,()=>authorizedHandler(db,{
          path:'/discounts/'+discountId,httpMethod:'PATCH',pathParameters:{discountId},
          queryStringParameters:{businessId:k,baseRevision}}));
      };
      assert.equal((await activate()).statusCode,409);
      await staffAction(owner,k,{action:'SUBMIT_GOODS_FUNDING_PROPOSAL', campaignId:discountId,
        campaignVersion:1, maximumMerchantIqd:4500, expectedVersion:0, reason:'تمويل خصم القطعة للاختبار'});
      const policyId='unit-funding-'+suffix;
      const saved=await staffAction(manager,k,{action:'SAVE_FUNDING',id:policyId,
        baseVersion:0,draftVersion:0,businessIds:[k],reason:'شروط تمويل خصم القطعة للاختبار',
        budgetAllocation:{merchantIqd:4500,platformIqd:3000},
        values:{campaignId:discountId,campaignVersion:1,source:'MERCHANT',
          effectiveFrom:from,effectiveTo:to,merchantNumerator:3,denominator:5,
          merchantShareFinalRounding:{incrementIqd:1,mode:'TOWARD_ZERO'}}});
      const decision={id:policyId,baseVersion:0,draftVersion:saved.draftVersion,hash:saved.hash};
      assert.equal((await staffAction(owner,k,{...decision,action:'ACCEPT_FUNDING'})).accepted,true);
      await staffAction(manager,k,{...decision,action:'APPROVE_FUNDING',reason:'اعتماد خصم القطعة للاختبار'});
      const activation=await activate();
      assert.equal(activation.statusCode,200,activation.body);
      assert.equal((await readOffer()).status,'active');
      const plan=await orderPlan({branches:[{businessId:k,discountId}]},k,'shared-unit-'+suffix,policyId,
        undefined,{items:[{productId,quantity:3}],discountMinor:1500000,
          sharedFunding:{merchantIqd:900,platformIqd:600}});
      const key=budget.keyFor(policyId);
      const before=await get(S,key);
      assert.deepEqual([before.merchant.reservedIqd,before.platform.reservedIqd],[0,0]);
      await transact(plan.items);
      const after=await get(S,key);
      assert.deepEqual([after.merchant.reservedIqd,after.platform.reservedIqd],[900,600]);
      assert.equal((await readOffer()).usage_count,1);
    } finally {
      for (const [key,value] of Object.entries(previous)) {
        if (value===undefined) delete process.env[key];
        else process.env[key]=value;
      }
    }
  });

  await t.test('private code previews only in a published branch and reserves that branch budget', async () => {
    const code = 'LIVE-' + randomUUID().slice(0,8).toUpperCase();
    const created = await apply({...draft(false, 10, 1), privateCode:code});
    let campaign = await read(created.id);
    await apply(action(campaign,'PUBLISH',[branches(campaign)[k]],{partialConfirmed:true}));
    campaign = await read(created.id);
    async function preview(businessId) {
      const goods = await products.price({branchId:businessId,items:[{productId:'meal-'+businessId,quantity:1}]});
      const identity = {sub:'private-'+suffix,userId:'private-'+suffix};
      return resolveDiscount({
        db, branchId:businessId, merchantOfferCode:code.toLowerCase(), preview:true,
        identity, customer:await customerState(db,identity), items:catalogItems(goods),
        allocationFingerprint:goods.fingerprint, subtotal:goods.goodsGross.minorAmount, deliveryFee:0,
      });
    }
    const result = await preview(k);
    assert.equal(result.snapshot.discountId,branches(campaign)[k].discountId);
    assert.equal(result.amount,3000000);
    await assert.rejects(preview(m),/OFFER_PAUSED|DISCOUNT_UNAVAILABLE/);
    const plan = await orderPlan(campaign,k,'private-'+suffix,undefined,code);
    await transact(plan.items);
    assert.equal((await get(P,budget.keyFor(plan.reservation.pin.policyId))).merchant.reservedIqd,3000);
    const other = budget.selfScope(m,branches(campaign)[m].discountId);
    assert.equal((await get(P,budget.keyFor(other.policyId))).merchant.reservedIqd,0);
  });

  await t.test('owner-published buy-get reaches checkout and reserves the self-funded amount', async t => {
    for (const key of ['ENVIRONMENT', 'OFFERS_BUY_GET_ENABLED']) {
      const previous = process.env[key];
      process.env[key] = key === 'ENVIRONMENT' ? 'staging' : 'true';
      t.after(() => { if (previous === undefined) delete process.env[key]; else process.env[key] = previous; });
    }
    const productId = 'meal-' + k, orderId = randomUUID();
    const code = 'BUYGET-' + suffix;
    const publish = {
      title: 'الثالث مجانًا', type:'fixedAmount', value:250, validFrom:from, validTo:to,
      applicability:'specificItems', applicableItemIds:[productId], privateCode:code,
      selfBudgetIqd:40000, clientRequestId:randomUUID(),
      buyGet:{version:1, productId, lineId:productId, buyQuantity:2, freeQuantity:1, maxGroups:1},
    };
    const created = await merchant('POST', publish, undefined, {view:undefined});
    assert.equal(created.status, 201, JSON.stringify(created));
    const menuKey = {pk:'BRANCH#' + k, sk:'MENU_VERSION#ACTIVE'};
    const originalMenu = await get(P, menuKey);
    await put(P, {...originalMenu, publishedVersion: 'menu-without-promotion-item'});
    try {
      const replay = await merchant('POST', publish, undefined, {view:undefined});
      assert.equal(replay.status, 201, JSON.stringify(replay));
      assert.equal(replay.discount.discountId, created.discount.discountId);
      const conflict = await merchant('POST', {...publish, title:'شروط نشر أخرى'}, undefined, {view:undefined});
      assert.equal(conflict.status, 409);
      assert.equal(conflict.message, 'OFFER_CREATE_REQUEST_CONFLICT');
    } finally {
      await put(P, originalMenu);
    }
    const identity = {sub:'buy-get-'+suffix,userId:'buy-get-'+suffix};
    const selections = [{productId, quantity:3}];
    const goods = await products.price({branchId:k,items:selections});
    const args = {db, branchId:k, merchantOfferCode:code, identity,
      customer:await customerState(db,identity), items:catalogItems(goods),
      allocationFingerprint:goods.fingerprint, subtotal:goods.goodsGross.minorAmount, deliveryFee:0};
    const preview = await resolveDiscount({...args, preview:true});
    assert.equal(preview.amount, 20000000);
    async function preparePurchase(orderId) {
      const offer = await resolveDiscount({...args, discountId:created.discount.discountId, orderId});
      const prepared = await pricing.prepare({
        orderId, branchId:k, items:selections, tip:zero,
        quote:{createdAt:new Date().toISOString(), expiresAt:new Date(Date.now()+60000).toISOString(),
          deliveryFeeMinor:0, origin:{latitude:32,longitude:44},
          destination:{latitude:32.01,longitude:44.01}, destinationRegionId:zone},
        discount:{campaign:offer.campaign,snapshot:offer.snapshot,allocation:offer.allocation},
      });
      return {offer, prepared};
    }
    const {offer, prepared} = await preparePurchase(orderId);
    const key = budget.keyFor(prepared.funding.campaignBudget.policyId);
    assert.equal((await get(P,key)).merchant.reservedIqd,0);
    const order = {orderId, userSub:identity.sub, storeId:k, status:'pending',
      offerSnapshot:offer.snapshot, financialSnapshot:prepared.financialSnapshot,
      offerUsageReservation:{schemaVersion:1,userSub:identity.sub,accountReserved:false,
        customerReserved:false,campaign:{id:created.discount.discountId,source:'MERCHANT',
          createdAt:offer.campaign.created_at}}};
    await transact([...offer.operations,...prepared.operations,prepared.branchCondition,
      {Put:{TableName:tables.orders, Item:order, ConditionExpression:'attribute_not_exists(orderId)'}}]);
    assert.equal((await get(P,key)).merchant.reservedIqd,20000);
    const discountKey = {discountId:created.discount.discountId};
    assert.equal((await get(D,discountKey)).usage_count,1);

    const reservedBeforeEdit = await get(P,key);
    const beforeEdit = await get(D,discountKey);
    const revise = (payload,actor={sub:ownerId,ownerId,businessId:k,campaignBaseRevision:revision(beforeEdit)}) =>
      merchantRequestContext.run(actor, async () => {
        const result = await authorizedHandler(db, {
          path:'/discounts/'+beforeEdit.discountId, httpMethod:'PUT',
          pathParameters:{discountId:beforeEdit.discountId},
          queryStringParameters:{baseRevision:actor.campaignBaseRevision},
          body:JSON.stringify(payload),
        });
        return {status:result.statusCode,...JSON.parse(result.body)};
      });
    const changes={title:'العرض المحدّث',buyGet:{...beforeEdit.buyGet,maxGroups:2}};
    assert.equal((await revise({...changes,selfBudgetIqd:1000000})).status,400);
    const edited=await revise(changes);
    assert.equal(edited.status,200,JSON.stringify(edited));
    assert.equal(edited.discount.version,beforeEdit.version+1);
    assert.equal(edited.discount.buyGet.maxGroups,2);
    assert.equal(edited.discount.privateCode,beforeEdit.privateCode);
    assert.deepEqual(await get(P,key),reservedBeforeEdit);
    assert.equal((await get(D,discountKey)).usage_count,1);
    assert.deepEqual((await get(tables.orders,{orderId})).offerSnapshot,offer.snapshot);
    assert.equal((await revise(changes)).status,409);


    const saved = await get(tables.orders,{orderId});
    const at = new Date().toISOString();
    const pin = prepared.funding.campaignBudget;
    const release = await prepareOfferUsageRelease(db,saved,at);
    const transition = [
      ...await resolveGoodsCampaignBudget(db,pin,pin,k,'RELEASE',at), ...release.operations,
      {Put:{TableName:tables.orders,Item:{...saved,status:'cancelled',...release.fields},
        ...offerUsageOrderFence(saved)}},
    ];
    await transact(transition);
    await assert.rejects(transact(transition),{name:'TransactionCanceledException'});
    assert.equal((await get(P,key)).merchant.reservedIqd,0);
    assert.equal((await get(P,key)).merchant.consumedIqd,0);
    assert.equal((await get(D,discountKey)).usage_count,0);
    assert.equal((await resolveDiscount({...args,preview:true})).amount,20000000);

    const completedId = randomUUID();
    const completed = await preparePurchase(completedId);
    const completedPin = completed.prepared.funding.campaignBudget;
    const pending = {...order, orderId:completedId,
      offerSnapshot:completed.offer.snapshot, financialSnapshot:completed.prepared.financialSnapshot};
    await transact([...completed.offer.operations,...completed.prepared.operations,
      completed.prepared.branchCondition,
      {Put:{TableName:tables.orders,Item:pending,ConditionExpression:'attribute_not_exists(orderId)'}}]);
    const completion = [
      ...await resolveGoodsCampaignBudget(db,completedPin,completedPin,k,'CONSUME',new Date().toISOString()),
      {Put:{TableName:tables.orders,Item:{...pending,status:'delivered'},...offerUsageOrderFence(pending)}},
    ];
    await transact(completion);
    await assert.rejects(transact(completion),{name:'TransactionCanceledException'});
    const balance = await get(P,key);
    assert.equal(balance.merchant.reservedIqd,0);
    assert.equal(balance.merchant.consumedIqd,20000);
    assert.equal(balance.platform.consumedIqd,0);
    assert.equal((await get(D,discountKey)).usage_count,1);
    assert.equal((await get(tables.orders,{orderId:completedId})).status,'delivered');


  });

  await t.test('multi-branch buy-get validates published prices and reserves each branch independently', async t => {
    const previous = process.env.OFFERS_BUY_GET_ENABLED;
    process.env.OFFERS_BUY_GET_ENABLED = 'true';
    t.after(() => {
      if (previous === undefined) delete process.env.OFFERS_BUY_GET_ENABLED;
      else process.env.OFFERS_BUY_GET_ENABLED = previous;
    });
    const menuKey = {pk:'BRANCH#' + m, sk:'MENU_VERSION#ACTIVE'};
    const menu = await get(P, menuKey);
    const productKey = {...menuKey, sk:'MENU_VERSION#' + menu.publishedVersion + '#PRODUCT#meal-' + m};
    const snapshot = await get(P, productKey);
    await put(P, {...snapshot, product:{...snapshot.product, price:24000}});
    t.after(() => put(P, snapshot));

    const code = buyGetCode;
    const request = {...draft(false, 10, null), type:'fixedAmount', value:250, maxDiscountIqd:null,
      privateCode:code, buyGet:{maxGroups:1}};
    request.branches = request.branches.map(branch => ({...branch, itemIds:['meal-' + branch.businessId]}));
    const invalid = await merchant('POST', {...request, platformCapIqd:1});
    assert.equal(invalid.code, 'OFFER_BUY_GET_UNAVAILABLE');
    const underfunded = await apply({...request, requestId:randomUUID(), privateCode:'LOW-' + suffix,
      branches:request.branches.map(branch => branch.businessId === m ? {...branch, merchantIqd:23000} : branch)});
    assert.equal(branches(await read(underfunded.id))[m].blocker, 'BUY_GET_BRANCH_UNAVAILABLE');

    const created = connectedBuyGet ?? await apply(request);
    let campaign = await read(created.id);
    await apply(action(campaign, 'PUBLISH', [branches(campaign)[k]], {partialConfirmed:true}));
    campaign = await read(created.id);
    const [mCheckout, kCheckout] = await Promise.all([m,k].map(async branchId => {
      const selections = [{productId:'meal-' + branchId, quantity:3}];
      const goods = await products.price({branchId,items:selections});
      const identity = {sub:'multi-third-' + branchId, userId:'multi-third-' + branchId};
      return {db, branchId, merchantOfferCode:code, identity, customer:await customerState(db,identity),
        items:catalogItems(goods), allocationFingerprint:goods.fingerprint, subtotal:goods.goodsGross.minorAmount,
        deliveryFee:0, preview:true};
    }));
    assert.equal((await resolveDiscount(kCheckout)).amount,20000000);
    await assert.rejects(resolveDiscount(mCheckout),/OFFER_PAUSED|DISCOUNT_UNAVAILABLE/);
    await apply(action(campaign, 'PUBLISH', [branches(campaign)[m]]));
    campaign = await read(created.id);
    assert.equal((await resolveDiscount(mCheckout)).amount,24000000);
    publishedBuyGet = campaign;

    const child = {discountId:branches(campaign)[m].discountId};
    const original = await get(D,child);
    await put(D,{...original,buyGet:{...original.buyGet,maxGroups:2}});
    try {
      await assert.rejects(resolveDiscount(mCheckout),/CAMPAIGN_UNAVAILABLE/);
    } finally {
      await put(D,original);
    }

    const orderId = randomUUID();
    const selections = [{productId:'meal-' + m,quantity:3}];
    const offer = await resolveDiscount({...mCheckout, preview:false, orderId, discountId:child.discountId});
    const prepared = await pricing.prepare({orderId,branchId:m,items:selections,tip:zero,
      quote:{createdAt:new Date().toISOString(),expiresAt:new Date(Date.now()+60000).toISOString(),
        deliveryFeeMinor:0,origin:{latitude:32,longitude:44},
        destination:{latitude:32.01,longitude:44.01},destinationRegionId:zone},
      discount:{campaign:offer.campaign,snapshot:offer.snapshot,allocation:offer.allocation}});
    const userSub = mCheckout.identity.sub;
    const accountKey = {pk:'USER#' + userSub, sk:'ORDERS'};
    const order = {orderId,userSub,storeId:m,status:'pending',offerSnapshot:offer.snapshot,
      financialSnapshot:prepared.financialSnapshot,
      offerUsageReservation:{schemaVersion:1,userSub,accountReserved:true,customerReserved:true,
        campaign:{id:child.discountId,groupId:campaign.id,source:'MERCHANT',createdAt:offer.campaign.created_at}}};
    await transact([...offer.operations,...prepared.operations,prepared.branchCondition,
      {Put:{TableName:tables.journey,Item:{...accountKey,version:1,count:1},ConditionExpression:'attribute_not_exists(pk)'}},
      {Put:{TableName:tables.orders,Item:order,ConditionExpression:'attribute_not_exists(orderId)'}}]);
    for(const [branchId,reserved] of [[m,24000],[k,0]]){
      const scope = budget.selfScope(branchId,branches(campaign)[branchId].discountId);
      assert.equal((await get(P,budget.keyFor(scope.policyId))).merchant.reservedIqd,reserved);
    }
    const pin = prepared.funding.campaignBudget;
    const saved = await get(tables.orders,{orderId});
    const at = new Date().toISOString();
    const release = await prepareOfferUsageRelease(db,saved,at);
    const cancel = [
      ...await resolveGoodsCampaignBudget(db,pin,pin,m,'RELEASE',at), ...release.operations,
      {Put:{TableName:tables.orders,Item:{...saved,status:'cancelled',...release.fields},
        ...offerUsageOrderFence(saved)}},
    ];
    await transact(cancel);
    await assert.rejects(transact(cancel),{name:'TransactionCanceledException'});
    const branchLedger = await get(P,budget.keyFor(pin.policyId));
    assert.equal(branchLedger.merchant.reservedIqd,0);
    assert.equal(branchLedger.merchant.consumedIqd,0);
    assert.equal((await get(tables.journey,{pk:'CAMPAIGN#' + campaign.id,sk:'ORDERS'})).count,0);
  });

  const selfRequest = draft(false, 1, null);
  const self = await apply(selfRequest);
  assert.equal((await apply(selfRequest)).id, self.id);
  let view = await read(self.id);
  const [first, second] = view.branches;
  assert.equal((await merchant('POST', action(view, 'PUBLISH', [first]))).code,
    'PARTIAL_PUBLICATION_CONFIRMATION_REQUIRED');
  const firstMenuKey = {pk: 'BRANCH#' + first.businessId, sk: 'MENU_VERSION#ACTIVE'};
  const firstMenu = await get(P, firstMenuKey);
  await put(P, {...firstMenu, publishedVersion: 'v2'});
  try {
    assert.equal((await merchant('POST', action(view, 'PUBLISH', [first, second]))).code,
      'CAMPAIGN_REVIEW_CHANGED');
  } finally {
    await put(P, firstMenu);
  }
  const originalBranch = await get(B, {businessId: m});
  const {commercialAgreementId, ...withoutAgreement} = originalBranch;
  assert.equal(commercialAgreementId, agreement);
  await put(B, withoutAgreement);
  let blocked = await read(self.id);
  assert.equal(branches(blocked)[m].blocker, 'AGREEMENT_REQUIRED');
  assert.equal(branches(blocked)[k].blocker, null);
  await put(B, {...originalBranch, ordersBlocked: true});
  blocked = await read(self.id);
  assert.equal(branches(blocked)[m].blocker, 'CAMPAIGN_BRANCH_NOT_ACCEPTING_ORDERS');
  assert.equal(branches(blocked)[k].blocker, null);
  await put(B, originalBranch);
  view = await read(self.id);
  await apply(action(view, 'PUBLISH', view.branches));
  const [left, right] = await Promise.all([orderPlan(view, k, 'k-' + suffix), orderPlan(view, m, 'm-' + suffix)]);
  const race = await Promise.allSettled([transact(left.items), transact(right.items)]);
  assert.equal(race.filter(result => result.status === 'fulfilled').length, 1);
  const losing = race[0].status === 'rejected' ? left : right;
  assert.equal(await get(tables.orders, {orderId: losing.orderId}), undefined);
  const losingScope = losing.reservation.pin;
  assert.equal((await get(P, budget.keyFor(losingScope.policyId))).merchant.reservedIqd, 0);
  const winner=race[0].status==='fulfilled'?left:right;
  const bookedAt=winner.items.find(op=>op.Put?.Item.kind==='GOODS_CAMPAIGN_BUDGET_MOVEMENT').Put.Item.at;
  const day=new Date(Date.parse(bookedAt)+10800000).toISOString().slice(0,10);
  const timeline=(branchId,campaignId=self.id)=>merchant('POST',{
    action:'READ_BUDGET_MOVEMENTS',id:campaignId,branchId,from:day,to:day,
  });
  const posted=await timeline(winner.reservation.pin.branchId);
  assert.equal(posted.status,200,JSON.stringify(posted));
  assert.equal(posted.coverage,'RECORDED_MOVEMENTS_ONLY');
  assert.deepEqual(posted.items.map(({operation,orderId,merchantIqd,platformIqd})=>
    [operation,orderId,merchantIqd,platformIqd]),[['RESERVE',winner.orderId,3000,0]]);
  assert.deepEqual((await timeline(losingScope.branchId)).items,[]);
  assert.equal((await timeline('other-'+suffix)).status,403);
  assert.equal((await timeline(winner.reservation.pin.branchId,'other-'+suffix)).status,404);

  assert.equal((await get(tables.journey, {pk: 'CAMPAIGN#' + self.id, sk: 'ORDERS'})).count, 1);
  await assert.rejects(orderPlan(view, m, 'other-' + suffix), /OFFER_EXHAUSTED/);

  const customerLimit = await apply(draft(false, 100, 1));
  view = await read(customerLimit.id);
  await apply(action(view, 'PUBLISH', view.branches));
  const sameCustomer = 'shared-customer-' + suffix;
  const candidates = await Promise.all([orderPlan(view, k, sameCustomer), orderPlan(view, m, sameCustomer)]);
  const userRace = await Promise.allSettled(candidates.map(plan => transact(plan.items)));
  assert.equal(userRace.filter(result => result.status === 'fulfilled').length, 1);
  await assert.rejects(orderPlan(view, m, sameCustomer), /OFFER_ALREADY_USED/);

  const firstOrderCampaign = await apply({...draft(false, 100, null), firstOrderAtOrganization: true});
  view = await read(firstOrderCampaign.id);
  await apply(action(view, 'PUBLISH', view.branches));
  const firstOrderCustomer = 'managed-first-order-' + suffix;
  const firstOrderPlans = await Promise.all([
    orderPlan(view, k, firstOrderCustomer),
    orderPlan(view, m, firstOrderCustomer),
  ]);
  const firstOrderRace = await Promise.allSettled(firstOrderPlans.map(plan => transact(plan.items)));
  assert.equal(firstOrderRace.filter(result => result.status === 'fulfilled').length, 1);
  const rejected = firstOrderPlans[firstOrderRace.findIndex(result => result.status === 'rejected')];
  assert.equal(await get(tables.orders, {orderId: rejected.orderId}), undefined);
  await assert.rejects(orderPlan(view, k, firstOrderCustomer), /OFFER_FIRST_ORDER_ONLY/);
  await assert.rejects(orderPlan(view, m, firstOrderCustomer), /OFFER_FIRST_ORDER_ONLY/);

  const returning = await apply({...draft(false, 100, null), merchantAudience: 'returning_v1'});
  view = await read(returning.id);
  await apply(action(view, 'PUBLISH', view.branches));
  const returningCustomer = 'returning-' + suffix;
  await assert.rejects(orderPlan(view, k, returningCustomer), /OFFER_NOT_ELIGIBLE/);
  await put(tables.orders, {orderId: randomUUID(), storeId: m, userSub: returningCustomer,
    status:'delivered', deliveredAt:new Date(Date.now()-3600000).toISOString()});
  const returningPlan = await orderPlan(view, k, returningCustomer);
  await transact(returningPlan.items);
  assert.ok(await get(tables.orders, {orderId:returningPlan.orderId}));

  await t.test('campaign minimum is enforced at checkout and pinned across confirmation', async () => {
    assert.equal((await merchant('POST',{...draft(false,10,null),minimumOrderAmount:-1})).status,400);
    const campaign=await apply({...draft(false,10,null),minimumOrderAmount:20000});
    const initial=await read(campaign.id);
    await apply(action(initial,'PUBLISH',initial.branches));
    const published=await read(campaign.id);
    const discountId=branches(published)[k].discountId;
    assert.equal((await get(D,{discountId})).minimumOrderAmount,20000);
    const eligible=await orderPlan(published,k,'minimum-'+suffix);
    const key={pk:'OFFER_CAMPAIGN_OWNER#'+ownerId,sk:'CAMPAIGN#'+campaign.id};
    const group=await get(P,key);
    const child=await get(D,{discountId});
    try {
      await put(P,{...group,minimumOrderAmount:21000});
      await assert.rejects(transact(eligible.items),{name:'TransactionCanceledException'});
      assert.equal(await get(tables.orders,{orderId:eligible.orderId}),undefined);
      await assert.rejects(orderPlan(published,k,'minimum-'+suffix),/CAMPAIGN_UNAVAILABLE/);
      await put(D,{...child,minimumOrderAmount:21000});
      await assert.rejects(orderPlan(published,k,'minimum-'+suffix),/OFFER_MINIMUM_ORDER/);
    } finally {
      await Promise.all([put(P,group),put(D,child)]);
    }
  });

  const shared = connectedCampaign ?? await apply(draft(true, 100, null));
  view = await read(shared.id);
  assert.equal(view.platform.availableIqd, 0);
  assert.equal(branches(view)[m].balance, null);
  const browserModule = process.env.WIZZ_CAMPAIGN_PLAYWRIGHT;
  let browser;
  if (browserModule) {
    browser = await require(browserModule).chromium.launch({
      executablePath: process.env.WIZZ_CAMPAIGN_CHROME, headless: true,
    });
    t.after(() => browser.close());
  }

  async function platformEditor(branch) {
    const page = await browser.newPage({viewport: {width: 1100, height: 850}});
    const errors = [];
    page.setDefaultTimeout(6000);
    page.on('pageerror', error => errors.push(error.message));
    await page.route('https://campaign-test.invalid/**', async route => {
      const request = route.request();
      const url = new URL(request.url());
      if (url.pathname === '/') {
        return route.fulfill({contentType:'text/html', body:'<details open data-commercial-kind="FUNDING"></details>'});
      }
      assert.equal(url.pathname, '/staff/commercial');
      const method = request.method();
      const input = method === 'GET' ? Object.fromEntries(url.searchParams) : request.postDataJSON();
      try {
        const result = await service(ctx, manager, method, input);
        return route.fulfill({json: result});
      } catch (error) {
        errors.push(method+' '+url.search+': '+error.message);
        return route.fulfill({status: error.status || 500, json: {error: error.message}});
      }
    });
    await page.goto('https://campaign-test.invalid/');
    await page.evaluate(rows => {
      window.Auth = {ensureSession: async () => {}, getToken: () => 'local-platform-fixture'};
      window.WIZZCENTRAL_CONFIG = {STAFF_API_BASE_URL: window.location.origin};
      window.commercialMerchantSource = {status: 'READY', items: rows};
    }, [{businessId:branch.businessId, businessName:branch.name, ownerId, organizationId:org}]);
    const frontend = resolve(central, '../../frontend');
    for (const file of ['commercial-funding-picker.js', 'commercial-management.js']) {
      await page.addScriptTag({content:readFileSync(resolve(frontend,file),'utf8')});
    }
    await page.selectOption('#commercial-businessId', branch.businessId);
    await page.getByText('تحميل الاتفاقيات والتمويل', {exact:true}).click();
    await page.getByRole('status').filter({hasText:'تم تحميل بيانات الفرع'}).waitFor().catch(async error => {
      throw Error(errors.join(' / ')+' '+(await page.getByRole('status').allTextContents()).join(' / '), {cause:error});
    });
    assert.deepEqual(errors, []);
    return page;
  }

  async function approve(branch, label = 'offer', throughBrowser = false, deferApproval = false, merchantNumerator = 60) {
    const fundingCampaign=await get(D,{discountId:branch.discountId});
    const body = {campaignId: branch.discountId, campaignVersion: fundingCampaign.version};
    await staffAction(owner, branch.businessId, {...body, action: 'SUBMIT_GOODS_FUNDING_PROPOSAL',
      maximumMerchantIqd: branch.merchantIqd, expectedVersion: 0, reason: 'تمويل حملة الفرعين'});
    const branchRead=async()=>{
      const campaign=await read(fundingCampaign.campaignGroupId);
      return fundingCampaign.campaignRevision
        ? campaign.revisionFunding.find(entry=>entry.discountId===branch.discountId)
        : branches(campaign)[branch.businessId];
    };
    if(throughBrowser)assert.equal((await branchRead()).fundingStep,'PROPOSAL_SUBMITTED');
    let policyId = label + '-' + branch.businessId.slice(0, 64);
    let saved;
    if (throughBrowser && browser) {
      const page = await platformEditor(branch);
      await page.getByText('إعداد شروط المشاركة', {exact:true}).click();
      assert.equal(await page.inputValue('#commercial-merchantBudget'), String(branch.merchantIqd));
      assert.equal(await page.inputValue('#commercial-platformBudget'), String(branch.platformIqd));
      assert.equal(await page.locator('#commercial-platformBudget').getAttribute('readonly'), '');
      await page.fill('#commercial-merchantPercent', String(merchantNumerator));
      await page.fill('#commercial-reason', 'توزيع تمويل الفرع');
      const response = page.waitForResponse(reply => reply.request().method() === 'POST');
      await page.getByText('حفظ', {exact:true}).click();
      const result = await response;
      saved = await result.json();
      assert.equal(result.status(), 200, JSON.stringify(saved));
      policyId = result.request().postDataJSON().id;
      await page.getByRole('status').filter({hasText:'تم حفظ شروط المشاركة'}).waitFor();
      await page.close();
    } else {
      saved = await staffAction(manager, branch.businessId, {
        action: 'SAVE_FUNDING', id: policyId, baseVersion: 0, draftVersion: 0,
        businessIds: [branch.businessId], reason: 'توزيع تمويل الفرع',
        budgetAllocation: {merchantIqd: branch.merchantIqd, platformIqd: branch.platformIqd},
        values: {...body, source: 'MERCHANT',
          effectiveFrom: fundingCampaign.valid_from, effectiveTo: fundingCampaign.valid_to,
          merchantNumerator, denominator: 100,
          merchantShareFinalRounding: {incrementIqd: 1, mode: 'TOWARD_ZERO'}},
      });
    }
    const decision = {id: policyId, hash: saved.hash, draftVersion: saved.draftVersion, baseVersion: 0};
    if(throughBrowser)assert.equal((await branchRead()).fundingStep,'REVIEW_TERMS');
    if(fundingCampaign.campaignRevision){
      await assert.rejects(staffAction(manager,branch.businessId,{
        ...decision,action:'APPROVE_FUNDING',reason:'التحقق قبل موافقة المالك',
      }), /OWNER_ACCEPTANCE_REQUIRED/);
    }
    let acceptance = {...decision, action: 'ACCEPT_FUNDING', requestId: randomUUID()};
    let accepted;
    if (throughBrowser && runOwnerFlutter) {
      acceptedInFlutter = undefined;
      await runOwnerFlutter([
        'WIZZ_CAMPAIGN_OWNER_BRANCH=' + branch.businessId,
        'WIZZ_CAMPAIGN_OWNER_OFFER=' + branch.discountId,
        'WIZZ_CAMPAIGN_OWNER_POLICY=' + policyId,
      ]);
      assert.ok(acceptedInFlutter);
      assert.equal(acceptedInFlutter.attempts, 2);
      acceptance = acceptedInFlutter.input;
      accepted = acceptedInFlutter.result;
      assert.equal(acceptance.hash, decision.hash);
      assert.equal(acceptance.draftVersion, decision.draftVersion);
    } else {
      accepted = await staffAction(owner, branch.businessId, acceptance);
    }
    if(throughBrowser){
      const repeated=await staffAction(owner,branch.businessId,acceptance);
      assert.equal(repeated.accepted,true);
    }
    if (deferApproval) {
      assert.equal((await branchRead()).fundingStep,'WAITING_FOR_PLATFORM');
      assert.equal(accepted.approved, undefined);
      return {policyId, approve: () => staffAction(manager, branch.businessId, {
        ...decision, action: 'APPROVE_FUNDING', reason: 'اعتماد الفرع',
      })};
    }
    if (!accepted.approved) {
      if (throughBrowser && browser) {
        const page = await platformEditor(branch);
        await page.locator('details[data-commercial-id] summary').filter({hasText: 'سُجلت موافقة المطعم'}).click();
        page.on('dialog', dialog => dialog.accept(dialog.type() === 'prompt' ? 'اعتماد الفرع' : undefined));
        const response = page.waitForResponse(reply => reply.request().method() === 'POST');
        await page.getByText('اعتماد هذه النسخة', {exact:true}).click();
        const result = await response;
        assert.equal(result.status(), 200, JSON.stringify(await result.json()));
        await page.close();
      } else {
        await staffAction(manager, branch.businessId, {...decision, action: 'APPROVE_FUNDING', reason: 'اعتماد الفرع'});
      }
    }
    if (throughBrowser && browser) {
      const page = await platformEditor(branch);
      await page.locator('details[data-commercial-id="' + policyId + '"] summary')
        .waitFor();
      await page.getByText('تم اعتماد المشاركة', {exact:true}).first().waitFor();
      const current = await get(S, {pk:'DISCOUNT_FUNDING#'+policyId, sk:'CURRENT'});
      assert.equal(current.version, decision.baseVersion + 1);
      if (process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR && branch.businessId === k) {
        await page.screenshot({path:join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR,'campaign-platform.png')});
      }
      await page.close();
    }
    return policyId;
  }
  await t.test('shared funding revision preserves the existing ledger and requires fresh owner consent', async t => {
    const flags={ENVIRONMENT:'staging',COMMERCIAL_PRICING_MODE:'REQUIRED',
      FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous=Object.fromEntries(Object.keys(flags).map(key=>[key,process.env[key]]));
    Object.assign(process.env,flags);
    t.after(()=>{
      for(const [key,value] of Object.entries(previous)){
        if(value===undefined)delete process.env[key];
        else process.env[key]=value;
      }
    });
    const {id}=await apply(draft(true,100,2));
    const original=await read(id);
    const firstPolicy=await approve(branches(original)[k],'revision-original');
    await approve(branches(original)[m],'revision-original');
    const approved=await read(id);
    await apply(action(approved,'PUBLISH',approved.branches));
    const live=await read(id);
    if(revisionAcceptance)assert.ok(runOwnerFlutter&&browser&&customerFlutter);
    const before=revisionAcceptance
      ? await confirmPublishedCampaignAtCheckout({campaign:live,policyId:firstPolicy,customerTag:'revision-old-'})
      : await orderPlan(live,k,'managed-shared-before-'+id,firstPolicy);
    if(!revisionAcceptance)await transact(before.items);
    const stale=await orderPlan(live,m,'managed-shared-stale-'+id,branches(live)[m].fundingId);
    const revise=(campaign,command,extra={})=>({id,action:command,requestId:randomUUID(),
      review:campaign.revisionReview,pendingId:campaign.pendingRevision?.id,...extra});
    const save=revise(live,'SAVE_REVISION',{terms:{title:'شروط تمويل محدّثة',value:10}});
    const reviseInFlutter=mode=>runOwnerFlutter([
      'WIZZ_CAMPAIGN_REVISION_ID='+id,'WIZZ_CAMPAIGN_REVISION_ACTION='+mode,
      'WIZZ_CAMPAIGN_OWNER_BRANCH='+k,
    ]);
    if(revisionAcceptance)await reviseInFlutter('edit');
    else await apply(save);
    const pending=await read(id);
    assert.equal(pending.value,15);
    assert.equal(pending.activeBranches,2);
    assert.equal(pending.revisionFunding.length,2);
    assert.equal((await merchant('POST',revise(pending,'PUBLISH_REVISION'))).code,'CAMPAIGN_REVISION_NEEDS_FUNDING');
    const newPolicies={};
    const nextBranch=pending.revisionFunding.find(branch=>branch.businessId===k);
    newPolicies[k]=await approve(nextBranch,'revision-next',revisionAcceptance,false,65);
    assert.equal((await merchant('POST',revise(pending,'PUBLISH_REVISION'))).code,'CAMPAIGN_REVISION_NEEDS_FUNDING');
    newPolicies[m]=await approve(pending.revisionFunding.find(branch=>branch.businessId===m),'revision-next',revisionAcceptance);
    const ready=await read(id);
    assert.ok(ready.revisionFunding.every(branch=>branch.funding==='APPROVED'));
    const firstLedger=budget.keyFor(firstPolicy);
    assert.equal(await get(S,budget.keyFor(newPolicies[k])),undefined);
    assert.equal((await get(S,firstLedger)).merchant.reservedIqd,1800);
    if(revisionAcceptance)await reviseInFlutter('publish');
    else await apply(revise(ready,'PUBLISH_REVISION'));
    const published=await read(id);
    assert.equal(published.value,10);
    assert.equal(published.pendingRevision,undefined);
    assert.equal(branches(published)[k].discountId,branches(live)[k].discountId);
    assert.equal(branches(published)[k].fundingId,newPolicies[k]);
    assert.equal((await get(S,{pk:'DISCOUNT_FUNDING#'+firstPolicy,sk:'CURRENT'})).merchantNumerator,60);
    assert.equal((await get(D,{discountId:nextBranch.discountId})).status,'ended');
    await assert.rejects(transact(stale.items),{name:'TransactionCanceledException'});
    const sharedFunding={merchantIqd:1300,platformIqd:700};
    const after=revisionAcceptance
      ? await confirmPublishedCampaignAtCheckout({campaign:published,policyId:firstPolicy,quantity:1,
        discountMinor:2000000,sharedFunding,totalIqd:21100,customerTag:'revision-new-'})
      : await orderPlan(published,k,'managed-shared-after-'+id,firstPolicy,undefined,{discountMinor:2000000,sharedFunding});
    if(!revisionAcceptance)await transact(after.items);
    assert.equal(after.prepared.funding.policy.id,newPolicies[k]);
    assert.deepEqual((await get(S,firstLedger)).merchant,{allocatedIqd:54000,reservedIqd:3100,consumedIqd:0,reversedIqd:0});
    const oldOrder=await get(tables.orders,{orderId:before.orderId});
    assert.equal(oldOrder.offerSnapshot.amount,3000000);
    if(revisionAcceptance){
      await deliverConnectedOrder(before.orderId);
      const result=await verifyConnectedCashReturn({db,tables,get,put,orderId:before.orderId,
        branchId:k,ownerId,suffix:suffix+'-revision',flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER});
      assert.deepEqual((await get(S,firstLedger)).merchant,
        {allocatedIqd:54000,reservedIqd:1300,consumedIqd:1800,reversedIqd:900});
      const evidence={id,oldOrder:before.orderId,newOrder:after.orderId,
        previousPolicy:firstPolicy,currentPolicies:newPolicies,return:result};
      if(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR)
        writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR,'shared-revision-acceptance.json'),
          JSON.stringify(evidence,null,2));
      t.diagnostic('Connected terms revision: '+JSON.stringify(evidence));
      return;
    }
    const at=new Date().toISOString(), pin=before.reservation.pin;
    await transact(await resolveGoodsCampaignBudget(db,pin,pin,k,'CONSUME',at));
    await transact(await resolveGoodsCampaignBudget(db,pin,pin,k,'REVERSE',at,{merchantIqd:900,platformIqd:600}));
    assert.deepEqual((await get(S,firstLedger)).merchant,{allocatedIqd:54000,reservedIqd:1300,consumedIqd:1800,reversedIqd:900});
    assert.equal((await get(tables.journey,{pk:'CAMPAIGN#'+id,sk:'ORDERS'})).count,2);
  });

  if(revisionAcceptance)return;

  // The Platform can revise a counteroffer before the owner signs it. The
  // previous review must stay unusable even with the same funding allocation.
  const revisedCampaign = await apply(draft(true, 100, null));
  const revisedBranch = branches(await read(revisedCampaign.id))[k];
  const revisedChild = await get(D, {discountId: revisedBranch.discountId});
  const revisedPolicy = 'revision-' + suffix;
  const revisedTerms = {
    campaignId: revisedBranch.discountId, campaignVersion: 1,
    source: 'MERCHANT', effectiveFrom: revisedChild.valid_from,
    effectiveTo: revisedChild.valid_to, denominator: 100,
    merchantShareFinalRounding: {incrementIqd: 1, mode: 'TOWARD_ZERO'},
  };
  await staffAction(owner, k, {
    action: 'SUBMIT_GOODS_FUNDING_PROPOSAL', campaignId: revisedBranch.discountId,
    campaignVersion: 1, maximumMerchantIqd: revisedBranch.merchantIqd,
    expectedVersion: 0, reason: 'مساهمة وزز في عرض المراجعة',
  });
  const saveRevision = (draftVersion, merchantNumerator) => staffAction(manager, k, {
    action: 'SAVE_FUNDING', id: revisedPolicy, baseVersion: 0, draftVersion, businessIds: [k],
    reason: 'مراجعة نسبة التمويل للفرع',
    budgetAllocation: {merchantIqd: revisedBranch.merchantIqd, platformIqd: revisedBranch.platformIqd},
    values: {...revisedTerms, merchantNumerator},
  });
  const previewRequest = {action:'PREVIEW_FUNDED_BRANCH', id:revisedCampaign.id, branchId:k,
    items:[{productId:'meal-'+k, quantity:1}]};
  const unapproved = await merchant('POST', previewRequest);
  assert.equal(unapproved.fundingPreview, undefined);
  assert.equal(unapproved.status, 409);
  const originalTerms = await saveRevision(0, 60);
  const newTerms = await saveRevision(originalTerms.draftVersion, 65);
  assert.notEqual(newTerms.hash, originalTerms.hash);
  const signatureFor = saved => ({
    id: revisedPolicy, draftVersion: saved.draftVersion, baseVersion: 0, hash: saved.hash,
  });
  await assert.rejects(staffAction(owner, k, {
    ...signatureFor(originalTerms), action: 'ACCEPT_FUNDING',
  }), /VERSION_OR_STATE_CONFLICT/);
  const signature = {...signatureFor(newTerms), action: 'ACCEPT_FUNDING', requestId: randomUUID()};
  assert.equal((await staffAction(owner, k, signature)).accepted, true);
  assert.equal((await staffAction(owner, k, signature)).accepted, true);
  await staffAction(manager, k, {
    ...signatureFor(newTerms), action: 'APPROVE_FUNDING', reason: 'اعتماد الشروط الأحدث',
  });
  assert.equal((await read(revisedCampaign.id)).activeBranches, 0);
  const approved = branches(await read(revisedCampaign.id))[k];
  assert.deepEqual(approved.approvedFundingSplit, {merchantNumerator:65, denominator:100});
  const preview = await merchant('POST', {...previewRequest, merchantNumerator:99});
  assert.equal(preview.status, 200, JSON.stringify(preview));
  assert.equal(preview.customerGoodsMinor, 17_000_000);
  assert.deepEqual(preview.fundingPreview, {
    version:approved.fundingVersion, merchantMinor:1_950_000, platformMinor:1_050_000, budgetAvailable:true,
  });
  assert.deepEqual(branches(await read(revisedCampaign.id))[k].balance, approved.balance);
  const otherBranch = await merchant('POST', {...previewRequest, branchId:m});
  assert.equal(otherBranch.status, 409);
  assert.equal(otherBranch.fundingPreview, undefined);

  if (process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR) {
    writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR, 'campaign-terms-revision.json'),
      JSON.stringify({campaignId:revisedCampaign.id, branchId:k, policyId:revisedPolicy,
        oldVersion:originalTerms.draftVersion, newVersion:newTerms.draftVersion,
        staleConsent:'VERSION_OR_STATE_CONFLICT', acceptedVersionReplayed:true, stillUnpublished:true}, null, 2));
  }

  const kPolicy = await approve(branches(view)[k], 'offer', true);
  view = await read(shared.id);
  assert.equal(branches(view)[m].blocker, 'FUNDING_APPROVAL_REQUIRED');
  async function publishBranch(businessId, businessName, count) {
    if (!runOwnerFlutter) {
      return apply(action(view, 'PUBLISH', [branches(view)[businessId]], {
        partialConfirmed: count === 1,
      }));
    }
    const previousLength = publishRequests.length;
    await runOwnerFlutter([
      'WIZZ_CAMPAIGN_PUBLISH_BRANCH=' + businessName,
      'WIZZ_CAMPAIGN_ACTIVE_BRANCHES=' + count,
    ]);
    assert.equal(publishRequests.length, previousLength + 1);
    const {input, result} = publishRequests.at(-1);
    assert.equal(input.id, shared.id);
    assert.equal(input.partialConfirmed, count === 1);
    assert.deepEqual(input.branches.map(branch => branch.businessId), [businessId]);
    assert.equal(result.status, 200, JSON.stringify(result));
    assert.equal((await apply(input)).id, shared.id);
  }
  await publishBranch(k, 'الكرادة', 1);
  view = await read(shared.id);
  assert.equal(view.activeBranches, 1);
  assert.equal(branches(view)[m].state, 'inactive');
  const mPolicy = await approve(branches(view)[m], 'offer', Boolean(browser));
  view = await read(shared.id);
  assert.equal(view.activeBranches, 1);
  await publishBranch(m, 'المنصور', 2);
  view = await read(shared.id);
  const firstCash = process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER
    ? await confirmPublishedCampaignAtCheckout()
    : await orderPlan(view, k, 'cashk-' + suffix, kPolicy);
  if (!process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) await transact(firstCash.items);

  async function confirmPublishedCampaignAtCheckout({
    campaign = view, policyId = kPolicy, code, sideId, quantity = 2, discountMinor = 3_000_000,
    totalIqd = 40100, deliverySupport, giftProductId, referenceFeeIqd = 3100, sharedFunding, customerTag, offerTime,
    productId = 'meal-' + k,
  } = {}) {
    assert.ok(runOwnerFlutter && browser, 'Connect both publishing interfaces before testing their campaign in checkout');
    const token = randomUUID();
    const userId = (customerTag ?? (deliverySupport ? 'cash-delivery-' : sideId ? 'cash-bundle-' : code ? 'cash-buy-get-' : 'cashk-')) + suffix;
    const discountId = deliverySupport ? undefined : branches(campaign)[k].discountId;
    const priorBudget=revisionAcceptance ? await get(S,budget.keyFor(policyId)) : undefined;
    const quoteId = randomUUID();
    const quoteKey = {pk:'CUSTOMER#' + userId, sk:'QUOTE#' + quoteId};
    const destination = {latitude:32.01, longitude:44.01};
    const origin = {latitude:32, longitude:44};
    const issuedAt = Date.now();
    const deliveryFee = parseIqd(String(referenceFeeIqd));
    const quoteFence = {TableName:B, Key:{businessId:k}, ConditionExpression:'attribute_exists(businessId)'};
    const pricingContext = {branchId:k, merchantId:org, zoneId:zone, cityId:city, governorateId:governorate, vehicleType:'BIKE'};
    let tariffFence;
    if (deliverySupport) {
      const pricingKey = {pk:'OPERATIONAL_SETTINGS#DELIVERY_PRICING', sk:'CURRENT'};
      const tariff = {id:'test-delivery', version:1, scope:{type:'BRANCH',id:k}, priority:1,
        status:'PUBLISHED', effectiveFrom:from, effectiveTo:null, rounding:'EXACT', vehicleType:null,
        base:deliveryFee, perKm:zero, tiers:[], longDistance:{afterMeters:10000,flat:zero,perKm:zero},
        peaks:[], minimum:zero, maximum:parseIqd('10000'),
        coverage:{enabled:true,maxRoadMeters:20000,maxDurationSeconds:3600,supportedZoneIds:[zone]},fallbackPolicyId:null};
      const tariffRow = {...pricingKey,version:1,values:{deliveryRules:[tariff],driverRules:driverFixture('2750').policy.rules}};
      await put(S,tariffRow);
      tariffFence = exactCheck(S,pricingKey,tariffRow).ConditionCheck;
    }
    const core = {
      ...quoteKey, schemaVersion:1, requestId:randomUUID(), subjectId:userId, branchId:k, addressId:'a1',
      createdAt:new Date(issuedAt).toISOString(), expiresAt:new Date(issuedAt+120000).toISOString(),
      policyVersion:1, ...(deliverySupport ? {pricingAt:new Date(issuedAt).toISOString(),pricingContext} : {}), binding:{origin, destination, destinationCoverage:{regionId:zone}},
      calculation:{customerDeliveryFee:deliveryFee, rule:{id:'test-delivery',version:1},
        deliveryRoute:{distanceMeters:1500,durationSeconds:300,...(deliverySupport ? {
          id:'test-route',source:'TEST_ROAD_PROVIDER',quality:'ROAD',fallbackPolicyId:null,
          measuredAt:new Date(issuedAt).toISOString(),expiresAt:new Date(issuedAt+120000).toISOString(),
        } : {})}},
      fences:[quoteFence,...(tariffFence ? [tariffFence] : [])],
    };
    await put(tables.quotes, {...core, digest:quoteHash(core)});
    await put(tables.customers, {userId, cognitoSub:userId, isActive:true});
    const checkout = createStagingQuoteOrder({db, enableFullCash:true, enableDeliveryFunding:Boolean(deliverySupport), authenticateCustomer:async()=>({
      userId, subjectId:userId,
      condition:{ConditionCheck:{TableName:tables.customers, Key:{userId},
        ConditionExpression:'cognitoSub=:sub AND isActive=:active',
        ExpressionAttributeValues:{':sub':userId, ':active':true}}},
    })});
    const routes = [];
    let proposal, plan, selection, originalRequest, failure;
    const bridge = createServer(async (request, response) => {
      const reply = (status, result) => response.writeHead(status, {'Content-Type':'application/json'})
        .end(JSON.stringify(result));
      if (request.headers.authorization !== 'Bearer ' + token || request.method !== 'POST') {
        return reply(403, {success:false});
      }
      try {
        const chunks = [];
        for await (const chunk of request) chunks.push(chunk);
        const body = JSON.parse(Buffer.concat(chunks));
        routes.push(request.url);
        if (request.url === '/delivery-quotes') {
          assert.deepEqual([body.branchId, body.addressId], [k, core.addressId]);
          return reply(200, {success:true, quote:{kind:'DELIVERY_FEE_ONLY', schemaVersion:1, quoteId,
            branchId:k, addressId:core.addressId, expiresAt:core.expiresAt, customerDeliveryFee:deliveryFee}});
        }
        assert.deepEqual([body.userId, body.storeId, body.deliveryAddress.id, body.discountId,
          body.quoteId, body.paymentMethod], [userId, k, core.addressId, discountId, quoteId, 'cash']);
        assert.deepEqual(body.items, [{productId, quantity},
          ...(sideId ? [{productId:sideId, quantity:1}] : [])]);
        assert.equal(body.merchantOfferCode, code);
        const orderRequest = {quoteId, branchId:k, addressId:core.addressId, requestId:body.idempotencyKey,
          requestContent:{userId, storeId:k, items:body.items, deliveryAddress:{id:core.addressId,...destination}}};
        if (request.url === '/commercial-preview') {
          assert.equal(body.action, 'preview_commercial');
          originalRequest = orderRequest;
          selection = await checkout.prepare(orderRequest);
          const quote = {createdAt:selection.createdAt, expiresAt:selection.expiresAt,
            origin:selection.origin, destination:selection.destination, destinationRegionId:selection.destinationRegionId,
            deliveryFeeMinor:selection.deliveryFeeMinor};
          if (deliverySupport) {
            const deliveryPromotion = createStagingDeliveryPromotionSelection({db,
              pricingRequest:selection.deliveryPromotionPricingRequest(),
              customerFacts:async()=>({customerId:userId,isNewCustomer:true,
                conditions:[exactCheck(tables.customers,{userId},await get(tables.customers,{userId}))]})});
            const prepared = await createStagingCommercialSource({db,enableFullCash:true,deliveryPromotion}).prepare({
              orderId:selection.orderId, branchId:k, items:body.items, discount:null, tip:zero, quote,
            });
            assert.equal(prepared.deliveryFunding.policyPin.policyId, deliverySupport.id);
            assert.equal(prepared.deliveryFunding.allocation.merchantShare.minorAmount,660000);
            assert.equal(prepared.deliveryFunding.allocation.platformShare.minorAmount,440000);
            plan = {orderId:selection.orderId,prepared,items:[...prepared.operations,prepared.branchCondition,
              {Put:{TableName:tables.orders, Item:{orderId:selection.orderId,userId,userSub:userId,storeId:k,
                status:'pending',financialSnapshot:prepared.financialSnapshot}}}]};
          } else {
            plan = await orderPlan(campaign,k,userId,policyId,code,{
              discountMinor,orderId:selection.orderId,items:body.items,quote,sharedFunding,offerTime,
            });
          }
          assert.equal(await get(tables.orders, {orderId:plan.orderId}), undefined);
          assert.equal((await get(tables.quotes, quoteKey)).consumption, undefined);
          if (deliverySupport) {
            assert.equal((await get(S,deliverySupport.budgetKey)).merchantReserved,0);
            assert.equal(await get(S,{pk:'DELIVERY_RESERVATION#'+plan.orderId,sk:'META'}),undefined);
          } else {
            const balance=await get(policyId ? S : P,budget.keyFor(plan.reservation.pin.policyId));
            assert.equal(balance.merchant.reservedIqd,priorBudget?.merchant.reservedIqd??0);
            assert.equal(balance.platform.reservedIqd,priorBudget?.platform.reservedIqd??0);
          }
          if ((deliverySupport || giftProductId || plan.offer?.campaign.unitDiscount) && !plan.prepared.cashRounding) {
            assert.equal(plan.prepared.calculation.customerTotal.minorAmount % 250000,0);
          }
          proposal = commercialPreview(plan.prepared, {quoteId, requestId:body.idempotencyKey,
            referenceDeliveryFee:deliveryFee.minorAmount, goodsSubtotal:plan.prepared.calculation.allocationInput.goodsGross.minorAmount -
              (plan.prepared.merchantGift?.line.referenceMinor ?? 0),
            discount:plan.offer?.amount ?? 0, deliveryFee:plan.prepared.calculation.allocationInput.customerDeliveryFee.minorAmount,
            tip:0, discountLines:plan.offer?.lines});
          return reply(200, {success:true, commercial:proposal});
        }
        assert.equal(request.url, '/orders');
        assert.ok(proposal);
        assert.deepEqual(orderRequest, originalRequest);
        requireCommercialConsent(plan.prepared, body.commercialConsent);
        const {prepared} = plan;
        const allocation = prepared.financialSnapshot.order.allocation;
        const orderWrite = plan.items.find(op => op.Put?.TableName === tables.orders);
        const gift = prepared.merchantGift;
        const order = {
          ...orderWrite.Put.Item, ...orderKey(plan.orderId), merchantId:org, isGuestOrder:false,
          currency:'IQD', deliveryType:'delivery', createdAt:selection.createdAt,
          paymentMethod:'cash', paymentStatus:'pending',
          storeStatus:k+'#pending#b1',
          ...pendingFields({createdAt:selection.createdAt}, await get(B, {businessId:k})),
          exceptionPolicy:createOrderExceptionPolicy(selection.createdAt),
          deliveryAddress:{lat:destination.latitude,lng:destination.longitude},
          restaurantLat:origin.latitude, restaurantLng:origin.longitude,
          items:[...prepared.goodsLines.map(item=>({lineId:item.lineId??item.productId,itemId:item.productId,
            name:item.productId,quantity:item.quantity,unitPrice:item.unitPrice.minorAmount})),
            ...(gift ? [gift.line] : [])],
          commercialPricing:{schemaVersion:prepared.schemaVersion, funding:prepared.funding,
            ...(prepared.deliveryFunding ? {deliveryFunding:prepared.deliveryFunding} : {}),
            ...(gift ? {merchantGift:gift} : {}),
            agreement:prepared.agreement,...(prepared.goodsDiscountAllocation ? {goodsDiscountAllocation:prepared.goodsDiscountAllocation} : {})},
          pricing:{goodsSubtotal:allocation.goodsGross.minorAmount - (gift?.line.referenceMinor ?? 0), serviceFee:allocation.serviceFee.minorAmount,
            discount:plan.offer?.amount ?? 0, deliveryFee:allocation.customerDeliveryFee.minorAmount, tip:0, tax:0, packagingFee:0, rounding:0,
            total:proposal.customerTotal.minorAmount},
        };
        let operations = plan.items.filter(operation => operation !== orderWrite);
        if (gift) operations = await runtime('productInventory').reserveProductInventory(db, order, operations);
        const saved = await selection.commit(order, operations, prepared.deliveryFunding ?? undefined);
        assert.equal(saved.replayed,false);
        return reply(201, {success:true, order:saved.order});
      } catch (error) {
        failure = error;
        return reply(error.statusCode || 500, {success:false, code:error.message});
      }
    });
    await new Promise((ready, reject) => {
      bridge.once('error', reject);
      bridge.listen(0, '127.0.0.1', ready);
    });
    try {
      await promisify(execFile)(process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER, [
        'test', '--no-pub', '-r', 'expanded',
        '--dart-define=COMMERCIAL_PRICING_ENABLED=true',
        '--dart-define=WIZZ_CHECKOUT_LOCAL_PORT=' + bridge.address().port,
        '--dart-define=WIZZ_CHECKOUT_LOCAL_TOKEN=' + token,
        '--dart-define=WIZZ_CHECKOUT_TEST_NOW=' + new Date().toISOString(),
        '--dart-define=WIZZ_CHECKOUT_DISCOUNT_ID=' + (discountId ?? ''),
        ...(deliverySupport ? ['--dart-define=WIZZ_CHECKOUT_EXPECT_DELIVERY_SUPPORT=true'] : []),
        ...(giftProductId ? ['--dart-define=WIZZ_CHECKOUT_GIFT_PRODUCT=' + giftProductId] : []),
        '--dart-define=WIZZ_CHECKOUT_ACCOUNT=' + userId,
        '--dart-define=WIZZ_CHECKOUT_BRANCH=' + k,
        '--dart-define=WIZZ_CHECKOUT_PRODUCT=' + productId,
        '--dart-define=WIZZ_CHECKOUT_INCLUDE_SIDE=' + Boolean(sideId),
        ...(sideId ? ['--dart-define=WIZZ_CHECKOUT_SIDE_PRODUCT=' + sideId] : []),
        '--dart-define=WIZZ_CHECKOUT_PRODUCT_QUANTITY=' + quantity,
        '--dart-define=WIZZ_CHECKOUT_DISCOUNT_IQD=' + discountMinor / 1000,
        '--dart-define=WIZZ_CHECKOUT_TOTAL_IQD=' + totalIqd,
        ...(code ? ['--dart-define=WIZZ_CHECKOUT_OFFER_CODE=' + code] : []),
        'test/connected_offer_cash_review_test.dart',
      ], {cwd:resolve(workspace, 'wizzuser-stg/frontend'), timeout:60_000});
    } catch (error) {
      throw failure ?? Error((error.stdout || error.stderr || 'Flutter checkout failed') + '\nLocal requests: ' + routes.join(', '));
    } finally {
      bridge.closeAllConnections();
      await new Promise(ready => bridge.close(ready));
    }
    assert.ifError(failure);
    assert.deepEqual(routes, ['/delivery-quotes', '/commercial-preview', '/orders']);
    const recorded = await get(tables.orders, {orderId:plan.orderId});
    if (!deliverySupport && campaign.id) assert.equal(recorded.offerSnapshot.campaignGroupId, campaign.id);
    assert.equal(recorded.pricing.total, totalIqd * 1000);
    if (giftProductId) {
      assert.equal(recorded.items.filter(item => item.lineId === 'GIFT#' + giftProductId).length, 1);
      assert.equal((await get(tables.products,{productId:giftProductId})).stock, 1);
    }
    if (deliverySupport) {
      const balance = await get(S,deliverySupport.budgetKey);
      assert.deepEqual([balance.merchantReserved,balance.platformReserved],[660000,440000]);
      assert.equal(recorded.deliveryQuote.kind,'DELIVERY_PROMOTION_BOUND');
      assert.equal(recorded.pricing.deliveryFee,2000000);
    } else {
      const balance = await get(policyId ? S : P,budget.keyFor(plan.reservation.pin.policyId));
      assert.equal(balance.merchant.reservedIqd,(priorBudget?.merchant.reservedIqd??0)+plan.reservation.pin.merchantIqd);
      assert.equal(balance.platform.reservedIqd,(priorBudget?.platform.reservedIqd??0)+plan.reservation.pin.platformIqd);
    }
    const consumed = (await get(tables.quotes, quoteKey)).consumption;
    assert.equal(consumed.orderId, recorded.orderId);
    assert.equal(consumed.requestId, recorded.deliveryQuote.requestId);
    assert.deepEqual((await checkout.prepare(originalRequest)).replayedOrder, recorded);
    const respond = createMerchantPendingResponse({db, enableFullCash:true, enableDeliveryFunding:Boolean(deliverySupport), authenticate:async()=>({
      kind:'MERCHANT', subjectId:ownerId, ownerId, businessId:k, guards:[],
    })});
    assert.deepEqual(await respond.accept(recorded.orderId, 20), {status:'confirmed', replayed:false});
    assert.deepEqual(await respond.accept(recorded.orderId, 20), {status:'confirmed', replayed:true});
    const confirmed = await get(tables.orders, {orderId:recorded.orderId});
    assert.equal(confirmed.estimatedPreparationTime,20);
    const operator = {sub:ownerId, ownerId, businessId:k, deviceId:'test-device', sessionId:'test-session',
      permissionVersion:1, deviceGuards:[exactCheck(B, {businessId:k}, await get(B, {businessId:k}))]};
    for (const [expectedStatus,targetStatus,eventField] of [
      ['confirmed','preparing','inKitchenAt'], ['preparing','ready','readyAt'],
    ]) {
      await merchantRequestContext.run({...operator, deviceOrder:{id:recorded.orderId, expectedStatus, targetStatus}},
        () => merchantLifecycleClient(db).send(new UpdateCommand({
          TableName:tables.orders, Key:orderKey(recorded.orderId),
          UpdateExpression:'SET #status=:status, storeStatus=:storeStatus, #event=:at',
          ExpressionAttributeNames:{'#status':'status','#event':eventField},
          ExpressionAttributeValues:{':status':targetStatus, ':storeStatus':k+'#'+targetStatus+'#b1',
            ':at':new Date().toISOString()},
        })));
    }
    const ready = await get(tables.orders, {orderId:recorded.orderId});
    assert.equal(ready.status,'ready_for_pickup');
    assert.equal(ready.orderStatus,'ready_for_pickup');
    assert.equal(ready.financialSnapshot.digest,recorded.financialSnapshot.digest);
    t.diagnostic('Connected offer ' + (deliverySupport?.id ?? discountId) + ' confirmed by Flutter checkout as ' + plan.orderId);
    return plan;
  }
  async function deliverConnectedOrder(orderId, {cashIqd = 40100, payableIqd = 35335, commissionIqd = 2865, marginIqd = 350, enableDeliveryFunding = false} = {}) {
    const driverId = 'driver-' + orderId;
    const now = Date.now();
    const timestamp = new Date(now).toISOString();
    const expiresAt = new Date(now + 120000).toISOString();
    const {policy} = driverFixture('2750');
    if (!enableDeliveryFunding) {
      await put(S,{pk:'OPERATIONAL_SETTINGS#DELIVERY_PRICING',sk:'CURRENT',version:1,
        values:{deliveryRules:[],driverRules:policy.rules}});
    }
    await put(dispatchTables.jobs,{orderId,SK:'METADATA',dispatchJobId:'dispatch-'+orderId,
      restaurantId:k,status:'searching',currentWaveNumber:0,expiresAt});
    await put(dispatchTables.driver,{driverId,cognitoSub:driverId,status:'APPROVED',vehicleType:'BIKE'});
    await put(dispatchTables.live,{driverId,status:'available',isActive:true,isSearching:true,
      lat:31.99,lng:43.99,locationUpdatedAt:timestamp,connectionId:driverId});
    await put(tables.wallets,{walletId:'WALLET#DRIVER#'+driverId,sk:'META',ownerType:'DRIVER',
      ownerId:driverId,status:'ACTIVE',currency:'IQD',availableBalance:100000,lockedBalance:0,version:1});
    const context = createStagingDriverOfferContext({
      db, enableFullCash:true, enableDeliveryFunding, positionMaxAgeSeconds:120, offerTtlSeconds:60,
      cognito:{async send(command){return {Enabled:true,Username:command.input.Username,
        UserStatus:'CONFIRMED',UserAttributes:[{Name:'sub',Value:driverId}]};}},
      router:{async getRoute(origin,destination){
        const result = driverRoute('route',origin,destination);
        return {...result,route:{...result.route,measuredAt:timestamp,expiresAt}};
      }},
    });
    const offers = [];
    const wave = createStagingDriverFinancialWave({db,context,enableFullCash:true,enableDeliveryFunding,
      sendOffer:async(to,message)=>offers.push({to,message})});
    await wave.run({orderId,branchId:k,waveNumber:1,driverIds:[driverId]});
    assert.equal(offers.length,1);
    assert.equal(offers[0].to,driverId);
    const authenticateDriver = async()=>({driverId,subjectId:driverId});
    const accept = createStagingDriverOfferAcceptance({db,context,enableFullCash:true,enableDeliveryFunding,authenticateDriver});
    await accept.accept({orderId,waveNumber:1,offerId:offers[0].message.offer.offerId});
    const assigned = await get(tables.orders,{orderId});
    assert.equal(assigned.driverId,driverId);
    assert.equal((await get(dispatchTables.jobs,{orderId,SK:'METADATA'})).assignedDriverId,driverId);
    for (const progress of runDriverProgress(workspace, db)) {
      const result = await progress(driverId,orderId,{});
      assert.equal(result.statusCode,200,result.body);
    }
    const arrived = await get(tables.orders,{orderId});
    assert.equal(arrived.status,'arrived_at_customer');
    assert.ok(arrived.pickedUpAt);
    const completion = createFullCashCompletion({db,enabled:true,authenticateDriver});
    const receipt = await completion.complete({orderId,cashCollected:true});
    assert.equal(receipt.replayed,false);
    assert.deepEqual(await completion.complete({orderId,cashCollected:true}),{...receipt,replayed:true});
    assert.equal(receipt.cashCollectedAmount,cashIqd);
    const delivered = await get(tables.orders,{orderId});
    assert.equal(delivered.status,'delivered');
    assert.equal(delivered.financialSnapshot.digest,assigned.financialSnapshot.digest);
    const payable = await get(tables.holds,{orderId,sk:'MERCHANT_PAYABLE'});
    assert.equal(payable.amount,payableIqd);
    assert.equal(payable.operationId,receipt.operationId);
    const journal = await get(P,{pk:'FULL_CASH_JOURNAL#'+orderId,sk:'META'});
    assert.equal(journal.lines.find(line=>line.account==='MERCHANT_COMMISSION_REVENUE').amount.minorAmount,commissionIqd*1000);
    assert.equal(journal.lines.find(line=>line.account==='BASE_DELIVERY_MARGIN_REVENUE').amount.minorAmount,marginIqd * 1000);
    t.diagnostic('Driver delivered connected checkout ' + orderId + ' and posted ' + payable.operationId);
  }

  const secondCash = await orderPlan(view, m, 'cashm-' + suffix, mPolicy);
  await transact(secondCash.items);
  view = await read(shared.id);
  assert.equal(view.activeBranches, 2);
  assert.equal(view.merchant.availableIqd, 86400);
  assert.equal(view.platform.availableIqd, 57600);
  assert.equal(branches(view)[k].availableDiscountIqd, 87000);
  assert.equal(branches(view)[m].availableDiscountIqd, 57000);
  assert.equal(view.availableDiscountIqd, 144000);
  const usageKey = {pk:'CAMPAIGN#'+shared.id,sk:'ORDERS'};
  const usageRecord = await get(tables.journey, usageKey);
  await put(tables.journey, {...usageRecord,count:99});
  assert.equal((await read(shared.id)).availableDiscountIqd, 3000);
  await put(tables.journey, {...usageRecord,count:100});
  const exhausted = await read(shared.id);
  assert.equal(exhausted.availableDiscountIqd, 0);
  assert.equal(exhausted.activeBranches, 0);
  await put(tables.journey, usageRecord);
  if (process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR) {
    writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR,'campaign-fixture.json'),
      JSON.stringify({campaigns:[{...view}], orders:[
        {orderId:firstCash.orderId, businessId:k}, {orderId:secondCash.orderId, businessId:m},
      ]},null,2));
    if (runOwnerFlutter) {
      writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR, 'campaign-owner-publication.json'),
        JSON.stringify({campaignId: shared.id, publications: publishRequests.map(({input}) => input),
          fundingPolicies: {[k]: kPolicy, [m]: mPolicy}}, null, 2));
    }
  }
  const pendingOrder = await orderPlan(view, k, 'in-flight-' + suffix, kPolicy);
  const row = branches(view)[k];
  await apply(action(view, 'PAUSE', [row]));
  view = await read(shared.id);
  assert.equal(branches(view)[k].balance.merchant.reservedIqd, 1800);
  const priorOther = await get(S, budget.keyFor(mPolicy));
  const closing = action(view, 'END_BRANCH', [branches(view)[k]]);
  await apply(closing);
  await apply(closing);
  view = await read(shared.id);
  assert.equal(view.activeBranches, 1);
  assert.equal(branches(view)[k].closure.merchantReleasedIqd, 52200);
  assert.equal(branches(view)[k].closure.platformReleasedIqd, 34800);
  assert.deepEqual(await get(S, budget.keyFor(mPolicy)), priorOther);
  await assert.rejects(transact(pendingOrder.items), {name: 'TransactionCanceledException'});
  assert.equal(await get(tables.orders, {orderId: pendingOrder.orderId}), undefined);
  await assert.rejects(orderPlan(view, k, 'after-' + suffix, kPolicy), /OFFER_PAUSED/);
  const {pin} = firstCash.reservation;
  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    await deliverConnectedOrder(firstCash.orderId);
  } else {
    await transact(await resolveGoodsCampaignBudget(db, pin, pin, k, 'CONSUME', new Date().toISOString(),
      undefined, {orderId:firstCash.orderId}));
  }
  assert.equal((await get(S, budget.keyFor(kPolicy))).merchant.consumedIqd, 1800);
  const reserveAt=firstCash.items.find(op=>op.Put?.Item.kind==='GOODS_CAMPAIGN_BUDGET_MOVEMENT').Put.Item.at;
  const sharedDay=new Date(Date.parse(reserveAt)+10800000).toISOString().slice(0,10);
  const sharedHistory=await merchant('GET',undefined,undefined,{
    view:'budget-movements',id:pin.campaignId,source:'shared',from:sharedDay,to:sharedDay,
  });
  assert.equal(sharedHistory.status,200,JSON.stringify(sharedHistory));
  const orderMovements = sharedHistory.items.filter(row => row.orderId === firstCash.orderId);
  assert.deepEqual(orderMovements.map(row => [row.operation, row.merchantIqd, row.platformIqd]).sort(), [
    ['CONSUME', 1800, 1200], ['RESERVE', 1800, 1200],
  ]);
  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:firstCash.orderId,
      branchId:k, ownerId, suffix, flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER});
    t.diagnostic('Same checkout, receipt, cash refund and settlement: ' + JSON.stringify(result));
  }
  view = await read(shared.id);
  await apply(action(view, 'END_ALL', [branches(view)[m]]));
  assert.equal((await read(shared.id)).activeBranches, 0);
  const closureEvidence=[];
  for (const expected of [
    {completed:5, merchantUsed:36000, platformUsed:24000, merchantReleased:18000, platformReleased:12000, grantAvailable:64000},
    {completed:3, merchantUsed:32400, platformUsed:21600, merchantReleased:21600, platformReleased:14400, grantAvailable:67600},
    {completed:0, merchantUsed:27000, platformUsed:18000, merchantReleased:27000, platformReleased:18000, grantAvailable:73000},
  ]) {
    const closureCampaign = await apply(draft(true, 100, null));
    view = await read(closureCampaign.id);
    const managedPolicy = await approve(branches(view)[k], 'manager-'+expected.completed);
    const otherPolicy = await approve(branches(view)[m], 'owner-'+expected.completed);
    view = await read(closureCampaign.id);
    await apply(action(view, 'PUBLISH', view.branches));
    view = await read(closureCampaign.id);
    const managed = branches(view)[k];
    // Test the ledger transitions independently. The commitment fixture is
    // already revoked so these operations cannot restore its permission.
    const subjectId = 'delegate-' + expected.completed + '-' + suffix;
    const grantKey = {pk: 'PERSON#' + ownerId, sk: 'OFFER_SPEND#' + subjectId};
    await put(P, {...grantKey, ownerId, subjectId, version:1, totalIqd:100000, committedIqd:54000, status:'REVOKED'});
    await put(P, {pk:'BRANCH#'+k, sk:'OFFER_SPEND_COMMITMENT#'+managed.discountId,
      ownerId, subjectId, branchId:k, campaignId:managed.discountId, amountIqd:54000});
    const grantsAvailable = async () => {
      const grant = await get(P, grantKey);
      assert.equal(grant.status, 'REVOKED');
      return grant.totalIqd - grant.committedIqd;
    };
    const reservations = [];
    for (let index = 0; index < 20; index++) {
      const plan = await orderPlan(view, k, 'managed-' + expected.completed + '-' + index + '-' + suffix, managedPolicy);
      await transact(plan.items);
      const {pin} = plan.reservation;
      if (index < 15) {
        await transact(await resolveGoodsCampaignBudget(db, pin, pin, k, 'CONSUME', new Date().toISOString()));
      } else {
        reservations.push(plan);
      }
    }
    view = await read(closureCampaign.id);
    await apply(action(view, 'PAUSE', [branches(view)[k]]));
    assert.equal(await grantsAvailable(), 46000);
    const unaffected = await get(S, budget.keyFor(otherPolicy));
    view = await read(closureCampaign.id);
    const end = action(view, 'END_BRANCH', [branches(view)[k]]);
    await apply(end);
    await apply(end);
    assert.equal(await grantsAvailable(), 64000);
    const capture = await read(closureCampaign.id);
    assert.deepEqual(branches(capture)[k].closure, {merchantReleasedIqd:18000,platformReleasedIqd:12000,
      merchantReservedIqd:9000,platformReservedIqd:6000,delegationReleasedIqd:18000});
    const cancelled = 5 - expected.completed;
    for (const [index, {orderId, reservation: {pin}}] of [...reservations].reverse().entries()) {
      const timestamp = new Date().toISOString();
      const state = index < cancelled ? 'RELEASE' : 'CONSUME';
      const ops = await resolveGoodsCampaignBudget(db, pin, pin, k, state, timestamp);
      const order = await get(tables.orders, {orderId});
      const release = state === 'RELEASE'
        ? await prepareOfferUsageRelease(db, order, timestamp) : {operations:[],fields:{}};
      const transition=[...ops, ...release.operations,
        {Put:{TableName:tables.orders,Item:{...order,
          status:state==='RELEASE'?'cancelled':'delivered',...release.fields},
          ...offerUsageOrderFence(order)}}];
      await transact(transition);
      await assert.rejects(transact(transition),{name:'TransactionCanceledException'});
    }
    assert.equal(await grantsAvailable(), expected.grantAvailable);
    assert.equal((await get(tables.journey, {pk:'CAMPAIGN#'+closureCampaign.id,sk:'ORDERS'})).count, expected.completed + 15);
    assert.deepEqual(await get(S, budget.keyFor(otherPolicy)), unaffected);
    const final = branches(await read(closureCampaign.id))[k];
    assert.equal(final.state,'ended');
    assert.equal(final.availableDiscountIqd,0);
    assert.equal(final.balance.merchant.reservedIqd,0);
    assert.equal(final.balance.platform.reservedIqd,0);
    assert.equal(final.balance.merchant.consumedIqd,expected.merchantUsed);
    assert.equal(final.balance.platform.consumedIqd,expected.platformUsed);
    assert.equal(final.balance.merchant.allocatedIqd-final.balance.merchant.consumedIqd,expected.merchantReleased);
    assert.equal(final.balance.platform.allocatedIqd-final.balance.platform.consumedIqd,expected.platformReleased);
    closureEvidence.push({campaignId:closureCampaign.id,businessId:k,otherBusinessId:m,
      orderIds:reservations.map(row=>row.orderId),initialClosure:branches(capture)[k].closure,
      expected,ledger:final.balance,delegationRemainingIqd:await grantsAvailable()});
  }

  const limitedDraft = draft(true, 100, null);
  Object.assign(limitedDraft.branches[0], {merchantIqd: 5400, platformIqd: 1200});
  const oneFunder = await apply(limitedDraft);
  view = await read(oneFunder.id);
  const limitedK = await approve(branches(view)[k], 'one-funder');
  const unaffectedM = await approve(branches(view)[m], 'another-funder');
  view = await read(oneFunder.id);
  await apply(action(view, 'PUBLISH', view.branches));
  const lastPlatform = await orderPlan(view, k, 'last-platform-' + suffix, limitedK);
  const staleBudget = await orderPlan(view, k, 'stale-platform-' + suffix, limitedK);
  await transact(lastPlatform.items);
  const fundedLedger = await get(S, budget.keyFor(limitedK));
  await assert.rejects(transact(staleBudget.items), {name: 'TransactionCanceledException'});
  assert.equal(await get(tables.orders, {orderId: staleBudget.orderId}), undefined);
  assert.deepEqual(await get(S, budget.keyFor(limitedK)), fundedLedger);
  view = await read(oneFunder.id);
  assert.equal(branches(view)[k].balance.merchant.availableIqd, 3600);
  assert.equal(branches(view)[k].balance.platform.availableIqd, 0);
  assert.equal(branches(view)[k].blocker, 'BUDGET_EXHAUSTED');
  assert.equal(branches(view)[k].availableDiscountIqd, 0);
  assert.equal(branches(view)[k].availabilityReason, 'PLATFORM_SHARE_EXHAUSTED');
  assert.equal(branches(view)[m].availableDiscountIqd, 60000);
  assert.equal(branches(view)[m].blocker, null);
  await assert.rejects(orderPlan(view, k, 'after-cap-' + suffix, limitedK), /GOODS_CAMPAIGN_BUDGET_EXHAUSTED/);
  const validM = await orderPlan(view, m, 'valid-branch-' + suffix, unaffectedM);
  await transact(validM.items);
  view = await read(oneFunder.id);
  await apply(action(view, 'END_ALL', view.branches));
  const ended = await read(oneFunder.id);
  assert.ok(ended.branches.every(branch => branch.state === 'ended'));
  await assert.rejects(orderPlan(ended, k, 'after-close-k-' + suffix, limitedK), /OFFER_PAUSED/);
  await assert.rejects(orderPlan(ended, m, 'after-close-m-' + suffix, unaffectedM), /OFFER_PAUSED/);

  const pendingApproval = await apply(draft(true, 100, null));
  view = await read(pendingApproval.id);
  const deferred = await approve(branches(view)[k], 'concurrent', false, true);
  view = await read(pendingApproval.id);
  const endBeforeApproval = action(view, 'END_BRANCH', [branches(view)[k]]);
  const results = await Promise.allSettled([
    deferred.approve(),
    merchant('POST', endBeforeApproval).then(response => {
      if (response.status !== 200) throw Error(response.code);
      return response;
    }),
  ]);
  assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
  view = await read(pendingApproval.id);
  if (results[0].status === 'fulfilled') {
    assert.match(results[1].reason.message, /CAMPAIGN_REVIEW_CHANGED/);
    await apply(action(view, 'END_BRANCH', [branches(view)[k]]));
    assert.ok((await get(S, budget.keyFor(deferred.policyId))).closedAt);
  } else {
    assert.match(results[0].reason.message, /CAMPAIGN_VERSION_REQUIRED|VERSION_OR_STATE_CONFLICT/);
    assert.equal(await get(S, budget.keyFor(deferred.policyId)), undefined);
  }
  view = await read(pendingApproval.id);
  assert.equal(branches(view)[k].state, 'ended');
  assert.equal(branches(view)[m].state, 'inactive');

  const eightBranches = Array.from({length: 8}, (_, index) => {
    const businessId = ('limit-' + index + '-' + suffix).padEnd(150, 'b');
    const itemIds = Array.from({length: 50}, (_, item) =>
      ('item-' + index + '-' + item + '-' + suffix).padEnd(150, 'p'));
    return {businessId, merchantIqd: 9000, platformIqd: 6000, itemIds};
  });
  for (const {businessId, itemIds} of eightBranches) {
    await put(B, {businessId, businessName: businessId, ownerId, cognitoUserId: ownerId, organizationId: org,
      status: 'approved', isActive: true, commercialAgreementId: agreement, commercialAgreementVersion: 1});
    await put(P, {pk: 'BRANCH#' + businessId, sk: 'MENU_VERSION#ACTIVE',
      publishedVersion: 'max-menu', businessId, productCount: itemIds.length});
    for (const productId of itemIds) {
      await put(P, {pk: 'BRANCH#' + businessId, sk: 'MENU_VERSION#max-menu#PRODUCT#' + productId,
        version: 'max-menu', product: {businessId, productId, isAvailable: true}});
    }
  }
  const maxDraft = {...draft(true, 100, null), title: 'حملة الحد الأعلى', branches: eightBranches};
  for(const invalid of [
    {...maxDraft,branches:maxDraft.branches.slice(0,1)},
    {...maxDraft,branches:[...maxDraft.branches,{businessId:'ninth-'+suffix,merchantIqd:10000,platformIqd:0,itemIds:[]}]},
  ]) assert.equal((await merchant('POST',invalid)).status,400);
  const measurements={};
  const send=db.send.bind(db);
  let stage='CREATE';
  db.send=(command,...args)=>{
    if(stage && command instanceof TransactWriteCommand)
      measurements[stage]={actions:command.input.TransactItems.length,jsonBytes:Buffer.byteLength(JSON.stringify(command.input))};
    return send(command,...args);
  };
  try {
    const eight=await apply(maxDraft);
    let maxView=await read(eight.id);
    assert.equal(maxView.branches.length,8);
    stage = null;
    for (const branch of maxView.branches) await approve(branch, 'max');
    maxView = await read(eight.id);
    stage='PUBLISH_ALL_8';
    await apply(action(maxView,'PUBLISH',maxView.branches));
    maxView=await read(eight.id);
    assert.equal(maxView.activeBranches,8);
    stage='END_ALL_8';
    await apply(action(maxView,'END_ALL',maxView.branches));
    assert.ok((await read(eight.id)).branches.every(row=>row.state==='ended'));
  } finally {
    db.send=send;
  }
  assert.equal(Object.keys(measurements).length,3);
  for(const row of Object.values(measurements)) {
    assert.ok(row.actions<=100);
    assert.ok(row.jsonBytes<4*1024*1024);
  }
  if(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR){
    writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR,'campaign-transaction-sizes.json'),
      JSON.stringify(measurements,null,2));
    writeFileSync(join(process.env.WIZZ_MULTI_BRANCH_EVIDENCE_DIR,'campaign-closure-evidence.json'),
      JSON.stringify(closureEvidence,null,2));
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    assert.ok(publishedBuyGet);
    const prior = process.env.OFFERS_BUY_GET_ENABLED;
    process.env.OFFERS_BUY_GET_ENABLED = 'true';
    try {
      const cashIqd = 43100, payableIqd = 37000;
      const buyGet = await confirmPublishedCampaignAtCheckout({campaign:publishedBuyGet, policyId:null,
        code:buyGetCode, quantity:3, discountMinor:20_000_000, totalIqd:cashIqd});
      await deliverConnectedOrder(buyGet.orderId, {cashIqd, payableIqd, commissionIqd:3000});
      const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:buyGet.orderId,
        branchId:k, ownerId, suffix:suffix + '-B', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:'buyGet'});
      t.diagnostic('Buy-get checkout, zero cash refund, and settlement: ' + JSON.stringify(result));
    } finally {
      if (prior === undefined) delete process.env.OFFERS_BUY_GET_ENABLED;
      else process.env.OFFERS_BUY_GET_ENABLED = prior;
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    assert.ok(publishedBundle);
    const bundleFlags = {ENVIRONMENT:'staging', OFFERS_MEAL_BUNDLE_ENABLED:'true', COMMERCIAL_PRICING_MODE:'REQUIRED'};
    const previous = Object.fromEntries(Object.keys(bundleFlags).map(key => [key, process.env[key]]));
    Object.assign(process.env, bundleFlags);
    try {
      const {discountId, code, sideId} = publishedBundle;
      const cashIqd = 43100, payableIqd = 37000;
      const bundle = await confirmPublishedCampaignAtCheckout({
        campaign:{branches:[{businessId:k, discountId}]}, policyId:null,
        code, sideId, discountMinor:10_000_000, totalIqd:cashIqd,
      });
      await deliverConnectedOrder(bundle.orderId, {cashIqd, payableIqd, commissionIqd:3000});
      const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:bundle.orderId,
        branchId:k, ownerId, suffix:suffix + '-M', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:'bundle'});
      t.diagnostic('Meal bundle checkout, allocated cash refund, and settlement: ' + JSON.stringify(result));
    } finally {
      for (const [key, value] of Object.entries(previous)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    assert.ok(publishedGift);
    const flags = {ENVIRONMENT:'staging', OFFERS_MERCHANT_GIFT_ENABLED:'true',
      COMMERCIAL_PRICING_MODE:'REQUIRED', FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous = Object.fromEntries(Object.keys(flags).map(key => [key, process.env[key]]));
    Object.assign(process.env, flags);
    const {discountId, code, productId} = publishedGift;
    const original = await get(tables.products, {productId});
    await put(tables.products, {...original, stock:2});
    try {
      const order = await confirmPublishedCampaignAtCheckout({
        campaign:{branches:[{businessId:k, discountId}]}, policyId:null,
        code, giftProductId:productId, quantity:1, discountMinor:0, totalIqd:23000, referenceFeeIqd:3000,
      });
      await deliverConnectedOrder(order.orderId, {cashIqd:23000, payableIqd:18500, commissionIqd:1500, marginIqd:250});
      const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:order.orderId,
        branchId:k, ownerId, suffix:suffix + '-G', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:'gift'});
      t.diagnostic('Gift checkout, zero cash refund, and settlement: ' + JSON.stringify(result));
    } finally {
      await put(tables.products, original);
      for (const [key, value] of Object.entries(previous)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    const flags = {ENVIRONMENT:'staging', COMMERCIAL_PRICING_MODE:'REQUIRED', FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous = Object.fromEntries(Object.keys(flags).map(key => [key, process.env[key]]));
    Object.assign(process.env, flags);
    try {
      const code = 'UNIT-' + suffix;
      const productId = 'meal-' + k;
      const terms = {
        title:'خصم على كل قطعة', type:'fixedAmount', value:1500, calculationMode:'perItem',
        applicability:'specificItems', applicableItemIds:[productId], unitDiscount:{version:1,maxUnits:2},
        maxDiscountAmount:2000, validFrom:from, validTo:to, selfBudgetIqd:10000,
        clientRequestId:randomUUID(), privateCode:code,
      };
      const created = await merchant('POST',terms,undefined,{view:undefined});
      assert.equal(created.status,201,JSON.stringify(created));
      const {discountId} = created.discount;
      const order = await confirmPublishedCampaignAtCheckout({
        campaign:{branches:[{businessId:k, discountId}]}, policyId:null,
        code, quantity:3, discountMinor:2000000, totalIqd:61000, referenceFeeIqd:3000,
      });
      await deliverConnectedOrder(order.orderId, {cashIqd:61000, payableIqd:53650, commissionIqd:4350, marginIqd:250});
      const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:order.orderId,
        branchId:k, ownerId, suffix:suffix + '-U', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:'cappedUnit'});
      t.diagnostic('Capped unit discount checkout, cash refund, and settlement: ' + JSON.stringify(result));
    } finally {
      for (const [key, value] of Object.entries(previous)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    const flags = {ENVIRONMENT:'staging', COMMERCIAL_PRICING_MODE:'REQUIRED', FINANCIAL_SETTLEMENT_MODEL:'FULL_CASH_AT_DELIVERY_V1'};
    const previous = Object.fromEntries(Object.keys(flags).map(key => [key, process.env[key]]));
    Object.assign(process.env, flags);
    try {
      const code = 'SHARED-UNIT-' + suffix;
      const terms = {
        ...draft(true,5,null), title:'خصم القطعة المشترك للفرعين',
        privateCode:code, type:'fixedAmount', value:1500,
        maxDiscountIqd:2000, unitDiscount:{version:1,maxUnits:2},
        merchantCapIqd:12000, platformCapIqd:8000,
        branches:[k,m].map(businessId=>({
          businessId,merchantIqd:6000,platformIqd:4000,itemIds:['meal-'+businessId],
        })),
      };
      const created = await apply(terms);
      const pending = await read(created.id);
      const sharedUnitPolicy = await approve(branches(pending)[k],'shared-unit',true);
      const firstApproved = await read(created.id);
      await apply(action(firstApproved,'PUBLISH',[branches(firstApproved)[k]],{partialConfirmed:true}));
      const otherPolicy = await approve(branches(pending)[m],'shared-unit');
      const bothApproved = await read(created.id);
      await apply(action(bothApproved,'PUBLISH',[branches(bothApproved)[m]]));
      const published = await read(created.id);
      assert.equal(published.activeBranches,2);
      const untouched = await get(S,budget.keyFor(otherPolicy));
      const order = await confirmPublishedCampaignAtCheckout({
        campaign:published, policyId:sharedUnitPolicy, code, quantity:3,
        discountMinor:2000000, totalIqd:61000, referenceFeeIqd:3000,
        sharedFunding:{merchantIqd:1200,platformIqd:800},
      });
      await deliverConnectedOrder(order.orderId, {cashIqd:61000, payableIqd:54390, commissionIqd:4410, marginIqd:250});
      const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:order.orderId,
        branchId:k, ownerId, suffix:suffix + '-SU', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:'sharedCappedUnit'});
      assert.deepEqual(await get(S,budget.keyFor(otherPolicy)),untouched);
      assert.equal((await get(D,{discountId:branches(published)[m].discountId})).usage_count,0);
      t.diagnostic('Shared multi-branch capped unit checkout, cash refund, and settlement: ' +
        JSON.stringify({...result,campaignId:created.id,fundingPolicyId:sharedUnitPolicy}));
    } finally {
      for (const [key, value] of Object.entries(previous)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    assert.ok(connectedFirstOrder);
    const draftView = await read(connectedFirstOrder.id);
    await apply(action(draftView, 'PUBLISH', draftView.branches));
    const published = await read(connectedFirstOrder.id);
    assert.equal(published.activeBranches,2);
    const customerTag = 'cash-first-order-';
    const order = await confirmPublishedCampaignAtCheckout({campaign:published, policyId:null, customerTag});
    await assert.rejects(orderPlan(published, m, customerTag + suffix), /OFFER_FIRST_ORDER_ONLY/);
    await deliverConnectedOrder(order.orderId, {payableIqd:34225, commissionIqd:2775});
    const result = await verifyConnectedCashReturn({db, tables, get, put, orderId:order.orderId,
      branchId:k, ownerId, suffix:suffix + '-FO', flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
      scenario:'selfFundedPercentage'});
    assert.equal((await get(D,{discountId:branches(published)[m].discountId})).usage_count,0);
    t.diagnostic('First-order offer from Flutter owner creation through cash refund and settlement: ' +
      JSON.stringify({...result,campaignId:published.id}));
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    for (const {key, campaign, days, startMinute, endMinute, utcHour, discountIqd, commissionIqd, settlement} of weeklyTemplates) {
      const draftView = await read(campaign.id);
      await apply(action(draftView, 'PUBLISH', draftView.branches));
      const published = await read(campaign.id);
      const branch = branches(published)[k];
      assert.equal(published.activeBranches,2);
      const expectedSchedule = days.map(day => ({day,startMinute,endMinute}));
      assert.deepEqual(published.weeklySchedule,expectedSchedule);
      assert.deepEqual((await get(D,{discountId:branch.discountId})).weeklySchedule,expectedSchedule);
      const baghdadNow = new Date(Date.now() + 3 * 3600000);
      const daysUntilWindow = (days[0] - baghdadNow.getUTCDay() + 7) % 7;
      const offerTime = Date.UTC(baghdadNow.getUTCFullYear(),baghdadNow.getUTCMonth(),
        baghdadNow.getUTCDate() + daysUntilWindow,utcHour,30);
      await assert.rejects(orderPlan(published,k,'closed-'+key+'-'+suffix,null,undefined,
        {offerTime:offerTime+30*60000}), /OFFER_OUTSIDE_WEEKLY_SCHEDULE/);
      assert.equal((await get(D,{discountId:branch.discountId})).usage_count,0);
      const order = await confirmPublishedCampaignAtCheckout({
        campaign:published,policyId:null,customerTag:'cash-weekly-'+key+'-',offerTime,
        discountMinor:discountIqd*1000,totalIqd:43100-discountIqd,
      });
      await deliverConnectedOrder(order.orderId,{
        cashIqd:43100-discountIqd,payableIqd:40000-discountIqd-commissionIqd,commissionIqd,
      });
      const result = await verifyConnectedCashReturn({db,tables,get,put,orderId:order.orderId,
        branchId:k,ownerId,suffix:suffix+'-'+key,flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,
        scenario:settlement});
      t.diagnostic('Weekly '+key+' from Flutter owner creation through settlement: ' +
        JSON.stringify({...result,campaignId:published.id,baghdadWindowInstant:new Date(offerTime).toISOString()}));
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    const addHistory = async (userId, days) => {
      for (const day of days) {
        await put(tables.orders,{orderId:randomUUID(),storeId:m,userSub:userId,status:'delivered',
          deliveredAt:new Date(Date.now()-day*86400000).toISOString()});
      }
    };
    for (const template of audienceTemplates) {
      const {campaign,audience,code,productPrefix,historyDays,rejectionDays,minimum,discountIqd,commissionIqd,settlement}=template;
      const draftView=await read(campaign.id);
      await apply(action(draftView,'PUBLISH',draftView.branches));
      const published=await read(campaign.id);
      const {discountId}=branches(published)[k];
      const raw=await get(D,{discountId});
      assert.equal(raw.merchantAudience,audience);
      assert.equal(raw.privateCode,code?.toUpperCase());
      assert.equal(raw.minimumOrderAmount,minimum);
      const productId=productPrefix+k;
      const items=[{productId,quantity:2}];
      const rejectedId='cash-rejected-'+audience+'-'+suffix;
      await addHistory(rejectedId,rejectionDays);
      await assert.rejects(orderPlan(published,k,rejectedId,null,code,{items}),/OFFER_NOT_ELIGIBLE/);
      assert.equal((await get(D,{discountId})).usage_count,0);
      const customerTag='cash-audience-'+audience+'-';
      const userId=customerTag+suffix;
      await addHistory(userId,historyDays);
      if (code) await assert.rejects(orderPlan(published,k,userId,null,undefined,{items}),/DISCOUNT_UNAVAILABLE/);
      if (minimum) {
        const identity={sub:userId,userId};
        const goods=await products.price({branchId:k,items});
        await assert.rejects(resolveDiscount({db,branchId:k,discountId,identity,
          customer:await customerState(db,identity),subtotal:(minimum-1)*1000,deliveryFee:0,
          items:catalogItems(goods),allocationFingerprint:goods.fingerprint}),/OFFER_MINIMUM_ORDER/);
      }
      const order=await confirmPublishedCampaignAtCheckout({
        campaign:published,policyId:null,customerTag,productId,code,
        discountMinor:discountIqd*1000,totalIqd:43100-discountIqd,
      });
      await deliverConnectedOrder(order.orderId,{
        cashIqd:43100-discountIqd,payableIqd:40000-discountIqd-commissionIqd,commissionIqd,
      });
      if (minimum) await assert.rejects(orderPlan(published,k,userId,null,code,{items}),/OFFER_NOT_ELIGIBLE/);
      const result=await verifyConnectedCashReturn({db,tables,get,put,orderId:order.orderId,branchId:k,ownerId,
        suffix:suffix+'-'+audience.slice(0,-3),flutter:process.env.WIZZ_CAMPAIGN_OWNER_FLUTTER,scenario:settlement});
      t.diagnostic('Audience '+audience+' from Flutter owner creation through settlement: ' +
        JSON.stringify({...result,campaignId:published.id}));
    }
  }

  if (process.env.WIZZ_CAMPAIGN_CUSTOMER_FLUTTER) {
    const id = 'delivery-support-' + suffix;
    const budgetKey = {pk:'DELIVERY_BUDGET#' + id, sk:'VERSION#1'};
    const values = {schemaVersion:1,id,version:1,merchantId:org,branchId:k,origin:'SHARED',
      effectiveFrom:from,effectiveTo:to,customerRule:{kind:'CAPPED_PRICE',amount:parseIqd('2000')},
      funding:{kind:'SHARED_RATIO',merchantNumerator:3,denominator:5,merchantCap:parseIqd('660'),platformCap:parseIqd('440')},
      eligibility:{regionIds:[zone],maximumRoadMeters:5000,minimumGoods:parseIqd('10000'),
        minimumGoodsBasis:'AFTER_GOODS_DISCOUNTS',audience:'ALL',goodsDiscountStacking:'ALLOW'},
      limits:{merchantPerOrder:parseIqd('660'),platformPerOrder:parseIqd('440'),
        merchantBudget:parseIqd('6000'),platformBudget:parseIqd('4000'),perCustomerUses:2},
      onUnavailable:'NORMAL_TARIFF'};
    ctx.deliveryFundingEnabled = true;
    const draft = await staffAction(manager,k,{action:'SAVE_DELIVERY',id,baseVersion:0,draftVersion:0,
      businessIds:[k],values,reason:'عرض دعم توصيل للاختبار المحلي'});
    assert.equal(await get(S,{pk:'DELIVERY_FUNDING#'+id,sk:'CURRENT'}),undefined);
    assert.equal(await get(S,budgetKey),undefined);
    const acceptance = await staffAction(owner,k,{action:'ACCEPT_DELIVERY',id,baseVersion:0,
      draftVersion:draft.draftVersion,hash:draft.hash});
    assert.equal(acceptance.publishedVersion,1);
    const active = await get(S,{pk:'DELIVERY_FUNDING#'+id,sk:'CURRENT'});
    assert.equal(active.acceptedBy,ownerId);
    assert.equal(active.approvedBy,manager.actor.employeeId);
    const order = await confirmPublishedCampaignAtCheckout({quantity:1,discountMinor:0,totalIqd:22000,
      deliverySupport:{id,budgetKey}});
    await deliverConnectedOrder(order.orderId,{cashIqd:22000,payableIqd:17840,commissionIqd:1500,enableDeliveryFunding:true});
    const captured = await get(S,{pk:'DELIVERY_RESERVATION#'+order.orderId,sk:'META'});
    assert.equal(captured.status,'CAPTURED');
    const balance = await get(S,budgetKey);
    assert.deepEqual([balance.merchantReserved,balance.platformReserved,balance.merchantSpent,balance.platformSpent],
      [0,0,660000,440000]);
    const allocation = (await get(tables.orders,{orderId:order.orderId})).financialSnapshot.deliveryFunding.allocation;
    assert.equal(allocation.referenceFee.minorAmount,3100000);
    assert.equal(allocation.customerFee.minorAmount,2000000);

    const staffKey = {pk:'EMPLOYEE#'+manager.actor.employeeId,sk:'PROFILE'};
    const staffRow = await get(S,staffKey);
    const authorizeBranch = async () => ({actorId:manager.actor.employeeId,branchId:k,
      guards:[exactCheck(S,staffKey,staffRow)]});
    const scheduleKey = {pk:'BRANCH#'+k,sk:'SETTLEMENT_SCHEDULE#CURRENT'};
    const scheduleRow = await get(P,scheduleKey);
    const previews = createMerchantSettlementPreviewReader({db,authorizeBranch,readSchedule:async()=>scheduleRow.schedule});
    const delivered = await get(tables.orders,{orderId:order.orderId});
    const selection = {branchId:k,orderIds:[order.orderId],at:delivered.deliveredAt};
    const batches = createMerchantSettlementBatchService({db,authorizeBranch,
      readSchedule:async()=>({schedule:scheduleRow.schedule,guard:exactCheck(P,scheduleKey,scheduleRow)}),
      now:()=>Date.parse(delivered.deliveredAt)+14*86400000});
    const preview = await previews.preview(selection);
    const statement = await batches.create({...selection,requestId:randomUUID(),previewId:preview.previewId});
    const {batchId,batchDigest,period} = statement.header;
    const approveStatement = createMerchantStatementApproval({db,authorize:authorizeBranch,
      readBatch:input=>batches.read(input),now:()=>Date.parse(delivered.deliveredAt)+14*86400000+1000});
    assert.equal((await approveStatement({branchId:k,batchId,batchDigest,
      ...(period.kind === 'MERCHANT_OFF_CYCLE_PERIOD' ? {confirmOffCycle:true} : {})})).approval.status,
      'APPROVED_NOT_PAID');
    const [line] = (await batches.read({branchId:k,batchId})).lines;
    assert.equal(line.orderId,order.orderId);
    assert.deepEqual(['merchantNet','customerDeliveryFee','merchantDeliverySupport',
      'platformDeliveryPromotionFunding','referenceDeliveryFee','deliveryPromotionSubsidy'].map(key=>line.accrual.amounts[key].minorAmount),
      [17840000,2000000,660000,440000,3100000,1100000]);
    t.diagnostic('Approved delivery support and statement: '+JSON.stringify({id,orderId:order.orderId,batchId}));
  }

  assert.equal((await merchant('GET', undefined, {
    sub: 'manager-' + suffix, ownerId, businessId: k, administrationGuards: [],
  })).status, 403);
});
