const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
function fixture(mode='LEGACY'){const data=new Map(),calls=[];const classes={};for(const n of ['GetCommand','QueryCommand','TransactWriteCommand'])classes[n]=class{constructor(input){this.name=n;this.input=input;}};const module={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/branch_staff.js','utf8'),{module,Date,Buffer,process:{env:{ENVIRONMENT:'staging'}},require:n=>n==='../shared/offer-spending-delegation'?require('../functions/shared/offer-spending-delegation'):n==='./staff_activity_query'?require('../functions/auth/staff_activity_query'):n==='./staff_policy_access'?require('./staff-policy-fixture.cjs')(classes,mode):n.startsWith('node:')?require(n):classes});const key=(t,k)=>t+'|'+JSON.stringify(k);const save=(t,i)=>data.set(key(t,i.pk?{pk:i.pk,sk:i.sk}:{businessId:i.businessId}),structuredClone(i));
 save('WhizzMerchants_Businesses',{businessId:'b',ownerId:'owner',cognitoUserId:'owner',status:'approved',businessName:'Branch'});save('staging-MerchantPlatform',{pk:'PERSON#employee',sk:'PROFILE',name:'Employee',subjectId:'employee',version:1});
 const db={send:async c=>{calls.push(c);const x=c.input;if((c.name||c.constructor.name)==='GetCommand')return {Item:data.get(key(x.TableName,x.Key))};if(c.name==='QueryCommand')return {Items:[...data.entries()].filter(([k,v])=>k.startsWith(x.TableName+'|')&&v.pk===x.ExpressionAttributeValues[':p']&&v.sk.startsWith(x.ExpressionAttributeValues[':s']||'')).map(([,v])=>v)};
 for(const op of x.TransactItems){if(op.Put){const prev=data.get(key(op.Put.TableName,{pk:op.Put.Item.pk,sk:op.Put.Item.sk}));if(op.Put.ConditionExpression==='attribute_not_exists(pk)'?!!prev:op.Put.ExpressionAttributeValues&&'#v' in (op.Put.ExpressionAttributeNames||{})?prev?.version!==op.Put.ExpressionAttributeValues[':v']:false)throw Object.assign(Error(),{name:'TransactionCanceledException'});}if(op.ConditionCheck){const v=data.get(key(op.ConditionCheck.TableName,op.ConditionCheck.Key));if(op.ConditionCheck.TableName==='staging-AccountDeletion'&&v)throw Object.assign(Error(),{name:'TransactionCanceledException'});}}
 for(const op of x.TransactItems){if(op.Put)save(op.Put.TableName,op.Put.Item);if(op.Delete)data.delete(key(op.Delete.TableName,op.Delete.Key));}return {};}};
 const run=(sub,input,view,verified=true)=>module.exports.route({db,sub,identity:{user:{UserAttributes:[{Name:'sub',Value:sub},{Name:'phone_number_verified',Value:String(verified)},{Name:'phone_number',Value:sub==='owner'?'+9647800000000':sub==='employee'?'+9647811111111':'+9647822222222'}]}},phone:x=>x},{httpMethod:view?'GET':'POST',queryStringParameters:view},input||{});
 return {run,save,data,calls,db,api:module.exports};}
const id='11111111-1111-4111-8111-111111111111';const invitation={action:'invite',businessId:'b',requestId:id,phoneNumber:'+9647811111111',role:'MANAGER',extraPermissions:[]};
test('inviting does not look up user identity, grants no membership, and retries are idempotent',async()=>{const f=fixture();await f.run('owner',invitation);await f.run('owner',invitation);assert.equal(f.calls.filter(c=>c.name==='TransactWriteCommand').length,1);assert.ok(![...f.data.values()].some(x=>x.sk==='MEMBER#employee'));assert.ok(f.calls.every(c=>c.name!=='GetCommand'||c.input.Key.sk!=='PROFILE'));await assert.rejects(f.run('owner',{...invitation,role:'RECEPTION'}),/REQUEST_ID_CONFLICT/);});
test('only targeted live phone sees and accepts invitation, never a forged subject',async()=>{const f=fixture();await f.run('owner',invitation);assert.equal((await f.run('other',null,{view:'invitations'})).items.length,0);await assert.rejects(f.run('other',{action:'accept',businessId:'b',requestId:id,baseVersion:1}),/INVITATION_UNAVAILABLE/);const list=await f.run('employee',null,{view:'invitations'});assert.equal(list.items.length,1);assert.equal(list.items[0].phoneNumber,undefined);const r=await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});assert.equal(r.membership.subjectId,'employee');assert.equal(r.membership.version,1);const tx=f.calls.at(-1).input.TransactItems;assert.ok(tx.some(x=>x.ConditionCheck?.Key.pk==='ACCOUNT_LIFECYCLE#MERCHANT#owner'));assert.ok(tx.some(x=>x.ConditionCheck?.Key.pk==='ACCOUNT_LIFECYCLE#MERCHANT#employee'));});
test('cancelled invitation cannot activate employee and foreign owner cannot manage branch',async()=>{const f=fixture();await f.run('owner',invitation);await f.run('owner',{action:'cancel',businessId:'b',requestId:id,baseVersion:1});await assert.rejects(f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1}),/INVITATION_EXPIRED_OR_CHANGED/);await assert.rejects(f.run('other',invitation),/OWNER_REQUIRED/);});
test('revocation hides membership immediately and old revoke cannot revoke a rejoined generation',async()=>{const f=fixture();await f.run('owner',invitation);await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});await f.run('owner',{action:'revoke',businessId:'b',subjectId:'employee',baseVersion:1});assert.equal((await f.run('employee',null,{view:'memberships'})).items.length,0);const next={...invitation,requestId:'22222222-2222-4222-8222-222222222222'};await f.run('owner',next);const r=await f.run('employee',{action:'accept',businessId:'b',requestId:next.requestId,baseVersion:1});assert.equal(r.membership.version,3);await assert.rejects(f.run('owner',{action:'revoke',businessId:'b',subjectId:'employee',baseVersion:1}),/VERSION_OR_STATE_CONFLICT/);assert.equal((await f.run('employee',null,{view:'memberships'})).items.length,1);});
test('owner-only roles, transfer privileges and self invitation cannot be granted',async()=>{for(const patch of [{role:'OWNER'},{extraPermissions:['finance.transfer']},{phoneNumber:'+9647800000000'}]){const f=fixture();await assert.rejects(f.run('owner',{...invitation,...patch}));assert.ok(!f.calls.some(c=>c.name==='TransactWriteCommand'));}});
test('closing person prevents acceptance atomically',async()=>{const f=fixture();await f.run('owner',invitation);f.save('staging-AccountDeletion',{pk:'ACCOUNT_LIFECYCLE#MERCHANT#employee',sk:'META'});await assert.rejects(f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1}),/VERSION_OR_STATE_CONFLICT/);assert.ok(![...f.data.values()].some(x=>x.sk==='MEMBER#employee'));});
test('duplicate pending invitation is rejected and replaying accepted invite after revocation never restores access',async()=>{const f=fixture();await f.run('owner',invitation);await assert.rejects(f.run('owner',{...invitation,requestId:'22222222-2222-4222-8222-222222222222'}),/INVITATION_ALREADY_PENDING/);await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});await f.run('owner',{action:'revoke',businessId:'b',subjectId:'employee',baseVersion:1});const r=await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});assert.equal(r.membership.status,'REVOKED');assert.equal((await f.run('employee',null,{view:'memberships'})).items.length,0);});

