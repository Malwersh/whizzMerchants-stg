'use strict';
const {InitiateAuthCommand,RespondToAuthChallengeCommand,GetUserCommand}=require('@aws-sdk/client-cognito-identity-provider');
const {GetCommand,QueryCommand}=require('@aws-sdk/lib-dynamodb');
const {createHash}=require('node:crypto');
const devices=require('./branch_devices');
const staff=require('./branch_staff');
const policyAccess=require('./staff_policy_access');
const onboarding=require('./person_onboarding');
const {phone}=onboarding;
const T='staging-MerchantPlatform';
const now=()=>Math.floor(Date.now()/1000);
const hash=value=>createHash('sha256').update(value).digest('hex');
const fail=(code,status=409)=>{throw Object.assign(Error(code),{status});};
const get=async(db,key)=>(await db.send(new GetCommand({TableName:T,Key:key,ConsistentRead:true}))).Item;
const put=(row,previous)=>({Put:{TableName:T,Item:row,
 ConditionExpression:previous?'#v=:v AND expiresAt>:now':'attribute_not_exists(pk)',
 ...(previous?{ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':previous.version,':now':now()}}:{})}});

async function run({db,cognito},event,input){
 const recovery=input.action.startsWith('pin_recovery_');
 const ownerRecovery=recovery&&input.action.startsWith('pin_recovery_owner_');
 const owner=ownerRecovery||input.action.startsWith('owner_setup_');
 const action=input.action.replace(/^(owner_setup_|pin_recovery_(owner_|staff_))/,'staff_activation_');
 const fields=(owner||recovery?{
  staff_activation_start:['operatorRef'],
  staff_activation_verify:['session','code'],
  staff_activation_pin:['session','pin'],
 }:{
  staff_activation_start:['requestId','assignmentVersion','registration','operatorRef'],
  staff_activation_verify:['session','code','registrationConsent'],
  staff_activation_accept:['session'],
  staff_activation_pin:['session','pin'],
 })[action];
 if(event.httpMethod!=='POST'||!Array.isArray(fields)||Object.keys(input).some(key=>key!=='action'&&!fields.includes(key)))fail('INVALID_STAFF_REQUEST',400);
 const token=(event.headers?.Authorization||event.headers?.authorization||'').replace(/^Bearer /,'');
 const {b,d}=await devices.reception(db,token);
 const deviceGuard=devices.check(d,' AND #state=:active AND expiresAt>:now',{':active':'ACTIVE',':now':now()});
 deviceGuard.ConditionCheck.ExpressionAttributeNames['#state']='status';
 const common=[...devices.guards(b),deviceGuard];
 if(owner&&!recovery&&d.kind==='PERSONAL')fail('DEVICE_SCOPE_REQUIRED',403);
 const purpose=recovery?(owner?'OWNER_PIN_RECOVERY':'MEMBER_PIN_RECOVERY'):owner?'OWNER_PIN':'STAFF_ACTIVATION';
 const key=session=>({pk:d.pk,sk:'DEVICE_PAIRING_CHALLENGE#'+(recovery?purpose+'#':owner?'OWNER#':'STAFF#')+hash(session)});
 const clientId=process.env.COGNITO_CLIENT_ID;
 const start=action==='staff_activation_start';
 if(!start&&(typeof input.session!=='string'||!input.session||input.session.length>4096))fail('INVALID_STAFF_REQUEST',400);
 const proof=start?null:await get(db,key(input.session));
 if(!start&&(!proof||proof.deviceId!==d.deviceId||proof.deviceVersion!==d.version||
    proof.purpose!==purpose||proof.expiresAt<=now()))fail('STAFF_ACTIVATION_EXPIRED');
 const setup=recovery||(start?input.operatorRef!==undefined:proof.flow==='MEMBER_PIN');
 let memberPhone,invite,member,identityGuard,requestId,version,destination,candidate,ownerPin;
 if(owner){
  if(start?input.operatorRef!==devices.operatorReference(token,b.ownerId):proof.subjectId!==b.ownerId)fail('OWNER_REQUIRED',403);
  const profile=await get(db,{pk:'PERSON#'+b.ownerId,sk:'PROFILE'});
  if(profile?.subjectId!==b.ownerId||!profile.phoneNumber)fail('PHONE_UNAVAILABLE',403);
  destination=phone(profile.phoneNumber);
  identityGuard={ConditionCheck:{TableName:T,Key:{pk:profile.pk,sk:profile.sk},
   ConditionExpression:'subjectId=:sub AND phoneNumber=:phone',
   ExpressionAttributeValues:{':sub':b.ownerId,':phone':profile.phoneNumber}}};
  ownerPin=await get(db,{pk:d.pk,sk:'PIN#'+b.ownerId});
  if(!recovery&&ownerPin&&devices.validOwnerPin({...ownerPin,attempts:0},b)&&!devices.validOwnerPin(ownerPin,b)){
   fail('PIN_RESET_REQUIRED');
  }
 }else if(setup){
  if(start){
   if(input.requestId!==undefined||input.assignmentVersion!==undefined||input.registration!==undefined||
      typeof input.operatorRef!=='string'||!/^[A-Za-z0-9_-]{43}$/.test(input.operatorRef))fail('INVALID_STAFF_REQUEST',400);
   let cursor;
   do{
    const page=await db.send(new QueryCommand({TableName:T,
     KeyConditionExpression:'pk=:pk AND begins_with(sk,:sk)',ExpressionAttributeValues:{':pk':d.pk,':sk':'MEMBER#'},
     ConsistentRead:true,ExclusiveStartKey:cursor}));
    member=(page.Items||[]).find(row=>typeof row.subjectId==='string'&&
     devices.operatorReference(token,row.subjectId)===input.operatorRef);
    cursor=page.LastEvaluatedKey;
   }while(cursor&&!member);
  }else{
   member=await get(db,{pk:d.pk,sk:'MEMBER#'+proof.subjectId});
  }
  if(member?.status!=='ACTIVE'||member.ownerId!==b.ownerId||member.businessId!==b.businessId||
     (!start&&member.version!==proof.membershipVersion))fail('MEMBERSHIP_REQUIRED',403);
  const profile=await get(db,{pk:'PERSON#'+member.subjectId,sk:'PROFILE'});
  if(profile?.subjectId!==member.subjectId)fail('PHONE_UNAVAILABLE',403);
  destination=phone(profile.phoneNumber);
  memberPhone=profile.phoneNumber;
  identityGuard=devices.check(member);
  candidate=member;
 }else{
  requestId=start?input.requestId:proof.requestId;
  if(typeof requestId!=='string'||!/^[a-f0-9-]{36}$/.test(requestId))fail('INVALID_STAFF_REQUEST',400);
  invite=await get(db,{pk:d.pk,sk:'INVITE#'+requestId});
  version=start?input.assignmentVersion:proof.assignmentVersion;
  const accepted=proof?.status==='ACCEPTED'||proof?.status==='PIN_READY';
  if(invite?.ownerId!==b.ownerId||invite.businessId!==b.businessId||
     invite.version!==(accepted?version+1:version)||invite.expiresAt<=now()||
     (accepted?(invite.status!=='ACCEPTED'||invite.acceptedBy!==proof.subjectId):invite.status!=='PENDING')){
   fail('INVITATION_EXPIRED_OR_CHANGED');
  }
  destination=phone(invite.phoneNumber);
  identityGuard=devices.check(invite,' AND expiresAt>:now',{':now':now()});
  candidate={...invite,status:'ACTIVE'};
 }
 const recoverySubject=owner?b.ownerId:member?.subjectId;
 const recoveryPin=recovery?await get(db,{pk:d.pk,sk:'PIN#'+recoverySubject}):null;
 if(recovery&&(!recoveryPin||recoveryPin.subjectId!==recoverySubject||
    recoveryPin.businessId!==b.businessId||recoveryPin.ownerId!==b.ownerId||
    (recoveryPin.actorType==='OWNER')!==owner))fail('PIN_RESET_REQUIRED');
 if(proof&&proof.phoneHash!==hash(destination))fail('STAFF_ACTIVATION_EXPIRED');
 const policy=!owner&&(candidate.permissionSchema!==undefined||policyAccess.centralMode())?await policyAccess.read(db):null;
 if(invite?.permissionSchema===2)policyAccess.validateInvitation(invite.grant,policy,b.businessId);
 const grant=owner?null:await policyAccess.employee(db,candidate,b.businessId,policy);
 if(!owner&&!policyAccess.canOperate(candidate,grant))fail('STORE_PERMISSION_REQUIRED',403);
 const memberRecoveryGuards=recovery&&!owner?[
  {ConditionCheck:{TableName:'staging-AccountDeletion',Key:{pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+member.subjectId,sk:'META'},
   ConditionExpression:'attribute_not_exists(pk)'}},
  {ConditionCheck:{TableName:T,Key:{pk:'PERSON#'+member.subjectId,sk:'PROFILE'},
   ConditionExpression:'subjectId=:sub AND phoneNumber=:phone',
   ExpressionAttributeValues:{':sub':member.subjectId,':phone':memberPhone}}},
 ]:[];
 const current=[...common,identityGuard,...memberRecoveryGuards,...(grant?[grant.fence]:[])];
 const activationAudit=(actor,action)=>put({...devices.audit(b,actor,action),
  deviceId:d.deviceId,...(owner?{actorType:'OWNER'}:requestId?{requestId,assignmentVersion:version}:{membershipVersion:member.version})});

 if(start){
  if(owner&&!recovery&&devices.validOwnerPin(ownerPin,b))return {pinReady:true};
  if(!owner&&!setup&&(typeof invite.displayName!=='string'||!invite.displayName.trim()))fail('INVITATION_UNAVAILABLE');
  await devices.tx(db,current);
  const registration=input.registration;
  if(registration!==undefined){
   if(!registration||typeof registration!=='object'||Array.isArray(registration)||
      Object.keys(registration).some(k=>!['firstName','lastName','email','acknowledgementVersion','legalAccepted','legalAcceptance'].includes(k))){
    fail('INVALID_STAFF_REQUEST',400);
   }
   await onboarding.route({db,cognito}, {httpMethod:'POST',path:'/auth/person-registration',
    body:JSON.stringify({...registration,phoneNumber:destination})});
  }
  const expiresAt=now()+180;
  const result=await cognito.send(new InitiateAuthCommand({ClientId:clientId,AuthFlow:'CUSTOM_AUTH',AuthParameters:{USERNAME:destination}}));
  if(!result.Session||result.ChallengeName!=='CUSTOM_CHALLENGE')fail('PHONE_UNAVAILABLE');
  await devices.tx(db,[...current,put({...key(result.Session),purpose,
   ...(owner?{subjectId:b.ownerId,pinVersion:ownerPin?.version??0}:setup?{flow:'MEMBER_PIN',subjectId:member.subjectId,membershipVersion:member.version}:{requestId,assignmentVersion:version}),
   ...(recovery?{pinVersion:recoveryPin.version}:{}),
   phoneHash:hash(destination),
   username:result.ChallengeParameters?.USER_ID_FOR_SRP||destination,
   deviceId:d.deviceId,deviceVersion:d.version,expiresAt,version:1,status:'PENDING',
   ...(registration?{registration:true}:{})}),activationAudit(owner?b.ownerId:null,owner?'OWNER_OTP_STARTED':'STAFF_OTP_STARTED')]);
  return {session:result.Session,maskedPhone:destination.replace(/\d(?=\d{4})/g,'*')};
 }
 if(action==='staff_activation_verify'){
  if(proof.status!=='PENDING'||typeof input.code!=='string'||!/^\d{6}$/.test(input.code))fail('INVALID_CODE',400);
  await devices.tx(db,current);
  const result=await cognito.send(new RespondToAuthChallengeCommand({ClientId:clientId,ChallengeName:'CUSTOM_CHALLENGE',
   Session:input.session,ChallengeResponses:{USERNAME:proof.username,ANSWER:input.code}}));
  if(!result.AuthenticationResult?.AccessToken){
   const next=result.Session&&result.Session!==input.session?result.Session:null;
   if(next)await devices.tx(db,[...current,put({...proof,status:'USED',version:proof.version+1},proof),
    put({...proof,...key(next),version:1})]);
   return {verified:false,session:next};
  }
  const user=await cognito.send(new GetUserCommand({AccessToken:result.AuthenticationResult.AccessToken}));
  const attrs=Object.fromEntries((user.UserAttributes||[]).map(row=>[row.Name,row.Value]));
  if(!attrs.sub||(owner?attrs.sub!==b.ownerId:attrs.sub===b.ownerId||(setup&&attrs.sub!==member.subjectId))||attrs.phone_number!==destination||attrs.phone_number_verified!=='true')fail('PHONE_UNAVAILABLE',403);
  if(proof.registration){
   const consent=input.registrationConsent;
   if(!consent||typeof consent!=='object'||Array.isArray(consent)||
      Object.keys(consent).some(k=>!['acknowledgementVersion','legalAccepted','legalAcceptance'].includes(k)))fail('INVALID_STAFF_REQUEST',400);
   await onboarding.route({db,cognito,authenticate:async()=>({claims:{sub:attrs.sub},
    user:{...user,Enabled:true,UserStatus:'CONFIRMED'}})},{
    httpMethod:'POST',path:'/auth/person-profile',
    body:JSON.stringify({...consent,registrationRole:'employee'}),
   });
  }
  await devices.tx(db,[...current,put({...proof,subjectId:attrs.sub,status:!owner&&setup&&!recovery?'ACCEPTED':'VERIFIED',version:proof.version+1},proof),activationAudit(attrs.sub,owner?'OWNER_OTP_VERIFIED':'STAFF_OTP_VERIFIED')]);
  if(recovery)return {verified:true};
  if(owner)return {verified:true,pinReady:devices.validOwnerPin(ownerPin,b),
   businessName:b.businessName||b.name||'',branchName:b.branchName||b.businessName||b.name||''};
  if(setup)return {verified:true,accepted:true,pinReady:await devices.staffPinReady(db,d,member)};
  return {verified:true,businessName:b.businessName||b.name||'',branchName:b.branchName||b.businessName||b.name||'',
   displayName:invite.displayName,role:invite.grant?.roleNameAr||invite.role,
   permissions:grant?.permissions||[]};
 }
 if(recovery){
  if(proof.status==='PIN_READY'&&recoveryPin.version===proof.pinVersion+1){
   await devices.tx(db,[...current,devices.check(recoveryPin)]);
   return {pinReady:true};
  }
  if(proof.status!=='VERIFIED'||proof.pinVersion!==recoveryPin.version)fail('STAFF_ACTIVATION_EXPIRED');
  if(typeof input.pin!=='string'||!/^\d{6}$/.test(input.pin))fail('INVALID_PIN',400);
  await devices.saveDevicePin(db,{b,d,sub:recoverySubject,pin:input.pin,membership:member,
   expectedPinVersion:proof.pinVersion,
   common:[...devices.guards(b),...(owner?[identityGuard]:memberRecoveryGuards),...(grant?[grant.fence]:[]),
    put({...proof,status:'PIN_READY',version:proof.version+1},proof),activationAudit(recoverySubject,'RECOVER_PIN')]});
  return {pinReady:true};
 }
 if(owner){
  if(!['VERIFIED','PIN_READY'].includes(proof.status))fail('STAFF_ACTIVATION_EXPIRED');
  if(devices.validOwnerPin(ownerPin,b)){
   await devices.tx(db,[...current,devices.check(ownerPin)]);
   return {pinReady:true};
  }
  if(proof.status!=='VERIFIED')fail('STAFF_ACTIVATION_EXPIRED');
  if(typeof input.pin!=='string'||!/^\d{6}$/.test(input.pin))fail('INVALID_PIN',400);
  await devices.saveDevicePin(db,{b,d,sub:b.ownerId,pin:input.pin,expectedPinVersion:proof.pinVersion,
   common:[...devices.guards(b),identityGuard,put({...proof,status:'PIN_READY',version:proof.version+1},proof)]});
  return {pinReady:true};
 }
 const accepted=['ACCEPTED','PIN_READY'].includes(proof.status);
 if(!['VERIFIED','ACCEPTED','PIN_READY'].includes(proof.status))fail('STAFF_ACTIVATION_EXPIRED');
 if(action==='staff_activation_accept'&&!accepted){
  const context={db,sub:proof.subjectId,phone,identity:{user:{UserAttributes:[
   {Name:'phone_number',Value:destination},{Name:'sub',Value:proof.subjectId},{Name:'phone_number_verified',Value:'true'},
  ]}},activationWrites:[deviceGuard,put({...proof,status:'ACCEPTED',version:proof.version+1},proof)]};
  const result=await staff.route(context,{httpMethod:'POST'},{action:'accept',businessId:b.businessId,requestId,baseVersion:version});
  return {accepted:true,pinReady:await devices.staffPinReady(db,d,result.membership)};
 }
 if(!accepted)fail('STAFF_ACTIVATION_EXPIRED');
 member??=await get(db,{pk:d.pk,sk:'MEMBER#'+proof.subjectId});
 if(member?.status!=='ACTIVE'||member.ownerId!==b.ownerId||(!setup&&member.acceptedInviteId!==requestId))fail('MEMBERSHIP_REQUIRED',403);
 const authorization=await policyAccess.employee(db,member,b.businessId);
 if(!policyAccess.canOperate(member,authorization))fail('STORE_PERMISSION_REQUIRED',403);
 const pinReady=await devices.staffPinReady(db,d,member);
 if(action==='staff_activation_accept'||pinReady)return {accepted:true,pinReady};
 if(typeof input.pin!=='string'||!/^\d{6}$/.test(input.pin))fail('INVALID_PIN',400);
 await devices.saveDevicePin(db,{b,d,sub:proof.subjectId,pin:input.pin,membership:member,
  common:[...devices.guards(b),...(!setup?[identityGuard]:[]),...(authorization?[authorization.fence]:[]),
   put({...proof,status:'PIN_READY',version:proof.version+1},proof)],initialOnly:true});
 return {accepted:true,pinReady:true};
}
module.exports={run};
