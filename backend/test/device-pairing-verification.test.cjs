'use strict';
const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs');
function fixture(){const calls=[];const m={exports:{}};const commands={};for(const k of ['InitiateAuthCommand','RespondToAuthChallengeCommand','GetUserCommand','GetCommand','TransactWriteCommand'])commands[k]=class{constructor(input){this.input=input;this.kind=k;}};
 const attrs=[{Name:'sub',Value:'owner'},{Name:'phone_number',Value:'+9647800000000'},{Name:'phone_number_verified',Value:'true'}];
 const ctx={db:{send:async()=>({})},sub:'owner',identity:{claims:{sub:'owner',auth_time:0},user:{Username:'stable-owner',UserAttributes:attrs}},cognito:{send:async c=>{calls.push(c);if(c.kind==='InitiateAuthCommand')return {ChallengeName:'CUSTOM_CHALLENGE',Session:'challenge'};if(c.kind==='RespondToAuthChallengeCommand')return c.input.ChallengeResponses.ANSWER==='123456'?{AuthenticationResult:{AccessToken:'test-token'}}:{Session:'retry'};return {UserAttributes:attrs};}}};
 vm.runInNewContext(fs.readFileSync(__dirname+'/../functions/auth/device_pairing_verification.js','utf8'),{module:m,process:{env:{COGNITO_CLIENT_ID:'client'}},Date,require:n=>n==='node:crypto'?require(n):(n.includes('cognito')||n.includes('lib-dynamodb'))?commands:{management:async(c,e,i)=>{if(c.sub!=='owner')throw Error('OWNER_REQUIRED');return e.httpMethod==='GET'?{devices:[]}:{pairingCode:'87654321'};},recentOwnerSignIn:()=>false,bindPersonalFromSignIn:async(c,id,name,proof)=>{calls.push({id,name,proof});return {deviceToken:'token'};},tx:async(db,ops)=>{calls.push(...ops);},personalPinTarget:async(c,id,token)=>({d:{deviceId:token,version:1},pinVersion:0}),setPersonalPin:async(c,id,token,pin,challenge)=>{calls.push({personalPin:id,token,challenge});return {success:true};},bindPersonal:async(c,id,challenge)=>{calls.push({challenge,id});return {deviceToken:'token',personalOwnerSubject:c.sub};}}});return {ctx,calls,route:i=>m.exports.route(ctx,{httpMethod:'POST'},i)};}
test('masked phone comes from live owner identity and reading it sends no SMS',async()=>{const f=fixture(),r=await f.route({action:'pairing_phone_info',businessId:'b'});assert.equal(r.maskedPhone,'+*********0000');assert.equal(f.calls.length,0);});
test('sending uses server username, rejects client destination and foreign owner',async()=>{const f=fixture();await assert.rejects(f.route({action:'pairing_phone_start',businessId:'b',name:'Kitchen',phone:'+964other'}),/INVALID_DEVICE_REQUEST/);await f.route({action:'pairing_phone_start',businessId:'b',name:'Kitchen'});assert.equal(f.calls[0].input.AuthParameters.USERNAME,'stable-owner');f.ctx.sub='employee';await assert.rejects(f.route({action:'pairing_phone_start',businessId:'b',name:'Kitchen'}),/OWNER_REQUIRED/);assert.equal(f.calls.length,1);});
test('new verification required even with personal session; wrong OTP never creates pairing',async()=>{const f=fixture();await assert.rejects(f.route({action:'create_pairing',businessId:'b',name:'Kitchen'}),/PAIRING_PHONE_REQUIRED/);const wrong=await f.route({action:'pairing_phone_confirm',businessId:'b',name:'Kitchen',session:'challenge',code:'000000'});assert.equal(wrong.verified,false);const ok=await f.route({action:'pairing_phone_confirm',businessId:'b',name:'Kitchen',session:'retry',code:'123456'});assert.equal(ok.pairingCode,'87654321');});
test('rate limit prevents repeated phone sends',async()=>{const f=fixture();f.ctx.db.send=async()=>({Item:{starts:[Math.floor(Date.now()/1000)],version:1}});await assert.rejects(f.route({action:'pairing_phone_start',businessId:'b',name:'Kitchen'}),/PHONE_CHANGE_RATE_LIMIT/);assert.equal(f.calls.length,0);});
test('successful OTP for another identity cannot authorize pairing',async()=>{const f=fixture(),original=f.ctx.cognito.send;f.ctx.cognito.send=async c=>c.kind==='GetUserCommand'?{UserAttributes:[{Name:'sub',Value:'foreign'},{Name:'phone_number',Value:'+9647800000000'},{Name:'phone_number_verified',Value:'true'}]}:original(c);await assert.rejects(f.route({action:'pairing_phone_confirm',businessId:'b',name:'Kitchen',session:'challenge',code:'123456'}),/PHONE_UNAVAILABLE/);});

