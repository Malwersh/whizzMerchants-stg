'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs'),crypto=require('node:crypto');
const security=require('../merchant-platform/branch-device-security');
function fixture(mode='LEGACY',printMode,activation=false,pairingLimits,verifiedPrintBranches='b'){const data=new Map(),calls=[];const cmd={};for(const n of ['GetCommand','QueryCommand','ScanCommand','TransactWriteCommand'])cmd[n]=class{constructor(input){this.name=n;this.input=input;}};
 const module={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/branch_devices.js','utf8'),{module,Date,process:{env:{MERCHANT_CENTRAL_PRINT_MODE:printMode,MERCHANT_PRINT_VERIFIED_BRANCHES:verifiedPrintBranches,MERCHANT_PRINT_ACCEPTANCE_CONFIGURED:printMode==='PREVIEW'?'true':undefined,MERCHANT_DEVICE_PAIRING_LIMITS:pairingLimits,MERCHANT_DEVICE_ACTIVATION_KEY:activation?'test-key-for-shared-device-activation':undefined}},require:n=>n==='./branch_device_pairing_v2'?require('../functions/auth/branch_device_pairing_v2'):n==='./branch_print_jobs'?require('../functions/auth/branch_print_jobs'):n==='../shared/notification-sound-policy'?soundModule(cmd):n==='./branch_device_discounts'?discountModule(cmd):n==='./branch_device_status'?statusModule(module.exports):n==='./staff_policy_access'?require('./staff-policy-fixture.cjs')(cmd,mode):n==='@aws-sdk/lib-dynamodb'?cmd:n==='node:crypto'?crypto:require(n.replace('../../merchant-platform/','../merchant-platform/'))});
 const key=(table,k)=>table+'|'+(k.pk?k.pk+'|'+k.sk:k.businessId),save=(table,row)=>data.set(key(table,row),structuredClone(row));
 const db={send:async c=>{calls.push(c);const x=c.input;if(c.name==='GetCommand')return {Item:structuredClone(data.get(key(x.TableName,x.Key)))};if(c.name==='QueryCommand')return {Items:[...data.values()].filter(r=>r.pk===(x.ExpressionAttributeValues[':pk']??x.ExpressionAttributeValues[':p'])&&r.sk.startsWith(x.ExpressionAttributeValues[':sk']??x.ExpressionAttributeValues[':s']??''))};
 for(const op of x.TransactItems){const v=op.Put||op.ConditionCheck||op.Update,k=op.Put?v.Item:v.Key,old=data.get(key(v.TableName,k));if(v.ConditionExpression==='attribute_not_exists(pk)'?!!old:v.ExpressionAttributeValues&&v.ExpressionAttributeValues[':v']!==undefined?old?.version!==v.ExpressionAttributeValues[':v']:false)throw Object.assign(Error(),{name:'TransactionCanceledException'});}
 for(const op of x.TransactItems)if(op.Put)save(op.Put.TableName,op.Put.Item);return {};}};
 const T='staging-MerchantPlatform';save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'owner',cognitoUserId:'owner',status:'approved',businessName:'Branch',email:'secret',ownerName:'hidden'});save(T,{pk:'BRANCH#b',sk:'MEMBER#employee',businessId:'b',ownerId:'owner',subjectId:'employee',membershipId:'b#employee',role:'MANAGER',status:'ACTIVE',version:1,extraPermissions:[],displayName:'Employee'});save(T,{pk:'PERSON#employee',sk:'PROFILE',name:'Employee'});
 const manage=(sub,input,authTime=Date.now()/1000)=>module.exports.management({db,sub,identity:{claims:{auth_time:authTime}}},{httpMethod:'POST',requestContext:{identity:{sourceIp:'192.0.2.1'}}},input);
 const runtime=(deviceToken,input,session)=>module.exports.runtime(db,{httpMethod:'POST',headers:{Authorization:'Bearer '+deviceToken,...(session?{'X-Staff-Session':session}:{})}},input);
 return {manage,runtime,save,data,calls,api:module.exports,db,T,cmd};
}
async function paired(f){const p=await f.manage('owner',{action:'create_pairing',businessId:'b',name:'Kitchen'});return f.manage('employee',{action:'claim_pairing',businessId:'b',pairingCode:p.pairingCode});}
async function unlocked(f){const d=await paired(f);await f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'147258'});const s=await f.runtime(d.deviceToken,{action:'unlock',subjectId:'employee',pin:'147258'});return {...d,...s};}
test('pairing is owner-created, fresh, single-use and never stores plaintext credentials',async()=>{const f=fixture();await assert.rejects(f.manage('employee',{action:'create_pairing',businessId:'b',name:'X'}),/OWNER_REQUIRED/);await assert.rejects(f.manage('owner',{action:'create_pairing',businessId:'b',name:'X'},0),/RECENT_SIGN_IN_REQUIRED/);const p=await f.manage('owner',{action:'create_pairing',businessId:'b',name:'Kitchen'});const d=await f.manage('employee',{action:'claim_pairing',businessId:'b',pairingCode:p.pairingCode});await assert.rejects(f.manage('employee',{action:'claim_pairing',businessId:'b',pairingCode:p.pairingCode}),/PAIRING_EXPIRED/);const rows=JSON.stringify([...f.data.values()]);assert.ok(!rows.includes(p.pairingCode));assert.ok(!rows.includes(d.deviceToken.split(':')[2]));});
test('PIN needs active membership, recent personal authentication and the same branch device',async()=>{const f=fixture(),d=await paired(f);await assert.rejects(f.manage('other',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'147258'}),/MEMBERSHIP_REQUIRED/);await assert.rejects(f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'147258'},0),/RECENT_SIGN_IN_REQUIRED/);await assert.rejects(f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'123'}),/INVALID_PIN/);});
test('five failed PINs block unlock; only strong personal setup resets the limit',async()=>{const f=fixture(),d=await paired(f);await f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'147258'});for(let i=0;i<5;i++)await assert.rejects(f.runtime(d.deviceToken,{action:'unlock',subjectId:'employee',pin:'000000'}),/INVALID_PIN/);await assert.rejects(f.runtime(d.deviceToken,{action:'unlock',subjectId:'employee',pin:'147258'}),/PIN_RESET_REQUIRED/);await f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'258369'});assert.ok((await f.runtime(d.deviceToken,{action:'unlock',subjectId:'employee',pin:'258369'})).staffSession);});
test('employee view excludes owner data and every transactional guard uses canonical versions',async()=>{const f=fixture(),d=await unlocked(f);const r=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(r.business.businessName,'Branch');assert.equal(r.business.email,undefined);assert.equal(r.business.ownerName,undefined);assert.equal(r.capabilities.completeSetup,false);assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.Key.sk==='MEMBER#employee'));assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.Key.sk?.startsWith('PIN#')));});
test('lock ends employee tasks while device reception remains live without a person token',async()=>{const f=fixture(),d=await unlocked(f);await f.runtime(d.deviceToken,{action:'lock'},d.staffSession);await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},d.staffSession),/SESSION_REVOKED/);assert.equal((await f.runtime(d.deviceToken,{action:'reception'})).staff.length,1);});
test('revoked membership or device blocks an already-issued session immediately',async()=>{for(const kind of ['member','device']){const f=fixture(),d=await unlocked(f);const sk=kind==='member'?'MEMBER#employee':'DEVICE#'+d.device.deviceId;const row=[...f.data.values()].find(r=>r.sk===sk);f.save(f.T,{...row,status:'REVOKED',version:row.version+1});await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},d.staffSession),/REVOKED/);}});
test('PIN reset invalidates old employee sessions and no PIN appears in stored audit',async()=>{const f=fixture(),d=await unlocked(f);await f.manage('employee',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'258369'});await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},d.staffSession),/SESSION_REVOKED/);const audits=[...f.data.values()].filter(r=>r.sk?.startsWith('DEVICE_AUDIT#'));assert.ok(!JSON.stringify(audits).includes('147258'));});
test('expired device is refused by Gateway authorizer and runtime',async()=>{const f=fixture(),d=await paired(f),row=[...f.data.values()].find(r=>r.sk==='DEVICE#'+d.device.deviceId);f.save(f.T,{...row,expiresAt:0});await assert.rejects(f.api.authorizer(f.db,{authorizationToken:'Bearer '+d.deviceToken,methodArn:'arn:method'}),/Unauthorized/);await assert.rejects(f.runtime(d.deviceToken,{action:'reception'}),/DEVICE_REVOKED/);});