test('owner list reads persisted invitations without an empty sort key operand',async()=>{const f=fixture();await f.run('owner',invitation);const result=await f.run('owner',null,{businessId:'b'});assert.equal(result.invitations.length,1);assert.equal(result.invitations[0].status,'PENDING');const q=f.calls.find(c=>c.name==='QueryCommand').input;assert.equal(q.KeyConditionExpression,'pk=:p AND begins_with(sk,:s)');assert.equal(Object.values(q.ExpressionAttributeValues).includes(''),false);assert.equal(q.ConsistentRead,true);});
test('personal ownership never enters the employee membership list',async()=>{const f=fixture();f.save('WhizzMerchants_Businesses',{businessId:'owned-by-employee',ownerId:'employee',cognitoUserId:'employee',status:'approved',businessName:'Personal ownership'});await f.run('owner',invitation);await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});const result=await f.run('employee',null,{view:'memberships'});assert.equal(result.items.length,1);assert.equal(result.items[0].businessId,'b');assert.equal(result.items[0].operationalAccessReady,false);assert.equal(result.items.some(m=>m.businessId==='owned-by-employee'),false);});

const centralPolicy=()=>({pk:'OPERATIONAL_SETTINGS#MERCHANT_STAFF_PERMISSIONS',sk:'CURRENT',version:1,enabledPermissions:['branch.read','orders.read','orders.accept','orders.reject','orders.prepare','orders.ready'],roles:[{id:'custom_receiver',nameAr:'استقبال مخصص',nameEn:'Custom receiver',version:1,enabled:true,description:'',order:0,permissions:['branch.read','orders.read','orders.accept','orders.reject','orders.prepare','orders.ready']}]});
const explicitInvite=()=>({action:'invite',businessId:'b',requestId:id,phoneNumber:'+9647811111111',grant:{roleId:'custom_receiver',expectedPolicyVersion:1}});
test('owner reads a central projection and saves explicit grants with policy and membership fences',async()=>{const f=fixture();f.save('staging-PlatformStaff',{...centralPolicy(),updatedBy:'secret-platform-actor',reason:'private'});const result=await f.run('owner',null,{businessId:'b',view:'policy'});assert.equal(result.policy.version,1);assert.equal(result.policy.updatedBy,undefined);assert.equal(result.policy.reason,undefined);await assert.rejects(f.run('other',null,{businessId:'b',view:'policy'}),/OWNER_REQUIRED/);const i=await f.run('owner',explicitInvite());assert.equal(i.invitation.permissionSchema,2);assert.deepEqual(Array.from(i.invitation.grant.permissions),['branch.read','orders.accept','orders.prepare','orders.read','orders.ready','orders.reject']);assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.TableName==='staging-PlatformStaff'&&x.ConditionCheck.ExpressionAttributeValues[':v']===1));const accepted=await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});assert.equal(accepted.membership.grant.roleId,'custom_receiver');assert.equal(accepted.membership.grant.roleVersion,1);assert.deepEqual(Array.from(accepted.membership.grant.branchIds),['b']);assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.TableName==='staging-PlatformStaff'));});
test('central changes invalidate pending explicit grants; unknown, financial and ambiguous requests never invite',async()=>{for(const change of [r=>r.grant.selectedPermissions=['branch.read','orders.read','orders.accept'],r=>r.grant.selectedPermissions=['unknown'],r=>r.grant.expectedPolicyVersion=2,r=>r.role='MANAGER']){const f=fixture();f.save('staging-PlatformStaff',centralPolicy());const r=explicitInvite();change(r);await assert.rejects(f.run('owner',r));assert.equal(f.calls.some(c=>c.name==='TransactWriteCommand'),false);}const f=fixture();f.save('staging-PlatformStaff',centralPolicy());await f.run('owner',explicitInvite());f.save('staging-PlatformStaff',{...centralPolicy(),version:2});await assert.rejects(f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1}),/POLICY_VERSION_CONFLICT/);assert.ok(![...f.data.values()].some(x=>x.sk==='MEMBER#employee'));});
test('grant update replaces the explicit snapshot without role fallback or template expansion',async()=>{const f=fixture();f.save('staging-PlatformStaff',centralPolicy());await f.run('owner',explicitInvite());await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});await assert.rejects(f.run('owner',{action:'update',businessId:'b',subjectId:'employee',baseVersion:1,role:'MANAGER',extraPermissions:[]}),/EXPLICIT_STAFF_GRANT_REQUIRED/);const r=await f.run('owner',{action:'update',businessId:'b',subjectId:'employee',baseVersion:1,grant:{roleId:'custom_receiver',expectedPolicyVersion:1}});assert.equal(r.membership.version,2);assert.deepEqual(Array.from(r.membership.grant.permissions),centralPolicy().roles[0].permissions.sort());assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.Put?.Item.action==='UPDATE'));});
test('explicit grant cannot proceed when central policy is absent',async()=>{const f=fixture();await assert.rejects(f.run('owner',explicitInvite()),e=>e.status===503);assert.ok(!f.calls.some(c=>c.name==='TransactWriteCommand'));});
test('central activation rejects role-based creation/update but permits explicit grants and revocation',async()=>{const f=fixture('CENTRAL');f.save('staging-PlatformStaff',centralPolicy());await assert.rejects(f.run('owner',invitation),/EXPLICIT_STAFF_GRANT_REQUIRED/);await f.run('owner',explicitInvite());await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});await assert.rejects(f.run('owner',{action:'update',businessId:'b',subjectId:'employee',baseVersion:1,role:'MANAGER',extraPermissions:[]}),/EXPLICIT_STAFF_GRANT_REQUIRED/);await f.run('owner',{action:'revoke',businessId:'b',subjectId:'employee',baseVersion:1});assert.equal((await f.run('employee',null,{view:'memberships'})).items.length,0);});
test('legacy pending invitation is accepted as explicit supported rights under central activation',async()=>{const before=fixture();await before.run('owner',invitation);const f=fixture('CENTRAL');for(const row of before.data.values())if(row.pk)f.save('staging-MerchantPlatform',row);f.save('staging-PlatformStaff',centralPolicy());const r=await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});assert.equal(r.membership.permissionSchema,2);assert.equal(r.membership.role,'LEGACY_MANAGER');assert.ok(r.membership.grant.permissions.includes('orders.reject'));assert.ok(!r.membership.grant.permissions.includes('finance.transfer'));assert.ok(f.calls.at(-1).input.TransactItems.some(x=>x.ConditionCheck?.TableName==='staging-PlatformStaff'));});
test('invalid rollout mode fails closed instead of reopening legacy creation',async()=>{const f=fixture('CENTRA');await assert.rejects(f.run('owner',invitation),/STAFF_PERMISSION_MODE_INVALID/);assert.ok(!f.calls.some(c=>c.name==='TransactWriteCommand'));});

