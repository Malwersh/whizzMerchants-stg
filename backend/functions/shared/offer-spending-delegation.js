'use strict';

const {GetCommand}=require('@aws-sdk/lib-dynamodb');
const budget=require('./goods-campaign-budget');

const TABLE='staging-MerchantPlatform';
const ACTIONS=['PUBLISH','RESUME','EXTEND','INCREASE_BUDGET','PUBLISH_REVISION'];
const isManager=member=>['MANAGER','BRANCH_MANAGER','LEGACY_MANAGER'].includes(member?.role);
const keyFor=(ownerId,subjectId)=>({pk:'PERSON#'+ownerId,sk:'OFFER_SPEND#'+subjectId});
const commitmentKeyFor=(branchId,discountId)=>({pk:'BRANCH#'+branchId,sk:'OFFER_SPEND_COMMITMENT#'+discountId});
const withoutCommitment=Key=>({ConditionCheck:{TableName:TABLE,Key,ConditionExpression:'attribute_not_exists(pk)'}});
const amount=value=>Number.isSafeInteger(value)&&value>0;
const fail=(code,status)=>Object.assign(Error(code),{status});
const get=async(db,key)=>(await db.send(new GetCommand({TableName:TABLE,Key:key,ConsistentRead:true}))).Item;

function settings(input, now) {
 const {branchIds,actions,startsAt,endsAt,perOrderIqd,perCampaignIqd,totalIqd}=input;
 if(!Array.isArray(branchIds)||branchIds.length<1||branchIds.length>15||
    branchIds.some(id=>typeof id!=='string'||!id||id.length>150)||
    !Array.isArray(actions)||actions.length<1||actions.some(action=>!ACTIONS.includes(action))||
    ![perOrderIqd,perCampaignIqd,totalIqd].every(amount)||perOrderIqd>perCampaignIqd||perCampaignIqd>totalIqd||
    typeof startsAt!=='string'||typeof endsAt!=='string'||!Number.isFinite(Date.parse(startsAt))||
    !(Date.parse(endsAt)>Math.max(now,Date.parse(startsAt)))){
  throw fail('INVALID_OFFER_SPENDING_DELEGATION',400);
 }
 return {branchIds:[...new Set(branchIds)],actions:[...new Set(actions)],startsAt:new Date(startsAt).toISOString(),
  endsAt:new Date(endsAt).toISOString(),perOrderIqd,perCampaignIqd,totalIqd};
}

function put(item, previous, activeAt) {
 const key={pk:item.pk,sk:item.sk};
 if(!previous)return {Put:{TableName:TABLE,Item:item,ConditionExpression:'attribute_not_exists(pk)'}};
 const names={'#v':'version'};
 const values={':v':previous.version};
 let expression='#v=:v';
 if(activeAt){
  Object.assign(values,{':at':activeAt,':active':'ACTIVE'});
  names['#status']='status';
  expression+=' AND #status=:active AND startsAt<=:at AND endsAt>:at';
 }
 return {Put:{TableName:TABLE,Item:{...item,...key},ConditionExpression:expression,
  ExpressionAttributeNames:names,ExpressionAttributeValues:values}};
}

function view(row) {
 if(!row)return null;
 const {pk,sk,...grant}=row;
 return {...grant,remainingIqd:grant.totalIqd-grant.committedIqd};
}

function matchesCommitment(commitment, ownerId, subjectId, branchId, row) {
 return commitment?.ownerId===ownerId && commitment.subjectId===subjectId &&
  commitment.branchId===branchId && commitment.campaignId===row.discountId &&
  commitment.amountIqd===row.selfBudgetIqd;
}

async function hasCommitment(db, grant, branchId, row) {
 const commitment=await get(db,commitmentKeyFor(branchId,row.discountId));
 return matchesCommitment(commitment,grant.ownerId,grant.subjectId,branchId,row);
}

async function increaseLimit(db, grant, branchId, row) {
 if(!await hasCommitment(db,grant,branchId,row))return null;
 const maximum=Math.min(grant.perCampaignIqd,row.selfBudgetIqd+(grant.totalIqd-grant.committedIqd));
 return amount(maximum)&&maximum>row.selfBudgetIqd?maximum:null;
}

