'use strict';

const assert = require('node:assert/strict');
const {randomUUID} = require('node:crypto');
const {createServer} = require('node:http');
const {execFile} = require('node:child_process');
const {promisify} = require('node:util');
const {resolve} = require('node:path');

const workspace = resolve(__dirname, '../../../..');
const central = resolve(workspace, 'whizzCentralPlatform-stg/backend');
const wallet = resolve(central, 'wallet-service');
const runtime = name => require(resolve(wallet, 'dist', name));
const {createCustomerCashCase} = runtime('customerCashCase');
const {CASE_POLICY_PK, CASE_POLICY_DEFAULTS} = runtime('exceptionCasePolicy');
const {createPostDeliveryGoodsReturns, preparePostDeliveryGoodsReturn} = runtime('postDeliveryGoodsReturn');
const {exactCheck} = runtime('driverFinancialTransaction');
const {createMerchantSettlementPreviewReader} = runtime('merchantSettlementPreview');
const {createMerchantSettlementBatchService} = runtime('merchantSettlementBatch');
const {createMerchantStatementApproval} = runtime('merchantStatementApproval');
const {createMerchantPayoutService} = runtime('merchantPayout');
const {createCustomerOrderComplaints, KEY} = require(resolve(central, 'staff-service/customer-order-complaints'));
const {route:correctMerchant} = require(resolve(central, 'staff-service/merchant-corrections'));
const {seed:seedCashbox} = require(resolve(wallet, 'test/helpers/cashbox-accounting-251-seed.cjs'));

async function receiveInFlutter({flutter, receipts, orderId, branchId, caseId, lineId}) {
  const token = randomUUID();
  let failure, received;
  const server = createServer(async (request, response) => {
    const send = (status, body) => response.writeHead(status, {'Content-Type':'application/json'}).end(JSON.stringify(body));
    if (request.method !== 'POST' || request.headers.authorization !== 'Bearer ' + token) {
      return send(403, {success:false});
    }
    try {
      const chunks = [];
      for await (const chunk of request) chunks.push(chunk);
      const data = JSON.parse(Buffer.concat(chunks));
      const operation = request.url.slice(1);
      assert.ok(['read_post_delivery_return', 'record_post_delivery_receipt'].includes(operation));
      assert.deepEqual([data.orderId, data.branchId], [orderId, branchId]);
      if (operation === 'record_post_delivery_receipt') {
        assert.equal(received, undefined);
        assert.deepEqual([data.caseId, data.expectedVersion], [caseId, 1]);
        assert.deepEqual(data.items, [{lineId, receivedQty:1, condition:'DAMAGED', unitConditions:['DAMAGED']}]);
      }
      const result = await receipts(operation, data);
      if (operation === 'record_post_delivery_receipt') received = result;
      return send(200, result);
    } catch (error) {
      failure = error;
      return send(500, {success:false});
    }
  });
  await new Promise((ready, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', ready);
  });
  try {
    await promisify(execFile)(flutter, [
      'test', '--no-pub', '-r', 'expanded',
      '--plain-name', 'records the checkout order return through the branch UI',
      '--dart-define=WIZZ_RECEIPT_LOCAL_PORT=' + server.address().port,
      '--dart-define=WIZZ_RECEIPT_LOCAL_TOKEN=' + token,
      '--dart-define=WIZZ_RECEIPT_ORDER_ID=' + orderId,
      '--dart-define=WIZZ_RECEIPT_BRANCH_ID=' + branchId,
      'test/post_delivery_receipt_panel_test.dart',
    ], {cwd:resolve(workspace, 'whizzMerchants-stg/frontend'), timeout:90_000});
  } catch (error) {
    throw failure ?? Error(error.stdout || error.message);
  } finally {
    server.closeAllConnections();
    await new Promise(done => server.close(done));
  }
  assert.ifError(failure);
  assert.equal(received.orderId, orderId);
  return received;
}