test('owner cannot split acceptance from rejection even through a custom role request',async()=>{const f=fixture();const policy=centralPolicy();policy.roles[0].permissions=['branch.read','orders.read','orders.accept'];f.save('staging-PlatformStaff',policy);await assert.rejects(f.run('owner',explicitInvite()),/ROLE_ORDER_BUNDLE_REQUIRED/);assert.equal(f.calls.some(c=>c.name==='TransactWriteCommand'),false);});

test('owner activity reads are scoped, projected, paged and guarded after the read',async()=>{const f=fixture();const row={pk:'BRANCH#b',sk:'STAFF_AUDIT#OPERATIONS#time#id',businessId:'b',ownerId:'owner',actorId:'employee',action:'MENU_PRODUCT_CREATED',createdAt:'2026-10-15T01:00:00Z',after:{name:'Product',price:100,pin:'secret'},token:'secret'};f.save('staging-MerchantPlatform',row);f.save('staging-MerchantPlatform',{...row,sk:row.sk+'2',actorId:'other'});const r=await f.run('owner',null,{view:'activity',businessId:'b',subjectId:'employee'});assert.equal(r.items.length,1);assert.equal(r.items[0].token,undefined);assert.equal(r.items[0].after.pin,undefined);const q=f.calls.find(c=>c.name==='QueryCommand').input;assert.equal(q.Limit,25);assert.equal(q.ScanIndexForward,false);assert.equal(q.ConsistentRead,true);assert.ok(f.calls.at(-1).input.TransactItems.some(o=>o.ConditionCheck?.TableName==='WhizzMerchants_Businesses'));await assert.rejects(f.run('employee',null,{view:'activity',businessId:'b'}),/OWNER_REQUIRED/);for(const cursor of ['garbage',Buffer.from(JSON.stringify({pk:'BRANCH#foreign',sk:row.sk,subjectId:'employee'})).toString('base64url')])await assert.rejects(f.run('owner',null,{view:'activity',businessId:'b',subjectId:'employee',cursor}),/INVALID_CURSOR/);});

