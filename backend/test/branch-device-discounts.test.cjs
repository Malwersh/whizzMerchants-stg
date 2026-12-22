'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs');
const D='WhizzMerchants_Discounts',T='staging-MerchantPlatform',rid='11111111-1111-4111-8111-111111111111';
function fixture(){const cmd={};for(const n of ['GetCommand','ScanCommand','TransactWriteCommand'])cmd[n]=class{constructor(input){this.name=n;this.input=input;}};const module={exports:{}};vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/branch_device_discounts.js','utf8'),{module,Date,Buffer,process:{env:{ENVIRONMENT:'staging'}},require:n=>n==='../shared/shared-discount-lock'?require('../functions/shared/shared-discount-lock'):n==='../shared/campaign-version'?require('../functions/shared/campaign-version'):n==='../shared/discount-contract'?require('../functions/shared/discount-contract'):n==='../shared/offer-spending-delegation'?require('../functions/shared/offer-spending-delegation'):n.startsWith('node:')?require(n):cmd});
 const rows=new Map(),calls=[],key=(t,k)=>t+'|'+JSON.stringify(k),save=(t,r)=>rows.set(key(t,r.pk?{pk:r.pk,sk:r.sk}:{discountId:r.discountId}),structuredClone(r));let denied=false,auditFailure=false,race;
 const context={b:{businessId:'b',ownerId:'owner'},d:{deviceId:'device'},s:{subjectId:'employee',sessionId:'session'},m:{version:2,displayName:'أحمد',grant:{roleNameAr:'مدير'}},authorization:{permissions:['discounts.read','discounts.create','discounts.edit','discounts.activate','discounts.delete'],policy:{version:3}},common:[{ConditionCheck:{TableName:T,Key:{pk:'BRANCH#b',sk:'MEMBER#employee'}}}]};
 const db={send:async c=>{calls.push(c);const x=c.input;if((c.name||c.constructor.name)==='GetCommand')return {Item:structuredClone(rows.get(key(x.TableName,x.Key)))};if(c.name==='ScanCommand')return {Items:[...rows.entries()].filter(([k])=>k.startsWith(D+'|')).map(([,r])=>structuredClone(r)),LastEvaluatedKey:{discountId:'page'}};
 const operations=x.TransactItems,writing=operations.some(op=>op.Put?.Item.sk?.startsWith('DISCOUNT_REQUEST#'));
 if(writing&&race){race(rows);race=null;}
 const conflict=()=>{throw Object.assign(Error('conflict'),{name:'TransactionCanceledException'});};
 if(denied||writing&&auditFailure)conflict();
 for(const op of operations){const q=op.Put||op.Update||op.Delete||op.ConditionCheck;if(q.TableName===D&&q.Key){const row=rows.get(key(D,q.Key));for(const [alias,field] of Object.entries(q.ExpressionAttributeNames||{})){if(!alias.startsWith('#old'))continue;const want=q.ExpressionAttributeValues[alias.replace('#',':')];if(JSON.stringify(row?.[field])!==JSON.stringify(want))conflict();}}if(op.Put){const current=rows.get(key(q.TableName,q.Item.pk?{pk:q.Item.pk,sk:q.Item.sk}:{discountId:q.Item.discountId}));if(q.ExpressionAttributeValues?.[':v']!==undefined){const at=q.ExpressionAttributeValues[':at'];if(current?.version!==q.ExpressionAttributeValues[':v']||(at&&(current.status!=='ACTIVE'||current.startsAt>at||current.endsAt<=at)))conflict();}else if(current)conflict();}}
 for(const op of operations){if(op.Put)save(op.Put.TableName,op.Put.Item);if(op.Delete)rows.delete(key(D,op.Delete.Key));if(op.Update){const row=rows.get(key(D,op.Update.Key));for(const [alias,field] of Object.entries(op.Update.ExpressionAttributeNames))if(alias.startsWith('#set'))row[field]=op.Update.ExpressionAttributeValues[alias.replace('#',':')];for(const [alias,field]of Object.entries(op.Update.ExpressionAttributeNames))if(alias.startsWith('#remove'))delete row[field];}}
 return {};}};
 const data={title:'عرض',description:'خصم الفرع',type:'percentage',value:15,minimumOrderAmount:1000,validFrom:'2099-01-01T00:00:00.000Z',validTo:'2099-01-31T23:59:59.999Z'};
 const run=(input,scope=context)=>module.exports.execute(db,scope,input),create=()=>run({action:'discounts_create',requestId:rid,data});
 return {run,create,data,rows,calls,context,save,revision:module.exports.revision,deny:()=>denied=true,failAudit:()=>auditFailure=true,race:fn=>race=fn};}