function access(f){const m={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/shared/branch-device-access.js','utf8'),{module:m,process:{env:{}},require:n=>n==='@aws-sdk/lib-dynamodb'?f.cmd:n==='../auth/branch_devices'?f.api:require('../merchant-platform/domain')});return m.exports;}
const request=(d,path,method='GET',body={},withSession=true)=>({path,httpMethod:method,headers:{Authorization:'Bearer '+d.deviceToken,...(withSession?{'X-Staff-Session':d.staffSession}:{})},body:JSON.stringify(body)});
test('reception is read-only and projects no customer or financial details',async()=>{const f=fixture(),d=await paired(f),api=access(f),r=request(d,'/branch-device/merchant/orders/b','GET',{},false);const actor=await api.orders(f.db,r);assert.equal(actor.receptionOnly,true);const projected=api.projectOrders({statusCode:200,body:JSON.stringify({orders:[{businessId:'b',orderId:'o',status:'pending',customerPhone:'secret',totalAmount:10,items:[{name:'Food'}]}]})},actor);const order=JSON.parse(projected.body).orders[0];assert.equal(order.orderId,'o');assert.equal(order.items,undefined);assert.equal(order.customerPhone,undefined);await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT',{},false)),/SESSION_REVOKED/);});
test('administrative projection exposes monitoring milestones and receipt fields only for its branch',()=>{
 const api=access(fixture());
 const order={businessId:'b',orderId:'o',status:'picked_up',customerName:'Customer',customerPhone:'private',
  driverId:'d1',driverName:'Driver',vehicleType:'bike',driverAssignedAt:'2026-12-14T12:00:00Z',
  pickedUpAt:'2026-12-14T12:20:00Z',startHeadingToCustomerAt:'2026-12-14T12:22:00Z',
  deliveredAt:'2026-12-14T12:40:00Z',pricing:{discount:5000}};
 const result={statusCode:200,body:JSON.stringify({orders:[order,{...order,businessId:'other'}]})};
 const projected=JSON.parse(api.projectOrders(result,{businessId:'b',administrationGuards:[]}).body).orders;
 assert.equal(projected.length,1);
 assert.equal(projected[0].pickedUpAt,order.pickedUpAt);
 assert.equal(projected[0].startHeadingToCustomerAt,order.startHeadingToCustomerAt);
 assert.equal(projected[0].deliveredAt,order.deliveredAt);
 assert.equal(projected[0].pricing.discount,5000);
 assert.equal(projected[0].customerPhone,undefined);
 assert.equal(projected[0].driverId,'d1');
 assert.equal(projected[0].customerName,undefined);
 const [owned]=JSON.parse(api.projectOrders(result,{businessId:'b',administrationGuards:[],sub:'owner',ownerId:'owner'}).body).orders;
 assert.equal(owned.customerName,'Customer');
 assert.equal(owned.customerPhone,order.customerPhone);
 const locked=JSON.parse(api.projectOrders(result,{businessId:'b',receptionOnly:true}).body).orders;
 assert.equal(locked[0].pickedUpAt,undefined);
 assert.equal(locked[0].pricing,undefined);
});
test('staff API rejects foreign branches, finance orders access and injected product fields',async()=>{const f=fixture(),d=await unlocked(f),api=access(f);await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/orders/foreign')),/PERMISSION_REQUIRED/);await assert.rejects(api.operations(f.db,request(d,'/branch-device/products/p','PUT',{ownerId:'employee'}),'menu'),/INVALID_MENU_UPDATE/);const row=[...f.data.values()].find(r=>r.sk==='MEMBER#employee');f.save(f.T,{...row,role:'FINANCE'});await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/orders/b')),/PERMISSION_REQUIRED/);});
test('order transitions are scoped and only pending orders may be confirmed',async()=>{const f=fixture(),d=await unlocked(f),api=access(f);f.data.set('WizzOrders|o',{PK:'ORDER#o',SK:'META',storeId:'other',status:'pending'});const original=f.db.send;f.db.send=async c=>c.name==='GetCommand'&&c.input.TableName==='WizzOrders'?{Item:f.data.get('WizzOrders|o')}:original(c);await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT')),/ORDER_BUSINESS_SCOPE_INVALID/);f.data.set('WizzOrders|o',{storeId:'b',status:'preparing'});await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT')),/ORDER_STATE_CONFLICT/);f.data.set('WizzOrders|o',{storeId:'b',status:'pending'});const actor=await api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT'));assert.equal(actor.deviceOrder.expectedStatus,'pending');assert.equal(actor.sub,'employee');assert.equal(actor.ownerId,'owner');assert.equal(actor.deviceOrder.targetStatus,'confirmed');assert.ok(actor.deviceId);assert.ok(actor.sessionId);assert.equal(actor.permissionVersion,1);assert.equal(actor.policyVersion,0);});

test('operator unlock and activity each grant two hours of idle time',async()=>{
 const f=fixture();
 const before=Math.floor(Date.now()/1000);
 const d=await unlocked(f);
 assert.ok(d.expiresAt>=before+7200&&d.expiresAt<=Math.floor(Date.now()/1000)+7200);
 const renewed=await f.runtime(d.deviceToken,{action:'touch'},d.staffSession);
 assert.ok(renewed.expiresAt>=d.expiresAt&&renewed.expiresAt<=Math.floor(Date.now()/1000)+7200);
});
test('activity renews only a live session and respects its absolute lifetime',async()=>{const f=fixture(),d=await unlocked(f),row=[...f.data.values()].find(r=>r.sk?.startsWith('STAFF_SESSION#'));const max=Math.floor(Date.now()/1000)+50;f.save(f.T,{...row,expiresAt:Math.floor(Date.now()/1000)+10,maxExpiresAt:max});const renewed=await f.runtime(d.deviceToken,{action:'touch'},d.staffSession);assert.equal(renewed.expiresAt,max);const next=[...f.data.values()].find(r=>r.sk===row.sk);f.save(f.T,{...next,expiresAt:0});await assert.rejects(f.runtime(d.deviceToken,{action:'touch'},d.staffSession),/SESSION_REVOKED/);});

test('device push registration uses device identity and an atomic binding, not owner login',async()=>{const f=fixture(),d=await paired(f);await f.runtime(d.deviceToken,{action:'register_push',pushToken:'synthetic-fcm-token-never-sent',platform:'ios'});const tx=f.calls.findLast(c=>c.input.TransactItems).input.TransactItems;const token=tx.find(x=>x.Put?.TableName==='WizzCentral_PushDeviceTokens_staging').Put.Item;assert.equal(token.subjectId,'BRANCH_DEVICE#'+d.device.deviceId);assert.equal(token.token,'BRANCH_DEVICE#'+d.device.deviceId);assert.equal(token.fcmToken,'synthetic-fcm-token-never-sent');assert.equal(token.businessId,'b');assert.equal(token.branchDeviceVersion,1);const binding=tx.find(x=>x.Put?.Item.sk?.startsWith('DEVICE_PUSH#')).Put.Item;assert.equal(binding.tokenHash,security.hash('synthetic-fcm-token-never-sent'));assert.equal(binding.pushToken,undefined);});

test('branch push registration separates visible order alerts from the sound preference', async () => {
  const f = fixture();
  const device = await paired(f);
  for (const orderAlertsEnabled of [false, true, undefined]) {
    await f.runtime(device.deviceToken, {
      action: 'register_push',
      pushToken: 'synthetic-fcm-token-never-sent',
      platform: 'android',
      orderAlertsEnabled,
      soundEnabled: false,
    });
    const transaction = f.calls.findLast(call => call.input.TransactItems);
    const token = transaction.input.TransactItems
      .find(write => write.Put?.TableName === 'WizzCentral_PushDeviceTokens_staging').Put.Item;
    assert.equal(token.orderAlertsEnabled, orderAlertsEnabled !== false);
    assert.equal(token.soundEnabled, false);
  }
});

function explicit(f,permissions){const role={id:'custom_receiver',version:1,nameAr:'موظف مخصص',enabled:true,permissions:['branch.read']};const policy={pk:'OPERATIONAL_SETTINGS#MERCHANT_STAFF_PERMISSIONS',sk:'CURRENT',version:1,roles:[role],enabledPermissions:['branch.read','orders.read','orders.accept','orders.reject','orders.prepare','orders.ready','menu.read','menu.edit','menu.price.write','menu.availability.write','hours.read','hours.write']};f.save('staging-PlatformStaff',policy);const m=[...f.data.values()].find(x=>x.sk==='MEMBER#employee');f.save(f.T,{...m,permissionSchema:2,role:role.id,grant:{roleId:role.id,roleVersion:1,policyVersion:1,branchIds:['b'],permissions}});return policy;}
test('custom role uses explicit grants and central policy fence for profile and each order operation',async()=>{const f=fixture();explicit(f,['branch.read','orders.read','orders.accept']);const d=await unlocked(f),api=access(f);const profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.capabilities.readOrders,true);assert.equal(profile.capabilities.editMenu,false);assert.equal(profile.staff.permissionSchema,2);assert.equal(profile.staff.policyVersion,1);assert.equal(profile.business.ownerId,undefined);assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.TableName==='staging-PlatformStaff'));const original=f.db.send;f.db.send=async c=>c.name==='GetCommand'&&c.input.TableName==='WizzOrders'?{Item:{storeId:'b',status:'pending'}}:original(c);await api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT'));await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/order/o/reject','PUT')),/PERMISSION_REQUIRED/);});
test('central block takes effect for issued sessions and policy race fails transactional read',async()=>{const f=fixture(),policy=explicit(f,['branch.read','orders.read','orders.accept']),d=await unlocked(f),api=access(f);f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/orders/b')),/PERMISSION_REQUIRED/);const profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.capabilities.readOrders,false);f.save('staging-PlatformStaff',policy);const original=f.db.send;let raced=false;f.db.send=async c=>{if(!raced&&c.name==='TransactWriteCommand'&&c.input.TransactItems.some(x=>x.ConditionCheck?.TableName==='staging-PlatformStaff')){raced=true;f.save('staging-PlatformStaff',{...policy,version:2});}return original(c);};await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/orders/b')),/VERSION_OR_STATE_CONFLICT/);});
test('granular product grants cannot alter price or availability and hours read cannot write',async()=>{const f=fixture();explicit(f,['branch.read','menu.read','menu.edit','hours.read']);const d=await unlocked(f),api=access(f);await api.operations(f.db,request(d,'/branch-device/products/p','PUT',{name:'Allowed'}),'menu');for(const body of [{name:'Allowed',price:100},{isAvailable:true}])await assert.rejects(api.operations(f.db,request(d,'/branch-device/products/p','PUT',body),'menu'),/PERMISSION_REQUIRED/);await api.operations(f.db,request(d,'/branch-device/businesses/b/working-hours'),'hours');await assert.rejects(api.operations(f.db,request(d,'/branch-device/businesses/b/working-hours','PUT',{}),'hours'),/PERMISSION_REQUIRED/);});
test('policy outage never falls back to the role template for explicit memberships',async()=>{const f=fixture();explicit(f,['branch.read','orders.read']);const d=await unlocked(f);const original=f.db.send;f.db.send=async c=>c.name==='GetCommand'&&c.input.TableName==='staging-PlatformStaff'?{Item:undefined}:original(c);await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},d.staffSession),e=>e.status===503);assert.ok((await f.runtime(d.deviceToken,{action:'reception'})).staff.length);});
test('central activation applies blocking to legacy sessions without a migration bypass',async()=>{const f=fixture('CENTRAL');const policy={pk:'OPERATIONAL_SETTINGS#MERCHANT_STAFF_PERMISSIONS',sk:'CURRENT',version:1,roles:[],enabledPermissions:['branch.read','hours.read','orders.read']};f.save('staging-PlatformStaff',policy);const d=await unlocked(f),api=access(f);const profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.staff.permissionSchema,2);assert.equal(profile.staff.role,'LEGACY_MANAGER');assert.equal(profile.capabilities.readOrders,true);await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/order/o/confirm','PUT')),/PERMISSION_REQUIRED/);await api.orders(f.db,request(d,'/branch-device/merchant/orders/b'));f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});await assert.rejects(api.orders(f.db,request(d,'/branch-device/merchant/orders/b')),/PERMISSION_REQUIRED/);const original=[...f.data.values()].find(r=>r.sk==='MEMBER#employee');assert.equal(original.permissionSchema,undefined);});

test('product creation/deletion require explicit grants; operational and old manager sessions cannot inherit them',async()=>{for(const grants of [['branch.read','orders.read','orders.accept','orders.reject','orders.prepare','orders.ready'],['branch.read','menu.read']]){const f=fixture(),policy=explicit(f,grants);f.save('staging-PlatformStaff',{...policy,enabledPermissions:[...policy.enabledPermissions,'menu.create','menu.delete']});const d=await unlocked(f),api=access(f);for(const method of ['POST','DELETE']){const r=request(d,method==='POST'?'/branch-device/products':'/branch-device/products/p',method);r.pathParameters={productId:'p'};await assert.rejects(api.operations(f.db,r,'menu'),/PERMISSION_REQUIRED/);}}const f=fixture(),d=await unlocked(f);await assert.rejects(access(f).operations(f.db,request(d,'/branch-device/products','POST'),'menu'),/PERMISSION_REQUIRED/);});
test('new product routes keep policy/device/member guards and central blocking during an issued session',async()=>{const f=fixture(),policy=explicit(f,['branch.read','menu.read','menu.create','menu.delete']);f.save('staging-PlatformStaff',{...policy,enabledPermissions:[...policy.enabledPermissions,'menu.create','menu.delete']});const d=await unlocked(f),api=access(f),r=request(d,'/branch-device/products','POST',{name:'new'});const actor=await api.operations(f.db,r,'menu');assert.equal(actor.sub,'employee');assert.equal(actor.deviceId,d.device.deviceId);assert.ok(actor.deviceGuards.some(c=>c.ConditionCheck?.TableName==='staging-PlatformStaff'));await api.operations(f.db,request(d,'/branch-device/categories'),'menu');f.save('staging-PlatformStaff',{...policy,version:2});await assert.rejects(api.operations(f.db,r,'menu'),/PERMISSION_REQUIRED/);});

test('financial reader profile exposes its wallet capabilities without inheriting order or product access',async()=>{const f=fixture(),policy=explicit(f,['branch.read','wallet.balance.read','wallet.transactions.read']);f.save('staging-PlatformStaff',{...policy,enabledPermissions:[...policy.enabledPermissions,'wallet.balance.read','wallet.transactions.read']});const d=await unlocked(f),profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.capabilities.readWalletBalance,true);assert.equal(profile.capabilities.readWalletTransactions,true);assert.equal(profile.capabilities.readOrders,false);assert.equal(profile.capabilities.readMenu,false);assert.equal(profile.business.email,undefined);assert.equal(profile.business.ownerId,undefined);});

function statusModule(devices){const box={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/branch_device_status.js','utf8'),{module:box,Date,require:n=>n==='./branch_devices'?devices:require(n)});return box.exports;}
test('device runtime status uses the live central policy and never grants legacy managers new operations',async()=>{
 const f=fixture(),policy=explicit(f,['branch.read','branch.status.write']);
 f.save('staging-PlatformStaff',{...policy,enabledPermissions:[...policy.enabledPermissions,'branch.status.write']});
 const d=await unlocked(f),r=await f.runtime(d.deviceToken,{action:'read_status'},d.staffSession);
 assert.equal(r.businessId,'b');assert.equal(r.ownerId,undefined);
 const profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.capabilities.editStatus,true);
 f.save('staging-PlatformStaff',{...policy,version:2});
 await assert.rejects(f.runtime(d.deviceToken,{action:'set_status',acceptingOrders:false,baseRevision:r.revision},d.staffSession),/PERMISSION_REQUIRED/);
 const legacy=fixture(),other=await unlocked(legacy),old=await legacy.runtime(other.deviceToken,{action:'read_status'},other.staffSession);
 await assert.rejects(legacy.runtime(other.deviceToken,{action:'set_status',acceptingOrders:false,baseRevision:old.revision},other.staffSession),/PERMISSION_REQUIRED/);
 await assert.rejects(f.runtime(d.deviceToken,{action:'read_status'}),/SESSION_REVOKED/);
});

function discountModule(cmd){
 const path=require('node:path'),cache=new Map();
 function load(file){file=path.resolve(file);if(!file.endsWith('.js'))file+='.js';if(cache.has(file))return cache.get(file).exports;const box={exports:{}};cache.set(file,box);vm.runInNewContext(fs.readFileSync(file,'utf8'),{module:box,Date,Buffer,process,require:n=>n==='@aws-sdk/lib-dynamodb'?cmd:n.startsWith('.')?load(path.resolve(path.dirname(file),n)):require(n)},{filename:file});return box.exports;}
 return load(__dirname+'/../functions/auth/branch_device_discounts.js');
}
test('discount device actions require an explicit live grant and reflect central revocation',async()=>{const f=fixture(),policy=explicit(f,['branch.read','discounts.read']);policy.enabledPermissions.push('discounts.read');f.save('staging-PlatformStaff',policy);const d=await unlocked(f),send=f.db.send;let scans=0;f.db.send=async c=>{if(c.name==='ScanCommand'){scans++;return {Items:[]};}return send(c);};const profile=await f.runtime(d.deviceToken,{action:'profile'},d.staffSession);assert.equal(profile.capabilities.readDiscounts,true);assert.equal(profile.capabilities.createDiscounts,false);await f.runtime(d.deviceToken,{action:'discounts_list'},d.staffSession);assert.equal(scans,1);await assert.rejects(f.runtime(d.deviceToken,{action:'discounts_create'},d.staffSession),/PERMISSION_REQUIRED/);f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});await assert.rejects(f.runtime(d.deviceToken,{action:'discounts_list'},d.staffSession),/PERMISSION_REQUIRED/);assert.equal(scans,1);});
test('discount list cannot be read without employee PIN or with the old manager template',async()=>{const f=fixture(),d=await unlocked(f);await assert.rejects(f.runtime(d.deviceToken,{action:'discounts_list'}),/SESSION_REVOKED/);await assert.rejects(f.runtime(d.deviceToken,{action:'discounts_list'},d.staffSession),/PERMISSION_REQUIRED/);});
test('membership change after the discount scan prevents result delivery',async()=>{const f=fixture(),policy=explicit(f,['branch.read','discounts.read']);policy.enabledPermissions.push('discounts.read');f.save('staging-PlatformStaff',policy);const d=await unlocked(f),send=f.db.send;f.db.send=async c=>{if(c.name==='ScanCommand'){const member=[...f.data.values()].find(x=>x.sk==='MEMBER#employee');f.save(f.T,{...member,version:member.version+1});return {Items:[{businessId:'b',discountId:'d',type:'percentage',applicability:'allItems'}]};}return send(c);};await assert.rejects(f.runtime(d.deviceToken,{action:'discounts_list'},d.staffSession),/VERSION_OR_STATE_CONFLICT/);});

