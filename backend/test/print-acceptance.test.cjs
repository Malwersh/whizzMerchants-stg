'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');

const table = 'staging-MerchantPlatform';
const branchId = 'restaurant';
const at = '2026-12-11T16:20:00.000Z';

function fixture({ before = {}, after = {}, policy = {}, live = {}, scheduledPreparationEnabled = false } = {}) {
  class GetCommand { constructor(input) { this.input = input; } }
  class TransactWriteCommand { constructor(input) { this.input = input; } }
  const module = { exports: {} };
  vm.runInNewContext(fs.readFileSync(require.resolve('../functions/streams/print_acceptance_handler'), 'utf8'), {
    module, exports: module.exports, console: { error() {} }, require(name) {
      if (name === '@aws-sdk/lib-dynamodb') return { GetCommand, TransactWriteCommand };
      if (name === '@aws-sdk/client-dynamodb') return {};
      if (name === '@aws-sdk/util-dynamodb') return { unmarshall: value => value };
      return require(name);
    },
  });
  const records = new Map();
  const key = (name, item) => name + JSON.stringify(
    item.PK ? [item.PK, item.SK] : item.pk ? [item.pk, item.sk] : [item.businessId]);
  const save = (name, item) => records.set(key(name, item), item);
  const branch = { businessId: branchId, ownerId: 'owner', cognitoUserId: 'owner', status: 'approved' };
  const settings = {
    pk: 'BRANCH#' + branchId, sk: 'PRINT_POLICY', ownerId: 'owner', version: 4,
    automatic: true, deviceId: 'main', printCutover: {mode:'CENTRAL'}, automationActivatedAt: '2026-12-11T16:00:00.000Z',
    targets: { kitchen: 'thermal-1', customer: 'thermal-2' }, receipts: { kitchen: 2, customer: 1 },
    ...policy,
  };
  const previous = { PK: 'ORDER#example', SK: 'META', businessId: branchId, status: 'pending', ...before };
  const next = {
    ...previous, status: 'confirmed', confirmedAt: at,
    merchantResponseActor: { kind: 'MERCHANT', subjectId: 'employee' },
    ...after,
  };
  save(table, settings);
  save('WhizzMerchants_Businesses', branch);
  save('WizzOrders', { ...next, ...live });
  let failWrite = false;
  const writes = [];
  const db = { async send(command) {
    if (command instanceof GetCommand) return { Item: records.get(key(command.input.TableName, command.input.Key)) };
    const ops = command.input.TransactItems;
    writes.push(ops);
    if (failWrite || ops.some(op => op.Put && records.has(key(op.Put.TableName, op.Put.Item)))) {
      failWrite = false;
      throw Object.assign(new Error('conflict'), { name: 'TransactionCanceledException' });
    }
    for (const op of ops) if (op.Put) save(op.Put.TableName, op.Put.Item);
    return {};
  } };
  const handler = module.exports.create({ db, scheduledPreparationEnabled, now: () => Date.parse(at) });
  const record = { eventName: 'MODIFY', dynamodb: { SequenceNumber: '9400', OldImage: previous, NewImage: next } };
  return { run: () => handler({ Records: [record] }), writes, records, key, save,
    failOnce: () => { failWrite = true; },
    jobs: () => [...records.values()].filter(item => item.sk?.startsWith('PRINT_JOB#')) };
}

test('manual and system acceptance both create independently routed jobs without replay duplicates', async () => {
  for (const actor of [{ kind: 'MERCHANT', subjectId: 'employee' }, { kind: 'SYSTEM', subjectId: 'worker' }]) {
    const f = fixture({ after: { merchantResponseActor: actor } });
    const results = await Promise.all([f.run(), f.run(), f.run()]);
    assert.equal(results.every(result => result.batchItemFailures.length === 0), true);
    assert.equal(f.jobs().length, 2);
    const kitchen = f.jobs().find(job => job.receiptType === 'kitchen');
    const customer = f.jobs().find(job => job.receiptType === 'customer');
    assert.equal(kitchen.printerId, 'thermal-1');
    assert.equal(kitchen.copies, 2);
    assert.equal(customer.printerId, 'thermal-2');
    assert.equal(customer.copies, 1);
    assert.equal(kitchen.operation, 'AUTOMATIC');
    assert.equal(kitchen.requestedBy, 'SYSTEM');
    assert.equal(kitchen.acceptedBy, actor.kind === 'MERCHANT' ? 'employee' : undefined);
  }
});

test('failed transaction is returned for replay without leaving a partial receipt set', async () => {
  const f = fixture();
  f.failOnce();
  assert.equal((await f.run()).batchItemFailures[0].itemIdentifier, '9400');
  assert.equal(f.jobs().length, 0);
  assert.equal((await f.run()).batchItemFailures.length, 0);
  assert.equal(f.jobs().length, 2);
});

test('skips unactivated, pre-cutover, unaccepted, scheduled, cancelled and foreign orders', async () => {
  for (const overrides of [
    { policy: { automationActivatedAt: undefined } },
    { policy: { automationActivatedAt: '2026-12-11T16:25:00.000Z' } },
    { policy: { automatic: false } },
    { policy: { printCutover: {mode: 'PAUSED'} } },
    { after: { scheduledTime: '2026-12-11T19:00:00.000Z' } },
    { before: { status: 'confirmed' } },
    { after: { status: 'pending' } },
    { after: { scheduledAt: '2026-12-11T19:00:00.000Z' } },
    { live: { status: 'cancelled' } },
    { live: { businessId: 'another-branch' } },
    { policy: { ownerId: 'former-owner' } },
  ]) {
    const f = fixture(overrides);
    assert.equal((await f.run()).batchItemFailures.length, 0);
    assert.equal(f.jobs().length, 0);
  }
});

