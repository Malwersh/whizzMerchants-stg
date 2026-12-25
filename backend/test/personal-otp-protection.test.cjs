'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const path = join(__dirname, '../functions/auth-otp');
const {createProtection, normalizePhone} = require(join(path, 'otp-protection'));
const define = require(join(path, 'define_auth_challenge')).handler;

function loadHandler(file, env = {}) {
 const m = {exports:{}};
 const dependencies = {
  './otp-protection-store': {},
  './otp-protection': require(join(path, 'otp-protection')),
  './review-identity': require(join(path, 'review-identity')),
  '@aws-sdk/client-ssm': {SSMClient: class {}},
 };
 new Function('require','module','exports','process',readFileSync(join(path,file),'utf8'))(
  (name) => dependencies[name] ?? require(name), m, m.exports, {env});
 return m.exports.createHandler;
}

const start = 1_800_000_000_000;
const minute = 60_000;
function fixture(env) {
 const rows = new Map();
 let now = start, unavailable = false;
 const protection = createProtection({
  env, secret:'synthetic-only-test-secret-material',
  clock:()=>now,
  store:{
   async get(key){if(unavailable)throw Error('offline'); return structuredClone(rows.get(key));},
   async put(key,rev,state){
    if(unavailable)throw Error('offline');
    if(rows.get(key)?.version !== rev)return false;
    rows.set(key,structuredClone(state));return true;
   },
  },
 });
 const identity = (phone='+9647800000000',sub='test-person') => ({
  userPoolId:'local-pool',request:{userAttributes:{phone_number:phone,sub}},response:{},
 });
 const person = protection.identity(identity());
 return {protection,person,rows,identity,setNow:(value)=>now=value,
  unavailable:(value)=>unavailable=value,clock:()=>now};
}

test('cooldown is atomic under simultaneous requests and canonical phone formats share it', async()=>{
 const f=fixture();
 const people=['٠۷٨٠٠٠٠٠٠٠٠','+9647800000000','009647800000000']
  .map((phone)=>f.protection.identity(f.identity(phone)));
 assert.equal(new Set(people.map((p)=>p.key)).size,1);
 assert.equal(normalizePhone('0780X000000'),null);
 const results=await Promise.allSettled(Array.from({length:40},(_,i)=>f.protection.reserve(people[i%3])));
 assert.equal(results.filter((r)=>r.value?.id).length,1);
 assert.equal(f.rows.get(f.person.key).sends.length,1);
 f.setNow(start+minute-1);
 assert.equal((await f.protection.reserve(f.person)).allowedAt,start+minute);
 f.setNow(start+minute);
 assert.ok((await f.protection.reserve(f.person)).id);
});

test('rolling windows allow only 5 in 15m, 10 in 1h and 20 in 24h',async()=>{
 for(const [limit,span,stride] of [[5,15*minute,minute],[10,60*minute,4*minute],[20,1440*minute,10*minute]]){
  const f=fixture();
  for(let i=0;i<limit;i++){
   f.setNow(start+i*stride);
   assert.ok((await f.protection.reserve(f.person)).id);
  }
  f.setNow(start+span-1);
  assert.equal((await f.protection.reserve(f.person)).allowedAt,start+span);
  f.setNow(start+span);
  assert.ok((await f.protection.reserve(f.person)).id);
 }
});

test('create reserves before delivery, reuses Cognito retry metadata, and retains uncertain sends',async()=>{
 const f=fixture();
 const deliveries=[];
 const create=loadHandler('create_auth_challenge.js')({
  loadProtection:async()=>f.protection,clock:f.clock,
  deliver:async(...args)=>{deliveries.push(args); if(deliveries.length===2)throw Error('timeout');},
 });
 const first=await create(f.identity());
 const retry=f.identity();
 retry.request.session=[{challengeName:'CUSTOM_CHALLENGE',challengeMetadata:first.response.challengeMetadata}];
 const again=await create(retry);
 assert.equal(again.response.privateChallengeParameters.id,first.response.privateChallengeParameters.id);
 assert.equal(deliveries.length,1);
 await assert.rejects(create(f.identity()),/OTP_TRY_LATER/);
 f.setNow(start+minute);
 await assert.rejects(create(f.identity()),/OTP_DELIVERY_UNAVAILABLE/);
 await assert.rejects(create(f.identity()),/OTP_TRY_LATER/);
 f.setNow(start+2*minute);
 f.unavailable(true);
 await assert.rejects(create(f.identity()),/offline/);
 assert.equal(deliveries.length,2);
 f.unavailable(false);
 await create(f.identity());
 assert.equal(deliveries.length,3);
});