function soundModule(cmd){const module={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/shared/notification-sound-policy.js','utf8'),{module,require:n=>n==='@aws-sdk/lib-dynamodb'?cmd:require(n)});return module.exports;}

test('paired reception projects only live named assignments from the same owner and branch', async () => {
 const f=fixture(), device=await paired(f);
 const invite={pk:'BRANCH#b',sk:'INVITE#valid',businessId:'b',ownerId:'owner',status:'PENDING',
  expiresAt:Math.floor(Date.now()/1000)+300,displayName:'New staff',requestId:'valid',version:1,role:'RECEPTION',
  phoneNumber:'+9647811111111',grant:{permissions:['branch.read']}};
 f.save(f.T,invite);
 f.save(f.T,{...invite,sk:'INVITE#expired',requestId:'expired',expiresAt:0});
 f.save(f.T,{...invite,sk:'INVITE#cancelled',requestId:'cancelled',status:'CANCELLED'});
 f.save(f.T,{...invite,sk:'INVITE#other',requestId:'other',ownerId:'other'});
 f.save(f.T,{...invite,pk:'BRANCH#other',sk:'INVITE#otherBranch',requestId:'otherBranch'});
 f.save(f.T,{...invite,sk:'INVITE#legacy',requestId:'legacy',displayName:undefined});
 const legacy=await f.runtime(device.deviceToken,{action:'reception'});
 assert.equal(legacy.assignments,undefined);
 const result=await f.runtime(device.deviceToken,{action:'reception',includePendingAssignments:true});
 assert.deepEqual(JSON.parse(JSON.stringify(result.assignments)),[
  {requestId:'valid',version:1,displayName:'New staff'}
 ]);
});

test('receipt access follows order processing and verifies the specific order scope', async () => {
 const f=fixture(),device=await unlocked(f);
 const get=f.db.send;
 const orders={
  'ORDER#own':{businessId:'b',status:'confirmed'},
  'ORDER#foreign':{businessId:'other',status:'confirmed'},
  'ORDER#pending':{businessId:'b',status:'pending'},
 };
 f.db.send=command=>command.name==='GetCommand'&&command.input.TableName==='WizzOrders'
  ? Promise.resolve({Item:orders[command.input.Key.PK]})
  : get(command);
 const verify={action:'verify_order_print',orderId:'own'};
 assert.equal((await f.runtime(device.deviceToken,verify,device.staffSession)).verified,true);
 await assert.rejects(f.runtime(device.deviceToken,verify),/SESSION_REVOKED/);
 await assert.rejects(f.runtime(device.deviceToken,{...verify,orderId:'foreign'},device.staffSession),/ORDER_BUSINESS_SCOPE_INVALID/);
 await assert.rejects(f.runtime(device.deviceToken,{...verify,orderId:'pending'},device.staffSession),/ORDER_STATE_CONFLICT/);
 const reader=fixture();
 explicit(reader,['branch.read','orders.read']);
 const readerDevice=await unlocked(reader);
 const profile=await reader.runtime(readerDevice.deviceToken,{action:'profile'},readerDevice.staffSession);
 assert.equal(profile.capabilities.printOrders,false);
 await assert.rejects(reader.runtime(readerDevice.deviceToken,verify,readerDevice.staffSession),/PERMISSION_REQUIRED/);
});

test('owner operates a paired branch without a staff membership and loses access after transfer', async () => {
 const f=fixture(), device=await paired(f);
 f.save(f.T,{pk:'PERSON#owner',sk:'PROFILE',name:'Branch Owner'});
 const setup={action:'set_pin',businessId:'b',deviceToken:device.deviceToken,pin:'831036',ownerSetup:true};
 await assert.rejects(f.manage('employee',setup),/OWNER_REQUIRED/);
 await f.manage('owner',setup);
 const reception=await f.runtime(device.deviceToken,{action:'reception',includeOwner:true});
 assert.equal(reception.owner.pinReady,true);
 assert.equal(reception.owner.displayName,'Branch Owner');
 assert.equal([...f.data.values()].some(row=>row.sk==='MEMBER#owner'),false);
 const session=await f.runtime(device.deviceToken,{action:'unlock',subjectId:'owner',pin:setup.pin});
 const actor={...device,...session};
 const profile=await f.runtime(device.deviceToken,{action:'profile'},session.staffSession);
 assert.equal(profile.business.businessName,'Branch');
 assert.equal(profile.business.email,undefined);
 assert.equal(profile.capabilities.readOrders,true);
 assert.equal(profile.capabilities.readSettlements,undefined);
 const api=access(f);
 const orders=await api.orders(f.db,request(actor,'/branch-device/merchant/orders/b'));
 assert.equal(orders.sub,'owner');
 assert.equal(orders.receptionOnly,false);
 const response={statusCode:200,body:JSON.stringify({orders:[{id:'order',businessId:'b',pricing:{discount:2000,rounding:-250,privateField:10},customerPhone:'private',cashCollectedAmount:5000}]})};
 const receipt=JSON.parse(api.projectOrders(response,orders).body).orders[0];
 assert.deepEqual(receipt.pricing,{discount:2000,rounding:-250});
 assert.equal(receipt.cashCollectedAmount,5000);
 assert.equal(receipt.customerPhone,undefined);
 const locked=await api.orders(f.db,request(actor,'/branch-device/merchant/orders/b','GET',{},false));
 const lockedOrder=JSON.parse(api.projectOrders(response,locked).body).orders[0];
 assert.equal(lockedOrder.pricing,undefined);
 assert.equal(lockedOrder.cashCollectedAmount,undefined);
 assert.equal(profile.capabilities.editStatus,true);
 assert.equal(profile.capabilities.editProductAvailability,true);
 assert.equal(profile.capabilities.printOrders,true);
 assert.equal(profile.capabilities.editMenu,undefined);
 const status=await f.runtime(device.deviceToken,{action:'read_status'},session.staffSession);
 await assert.rejects(f.runtime(device.deviceToken,{action:'set_status',acceptingOrders:false,baseRevision:'stale'},session.staffSession),/VERSION_OR_STATE_CONFLICT/);
 const updated=await f.runtime(device.deviceToken,{action:'set_status',acceptingOrders:false,baseRevision:status.revision},session.staffSession);
 assert.equal(updated.acceptingOrders,false);
 const write=f.calls.at(-1).input.TransactItems;
 assert.equal(write.find(op=>op.Update).Update.ExpressionAttributeValues[':source'],'branch_owner');
 assert.ok(write.some(op=>op.Put?.Item.action==='BRANCH_STATUS_CHANGED'&&op.Put.Item.actorId==='owner'));
 const product=request(actor,'/branch-device/products/p','PUT',{isAvailable:false});
 const availability=await api.operations(f.db,product,'menu');
 assert.equal(availability.sub,'owner');
 assert.equal(availability.canClassifyMenu,false);
 for(const body of [{price:1000},{isAvailable:false,name:'Changed'},{isAvailable:false,businessId:'other'}]){
  await assert.rejects(api.operations(f.db,request(actor,product.path,'PUT',body),'menu'),/PERMISSION_REQUIRED|BRANCH_SCOPE_REQUIRED/);
 }
 await assert.rejects(f.runtime(device.deviceToken,{action:'discounts_list'},session.staffSession),/PERMISSION_REQUIRED/);
 await f.runtime(device.deviceToken,{action:'lock'},session.staffSession);
 await assert.rejects(f.runtime(device.deviceToken,{action:'profile'},session.staffSession),/SESSION_REVOKED/);
 const next=await f.runtime(device.deviceToken,{action:'unlock',subjectId:'owner',pin:setup.pin});
 f.save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'newOwner',cognitoUserId:'newOwner',status:'approved'});
 await assert.rejects(f.runtime(device.deviceToken,{action:'profile'},next.staffSession),/DEVICE_REVOKED/);
});

test('print policy is branch-scoped, fenced, and never inherited from a role name', async () => {
 const f=fixture('LEGACY','PREVIEW'),device=await paired(f);
 const read={action:'read_print_policy',businessId:'b'};
 const save={action:'save_print_policy',businessId:'b',baseVersion:0,deviceId:device.device.deviceId,
  automatic:true,receipts:{kitchen:2,customer:1}};
 const initial=await f.manage('owner',read);
 assert.equal(initial.policy.version,0);
 assert.equal(initial.devices[0].deviceId,save.deviceId);
 assert.equal(initial.devices[0].tokenHash,undefined);
 await assert.rejects(f.manage('employee',save),/PERMISSION_REQUIRED/);
 await assert.rejects(f.manage('owner',{...save,receipts:{kitchen:0,customer:0}}),/INVALID_PRINT_POLICY/);
 await assert.rejects(f.manage('owner',{...save,deviceId:crypto.randomUUID()}),/DEVICE_UNAVAILABLE/);
 const writes=await Promise.allSettled([f.manage('owner',save),f.manage('owner',save)]);
 assert.equal(writes.filter(w=>w.status==='fulfilled').length,1);
 assert.match(writes.find(w=>w.status==='rejected').reason.message,/VERSION_OR_STATE_CONFLICT/);
 const policy=explicit(f,['branch.read','print.settings.write']);
 f.save('staging-PlatformStaff',{...policy,enabledPermissions:[...policy.enabledPermissions,'print.settings.write']});
 assert.equal((await f.manage('employee',read)).policy.version,1);
 await assert.rejects(f.manage('employee',{...save,deviceId:null,automatic:false,baseVersion:1}),/OWNER_REQUIRED/);
 const updated=await f.manage('employee',{...save,baseVersion:1,automatic:false});
 assert.equal(updated.policy.version,2);
 assert.equal(updated.policy.automatic,false);
 f.save('staging-PlatformStaff',{...policy,version:2});
 await assert.rejects(f.manage('employee',read),/PERMISSION_REQUIRED/);
 await f.manage('owner',{action:'revoke_device',businessId:'b',deviceId:save.deviceId,baseVersion:1});
 await assert.rejects(f.manage('owner',{...save,baseVersion:2}),/DEVICE_UNAVAILABLE/);
});