const discounts=f=>[...f.rows.entries()].filter(([k])=>k.startsWith(D+'|')).map(([,r])=>r),audits=f=>[...f.rows.values()].filter(r=>r.sk?.startsWith('STAFF_AUDIT#OPERATIONS#'));
const mutation=(row,action,extra={})=>({action,discountId:row.discountId,baseRevision:require('node:crypto').createHash('sha256').update('').digest('hex'),requestId:'22222222-2222-4222-8222-222222222222',...extra});
function input(f,row,action,extra={}){return mutation(row,action,{baseRevision:f.revision(row),...extra});}
test('create persists an inactive compatible discount, retry marker and historical employee audit atomically',async()=>{const f=fixture(),r=await f.create();assert.ok(r.discountId);assert.equal(discounts(f).length,1);assert.equal(discounts(f)[0].status,'inactive');assert.equal(discounts(f)[0].minimum_order_amount,1000);assert.equal(audits(f)[0].action,'DISCOUNT_CREATED');assert.equal(audits(f)[0].actorName,'أحمد');assert.equal(audits(f)[0].policyVersion,3);assert.equal(audits(f)[0].after.value,15);assert.equal(f.calls.at(-1).input.TransactItems.length,4);});
test('retry and simultaneous create return one discount and one event; a changed payload conflicts',async()=>{const f=fixture();const results=await Promise.all([f.create(),f.create()]);assert.equal(results[0].discountId,results[1].discountId);assert.equal(discounts(f).length,1);assert.equal(audits(f).length,1);await assert.rejects(f.run({action:'discounts_create',requestId:rid,data:{...f.data,value:20}}),/REQUEST_ID_CONFLICT/);});
test('update preserves unedited fields, is versioned and cannot repeat over a later value',async()=>{const f=fixture();await f.create();let row=discounts(f)[0];row.keep='unrelated';f.save(D,row);const edit=input(f,row,'discounts_update',{data:{...f.data,value:25}});await f.run(edit);row=discounts(f)[0];assert.equal(row.value,25);assert.equal(row.keep,'unrelated');await f.run(input(f,row,'discounts_update',{requestId:'33333333-3333-4333-8333-333333333333',data:{...f.data,value:30}}));await f.run(edit);assert.equal(discounts(f)[0].value,30);assert.equal(audits(f).filter(r=>r.action==='DISCOUNT_UPDATED').length,2);});
test('activation sets the intended state rather than toggling again on retry',async()=>{const f=fixture();await f.create();const row=discounts(f)[0],activate=input(f,row,'discounts_status',{active:true});await f.run(activate);await f.run(activate);assert.equal(discounts(f)[0].status,'active');assert.equal(audits(f).filter(r=>r.action==='DISCOUNT_STATUS_CHANGED').length,1);await f.run(input(f,discounts(f)[0],'discounts_status',{active:false,requestId:'33333333-3333-4333-8333-333333333333'}));assert.equal(discounts(f)[0].status,'inactive');});
test('delete and retry do not repeat success or resurrect a discount via an old create',async()=>{const f=fixture();await f.create();const remove=input(f,discounts(f)[0],'discounts_delete');await f.run(remove);await f.run(remove);await f.create();assert.equal(discounts(f).length,0);assert.equal(audits(f).filter(r=>r.action==='DISCOUNT_DELETED').length,1);});
test('unchanged update records its retry but no fictional business change',async()=>{const f=fixture();await f.create();const r=await f.run(input(f,discounts(f)[0],'discounts_update',{data:f.data}));assert.equal(r.unchanged,true);assert.equal(audits(f).length,1);});
test('foreign and missing discounts are equally unavailable and advanced contracts are read-only',async()=>{const f=fixture();await f.create();const r=discounts(f)[0];for(const patch of [{businessId:'foreign'},{type:'buyXGetY'}]){f.save(D,{...r,...patch});await assert.rejects(f.run(input(f,{...r,...patch},'discounts_delete')),e=>e.status===(patch.businessId?404:409));}await assert.rejects(f.run({action:'discounts_delete',discountId:'missing',baseRevision:'x',requestId:'44444444-4444-4444-8444-444444444444'}),e=>e.status===404);});
test('live explicit capabilities are required, never a legacy manager name',async()=>{for(const action of ['discounts_list','discounts_create','discounts_update','discounts_status','discounts_delete']){const f=fixture();f.context.authorization=null;f.context.m.role='MANAGER';await assert.rejects(f.run({action}),/PERMISSION_REQUIRED/);assert.equal(f.calls.length,0);}});
test('invalid, foreign and financial-term fields are rejected without discount writes',async()=>{for(const patch of [{value:101},{type:'buyXGetY'},{type:'fixedAmount',value:1.2},{minimumOrderAmount:-1},{ownerId:'foreign'},{commission:5},{validTo:'2020-01-01'},{title:''}]){const f=fixture();await assert.rejects(f.run({action:'discounts_create',requestId:rid,data:{...f.data,...patch}}));assert.equal(discounts(f).length,0);}const f=fixture();await assert.rejects(f.run({action:'discounts_create',requestId:rid,data:f.data,businessId:'other'}),/INVALID_DISCOUNT/);});
test('counter race with unchanged timestamp and policy/audit failures cannot partially commit',async()=>{for(const mode of ['race','deny','failAudit']){const f=fixture();await f.create();const row=discounts(f)[0],edit=input(f,row,'discounts_update',{data:{...f.data,value:25}});if(mode==='race')f.race(rows=>rows.get(D+'|'+JSON.stringify({discountId:row.discountId})).usage_count++);else f[mode]();await assert.rejects(f.run(edit));assert.equal(discounts(f)[0].value,15);assert.equal(audits(f).length,1);}});
test('list is projected, paginated, branch-bound and checked again before release',async()=>{const f=fixture();await f.create();f.save(D,{discountId:'foreign',businessId:'other',title:'secret'});const r=await f.run({action:'discounts_list'});assert.equal(r.discounts.length,1);assert.equal(r.discounts[0].editable,true);const scan=f.calls.find(c=>c.name==='ScanCommand').input;assert.equal(scan.ConsistentRead,true);assert.equal(scan.Limit,50);assert.ok(scan.ProjectionExpression);await f.run({action:'discounts_list',cursor:r.nextCursor});await assert.rejects(f.run({action:'discounts_list',cursor:Buffer.from(JSON.stringify({businessId:'other',discountId:'page'})).toString('base64url')}),/INVALID_CURSOR/);const send=f.calls.length;f.deny();await assert.rejects(f.run({action:'discounts_list'}));assert.equal(f.calls.length,send+1);});