const statusEvent=(patch={})=>({pk:'BRANCH#b',sk:'STAFF_AUDIT#OPERATIONS#2026-10-15#id',businessId:'b',ownerId:'owner',actorId:'employee',action:'BRANCH_STATUS_CHANGED',result:'SUCCEEDED',createdAt:'2026-10-15T01:00:00Z',before:{acceptingOrders:false,onlineStatus:'offline',operatingStatus:'OFFLINE',email:'private'},after:{acceptingOrders:true,onlineStatus:'online',operatingStatus:'AVAILABLE',pin:'private'},...patch});
test('status activity has its own projection and action filter without owner or secret fields',async()=>{const f=fixture();for(const row of [statusEvent(),statusEvent({sk:statusEvent().sk+'2',action:'MENU_PRODUCT_CREATED'}),statusEvent({sk:statusEvent().sk+'3',ownerId:'other'}),statusEvent({sk:statusEvent().sk+'4',actorId:'other'}),statusEvent({pk:'BRANCH#foreign',businessId:'foreign'})])f.save('staging-MerchantPlatform',row);const r=await f.run('owner',null,{view:'activity',businessId:'b',subjectId:'employee',action:'BRANCH_STATUS_CHANGED'});assert.equal(r.items.length,1);assert.equal(r.items[0].before.acceptingOrders,false);assert.equal(r.items[0].after.acceptingOrders,true);assert.equal(r.items[0].after.pin,undefined);assert.equal(r.items[0].before.email,undefined);assert.equal(r.items[0].ownerId,undefined);assert.equal(r.items[0].eventId,statusEvent().sk);const query=f.calls.find(c=>c.name==='QueryCommand').input;assert.equal(query.ExpressionAttributeValues[':selected'],'BRANCH_STATUS_CHANGED');assert.match(query.FilterExpression,/#act=:selected/);await assert.rejects(f.run('owner',null,{view:'activity',businessId:'b',action:'FINANCE_SECRET'}),/INVALID_STAFF_REQUEST/);});
test('activity cursor binds branch, employee and action, including an empty filtered page',async()=>{const f=fixture(),send=f.db.send;let pages=0;f.db.send=async c=>{if(c.name==='QueryCommand'){pages++;return pages===1?{Items:[],LastEvaluatedKey:{pk:'BRANCH#b',sk:statusEvent().sk}}:{Items:[statusEvent()]};}return send(c);};const scope={view:'activity',businessId:'b',subjectId:'employee',action:'BRANCH_STATUS_CHANGED'},first=await f.run('owner',null,scope);assert.equal(first.items.length,0);assert.ok(first.nextCursor);assert.equal((await f.run('owner',null,{...scope,cursor:first.nextCursor})).items.length,1);for(const patch of [{action:'MENU_PRODUCT_CREATED'},{subjectId:'other'},{action:undefined}])await assert.rejects(f.run('owner',null,{...scope,...patch,cursor:first.nextCursor}),/INVALID_CURSOR/);});
test('deletion after activity read withholds the result at the final guard',async()=>{const f=fixture(),send=f.db.send;f.save('staging-MerchantPlatform',statusEvent());f.db.send=async c=>{const result=await send(c);if(c.name==='QueryCommand')f.save('staging-AccountDeletion',{pk:'ACCOUNT_LIFECYCLE#MERCHANT#owner',sk:'META'});return result;};await assert.rejects(f.run('owner',null,{view:'activity',businessId:'b'}),/VERSION_OR_STATE_CONFLICT/);});

test('owner product edit activity exposes only safe before/after fields',async()=>{const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action:'MENU_PRODUCT_UPDATED',before:{name:'Old',price:100,ownerId:'secret'},after:{name:'New',price:200,token:'secret'}}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action:'MENU_PRODUCT_UPDATED'});assert.equal(r.items.length,1);assert.equal(r.items[0].before.name,'Old');assert.equal(r.items[0].after.price,200);assert.equal(r.items[0].after.token,undefined);assert.equal(r.items[0].before.ownerId,undefined);});

test('activity period uses the UTC sort-key range and exact entity reference',async()=>{const f=fixture();for(const [i,createdAt,entityId] of [[0,'2026-10-14T23:59:59.999Z','p'],[1,'2026-10-15T00:00:00.000Z','p'],[2,'2026-10-15T23:59:59.999Z','p'],[3,'2026-10-16T00:00:00.000Z','p'],[4,'2026-10-15T12:00:00.000Z','other']])f.save('staging-MerchantPlatform',statusEvent({sk:'STAFF_AUDIT#OPERATIONS#'+createdAt+'#'+i,createdAt,entityId}));const result=await f.run('owner',null,{view:'activity',businessId:'b',from:'2026-10-15',to:'2026-10-15',reference:'p'});assert.equal(result.items.length,2);const q=f.calls.find(c=>c.name==='QueryCommand').input;assert.equal(q.KeyConditionExpression,'pk=:p AND sk BETWEEN :startKey AND :endKey');assert.equal(q.ExpressionAttributeValues[':startKey'],'STAFF_AUDIT#OPERATIONS#2026-10-15T00:00:00.000Z');assert.equal(q.ExpressionAttributeValues[':endKey'],'STAFF_AUDIT#OPERATIONS#2026-10-16T00:00:00.000Z');assert.equal(q.ExpressionAttributeValues[':reference'],'p');assert.equal(q.ExpressionAttributeValues[':s'],undefined);assert.match(q.FilterExpression,/entityId=:reference/);assert.equal(q.Limit,25);});
test('invalid periods and references fail before querying activity',async()=>{for(const patch of [{from:'2026-02-30',to:'2026-03-01'},{from:'2026-10-15'},{from:'2026-10-16',to:'2026-10-15'},{from:'2026-10-15T00:00:00Z',to:'2026-10-16'},{reference:'p other'},{reference:'x'.repeat(151)},{reference:{id:'p'}}]){const f=fixture();await assert.rejects(f.run('owner',null,{view:'activity',businessId:'b',...patch}));assert.equal(f.calls.some(c=>c.name==='QueryCommand'),false);}});
test('activity pages bind the date range and exact reference as well as employee/action',async()=>{const f=fixture(),send=f.db.send;f.db.send=async c=>c.name==='QueryCommand'?{Items:[],LastEvaluatedKey:{pk:'BRANCH#b',sk:'STAFF_AUDIT#OPERATIONS#2026-10-15T01:00:00.000Z#id'}}:send(c);const q={view:'activity',businessId:'b',from:'2026-10-15',to:'2026-10-15',reference:'p'},first=await f.run('owner',null,q);assert.ok(first.nextCursor);await f.run('owner',null,{...q,cursor:first.nextCursor});for(const patch of [{reference:'other'},{from:'2026-10-14'},{to:'2026-10-16'},{reference:undefined}])await assert.rejects(f.run('owner',null,{...q,...patch,cursor:first.nextCursor}),/INVALID_CURSOR/);const cursor=JSON.parse(Buffer.from(first.nextCursor,'base64url'));cursor.sk='STAFF_AUDIT#OPERATIONS#2026-10-16T01:00:00.000Z#foreign';await assert.rejects(f.run('owner',null,{...q,cursor:Buffer.from(JSON.stringify(cursor)).toString('base64url')}),/INVALID_CURSOR/);});

