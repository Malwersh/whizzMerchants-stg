'use strict';
const {AsyncLocalStorage}=require('node:async_hooks');
const {TransactWriteCommand,GetCommand,ScanCommand,PutCommand,DeleteCommand}=require('@aws-sdk/lib-dynamodb');
const {CognitoIdentityProviderClient,GetUserCommand,AdminGetUserCommand}=require('@aws-sdk/client-cognito-identity-provider');
const scope=new AsyncLocalStorage();
const productionCatalog=process.env.ENVIRONMENT==='production'&&process.env.BUSINESSES_TABLE==='wizz-production-Merchants';
const businessesTable=productionCatalog?'wizz-production-Merchants':'WhizzMerchants_Businesses';
const deletionTable=productionCatalog?'wizz-production-AccountDeletion':'staging-AccountDeletion';
const discountsTable=productionCatalog?'wizz-production-MerchantDiscounts':'WhizzMerchants_Discounts';
const menuTables=productionCatalog?['wizz-production-Products','wizz-production-MenuCategories']:['WhizzMerchants_Products','WhizzMerchants_Categories'];
const ownerFence=productionCatalog?' AND #lifecycleStatus=:lifecycleApproved AND attribute_not_exists(deletedAt) AND (attribute_not_exists(isDeleted) OR isDeleted=:lifecycleFalse)':'';
const ownerFenceNames=productionCatalog?{'#lifecycleStatus':'status'}:{};
const ownerFenceValues=productionCatalog?{':lifecycleApproved':'approved',':lifecycleFalse':false}:{};