test('separate challenges share ten failures, blocked requests do not extend the lock', async()=>{
 const f=fixture();
 for(let i=0;i<4;i++){
  f.setNow(start+i*minute);
  const {id}=await f.protection.reserve(f.person);
  for(let j=0;j<(i===3?1:3);j++) await f.protection.verify(f.person,id,false);
 }
 const end=start+18*minute;
 assert.equal(f.rows.get(f.person.key).blockedUntil,end);
 f.setNow(end-1);
 assert.equal((await f.protection.reserve(f.person)).allowedAt,end);
 assert.equal(f.rows.get(f.person.key).blockedUntil,end);
 f.setNow(end);
 assert.ok((await f.protection.reserve(f.person)).id);
});

test('consumption is atomic and resets failures but preserves send history', async()=>{
 const f=fixture();
 const {id}=await f.protection.reserve(f.person);
 await f.protection.verify(f.person,id,false);
 const checks=await Promise.all(Array.from({length:12},()=>f.protection.verify(f.person,id,true)));
 assert.equal(checks.filter((x)=>x.accepted).length,1);
 assert.deepEqual(f.rows.get(f.person.key).wrong,[]);
 assert.equal(f.rows.get(f.person.key).sends.length,1);
 assert.equal((await f.protection.reserve(f.person)).id,undefined);
 assert.equal((await f.protection.verify(f.person,id,true)).accepted,false);
});

test('expiry and identity binding work even when the old row is retained', async()=>{
 const f=fixture();
 const {id}=await f.protection.reserve(f.person);
 const other=f.protection.identity(f.identity('+9647800000000','other-person'));
 assert.equal((await f.protection.verify(other,id,true)).accepted,false);
 f.setNow(start+3*minute);
 assert.equal((await f.protection.verify(f.person,id,true)).accepted,false);
 assert.equal(f.rows.size,1);
});

test('review configuration remains scoped and uses the same reserve and consume limits', async()=>{
 const f=fixture();
 const reviewPool='us-east-1_review';
 const subject='11111111-1111-4111-8111-111111111111';
 const config={
  REVIEW_OTP_ENABLED:'true',REVIEW_ISOLATED_POOL_ID:reviewPool,
  MERCHANT_PERSONAL_POOL_ID:'us-east-1_merchant',REVIEW_ISOLATED_CLIENT_ID:'syntheticclient',
  REVIEW_TEST_SUB:subject,REVIEW_TEST_PHONE:'+9647800000000',REVIEW_TEST_CODE:'000011',
 };
 const create=loadHandler('create_auth_challenge.js',config);
 const identity=()=>{
  const event=f.identity(config.REVIEW_TEST_PHONE,subject);
  event.userPoolId=reviewPool;
  event.callerContext={clientId:config.REVIEW_ISOLATED_CLIENT_ID};
  return event;
 };
 const sms=[];
 const handler=create({loadProtection:async()=>f.protection,clock:f.clock,deliver:async(phone)=>sms.push(phone)});
 const review=await handler(identity());
 assert.equal(sms.length,0);
 assert.equal(review.response.privateChallengeParameters.review,'1');
 assert.equal(JSON.stringify(review).includes(config.REVIEW_TEST_CODE),false);
 await assert.rejects(handler(identity()),/OTP_TRY_LATER/);
 const ordinary=await handler(f.identity('+9647800000001'));
 assert.equal(sms.length,1);
 assert.equal(ordinary.response.privateChallengeParameters.review,undefined);
 const verify=loadHandler('verify_auth_challenge.js',config)({loadProtection:async()=>f.protection,clock:f.clock});
 const event=identity();
 event.request.privateChallengeParameters=review.response.privateChallengeParameters;
 event.request.challengeAnswer='٠۰۰٠١۱';
 const wrongPool={...identity(),userPoolId:config.MERCHANT_PERSONAL_POOL_ID,request:event.request};
 assert.equal((await verify(wrongPool)).response.answerCorrect,false);
 const wrongSubject=identity();
 wrongSubject.request={...event.request,userAttributes:{...event.request.userAttributes,sub:'other'}};
 assert.equal((await verify(wrongSubject)).response.answerCorrect,false);
 assert.equal((await verify(event)).response.answerCorrect,true);
 assert.equal((await verify(event)).response.answerCorrect,false);
 const check=require(join(path,'review-identity')).reviewAnswer;
 for(const key of Object.keys(config)){
  assert.equal(check(event,{...config,[key]:undefined}),null,key);
 }
 assert.equal(check(event,{...config,MERCHANT_PERSONAL_POOL_ID:reviewPool}),null);
 const wrongClient={...event,callerContext:{clientId:'untrustedclient'}};
 assert.equal(check(wrongClient,config),null);
 assert.equal(check(event,{...config,REVIEW_TEST_CODE:'invalid'}),null);
 f.setNow(start + minute);
 const expiring = await handler(identity());
 const expired = identity();
 expired.request.privateChallengeParameters = expiring.response.privateChallengeParameters;
 expired.request.challengeAnswer = config.REVIEW_TEST_CODE;
 f.setNow(start + 4 * minute);
 assert.equal((await verify(expired)).response.answerCorrect, false);
 const template = readFileSync(join(path, '../../template.yaml'), 'utf8');
 assert.doesNotMatch(template, /REVIEW_TEST_CODE:|REVIEW_OTP_ENABLED:/);
 assert.match(template, /providerARNs:\s+- !Sub "[^"]+userpool\/\$\{MerchantsPhonePool\}"/);

});