test('central manual jobs are idempotent, scoped to the primary device and survive staff locking', async () => {
 const f=fixture('LEGACY','PREVIEW'),source=await unlocked(f),primary=await paired(f);
 await f.runtime(primary.deviceToken,{action:'publish_print_catalog',printers:[
  {id:'hotline',name:'Kitchen',type:'kitchen'},{id:'cashier',name:'Cashier',type:'customer'},
 ]});
 await f.manage('owner',{action:'save_print_policy',businessId:'b',baseVersion:0,
  deviceId:primary.device.deviceId,automatic:true,receipts:{kitchen:2,customer:1},targets:{kitchen:'hotline',customer:'cashier'}});
 let status='confirmed';
 const send=f.db.send;
 f.db.send=command=>command.name==='GetCommand'&&command.input.TableName==='WizzOrders'
  ? Promise.resolve({Item:{businessId:command.input.Key.PK==='ORDER#foreign'?'other':'b',
    status,orderNumber:'ORD1',price:9999,customerPhone:'private',cashCollectedAmount:5000,
    items:[{name:'Item',quantity:1,price:3000,modifiers:[{name:'Side',price:1000}],optionPrices:[{label:'Side',unitChargeMinor:1000000,internalId:'private'}]}],
    pricing:{goodsSubtotal:3000,internalCommission:100}}})
  : send(command);
 const request={action:'request_print_jobs',requestId:crypto.randomUUID(),orderId:'one',receiptType:'all',reprint:false};
 await assert.rejects(f.runtime(source.deviceToken,request),/SESSION_REVOKED/);
 await assert.rejects(f.runtime(source.deviceToken,{...request,orderId:'foreign'},source.staffSession),/ORDER_BUSINESS_SCOPE_INVALID/);
 const batches=await Promise.all([
  f.runtime(source.deviceToken,request,source.staffSession),
  f.runtime(source.deviceToken,request,source.staffSession),
 ]);
 assert.deepEqual(batches[0].jobs,batches[1].jobs);
 assert.equal(batches[0].jobs.length,2);
 assert.equal((await f.runtime(source.deviceToken,{action:'read_print_jobs',orderId:'one'},source.staffSession)).jobs.length,2);
 await assert.rejects(f.runtime(source.deviceToken,{action:'read_print_jobs',orderId:'foreign'},source.staffSession),/ORDER_BUSINESS_SCOPE_INVALID/);
 await assert.rejects(f.runtime(source.deviceToken,{...request,receiptType:'customer'},source.staffSession),/PRINT_REQUEST_CONFLICT/);
 await f.runtime(source.deviceToken,{action:'lock'},source.staffSession);
 await assert.rejects(f.runtime(source.deviceToken,{action:'claim_print_job'}),/PRINT_PRIMARY_DEVICE_REQUIRED/);
 const claims=await Promise.allSettled([
  f.runtime(primary.deviceToken,{action:'claim_print_job'}),
  f.runtime(primary.deviceToken,{action:'claim_print_job'}),
 ]);
 assert.equal(claims.filter(claim=>claim.status==='fulfilled').length,1);
 const job=claims.find(claim=>claim.status==='fulfilled').value.job;
 const stored=[...f.data.values()].find(row=>row.jobId===job.jobId);
 assert.equal(stored.requestedBy,'employee');
 assert.equal(job.order.customerPhone,undefined);
 assert.deepEqual(job.order.items[0].modifiers,[{name:'Side'}]);
 if(job.receiptType==='kitchen'){
  assert.equal(job.order.items[0].price,undefined);
  assert.equal(job.order.cashCollectedAmount,undefined);
  assert.equal(job.order.items[0].optionPrices,undefined);
  assert.equal(job.copies,2);
 }else{
  assert.equal(job.order.pricing.internalCommission,undefined);
  assert.equal(job.order.cashCollectedAmount,5000);
  assert.deepEqual(job.order.items[0].optionPrices,[{label:'Side',unitChargeMinor:1000000}]);
 }
 const verify={action:'verify_print_claim',jobId:job.jobId,claimId:job.claimId};
 assert.equal((await f.runtime(primary.deviceToken,verify)).authorized,true);
 await assert.rejects(f.runtime(source.deviceToken,verify),/PRINT_CLAIM_UNAVAILABLE/);
 const finish={action:'complete_print_job',jobId:job.jobId,claimId:job.claimId,status:'SENT'};
 await assert.rejects(f.runtime(source.deviceToken,finish),/PRINT_CLAIM_UNAVAILABLE/);
 assert.equal((await f.runtime(primary.deviceToken,finish)).job.status,'SENT');
 assert.equal((await f.runtime(primary.deviceToken,finish)).job.status,'SENT');
 status='cancelled';
 assert.equal((await f.runtime(primary.deviceToken,{action:'claim_print_job'})).job,null);
 assert.equal([...f.data.values()].filter(row=>row.status==='CANCELLED'&&row.jobId).length,1);
});

test('moving the primary device does not reassign a claimed job', async () => {
 const f=fixture('LEGACY','PREVIEW'),source=await unlocked(f),old=await paired(f),next=await paired(f);
 for(const [device,prefix] of [[old,''],[next,'new-']]){
  await f.runtime(device.deviceToken,{action:'publish_print_catalog',printers:[
   {id:prefix+'hotline',name:'Kitchen',type:'kitchen'},{id:prefix+'cashier',name:'Cashier',type:'customer'},
  ]});
 }
 const policy={action:'save_print_policy',businessId:'b',baseVersion:0,
  deviceId:old.device.deviceId,automatic:false,receipts:{kitchen:1,customer:1},targets:{kitchen:'hotline',customer:'cashier'}};
 await f.manage('owner',policy);
 const send=f.db.send;
 f.db.send=command=>command.name==='GetCommand'&&command.input.TableName==='WizzOrders'
  ? Promise.resolve({Item:{businessId:'b',status:'confirmed'}}) : send(command);
 const enqueue={action:'request_print_jobs',requestId:crypto.randomUUID(),orderId:'one',receiptType:'all',reprint:true};
 await f.runtime(source.deviceToken,enqueue,source.staffSession);
 const started=(await f.runtime(old.deviceToken,{action:'claim_print_job'})).job;
 await f.manage('owner',{...policy,baseVersion:1,deviceId:next.device.deviceId,
  targets:{kitchen:'new-hotline',customer:'new-cashier'}});
 await assert.rejects(f.runtime(old.deviceToken,{action:'claim_print_job'}),/PRINT_PRIMARY_DEVICE_REQUIRED/);
 await assert.rejects(f.runtime(old.deviceToken,{action:'verify_print_claim',jobId:started.jobId,claimId:started.claimId}),/PRINT_CLAIM_UNAVAILABLE/);
 const second=(await f.runtime(next.deviceToken,{action:'claim_print_job'})).job;
 assert.notEqual(second.jobId,started.jobId);
 assert.match(second.printerId,/^new-/);
 const record=[...f.data.values()].find(row=>row.jobId===started.jobId);
 f.save(f.T,{...record,claimExpiresAt:0});
 assert.equal((await f.runtime(next.deviceToken,{action:'claim_print_job'})).job,null);
 assert.equal([...f.data.values()].find(row=>row.jobId===started.jobId).status,'UNCERTAIN');
});

test('automatic print cutover requires explicit legacy shutdown and pause retains suppression', async () => {
 const f=fixture('LEGACY','PREVIEW'),device=await paired(f);
 const basic={businessId:'b'};
 const cutover={...basic,action:'set_print_mode',mode:'CENTRAL',baseVersion:1};
 await f.runtime(device.deviceToken,{action:'publish_print_catalog',printers:[
  {id:'kitchen',name:'Kitchen',type:'kitchen'},
 ]});
 await f.manage('owner',{...basic,action:'save_print_policy',baseVersion:0,
  automatic:true,deviceId:device.device.deviceId,receipts:{kitchen:1,customer:0},
  targets:{kitchen:'kitchen'}});
 assert.equal((await f.runtime(device.deviceToken,{action:'read_device_print_mode'})).mode,'LEGACY');
 await assert.rejects(f.manage('owner',cutover),/PRINT_LEGACY_CUTOVER_UNCONFIRMED/);
 await assert.rejects(f.manage('employee',{...cutover,legacyPrintingDisabled:true}),/PERMISSION_REQUIRED/);
 const activated=await f.manage('owner',{...cutover,legacyPrintingDisabled:true});
 assert.equal(activated.mode,'CENTRAL');
 assert.equal((await f.manage('owner',{...basic,action:'read_print_mode'})).mode,'CENTRAL');
 const policy=[...f.data.values()].find(row=>row.sk==='PRINT_POLICY');
 assert.equal(policy.printCutover.changedBy,'owner');
 assert.ok(Number.isFinite(Date.parse(policy.automationActivatedAt)));
 await f.manage('owner',{...cutover,baseVersion:activated.version,mode:'PAUSED'});
 assert.equal((await f.runtime(device.deviceToken,{action:'read_device_print_mode'})).mode,'PAUSED');
 f.save(f.T,{pk:'BRANCH#b',sk:'PRINT_JOB#automatic',jobId:'automatic',operation:'AUTOMATIC',
  ownerId:'owner',orderId:'old',status:'QUEUED',receiptType:'kitchen',requestedAt:1,version:1});
 assert.equal((await f.runtime(device.deviceToken,{action:'claim_print_job'})).job,null);
});

test('rollback requires resolving outstanding automatic jobs and only enables the selected device', async () => {
 const f=fixture('LEGACY','PREVIEW'),primary=await paired(f),other=await paired(f);
 const pk='BRANCH#b';
 f.save(f.T,{pk,sk:'PRINT_POLICY',businessId:'b',ownerId:'owner',version:4,
  deviceId:primary.device.deviceId,printCutover:{mode:'PAUSED'}});
 const queued='a'.repeat(64),sending='b'.repeat(64);
 for(const [id,status] of [[queued,'QUEUED'],[sending,'SENDING']]){
  f.save(f.T,{pk,sk:'PRINT_JOB#'+id,jobId:id,version:1,ownerId:'owner',operation:'AUTOMATIC',
   status,orderId:'order',receiptType:'kitchen',claimExpiresAt:Math.floor(Date.now()/1000)+120});
 }
 const rollback={action:'set_print_mode',businessId:'b',baseVersion:4,mode:'LEGACY'};
 await assert.rejects(f.manage('owner',rollback),/PRINT_RECONCILIATION_REQUIRED/);
 const list={action:'read_print_reconciliation',businessId:'b'};
 const result=await f.manage('owner',list);
 assert.equal(result.unresolvedCount,2);
 assert.equal(result.jobs.find(job=>job.jobId===sending).canResolve,false);
 const resolve={action:'resolve_print_job_for_rollback',businessId:'b',baseVersion:1};
 await assert.rejects(f.manage('owner',{...resolve,jobId:sending,resolution:'HANDLE_MANUALLY'}),/PRINT_JOB_IN_PROGRESS/);
 await assert.rejects(f.manage('owner',{...resolve,jobId:queued,resolution:'CHECKED_PRINTED'}),/INVALID_PRINT_JOB/);
 await f.manage('owner',{...resolve,jobId:queued,resolution:'CANCEL_UNSENT'});
 const expired=[...f.data.values()].find(row=>row.jobId===sending);
 f.save(f.T,{...expired,claimExpiresAt:0});
 await f.manage('owner',{...resolve,jobId:sending,resolution:'HANDLE_MANUALLY'});
 assert.equal((await f.manage('owner',list)).unresolvedCount,0);
 assert.equal((await f.manage('owner',rollback)).mode,'LEGACY');
 const primaryMode=await f.runtime(primary.deviceToken,{action:'read_device_print_mode'});
 assert.equal(primaryMode.allowLocalAutomatic,true);
 assert.ok(Number.isFinite(Date.parse(primaryMode.legacyResumedAt)));
 assert.equal((await f.runtime(other.deviceToken,{action:'read_device_print_mode'})).allowLocalAutomatic,false);
 assert.equal((await f.manage('owner',{action:'read_print_mode',businessId:'b'})).allowLocalAutomatic,false);
 assert.equal([...f.data.values()].filter(row=>row.action==='RECONCILE_AUTOMATIC_PRINT').length,2);
});

test('direct owner binding consumes a verified branch challenge and uses the device authorization record',async()=>{
 const f=fixture();
 const challenge={pk:'PERSON#owner',sk:'DEVICE_PAIRING_CHALLENGE#hash',businessId:'b',purpose:'PERSONAL_DEVICE',
  name:'Owner handset',status:'PENDING',version:1,expiresAt:Math.floor(Date.now()/1000)+60};
 f.save(f.T,challenge);
 await assert.rejects(f.api.bindPersonal({db:f.db,sub:'employee'},'b',challenge),/OWNER_REQUIRED/);
 await assert.rejects(f.manage('owner',{action:'bind_personal',businessId:'b'}),/UNKNOWN_ACTION/);
 const result=await f.api.bindPersonal({db:f.db,sub:'owner'},'b',challenge);
 assert.equal(result.personalOwnerSubject,'owner');
 assert.equal(result.pairingCode,undefined);
 assert.equal((await f.runtime(result.deviceToken,{action:'reception'})).businessName,'Branch');
 const stored=[...f.data.values()].find(row=>row.deviceId===result.device.deviceId);
 assert.equal(stored.kind,'PERSONAL');
 assert.notEqual(stored.tokenHash,result.deviceToken.split(':').at(-1));
 await assert.rejects(f.api.bindPersonal({db:f.db,sub:'owner'},'b',challenge),/VERSION_OR_STATE_CONFLICT/);
});