test('fixed IQD discounts are valid, expired activation and normalized invalid dates are rejected',async()=>{const f=fixture();await f.run({action:'discounts_create',requestId:rid,data:{...f.data,type:'fixedAmount',value:1000}});assert.equal(discounts(f)[0].value,1000);const row={...discounts(f)[0],valid_from:'2019-01-01T00:00:00.000Z',valid_to:'2020-01-01T00:00:00.000Z'};f.save(D,row);await assert.rejects(f.run(input(f,row,'discounts_status',{active:true})),/DISCOUNT_EXPIRED/);assert.equal(discounts(f)[0].status,'inactive');await assert.rejects(f.run({action:'discounts_create',requestId:'44444444-4444-4444-8444-444444444444',data:{...f.data,validFrom:'2099-02-30T00:00:00.000Z',validTo:'2099-03-05T00:00:00.000Z'}}),/INVALID_DISCOUNT/);});

test('malformed legacy discount fields remain read-only rather than opening an invalid editor',async()=>{const f=fixture();f.save(D,{discountId:'bad',businessId:'b',type:'percentage',applicability:'allItems',title:'Legacy',description:{private:'not editor text'},value:10,valid_from:'bad'});const result=await f.run({action:'discounts_list'});assert.equal(result.discounts[0].editable,false);});

