'use strict';
const {InitiateAuthCommand,RespondToAuthChallengeCommand,GetUserCommand}=require('@aws-sdk/client-cognito-identity-provider');
const devices=require('./branch_devices');
const {GetCommand,TransactWriteCommand}=require('@aws-sdk/lib-dynamodb');
const {createHash}=require('node:crypto');
const fail=(code,status=400)=>{throw Object.assign(Error(code),{status});};
const T='staging-MerchantPlatform';
const seconds=()=>Math.floor(Date.now()/1000);
const challengeKey=(sub,session)=>({pk:'PERSON#'+sub,sk:'DEVICE_PAIRING_CHALLENGE#'+createHash('sha256').update(session).digest('hex')});
const createChallenge=(sub,session,fields)=>({Put:{TableName:T,
 Item:{...fields,...challengeKey(sub,session),status:'PENDING',version:1},
 ConditionExpression:'attribute_not_exists(pk)'}});
async function route(ctx,event,input){
 const {identity,sub,cognito}=ctx;
 const confirmPersonal=input.action==='confirm_personal_device';
 if(!['pairing_phone_info','pairing_phone_start','pairing_phone_confirm','create_pairing','confirm_personal_device'].includes(input.action))return devices.management(ctx,event,input);
 // Resolve ownership before any SMS; never accept a destination from the client.
 const branchInfo=await devices.management(ctx,{...event,httpMethod:'GET',queryStringParameters:{businessId:input.businessId}},{});
 if(input.action==='create_pairing')fail('PAIRING_PHONE_REQUIRED',403);
 const personalPin=input.purpose==='PERSONAL_PIN';
 const personalDevice=input.purpose==='PERSONAL_DEVICE';
 const pairingApproval=input.purpose==='PAIRING_APPROVAL';
 const approvalFields=['requestId','review','version','name'];
 let approval,approvalDigest;
 if(pairingApproval){
  if(!input.approval||typeof input.approval!=='object'||
     Object.keys(input.approval).length!==approvalFields.length||
     !approvalFields.every(k=>Object.hasOwn(input.approval,k)))fail('INVALID_DEVICE_REQUEST');
  approval=Object.fromEntries(approvalFields.map(k=>[k,input.approval[k]]));
  approvalDigest=createHash('sha256').update(JSON.stringify(approval)).digest('hex');
 }
 const allowed=['action','businessId','name','session','code','purpose',...(confirmPersonal?['confirmed']:[]),...(personalPin?['deviceToken','pin']:[]),...(personalDevice?['installationProof']:[]),...(pairingApproval?['approval']:[])];
 if(Object.keys(input).some(k=>!allowed.includes(k)))fail('INVALID_DEVICE_REQUEST');
 const personal=personalDevice||personalPin||pairingApproval;
 if(!personal&&input.action!=='pairing_phone_info'&&process.env.MERCHANT_LEGACY_DEVICE_PAIRING==='disabled')fail('OWNER_APPROVAL_REQUIRED',403);
 if(confirmPersonal&&(!personalDevice||input.confirmed!==true||
    Object.keys(input).some(k=>!['action','businessId','purpose','name','installationProof','confirmed'].includes(k))))fail('INVALID_DEVICE_REQUEST');
 if(input.purpose!==undefined&&(!personal||input.action==='pairing_phone_info'))fail('INVALID_DEVICE_REQUEST');
 const attrs=Object.fromEntries((identity.user.UserAttributes||[]).map(a=>[a.Name,a.Value]));
 if(attrs.sub!==sub||attrs.phone_number_verified!=='true'||!attrs.phone_number)fail('PHONE_UNAVAILABLE',403);
 if(input.action==='pairing_phone_info')return {
  maskedPhone:attrs.phone_number.replace(/\d(?=\d{4})/g,'*'),
  branchName:branchInfo.branchName,
  recentPersonalSignIn:devices.recentOwnerSignIn(identity),
 };
 if(!personalPin&&!pairingApproval&&(typeof input.name!=='string'||!input.name.trim()||input.name.length>60))fail('INVALID_DEVICE_NAME');
 const target=personalPin?await devices.personalPinTarget(ctx,input.businessId,input.deviceToken):null;
 const Username=identity.user.Username;const ClientId=process.env.COGNITO_CLIENT_ID;
 const installationHash=personalDevice&&input.installationProof!==undefined
  ? (typeof input.installationProof==='string' && /^[A-Za-z0-9_-]{43}$/.test(input.installationProof)
     ? createHash('sha256').update(input.installationProof).digest('hex') : fail('INVALID_DEVICE_REQUEST'))
  : null;
 if(confirmPersonal){
  if(!installationHash)fail('INVALID_DEVICE_REQUEST');
  return devices.bindPersonalFromSignIn(ctx,input.businessId,input.name.trim(),installationHash);
 }
 if(input.action==='pairing_phone_start'){
  const key={pk:'PERSON#'+sub,sk:'DEVICE_PAIRING_RATE'},table='staging-MerchantPlatform',now=Math.floor(Date.now()/1000);
  const old=(await ctx.db.send(new GetCommand({TableName:table,Key:key,ConsistentRead:true}))).Item;
  const starts=(old?.starts||[]).filter(t=>t>now-3600);
  if(starts.length>=5||starts.some(t=>t>now-60))fail('PHONE_CHANGE_RATE_LIMIT',429);
  try{await ctx.db.send(new TransactWriteCommand({TransactItems:[{ConditionCheck:{TableName:'staging-AccountDeletion',Key:{pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+sub,sk:'META'},ConditionExpression:'attribute_not_exists(pk)'}},{Put:{TableName:table,Item:{...key,starts:[...starts,now],version:(old?.version||0)+1},ConditionExpression:old?'#v=:v':'attribute_not_exists(pk)',...(old?{ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':old.version}}:{})}}]}));}catch(e){if(e.name==='TransactionCanceledException')fail('PHONE_CHANGE_RATE_LIMIT',429);throw e;}
  let r;
  try {
   r=await cognito.send(new InitiateAuthCommand({ClientId,AuthFlow:'CUSTOM_AUTH',AuthParameters:{USERNAME:Username}}));
  } catch(error) {
   if(error.name==='TooManyRequestsException'||
      (['UserLambdaValidationException','UnexpectedLambdaException'].includes(error.name)&&
       /\bOTP_TRY_LATER\b/.test(error.message||'')))fail('PHONE_CHANGE_RATE_LIMIT',429);
   throw error;
  }
  if(r.ChallengeName!=='CUSTOM_CHALLENGE'||!r.Session)fail('PHONE_CODE_SEND_FAILED');
  if(personal)await devices.tx(ctx.db,[createChallenge(sub,r.Session,{
   businessId:input.businessId,purpose:input.purpose,expiresAt:seconds()+300,
   ...(pairingApproval?{approvalDigest}:target?{deviceId:target.d.deviceId,deviceVersion:target.d.version,pinVersion:target.pinVersion}:{name:input.name.trim(),...(installationHash?{installationHash}:{})}),
  })]);
  return {session:r.Session,maskedPhone:attrs.phone_number.replace(/\d(?=\d{4})/g,'*')};
 }
 if(typeof input.session!=='string'||input.session.length>4096||typeof input.code!=='string'||!/^\d{6}$/.test(input.code))fail('INVALID_CODE');
 const challenge=personal?(await ctx.db.send(new GetCommand({
  TableName:T,Key:challengeKey(sub,input.session),ConsistentRead:true,
 }))).Item:null;
 if(personal&&(!challenge||challenge.status!=='PENDING'||challenge.purpose!==input.purpose||
    challenge.businessId!==input.businessId||challenge.expiresAt<=seconds()||
    (personalDevice&&(challenge.installationHash??null)!==installationHash)||
    (pairingApproval&&challenge.approvalDigest!==approvalDigest)))fail('PAIRING_EXPIRED',409);
 if(personalPin){
  if(target.d.deviceId!==challenge.deviceId||target.d.version!==challenge.deviceVersion)fail('PAIRING_EXPIRED',409);
  if(target.pinVersion!==challenge.pinVersion)fail('VERSION_OR_STATE_CONFLICT',409);
  if(typeof input.pin!=='string'||!/^\d{6}$/.test(input.pin))fail('INVALID_PIN');
 }
 const r=await cognito.send(new RespondToAuthChallengeCommand({ClientId,ChallengeName:'CUSTOM_CHALLENGE',Session:input.session,ChallengeResponses:{USERNAME:Username,ANSWER:input.code}}));
 if(!r.AuthenticationResult?.AccessToken){
  if(personal&&r.Session&&r.Session!==input.session)await devices.tx(ctx.db,[
   {Delete:{TableName:T,Key:challengeKey(sub,input.session),ConditionExpression:'#v=:v',
    ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':challenge.version}}},
   createChallenge(sub,r.Session,challenge),
  ]);
  return {verified:false,session:r.Session||null};
 }
 const user=await cognito.send(new GetUserCommand({AccessToken:r.AuthenticationResult.AccessToken}));
 const verified=Object.fromEntries((user.UserAttributes||[]).map(a=>[a.Name,a.Value]));
 if(verified.sub!==sub||verified.phone_number!==attrs.phone_number||verified.phone_number_verified!=='true')fail('PHONE_UNAVAILABLE',403);
 if(pairingApproval) {
  return devices.pairingV2(ctx.db).owner(
   {...ctx,identity:{...identity,claims:{...identity.claims,auth_time:seconds()}}},event,
   {...approval,action:'approve_pairing_v2',confirmed:true,businessId:input.businessId},challenge);
 }
 if(personalPin)return devices.setPersonalPin(ctx,input.businessId,input.deviceToken,input.pin,challenge);
 if(personal)return devices.bindPersonal(ctx,input.businessId,challenge);
 return devices.management({...ctx,identity:{...identity,claims:{...identity.claims,auth_time:Math.floor(Date.now()/1000)}}},event,{action:'create_pairing',businessId:input.businessId,name:input.name});
}
module.exports={route};