test('personal PIN setup consumes the matching device challenge and preserves newer PINs',async()=>{
 const f=fixture(),ctx={db:f.db,sub:'owner'},until=Math.floor(Date.now()/1000)+60;
 const binding={pk:'PERSON#owner',sk:'DEVICE_PAIRING_CHALLENGE#bind',businessId:'b',purpose:'PERSONAL_DEVICE',
  name:'Owner phone',status:'PENDING',version:1,expiresAt:until};
 f.save(f.T,binding);
 f.save(f.T,{pk:'PERSON#owner',sk:'PROFILE',name:'Owner'});
 const phone=await f.api.bindPersonal(ctx,'b',binding);
 const target=await f.api.personalPinTarget(ctx,'b',phone.deviceToken);
 const challenge={pk:binding.pk,sk:'DEVICE_PAIRING_CHALLENGE#pin',businessId:'b',purpose:'PERSONAL_PIN',
  deviceId:target.d.deviceId,deviceVersion:target.d.version,pinVersion:target.pinVersion,status:'PENDING',version:1,expiresAt:until};
 f.save(f.T,challenge);
 await assert.rejects(f.api.setPersonalPin(ctx,'b',phone.deviceToken,'729481',{...challenge,deviceId:'other'}),/PAIRING_EXPIRED/);
 await f.api.setPersonalPin(ctx,'b',phone.deviceToken,'729481',challenge);
 await assert.rejects(f.api.setPersonalPin(ctx,'b',phone.deviceToken,'192847',challenge),/VERSION_OR_STATE_CONFLICT/);
 const session=await f.runtime(phone.deviceToken,{action:'unlock',subjectId:'owner',pin:'729481'});
 assert.ok(session.staffSession);
 assert.equal([...f.data.values()].find(row=>row.sk===challenge.sk).status,'USED');
 assert.equal(JSON.stringify([...f.data.values()]).includes('729481'),false);
 const shared=await paired(f);
 await assert.rejects(f.api.personalPinTarget(ctx,'b',shared.deviceToken),/DEVICE_SCOPE_REQUIRED/);
});

test('store preview lists operational staff and leaves finance-only memberships on personal entry', async () => {
 const f=fixture(),device=await paired(f);
 const bound={businessId:'b',deviceToken:device.deviceToken};
 const manager=[...f.data.values()].find(row=>row.sk==='MEMBER#employee');
 f.save(f.T,{...manager,sk:'MEMBER#finance',subjectId:'finance',membershipId:'b#finance',role:'FINANCE',displayName:'Finance employee'});
 f.save(f.T,{pk:'PERSON#finance',sk:'PROFILE',name:'Finance employee'});
 const invitation={pk:'BRANCH#b',businessId:'b',ownerId:'owner',status:'PENDING',version:1,expiresAt:Math.floor(Date.now()/1000)+300};
 f.save(f.T,{...invitation,sk:'INVITE#ops',requestId:'ops',role:'RECEPTION',displayName:'Operations'});
 f.save(f.T,{...invitation,sk:'INVITE#fin',requestId:'fin',role:'FINANCE',displayName:'Finance invitation'});
 const result=await f.runtime(device.deviceToken,{action:'reception',storeOnly:true,includePendingAssignments:true});
 assert.deepEqual(Array.from(result.staff.map(m=>m.subjectId)),['employee']);
 assert.deepEqual(Array.from(result.assignments.map(i=>i.requestId)),['ops']);
 await assert.rejects(f.manage('finance',{...bound,action:'set_pin',pin:'389574',storeOnly:true}),/STORE_PERMISSION_REQUIRED/);
 await assert.rejects(f.runtime(device.deviceToken,{action:'unlock',subjectId:'finance',pin:'389574',storeOnly:true}),/STORE_PERMISSION_REQUIRED/);
 const legacy=await f.runtime(device.deviceToken,{action:'reception'});
 assert.equal(legacy.staff.some(member=>member.subjectId==='finance'),true);
});

test('both split order assignments can unlock an approved device and keep only their grants',async()=>{
 for(const actions of [['orders.accept','orders.reject'],['orders.prepare','orders.ready']]){
  const f=fixture(),permissions=['branch.read','orders.read',...actions];
  explicit(f,permissions);
  const device=await unlocked(f);
  const session=await f.runtime(device.deviceToken,{action:'unlock',subjectId:'employee',pin:'147258',storeOnly:true});
  assert.ok(session.staffSession);
  const profile=await f.runtime(device.deviceToken,{action:'profile'},session.staffSession);
  assert.deepEqual(Array.from(profile.staff.permissions).sort(),permissions.sort());
 }
});

test('store roster and sessions respect effective central grants and keep reception available on policy outage', async () => {
 const f=fixture(),policy=explicit(f,['branch.read','orders.read']);
 const device=await unlocked(f);
 const session=await f.runtime(device.deviceToken,{action:'unlock',subjectId:'employee',pin:'147258',storeOnly:true});
 const preview={action:'reception',storeOnly:true};
 assert.equal((await f.runtime(device.deviceToken,preview)).staff.length,1);
 f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});
 const restricted=await f.runtime(device.deviceToken,preview);
 assert.equal(restricted.staff.length,0);
 await assert.rejects(f.runtime(device.deviceToken,{action:'profile'},session.staffSession),/MEMBERSHIP_REVOKED/);
 const read=f.db.send;
 f.db.send=command=>command.input.TableName==='staging-PlatformStaff'?Promise.reject(Error('unavailable')):read(command);
 const outage=await f.runtime(device.deviceToken,preview);
 assert.equal(outage.teamUnavailable,true);
 assert.equal(outage.businessName,'Branch');
 assert.equal(outage.staff.length,0);
});


test('print policy distinguishes a recent device worker report from a stale catalog',async()=>{
 const f=fixture('LEGACY','PREVIEW'),device=await paired(f);
 const read={action:'read_print_policy',businessId:'b'};
 const catalog={action:'publish_print_catalog',printers:[{id:'p',name:'Kitchen',type:'kitchen'}]};
 const locate=result=>result.devices.find(item=>item.deviceId===device.device.deviceId);
 assert.equal(locate(await f.manage('owner',read)).printWorkerSeenAt,null);
 await f.runtime(device.deviceToken,catalog);
 const row=[...f.data.values()].find(item=>item.sk==='PRINT_CATALOG#'+device.device.deviceId);
 assert.equal(locate(await f.manage('owner',read)).printWorkerRecent,true);
 row.reportedAt=Math.floor(Date.now()/1000)-180;
 assert.equal(locate(await f.manage('owner',read)).printWorkerRecent,false);
 await f.runtime(device.deviceToken,catalog);
 const reported=locate(await f.manage('owner',read));
 assert.equal(reported.printWorkerRecent,true);
 assert.equal(reported.printers[0].id,'p');
 assert.equal([...f.data.values()].find(item=>item.sk===row.sk).version,row.version);
 await assert.rejects(f.manage('employee',read),/PERMISSION_REQUIRED/);
});


const newPairing=f=>f.manage('owner',{action:'create_pairing',businessId:'b',name:'Cashier'});
const activate=(f,code,sourceIp='192.0.2.1')=>f.api.activateSharedDevice(f.db,
 {httpMethod:'POST',requestContext:{stage:'staging',identity:{sourceIp}}},{pairingCode:code});

test('shared activation resolves the branch and issues one device on concurrent claims without a personal session',async()=>{
 const f=fixture('LEGACY',undefined,true),p=await newPairing(f);
 const attempts=await Promise.allSettled([activate(f,p.pairingCode),activate(f,p.pairingCode,'192.0.2.2')]);
 const winners=attempts.filter(result=>result.status==='fulfilled');
 assert.equal(winners.length,1);
 const result=winners[0].value;
 assert.equal(result.businessId,'b');
 assert.equal(result.device.name,'Cashier');
 assert.equal(result.personalOwnerSubject,undefined);
 const audit=[...f.data.values()].find(row=>row.action==='PAIR_DEVICE');
 assert.equal(audit.issuedBy,'owner');
 assert.equal(audit.actorId,null);
 assert.equal(audit.deviceId,result.device.deviceId);
 await assert.rejects(activate(f,p.pairingCode),/INVALID_PAIRING_CODE/);
 assert.equal((await f.runtime(result.deviceToken,{action:'reception'})).businessName,'Branch');
 await assert.rejects(f.runtime(result.deviceToken,{action:'profile'}),/SESSION_REVOKED/);
});

test('shared activation rejects cancelled, expired and former-owner codes',async()=>{
 for(const scenario of ['cancelled','expired','former-owner']){
  const f=fixture('LEGACY',undefined,true),p=await newPairing(f);
  if(scenario==='cancelled')await f.manage('owner',{action:'cancel_pairing',businessId:'b',baseVersion:p.version});
  if(scenario==='expired'){
   const row=[...f.data.values()].find(item=>item.sk==='PAIRING');
   f.save(f.T,{...row,expiresAt:0});
  }
  if(scenario==='former-owner')f.save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'new',cognitoUserId:'new',status:'approved'});
  await assert.rejects(activate(f,p.pairingCode),/INVALID_PAIRING_CODE/);
 }
});

test('guesses are rate limited by the trusted API source without accepting a supplied branch',async()=>{
 const f=fixture('LEGACY',undefined,true);
 for(let i=0;i<5;i++)await assert.rejects(activate(f,String(i).padStart(8,'0')),/INVALID_PAIRING_CODE/);
 const p=await newPairing(f);
 await assert.rejects(activate(f,p.pairingCode),/PAIRING_RATE_LIMIT/);
 await assert.rejects(f.api.activateSharedDevice(f.db,{httpMethod:'POST',requestContext:{stage:'staging',identity:{sourceIp:'192.0.2.2'}}},
  {pairingCode:p.pairingCode,businessId:'other'}),/INVALID_PAIRING_CODE/);
 assert.equal((await activate(f,p.pairingCode,'192.0.2.2')).businessId,'b');
});


function pairingV2Fixture() {
 const f=fixture('LEGACY',undefined,true);
 const endpoint=f.api.pairingV2(f.db);
 const call=(action,input)=>endpoint.device({requestContext:{identity:{sourceIp:'192.0.2.1'}}},action,input);
 const create=(createSecret=crypto.randomBytes(32).toString('base64url'))=>call('create',{createSecret,platform:'android'});
 const review=(request,method='QR',user='owner')=>f.manage(user,{action:'review_pairing_v2',businessId:'b',method,value:method==='QR'?request.qr:request.manual});
 const approve=(review)=>f.manage('owner',{action:'approve_pairing_v2',businessId:'b',...review,confirmed:true,name:'Cashier'});
 const proof=(request)=>({requestId:request.requestId,requestSecret:request.requestSecret});
 return {...f,call,create,review,approve,proof};
}

test('V2 creates no active device until authenticated owner approval and explicit confirmation',async()=>{
 const f=pairingV2Fixture(),request=await f.create();
 assert.match(request.manual,/^\d{6}$/);
 assert.match(request.qr,/^wizz-pair-v2\.[A-Za-z0-9_-]{43}$/);
 assert.equal((await f.call('status',f.proof(request))).state,'PENDING');
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
 await assert.rejects(f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:1}),/PAIRING_UNAVAILABLE/);
 await assert.rejects(f.review(request,'MANUAL','employee'),/OWNER_REQUIRED/);
 const review=await f.review(request,'MANUAL');
 await f.approve(review);
 await assert.rejects(f.call('status',f.proof(request)),/PAIRING_RATE_LIMIT/);
 const statusCounter=[...f.data.values()].find(row=>row.times?.length===1&&row.pk.startsWith('PAIR_V2_RATE#')&&
  row.pk.endsWith(crypto.createHmac('sha256','test-key-for-shared-device-activation')
   .update('RATE\0statusRequest:'+request.requestId).digest('hex')));
 f.save(f.T,{...statusCounter,times:[Math.floor(Date.now()/1000)-5]});
 const status=await f.call('status',f.proof(request));
 assert.equal(status.state,'APPROVED_AWAITING_DEVICE');
 assert.equal(status.name,'Cashier');
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
 const input={...f.proof(request),approvalVersion:status.approvalVersion};
 await assert.rejects(f.call('claim',{...input,confirmed:false}),/PAIRING_UNAVAILABLE/);
 await assert.rejects(f.call('claim',{...input,confirmed:true,requestSecret:crypto.randomBytes(32).toString('base64url')}),/PAIRING_UNAVAILABLE/);
 const [a,b]=await Promise.all([f.call('claim',{...input,confirmed:true}),f.call('claim',{...input,confirmed:true})]);
 assert.equal(a.deviceToken,b.deviceToken);
 assert.equal([...f.data.values()].filter(row=>row.sk?.startsWith('DEVICE#')).length,1);
 await assert.rejects(f.runtime(a.deviceToken,{action:'disconnect'}),/OWNER_REQUIRED/);
 const stored=JSON.stringify([...f.data.values()]);
 for(const value of [request.qr,request.requestSecret,a.deviceToken.split(':')[2]])assert.ok(!stored.includes(value));
});

test('V2 pending request creation recovers the same result and cancellation blocks both matching methods',async()=>{
 const f=pairingV2Fixture(),secret=crypto.randomBytes(32).toString('base64url');
 const [a,b]=await Promise.all([f.create(secret),f.create(secret)]);
 assert.deepEqual(a,b);
 const reviewed=await f.review(a);
 await f.approve(reviewed);
 await f.call('cancel',f.proof(a));
 await assert.rejects(f.call('claim',{...f.proof(a),confirmed:true,approvalVersion:2}),/PAIRING_UNAVAILABLE/);
 await assert.rejects(f.review(a,'MANUAL'),/PAIRING_UNAVAILABLE/);
 await assert.rejects(f.review(a,'QR'),/PAIRING_UNAVAILABLE/);
});