async function authorizeActivation(db, {ownerId,subjectId,branchId,member,row,now,extendUntil,increaseTo,revisedOffer}) {
 if(!isManager(member)||!subjectId||row.requiresSharedFunding===true||
    (process.env.ENVIRONMENT||process.env.PLATFORM_ENVIRONMENT)==='production'){
  throw fail('OWNER_FINANCIAL_AUTHORIZATION_REQUIRED',403);
 }
 const grant=await get(db,keyFor(ownerId,subjectId));
 const commitmentKey=commitmentKeyFor(branchId,row.discountId);
 const commitment=await get(db,commitmentKey);
 const previouslyPublishedByOwner=!commitment&&(row.ownerPublished===true||row.status==='paused');
 const increasing=increaseTo!==undefined;
 const action=revisedOffer?'PUBLISH_REVISION':increasing?'INCREASE_BUDGET':extendUntil?'EXTEND':commitment||previouslyPublishedByOwner?'RESUME':'PUBLISH';
 if(!grant||grant.ownerId!==ownerId||grant.subjectId!==subjectId||grant.status!=='ACTIVE'||
    !grant.branchIds.includes(branchId)||!grant.actions.includes(action)||
    !(grant.startsAt<=now&&grant.endsAt>now)||!(Date.parse(extendUntil||row.valid_to)<=Date.parse(grant.endsAt))){
  throw fail('OWNER_FINANCIAL_AUTHORIZATION_REQUIRED',403);
 }
 const scope=budget.selfScope(branchId,row.discountId);
 const key=budget.keyFor(scope.policyId);
 const saved=await get(db,key);
 const balance=budget.read(saved,scope);
 const allocation=balance.merchant.allocatedIqd;
 const terms=revisedOffer??row;
 const perOrder=terms.type==='fixedAmount'?terms.value:terms.maxDiscountAmount;
 if(!amount(perOrder)||perOrder>grant.perOrderIqd||allocation>grant.perCampaignIqd||
    allocation!==row.selfBudgetIqd||balance.platform.allocatedIqd!==0||saved.closedAt!==undefined||
    (!increasing&&!extendUntil&&balance.merchant.availableIqd<=0)||
    (revisedOffer&&!commitment)||
    (commitment&&!matchesCommitment(commitment,ownerId,subjectId,branchId,row))||
    (increasing&&(!commitment||!amount(increaseTo)||increaseTo<=allocation||
     increaseTo>grant.perCampaignIqd||saved.version>=Number.MAX_SAFE_INTEGER))){
  throw fail('OFFER_SPENDING_LIMIT_EXCEEDED',409);
 }
 const additional=action==='PUBLISH'?allocation:increasing?increaseTo-allocation:0;
 const committedIqd=grant.committedIqd+additional;
 if(!Number.isSafeInteger(committedIqd)||committedIqd>grant.totalIqd){
  throw fail('OFFER_SPENDING_LIMIT_EXCEEDED',409);
 }
 const ledgerGuard={TableName:TABLE,ConditionExpression:'#v=:v AND merchant=:merchant AND platform=:platform AND attribute_not_exists(closedAt)',
  ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':saved.version,':merchant':saved.merchant,':platform':saved.platform}};
 const operations=[
  put({...grant,committedIqd,version:grant.version+1},grant,now),
  increasing
   ? {Put:{...ledgerGuard,Item:{...saved,version:saved.version+1,updatedAt:now,
      merchant:{...saved.merchant,allocatedIqd:increaseTo}}}}
   : {ConditionCheck:{...ledgerGuard,Key:key}},
 ];
 if(action==='PUBLISH'){
  operations.push(put({...commitmentKey,ownerId,subjectId,branchId,campaignId:row.discountId,
   amountIqd:allocation,createdAt:now,grantRevision:grant.version},null));
 }else if(!commitment){
  operations.push(withoutCommitment(commitmentKey));
 }else{
  const commitmentGuard={TableName:TABLE,
   ConditionExpression:'ownerId=:owner AND subjectId=:subject AND branchId=:branch AND campaignId=:campaign AND amountIqd=:amount',
   ExpressionAttributeValues:{':owner':ownerId,':subject':subjectId,':branch':branchId,':campaign':row.discountId,':amount':allocation}};
  operations.push(increasing
   ? {Put:{...commitmentGuard,Item:{...commitment,amountIqd:increaseTo}}}
   : {ConditionCheck:{...commitmentGuard,Key:commitmentKey}});
 }
 return {operations,authorization:{action,grantRevision:grant.version,additionalIqd:additional,
  commitmentOwner:commitment||action==='PUBLISH'?'MANAGER':'OWNER'}};
}

async function uncommittedActiveOfferGuard(db,row){
 const key=commitmentKeyFor(row.businessId,row.discountId);
 return await get(db,key)?null:withoutCommitment(key);
}

module.exports={isManager,keyFor,get,settings,put,view,authorizeActivation,hasCommitment,increaseLimit,uncommittedActiveOfferGuard};
