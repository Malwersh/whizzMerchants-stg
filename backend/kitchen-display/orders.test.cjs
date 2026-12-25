const {test}=require('node:test');
const assert=require('node:assert/strict');
const {snapshot,project}=require('./orders');
test('paid and gifted units of the same product each appear once without prices', () => {
 const items = [{name: 'عصير', quantity: 1, unitPrice: 2500000},
  {name: 'عصير', quantity: 1, benefitKind: 'MERCHANT_GIFT', unitPrice: 0, referenceMinor: 2500000}];
 const ticket = project({orderId: 'gift-order', status: 'confirmed', items});
 assert.deepEqual(ticket.items, [
  {name: 'عصير', quantity: 1, notes: '', options: []},
  {name: 'عصير', quantity: 1, benefitKind: 'MERCHANT_GIFT', notes: '', options: []},
 ]);
});
test('kitchen projection excludes customer, delivery and money fields',()=>{
 const result=project({orderId:'1',status:'confirmed',customerName:'secret',customerPhone:'secret',deliveryAddress:'secret',total:12000,items:[{name:'بيتزا',quantity:2,price:6000,notes:'بدون فطر',selectedOptions:[{name:'كبير',price:500}]}]});
 assert.equal(JSON.stringify(result).includes('secret'),false);
 assert.equal(JSON.stringify(result).includes('price'),false);
 assert.equal(result.items[0].notes,'بدون فطر');
});
test('terminal and handed-over orders are absent from kitchen',()=>{
 for(const status of ['cancelled','delivered','picked_up','pending'])assert.equal(project({status}),null);
 assert.equal(project({status:'ready',merchantHandover:{state:'HANDED_TO_DRIVER'}}),null);
});
test('stale index cannot expose cancellation or another branch; canonical reads are strong',async()=>{
 let auth=0;const db={async send(c){const x=c.input;if(c.constructor.name==='QueryCommand')return {Items:[{orderId:'cancelled'},{orderId:'foreign'},{orderId:'valid'}]};assert.equal(x.ConsistentRead,true);if(x.TableName==='staging-MerchantPlatform')return {Item:{status:'READY'}};const id=x.Key.PK.slice(6);return {Item:{orderId:id,storeId:id==='foreign'?'b2':'b1',status:id==='cancelled'?'cancelled':'confirmed',items:[]}};}};
 const r=await snapshot({db,authorize:async()=>{auth++;return {businessId:'b1',screen:{mode:'display'}};},table:'orders',token:'t'});
 assert.deepEqual(r.orders.map(x=>x.orderId),['valid']);assert.equal(auth,2);
});
test('revocation during snapshot prevents returning data',async()=>{
 let count=0;await assert.rejects(snapshot({db:{async send(c){return c.constructor.name==='GetCommand'?{Item:{status:'READY'}}:{Items:[]};}},authorize:async()=>{if(++count===2)throw Error('REVOKED');return {businessId:'b1'};},table:'orders'}),/REVOKED/);
});
test('index failure fails closed instead of claiming empty kitchen',async()=>{
 await assert.rejects(snapshot({db:{async send(){throw Error('unavailable');}},authorize:async()=>({businessId:'b1'}),table:'orders'}),/unavailable/);
});
test('actual cancellation state and item modifiers project without financial metadata',()=>{
 const r=project({status:'confirmed',exceptionCancellation:{state:'REQUESTED'},items:[{dishName:'بيتزا',quantity:1,modifiers:[{name:'كبير',price:1000}]}]});
 assert.equal(r.cancellationRequested,true);assert.equal(r.items[0].options[0].name,'كبير');assert.equal(project({status:'confirmed',exceptionCancellation:{state:'REJECTED'}}).cancellationRequested,false);
});
test('kitchen retains the saved size and add-on count alongside legacy modifiers',()=>{
 const result=project({status:'confirmed',items:[{
  name:'بيتزا',quantity:2,modifiers:[{name:'جبن',quantity:1}],
  optionSummary:['الحجم: كبير','المشروبات: بيبسي × 3'],
 }]});
 assert.equal(result.items[0].quantity,2);
 assert.deepEqual(result.items[0].options,[
  {name:'جبن',quantity:1},{name:'الحجم: كبير'},{name:'المشروبات: بيبسي',quantity:3},
 ]);
});
test('uninitialized branch projection cannot pretend kitchen is empty',async()=>{
 await assert.rejects(snapshot({db:{async send(){return {};}},authorize:async()=>({businessId:'b1'}),table:'orders'}),/INCOMPLETE/);
});

test('ticket keeps the stored number, canonical write identity and one exact culinary quantity',()=>{
 const summary=['الحجم: كبير','العجينة: عجينة رقيقة','الإضافات: صلصة ثوم × ٢'];
 const legacy=[{name:'كبير'},{name:'عجينة رقيقة'},{name:'صلصة ثوم',quantity:'۲',price:500}];
 for(const options of [
  {optionSummary:summary},
  {modifiers:legacy},
  {optionSummary:summary,modifiers:legacy},
  {optionSummary:[...summary.slice(0,2),'الإضافات: صلصة ثوم'],selectedOptions:legacy},
  {modifiers:[...legacy.slice(0,2),{name:'صلصة ثوم × ٢',quantity:2}]},
 ]){
  const ticket=project({orderId:'ORD123456789',storeOrderNumber:'0042',orderNumber:'ORD987654321',
   status:'confirmed',rev:8,deliveryInstructions:'private',customerName:'private',items:[
    {name:'بيتزا',quantity:1,notes:'تُخبز جيدًا',price:5500,...options},
   ]});
  assert.equal(ticket.orderNumber,'0042');
  assert.equal(ticket.orderId,'ORD123456789');
  assert.equal(ticket.revision,8);
  assert.equal(ticket.items[0].notes,'تُخبز جيدًا');
  assert.deepEqual(ticket.items[0].options.map(item=>item.name.split(': ').at(-1)).sort(),
   ['كبير','عجينة رقيقة','صلصة ثوم'].sort());
  assert.equal(ticket.items[0].options.find(item=>item.name.endsWith('صلصة ثوم')).quantity,2);
  assert.doesNotMatch(JSON.stringify(ticket),/private|price/);
 }
 assert.equal(project({orderId:'ORD123456789',orderNumber:'Historical-14',status:'confirmed'}).orderNumber,'Historical-14');
 assert.equal(project({orderId:'ORD123456789',status:'confirmed'}).orderNumber,'ORD123456789');
});

test('delivery assignment statuses stay on the board with and without historical readyAt',()=>{
 for(const status of ['assigned','heading_to_store','arrived_at_store','reassigning']){
  for(const readyAt of [undefined,'2026-12-15T11:00:00.000Z']){
   const ticket=project({orderId:'o',status,readyAt,rev:8});
   assert.equal(ticket.status,status);
   assert.equal(ticket.revision,8);
  }
 }
});
