'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const policyAccess=require('./staff-policy-fixture.cjs');
test('central policy projection aliases reserved roles attribute and retains strong reads',async()=>{
 let request;
 const access=policyAccess({GetCommand:class{constructor(input){this.input=input;}}},'CENTRAL');
 const policy={version:1,enabledPermissions:['branch.read'],roles:[]};
 const result=await access.read({send:async command=>{
  request=command.input;
  assert.equal(request.ConsistentRead,true);
  assert.equal(request.Key.pk,'OPERATIONAL_SETTINGS#MERCHANT_STAFF_PERMISSIONS');
  const tokens=request.ProjectionExpression.split(',').map(x=>x.trim());
  assert.equal(tokens.includes('roles'),false);
  assert.ok(tokens.some(t=>request.ExpressionAttributeNames[t]==='roles'));
  return {Item:policy};
 }});
 assert.equal(result,policy);
});

test('handover is an explicit opt-in for operational staff and never inherited from the role',()=>{
 const access=policyAccess({},'CENTRAL');
 const {rolePresets,REGISTRY}=require('../merchant-platform/staff-capabilities');
 const policy={version:3,enabledPermissions:REGISTRY.filter(c=>c.implemented).map(c=>c.id),roles:rolePresets()};
 for(const roleId of ['BRANCH_MANAGER','OPERATIONAL_EMPLOYEE']){
  const request={roleId,expectedPolicyVersion:3};
  assert.equal(access.selection(request,policy,'branch').grant.permissions.includes('orders.handover'),false);
  const selectedPermissions=['branch.read','orders.read','orders.handover'];
  assert.ok(access.selection({...request,selectedPermissions},policy,'branch').grant.permissions.includes('orders.handover'));
 }
 assert.throws(()=>access.selection({roleId:'FINANCIAL_EMPLOYEE',expectedPolicyVersion:3,
  selectedPermissions:['branch.read','orders.read','orders.handover']},policy,'branch'),/PERMISSION_OUTSIDE_ROLE/);
});

test('Phase 09 grants are explicit with distinct role ceilings',()=>{
 const access=policyAccess({},'CENTRAL');
 const {rolePresets,REGISTRY}=require('../merchant-platform/staff-capabilities');
 const policy={version:3,enabledPermissions:REGISTRY.filter(c=>c.implemented).map(c=>c.id),roles:rolePresets()};
 const grants=['orders.cancel_after_acceptance','orders.return_readiness','orders.return_receipt'];
 for(const roleId of ['BRANCH_MANAGER','OPERATIONAL_EMPLOYEE','FINANCIAL_EMPLOYEE']){
  const request={roleId,expectedPolicyVersion:3};
  assert.equal(access.selection(request,policy,'branch').grant.permissions.some(id=>grants.includes(id)),false);
  for(const id of grants){
   const explicit={...request,selectedPermissions:['branch.read','orders.read',id]};
   if(roleId==='BRANCH_MANAGER'||(roleId==='OPERATIONAL_EMPLOYEE'&&id==='orders.return_receipt'))
    assert.ok(access.selection(explicit,policy,'branch').grant.permissions.includes(id));
   else assert.throws(()=>access.selection(explicit,policy,'branch'),/PERMISSION_OUTSIDE_ROLE/);
  }
 }
});

test('the four order grants allow exactly four complete independent pair selections',()=>{
 const access=policyAccess({},'CENTRAL');
 const {rolePresets,REGISTRY}=require('../merchant-platform/staff-capabilities');
 const policy={version:3,enabledPermissions:REGISTRY.filter(c=>c.implemented).map(c=>c.id),roles:rolePresets()};
 const order=['orders.accept','orders.reject','orders.prepare','orders.ready'];
 const read=['branch.read','orders.read'];
 const request={roleId:'OPERATIONAL_EMPLOYEE',expectedPolicyVersion:3};
 const passed=[];
 for(let mask=0;mask<16;mask++){
  const selectedPermissions=[...read,...order.filter((_,i)=>mask&(1<<i))];
  if([0,3,12,15].includes(mask)){
   const snapshot=access.selection({...request,selectedPermissions},policy,'b');
   assert.deepEqual(Array.from(snapshot.grant.permissions),selectedPermissions.sort());
   assert.equal(access.canOperate(snapshot,{permissions:Array.from(snapshot.grant.permissions)}),true);
   assert.equal(snapshot.grant.permissions.includes('orders.handover'),false);
   passed.push(mask);
  }else{
   assert.throws(()=>access.selection({...request,selectedPermissions},policy,'b'),/ROLE_ORDER_BUNDLE_REQUIRED/);
  }
 }
 assert.deepEqual(passed,[0,3,12,15]);
 for(const grants of [order.slice(0,2),order.slice(2),['orders.handover']]){
  assert.throws(()=>access.selection({...request,selectedPermissions:['branch.read',...grants]},policy,'b'),/DEPENDENCY/);
 }
});
