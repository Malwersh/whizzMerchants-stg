const test=require('node:test'), assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('backend/functions/orders/merchant_order_handler.js','utf8');
const block=source.slice(source.indexOf('                // Read canonical rows'),source.indexOf('                // Merge full data'));
test('canonical reads replace stale index status, use consistent GetItem and bound concurrency',async()=>{
 let active=0,max=0; const reads=[];
 const context={limitedOrders:Array.from({length:19},(_,i)=>({orderId:String(i),status:'pending'})),ORDERS_TABLE:'WizzOrders',GetCommand:class{constructor(input){this.input=input;}},dynamodb:{async send(command){reads.push(command.input);active++;max=Math.max(max,active);await new Promise(r=>setTimeout(r,1));active--;return {Item:{orderId:command.input.Key.PK.slice(6),status:'cancelled'}};}},setTimeout};
 const result=await vm.runInNewContext('(async()=>{'+block+'; return fullOrders;})()',context);
 assert.equal(result.length,19);assert.ok(result.every(row=>row.status==='cancelled'));assert.ok(max<=8);assert.ok(reads.every(read=>read.ConsistentRead===true&&read.Key.SK==='META'));
});
test('canonical read failure propagates instead of passing stale pending orders',async()=>{
 const context={limitedOrders:[{orderId:'1'}],ORDERS_TABLE:'WizzOrders',GetCommand:class{},dynamodb:{async send(){throw Error('unavailable');}}};
 await assert.rejects(vm.runInNewContext('(async()=>{'+block+'})()',context),/unavailable/);
});

test('administrative delivered archive finds orders whose status partition is stale', async () => {
 const archive = source.slice(source.indexOf('        if (readDeliveredArchive) {'),
  source.indexOf('        // Sort all orders by createdAt'));
 const order = {
  orderId: 'delivered-order', PK: 'ORDER#delivered-order', SK: 'META',
  storeId: 'branch', businessId: 'branch', status: 'delivered',
  storeStatus: 'branch#ready_for_pickup#b3',
 };
 const allOrders = [];
 const queries = [];
 await vm.runInNewContext('(async()=>{' + archive + '})()', {
  readDeliveredArchive: true, allOrders, ORDERS_TABLE: 'WizzOrders',
  offset: 0, limit: 50, businessId: 'branch',
  resolveBusinessId: row => row.businessId || row.storeId,
  QueryCommand: class { constructor(input) { this.input = input; } },
  dynamodb: { async send({input}) {
   queries.push(input);
   return {Items: [order, {...order, storeId: 'other'}]};
  }},
 });
 assert.equal(allOrders.length, 1);
 assert.equal(allOrders[0], order);
 assert.deepEqual(queries.map(query => query.IndexName), ['GSI_StoreId', 'GSI_BusinessId']);
 assert.ok(queries.every(query => query.FilterExpression.includes('#status')));
});