let publicKeys,keysUntil=0;
async function liveMerchantIdentity(cognito,token){
 let claims;try{claims=JSON.parse(Buffer.from(token.split('.')[1],'base64url').toString());}catch(_){throw Error('UNAUTHORIZED');}
 if(claims.token_use==='access')return {user:await cognito.send(new GetUserCommand({AccessToken:token})),claims};
 const issuer='https://cognito-idp.us-east-1.amazonaws.com/us-east-1_gtCR3ndzT';
 if(claims.token_use!=='id'||claims.iss!==issuer||claims.aud!=='4qabvh11nmghmf9fmc6e6ludd2'||!Number.isFinite(claims.exp)||claims.exp<=Date.now()/1000)throw Error('UNAUTHORIZED');
 const parts=token.split('.');if(parts.length!==3)throw Error('UNAUTHORIZED');
 let header;try{header=JSON.parse(Buffer.from(parts[0],'base64url').toString());}catch(_){throw Error('UNAUTHORIZED');}
 if(header.alg!=='RS256'||typeof header.kid!=='string')throw Error('UNAUTHORIZED');
 if(!publicKeys||keysUntil<Date.now()){const response=await fetch(issuer+'/.well-known/jwks.json',{signal:AbortSignal.timeout(10000)});if(!response.ok)throw Error('AUTH_UNAVAILABLE');publicKeys=(await response.json()).keys;keysUntil=Date.now()+300000;}
 const key=publicKeys.find(k=>k.kid===header.kid&&k.kty==='RSA');if(!key)throw Error('UNAUTHORIZED');
 const crypto=require('node:crypto');if(!crypto.verify('RSA-SHA256',Buffer.from(parts[0]+'.'+parts[1]),crypto.createPublicKey({key,format:'jwk'}),Buffer.from(parts[2],'base64url')))throw Error('UNAUTHORIZED');
 const user=await cognito.send(new AdminGetUserCommand({UserPoolId:'us-east-1_gtCR3ndzT',Username:claims.sub}));if(!user.Enabled)throw Error('UNAUTHORIZED');return {user,claims};
}
function merchantLifecycleClient(raw,{endingCampaignId}={}){
 return {send:async command=>{
  const name=command.constructor.name;
  if(!['PutCommand','UpdateCommand','DeleteCommand','TransactWriteCommand'].includes(name))return raw.send(command);
  const actor=scope.getStore();
  if(!actor?.sub||!actor.businessId)throw Error('VERIFIED_MERCHANT_SCOPE_REQUIRED');
  // Legacy registration photos have no immutable subject in their S3 prefix.
  // Prevent another restaurant from adding a new reference during cleanup.
  const legacyPhoto=/https:\/\/order-receiver-business-photos-dev-1755170214\.s3\.amazonaws\.com\/business-photos\/registration\/[A-Za-z0-9_.-]+/g;
  const requestedPhotos=JSON.stringify(command.input).match(legacyPhoto)||[];
  if(requestedPhotos.length){
   const {Item:business}=await raw.send(new GetCommand({TableName:businessesTable,Key:{businessId:actor.businessId},ConsistentRead:true}));
   for(const photo of requestedPhotos)if(!business||!['businessPhotoUrl','businessPhoto','logoUrl','photoUrl','imageUrl'].some(k=>business[k]===photo))throw Error('CROSS_BUSINESS_ASSET_REFERENCE');
  }
  const ownedPhoto=/https:\/\/wizz-merchants-staging-businessphotosbucket-up3j1qega8m5\.s3\.amazonaws\.com\/merchants\/([A-Za-z0-9_-]+)\/[A-Za-z0-9_-]+\/[A-Za-z0-9_.-]+/g;
  for(const match of JSON.stringify(command.input).matchAll(ownedPhoto)){
   if(match[1]===actor.businessId)continue;
   const globalProductId=command.input.Item?.globalProductId;
   if(!globalProductId)throw Error('CROSS_BUSINESS_ASSET_REFERENCE');
   const {Item:catalog}=await raw.send(new GetCommand({TableName:'WhizzMerchants_GlobalProducts',Key:{globalProductId},ConsistentRead:true}));
   if(!catalog||!JSON.stringify(catalog).includes(match[0]))throw Error('CROSS_BUSINESS_ASSET_REFERENCE');
  }
  let businessWrite=false;
  const auditItems=[];
  const fences=actor.administrationGuards || actor.deviceGuards || [
   {ConditionCheck:{TableName:deletionTable,Key:{pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+actor.sub,sk:'META'},ConditionExpression:'attribute_not_exists(pk)'}},
   {ConditionCheck:{TableName:deletionTable,Key:{pk:'BUSINESS_LIFECYCLE#MERCHANT#'+actor.businessId,sk:'META'},ConditionExpression:'attribute_not_exists(pk)'}},
   {ConditionCheck:{TableName:businessesTable,Key:{businessId:actor.businessId},ConditionExpression:'ownerId = :sub AND cognitoUserId = :sub AND attribute_not_exists(deletionRequestId)'+ownerFence,...(productionCatalog?{ExpressionAttributeNames:ownerFenceNames}:{}),ExpressionAttributeValues:{':sub':actor.sub,...ownerFenceValues}}}
  ];
  const items=name==='TransactWriteCommand'?command.input.TransactItems.map(x=>({...x})):[{[name.slice(0,-7)]:{...command.input}}];
  const menuChanges=items.some(x=>{const op=x.Put||x.Update||x.Delete;return menuTables.includes(op?.TableName);});
  let menuDraftWrite;
  if(menuChanges&&!items.some(x=>x.Update?.Key?.sk==='MENU_DRAFT#META')){menuDraftWrite=require('./menu-draft-version').menuDraftVersion(actor.businessId);items.push(menuDraftWrite);}
  const sharingGuards=[];
  for(let i=0;i<items.length;i++)if((items[i].Put||items[i].Update||items[i].Delete)?.TableName===discountsTable){if(actor.deviceGuards)throw Error('DEVICE_WRITE_SCOPE_INVALID');items[i]=await require('./campaign-version').ownerOperation(raw,items[i],actor.businessId,{GetCommand,expectedRevision:actor.campaignBaseRevision,lockGuards:sharingGuards,discountsTable,endingCampaignId});}
  items.push(...sharingGuards);
  for(const item of items){
   // Only this server-created version update may accompany a device menu mutation.
   if(item===menuDraftWrite)continue;
   const operation=item.Put||item.Update||item.Delete||item.ConditionCheck;
   if(actor.administrationGuards && !item.ConditionCheck &&
      ![...menuTables,'WhizzMerchants_BusinessWorkingHours'].includes(operation?.TableName))
    throw Error('ADMINISTRATION_WRITE_SCOPE_INVALID');
   if(actor.administrationGuards && operation?.TableName==='WhizzMerchants_BusinessWorkingHours' &&
      (item.Put?.Item.businessId||operation.Key?.businessId)!==actor.businessId)
    throw Error('ADMINISTRATION_WRITE_SCOPE_INVALID');
   if(actor.deviceGuards && !['WizzOrders','WhizzMerchants_Products','WhizzMerchants_BusinessWorkingHours'].includes(operation?.TableName))throw Error('DEVICE_WRITE_SCOPE_INVALID');
   if(actor.deviceGuards && operation?.TableName==='WhizzMerchants_Products'){
    if(!item.Update)throw Error('DEVICE_WRITE_SCOPE_INVALID');
    operation.ConditionExpression=(operation.ConditionExpression?'('+operation.ConditionExpression+') AND ':'')+'businessId=:deviceBranch';
    operation.ExpressionAttributeValues={...operation.ExpressionAttributeValues,':deviceBranch':actor.businessId};
   }
   if(actor.deviceGuards && operation?.TableName==='WhizzMerchants_BusinessWorkingHours' && (item.Put?.Item.businessId||operation.Key?.businessId)!==actor.businessId)throw Error('DEVICE_WRITE_SCOPE_INVALID');
   if(operation?.TableName==='WizzOrders'){
    const record=item.Put?.Item||(await raw.send(new GetCommand({TableName:operation.TableName,Key:operation.Key,ConsistentRead:true}))).Item;
    const field=record?.businessId?'businessId':record?.storeId?'storeId':record?.merchantId?'merchantId':null;
    if(!field||record[field]!==actor.businessId)throw Error('ORDER_BUSINESS_SCOPE_INVALID');
    const requestedOrderStatus=operation.ExpressionAttributeValues?.[':status'];
    if(item.Update&&requestedOrderStatus==='confirmed'){
     const ack=await require('./merchant-response-ack').acceptanceAck(raw,record,actor,new Date().toISOString());
     if(ack)auditItems.push(ack);
    }

    // Authentication-only packages do not contain the order writer policy.
    // Order mutations must still load and enforce it before any transaction.
    const {fenceMerchantOrderOperation,canonicalFinancialPreparation}=require('./legacy-order-policy');
    if(!item.ConditionCheck)fenceMerchantOrderOperation(item,record);
    const storedOrderStatus=item.ConditionCheck?undefined:canonicalFinancialPreparation(item,record);
    if(actor.deviceGuards&&item.Put)throw Error('DEVICE_ORDER_CREATE_FORBIDDEN');
    if(actor.deviceOrder){
     if(record.orderId!==actor.deviceOrder.id && operation.Key?.PK!=='ORDER#'+actor.deviceOrder.id)throw Error('ORDER_BUSINESS_SCOPE_INVALID');
     if(!item.Update || !['confirmed','rejected','preparing','ready'].includes(actor.deviceOrder.targetStatus) || requestedOrderStatus!==actor.deviceOrder.targetStatus)throw Error('DEVICE_ORDER_ACTION_INVALID');
     if(item.Update){
      const now=new Date().toISOString(),id=require('node:crypto').randomUUID();
      auditItems.push({Put:{TableName:'staging-MerchantPlatform',Item:{pk:'BRANCH#'+actor.businessId,sk:'STAFF_AUDIT#OPERATIONS#'+now+'#'+id,ownerId:actor.ownerId,businessId:actor.businessId,actorId:actor.sub,actorName:actor.actorName||'',roleName:actor.roleName||'',deviceId:actor.deviceId,sessionId:actor.sessionId,actorType:actor.actorType||'MEMBER',permissionVersion:actor.permissionVersion,policyVersion:actor.policyVersion||0,action:'ORDER_STATUS_CHANGED',entityId:actor.deviceOrder.id,result:'SUCCEEDED',createdAt:now,before:{status:actor.deviceOrder.expectedStatus},after:{status:storedOrderStatus}},ConditionExpression:'attribute_not_exists(pk)'}});
      operation.ConditionExpression=(operation.ConditionExpression?'('+operation.ConditionExpression+') AND ':'')+'#deviceExpectedStatus=:deviceExpectedStatus';
      operation.ExpressionAttributeNames={...operation.ExpressionAttributeNames,'#deviceExpectedStatus':'status'};
      operation.ExpressionAttributeValues={...operation.ExpressionAttributeValues,':deviceExpectedStatus':actor.deviceOrder.expectedStatus};
      if(actor.kitchenOrder){
       operation.ExpressionAttributeNames={...operation.ExpressionAttributeNames,'#kitchenRev':'rev'};
       operation.ConditionExpression+=' AND '+(actor.deviceOrder.expectedRevision===null?'attribute_not_exists(#kitchenRev)':'#kitchenRev=:kitchenRev');
       if(actor.deviceOrder.expectedRevision!==null)operation.ExpressionAttributeValues[':kitchenRev']=actor.deviceOrder.expectedRevision;
      }
      operation.UpdateExpression+=', lastStaffActorId=:deviceActorId';
      operation.ExpressionAttributeValues[':deviceActorId']=actor.sub;
     }
    }
    if(!item.Put){
     operation.ConditionExpression=(operation.ConditionExpression?'('+operation.ConditionExpression+') AND ':'')+'#lifecycleOrderBusiness=:lifecycleOrderBusiness';
     operation.ExpressionAttributeNames={...operation.ExpressionAttributeNames,'#lifecycleOrderBusiness':field};
     operation.ExpressionAttributeValues={...operation.ExpressionAttributeValues,':lifecycleOrderBusiness':actor.businessId};
    }
   }
   if(operation?.TableName===businessesTable){
    if(businessWrite||item.Put||!operation.Key||operation.Key.businessId!==actor.businessId)throw Error('BUSINESS_WRITE_SCOPE_INVALID');
    businessWrite=true;
    operation.ConditionExpression=(operation.ConditionExpression?'('+operation.ConditionExpression+') AND ':'')+'#lifecycleOwner = :lifecycleSubject AND #lifecycleCognito = :lifecycleSubject AND attribute_not_exists(#lifecycleDeletion)'+ownerFence;
    operation.ExpressionAttributeNames={...operation.ExpressionAttributeNames,'#lifecycleOwner':'ownerId','#lifecycleCognito':'cognitoUserId','#lifecycleDeletion':'deletionRequestId',...ownerFenceNames};
    operation.ExpressionAttributeValues={...operation.ExpressionAttributeValues,':lifecycleSubject':actor.ownerId||actor.sub,...ownerFenceValues};
   }
  }
  if(actor.deviceGuards && items.some(x=>(x.Put||x.Update||x.Delete||x.ConditionCheck)?.TableName==='WhizzMerchants_BusinessWorkingHours'))auditItems.push(...await require('./branch-device-hours-audit').prepare(raw,actor,items));
  if(name!=='TransactWriteCommand'){
   if(command.input.ReturnValues&&!['NONE','ALL_NEW'].includes(command.input.ReturnValues))throw Error('UNSUPPORTED_GUARDED_RETURN_VALUES');
   delete Object.values(items[0])[0].ReturnValues;
  }
  const result=await raw.send(new TransactWriteCommand({TransactItems:[...(businessWrite?fences.slice(0,2):fences),...items,...auditItems]}));
  if(command.input.ReturnValues==='ALL_NEW'){
   const read=await raw.send(new GetCommand({TableName:command.input.TableName,Key:command.input.Key,ConsistentRead:true}));
   return {...result,Attributes:read.Item};
  }
  return result;
 }};
}
function merchantHandler(handler,{db,cognito=new CognitoIdentityProviderClient({region:'us-east-1'}),deviceOrders=false,deviceMenu=false,deviceHours=false}){
 return async(event,context)=>{
  if(event.httpMethod==='OPTIONS')return handler(event,context);
  const headers={'Content-Type':'application/json','Access-Control-Allow-Origin':'*'};
  try{
   const token=/^Bearer (\S+)$/.exec(event.headers?.Authorization||event.headers?.authorization||'')?.[1];
   if(!token)throw Error('UNAUTHORIZED');
   if((deviceOrders||deviceMenu||deviceHours) && event.path?.startsWith('/branch-device/')) {
    const access=require('./branch-device-access');
    const actor=deviceOrders?await access.orders(db,event):await access.operations(db,event,deviceMenu?'menu':'hours');
    const path=event.path.slice('/branch-device'.length);
    const delegated={...event,path,resource:event.resource?.replace('/branch-device',''),body:JSON.stringify({...JSON.parse(event.body||'{}'),businessId:actor.businessId})};
    const result=await scope.run(actor,()=>handler(delegated,context));
    await require('../auth/branch_devices').tx(db,actor.deviceGuards);
    return deviceOrders?access.projectOrders(result,actor):result;
   }
   const {user,claims}=await liveMerchantIdentity(cognito,token);
   const sub=(user.UserAttributes||[]).find(a=>a.Name==='sub')?.Value;
   // GetUser authenticates before any claim is used as an authority.
   if(!sub||claims.sub!==sub||claims.iss!=='https://cognito-idp.us-east-1.amazonaws.com/us-east-1_gtCR3ndzT'||(claims.token_use==='access'?claims.client_id:claims.aud)!=='4qabvh11nmghmf9fmc6e6ludd2')throw Error('UNAUTHORIZED');
   if(event.queryStringParameters?.administration==='true' && (deviceOrders||deviceMenu||deviceHours)){
    let body;try{body=JSON.parse(event.body||'{}');}catch(_){throw Object.assign(Error('INVALID_JSON'),{status:400});}
    if(!body||typeof body!=='object'||Array.isArray(body))throw Object.assign(Error('INVALID_JSON'),{status:400});
    const id=event.queryStringParameters.businessId;
    const scopes=[event.pathParameters?.businessId,body.businessId].filter(value=>value!==undefined);
    if(typeof id!=='string'||!/^[\w-]{1,150}$/.test(id)||scopes.some(value=>value!==id))
     throw Object.assign(Error('BRANCH_SCOPE_CONFLICT'),{status:403});
    const administrative=require('./merchant-administration');
    const required=administrative.operation(deviceOrders?'orders':deviceMenu?'menu':'hours',event,body);
    const devices=require('../auth/branch_devices');
    const branch=await devices.branch(db,id);
    const access=branch.ownerId===sub?null:await administrative.membership(db,sub,id);
    if(access&&(required.some(permission=>!access.authorization.permissions.includes(permission))||
        !access.manager&&!(deviceOrders&&event.queryStringParameters.view==='analytics')))
     throw Object.assign(Error('PERMISSION_REQUIRED'),{status:403});
    const common=access?.common??devices.guards(branch);
    await devices.tx(db,common);
    const actor={sub,businessId:id,ownerId:access?.b.ownerId??branch.ownerId,administrationGuards:common,
      canClassifyMenu:!access||access.authorization.permissions.includes('menu.edit'),
      ...(access?{permissionVersion:access.m.version,policyVersion:access.authorization.policy.version,
       actorName:access.m.displayName,roleName:access.m.role}: {})};
    const result=await scope.run(actor,()=>handler(event,context));
    await devices.tx(db,common);
    return deviceOrders&&event.queryStringParameters.view!=='analytics'
      ?require('./branch-device-access').projectOrders(result,actor):result;
   }
   let cursor,owned=[];
   do{
    const page=await db.send(new ScanCommand({TableName:businessesTable,ExclusiveStartKey:cursor,ConsistentRead:true,FilterExpression:'ownerId = :sub OR cognitoUserId = :sub',ExpressionAttributeValues:{':sub':sub}}));
    owned.push(...page.Items||[]);cursor=page.LastEvaluatedKey;
   }while(cursor);
   let body={};try{body=JSON.parse(event.body||'{}');}catch(_){}
   const requestedIds=[event.pathParameters?.businessId,event.queryStringParameters?.businessId,body?.businessId].filter(id=>id!==undefined);
   if(requestedIds.some(id=>typeof id!=='string'||!id.trim()||id.length>150))throw Object.assign(Error('INVALID_BRANCH_SCOPE'),{status:400});
   if(new Set(requestedIds).size>1)throw Object.assign(Error('BRANCH_SCOPE_CONFLICT'),{status:403});
   const requested=requestedIds[0];
   const business=requested?owned.find(b=>b.businessId===requested):(owned.length===1?owned[0]:null);
   if(!business||business.ownerId!==sub||business.cognitoUserId!==sub)throw Error('OWNER_REQUIRED');
   if(business.deletionRequestId)throw Error('ACCOUNT_CLOSING');
   return await scope.run({sub,businessId:business.businessId,campaignBaseRevision:event.queryStringParameters?.baseRevision},()=>handler(event,context));
  }catch(e){
   const unauthorized=['UNAUTHORIZED','NotAuthorizedException','UserNotFoundException','InvalidParameterException'].includes(e.code||e.name)||e.message==='UNAUTHORIZED';
   const forbidden=['OWNER_REQUIRED','ACCOUNT_CLOSING'].includes(e.message);
   return {statusCode:e.status||(unauthorized?401:forbidden?403:503),headers,body:JSON.stringify({code:e.status?e.message:unauthorized?'UNAUTHORIZED':forbidden?e.message:'AUTH_UNAVAILABLE',message:unauthorized?'يرجى تسجيل الدخول':forbidden?'لا يمكن تنفيذ العملية على هذا المطعم':'تعذر التحقق؛ أعد المحاولة'})};
  }
 };
}
async function beginMerchantUpload(raw){
 const actor=scope.getStore();if(!actor?.sub||!actor.businessId)throw Error('VERIFIED_MERCHANT_SCOPE_REQUIRED');
 const id=require('node:crypto').randomUUID(),key={pk:'ACCOUNT_OPERATION#MERCHANT#'+actor.sub,sk:'UPLOAD#'+id};
 await merchantLifecycleClient(raw).send(new PutCommand({TableName:deletionTable,Item:{...key,subjectId:actor.sub,businessId:actor.businessId,operationId:id,expiresAt:Math.floor(Date.now()/1000)+3600},ConditionExpression:'attribute_not_exists(pk)'}));
 return ()=>raw.send(new DeleteCommand({TableName:deletionTable,Key:key,ConditionExpression:'operationId=:id',ExpressionAttributeValues:{':id':id}}));
}
module.exports={liveMerchantIdentity,merchantRequestContext:scope,merchantLifecycleClient,merchantHandler,beginMerchantUpload};