test('owner order activity exposes only transition states and binds filtering to the order reference',async()=>{const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action:'ORDER_STATUS_CHANGED',entityId:'order-1',before:{status:'pending',customerPhone:'secret',price:100},after:{status:'rejected',notes:'secret',rejectionReason:'secret',pin:'secret'}}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action:'ORDER_STATUS_CHANGED',reference:'order-1'});assert.equal(r.items.length,1);assert.deepEqual(Object.keys(r.items[0].before),['status']);assert.deepEqual(Object.keys(r.items[0].after),['status']);assert.equal(r.items[0].after.status,'rejected');assert.equal(r.items[0].entityId,'order-1');const q=f.calls.find(c=>c.name==='QueryCommand').input;assert.ok(Object.values(q.ExpressionAttributeValues).includes('ORDER_STATUS_CHANGED'));assert.match(q.FilterExpression,/#act=:action/);assert.equal((await f.run('owner',null,{view:'activity',businessId:'b',reference:'other'})).items.length,0);});

test('hours activity projects only seven known day states and no nested private fields',async()=>{const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action:'BRANCH_HOURS_CHANGED',before:{days:[{weekday:'Monday',opening:'09:00',closing:'18:00',isClosed:false,secret:'hidden'},{weekday:'Foreign',pin:'hidden'}]},after:{days:[{weekday:'Monday',opening:'closed',closing:'closed',isClosed:true,notes:'hidden'},{weekday:'Tuesday',opening:{secret:'hidden'},closing:'25:00'}]}}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action:'BRANCH_HOURS_CHANGED'});assert.equal(r.items.length,1);assert.equal(r.items[0].before.days.length,1);assert.equal(r.items[0].before.days[0].opening,'09:00');assert.equal(r.items[0].after.days[0].isClosed,true);assert.equal(r.items[0].after.days[0].notes,undefined);assert.equal(r.items[0].after.days[1].opening,undefined);assert.equal(r.items[0].after.days[1].closing,undefined);});
test('six financial activity kinds are owner-scoped and expose only safe export metadata',async()=>{const actions=['MERCHANT_STAFF_BALANCE_READ','MERCHANT_STAFF_TRANSACTIONS_READ','MERCHANT_STAFF_STATEMENT_READ','MERCHANT_STAFF_STATEMENT_EXPORT','MERCHANT_STAFF_SALES_REPORT_READ','MERCHANT_STAFF_SALES_REPORT_EXPORT'];for(const action of actions){const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action,entityId:'b',periodFrom:'2026-01-01',periodTo:'2026-01-02',format:'csv',availableBalance:1000,csv:'secret',before:{amount:100},after:{token:'secret'}}));f.save('staging-MerchantPlatform',statusEvent({sk:statusEvent().sk+'foreign',action,ownerId:'foreign'}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action,subjectId:'employee',reference:'b'});assert.equal(r.items.length,1);assert.equal(r.items[0].periodFrom,'2026-01-01');assert.equal(r.items[0].periodTo,'2026-01-02');assert.equal(r.items[0].format,'csv');assert.equal(r.items[0].availableBalance,undefined);assert.equal(r.items[0].csv,undefined);assert.equal(r.items[0].before,null);assert.equal(r.items[0].after,null);await assert.rejects(f.run('employee',null,{view:'activity',businessId:'b',action}),/OWNER_REQUIRED/);}});
test('financial action pagination remains bound to action, actor and reference',async()=>{const f=fixture(),send=f.db.send;f.db.send=async c=>c.name==='QueryCommand'?{Items:[],LastEvaluatedKey:{pk:'BRANCH#b',sk:statusEvent().sk}}:send(c);const q={view:'activity',businessId:'b',action:'MERCHANT_STAFF_STATEMENT_EXPORT',subjectId:'employee',reference:'b'},r=await f.run('owner',null,q);assert.ok(r.nextCursor);await f.run('owner',null,{...q,cursor:r.nextCursor});await assert.rejects(f.run('owner',null,{...q,action:'MERCHANT_STAFF_SALES_REPORT_EXPORT',cursor:r.nextCursor}),/INVALID_CURSOR/);});

test('discount changes in owner activity project business terms without arbitrary metadata',async()=>{for(const action of ['DISCOUNT_CREATED','DISCOUNT_UPDATED','DISCOUNT_STATUS_CHANGED','DISCOUNT_DELETED']){const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action,entityId:'discount-1',before:{discountId:'discount-1',title:'عرض',value:10,type:'percentage',status:'inactive',token:'secret'},after:{discountId:'discount-1',title:'عرض',value:15,type:'percentage',status:'active',conditional_parameters:{secret:'hidden'},ownerId:'secret'}}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action,reference:'discount-1'});assert.equal(r.items.length,1);assert.equal(r.items[0].before.status,'inactive');assert.equal(r.items[0].after.value,15);assert.equal(r.items[0].after.conditional_parameters,undefined);assert.equal(r.items[0].before.token,undefined);}});

test('transfer audit exposes only amount, currency and known result to the branch owner',async()=>{for(const action of ['MERCHANT_STAFF_TRANSFER_CONTEXT_READ','MERCHANT_STAFF_TRANSFER_RECIPIENT_READ','MERCHANT_STAFF_TRANSFER_HISTORY_READ','MERCHANT_STAFF_TRANSFER_STATUS_READ','MERCHANT_STAFF_TRANSFER_VERIFICATION_REQUESTED','MERCHANT_STAFF_TRANSFER_COMPLETED','MERCHANT_STAFF_TRANSFER_CANCELLED']){const f=fixture();f.save('staging-MerchantPlatform',statusEvent({action,entityId:id,amount:5000,currency:'IQD',transferStatus:'COMPLETED',phone:'+9647800000000',reason:'private',challengeId:'secret',before:{amount:20},after:{token:'hidden'}}));const r=await f.run('owner',null,{view:'activity',businessId:'b',action,reference:id});assert.equal(r.items.length,1);assert.equal(r.items[0].amount,5000);assert.equal(r.items[0].transferStatus,'COMPLETED');assert.equal(r.items[0].currency,'IQD');for(const field of ['phone','reason','challengeId'])assert.equal(r.items[0][field],undefined);assert.equal(r.items[0].before,null);await assert.rejects(f.run('employee',null,{view:'activity',businessId:'b',action}),/OWNER_REQUIRED/);}});

