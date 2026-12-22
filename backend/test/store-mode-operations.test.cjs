'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),vm=require('node:vm');

function fixture(permissions,{storeOnly=true,status='pending',deviceId='device',businessId='b'}={}){
 const module={exports:{}},b={businessId,ownerId:'owner'},d={deviceId};
 const s={sessionId:'session',subjectId:'staff',storeOnly};
 const devices={
  reception:async()=>({b,d}),
  employeeAccess:async()=>({s,m:{displayName:'operator'},permissions,common:[]}),
  guards:()=>[],check:()=>({}),tx:async()=>{},canPrintOrders:()=>false,
 };
 vm.runInNewContext(fs.readFileSync(require.resolve('../functions/shared/branch-device-access'),'utf8'),{
  module,process:{env:{}},require:name=>name==='../auth/branch_devices'?devices:
   name==='@aws-sdk/lib-dynamodb'?{GetCommand:class{constructor(input){this.input=input;}}}:
   {permissions:()=>[]},
 });
 return {...module.exports,db:{send:async()=>({Item:{businessId:'b',status}})}};
}
const headers={Authorization:'Bearer test','X-Staff-Session':'test'};
const operation=(path,body)=>({headers,httpMethod:'PUT',path,body:JSON.stringify(body)});

test('Store Mode retains temporary availability while rejecting catalog changes and foreign selectors',async()=>{
 const f=fixture(['menu.availability.write','menu.edit','menu.price.write']);
 const path='/branch-device/products/p';
 assert.equal((await f.operations(f.db,operation(path,{isAvailable:false}),'menu')).businessId,'b');
 for(const body of [{isAvailable:false,price:100},{name:'changed'},{isAvailable:false,businessId:'other'}])
  await assert.rejects(f.operations(f.db,operation(path,body),'menu'),{status:403});
 await assert.rejects(f.operations(f.db,{...operation(path,{isAvailable:false}),pathParameters:{productId:'other'}},'menu'),{status:403});
 const legacy=fixture(['menu.price.write'],{storeOnly:false});
 await legacy.operations(legacy.db,operation(path,{price:100}),'menu');
});

test('a device cannot write while locked or substitute an order, branch or action',async()=>{
 const f=fixture(['orders.accept']);
 const order=operation('/branch-device/merchant/order/o/confirm',{businessId:'b',estimatedPreparationTime:20});
 assert.equal((await f.orders(f.db,order)).deviceOrder.targetStatus,'confirmed');
 for(const request of [
  {...order,headers:{Authorization:headers.Authorization}},
  {...order,pathParameters:{orderId:'other'}},
  {...order,queryStringParameters:{businessId:'other'}},
  operation('/branch-device/merchant/order/o/status',{status:'delivered'}),
 ]) await assert.rejects(f.orders(f.db,request),error=>[401,403].includes(error.status));
 const stale=fixture(['orders.accept'],{status:'confirmed'});
 await assert.rejects(stale.orders(stale.db,order),{status:409});
});

test('driver tracking is visible to the operator but hidden from locked reception and administration',()=>{
 const f=fixture([]);
 const response={statusCode:200,body:JSON.stringify({orders:[{businessId:'b',orderId:'o',status:'ready',driverId:'driver',driverSearchUnavailable:true,financialAssignment:{private:'private'}}]})};
 const read=actor=>JSON.parse(f.projectOrders(response,{businessId:'b',...actor}).body).orders[0];
 assert.equal(read({sessionId:'session'}).driverId,'driver');
 assert.equal(read({sessionId:'session'}).driverSearchUnavailable,true);
 assert.equal(read({sessionId:'session'}).financialAssignment,undefined);
 assert.equal(read({receptionOnly:true}).driverId,undefined);
 assert.equal(read({}).driverId,undefined);
});

