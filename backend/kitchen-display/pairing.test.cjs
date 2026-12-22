const {test}=require('node:test');const assert=require('node:assert/strict');
const {createService}=require('./pairing');
function fixture(){let now=10000,seq=0;const rows=new Map(),key=k=>k.pk+'|'+k.sk;const db={async send(c){const x=c.input;if(c.constructor.name==='GetCommand'){if(x.TableName==='WhizzMerchants_Businesses')return {Item:{businessId:x.Key.businessId,ownerId:'owner',cognitoUserId:'owner',status:'approved',name:'مطعم'}};if(x.TableName==='staging-AccountDeletion')return {};return {Item:rows.get(key(x.Key))};}if(c.constructor.name==='QueryCommand')return {Items:[...rows.values()].filter(r=>r.pk===x.ExpressionAttributeValues[':pk']&&r.sk.startsWith(x.ExpressionAttributeValues[':sk']))};assert.equal(c.constructor.name,'TransactWriteCommand');for(const op of x.TransactItems){if(!op.Put)continue;const old=rows.get(key(op.Put.Item));if(op.Put.ExpressionAttributeValues?old?.version!==op.Put.ExpressionAttributeValues[':v']:!!old)throw Object.assign(Error(),{name:'TransactionCanceledException'});}for(const op of x.TransactItems)if(op.Put)rows.set(key(op.Put.Item),structuredClone(op.Put.Item));return {};}};
 const service=createService({db,clock:()=>now,uuid:()=>`screen-${++seq}`,code:()=>String(12000000+seq),ownerAccess:async(ctx,id)=>{if(ctx.sub!=='owner')throw Object.assign(Error('OWNER_REQUIRED'),{status:403});return {businessId:id,ownerId:'owner',guards:[]};}});
 const ctx={sub:'owner',identity:{claims:{auth_time:now}}};const secret='a'.repeat(43);
 return {service,ctx,rows,secret,advance:n=>now+=n};}
async function approved(f,mode='display'){const p=await f.service.start({clientSecret:f.secret},'source');const r=await f.service.management(f.ctx,{action:'approve',businessId:'b1',pairingCode:p.pairingCode,name:'المطبخ',mode});return {p,r,token:p.pairingCode+':'+f.secret};}
test('unapproved screen receives no branch data; owner gets no screen credential',async()=>{const f=fixture(),p=await f.service.start({clientSecret:f.secret},'ip');const r=await f.service.authenticate(p.pairingCode+':'+f.secret,{allowPending:true});assert.equal(r.status,'PENDING');assert.equal(r.businessId,undefined);await assert.rejects(f.service.authenticate(p.pairingCode+':'+f.secret),/REVOKED/);assert.ok(!JSON.stringify([...f.rows.values()]).includes(f.secret));});
test('owner approval binds screen to one branch without exposing secret',async()=>{const f=fixture(),a=await approved(f);assert.equal(a.r.screen.mode,'display');assert.equal(JSON.stringify(a.r).includes('secret'),false);const r=await f.service.authenticate(a.token);assert.equal(r.businessId,'b1');assert.equal(r.screen.name,'المطبخ');});
test('wrong browser secret cannot read pending or approved screen',async()=>{const f=fixture(),a=await approved(f);await assert.rejects(f.service.authenticate(a.p.pairingCode+':'+('b'.repeat(43))),/EXPIRED/);});
test('pairing code is single use even for same owner',async()=>{const f=fixture(),a=await approved(f);await assert.rejects(f.service.management(f.ctx,{action:'approve',businessId:'b1',pairingCode:a.p.pairingCode,name:'آخر',mode:'display'}),/EXPIRED/);});
test('expired pairing cannot be approved',async()=>{const f=fixture(),p=await f.service.start({clientSecret:f.secret},'ip');f.advance(301);f.ctx.identity.claims.auth_time+=301;await assert.rejects(f.service.management(f.ctx,{action:'approve',businessId:'b1',pairingCode:p.pairingCode,name:'المطبخ',mode:'display'}),/EXPIRED/);});
test('nonowner cannot approve or list screens',async()=>{const f=fixture();await assert.rejects(f.service.management({sub:'staff'},{action:'list',businessId:'b1'}),/OWNER_REQUIRED/);});
test('valid owner session can approve after initial sign-in is older than five minutes',async()=>{const f=fixture();f.advance(86400);const a=await approved(f);assert.equal(a.r.screen.status,'ACTIVE');});
test('old sign-in does not bypass owner verification',async()=>{const f=fixture();f.advance(86400);const p=await f.service.start({clientSecret:f.secret},'ip');await assert.rejects(f.service.management({sub:'staff',identity:f.ctx.identity},{action:'approve',businessId:'b1',pairingCode:p.pairingCode,name:'مطبخ',mode:'display'}),/OWNER_REQUIRED/);});
test('arbitrary financial/admin permission cannot be requested as mode',async()=>{const f=fixture();await assert.rejects(f.service.management(f.ctx,{action:'approve',businessId:'b1',pairingCode:'12345678',name:'مطبخ',mode:'owner'}),/CONFIGURATION/);});
test('revocation invalidates browser token immediately',async()=>{const f=fixture(),a=await approved(f);await f.service.management(f.ctx,{action:'revoke',businessId:'b1',screenId:a.r.screen.screenId,baseVersion:a.r.screen.version});await assert.rejects(f.service.authenticate(a.token),/REVOKED/);});
test('other branch cannot revoke screen',async()=>{const f=fixture(),a=await approved(f);await assert.rejects(f.service.management(f.ctx,{action:'revoke',businessId:'b2',screenId:a.r.screen.screenId,baseVersion:a.r.screen.version}),/STATE_CHANGED/);assert.equal((await f.service.authenticate(a.token)).status,'ACTIVE');});
test('stale configuration cannot overwrite newer mode',async()=>{const f=fixture(),a=await approved(f);const input={action:'configure',businessId:'b1',screenId:a.r.screen.screenId,baseVersion:a.r.screen.version,name:'جديد',mode:'interactive'};await f.service.management(f.ctx,input);await assert.rejects(f.service.management(f.ctx,{...input,mode:'display'}),/STATE_CHANGED/);assert.equal((await f.service.authenticate(a.token)).screen.mode,'interactive');});
test('session expires even if record remains in DynamoDB',async()=>{const f=fixture(),a=await approved(f);f.advance(30*86400);await assert.rejects(f.service.authenticate(a.token),/EXPIRED/);});
test('device listing never returns token hash or pairing reference',async()=>{const f=fixture();await approved(f);const r=await f.service.management(f.ctx,{action:'list',businessId:'b1'});assert.equal(r.screens.length,1);assert.ok(!JSON.stringify(r).includes('secretHash'));assert.ok(!JSON.stringify(r).includes('pairKey'));});
test('anonymous pairing start is rate-limited',async()=>{const f=fixture();for(let n=0;n<5;n++)await f.service.start({clientSecret:f.secret},'same-ip');await assert.rejects(f.service.start({clientSecret:f.secret},'same-ip'),/RATE_LIMIT/);});
test('unknown client fields cannot supply branch or approval',async()=>{const f=fixture();await assert.rejects(f.service.start({clientSecret:f.secret,businessId:'b1'},'ip'),/INVALID_KITCHEN_REQUEST/);});