test('approved shared terms cannot be edited, deleted or restarted',async()=>{const f=fixture();await f.create();let row=discounts(f)[0];row.fundingPolicyId='approved';row.fundingPolicyVersion=2;f.save(D,row);for(const [action,extra]of [['discounts_update',{data:{...f.data,value:20}}],['discounts_delete',{}],['discounts_status',{active:true}]])await assert.rejects(f.run(input(f,row,action,extra)),/SHARED_DISCOUNT/);assert.equal(discounts(f)[0].value,15);assert.equal(discounts(f)[0].fundingPolicyId,'approved');});
test('funding attached concurrently or same-timestamp content version change rejects a stale device edit',async()=>{for(const field of ['fundingPolicyId','version']){const f=fixture();await f.create();const row=discounts(f)[0];f.race(rows=>{const current=rows.get(D+'|'+JSON.stringify({discountId:row.discountId}));current[field]=field==='version'?2:'new-policy';});await assert.rejects(f.run(input(f,row,'discounts_update',{data:{...f.data,value:30}})));assert.equal(discounts(f)[0].value,15);}});

test('two branches compete for one owner mandate, and a paused campaign resumes without a second commitment',async()=>{
 const f=fixture();
 const {randomUUID}=require('node:crypto');
 const budget=require('../functions/shared/goods-campaign-budget');
 const mandate=require('../functions/shared/offer-spending-delegation');
 const key=mandate.keyFor('owner','employee');
 const grant={...key,ownerId:'owner',subjectId:'employee',status:'ACTIVE',version:1,committedIqd:70000,
  branchIds:['b','b2'],actions:['PUBLISH','RESUME'],startsAt:'2020-01-01T00:00:00.000Z',
  endsAt:'2099-02-01T00:00:00.000Z',perOrderIqd:3000,perCampaignIqd:40000,totalIqd:100000};
 f.save(T,grant);
 f.context.m.role='BRANCH_MANAGER';
 const campaign=(id,branchId,allocation)=>{
  const row={discountId:id,businessId:branchId,title:'عرض',description:'',type:'percentage',value:15,
   applicability:'allItems',valid_from:f.data.validFrom,valid_to:f.data.validTo,
   minimum_order_amount:0,status:'inactive',version:1,maxDiscountAmount:3000,selfBudgetIqd:allocation};
  const scope=budget.selfScope(branchId,id);
  f.save(T,budget.initialize({...scope,id:scope.policyId,version:1},{merchantIqd:allocation,platformIqd:0},grant.startsAt));
  f.save(D,row);
  return row;
 };
 const set=(row,active=true)=>f.run(input(f,row,'discounts_status',{active,requestId:randomUUID()}),
  {...f.context,b:{...f.context.b,businessId:row.businessId}});
 await assert.rejects(set(campaign('too-large','b',40000)),/OFFER_SPENDING_LIMIT_EXCEEDED/);
 await assert.rejects(set(campaign('outside','foreign',20000)),/OWNER_FINANCIAL_AUTHORIZATION_REQUIRED/);
 const results=await Promise.allSettled([set(campaign('one','b',20000)),set(campaign('two','b2',20000))]);
 assert.equal(results.filter(result=>result.status==='fulfilled').length,1);
 const winner=()=>discounts(f).find(row=>['one','two'].includes(row.discountId)&&row.status==='active');
 const saved=()=>f.rows.get(T+'|'+JSON.stringify(key));
 const id=winner().discountId;
 assert.equal(mandate.view(saved()).remainingIqd,10000);
 const commitment=[...f.rows.values()].find(row=>row.sk==='OFFER_SPEND_COMMITMENT#'+id);
 assert.equal(commitment.grantRevision,1);
 assert.equal(audits(f).find(row=>row.entityId===id).spendingAuthorization.additionalIqd,20000);
 const revise=value=>f.run(input(f,winner(),'discounts_publish_revision',
  {data:{value},requestId:randomUUID()}),{...f.context,b:{...f.context.b,businessId:winner().businessId}});
 await assert.rejects(revise(20),/OWNER_FINANCIAL_AUTHORIZATION_REQUIRED/);
 f.save(T,{...saved(),version:saved().version+1,actions:[...saved().actions,'PUBLISH_REVISION']});
 const beforeRevision=structuredClone(winner());
 await revise(20);
 assert.equal(winner().value,20);
 assert.equal(winner().version,beforeRevision.version+1);
 assert.equal(winner().usage_count,beforeRevision.usage_count);
 assert.equal(winner().selfBudgetIqd,beforeRevision.selfBudgetIqd);
 assert.equal(saved().committedIqd,90000);
 assert.equal(audits(f).find(row=>row.action==='DISCOUNT_REVISION_PUBLISHED').before.value,15);

 const ownerOffer={...campaign('owner-committed','b',20000),status:'paused'};
 f.save(D,ownerOffer);
 await set(ownerOffer);
 const owned=()=>discounts(f).find(row=>row.discountId===ownerOffer.discountId);
 assert.equal(owned().ownerPublished,true);
 await set(owned(),false);
 await set(owned());
 assert.equal(saved().committedIqd,90000);
 assert.equal([...f.rows.values()].some(row=>row.sk==='OFFER_SPEND_COMMITMENT#'+ownerOffer.discountId),false);
 assert.deepEqual(audits(f).filter(row=>row.entityId===ownerOffer.discountId)
  .flatMap(row=>row.spendingAuthorization?.commitmentOwner??[]),['OWNER','OWNER']);
 const legacyActive={...campaign('legacy-active','b',20000),status:'active'};
 f.save(D,legacyActive);
 await set(legacyActive,false);
 const legacyPaused=discounts(f).find(row=>row.discountId===legacyActive.discountId);
 assert.equal(legacyPaused.ownerPublished,true);
 await set(legacyPaused);
 assert.equal(saved().committedIqd,90000);
 assert.equal([...f.rows.values()].some(row=>row.sk==='OFFER_SPEND_COMMITMENT#'+legacyActive.discountId),false);
 await set(winner(),false);
 const paused=()=>discounts(f).find(row=>row.discountId===id);
 await set(paused());
 assert.equal(saved().committedIqd,90000);
 await set(winner(),false);
 f.race(rows=>rows.get(T+'|'+JSON.stringify(key)).status='REVOKED');
 await assert.rejects(set(paused()),/VERSION_OR_STATE_CONFLICT/);
 assert.equal(paused().status,'inactive');
 f.save(T,{...saved(),status:'ACTIVE',endsAt:'2021-01-01T00:00:00.000Z'});
 await assert.rejects(set(paused()),/OWNER_FINANCIAL_AUTHORIZATION_REQUIRED/);
 assert.equal(saved().committedIqd,90000);
});