test('V2 rejects issuance after ownership changes, and renewed devices retain authorization version',async()=>{
 const f=pairingV2Fixture(),request=await f.create();
 await f.approve(await f.review(request));
 const input={...f.proof(request),confirmed:true,approvalVersion:2};
 f.save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'new',cognitoUserId:'new',status:'approved'});
 await assert.rejects(f.call('claim',input),/PAIRING_UNAVAILABLE/);
 f.save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'owner',cognitoUserId:'owner',status:'approved'});
 const device=await f.call('claim',input);
 const row=[...f.data.values()].find(r=>r.deviceId===device.device.deviceId&&r.sk.startsWith('DEVICE#'));
 f.save(f.T,{...row,expiresAt:Math.floor(Date.now()/1000)+60});
 const result=await f.runtime(device.deviceToken,{action:'renew_device'});
 assert.ok(result.expiresAt>Math.floor(Date.now()/1000)+60);
 const renewed=[...f.data.values()].find(r=>r.sk===row.sk);
 assert.equal(renewed.version,row.version);
 await f.manage('owner',{action:'revoke_device',businessId:'b',deviceId:row.deviceId,baseVersion:row.version});
 await assert.rejects(f.runtime(device.deviceToken,{action:'renew_device'}),/DEVICE_REVOKED/);
 await assert.rejects(f.call('claim',input),/DEVICE_REVOKED/);
});

test('V2 cleanup only proposes conditional deletes for expired temporary entries',()=>{
 const {expiredEntryDelete}=require('../functions/auth/branch_device_pairing_v2');
 const row={pk:'PAIR_V2_RATE#'+'a'.repeat(64),sk:'META',expiresAt:100,version:3};
 assert.equal(expiredEntryDelete('platform',row,1000),null);
 assert.equal(expiredEntryDelete('platform',{...row,pk:'BRANCH#b'},90000),null);
 assert.deepEqual(expiredEntryDelete('platform',row,90000).ExpressionAttributeValues,
  {':version':3,':expiresAt':100,':cutoff':3600});
});

test('V2 applies the manual owner limit even when attempts use different network addresses',async()=>{
 const f=pairingV2Fixture(), endpoint=f.api.pairingV2(f.db);
 const use=(ip,value)=>endpoint.owner({sub:'owner'},{requestContext:{identity:{sourceIp:ip}}},
  {action:'review_pairing_v2',businessId:'b',method:'MANUAL',value});
 for(let index=1;index<=5;index++)await assert.rejects(use('192.0.2.'+index,'invalid'),/PAIRING_UNAVAILABLE/);
 const request=await f.create();
 await assert.rejects(use('192.0.2.21',request.manual),/PAIRING_RATE_LIMIT/);
 assert.equal((await f.review(request)).requestId,request.requestId);
});

test('V2 approval race cannot authorize two devices or change the winning branch',async()=>{
 const f=pairingV2Fixture(), request=await f.create();
 f.save('WhizzMerchants_Businesses',{businessId:'other',ownerId:'second',cognitoUserId:'second',status:'approved'});
 const second=await f.manage('second',{action:'review_pairing_v2',businessId:'other',method:'MANUAL',value:request.manual});
 const first=await f.review(request);
 const results=await Promise.allSettled([
  f.approve(first),
  f.manage('second',{action:'approve_pairing_v2',businessId:'other',...second,confirmed:true,name:'Counter 2'}),
 ]);
 assert.equal(results.filter(result=>result.status==='fulfilled').length,1);
 const row=[...f.data.values()].find(item=>item.pk==='PAIR_V2#'+request.requestId);
 const device=await f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:row.version});
 assert.equal(device.businessId,row.businessId);
});

test('V2 starts isolated requests concurrently on a shared network and fails closed on storage outage',async()=>{
 const f=pairingV2Fixture();
 const results=await Promise.allSettled(Array.from({length:12},()=>f.create()));
 assert.ok(results.filter(result=>result.status==='fulfilled').length>=3);
 const issued=results.filter(result=>result.status==='fulfilled').map(result=>result.value);
 assert.equal(new Set(issued.map(item=>item.manual)).size,issued.length);
 const original=f.db.send;
 f.db.send=async()=>{throw Error('storage offline');};
 await assert.rejects(f.create(),/storage offline/);
 f.db.send=original;
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
});


test('personal installation binding prevents duplicate issuance and silent branch transfer',async()=>{
 const f=fixture(),ctx={db:f.db,sub:'owner'};
 f.save('WhizzMerchants_Businesses',{businessId:'b2',ownerId:'owner',cognitoUserId:'owner',status:'approved'});
 const base={pk:'PERSON#owner',businessId:'b',purpose:'PERSONAL_DEVICE',
  name:'Owner phone',status:'PENDING',version:1,installationHash:'fixture-binding',
  expiresAt:Math.floor(Date.now()/1000)+60};
 const first={...base,sk:'DEVICE_PAIRING_CHALLENGE#one'};
 const same={...base,sk:'DEVICE_PAIRING_CHALLENGE#two'};
 const other={...base,sk:'DEVICE_PAIRING_CHALLENGE#three',businessId:'b2'};
 for(const row of [first,same,other])f.save(f.T,row);
 const active=await f.api.bindPersonal(ctx,'b',first);
 await assert.rejects(f.api.bindPersonal(ctx,'b',same),/PERSONAL_DEVICE_ALREADY_BOUND/);
 await assert.rejects(f.api.bindPersonal(ctx,'b2',other),/PERSONAL_DEVICE_ALREADY_BOUND/);
 assert.equal((await f.runtime(active.deviceToken,{action:'reception'})).businessName,'Branch');
 await assert.rejects(f.runtime(active.deviceToken,{action:'disconnect'}),/OWNER_REQUIRED/);
});


test('V2 keeps the original deadline across approval, status and attempted claim',async()=>{
 const f=pairingV2Fixture(),request=await f.create();
 await f.approve(await f.review(request));
 const row=[...f.data.values()].find(r=>r.requestId===request.requestId&&r.state==='APPROVED_AWAITING_DEVICE');
 assert.equal(row.expiresAt,request.expiresAt);
 f.save(f.T,{...row,expiresAt:1});
 assert.equal((await f.call('status',f.proof(request))).state,'EXPIRED');
 await assert.rejects(f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:row.version}),/PAIRING_UNAVAILABLE/);
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
});

test('V2 a simultaneous claim and cancellation can commit only one result',async()=>{
 const f=pairingV2Fixture(),request=await f.create();
 await f.approve(await f.review(request));
 const results=await Promise.allSettled([
  f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:2}),
  f.call('cancel',f.proof(request)),
 ]);
 assert.equal(results.filter(result=>result.status==='fulfilled').length,1);
 const status=await f.call('status',f.proof(request));
 const count=[...f.data.values()].filter(row=>row.sk?.startsWith('DEVICE#')).length;
 assert.equal(count,status.state==='ACTIVATED'?1:0);
});

test('V2 owner cannot cancel another approval and can recover the status of their own approval',async()=>{
 const f=pairingV2Fixture(),request=await f.create();
 const review=await f.review(request);
 await f.approve(review);
 const status={action:'pairing_approval_status_v2',requestId:request.requestId,businessId:'b'};
 assert.equal((await f.manage('owner',status)).state,'APPROVED_AWAITING_DEVICE');
 await assert.rejects(f.manage('employee',{...status,action:'cancel_approved_pairing_v2'}),/OWNER_REQUIRED/);
 await f.manage('owner',{...status,action:'cancel_approved_pairing_v2'});
 assert.equal((await f.call('status',f.proof(request))).state,'CANCELLED');
});


test('V2 benchmark exercises a 120-poll local burst and the configured shared-network creation limit',async()=>{
 const f=fixture('LEGACY',undefined,true), endpoint=f.api.pairingV2(f.db);
 const requests=[];
 for(let index=0;index<120;index++){
  const sourceIp='192.0.2.'+(1+Math.floor(index/30));
  requests.push(await endpoint.device({requestContext:{identity:{sourceIp}}},'create',{
   createSecret:crypto.randomBytes(32).toString('base64url'),platform:'android',
  }));
 }
 const statuses=await Promise.all(requests.map(request=>endpoint.device({},'status',{
  requestId:request.requestId,requestSecret:request.requestSecret,
 })));
 assert.equal(statuses.length,120);
 assert.ok(statuses.every(status=>status.state==='PENDING'));
 const spawner={requestContext:{identity:{sourceIp:'198.51.100.1'}}};
 let issued=0;
 for(let index=0;index<50;index++){
  try{
   await endpoint.device(spawner,'create',{createSecret:crypto.randomBytes(32).toString('base64url')});
   issued++;
  }catch(error){assert.equal(error.message,'PAIRING_RATE_LIMIT');}
 }
 assert.equal(issued,40); // Ten legitimate starts would need a later window.
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
});


test('local NAT comparison preserves established device reception under both server limits',async()=>{
 for(const limit of [40,60]){
  const f=fixture('LEGACY',undefined,true,JSON.stringify({createSource:limit}));
  const established=await paired(f),api=f.api.pairingV2(f.db);
  let admitted=0,rejected=0;
  const start=performance.now();
  for(let i=0;i<50;i++){
   try {
    await api.device({requestContext:{identity:{sourceIp:'192.0.2.1'}}},'create',
      {createSecret:crypto.randomBytes(32).toString('base64url')});
    admitted++;
   } catch(error){
    assert.equal(error.message,'PAIRING_RATE_LIMIT'); rejected++;
   }
  }
  assert.equal(admitted,Math.min(50,limit));
  assert.equal(rejected,50-admitted);
  assert.equal((await f.runtime(established.deviceToken,{action:'reception'})).businessName,'Branch');
  console.log(JSON.stringify({scenario:'synthetic NAT',limit,admitted,rejected,ms:Math.round(performance.now()-start)}));
 }
});

test('one owner provisions four independent devices across three branches and revokes only one',async()=>{
 const f=pairingV2Fixture();
 for(const id of ['north','south'])f.save('WhizzMerchants_Businesses',
  {businessId:id,ownerId:'owner',cognitoUserId:'owner',status:'approved',businessName:id});
 const devices=await Promise.all(['b','b','north','south'].map(async (id,index)=>{
  const request=await f.create();
  const review=await f.manage('owner',{action:'review_pairing_v2',businessId:id,
    method:index%2?'QR':'MANUAL',value:index%2?request.qr:request.manual});
  const approval={action:'approve_pairing_v2',businessId:id,...review,confirmed:true,name:'Register '+index};
  const first=await f.manage('owner',approval);
  assert.equal((await f.manage('owner',approval)).state,first.state);
  const device=await f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:2});
  assert.equal(device.businessId,id);
  const again=await f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:2});
  assert.equal(device.deviceToken,again.deviceToken);
  return device;
 }));
 assert.equal(new Set(devices.map(d=>d.device.deviceId)).size,4);
 const [removed,...others]=devices;
 await f.manage('owner',{action:'revoke_device',businessId:removed.businessId,
   deviceId:removed.device.deviceId,baseVersion:removed.device.version});
 await assert.rejects(f.runtime(removed.deviceToken,{action:'reception'}),/DEVICE_REVOKED/);
 for(const d of others)assert.ok(await f.runtime(d.deviceToken,{action:'reception'}));
});

test('synthetic peak admits 600 active requests and rejects distributed starts beyond the environment ceiling',async()=>{
 const f=pairingV2Fixture(),api=f.api.pairingV2(f.db);
 const begin=i=>api.device({requestContext:{identity:{sourceIp:'198.51.100.'+Math.floor(i/30)}}},'create',
  {createSecret:crypto.randomBytes(32).toString('base64url')});
 const requests=[];
 for(let i=0;i<600;i++)requests.push(await begin(i));
 assert.equal(new Set(requests.map(r=>r.manual)).size,600);
 const burst=await Promise.all(requests.slice(0,240).map(r=>f.call('status',f.proof(r))));
 assert.equal(burst.filter(r=>r.state==='PENDING').length,240);
 for(let i=600;i<610;i++)await assert.rejects(begin(i),/PAIRING_RATE_LIMIT/);
});


test('double-capacity synthetic fixture exercises 1200 active requests separately from production settings',async()=>{
 const f=fixture('LEGACY',undefined,true,JSON.stringify({createGlobal:1200,createSource:60}));
 const api=f.api.pairingV2(f.db);
 const requests=[];
 const start=performance.now();
 for(let index=0;index<1200;index++){
  requests.push(await api.device({requestContext:{identity:{sourceIp:'203.0.113.'+Math.floor(index/50)}}},'create',{
   createSecret:crypto.randomBytes(32).toString('base64url'),
  }));
 }
 const statuses=await Promise.all(requests.slice(0,240).map(request=>api.device({},'status',{
  requestId:request.requestId,requestSecret:request.requestSecret,
 })));
 assert.equal(new Set(requests.map(request=>request.manual)).size,1200);
 assert.equal(statuses.filter(result=>result.state==='PENDING').length,240);
 console.log(JSON.stringify({scenario:'synthetic double capacity',active:1200,pollBatch:240,ms:Math.round(performance.now()-start)}));
});