test('an owner can name an assignment without changing the personal profile', async () => {
 const f = fixture();
 const draft = {...invitation, displayName: '  موظف الفرع  '};
 const first = await f.run('owner', draft);
 assert.equal(first.invitation.displayName, 'موظف الفرع');
 await f.run('owner', draft);
 await assert.rejects(f.run('owner', {...draft, displayName:'اسم آخر'}), /REQUEST_ID_CONFLICT/);
 await assert.rejects(f.run('other', draft), /OWNER_REQUIRED/);
 const accepted = await f.run('employee', {action:'accept', businessId:'b', requestId:id, baseVersion:1});
 assert.equal(accepted.membership.displayName, 'موظف الفرع');
 assert.equal([...f.data.values()].find(row=>row.pk==='PERSON#employee'&&row.sk==='PROFILE').name, 'Employee');
});

test('an invalid assignment name is rejected before writing', async () => {
 const f = fixture();
 for (const displayName of ['   ', 'x'.repeat(101), 42, 'أول\nثان']) {
  await assert.rejects(f.run('owner', {...invitation, displayName}), /INVALID_STAFF_DISPLAY_NAME/);
 }
 assert.ok(!f.calls.some(call=>call.name==='TransactWriteCommand'));
});

test("owner can assign a subset but cannot grant a permission outside the role", async () => {
  const f = fixture();
  const policy = centralPolicy();
  policy.enabledPermissions.push("menu.read");
  f.save("staging-PlatformStaff", policy);
  const request = explicitInvite();
  request.grant.selectedPermissions = ["branch.read", "menu.read"];
  await assert.rejects(f.run("owner", request), /PERMISSION_OUTSIDE_ROLE/);
  request.grant.selectedPermissions = ["branch.read", "orders.read"];
  await f.run("owner", request);
  const result = await f.run("employee", {action:"accept", businessId:"b", requestId:id, baseVersion:1});
  assert.deepEqual(Array.from(result.membership.grant.permissions), request.grant.selectedPermissions);
});

test('personal membership preview offers device setup only to operational staff',async()=>{
 for(const [role,eligible] of [['MANAGER',true],['FINANCE',false]]){
  const f=fixture();
  await f.run('owner',{...invitation,role});
  await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
  const legacy=await f.run('employee',null,{view:'memberships'});
  assert.equal(legacy.items[0].storeEligible,undefined);
  const preview=await f.run('employee',null,{view:'memberships',storePreview:'true'});
  assert.equal(preview.items[0].storeEligible,eligible);
  assert.equal(preview.items[0].canReviewDiscountSharing,role==='MANAGER');
 }
});

test('explicit manager loses the discount sharing entry if branch access is disabled',async()=>{
 const f=fixture('CENTRAL'),policy=centralPolicy();
 policy.roles[0].id='BRANCH_MANAGER';
 f.save('staging-PlatformStaff',policy);
 const invite=explicitInvite();
 invite.grant.roleId='BRANCH_MANAGER';
 await f.run('owner',invite);
 await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 const view={view:'memberships',storePreview:'true'};
 assert.equal((await f.run('employee',null,view)).items[0].canReviewDiscountSharing,true);
 f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:[]});
 assert.equal((await f.run('employee',null,view)).items[0].canReviewDiscountSharing,false);
});

test('membership preview scopes financial reads to current grants and excludes financial mutations',async()=>{
 const f=fixture('CENTRAL'),policy=centralPolicy();
 const permissions=['branch.read','wallet.balance.read','wallet.transactions.read','finance.transfer'];
 policy.enabledPermissions=permissions;
 policy.roles[0].id='FINANCIAL_EMPLOYEE';
 policy.roles[0].permissions=permissions;
 f.save('staging-PlatformStaff',policy);
 const invite=explicitInvite();
 invite.grant.roleId='FINANCIAL_EMPLOYEE';
 await f.run('owner',invite);
 await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 const view={view:'memberships',storePreview:'true'};
 let result=(await f.run('employee',null,view)).items[0];
 assert.deepEqual(Array.from(result.financialReadPermissions),['wallet.balance.read','wallet.transactions.read']);
 assert.equal(result.storeEligible,false);
 f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read','wallet.balance.read']});
 result=(await f.run('employee',null,view)).items[0];
 assert.deepEqual(Array.from(result.financialReadPermissions),['wallet.balance.read']);
 assert.equal((await f.run('other',null,view)).items.length,0);
});

test('personal financial permission check binds the signed-in employee, approved branch and current grant',async()=>{
 const f=fixture('CENTRAL'),policy=centralPolicy();
 policy.enabledPermissions=['branch.read','wallet.balance.read'];
 policy.roles[0].permissions=policy.enabledPermissions;
 f.save('staging-PlatformStaff',policy);
 await f.run('owner',explicitInvite());
 await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 const view={view:'financial-read-access',businessId:'b',permission:'wallet.balance.read'};
 const result=await f.run('employee',null,view);
 assert.equal(result.allowed,true);
 const checks=f.calls.at(-1).input.TransactItems.map(item=>item.ConditionCheck);
 assert.ok(checks.some(check=>check?.TableName==='staging-PlatformStaff'));
 assert.ok(checks.some(check=>check?.Key.sk==='MEMBER#employee'&&check.ExpressionAttributeValues[':active']==='ACTIVE'));
 await assert.rejects(f.run('other',null,view),/PERMISSION_REQUIRED/);
 await assert.rejects(f.run('employee',null,{...view,permission:'finance.transfer'}),/INVALID_STAFF_REQUEST/);
 await assert.rejects(f.run('employee',null,{...view,permission:'wallet.transactions.read'}),/PERMISSION_REQUIRED/);
 f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});
 await assert.rejects(f.run('employee',null,view),/PERMISSION_REQUIRED/);
});