test('unknown identity gets a neutral shape without delivery, and Cognito stops after three failures',async()=>{
 const f=fixture();
 const create=loadHandler('create_auth_challenge.js')({
  loadProtection:async()=>f.protection,clock:f.clock,
  deliver:()=>assert.fail('Unknown account must not receive a message'),
 });
 const unknown=f.identity();
 unknown.request.userNotFound=true;
 await define(unknown);
 assert.equal(unknown.response.challengeName,'CUSTOM_CHALLENGE');
 await create(unknown);
 assert.deepEqual(Object.keys(unknown.response.publicChallengeParameters),['resendAt']);
 assert.equal(f.rows.size,0);
 const known=f.identity();
 known.request.session=Array.from({length:3},()=>({challengeName:'CUSTOM_CHALLENGE',challengeResult:false}));
 assert.equal((await define(known)).response.failAuthentication,true);
});

test('verify fails closed if storage is unavailable and legacy metadata cannot issue tokens',async()=>{
 const f=fixture();
 const handler=loadHandler('verify_auth_challenge.js')({loadProtection:async()=>f.protection});
 const {id}=await f.protection.reserve(f.person);
 const event=f.identity();
 event.request.privateChallengeParameters={id};
 event.request.challengeAnswer=f.protection.code(f.person,id);
 f.unavailable(true);
 await assert.rejects(handler(event),/offline/);
 assert.equal(event.response.answerCorrect,false);
 f.unavailable(false);
 const old=f.identity();
 old.request.session=[{challengeName:'CUSTOM_CHALLENGE',challengeResult:true,challengeMetadata:'legacy-metadata'}];
 assert.equal((await define(old)).response.issueTokens,false);
});

test('the shared server policy controls the cooldown and rejects unknown settings',async()=>{
 const f=fixture({OTP_PROTECTION_POLICY:'{"OTP_SEND_COOLDOWN_SECONDS":120}'});
 assert.ok((await f.protection.reserve(f.person)).id);
 f.setNow(start+minute);
 assert.equal((await f.protection.reserve(f.person)).allowedAt,start+2*minute);
 assert.throws(()=>fixture({OTP_PROTECTION_POLICY:'{"TYPO":5}'}),/OTP_POLICY_UNAVAILABLE/);
});

test('concurrent wrong submissions cannot push verification beyond the aggregate threshold',async()=>{
 const f=fixture();
 let prior;
 for(let i=0;i<3;i++){
  f.setNow(start+i*minute);
  const {id}=await f.protection.reserve(f.person);
  for(let j=0;j<(i===2?2:3);j++) await f.protection.verify(f.person,id,false);
  prior=id;
 }
 f.setNow(start+3*minute);
 const {id}=await f.protection.reserve(f.person);
 await Promise.allSettled(Array.from({length:24},(_,index)=>
  f.protection.verify(f.person,index % 2 ? id : prior,false)));
 const state=f.rows.get(f.person.key);
 assert.equal(state.wrong.length,10);
 assert.equal(state.blockedUntil,start+18*minute);
 assert.equal((await f.protection.verify(f.person,id,true)).accepted,false);
});
