'use strict';
const {GetCommand}=require('@aws-sdk/lib-dynamodb');
const devices=require('../auth/branch_devices');
const {permissions}=require('../../merchant-platform/domain');
const fail=(code,status=403)=>{throw Object.assign(Error(code),{status});};
async function orders(db,event){
 const token=(event.headers?.Authorization||event.headers?.authorization||'').replace(/^Bearer /,''),access=await devices.reception(db,token),{b,d}=access;
 const hasStaff=!!(event.headers?.['X-Staff-Session']||event.headers?.['x-staff-session']);
 const staff=hasStaff?await devices.employeeAccess(db,event,access,{allowOwner:true}):null,s=staff?.s,m=staff?.m;
 const method=event.httpMethod,path=event.path||'';let body={};try{body=JSON.parse(event.body||'{}');}catch(_){fail('INVALID_JSON',400);}
 const read=method==='GET'&&path==='/branch-device/merchant/orders/'+b.businessId;
 const match=/^\/branch-device\/merchant\/order\/([^/]+)\/(confirm|reject|status)$/.exec(path);
 if(!read&&!(method==='PUT'&&match))fail('PERMISSION_REQUIRED');
 if(!staff&&!read)fail('SESSION_REVOKED',401);
 const granted=staff?.permissions||staff?.authorization?.permissions||(staff?permissions(m):[]);
 if(!body||typeof body!=='object'||Array.isArray(body))fail('INVALID_JSON',400);
 const required=read?'orders.read':match?.[2]==='confirm'?'orders.accept':match?.[2]==='reject'?'orders.reject':body.status==='preparing'?'orders.prepare':body.status==='ready'?'orders.ready':null;
 if(staff&&(!required||!granted.includes(staff.permissions||staff.authorization?required:read?'orders.read':'orders.manage')))fail('PERMISSION_REQUIRED');
 const scopes=[body.businessId,event.pathParameters?.businessId,event.queryStringParameters?.businessId];
 if(scopes.some(id=>id!==undefined&&id!==b.businessId))fail('BRANCH_SCOPE_REQUIRED');
 const common=[...devices.guards(b),devices.check(d),...(staff?.common||[])];
 let order,expectedStatus,targetStatus;
 if(match){
  if(!/^[\w-]{1,150}$/.test(match[1])||
    event.pathParameters?.orderId!==undefined&&event.pathParameters.orderId!==match[1])
   fail('ORDER_BUSINESS_SCOPE_INVALID');
  if(Object.keys(body).some(k=>!['businessId','status','estimatedPreparationTime','reason','notes','requestId'].includes(k)))fail('INVALID_ORDER_ACTION',400);
  if(body.estimatedPreparationTime!==undefined&&(!Number.isSafeInteger(body.estimatedPreparationTime)||body.estimatedPreparationTime<1||body.estimatedPreparationTime>180))fail('INVALID_PREPARATION_TIME',400);
  for(const k of ['reason','notes'])if(body[k]!==undefined&&(typeof body[k]!=='string'||body[k].length>500))fail('INVALID_ORDER_ACTION',400);
  order=(await db.send(new GetCommand({TableName:process.env.ORDERS_TABLE||'WizzOrders',Key:{PK:'ORDER#'+match[1],SK:'META'},ConsistentRead:true}))).Item;
  if(!order||(order.businessId||order.storeId||order.merchantId)!==b.businessId)fail('ORDER_BUSINESS_SCOPE_INVALID');
  const target=match[2]==='confirm'?'confirmed':match[2]==='reject'?'rejected':body.status;
  const allowed={confirmed:['pending'],rejected:['pending'],preparing:['confirmed'],ready:['preparing','in_kitchen']};
  if(!allowed[target]?.includes(order.status))fail('ORDER_STATE_CONFLICT',409);
  expectedStatus=order.status;targetStatus=target;
 }
 // Prove access before reads and repeat the canonical fences in every write.
 await devices.tx(db,common);
 return {sub:s?.subjectId||b.ownerId,receptionOnly:!staff,canPrintOrders:!!staff&&devices.canPrintOrders(staff),canCancelAfterAcceptance:s?.storeOnly===true&&granted.includes('orders.cancel_after_acceptance'),canViewReturn:s?.storeOnly===true&&['orders.return_readiness','orders.return_receipt'].some(id=>granted.includes(id)),canHandover:s?.storeOnly===true&&granted.includes('orders.handover'),ownerId:b.ownerId,businessId:b.businessId,actorType:s?.actorType==='OWNER'?'OWNER':'MEMBER',deviceId:d.deviceId,sessionId:s?.sessionId,actorName:m?.displayName||'',roleName:m?.grant?.roleNameAr||m?.role||'',permissionVersion:m?.version,policyVersion:staff?.authorization?.policy.version||0,deviceGuards:common,deviceOrder:order?{id:match[1],expectedStatus,targetStatus}:null};
}
function projectOrders(result,actor){
 if(result.statusCode!==200)return result;
 const data=JSON.parse(result.body);
 if(Array.isArray(data.orders))data.orders=data.orders.filter(o=>(o.businessId||o.storeId||o.merchantId)===actor.businessId).map(o=>{
  const fields=actor.receptionOnly?['orderId','id','status','createdAt']:['orderId','id','orderNumber','status','createdAt','merchantAcceptanceDeadlineAt','items','totalAmount','deliveryFee','paymentMethod','estimatedPreparationTime','estimatedReadyAt','scheduled','scheduledAt','inKitchenAt','notes','deliveryInstructions','driverName','driverPhone'];
  if(!actor.receptionOnly)fields.push('storeOrderNumber','storeOrderBusinessDate');
  if(actor.administrationGuards&&!actor.receptionOnly)fields.push(
   'confirmedAt','readyAt','driverId','driverPhotoUrl','vehicleType','vehiclePlate','driverAssignedAt',
   'startHeadingToStoreAt','arrivedAtStoreAt','pickedUpAt','startHeadingToCustomerAt','arrivedAtCustomerAt',
   'deliveredAt','canceledAt','returnedAt','cancelReason','paymentStatus',
   'pricing','subtotal','serviceFee_legacy','discount_legacy','tip_legacy','packagingFee_legacy','tax_legacy');
  if(actor.administrationGuards&&!actor.receptionOnly&&actor.sub===actor.ownerId&&actor.ownerId)fields.push('customerName','customerPhone');
  if(actor.sessionId&&!actor.receptionOnly)fields.push('driverId','vehicleType','vehiclePlate','driverAssignedAt','arrivedAtStoreAt','pickedUpAt','driverReplacementSearch','driverSearchUnavailable','dispatchStatus');
  const result={businessId:actor.businessId,...Object.fromEntries(fields.filter(k=>o[k]!==undefined).map(k=>[k,o[k]]))};
  if(actor.canCancelAfterAcceptance&&!actor.receptionOnly){
   result.exceptionPolicyVersion=o.exceptionPolicyVersion;
   if(o.exceptionCancellation?.state==='REQUESTED')result.exceptionCancellation={state:'REQUESTED'};
  }
  if((actor.canHandover||actor.canViewReturn||actor.canCancelAfterAcceptance)&&!actor.receptionOnly){
   const a=o.financialAssignment;
   if(typeof a?.offerId==='string'&&Number.isSafeInteger(a.attempt))
    result.financialAssignment={offerId:a.offerId,attempt:a.attempt,...(actor.canViewReturn&&typeof a.returnId==='string'?{returnId:a.returnId}:{})};
   if(o.merchantHandover?.state==='HANDED_TO_DRIVER')
    result.merchantHandover={state:o.merchantHandover.state};
  }
  if(actor.canPrintOrders&&!actor.receptionOnly){
   const amounts=['subtotal','serviceFee_legacy','discount_legacy','tip_legacy','packagingFee_legacy','tax_legacy'];
   for(const key of amounts)if(Number.isFinite(o[key]))result[key]=o[key];
   const pricing=['goodsSubtotal','serviceFee','discount','tip','packagingFee','tax','rounding','deliveryFee','total'];
   if(o.pricing)result.pricing=Object.fromEntries(pricing.filter(key=>Number.isFinite(o.pricing[key])).map(key=>[key,o.pricing[key]]));
   if(typeof o.paymentStatus==='string')result.paymentStatus=o.paymentStatus;
   if(Number.isSafeInteger(o.cashCollectedAmount)&&o.cashCollectedAmount>=0)result.cashCollectedAmount=o.cashCollectedAmount;
   if(typeof o.confirmedAt==='string')result.confirmedAt=o.confirmedAt;
   if(typeof o.updatedAt==='string')result.updatedAt=o.updatedAt;
  }
  return result;
 });
 return {...result,body:JSON.stringify(data)};
}
async function operations(db,event,kind){
 const token=(event.headers?.Authorization||event.headers?.authorization||'').replace(/^Bearer /,''),access=await devices.reception(db,token),{b,d}=access;
 const staff=await devices.employeeAccess(db,event,access,{allowOwner:kind==='menu'}),{s,m}=staff;
 const method=event.httpMethod,path=event.path||'',read=method==='GET';
 let permission;
 if(kind==='menu' && /^\/branch-device\/products(?:\/[\w-]+)?$/.test(path)&&['GET','PUT','POST','DELETE'].includes(method))permission=read?'menu.read':'menu.write';
 if(kind==='menu'&&path==='/branch-device/categories'&&read)permission='menu.read';
 if(kind==='hours'&&path==='/branch-device/businesses/'+b.businessId+'/working-hours'&&['GET','PUT'].includes(method))permission=read?'branch.read':'branch.hours.write';
 if(!permission)fail('PERMISSION_REQUIRED');
 const explicit=staff.permissions||staff.authorization?.permissions;
 const granted=explicit||permissions(m);
 if(!explicit&&!granted.includes(permission))fail('PERMISSION_REQUIRED');
 if(event.pathParameters?.businessId&&event.pathParameters.businessId!==b.businessId)fail('BRANCH_SCOPE_REQUIRED');
 let body={};try{body=JSON.parse(event.body||'{}');}catch(_){fail('INVALID_JSON',400);}
 if(!body||typeof body!=='object'||Array.isArray(body))fail('INVALID_JSON',400);
 if([body.businessId,event.queryStringParameters?.businessId].some(id=>id!==undefined&&id!==b.businessId))fail('BRANCH_SCOPE_REQUIRED');
 if(s.storeOnly===true){
  if(kind!=='menu')fail('PERMISSION_REQUIRED');
  const product=/^\/branch-device\/products\/([\w-]+)$/.exec(path);
  if(event.pathParameters?.productId!==undefined&&event.pathParameters.productId!==product?.[1])
   fail('PRODUCT_SCOPE_INVALID');
  if(!read&&!(product&&method==='PUT'&&typeof body?.isAvailable==='boolean'&&
      Object.keys(body).every(k=>['isAvailable','businessId','requestId'].includes(k))))
   fail('PERMISSION_REQUIRED');
 }
 if(kind==='menu'&&['POST','DELETE'].includes(method)&&!staff.authorization)fail('PERMISSION_REQUIRED');
 if(kind==='menu'&&(method==='POST'&&path!=='/branch-device/products'||method==='DELETE'&&(!/^\/branch-device\/products\/[\w-]+$/.test(path)||!event.pathParameters?.productId)))fail('PERMISSION_REQUIRED');
 if(explicit){const required=kind==='hours'?[read?'hours.read':'hours.write']:read?['menu.read']:method==='POST'?['menu.create']:method==='DELETE'?['menu.delete']:[...(body.name!==undefined||body.description!==undefined||body.cuisineIds!==undefined?['menu.edit']:[]),...(body.price!==undefined?['menu.price.write']:[]),...(body.isAvailable!==undefined?['menu.availability.write']:[])];if(!required.length||required.some(p=>!granted.includes(p)))fail('PERMISSION_REQUIRED');}
 if(kind==='menu'&&body.cuisineIds!==undefined&&(!staff.authorization||!granted.includes(method==='POST'?'menu.create':'menu.edit')))fail('CLASSIFICATION_OWNER_REQUIRED');
 if(kind==='menu'&&method==='PUT'){
  if(Object.keys(body).some(k=>!['businessId','requestId','name','price','isAvailable','description','cuisineIds'].includes(k)))fail('INVALID_MENU_UPDATE',400);
  if(body.price!==undefined&&(!Number.isSafeInteger(body.price)||body.price<=0||body.price>1000000000))fail('INVALID_PRICE',400);
  if(body.isAvailable!==undefined&&typeof body.isAvailable!=='boolean')fail('INVALID_MENU_UPDATE',400);
  for(const [k,max] of [['name',150],['description',2000]])if(body[k]!==undefined&&(typeof body[k]!=='string'||body[k].length>max||k==='name'&&!body[k].trim()))fail('INVALID_MENU_UPDATE',400);
 }
 const common=[...devices.guards(b),devices.check(d),...staff.common];await devices.tx(db,common);
 return {canClassifyMenu:!!staff.authorization&&granted.includes(method==='POST'?'menu.create':'menu.edit'),sub:s.subjectId,ownerId:b.ownerId,businessId:b.businessId,deviceId:d.deviceId,sessionId:s.sessionId,actorName:m.displayName||'',roleName:m.grant?.roleNameAr||m.role,permissionVersion:m.version,policyVersion:staff.authorization?.policy.version||0,deviceGuards:common};
}
module.exports={orders,operations,projectOrders};