test('personal staff sees print settings only with an effective branch grant',async()=>{
 const f=fixture('CENTRAL'),policy=centralPolicy();
 policy.enabledPermissions=['branch.read','print.settings.write'];
 policy.roles[0].permissions=policy.enabledPermissions;
 f.save('staging-PlatformStaff',policy);
 await f.run('owner',explicitInvite());
 await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 const view={view:'memberships',storePreview:'true'};
 assert.equal((await f.run('employee',null,view)).items[0].canManagePrintSettings,true);
 f.save('staging-PlatformStaff',{...policy,version:2,enabledPermissions:['branch.read']});
 assert.equal((await f.run('employee',null,view)).items[0].canManagePrintSettings,false);
});

test('administrative eligibility uses the live branch grant and excludes reception-only work',async()=>{
 for(const [role,expected] of [['MANAGER',true],['RECEPTION',false]]){
  const f=fixture();
  await f.run('owner',{...invitation,role});
  await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
  const view={view:'memberships',administration:'true'};
  assert.equal((await f.run('employee',null,view)).items[0].administrativeEligible,expected);
  assert.equal((await f.run('other',null,view)).items.length,0);
 }
});

test('owner edits a pending assignment in place and the previous version cannot activate it',async()=>{
 const f=fixture();
 f.save('staging-PlatformStaff',centralPolicy());
 await f.run('owner',{...explicitInvite(),displayName:'اسم قديم'});
 const edit={action:'update_invitation',businessId:'b',requestId:id,baseVersion:1,
  displayName:'اسم جديد',grant:{roleId:'custom_receiver',expectedPolicyVersion:1,
   selectedPermissions:['branch.read','orders.read']}};
 await assert.rejects(f.run('other',edit),/OWNER_REQUIRED/);
 await assert.rejects(f.run('owner',{...edit,phoneNumber:'+9647822222222'}),/INVALID_STAFF_REQUEST/);
 const {invitation:updated}=await f.run('owner',edit);
 assert.equal(updated.requestId,id);
 assert.equal(updated.displayName,'اسم جديد');
 assert.equal(updated.version,2);
 assert.deepEqual(Array.from(updated.grant.permissions),['branch.read','orders.read']);
 assert.equal((await f.run('owner',edit)).invitation.version,2);
 await assert.rejects(f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1}),/INVITATION_EXPIRED_OR_CHANGED/);
 assert.equal((await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:2})).membership.displayName,'اسم جديد');
 await assert.rejects(f.run('owner',{...explicitInvite(),requestId:'22222222-2222-4222-8222-222222222222'}),/MEMBERSHIP_ALREADY_ACTIVE/);
});

test('owner renews only expired pending assignments, keeping the identifier and advancing the version',async()=>{
 const f=fixture();
 const first=(await f.run('owner',invitation)).invitation;
 const renew={action:'renew_invitation',businessId:'b',requestId:id,baseVersion:1,
  role:'RECEPTION',extraPermissions:[],displayName:'موظف الفرع'};
 await assert.rejects(f.run('owner',renew),/INVITATION_EXPIRED_OR_CHANGED/);
 const saved=[...f.data.values()].find(row=>row.requestId===id&&row.sk==='INVITE#'+id);
 f.save('staging-MerchantPlatform',{...saved,expiresAt:1});
 const renewed=(await f.run('owner',renew)).invitation;
 assert.equal(renewed.requestId,first.requestId);
 assert.equal(renewed.version,2);
 assert.equal(renewed.status,'PENDING');
 assert.equal(renewed.role,'RECEPTION');
 assert.ok(renewed.expiresAt>Math.floor(Date.now()/1000)+6*86400);
 await f.run('owner',{action:'cancel',businessId:'b',requestId:id,baseVersion:2});
 await assert.rejects(f.run('owner',{...renew,baseVersion:3}),/INVITATION_EXPIRED_OR_CHANGED/);
});

test('simultaneous invitations reserve one phone per branch without sharing membership across branches',async()=>{
 const f=fixture();
 const otherId='22222222-2222-4222-8222-222222222222';
 const results=await Promise.allSettled([f.run('owner',invitation),
  f.run('owner',{...invitation,requestId:otherId})]);
 assert.equal(results.filter(result=>result.status==='fulfilled').length,1);
 assert.equal((await f.run('owner',null,{businessId:'b'})).invitations.length,1);
 f.save('WhizzMerchants_Businesses',{businessId:'second',ownerId:'owner',cognitoUserId:'owner',status:'approved'});
 const second=(await f.run('owner',{...invitation,businessId:'second',requestId:otherId,role:'FINANCE'})).invitation;
 assert.equal(second.businessId,'second');
 assert.equal(second.role,'FINANCE');
});

test('membership edits keep the identity and change the branch display name only',async()=>{
 const f=fixture();
 await f.run('owner',invitation);
 const acceptance={action:'accept',businessId:'b',requestId:id,baseVersion:1};
 const {membership:before}=await f.run('employee',acceptance);
 const update={action:'update',businessId:'b',subjectId:'employee',baseVersion:1,
  displayName:'اسم الفرع فقط',role:'RECEPTION',extraPermissions:[]};
 await assert.rejects(f.run('employee',update),/OWNER_REQUIRED/);
 const {membership:after}=await f.run('owner',update);
 assert.equal(after.membershipId,before.membershipId);
 assert.equal(after.subjectId,before.subjectId);
 assert.equal(after.displayName,'اسم الفرع فقط');
 assert.equal(after.version,2);
 assert.equal([...f.data.values()].find(row=>row.pk==='PERSON#employee'&&row.sk==='PROFILE').name,'Employee');
 await assert.rejects(f.run('owner',update),/VERSION_OR_STATE_CONFLICT/);
});