async function verifyConnectedCashReturn({db, tables, get, put, orderId, branchId, ownerId, suffix, flutter, scenario = 'shared'}) {
  const order = await get(tables.orders, {orderId});
  assert.equal(order.status, 'delivered');
  const expectations = {
    shared:{quantity:2, cashIqd:40100, refundIqd:18500, correctionIqd:19100, payableIqd:35335,
      funded:[1800,1200], reversed:[900,600]},
    selfFundedPercentage:{quantity:2, cashIqd:40100, refundIqd:18500, correctionIqd:18500, payableIqd:34225,
      funded:[3000,0], reversed:[1500,0]},
    thursdayNight:{quantity:2, cashIqd:37100, refundIqd:17000, correctionIqd:17000, payableIqd:31450,
      funded:[6000,0], reversed:[3000,0]},
    frequentDrinks:{quantity:2, cashIqd:33100, refundIqd:15000, correctionIqd:15000, payableIqd:27750,
      funded:[10000,0], reversed:[5000,0]},
    buyGet:{quantity:3, cashIqd:43100, refundIqd:0, correctionIqd:0, payableIqd:37000,
      funded:[20000,0], reversed:[20000,0]},
    cappedUnit:{quantity:3, cashIqd:61000, refundIqd:19000, correctionIqd:19000, payableIqd:53650, openingCash:60000,
      funded:[2000,0], reversed:[1000,0]},
    sharedCappedUnit:{quantity:3, cashIqd:61000, refundIqd:19000, correctionIqd:19400, payableIqd:54390, openingCash:60000,
      funded:[1200,800], reversed:[600,400]},
    gift:{quantity:1, cashIqd:23000, refundIqd:0, correctionIqd:0, payableIqd:18500,
      funded:[20000,0], reversed:[20000,0]},
    bundle:{quantity:2, cashIqd:43100, refundIqd:13333, correctionIqd:13333, payableIqd:37000,
      funded:[10000,0], reversed:[6667,0]},
  };
  const {quantity, cashIqd, refundIqd, correctionIqd, payableIqd, funded, reversed,
    openingCash = 40000} = expectations[scenario];
  const freeReturn = scenario === 'buyGet' || scenario === 'gift';
  const returnedItem = order.items.find(item => scenario === 'gift'
    ? item.lineId?.startsWith('GIFT#')
    : item.quantity === quantity);
  assert.ok(returnedItem);
  const netIqd = payableIqd - correctionIqd;
  const readCashbox = () => get(tables.platform, {pk:'MERCHANT_CASHBOX#' + cashboxCode, sk:'BALANCE'});
  const {lineId} = returnedItem;
  const lines = [{lineId, quantity:1}];
  const manager = '11111111-1111-4111-8111-111111111111';
  const employeeKey = {pk:'EMPLOYEE#' + manager, sk:'PROFILE'};
  const employee = {...employeeKey, employeeId:manager, status:'ACTIVE', roles:['platform_manager'],
    scope:{allRegions:true}, version:1, approvalLimit:100000};
  await put(tables.policy, employee);
  const guard = () => exactCheck(tables.policy, employeeKey, employee);
  const policyKey = {pk:CASE_POLICY_PK, sk:'CURRENT'};
  const policy = {...policyKey, version:1, policyVersion:'cases-1', values:CASE_POLICY_DEFAULTS};
  await put(tables.policy, policy);
  const cashboxCode = 'CASH-' + suffix.toUpperCase();
  const written = [];
  seedCashbox({get:(table, key) => table === tables.policy && key.pk === employeeKey.pk ? employee : undefined,
    put:(table, row) => written.push([table, row])}, cashboxCode, manager, openingCash);
  await Promise.all(written.map(([table, row]) => put(table, row)));

  const now = () => Date.parse(order.deliveredAt) + 60000;
  const customer = {kind:'CUSTOMER', subjectId:order.userSub};
  const staff = {kind:'STAFF', subjectId:manager};
  let actor = customer;
  const cash = createCustomerCashCase({db, now, authenticate:async () => actor, authorizeStaff:async () => [guard()]});
  const cashKey = {orderId, sk:'CUSTOMER_CASH_REVIEW'};
  const cashAction = async (action, extra) => ({orderId, action,
    expectedVersion:(await get(tables.holds, cashKey))?.version ?? 0,
    idempotencyKey:randomUUID(), reason:'متابعة الرد النقدي للاختبار المحلي', ...extra});
  const doCash = async (action, extra) => cash.execute(await cashAction(action, extra));
  if (!freeReturn) await doCash('REPORT_CASH_PAYMENT', {reportedPaidIqd:cashIqd, confirmActualPayment:true});

  const complaints = createCustomerOrderComplaints({db, now, authenticate:async () => actor,
    authorizeStaff:async () => ({guard:guard(), employee}),
    policy:async () => ({snapshot:{values:CASE_POLICY_DEFAULTS}, condition:exactCheck(tables.policy, policyKey, policy)}),
    phase:(_policy, priority, startedAt) => ({priority, startedAt}),
    verifyVoucher:async () => ({guards:[]}),
    index:async item => ({Put:{TableName:tables.lifecycle, Item:{operationId:'EXCEPTION_CASE#' + item.caseId, ...item}}}),
    prepareGoodsReturn:preparePostDeliveryGoodsReturn,
  });
  const complaintKey = {orderId, sk:KEY};
  const complain = async (action, extra) => complaints.execute({orderId, action, requestId:randomUUID(),
    expectedVersion:(await get(tables.holds, complaintKey))?.version ?? 0, ...extra});
  const {caseId} = await complain('OPEN', {type:'QUALITY', reason:'مرتجع قطعة واحدة من الطلب'});
  actor = staff;
  await complain('CLAIM', {reason:'معالجة المرتجع للاختبار'});
  const [{id:evidenceId}] = (await get(tables.holds, complaintKey)).evidence;
  await complain('PLAN_GOODS_RETURN', {returnMethod:'CUSTOMER_DIRECT', lines,
    evidenceIds:[evidenceId], reason:'استلام قطعة في الفرع الأصلي'});
  const device = {kind:'MERCHANT_OPERATOR', subjectId:'cashier', ownerId, branchId, deviceId:'test-device', sessionId:'test-session'};
  const receipts = createPostDeliveryGoodsReturns({db, now, authorize:async () => ({actor:device, guards:[guard()]})});
  const receipt = await receiveInFlutter({flutter, receipts, orderId, branchId, caseId, lineId});
  assert.equal(receipt.status, 'RECEIVED');

  const refundId = randomUUID();
  const voucher = freeReturn ? null : await refundCash();
  assert.equal((await readCashbox()).balanceIqd, openingCash - refundIqd);
  async function refundCash() {
    await doCash('APPROVE_GOODS_CASH_REFUND', {refundId, cashboxCode, returnVersion:2, goodsLines:lines});
    const execute = await cashAction('EXECUTE_CUSTOMER_REFUND', {
      refundId, reference:'سند اختبار رد النقد', confirmPhysicalExecution:true,
    });
    await cash.execute(execute);
    await cash.execute(execute);
    actor = customer;
    await doCash('ACKNOWLEDGE_CUSTOMER_REFUND', {refundId, confirmFullReceipt:true});
    actor = staff;
    await doCash('RECONCILE_CUSTOMER_REFUND', {refundId, reference:'مطابقة سند الرد الاختباري'});
    const refund = (await get(tables.holds, cashKey)).refunds.refunds.find(row => row.refundId === refundId);
    assert.equal(refund.amountIqd, refundIqd);
    assert.ok(refund.voucherNumber);
    return refund.voucherNumber;
  }

  const correct = input => correctMerchant({db}, {staff:{employeeId:manager,
    authTime:Math.floor(Date.now()/1000), mfaEnrolled:true}}, 'POST', {branchId, ...input});
  const action = freeReturn ? 'REQUEST_FREE_GOODS_RETURN_CORRECTION' : 'REQUEST_GOODS_REFUND_CORRECTION';
  const request = {action, requestId:randomUUID(), ...(freeReturn ? {caseId} : {}),
    orderId, refundId, acceptedLines:lines, reference:'CONNECTED-UNIT-RETURN', reason:'تصحيح استحقاق المطعم للاختبار'};
  const {correction} = await correct(request);
  assert.equal(correction.amountIqd, correctionIqd);
  const approve = {action:'APPROVE_SETTLEMENT_CORRECTION', requestId:randomUUID(), correctionId:correction.correctionId,
    version:1, reason:'اعتماد التصحيح بعد مطابقة النقد'};
  assert.equal((await correct(approve)).correction.status, 'POSTED');
  assert.equal((await correct(approve)).correction.status, 'POSTED');

  assert.equal((await complain('CLOSE_GOODS_RETURN', {reason:'حُسمت حالة القطعة المستلمة', deniedLines:[]})).status, 'CLOSED');
  if (freeReturn) {
    assert.equal(await get(tables.holds, cashKey), undefined);
    await assert.rejects(correct({...request, requestId:randomUUID()}), /GOODS_UNIT_REFUND_ALREADY_CORRECTED/);
  }
  const readReport = () => correctMerchant({db}, {owner:{subjectId:ownerId, revalidate:async () => {}}}, 'GET',
    {view:'settlement-corrections', branchId, orderId});
  const report = await readReport();
  assert.equal(report.items.length, 1);
  assert.equal(report.items[0].cashMovement?.voucherNumber ?? null, voucher);
  assert.deepEqual(report.budgetMovements.map(row => [row.kind, row.merchantIqd, row.platformIqd]),
    [['RESERVE',...funded], ['CONSUME',...funded], ['REVERSE',...reversed]]);
  assert.equal(report.budgetMovements.at(-1).refundId, refundId);

  const schedule = {schemaVersion:1, version:1, frequency:'WEEKLY', anchorLocalDate:'2026-10-01', timezone:'Asia/Baghdad'};
  const scheduleKey = {pk:'BRANCH#' + branchId, sk:'SETTLEMENT_SCHEDULE#CURRENT'};
  const scheduleRecord = {...scheduleKey, enabled:true, version:1, schedule};
  await put(tables.platform, scheduleRecord);
  const authorizeBranch = async () => ({actorId:manager, branchId, guards:[guard()]});
  const previews = createMerchantSettlementPreviewReader({db, authorizeBranch, readSchedule:async () => schedule});
  const batches = createMerchantSettlementBatchService({db, authorizeBranch,
    readSchedule:async () => ({schedule, guard:exactCheck(tables.platform, scheduleKey, scheduleRecord)}),
    now:() => now() + 14 * 86400000});
  const selection = {branchId, orderIds:[orderId], at:order.deliveredAt};
  const preview = await previews.preview(selection);
  const batch = await batches.create({...selection, requestId:randomUUID(), previewId:preview.previewId});
  const {batchId, batchDigest, period} = batch.header;
  assert.equal(batch.lines[0].orderId, orderId);
  const payable = await get(tables.holds, {orderId, sk:'MERCHANT_PAYABLE'});
  assert.equal(payable.amount, payableIqd);
  assert.equal(payable.settlementBatchId, batchId);

  const approveStatement = createMerchantStatementApproval({db, authorize:authorizeBranch,
    readBatch:input => batches.read(input), now:() => now() + 14 * 86400000 + 1000});
  await approveStatement({branchId, batchId, batchDigest,
    ...(period.kind === 'MERCHANT_OFF_CYCLE_PERIOD' ? {confirmOffCycle:true} : {})});
  const policyRecord = await get(tables.platform, {pk:'OPERATIONAL_SETTINGS#MERCHANT_CORRECTIONS', sk:'CURRENT'});
  assert.equal(policyRecord.recoveryMode, 'OFFSET_NEXT_SETTLEMENT');
  let payoutTime = now() + 14 * 86400000 + 2000;
  const payoutService = createMerchantPayoutService({db, now:() => payoutTime,
    readBatch:(branchId, batchId) => batches.read({branchId, batchId}),
    listBatches:branchId => batches.list({branchId, limit:20}),
    authorize:async (selectedBranch, action) => {
      assert.equal(selectedBranch, branchId);
      return action === 'OWNER'
        ? {actorId:ownerId, owner:true, guards:[]}
        : {actorId:manager, owner:false, guards:[guard()]};
    },
  });
  let {payout} = await payoutService.act({action:'REQUEST_PAYOUT', branchId, batchId, batchDigest,
    requestId:randomUUID(), method:'CASH'});
  assert.equal(payout.amount.minorAmount, netIqd * 1000);
  assert.deepEqual((payout.correctionSettlement?.allocations ?? []).map(row => [row.correctionId, row.amountIqd]),
    freeReturn ? [] : [[correction.correctionId, correctionIqd]]);
  async function advancePayout(action, details = {}) {
    payoutTime += 1000;
    ({payout} = await payoutService.act({action, branchId, payoutId:payout.payoutId, version:payout.version,
      requestId:randomUUID(), ...details}));
  }
  await advancePayout('APPROVE_PAYOUT');
  await advancePayout('BEGIN_PAYOUT');
  await advancePayout('RECORD_PAYOUT_EXECUTION', {cashboxId:cashboxCode, actualAmount:netIqd, destinationConfirmed:true});
  await advancePayout('ACK_PAYOUT_RECEIPT', {receivedAmount:netIqd, accepted:true});
  await advancePayout('RECONCILE_PAYOUT');
  assert.equal(payout.status, 'PAID');
  const paid = await get(tables.holds, {orderId, sk:'MERCHANT_PAYABLE'});
  assert.equal(paid.paidPayoutId, payout.payoutId);
  assert.equal(paid.status, 'PAID');
  const [settled] = (await readReport()).items;
  assert.equal(settled.cashMovement?.voucherNumber ?? null, voucher);
  assert.equal(settled.lastSettlementBatchId, freeReturn ? undefined : batchId);
  assert.equal(settled.settledIqd, correctionIqd);
  assert.equal(settled.remainingIqd, 0);
  assert.equal((await readCashbox()).balanceIqd, openingCash - refundIqd - netIqd);
  return {orderId, refundId, refundIqd, voucher, batchId, netIqd};
}

module.exports = {verifyConnectedCashReturn};