test('personal enrollment challenges are bound to the branch and mint no shared code',async()=>{
 const f=fixture();
 const input={businessId:'b',name:'Owner phone',purpose:'PERSONAL_DEVICE'};
 await f.route({...input,action:'pairing_phone_start'});
 const row=f.calls.find(call=>call.Put?.Item.purpose==='PERSONAL_DEVICE').Put.Item;
 assert.equal(row.businessId,'b');
 assert.equal(row.name,'Owner phone');
 assert.equal(row.sk.includes('challenge'),false);
 f.ctx.db.send=async()=>({Item:row});
 await assert.rejects(f.route({...input,businessId:'other',action:'pairing_phone_confirm',session:'challenge',code:'123456'}),/PAIRING_EXPIRED/);
 const result=await f.route({...input,action:'pairing_phone_confirm',session:'challenge',code:'123456'});
 assert.equal(result.deviceToken,'token');
 assert.equal(result.personalOwnerSubject,'owner');
 assert.equal(result.pairingCode,undefined);
});

test('personal PIN phone proof cannot be used on a different device or for pairing',async()=>{
 const f=fixture(),start={businessId:'b',purpose:'PERSONAL_PIN',deviceToken:'owner-device'};
 await f.route({...start,action:'pairing_phone_start'});
 const row=f.calls.find(call=>call.Put?.Item.purpose==='PERSONAL_PIN').Put.Item;
 assert.equal(row.pinVersion,0);
 assert.equal(row.deviceToken,undefined);
 f.ctx.db.send=async()=>({Item:row});
 const confirm={...start,action:'pairing_phone_confirm',session:'challenge',code:'123456',pin:'729481'};
 await assert.rejects(f.route({...confirm,deviceToken:'another-device'}),/PAIRING_EXPIRED/);
 await assert.rejects(f.route({businessId:'b',name:'Pair handset',purpose:'PERSONAL_DEVICE',
  action:'pairing_phone_confirm',session:'challenge',code:'123456'}),/PAIRING_EXPIRED/);
 assert.equal((await f.route(confirm)).success,true);
 assert.equal(f.calls.filter(call=>call.kind==='RespondToAuthChallengeCommand').length,1);
});

test('recent owner confirmation requires an explicit choice and installation proof',async()=>{
 const f=fixture();
 const input={action:'confirm_personal_device',purpose:'PERSONAL_DEVICE',businessId:'b',
  name:'Owner phone',installationProof:'a'.repeat(43)};
 await assert.rejects(f.route(input),/INVALID_DEVICE_REQUEST/);
 await assert.rejects(f.route({...input,installationProof:undefined,confirmed:true}),/INVALID_DEVICE_REQUEST/);
 assert.equal((await f.route({...input,confirmed:true})).deviceToken,'token');
 assert.equal(f.calls.length,1);
 assert.equal(f.calls[0].proof,require('node:crypto').createHash('sha256').update(input.installationProof).digest('hex'));
});

test('Cognito OTP throttling is reported as a rate limit',async()=>{
 const f=fixture();
 f.ctx.cognito.send=async()=>{throw Object.assign(Error('CreateAuthChallenge failed with error OTP_TRY_LATER.'),{name:'UserLambdaValidationException'});};
 await assert.rejects(f.route({action:'pairing_phone_start',purpose:'PERSONAL_DEVICE',businessId:'b',name:'Owner phone'}),
  {message:'PHONE_CHANGE_RATE_LIMIT',status:429});
});