test('concurrent creates retry an occupied manual index without replacing its reservation', async () => {
 const f=pairingV2Fixture();
 const send=f.db.send;
 let contested;
 f.db.send=async command=>{
  const index=command.input.TransactItems?.find(op=>op.Put?.Item.pk.startsWith('PAIR_V2_MANUAL#'))?.Put;
  if(index&&!contested){
   contested={...index.Item,requestId:'competing-request'};
   f.save(f.T,contested);
  }
  return send(command);
 };
 const requests=await Promise.all([f.create(),f.create()]);
 assert.ok(contested);
 assert.equal(f.data.get(f.T+'|'+contested.pk+'|'+contested.sk).requestId,'competing-request');
 assert.equal(new Set(requests.map(request=>request.manual)).size,2);
 for(const request of requests) assert.ok(await f.review(request,'MANUAL'));
});

test('pairing secrets cannot be used with a different request or branch', async () => {
 const f=pairingV2Fixture();
 const [request,other]=await Promise.all([f.create(),f.create()]);
 const review=await f.review(request);
 await assert.rejects(f.manage('owner',{action:'approve_pairing_v2',...review,
  businessId:'different-branch',confirmed:true,name:'Wrong branch'}));
 await f.approve(review);
 await assert.rejects(f.call('claim',{...f.proof(request),requestId:other.requestId,
  confirmed:true,approvalVersion:2}),/PAIRING_UNAVAILABLE/);
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
 const claimed=await f.call('claim',{...f.proof(request),confirmed:true,approvalVersion:2});
 assert.equal(claimed.businessId,'b');
});

test('an old device with no type stays shared on reception', async () => {
 const f=pairingV2Fixture();
 const existing=await paired(f);
 const row=[...f.data.values()].find(item=>item.sk==='DEVICE#'+existing.device.deviceId);
 assert.equal(row.kind,undefined);
 const reception=await f.runtime(existing.deviceToken,{action:'reception'});
 assert.equal(reception.businessName,'Branch');
 assert.equal(reception.device.kind,'SHARED');

});

test('replacing one pairing request invalidates both of its codes and leaves another pending',async()=>{
 const f=pairingV2Fixture();
 const [old,independent]=await Promise.all([f.create(),f.create()]);
 await f.call('cancel',f.proof(old));
 const replacement=await f.create();
 for(const method of ['QR','MANUAL']) await assert.rejects(f.review(old,method),/PAIRING_UNAVAILABLE/);
 assert.equal((await f.call('status',f.proof(independent))).state,'PENDING');
 assert.equal((await f.call('status',f.proof(replacement))).state,'PENDING');
});

function localPairingGateway(f) {
 const module={exports:{}};
 class LocalClient {}
 vm.runInNewContext(fs.readFileSync(
  __dirname+'/../functions/auth/unified_auth_handler.js','utf8'),{
  module,console:{log(){},error(){}},require(name){
   switch(name){
    case '@aws-sdk/client-cognito-identity-provider':
     return {CognitoIdentityProviderClient:LocalClient};
    case '@aws-sdk/client-dynamodb':
     return {DynamoDBClient:LocalClient};
    case '@aws-sdk/lib-dynamodb':
     return {DynamoDBDocumentClient:{from:()=>f.db}};
    case './websocket_service':
     return {};
    case './branch_devices':
     return f.api;
    default:
     throw Error('Unexpected dependency '+name);
   }
  }
 });
 return (path,input,headers={})=>module.exports.handler({
  httpMethod:'POST',path,headers,body:JSON.stringify(input),
  requestContext:{stage:'staging',identity:{sourceIp:'192.0.2.1'}},
 });
}

test('gateway rejects client-selected device and branch identifiers and isolates the legacy contract',async()=>{
 const f=pairingV2Fixture();
 const gateway=localPairingGateway(f);
 const existing=await paired(f);
 const created=await gateway('/auth/device-pairing/v2/create',{
  createSecret:crypto.randomBytes(32).toString('base64url'),
 });
 assert.equal(created.statusCode,200);
 const request=JSON.parse(created.body);
 const proof=f.proof(request);
 const claim={...proof,confirmed:true,approvalVersion:2};
 const legacy=await gateway('/auth/device-activation',{pairingCode:request.manual});
 assert.equal(legacy.statusCode,400);
 for(const extra of [{deviceId:existing.device.deviceId},{businessId:'b'}]){
  const rejected=await gateway('/auth/device-pairing/v2/claim',{...claim,...extra});
  assert.equal(JSON.parse(rejected.body).code,'INVALID_DEVICE_REQUEST');
 }
 const wrongRequest=await gateway('/auth/device-pairing/v2/claim',{
  ...claim,requestId:crypto.randomUUID(),
 });
 assert.notEqual(wrongRequest.statusCode,200);
 const pending=await gateway('/auth/device-pairing/v2/status',proof);
 assert.equal(JSON.parse(pending.body).state,'PENDING');
 const reception=await gateway('/branch-device',{action:'reception'},{
  Authorization:'Bearer '+existing.deviceToken,
 });
 assert.equal(JSON.parse(reception.body).device.deviceId,existing.device.deviceId);
 await f.approve(await f.review(request));
 const accepted=await gateway('/auth/device-pairing/v2/claim',claim);
 assert.equal(accepted.statusCode,200);
 assert.notEqual(JSON.parse(accepted.body).device.deviceId,existing.device.deviceId);
});

test('disabled branch rejects owner approval and device claim across the pairing lifecycle',async()=>{
 const f=pairingV2Fixture();
 const request=await f.create();
 const review=await f.review(request);
 const setStatus=status=>f.save('WhizzMerchants_Businesses',{
  businessId:'b',ownerId:'owner',cognitoUserId:'owner',status,businessName:'Branch',
 });
 setStatus('suspended');
 await assert.rejects(f.approve(review));
 setStatus('approved');
 await f.approve(review);
 setStatus('suspended');
 const result=await localPairingGateway(f)('/auth/device-pairing/v2/claim',{
  ...f.proof(request),confirmed:true,approvalVersion:2,
 });
 assert.notEqual(result.statusCode,200);
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('DEVICE#')));
});

test('renewal racing with owner revocation cannot restore the device or invalidate the owner session',async()=>{
 const f=pairingV2Fixture();
 const existing=await paired(f);
 const row=[...f.data.values()].find(item=>item.sk==='DEVICE#'+existing.device.deviceId);
 f.save(f.T,{...row,expiresAt:Math.floor(Date.now()/1000)+86400});
 const send=f.db.send;
 let notify;
 const renewalReady=new Promise(resolve=>{notify=resolve;});
 let resume;
 const renewalPaused=new Promise(resolve=>{resume=resolve;});
 f.db.send=async command=>{
  if(command.input.TransactItems?.some(op=>
   op.Put?.Item.sk===row.sk && op.Put?.ExpressionAttributeValues?.[':previous'])){
   notify();
   await renewalPaused;
  }
  return send(command);
 };
 const renewal=f.runtime(existing.deviceToken,{action:'renew_device'});
 await renewalReady;
 try{
  await f.manage('owner',{action:'revoke_device',businessId:'b',
   deviceId:row.deviceId,baseVersion:row.version});
 }finally{resume();}
 await assert.rejects(renewal,/DEVICE_REVOKED/);
 await assert.rejects(f.runtime(existing.deviceToken,{action:'reception'}),/DEVICE_REVOKED/);
 const next=await f.create();
 assert.ok(await f.review(next));
});

test('gateway retries a lost claim response and rejects recovery after pairing expiry',async()=>{
 const f=pairingV2Fixture();
 const gateway=localPairingGateway(f);
 const request=await f.create();
 await f.approve(await f.review(request));
 const claim={...f.proof(request),confirmed:true,approvalVersion:2};
 const first=await gateway('/auth/device-pairing/v2/claim',claim);
 assert.equal(first.statusCode,200);
 const recovered=await gateway('/auth/device-pairing/v2/claim',claim);
 assert.equal(recovered.statusCode,200);
 const active=JSON.parse(first.body);
 assert.equal(JSON.parse(recovered.body).deviceToken,active.deviceToken);
 const record=[...f.data.values()].find(row=>row.pk==='PAIR_V2#'+request.requestId);
 assert.equal(record.state,'ACTIVATED');
 f.save(f.T,{...record,expiresAt:Math.floor(Date.now()/1000)-1});
 const refused=await gateway('/auth/device-pairing/v2/claim',claim);
 assert.notEqual(refused.statusCode,200);
 assert.equal((await f.runtime(active.deviceToken,{action:'reception'})).device.deviceId,
  active.device.deviceId);
 assert.equal([...f.data.values()].filter(row=>row.sk?.startsWith('DEVICE#')).length,1);
});

function staffActivationFixture(f, subjectId='new-employee') {
 const policy=require('./staff-policy-fixture.cjs')(f.cmd,'LEGACY');
 function load(file,dependencies) {
  const module={exports:{}};
  vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/'+file,'utf8'),{
   module,Date,Buffer,process:{env:{COGNITO_CLIENT_ID:'local-only'}},
   require:name=>name in dependencies?dependencies[name]:require(name),
  });
  return module.exports;
 }
 const staff=load('branch_staff.js',{'@aws-sdk/lib-dynamodb':f.cmd,'./staff_policy_access':policy});
 const cognitoCommands={};
 for(const name of ['InitiateAuthCommand','RespondToAuthChallengeCommand','GetUserCommand']){
  cognitoCommands[name]=class{constructor(input){this.name=name;this.input=input;}};
 }
 const calls=[];
 const cognito={send:async command=>{
  calls.push(command);
  if(command.name==='InitiateAuthCommand')return {ChallengeName:'CUSTOM_CHALLENGE',Session:'test-session-'+calls.length};
  if(command.name==='RespondToAuthChallengeCommand'){
   return command.input.ChallengeResponses.ANSWER==='654321'
    ? {AuthenticationResult:{AccessToken:'test-cognito-token-never-returned'}}
    : {Session:'test-retry-'+calls.length};
  }
  return {UserAttributes:[{Name:'sub',Value:subjectId},
   {Name:'phone_number',Value:'+9647811111111'},{Name:'phone_number_verified',Value:'true'}]};
 }};
 const api=load('staff_activation.js',{
  './branch_devices':f.api,'./branch_staff':staff,'./staff_policy_access':policy,
  './person_onboarding':{phone:value=>value},'@aws-sdk/lib-dynamodb':f.cmd,
  '@aws-sdk/client-cognito-identity-provider':cognitoCommands,
 });
 const run=(device,input)=>api.run({db:f.db,cognito},{httpMethod:'POST',headers:{Authorization:'Bearer '+device.deviceToken}},input);
 const invite={pk:'BRANCH#b',sk:'INVITE#11111111-1111-4111-8111-111111111111',businessId:'b',
  requestId:'11111111-1111-4111-8111-111111111111',ownerId:'owner',displayName:'Operator',
  phoneNumber:'+9647811111111',version:1,status:'PENDING',role:'RECEPTION',
  extraPermissions:[],expiresAt:Math.floor(Date.now()/1000)+300};
 f.save(f.T,invite);
 f.save(f.T,{pk:'PERSON#new-employee',sk:'PROFILE',name:'Personal profile',subjectId:'new-employee',phoneNumber:invite.phoneNumber});
 return {run,invite,calls,start:{action:'staff_activation_start',requestId:invite.requestId,assignmentVersion:1}};
}

test('staff activation requires explicit acceptance, then sets initial PIN without returning Cognito tokens',async()=>{
 const f=fixture(),d=await paired(f),a=staffActivationFixture(f);
 const roster=await f.runtime(d.deviceToken,{action:'reception',includePendingAssignments:true,operatorRosterV2:true,storeOnly:true});
 assert.equal(roster.assignments.length,1);
 assert.equal(roster.staff[0].subjectId,undefined);
 assert.equal(roster.assignments[0].phoneNumber,undefined);
 assert.equal(a.calls.length,0);
 const first=await a.run(d,a.start);
 assert.equal(a.calls[0].input.AuthParameters.USERNAME,a.invite.phoneNumber);
 assert.ok(!first.maskedPhone.includes(a.invite.phoneNumber));
 await assert.rejects(a.run(d,{action:'staff_activation_accept',session:first.session}),/STAFF_ACTIVATION_EXPIRED/);
 const wrong=await a.run(d,{action:'staff_activation_verify',session:first.session,code:'123456'});
 assert.equal(wrong.verified,false);
 await assert.rejects(a.run(d,{action:'staff_activation_verify',session:first.session,code:'654321'}),/INVALID_CODE/);
 const verified=await a.run(d,{action:'staff_activation_verify',session:wrong.session,code:'654321'});
 assert.equal(verified.verified,true);
 assert.ok(!JSON.stringify(verified).includes('test-cognito-token'));
 assert.ok(![...f.data.values()].some(row=>row.sk==='MEMBER#new-employee'));
 const accepted=await a.run(d,{action:'staff_activation_accept',session:wrong.session});
 assert.equal(accepted.accepted,true);
 assert.equal(accepted.pinReady,false);
 assert.equal((await a.run(d,{action:'staff_activation_accept',session:wrong.session})).pinReady,false);
 assert.equal((await a.run(d,{action:'staff_activation_pin',session:wrong.session,pin:'045678'})).pinReady,true);
 const ready=await f.runtime(d.deviceToken,{action:'reception',storeOnly:true,includePendingAssignments:true,operatorRosterV2:true});
 assert.equal(ready.assignments.length,0);
 const employee=ready.staff.find(row=>row.displayName==='Operator');
 assert.equal(employee.pinReady,true);
 assert.ok((await f.runtime(d.deviceToken,{action:'unlock',operatorRef:employee.operatorRef,storeOnly:true,pin:'045678'})).staffSession);
 const pin=[...f.data.values()].find(row=>row.sk==='PIN#new-employee');
 await a.run(d,{action:'staff_activation_pin',session:wrong.session,pin:'999999'});
 assert.equal([...f.data.values()].find(row=>row.sk==='PIN#new-employee').version,pin.version);
});

