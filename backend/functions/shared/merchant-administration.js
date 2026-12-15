'use strict';
const {GetCommand}=require('@aws-sdk/lib-dynamodb');
const policy=require('../auth/staff_policy_access');
const devices=require('../auth/branch_devices');

const TABLE='staging-MerchantPlatform';
const managerRoles=new Set(['MANAGER','BRANCH_MANAGER','LEGACY_MANAGER']);
const financialRoles=new Set(['FINANCE','FINANCIAL_EMPLOYEE','REPORT_READER']);
const fail=()=>{throw Object.assign(Error('PERMISSION_REQUIRED'),{status:403});};

async function membership(db,sub,businessId){
 const b=await devices.branch(db,businessId);
 const key={pk:'BRANCH#'+businessId,sk:'MEMBER#'+sub};
 const {Item:m}=await db.send(new GetCommand({TableName:TABLE,Key:key,ConsistentRead:true}));
 if(!m||sub===b.ownerId||m.status!=='ACTIVE'||m.subjectId!==sub||m.ownerId!==b.ownerId||
    m.businessId!==businessId||!Number.isSafeInteger(m.version)||m.version<1)fail();
 // Reuse the existing frozen translation for compatible legacy memberships.
 const current=m.permissionSchema===undefined?await policy.read(db):undefined;
 const record=current?{...m,...policy.legacy(m,current)}:m;
 const authorization=await policy.employee(db,record,businessId,current);
 const role=authorization?.membership.role;
 if(!(managerRoles.has(role)||financialRoles.has(role))||
    !authorization.permissions.includes('branch.read'))fail();
 const member=devices.check(m,' AND #state=:active AND subjectId=:sub AND ownerId=:owner',
  {':active':'ACTIVE',':sub':sub,':owner':b.ownerId});
 member.ConditionCheck.ExpressionAttributeNames['#state']='status';
 const common=[...devices.guards(b),member,authorization.fence,
  {ConditionCheck:{TableName:'staging-AccountDeletion',Key:{pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+sub,sk:'META'},
   ConditionExpression:'attribute_not_exists(pk)'}}];
 return {b,m,authorization,common,manager:managerRoles.has(role),s:{subjectId:sub}};
}

function operation(kind,event,body){
 const path=event.path||'',method=event.httpMethod,q=event.queryStringParameters||{};
 if(kind==='orders'&&method==='GET'&&path==='/merchant/orders/'+q.businessId&&
    event.pathParameters?.businessId===q.businessId)
  return q.view==='analytics'?['reports.sales.read']:['orders.read'];
 if(kind==='hours'&&path==='/businesses/'+q.businessId+'/working-hours'){
  if(method==='GET')return ['hours.read'];
  if(method==='PUT')return ['hours.write'];
 }
 if(kind==='menu'&&(/^\/products(?:\/[\w-]+)?$/.test(path)||/^\/categories(?:\/[\w-]+)?$/.test(path))){
  if(method==='GET')return ['menu.read'];
  if(path.startsWith('/categories')&&['POST','PUT','DELETE'].includes(method))
   return ['menu.categories.write'];
  if(method==='DELETE'&&/^\/products\/[\w-]+$/.test(path))return ['menu.delete'];
  if(method==='POST'&&path==='/products'&&q.upload==='product-image')return ['menu.images.write'];
  if(method==='POST'&&path==='/products')return [
   'menu.create',...(body.imageUrl!=null?['menu.images.write']:[]),
   ...(body.optionGroups!==undefined?['menu.options.write']:[]),
   ...(body.isAvailable===false?['menu.availability.write']:[]),
  ];
  if(method==='PUT'&&/^\/products\/[\w-]+$/.test(path)){
   const fields={name:'menu.edit',description:'menu.edit',cuisineIds:'menu.edit',
    categoryId:'menu.categories.write',price:'menu.price.write',imageUrl:'menu.images.write',
    optionGroups:'menu.options.write',barcode:'menu.edit'};
   const keys=Object.keys(body).filter(k=>!['requestId','businessId'].includes(k));
   if(keys.length&&keys.every(k=>Object.hasOwn(fields,k)))return [...new Set(keys.map(k=>fields[k]))];
  }
 }
 fail();
}

module.exports={membership,operation};