test('owner team read withholds results when the account closes during the query',async()=>{
 const f=fixture();
 await f.run('owner',invitation);
 const send=f.db.send;
 f.db.send=async command=>{
  const result=await send(command);
  if(command.name==='QueryCommand'){
   f.save('staging-AccountDeletion',{pk:'ACCOUNT_LIFECYCLE#MERCHANT#owner',sk:'META'});
  }
  return result;
 };
 await assert.rejects(f.run('owner',null,{businessId:'b'}),/VERSION_OR_STATE_CONFLICT/);
});

test('a verified phone change still directs the owner to the existing branch membership',async()=>{
 const f=fixture();
 await f.run('owner',invitation);
 await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 f.save('staging-MerchantPlatform',{pk:'PERSON#employee',sk:'PROFILE',name:'Employee',
  subjectId:'employee',version:2,phoneNumber:'+9647822222222'});
 await assert.rejects(f.run('owner',{...invitation,
  requestId:'22222222-2222-4222-8222-222222222222',phoneNumber:'+9647822222222'}),
 /MEMBERSHIP_ALREADY_ACTIVE/);
});

test('an authenticated but unverified phone cannot discover or consume assignments',async()=>{
 const f=fixture();
 await f.run('owner',invitation);
 await assert.rejects(f.run('employee',null,{view:'invitations'},false),/PHONE_UNAVAILABLE/);
 await assert.rejects(f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1},undefined,false),/PHONE_UNAVAILABLE/);
 assert.equal((await f.run('owner',null,{businessId:'b'})).members.length,0);
});

test('finance staff can accept on a verified personal session without a device or PIN',async()=>{
 const f=fixture();
 await f.run('owner',{...invitation,role:'FINANCE',displayName:'محاسب الفرع'});
 const offered=(await f.run('employee',null,{view:'invitations'})).items;
 assert.equal(offered.length,1);
 const result=await f.run('employee',{action:'accept',businessId:'b',requestId:id,baseVersion:1});
 assert.equal(result.membership.role,'FINANCE');
 assert.equal(result.membership.status,'ACTIVE');
 assert.ok(![...f.data.values()].some(row=>row.sk?.startsWith('PIN#')));
});

test('role-only clients preserve a restricted invitation and membership on same-role edits',async()=>{
 const f=fixture();
 const policy=centralPolicy();
 policy.roles.push({...policy.roles[0],id:'another_role'});
 f.save('staging-PlatformStaff',policy);
 const selectedPermissions=['branch.read','orders.accept','orders.read','orders.reject'];
 const invite=explicitInvite();
 await f.run('owner',{...invite,grant:{...invite.grant,selectedPermissions}});
 const pending={action:'update_invitation',businessId:'b',requestId:id,baseVersion:1,
  displayName:'كاشير الفرع',grant:invite.grant};
 await f.run('owner',pending);
 const acceptance={action:'accept',businessId:'b',requestId:id,baseVersion:2};
 await assert.rejects(f.run('employee',{...acceptance,baseVersion:1}),/INVITATION_EXPIRED_OR_CHANGED|VERSION_OR_STATE_CONFLICT/);
 const {membership}=await f.run('employee',acceptance);
 assert.deepEqual(Array.from(membership.grant.permissions),selectedPermissions);
 const update={action:'update',businessId:'b',subjectId:'employee',baseVersion:1};
 await assert.rejects(f.run('owner',{...update,role:'MANAGER'}),/EXPLICIT_STAFF_GRANT_REQUIRED/);
 await assert.rejects(f.run('owner',{...update,grant:{...invite.grant,roleId:'another_role'}}),/EXPLICIT_STAFF_GRANT_REQUIRED/);
 const result=await f.run('owner',{...update,displayName:'اسم جديد',grant:invite.grant});
 assert.deepEqual(Array.from(result.membership.grant.permissions),selectedPermissions);
 await assert.rejects(f.run('owner',{...update,grant:invite.grant}),/VERSION_OR_STATE_CONFLICT/);
});

test('verified owner can give and revoke one bounded mandate for eligible managers across owned branches',async()=>{
 const f=fixture();
 const t='staging-MerchantPlatform',business='WhizzMerchants_Businesses';
 for(const branch of ['b','b2']){
  f.save(business,{businessId:branch,ownerId:'owner',cognitoUserId:'owner',status:'approved'});
  f.save(t,{pk:'BRANCH#'+branch,sk:'MEMBER#employee',businessId:branch,ownerId:'owner',
   subjectId:'employee',role:'MANAGER',status:'ACTIVE',version:1});
 }
 f.save(business,{businessId:'outside',ownerId:'other',cognitoUserId:'other',status:'approved'});
 const input={action:'set-offer-spending-delegation',businessId:'b',subjectId:'employee',baseVersion:0,
  settings:{branchIds:['b','b2'],actions:['PUBLISH','RESUME'],startsAt:'2020-01-01T00:00:00Z',
   endsAt:'2099-01-01T00:00:00Z',perOrderIqd:3000,perCampaignIqd:50000,totalIqd:100000}};
 const query={view:'offer-spending-delegation',businessId:'b2',subjectId:'employee'};
 await assert.rejects(f.run('other',input),/OWNER_REQUIRED/);
 await assert.rejects(f.run('owner',input,null,false),/PHONE_UNAVAILABLE/);
 await assert.rejects(f.run('owner',{...input,settings:{...input.settings,branchIds:['b','outside']}}),/OWNER_REQUIRED/);
 const {delegation}=await f.run('owner',input);
 assert.equal(delegation.remainingIqd,100000);
 assert.equal(delegation.version,1);
 assert.ok(f.calls.at(-1).input.TransactItems.some(op=>op.ConditionCheck?.Key.pk==='BRANCH#b2'&&op.ConditionCheck.Key.sk==='MEMBER#employee'));
 assert.equal((await f.run('owner',null,query)).delegation.status,'ACTIVE');
 await assert.rejects(f.run('owner',input),/VERSION_OR_STATE_CONFLICT/);
 await f.run('owner',{action:'revoke-offer-spending-delegation',businessId:'b2',subjectId:'employee',baseVersion:1});
 assert.equal((await f.run('owner',null,query)).delegation.status,'REVOKED');
});