test('staff activation proof cannot cross devices or survive a changed assignment',async()=>{
 const f=fixture(),d=await paired(f),other=await paired(f),a=staffActivationFixture(f);
 await assert.rejects(a.run(d,{...a.start,phoneNumber:'+9647800000000'}),/INVALID_STAFF_REQUEST/);
 const started=await a.run(d,a.start);
 await assert.rejects(a.run(other,{action:'staff_activation_verify',session:started.session,code:'654321'}),/STAFF_ACTIVATION_EXPIRED/);
 await a.run(d,{action:'staff_activation_verify',session:started.session,code:'654321'});
 f.save(f.T,{...a.invite,status:'CANCELLED',version:2});
 await assert.rejects(a.run(d,{action:'staff_activation_accept',session:started.session}),/INVITATION_EXPIRED_OR_CHANGED/);
 assert.ok(![...f.data.values()].some(row=>row.sk==='MEMBER#new-employee'));
});

test('a scoped initial PIN for an active employee needs OTP but no new assignment or membership',async()=>{
 const f=fixture(),d=await paired(f),a=staffActivationFixture(f);
 f.save(f.T,{pk:'BRANCH#b',sk:'MEMBER#new-employee',businessId:'b',ownerId:'owner',
  subjectId:'new-employee',membershipId:'b#new-employee',role:'RECEPTION',version:7,
  status:'ACTIVE',extraPermissions:[],displayName:'Existing operator'});
 const roster=await f.runtime(d.deviceToken,{action:'reception',operatorRosterV2:true,storeOnly:true});
 const operator=roster.staff.find(row=>row.displayName==='Existing operator');
 const {session}=await a.run(d,{action:'staff_activation_start',operatorRef:operator.operatorRef});
 const verified=await a.run(d,{action:'staff_activation_verify',session,code:'654321'});
 assert.equal(verified.accepted,true);
 assert.equal(verified.pinReady,false);
 assert.equal((await a.run(d,{action:'staff_activation_pin',session,pin:'045678'})).pinReady,true);
 const member=[...f.data.values()].find(row=>row.sk==='MEMBER#new-employee');
 assert.equal(member.version,7);
 assert.equal(member.membershipId,'b#new-employee');
 assert.equal([...f.data.values()].find(row=>row.sk==='INVITE#'+a.invite.requestId).status,'PENDING');
});

test('shared owner setup uses verified ownership and establishes only a branch PIN',async()=>{
 const f=fixture(),d=await paired(f),a=staffActivationFixture(f,'owner');
 f.save(f.T,{pk:'PERSON#owner',sk:'PROFILE',subjectId:'owner',name:'Owner',phoneNumber:a.invite.phoneNumber});
 const options={action:'reception',includeOwner:true,operatorRosterV2:true,storeOnly:true};
 const {owner}=await f.runtime(d.deviceToken,options);
 assert.equal(owner.displayName,'Owner');
 assert.equal(owner.pinReady,false);
 assert.equal(owner.subjectId,undefined);
 const start={action:'owner_setup_start',operatorRef:owner.operatorRef};
 await assert.rejects(a.run(d,{...start,operatorRef:'forged'}),/OWNER_REQUIRED/);
 const {session,maskedPhone}=await a.run(d,start);
 assert.equal(maskedPhone.slice(-4),'1111');
 assert.equal(a.calls[0].input.AuthParameters.USERNAME,a.invite.phoneNumber);
 await assert.rejects(a.run(d,{action:'staff_activation_verify',session,code:'654321'}),/STAFF_ACTIVATION_EXPIRED/);
 const confirm={action:'owner_setup_pin',session,pin:'045678'};
 await assert.rejects(a.run(d,confirm),/STAFF_ACTIVATION_EXPIRED/);
 const verified=await a.run(d,{action:'owner_setup_verify',session,code:'654321'});
 assert.equal(verified.verified,true);
 assert.ok(!JSON.stringify(verified).includes('test-cognito-token'));
 const next=await paired(f);
 await assert.rejects(a.run(next,confirm),/STAFF_ACTIVATION_EXPIRED/);
 assert.equal((await a.run(d,confirm)).pinReady,true);
 assert.equal((await a.run(d,{...confirm,pin:'111111'})).pinReady,true);
 assert.equal((await a.run(d,start)).pinReady,true);
 assert.ok(![...f.data.values()].some(row=>row.sk==='MEMBER#owner'));
 assert.equal((await f.runtime(d.deviceToken,options)).owner.pinReady,true);
 const {staffSession}=await f.runtime(d.deviceToken,{action:'unlock',operatorRef:owner.operatorRef,pin:'045678',storeOnly:true});
 assert.ok(staffSession);
 await assert.rejects(f.api.employeeAccess(f.db,{headers:{'X-Staff-Session':staffSession}},
  await f.api.reception(f.db,d.deviceToken)),/PERMISSION_REQUIRED/);
 f.save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'other',cognitoUserId:'other',status:'approved'});
 await assert.rejects(a.run(d,confirm),/DEVICE_REVOKED/);
 await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},staffSession),/DEVICE_REVOKED/);
});

test('PIN recovery is scoped, consumes its proof, and revokes only the affected login',async()=>{
 const f=fixture(),d=await paired(f),a=staffActivationFixture(f,'owner');
 f.save(f.T,{pk:'PERSON#owner',sk:'PROFILE',subjectId:'owner',name:'Owner',phoneNumber:a.invite.phoneNumber});
 await f.manage('owner',{action:'set_pin',businessId:'b',deviceToken:d.deviceToken,pin:'045678',ownerSetup:true});
 const {owner}=await f.runtime(d.deviceToken,{action:'reception',includeOwner:true,operatorRosterV2:true,storeOnly:true});
 const login=pin=>f.runtime(d.deviceToken,{action:'unlock',operatorRef:owner.operatorRef,storeOnly:true,pin});
 const old=await login('045678');
 const {session}=await a.run(d,{action:'pin_recovery_owner_start',operatorRef:owner.operatorRef});
 const save={action:'pin_recovery_owner_pin',session,pin:'056789'};
 await assert.rejects(a.run(d,save),/STAFF_ACTIVATION_EXPIRED/);
 await assert.rejects(a.run(d,{action:'owner_setup_verify',session,code:'654321'}),/STAFF_ACTIVATION_EXPIRED/);
 assert.equal((await a.run(d,{action:'pin_recovery_owner_verify',session,code:'654321'})).verified,true);
 assert.equal((await a.run(d,save)).pinReady,true);
 assert.equal((await a.run(d,{...save,pin:'999999'})).pinReady,true);
 await assert.rejects(f.runtime(d.deviceToken,{action:'profile'},old.staffSession),/SESSION_REVOKED/);
 await assert.rejects(login('045678'),/INVALID_PIN/);
 assert.ok((await login('056789')).staffSession);
});

test('disabled central printing does not expose administrative print policy', async () => {
 const f=fixture('LEGACY','DISABLED');
 for(const action of ['read_print_policy','save_print_policy']){
  await assert.rejects(f.manage('owner',{action,businessId:'b'}),/CENTRAL_PRINT_NOT_ENABLED/);
 }
 assert.ok(![...f.data.values()].some(row=>row.sk==='PRINT_POLICY'));
});

test('operator can explicitly reprint on their configured secondary device without letting its automatic worker claim',async()=>{
 const f=fixture('LEGACY','PREVIEW'),source=await unlocked(f),primary=await paired(f);
 const printers=[{id:'same-kitchen',name:'Kitchen',type:'kitchen'}];
 for(const device of [source,primary])await f.runtime(device.deviceToken,{action:'publish_print_catalog',printers});
 await f.manage('owner',{action:'save_print_policy',businessId:'b',baseVersion:0,deviceId:primary.device.deviceId,
  automatic:true,receipts:{kitchen:1,customer:0},targets:{kitchen:'same-kitchen'}});
 let item='Original item';
 const send=f.db.send;
 f.db.send=command=>command.name==='GetCommand'&&command.input.TableName==='WizzOrders'
  ? Promise.resolve({Item:{businessId:'b',status:'confirmed',items:[{name:item,quantity:1}]}}):send(command);
 const request={action:'request_print_jobs',requestId:crypto.randomUUID(),orderId:'one',receiptType:'kitchen',reprint:true,localExecution:true};
 const jobs=await f.runtime(source.deviceToken,request,source.staffSession);
 assert.deepEqual(await f.runtime(source.deviceToken,request,source.staffSession),jobs);
 const claim={action:'claim_manual_print_job',jobId:jobs.jobs[0]};
 assert.equal((await f.runtime(primary.deviceToken,{action:'claim_print_job'})).job,null);
 await assert.rejects(f.runtime(source.deviceToken,claim),/SESSION_REVOKED/);
 item='Later edit';
 const {job}=await f.runtime(source.deviceToken,claim,source.staffSession);
 assert.equal(job.order.items[0].name,'Original item');
 const verify={action:'verify_manual_print_claim',jobId:job.jobId,claimId:job.claimId};
 assert.equal((await f.runtime(source.deviceToken,verify,source.staffSession)).authorized,true);
 await f.runtime(source.deviceToken,{action:'lock'},source.staffSession);
 await assert.rejects(f.runtime(source.deviceToken,verify,source.staffSession),/SESSION_REVOKED/);
});

test('unverified legacy fleet cannot enable central automatic printing',async()=>{
 const f=fixture('LEGACY','PREVIEW',false,undefined,''),device=await paired(f);
 await f.runtime(device.deviceToken,{action:'publish_print_catalog',printers:[{id:'k',name:'Kitchen',type:'kitchen'}]});
 await f.manage('owner',{action:'save_print_policy',businessId:'b',baseVersion:0,
  deviceId:device.device.deviceId,automatic:true,receipts:{kitchen:1,customer:0},targets:{kitchen:'k'}});
 await assert.rejects(f.manage('owner',{action:'set_print_mode',businessId:'b',baseVersion:1,
  mode:'CENTRAL',legacyPrintingDisabled:true}),/PRINT_FLEET_NOT_VERIFIED/);
});

test('reception Gateway distinguishes device revocation from a datastore outage', async () => {
 const f = fixture(), d = await paired(f);
 const event = {
  authorizationToken: 'Bearer ' + d.deviceToken,
  methodArn: 'arn:aws:execute-api:us-east-1:123456789012:api/staging/POST/branch-device',
 };
 const allowed = await f.api.authorizer(f.db, event);
 assert.equal(allowed.policyDocument.Statement[0].Effect, 'Allow');
 await f.manage('owner', {
  action: 'revoke_device', businessId: 'b', deviceId: d.device.deviceId,
  baseVersion: d.device.version,
 });
 const denied = await f.api.authorizer(f.db, event);
 assert.equal(denied.policyDocument.Statement[0].Effect, 'Deny');
 assert.equal(denied.policyDocument.Statement[0].Resource, event.methodArn);
 await assert.rejects(f.api.authorizer({
  async send() { throw Error('datastore unavailable'); },
 }, event), /datastore unavailable/);
});

test('recent sign-in authorizes one personal enrollment and still requires owner PIN for tasks',async()=>{
 const f=fixture();
 const ctx={db:f.db,sub:'owner',identity:{claims:{auth_time:Math.floor(Date.now()/1000)}}};
 const bind=(changes={})=>f.api.bindPersonalFromSignIn({...ctx,...changes},'b','Owner phone','test-installation');
 await assert.rejects(bind({sub:'employee'}),/OWNER_REQUIRED/);
 await assert.rejects(bind({identity:{claims:{auth_time:ctx.identity.claims.auth_time-301}}}),/RECENT_SIGN_IN_REQUIRED/);
 const results=await Promise.allSettled([bind(),bind()]);
 assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
 const {device,deviceToken}=results.find(r=>r.status==='fulfilled').value;
 assert.equal(device.kind,'PERSONAL');
 await assert.rejects(f.runtime(deviceToken,{action:'unlock',subjectId:'owner',pin:'123456'}));
 await f.manage('owner',{action:'revoke_device',businessId:'b',deviceId:device.deviceId,baseVersion:device.version});
 await assert.rejects(bind(),/VERSION_OR_STATE_CONFLICT/);
});