test('display approval cannot authorize kitchen mutations',async()=>{const f=fixture(),a=await approved(f);await assert.rejects(f.service.authorize(a.token,'preparing'),/DISPLAY_ONLY/);assert.equal((await f.service.authorize(a.token,'read')).status,'ACTIVE');});
test('interactive screen cannot authorize acceptance, cancellation, handover or money actions',async()=>{const f=fixture(),a=await approved(f,'interactive');for(const action of ['confirmed','cancelled','handover','payout'])await assert.rejects(f.service.authorize(a.token,action),/FORBIDDEN/);assert.equal((await f.service.authorize(a.token,'ready_for_pickup')).screen.mode,'interactive');});

test('QR and multilingual manual entry review and consume the same pairing exactly once', async () => {
 const f=fixture(),pair=await f.service.start({clientSecret:f.secret},'ip');
 assert.match(pair.qrReference,/^wizz-kds-v1:s:[A-Za-z0-9_-]{43}$/);
 assert.ok(!JSON.stringify([...f.rows.values()]).includes(pair.qrReference));
 const pairingCode=pair.pairingCode.replace(/[0-4]/g,n=>'٠١٢٣٤'[Number(n)])
  .replace(/[5-9]/g,n=>'۵۶۷۸۹'[Number(n)-5]);
 const review={action:'review',businessId:'b1'};
 const manual=await f.service.management(f.ctx,{...review,pairingCode});
 assert.deepEqual(await f.service.management(f.ctx,{...review,qrReference:pair.qrReference}),manual);
 const approve={...review,action:'approve',name:'المطبخ الرئيسي',mode:'interactive'};
 const results=await Promise.allSettled([
  f.service.management(f.ctx,{...approve,qrReference:pair.qrReference}),
  f.service.management(f.ctx,{...approve,pairingCode}),
 ]);
 assert.equal(results.filter(result=>result.status==='fulfilled').length,1);
 await assert.rejects(f.service.management(f.ctx,{...review,pairingCode}),/EXPIRED/);
 await assert.rejects(f.service.management(f.ctx,{...review,qrReference:pair.qrReference}),/EXPIRED/);
 const active=await f.service.authenticate(pair.pairingCode+':'+f.secret);
 assert.equal(active.screen.mode,'interactive');
});

test('QR rejects the other environment and an expired request', async () => {
 const f=fixture(),pair=await f.service.start({clientSecret:f.secret},'ip');
 const review={action:'review',businessId:'b1'};
 await assert.rejects(f.service.management(f.ctx,{
  ...review,qrReference:pair.qrReference.replace(':s:',':p:'),
 }),/INVALID_KITCHEN_QR/);
 f.advance(301);
 await assert.rejects(f.service.management(f.ctx,{...review,qrReference:pair.qrReference}),/EXPIRED/);
});

test('delegated managers and employees cannot revoke, while owner affects only the selected screen', async () => {
 const f=fixture(),first=await approved(f),second=await approved(f);
 const input={action:'revoke',businessId:'b1',screenId:first.r.screen.screenId,baseVersion:first.r.screen.version};
 for(const sub of ['manager','staff']){
  await assert.rejects(f.service.management({sub},input),/OWNER_REQUIRED/);
  const delegated=createService({
   delegated:true,ownerAccess:async()=>({businessId:'b1',ownerId:'owner'}),
  });
  await assert.rejects(delegated.management({sub},input),/OWNER_REQUIRED/);
 }
 await f.service.management(f.ctx,input);
 await assert.rejects(f.service.authorize(first.token,'read'),/REVOKED/);
 assert.equal((await f.service.authorize(second.token,'read')).screen.screenId,second.r.screen.screenId);
 const audit=[...f.rows.values()].find(row=>row.action==='KITCHEN_SCREEN_REVOKED');
 assert.equal(audit.actorId,'owner');
 assert.equal(audit.screenId,first.r.screen.screenId);
});