test('only scoped exception selectors reach the relevant Store Mode sessions',async()=>{
 const payload={statusCode:200,body:JSON.stringify({orders:[{orderId:'o',businessId:'b',status:'return_arrived',
  exceptionPolicyVersion:'v1',exceptionCancellation:{state:'REQUESTED',private:true},
  financialAssignment:{offerId:'offer',attempt:1,returnId:'return',private:true}}]})};
 const event={headers,httpMethod:'GET',path:'/branch-device/merchant/orders/b'};
 for(const [permissions,canCancel,canReturn] of [
  [['orders.read'],false,false],
  [['orders.read','orders.cancel_after_acceptance'],true,false],
  [['orders.read','orders.return_receipt'],false,true],
 ]){
  const f=fixture(permissions);
  const actor=await f.orders(f.db,event);
  const projected=JSON.parse(f.projectOrders(payload,actor).body).orders[0];
  assert.equal(projected.exceptionPolicyVersion,canCancel?'v1':undefined);
  assert.deepEqual(projected.exceptionCancellation,canCancel?{state:'REQUESTED'}:undefined);
  assert.equal(projected.financialAssignment?.returnId,canReturn?'return':undefined);
  assert.equal(projected.financialAssignment?.private,undefined);
 }
});


test('a second device converges on server state after acceptance while locked reception stays scoped',async()=>{
 const first=fixture(['orders.read','orders.accept'],{deviceId:'first'});
 const second=fixture(['orders.read','orders.accept'],{deviceId:'second'});
 const foreign=fixture(['orders.read'],{deviceId:'foreign',businessId:'other'});
 const records=[{businessId:'b',orderId:'o',status:'pending',driverPhone:'private'}];
 const db={send:async()=>({Item:records[0]})};
 const order=operation('/branch-device/merchant/order/o/confirm',{businessId:'b'});
 const snapshot=()=>({statusCode:200,body:JSON.stringify({orders:records})});
 const read=async(f,branch,locked=false)=>{
  const actor=await f.orders(db,{httpMethod:'GET',path:'/branch-device/merchant/orders/'+branch,
   headers:locked?{Authorization:headers.Authorization}:headers});
  return JSON.parse(f.projectOrders(snapshot(),actor).body).orders;
 };
 assert.equal((await read(second,'b'))[0].status,'pending');
 const change=await first.orders(db,order);
 assert.equal(change.deviceId,'first');
 records[0].status=change.deviceOrder.targetStatus;
 assert.equal((await read(second,'b'))[0].status,'confirmed');
 const locked=(await read(second,'b',true))[0];
 assert.equal(locked.status,'confirmed');
 assert.equal(locked.driverPhone,undefined);
 await assert.rejects(second.orders(db,order),{status:409});
 assert.deepEqual(await read(foreign,'other'),[]);
});

test('the cashier and kitchen sessions can read but only execute their own pair',async()=>{
 const receive=['orders.accept','orders.reject'],prepare=['orders.prepare','orders.ready'];
 for(const [path,body,status,target] of [
  ['confirm',{},'pending','confirmed'],
  ['reject',{reason:'fixture'},'pending','rejected'],
  ['status',{status:'preparing'},'confirmed','preparing'],
  ['status',{status:'ready'},'preparing','ready'],
 ]){
  const event=operation('/branch-device/merchant/order/o/'+path,body);
  for(const grants of [receive,prepare,[...receive,...prepare],[]]){
   const f=fixture(['branch.read','orders.read',...grants],{status});
   const reader=await f.orders(f.db,{httpMethod:'GET',path:'/branch-device/merchant/orders/b',headers});
   assert.equal(reader.sub,'staff');
   if(grants.some(id=>(path==='status'?prepare:receive).includes(id))){
    assert.equal((await f.orders(f.db,event)).deviceOrder.targetStatus,target);
   }else{
    await assert.rejects(f.orders(f.db,event),{status:403,message:'PERMISSION_REQUIRED'});
   }
  }
 }
});