test('a grouped campaign exposes only the managed branch allocation and cannot be edited',async()=>{
 const f=fixture();
 await f.create();
 const row={...discounts(f)[0],campaignGroupId:'group',campaignMerchantIqd:54000,
  campaignPlatformIqd:36000,usage_limit:100,campaignOwnerId:'owner'};
 f.save(D,row);
 f.save(D,{...row,discountId:'other-campaign-branch',businessId:'other',title:'Sibling',campaignMerchantIqd:36000});
 const result=await f.run({action:'discounts_list'});
 assert.equal(result.discounts.length,1);
 const [only]=result.discounts;
 assert.equal(only.editable,false);
 assert.equal(only.campaignBranch.merchantIqd,54000);
 assert.equal(only.campaignBranch.platformIqd,36000);
 assert.equal(only.campaignGroupId,undefined);
 assert.equal(only.usage_limit,undefined);
 assert.equal(only.campaignOwnerId,undefined);
 const projection=f.calls.find(command=>command.name==='ScanCommand').input.ExpressionAttributeNames;
 assert.ok(Object.values(projection).includes('campaignGroupId'));
 await assert.rejects(f.run(input(f,row,'discounts_status',{active:true})),/MANAGE_FROM_MULTI_BRANCH_CAMPAIGN/);
});