test('a disabled receipt type does not produce a job', async () => {
  const f = fixture({ policy: { receipts: { kitchen: 0, customer: 1 } } });
  assert.equal((await f.run()).batchItemFailures.length, 0);
  assert.equal(f.jobs().length, 1);
  assert.equal(f.jobs()[0].receiptType, 'customer');
});


test('scheduled orders print once at the recorded start of preparation', async () => {
  const release = '2026-12-11T18:45:00.000Z';
  const before = {
    status: 'confirmed', confirmedAt: at, scheduledAt: '2026-12-11T19:00:00.000Z',
  };
  const after = { status: 'preparing', inKitchenAt: release };
  const policy = { automationActivatedAt: '2026-12-11T17:00:00.000Z' };
  const disabled = fixture({ before, after, policy });
  await disabled.run();
  assert.equal(disabled.jobs().length, 0);
  const f = fixture({ before, after, policy, scheduledPreparationEnabled:true });
  await Promise.all([f.run(), f.run()]);
  assert.equal(f.jobs().length, 2);
  assert.ok(f.jobs().every(job => job.preparationReleasedAt === release));
  const orderCheck = f.writes[0].find(entry => entry.ConditionCheck?.TableName === 'WizzOrders').ConditionCheck;
  assert.equal(orderCheck.ExpressionAttributeValues[':released'], release);
});

test('scheduled release needs a current preparation timestamp after activation', async () => {
  const before = { status: 'confirmed', confirmedAt: at, scheduled: true };
  const release = '2026-12-11T18:45:00.000Z';
  const after = { status: 'in_kitchen', inKitchenAt: release };
  for (const scenario of [
    { after: {...after, inKitchenAt: null} },
    { after: {...after, inKitchenAt: '2026-12-11T16:15:00.000Z'} },
    { after: {...after, confirmedAt: release} },
    { live: {inKitchenAt: '2026-12-11T18:46:00.000Z'} },
    { live: {status: 'cancelled'} },
    { policy: {automationActivatedAt: '2026-12-11T18:46:00.000Z'} },
  ]) {
    const f = fixture({before, after, ...scenario});
    await f.run();
    assert.equal(f.jobs().length, 0);
  }
});


test('engine sends both accepted templates independently and retries only a proven unsent job',async()=>{
 const f=fixture({after:{items:[{name:'اختبار',quantity:2,price:3000},
  {name:'اختبار',quantity:1,unitPrice:0,benefitKind:'MERCHANT_GIFT',referenceMinor:3000000}],
  paymentMethod:'COD',pricing:{goodsSubtotal:6000,total:6000}}});
 await Promise.all([f.run(),f.run()]);
 const {create}=require('../functions/auth/branch_print_jobs');
 const pk='BRANCH#'+branchId;
 f.save(table,{pk,sk:'PRINT_CATALOG#main',ownerId:'owner',deviceVersion:1,
  printers:[{id:'thermal-1',type:'kitchen'},{id:'thermal-2',type:'customer'}]});
 let time=100;
 const engine=create({
  table,ordersTable:'WizzOrders',now:()=>time,
  get:async(_,name,k)=>f.records.get(f.key(name,k)),
  rows:async(_,key,prefix)=>[...f.records.values()].filter(row=>row.pk===key&&row.sk.startsWith(prefix)),
  check:()=>({}),put:row=>({Put:{Item:row}}),
  tx:async(_,ops)=>{for(const op of ops)if(op.Put)f.save(table,op.Put.Item);},
  fail:code=>{throw Error(code);},
 });
 const context={b:{businessId:branchId,ownerId:'owner'},d:{pk,deviceId:'main',version:1},common:[]};
 const run=input=>engine.run(null,context,input);
 await assert.rejects(engine.run(null,{...context,d:{...context.d,deviceId:'secondary'}},{action:'claim_print_job'}),/PRINT_PRIMARY_DEVICE_REQUIRED/);
 const first=(await run({action:'claim_print_job'})).job;
 assert.equal((await run({action:'verify_print_claim',jobId:first.jobId,claimId:first.claimId})).authorized,true);
 await run({action:'complete_print_job',jobId:first.jobId,claimId:first.claimId,status:'FAILED',beforeSend:true});
 const second=(await run({action:'claim_print_job'})).job;
 assert.notEqual(second.receiptType,first.receiptType);
 const kitchen=[first,second].find(job=>job.receiptType==='kitchen');
 const receipt=[first,second].find(job=>job.receiptType==='customer');
 assert.equal(kitchen.order.items[0].price,undefined);
 for (const job of [kitchen, receipt]) {
  const gifts = job.order.items.filter(item => item.benefitKind === 'MERCHANT_GIFT');
  assert.equal(gifts.length, 1);
  assert.equal(gifts[0].quantity, 1);
  assert.equal(gifts[0].referenceMinor, undefined);
 }
 assert.equal(kitchen.order.items[1].unitPrice, undefined);
 assert.equal(receipt.order.items[1].unitPrice, 0);
 assert.equal(receipt.order.pricing.total,6000);
 await run({action:'complete_print_job',jobId:second.jobId,claimId:second.claimId,status:'SENT'});
 assert.equal((await run({action:'claim_print_job'})).job,null);
 time+=31;
 const retry=(await run({action:'claim_print_job'})).job;
 assert.equal(retry.jobId,first.jobId);
 assert.notEqual(retry.claimId,first.claimId);
 await run({action:'complete_print_job',jobId:retry.jobId,claimId:retry.claimId,status:'UNCERTAIN'});
 await f.run();
 time+=600;
 assert.equal((await run({action:'claim_print_job'})).job,null);
 assert.equal(f.jobs().length,2);
});
