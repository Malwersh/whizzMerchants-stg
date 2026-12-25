const test=require('node:test');
const assert=require('node:assert/strict');
const {createHash}=require('node:crypto');
const {createRoleReader}=require('../functions/auth/merchant_login_roles');

const phone='+9647800000000',sub='known-subject';
const user={Enabled:true,UserStatus:'CONFIRMED',Attributes:[
 {Name:'sub',Value:sub},{Name:'phone_number',Value:phone},{Name:'phone_number_verified',Value:'true'},
]};
const empty={hasIdentity:true,owner:false,employee:false,invitation:false};
function fixture({member,profile,invite,owner=false,closed=false}={}) {
 class QueryCommand {constructor(input){this.input=input;}}
 class GetCommand {constructor(input){this.input=input;}}
 const roleReader=createRoleReader({GetCommand,QueryCommand,platform:'platform',branches:'branches',lifecycle:'life',
  now:()=>100,ownsBranch:async()=>owner,db:{send:async command=>{
   const {TableName:t,Key:k,ExpressionAttributeValues:v}=command.input;
   if(command instanceof QueryCommand){
    if(v[':pk']==='STAFF_PHONE#'+createHash('sha256').update(phone).digest('hex')&&invite)return {Items:[{sk:'INVITE#invite',businessId:'toast'}]};
    if(v[':pk']==='PERSON#'+sub&&member)return {Items:[{sk:'MEMBER#toast',businessId:'toast'}]};
    return {Items:[]};
   }
   if(t==='life')return {Item:closed&&k.pk.includes(sub)?{status:'CLOSING'}:undefined};
   if(t==='branches')return {Item:{ownerId:'owner',cognitoUserId:'owner'}};
   if(k.sk==='PROFILE')return {Item:profile&&{subjectId:sub,acknowledgedAt:'earlier',...profile}};
   if(k.sk==='MEMBER#'+sub)return {Item:member&&{businessId:'toast',subjectId:sub,ownerId:'owner',status:member}};
   if(k.sk==='INVITE#invite')return {Item:invite&&{businessId:'toast',ownerId:'owner',phoneNumber:phone,status:'PENDING',...invite}};
   throw Error('Unexpected read');
  }}});
 return entry=>roleReader(phone,entry);
}

test('an active finance employee with a shared personal profile cannot enter as owner',async()=>{
 assert.deepEqual(await fixture({profile:{},member:'ACTIVE'})(user),{...empty,employee:true});
});
test('explicit owner enrollment allows the same employee identity to enter both paths',async()=>{
 assert.deepEqual(await fixture({profile:{ownerEnrollment:{completedAt:'now'}},member:'ACTIVE'})(user),{...empty,owner:true,employee:true});
});
test('a real owner without a branch retains access, including an existing completed personal registration',async()=>{
 assert.deepEqual(await fixture({profile:{}})(user),{...empty,owner:true});
 assert.deepEqual(await fixture({profile:{},member:'ACTIVE',owner:true})(user),{...empty,owner:true,employee:true});
});
test('revoked membership does not silently become an owner login',async()=>{
 assert.deepEqual(await fixture({profile:{},member:'REVOKED'})(user),empty);
});
test('only a pending and unexpired invitation can start a new employee registration',async()=>{
 assert.deepEqual(await fixture({invite:{expiresAt:101}})(null),{...empty,hasIdentity:false,invitation:true});
 assert.deepEqual(await fixture({invite:{expiresAt:100}})(null),{...empty,hasIdentity:false});
});
test('account closure prevents both login paths',async()=>{
 assert.deepEqual(await fixture({profile:{},member:'ACTIVE',closed:true})(user),{...empty,recovery:true});
});
