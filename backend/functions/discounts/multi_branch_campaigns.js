'use strict';
const {isDeepStrictEqual}=require('node:util');
const {normalizePrivateOfferCode,merchantCodeClaim,merchantCodeConflict}=require('./merchant_offer_codes');
const {validatePublishedBuyGet}=require('./published-buy-get');
const {readOfferBudgetMovements}=require('./offer-budget-movements');
const {regionTerms}=require('./merchant_offer_regions');
const {parseTemplateRef,verifyTemplateWrite}=require('./merchant_offer_templates');
const {validWeeklySchedule}=require('../shared/discount-engine');

const {GetCommand, QueryCommand, TransactWriteCommand}=require('@aws-sdk/lib-dynamodb');
const {digest,fence}=require('../shared/campaign-version');
const budget=require('../shared/goods-campaign-budget');

const platform='staging-MerchantPlatform';
const staff='staging-PlatformStaff';
const deletion='staging-AccountDeletion';
const offerJourney='staging-WizzOfferJourney';
const businesses=process.env.BUSINESSES_TABLE||'WhizzMerchants_Businesses';
const discounts=process.env.DISCOUNTS_TABLE||'WhizzMerchants_Discounts';
const branchKey=businessId=>({pk:'BRANCH#'+businessId,sk:'MENU_VERSION#ACTIVE'});
const campaignKey=(owner,id)=>({pk:'OFFER_CAMPAIGN_OWNER#'+owner,sk:'CAMPAIGN#'+id});
const revisionKey=(owner,id,version)=>({pk:campaignKey(owner,id).pk,sk:`REVISION#${id}#${version}`});
const revisionFields=['title','value','validTo','minimumOrderAmount','merchantAudience','firstOrderAtOrganization'];
const fundingScope=(policyId,policyVersion,branchId,campaignId,campaignVersion)=>
 ({policyId,policyVersion,branchId,campaignId,campaignVersion});
const ledgerScope=record=>fundingScope(record.policyId,record.policyVersion,record.branchId,record.campaignId,record.campaignVersion);
const contentVersion=row=>Number.isSafeInteger(row.version)&&row.version>=1&&row.version<Number.MAX_SAFE_INTEGER;
const termsOf=row=>Object.fromEntries(revisionFields.map(field=>[field,row[field]??null]));
const revisionBasis=(row,children)=>digest([row.version,children.map(child=>[child.version,child.status,child.valid_to])]);
const requestKey=(owner,id)=>({pk:'OFFER_CAMPAIGN_OWNER#'+owner,sk:'REQUEST#'+id});
const id=value=>typeof value==='string'&&/^[\w-]{1,150}$/.test(value);
const requestId=value=>typeof value==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(value);
const iqd=value=>Number.isSafeInteger(value)&&value>=0&&value<=1_000_000_000;
const fail=(code,status=409)=>{throw Object.assign(Error(code),{status});};
const get=async(db,TableName,Key)=>(await db.send(new GetCommand({TableName,Key,ConsistentRead:true}))).Item;
const put=(TableName,Item)=>({Put:{TableName,Item,ConditionExpression:'attribute_not_exists('+('pk' in Item?'pk':'discountId')+')'}});
const check=(TableName,Key,row,fields)=>({ConditionCheck:{TableName,Key,...fenceFields(row,fields)}});
const absent=(TableName,Key)=>({ConditionCheck:{TableName,Key,ConditionExpression:'attribute_not_exists(pk)'}});
function fenceFields(row,fields) {
 const names={},values={},conditions=[];
 for(const [i,key] of fields.entries()){
  const name='#g'+i, value=':g'+i;
  names[name]=key;
  if(row[key]===undefined)conditions.push('attribute_not_exists('+name+')');
  else {values[value]=row[key];conditions.push(name+'='+value);}
 }
 return {ConditionExpression:conditions.join(' AND '),ExpressionAttributeNames:names,
  ...(Object.keys(values).length?{ExpressionAttributeValues:values}:{})};
}
const owned=(b,owner)=>b?.ownerId===owner&&b.cognitoUserId===owner&&b.status==='approved'&&
 !b.deletionRequestId&&!b.deletedAt&&b.isDeleted!==true&&id(b.organizationId);
const accountKey=owner=>({pk:'ACCOUNT_LIFECYCLE#MERCHANT#'+owner,sk:'META'});
const businessKey=branch=>({pk:'BUSINESS_LIFECYCLE#MERCHANT#'+branch,sk:'META'});
const revisionsEnabled=()=>process.env.OFFERS_CAMPAIGN_TERMS_REVISION_ENABLED==='true';
const editableStates=['inactive','active','paused'];
const branchFields=['ownerId','cognitoUserId','organizationId','status','isDeleted','deletedAt','deletionRequestId',
 'commercialAgreementId','commercialAgreementVersion','isActive','platformSuspended','ordersBlocked',
 'orderIntakeDeletionRequestId','orderIntakeTransferExpiresAt','onboardingSchemaVersion','onboardingComplete','acceptingOrders'];

function branchReceivesOrders(branch,now){
 const expires=branch.orderIntakeTransferExpiresAt;
 return branch.isActive===true&&branch.platformSuspended!==true&&branch.ordersBlocked!==true&&
  branch.orderIntakeDeletionRequestId==null&&
  (expires===undefined||(Number.isSafeInteger(expires)&&expires<=now))&&
  (branch.onboardingSchemaVersion===undefined||(branch.onboardingComplete===true&&branch.acceptingOrders===true));
}

function campaignImageUrl(value){
 if(typeof value!=='string'||value.length>2000||!value.startsWith('https://')||
    /[\s\\]/u.test(value))return undefined;
 try {
  const url=new URL(value);
  if(!url.hostname||url.username||url.password)return undefined;
  for(const key of url.searchParams.keys()){
   if(/^(x-amz-|x-goog-|(?:expires|signature|policy|token|key-pair-id)$)/i.test(key))return undefined;
  }
  return value;
 } catch {
  return undefined;
 }
}

function parseDraft(input,now){
 const {title,type,value,validFrom,validTo,usageLimit,perCustomerLimit,maxDiscountIqd,merchantCapIqd,platformCapIqd}=input;
 const {minimumOrderAmount}=input;
 if(typeof title!=='string'||!title.trim()||title.length>120||
    !['percentage','fixedAmount'].includes(type)||!Number.isSafeInteger(value)||value<1||
    (type==='percentage'?value>100:!iqd(value))||
    !Number.isFinite(Date.parse(validFrom))||!Number.isFinite(Date.parse(validTo))||
    Date.parse(validFrom)>=Date.parse(validTo)||Date.parse(validTo)<=now||
    !iqd(merchantCapIqd)||!iqd(platformCapIqd)||!merchantCapIqd||
    (maxDiscountIqd!=null&&(!iqd(maxDiscountIqd)||!maxDiscountIqd))||
    (minimumOrderAmount!=null&&!iqd(minimumOrderAmount))||
    [usageLimit,perCustomerLimit].some(limit=>limit!=null&&(!Number.isSafeInteger(limit)||limit<1||limit>1_000_000_000))||
    (perCustomerLimit!=null&&usageLimit!=null&&perCustomerLimit>usageLimit)||
    (input.merchantAudience!==undefined&&
      (input.firstOrderAtOrganization===true||!['returning_v1','frequent_v1','lapsed_v1'].includes(input.merchantAudience)))||
    (input.firstOrderAtOrganization!==undefined&&typeof input.firstOrderAtOrganization!=='boolean')||
    (input.weeklySchedule!==undefined&&!validWeeklySchedule(input.weeklySchedule))||
    !Array.isArray(input.branches)||input.branches.length<2||input.branches.length>8)
  fail('INVALID_MULTI_BRANCH_CAMPAIGN',400);
 const benefit=input.buyGet;
 if(benefit!==undefined&&(
    process.env.OFFERS_BUY_GET_ENABLED!=='true'||!input.privateCode||
    type!=='fixedAmount'||value!==250||platformCapIqd!==0||maxDiscountIqd!=null||minimumOrderAmount>0||
    !benefit||Object.keys(benefit).join(',')!=='maxGroups'||!Number.isSafeInteger(benefit.maxGroups)||
    benefit.maxGroups<1||benefit.maxGroups>333))
  fail('OFFER_BUY_GET_UNAVAILABLE');
 const unitDiscount=input.unitDiscount;
 if(unitDiscount!==undefined&&(process.env.ENVIRONMENT==='production'||benefit!==undefined||type!=='fixedAmount'||
  !unitDiscount||Object.keys(unitDiscount).sort().join(',')!=='maxUnits,version'||
  unitDiscount.version!==1||!Number.isSafeInteger(unitDiscount.maxUnits)||
  unitDiscount.maxUnits<1||unitDiscount.maxUnits>10000||!iqd(maxDiscountIqd)||maxDiscountIqd<250))
  fail('INVALID_UNIT_DISCOUNT_TERMS',400);
 const branches=input.branches.map(entry=>{
  if(!entry||!id(entry.businessId)||!iqd(entry.merchantIqd)||!entry.merchantIqd||!iqd(entry.platformIqd)||
    !Array.isArray(entry.itemIds)||entry.itemIds.length>50||entry.itemIds.some(item=>!id(item))||
    new Set(entry.itemIds).size!==entry.itemIds.length||
    (benefit!==undefined&&(entry.itemIds.length!==1||entry.platformIqd!==0))||
    (unitDiscount!==undefined&&(entry.itemIds.length===0||entry.itemIds.length>40)))
   fail('INVALID_MULTI_BRANCH_ALLOCATION',400);
  const imageUrl=campaignImageUrl(entry.imageUrl);
  if(entry.imageUrl!==undefined&&!imageUrl)fail('INVALID_CAMPAIGN_IMAGE',400);
  const productId=entry.itemIds[0];
  return {businessId:entry.businessId,merchantIqd:entry.merchantIqd,platformIqd:entry.platformIqd,itemIds:[...entry.itemIds].sort(),
   ...(imageUrl?{imageUrl}:{}),
   ...(benefit===undefined?{}:{buyGet:{version:1,productId,lineId:productId,buyQuantity:2,freeQuantity:1,maxGroups:benefit.maxGroups}})};
 }).sort((a,b)=>a.businessId.localeCompare(b.businessId));
 if(branches.some(branch=>branch.platformIqd>0)&&(usageLimit==null||(type==='percentage'&&maxDiscountIqd==null)))
  fail('FUNDING_CAMPAIGN_LIMITS_REQUIRED',400);
 if(new Set(branches.map(b=>b.businessId)).size!==branches.length||
    branches.reduce((total,b)=>total+b.merchantIqd,0)>merchantCapIqd||
    branches.reduce((total,b)=>total+b.platformIqd,0)>platformCapIqd)
  fail('MULTI_BRANCH_ALLOCATION_EXCEEDS_CAP');
 return {title:title.trim(),type,value,validFrom:new Date(validFrom).toISOString(),validTo:new Date(validTo).toISOString(),
  ...(benefit===undefined?{}:{buyGet:{maxGroups:benefit.maxGroups}}),
  ...(unitDiscount===undefined?{}:{unitDiscount:{version:1,maxUnits:unitDiscount.maxUnits}}),
  ...(input.privateCode===undefined?{}:{privateCode:normalizePrivateOfferCode(input.privateCode)}),
  ...(input.merchantAudience?{merchantAudience:input.merchantAudience}:{}),
  ...(input.firstOrderAtOrganization?{firstOrderAtOrganization:true}:{}),
  ...(minimumOrderAmount>0?{minimumOrderAmount}:{}),
  ...(input.weeklySchedule===undefined?{}:{weeklySchedule:input.weeklySchedule.map(({day,startMinute,endMinute})=>({day,startMinute,endMinute}))}),
  usageLimit:usageLimit??null,perCustomerLimit:perCustomerLimit??null,maxDiscountIqd:maxDiscountIqd??null,merchantCapIqd,platformCapIqd,branches};
}

async function readAgreement(db,branch,owner,now){
 const {commercialAgreementId,commercialAgreementVersion,businessId,organizationId}=branch;
 if(!id(commercialAgreementId)||!Number.isSafeInteger(commercialAgreementVersion)||commercialAgreementVersion<1)return null;
 const pk='COMMERCIAL_AGREEMENT#'+commercialAgreementId;
 const currentKey={pk,sk:'CURRENT'};
 const termsKey={pk,sk:'VERSION#'+commercialAgreementVersion};
 const acceptKey={pk,sk:'ACCEPTANCE#'+commercialAgreementVersion};
 const approveKey={pk,sk:'APPROVAL#'+commercialAgreementVersion};
 const [current,record,accepted,approved]=await Promise.all([
  get(db,platform,currentKey),get(db,platform,termsKey),get(db,platform,acceptKey),get(db,staff,approveKey),
 ]);
 const terms=record?.terms;
 if(current?.version!==commercialAgreementVersion||current?.status!=='ACTIVE'||!current.termsHash||
    record?.termsHash!==current.termsHash||accepted?.termsHash!==current.termsHash||
    approved?.termsHash!==current.termsHash||accepted?.subjectId!==owner||accepted.status!=='ACCEPTED'||approved?.status!=='APPROVED'||
    terms?.id!==commercialAgreementId||terms.version!==commercialAgreementVersion||terms.merchantId!==organizationId||
    (terms.branchId!==null&&terms.branchId!==businessId)||terms.status!=='ACTIVE'||!(Date.parse(terms.effectiveFrom)<=now)||
    (terms.effectiveTo!==null&&!(now<Date.parse(terms.effectiveTo))))
  return null;
 return {id:commercialAgreementId,version:commercialAgreementVersion,effectiveTo:terms.effectiveTo,guards:[
  check(platform,currentKey,current,['version','status','termsHash']),
  check(platform,termsKey,record,['terms','termsHash']),
  check(platform,acceptKey,accepted,['subjectId','status','termsHash']),
  check(staff,approveKey,approved,['staffId','status','termsHash']),
 ]};
}

async function fundingStep(db,entry,child,branch,owner){
 const proposal=await get(db,platform,{pk:'BRANCH#'+entry.businessId,sk:'GOODS_FUNDING_PROPOSAL#'+child.discountId});
 if(proposal?.ownerId!==owner||proposal.businessId!==entry.businessId||
    proposal.organizationId!==branch.organizationId||proposal.campaignVersion!==child.version)
  return 'REQUEST_FUNDING';
 if(proposal.status==='SUBMITTED')return 'PROPOSAL_SUBMITTED';
 if(proposal.status==='DECLINED')return 'PROPOSAL_DECLINED';
 if(proposal.status==='COUNTER_OFFERED'&&id(proposal.draftId)&&Number.isSafeInteger(proposal.draftVersion)){
  const pk='DISCOUNT_FUNDING#'+proposal.draftId;
  const [draft,consent]=await Promise.all([
   get(db,staff,{pk,sk:'DRAFT'}),get(db,staff,{pk,sk:'CONSENT#'+proposal.draftVersion}),
  ]);
  if(draft?.version!==proposal.draftVersion||draft.ownerId!==owner||
     draft.values?.campaignId!==child.discountId||!draft.businessIds?.includes(entry.businessId))
   return 'REVIEW_TERMS';
  return consent?.subjectId===owner&&consent.hash===draft.hash?'WAITING_FOR_PLATFORM':'REVIEW_TERMS';
 }
 return 'REQUEST_FUNDING';
}

async function inspectBranch(db,entry,child,branch,owner,now){
 const menuKey=branchKey(entry.businessId);
 const fundingKey={pk:menuKey.pk,sk:'COMMERCIAL_SHARING#MERCHANT#'+child.discountId};
 const [menu,agreement,binding]=await Promise.all([
  get(db,platform,menuKey),readAgreement(db,branch,owner,now),get(db,platform,fundingKey),
 ]);
 const guards=[absent(deletion,businessKey(entry.businessId)),check(businesses,{businessId:entry.businessId},branch,branchFields)];
 let blocker=null, balance=null, funding='SELF_FUNDED', fundingId, fundingVersion, ledger, fundingPolicy;
 const scope=budget.selfScope(entry.businessId,child.discountId);
 if(entry.platformIqd===0){
  const key=budget.keyFor(scope.policyId);
  const record=await get(db,platform,key);
  balance=budget.read(record,scope);
  ledger={table:platform,record,key};
  if(balance.merchant.allocatedIqd!==entry.merchantIqd||balance.platform.allocatedIqd!==0||binding)fail('CAMPAIGN_ALLOCATION_MISMATCH');
  guards.push(check(platform,key,record,['version','merchant','platform','closedAt']),absent(platform,fundingKey));
  if(balance.merchant.availableIqd<=0||record.closedAt)blocker='BUDGET_EXHAUSTED';
 }else{
  funding='WAITING_FOR_APPROVAL';
  if(binding?.businessId===entry.businessId&&binding.ownerId===owner&&id(binding.policyId)){
   const policyKey={pk:'DISCOUNT_FUNDING#'+binding.policyId,sk:'CURRENT'};
   const policy=await get(db,staff,policyKey);
   const scopeId=policy?.budgetScope?.policyId??binding.policyId;
   const fundingCampaignId=child.fundingTermsId??child.discountId;
   const record=await get(db,staff,budget.keyFor(scopeId));
   if(policy?.status==='ACTIVE'&&policy.version===binding.policyVersion&&policy.budgeted===true&&
      policy.campaignId===fundingCampaignId&&policy.campaignVersion===child.version&&
      policy.branchId===entry.businessId&&policy.merchantId===branch.organizationId&&
      policy.acceptedBy===owner&&digest(policy)===binding.policyDigest&&record?.policyId===scopeId&&
      (!policy.budgetScope||policy.budgetScope.branchId===entry.businessId)){
    const expected=policy.budgetScope??fundingScope(binding.policyId,binding.policyVersion,entry.businessId,fundingCampaignId,child.version);
    balance=budget.read(record,expected);
    if(balance.merchant.allocatedIqd!==entry.merchantIqd||balance.platform.allocatedIqd!==entry.platformIqd)
     blocker='FUNDING_ALLOCATION_MISMATCH';
    else {
     ledger={table:staff,record,key:budget.keyFor(scopeId)};
     fundingId=policy.id;fundingVersion=policy.version;fundingPolicy=policy;
     funding=now<Date.parse(policy.effectiveFrom)?'APPROVED_SCHEDULED':'APPROVED';
     if(record.closedAt||balance.merchant.availableIqd<=0||balance.platform.availableIqd<=0)
      blocker='BUDGET_EXHAUSTED';
     else if(policy.effectiveTo!==null&&!(now<Date.parse(policy.effectiveTo)))blocker='FUNDING_EXPIRED';
     else if(funding==='APPROVED_SCHEDULED')blocker='FUNDING_NOT_EFFECTIVE';
     guards.push(check(platform,fundingKey,binding,['policyId','policyVersion','policyDigest']),
      check(staff,policyKey,policy,['status','version','campaignId','campaignVersion','effectiveFrom','effectiveTo']),
      check(staff,budget.keyFor(scopeId),record,['version','merchant','platform','closedAt']));
    }
   }
  }
  if(funding==='WAITING_FOR_APPROVAL'&&!blocker)blocker='FUNDING_APPROVAL_REQUIRED';
 }
 if(!agreement)blocker='AGREEMENT_REQUIRED';
 if(!menu?.publishedVersion||menu.businessId!==entry.businessId||!menu.productCount)blocker='PUBLISHED_MENU_REQUIRED';
 else if(entry.itemIds.length){
  const products=await Promise.all(entry.itemIds.map(productId=>get(db,platform,
   {pk:menuKey.pk,sk:'MENU_VERSION#'+menu.publishedVersion+'#PRODUCT#'+productId})));
  if(products.some((row,index)=>row?.product?.productId!==entry.itemIds[index]||
   row.product.businessId!==entry.businessId||row.version!==menu.publishedVersion||row.product.isAvailable!==true))
   blocker='PUBLISHED_PRODUCTS_UNAVAILABLE';
 }
 if(!blocker&&(entry.buyGet!==undefined||child.buyGet!==undefined)){
  if(process.env.OFFERS_BUY_GET_ENABLED!=='true'||!entry.buyGet||!isDeepStrictEqual(entry.buyGet,child.buyGet)){
   blocker='OFFER_BUY_GET_UNAVAILABLE';
  }else{
   try{
    const priceGuards=await validatePublishedBuyGet(db,entry.businessId,entry.buyGet,balance.merchant.availableIqd);
    const pricedMenu=priceGuards.find(op=>op.ConditionCheck.Key.sk==='MENU_VERSION#ACTIVE');
    if(pricedMenu.ConditionCheck.ExpressionAttributeValues[':version']!==menu.publishedVersion){
     blocker='BUY_GET_BRANCH_UNAVAILABLE';
    }else{
     guards.push(...priceGuards.filter(op=>op!==pricedMenu));
    }
   }catch(error){
    if(!error.code&&!error.status&&!error.statusCode)throw error;
    blocker='BUY_GET_BRANCH_UNAVAILABLE';
   }
  }
 }
 if(!branchReceivesOrders(branch,now))blocker='CAMPAIGN_BRANCH_NOT_ACCEPTING_ORDERS';
 if(now>=Date.parse(child.valid_to))blocker='CAMPAIGN_EXPIRED';
 if(!blocker)guards.push(check(platform,menuKey,menu,['businessId','publishedVersion','contentHash','productCount']),...agreement.guards);
 const state=child.status==='active'&&Date.parse(child.valid_from)>now?'scheduled':child.status;
 const step=funding==='WAITING_FOR_APPROVAL'&&state!=='ended'
  ? await fundingStep(db,entry,child,branch,owner) : undefined;
 return {guards,ledger,binding,fundingPolicy,bindingKey:fundingKey,view:{...entry,name:branch.businessName||branch.name||entry.businessId,discountId:child.discountId,
  state,funding,validTo:child.valid_to,...(child.fundingTermsId?{fundingTermsId:child.fundingTermsId}:{}),...(step?{fundingStep:step}:{}),blocker,balanceClosed:!!ledger?.record.closedAt,
  ...(ledger?.record.closure?{closure:ledger.record.closure}:{}),
  ...(ledger?.record.closedAt?{closedAt:ledger.record.closedAt}:{}),
  canEnd:editableStates.includes(child.status)&&(!binding||!!ledger),
  endReview:digest([child.status,child.version,binding?.policyId??null,ledger?.record.version??null]),
  balance:funding==='WAITING_FOR_APPROVAL'&&entry.platformIqd>0?null:balance,
  ...(fundingId?{fundingId,fundingVersion,approvedFundingSplit:approvedGoodsSplit(fundingPolicy)}:{}),
  review:digest([child.status,child.version,menu?.publishedVersion,agreement?.id,agreement?.version,fundingId,fundingVersion])}};
}

// Checkout rounds the restaurant share down for each order, then assigns
// the remainder to Wizz. Only show exact capacity when its bounds are proven.
function approvedGoodsSplit(policy) {
 const rounding=policy?.merchantShareFinalRounding;
 if(policy?.rounding!=='MERCHANT_TOWARD_ZERO_PLATFORM_REMAINDER'||rounding?.mode!=='TOWARD_ZERO'||
    rounding.incrementIqd!==1||!iqd(policy.merchantNumerator)||!iqd(policy.denominator)||
    policy.merchantNumerator<=0||policy.merchantNumerator>=policy.denominator)return null;
 return {merchantNumerator:policy.merchantNumerator,denominator:policy.denominator};
}

function branchCapacity(branch, policy, maxPerOrder, remainingUses) {
 const availability=(amount,reason,fullOrders=0,remainder=0)=>
  ({amount,reason,fullOrders,remainder});
 if(branch.blocker==='BUDGET_EXHAUSTED'){
  const reason=branch.balance?.platform?.availableIqd===0&&branch.platformIqd>0
   ? 'PLATFORM_SHARE_EXHAUSTED' : 'MERCHANT_SHARE_EXHAUSTED';
  return availability(0,branch.state==='active'?reason:undefined);
 }
 if(branch.state!=='active'||branch.blocker)return availability(0,branch.blocker??undefined);
 if(remainingUses===0)return availability(0,'USAGE_LIMIT_REACHED');
 const merchant=branch.balance?.merchant?.availableIqd, platform=branch.balance?.platform?.availableIqd;
 const unknown=()=>availability(null,'AVAILABILITY_UNVERIFIED');
 if(!iqd(merchant)||!iqd(platform)||remainingUses===null)return unknown();
 if(maxPerOrder===null){
  return branch.platformIqd===0&&remainingUses===Infinity?availability(merchant):unknown();
 }
 if(branch.platformIqd===0){
  return availability(Math.min(merchant,maxPerOrder*remainingUses),undefined,
   Math.floor(merchant/maxPerOrder),merchant%maxPerOrder);
 }
 const split=approvedGoodsSplit(policy);
 if(!split)return unknown();
 const numerator=BigInt(split.merchantNumerator),denominator=BigInt(split.denominator);
 const total=merchant+platform;
 const fullOrders=Math.floor(total/maxPerOrder),remainder=total%maxPerOrder;
 const fullShare=BigInt(maxPerOrder)*numerator/denominator;
 const maxOrders=Math.min(fullOrders,remainingUses);
 // All budget consumed with integer per-order shares, or every remaining use
 // fits a maximum-size order. Either case proves the ceiling is attainable.
 const fullUseCost=BigInt(maxOrders)*fullShare;
 const allMerchantCost=BigInt(fullOrders)*fullShare+BigInt(remainder)*numerator/denominator;
 if(maxOrders===remainingUses&&fullUseCost<=BigInt(merchant)&&
    BigInt(maxOrders*maxPerOrder)-fullUseCost<=BigInt(platform))
  return availability(maxOrders*maxPerOrder,undefined,fullOrders,remainder);
 if(BigInt(maxPerOrder)*numerator%denominator===0n&&allMerchantCost===BigInt(merchant))
  return availability(Math.min(total,maxPerOrder*remainingUses),undefined,fullOrders,remainder);
 return unknown();
}

function campaignCapacity(capacities,maxPerOrder,remainingUses) {
 if(capacities.some(capacity=>capacity.amount===null))return null;
 if(remainingUses===Infinity||maxPerOrder===null)
  return capacities.reduce((sum,capacity)=>sum+capacity.amount,0);
 const fullOrders=Math.min(remainingUses,capacities.reduce((sum,capacity)=>sum+capacity.fullOrders,0));
 const partial=capacities.map(capacity=>capacity.remainder).sort((a,b)=>b-a)
  .slice(0,remainingUses-fullOrders).reduce((sum,amount)=>sum+amount,0);
 return fullOrders*maxPerOrder+partial;
}

async function createCampaignService(db,owner,scopeBranch,clock=Date.now){
 if(!id(owner)||!id(scopeBranch))fail('OWNER_REQUIRED',403);
 const base=await get(db,businesses,{businessId:scopeBranch});
 if(!owned(base,owner)||await get(db,deletion,accountKey(owner)))fail('OWNER_REQUIRED',403);
 const now=clock(),at=new Date(now).toISOString();
 const ownerCheck=absent(deletion,accountKey(owner));
 async function scopedBranches(entries){
  const rows=await Promise.all(entries.map(async entry=>{
   const b=await get(db,businesses,{businessId:entry.businessId});
   if(!owned(b,owner)||b.organizationId!==base.organizationId)fail('CAMPAIGN_BRANCH_SCOPE_INVALID',403);
   if(await get(db,deletion,businessKey(entry.businessId)))fail('CAMPAIGN_BRANCH_SCOPE_INVALID',403);
   return b;
  }));
  return rows;
 }
 async function inspect(campaign){
  const rows=await scopedBranches(campaign.branches);
  const children=await Promise.all(campaign.branches.map(async entry=>{
   const row=await get(db,discounts,{discountId:entry.discountId});
   if(row?.businessId!==entry.businessId||row.campaignGroupId!==campaign.id||
      row.campaignOwnerId!==owner||row.campaignMerchantIqd!==entry.merchantIqd||
      row.campaignPlatformIqd!==entry.platformIqd||
      (campaign.minimumOrderAmount??0)!==(row.minimumOrderAmount??0)||
      !isDeepStrictEqual(campaign.unitDiscount,row.unitDiscount)||
      (campaign.unitDiscount!==undefined&&(campaign.value!==row.value||
       campaign.maxDiscountIqd!==row.maxDiscountAmount||row.calculationMode!=='perItem'||
       !isDeepStrictEqual(entry.itemIds,row.applicable_item_ids))))
    fail('CAMPAIGN_BRANCH_VERSION_UNAVAILABLE');
   return row;
  }));
  const states=await Promise.all(campaign.branches.map((entry,i)=>inspectBranch(db,entry,children[i],rows[i],owner,now)));
  return {children,states};
 }
 async function view(campaign){
  const {states,children}=await inspect(campaign);
  let remainingUses=Infinity;
  if(campaign.usageLimit!=null&&states.some(({view:b})=>b.state==='active'&&!b.blocker)){
   try{
    const counter=await get(db,offerJourney,{pk:'CAMPAIGN#'+campaign.id,sk:'ORDERS'});
    remainingUses=!counter?campaign.usageLimit:
     Number.isSafeInteger(counter.version)&&counter.version>0&&counter.version<Number.MAX_SAFE_INTEGER&&
      Number.isSafeInteger(counter.count)&&counter.count>=0&&counter.count<Number.MAX_SAFE_INTEGER
      ? Math.max(0,campaign.usageLimit-counter.count) : null;
   }catch(error){
    if(!['AccessDeniedException','ResourceNotFoundException'].includes(error.name))throw error;
    remainingUses=null;
   }
  }
  const maxPerOrder=campaign.buyGet?null:campaign.unitDiscount?campaign.maxDiscountIqd:campaign.type==='fixedAmount'
   ? Math.min(campaign.value,campaign.maxDiscountIqd??campaign.value):campaign.maxDiscountIqd;
  const capacities=states.map(({view:b,fundingPolicy})=>campaign.buyGet&&b.state==='active'&&!b.blocker&&remainingUses!==0
   ?{amount:null,reason:'AVAILABILITY_UNVERIFIED'}:branchCapacity(b,fundingPolicy,maxPerOrder,remainingUses));
  const branches=states.map(({view:b},i)=>({...b,availableDiscountIqd:capacities[i].amount,
   ...(capacities[i].reason?{availabilityReason:capacities[i].reason}:{})}));
  const availableDiscountIqd=campaignCapacity(capacities,maxPerOrder,remainingUses);
  const {pk,sk,ownerId,organizationId,...safe}=campaign;
  const available=side=>branches.reduce((sum,b)=>sum+
   (b.state==='active'&&!b.blocker?(b.balance?.[side]?.availableIqd??0):0),0);
  const totals=side=>{
   const cap=campaign[side+'CapIqd'];
   const allocated=branches.reduce((sum,b)=>sum+b[side+'Iqd'],0);
   const used=field=>branches.reduce((sum,b)=>sum+(b.balance?.[side]?.[field]??0),0);
   return {cap,allocated,unallocated:cap-allocated,
    reservedIqd:used('reservedIqd'),consumedIqd:used('consumedIqd'),reversedIqd:used('reversedIqd'),netIqd:used('netIqd'),
    availableIqd:available(side),remainingIqd:cap-used('reservedIqd')-used('consumedIqd')};
  };
  return {...safe,branches,
   canRevise:revisionsEnabled()&&children.every(child=>editableStates.includes(child.status)&&contentVersion(child)&&
    !child.legalHold&&!child.retentionHold&&!child.isDeleted&&!child.deletedAt)&&
    children.some(child=>child.status!=='inactive')&&contentVersion(campaign),
   revisionReview:revisionBasis(campaign,children),
   ...(campaign.pendingRevision?{revisionFunding:await revisionFunding(campaign,states)}:{}),
   merchant:totals('merchant'),platform:totals('platform'),availableDiscountIqd,
   ...(availableDiscountIqd===null?{availabilityReason:'AVAILABILITY_UNVERIFIED'}:{}),
   activeBranches:branches.filter(b=>b.state==='active'&&!b.blocker&&b.availabilityReason!=='USAGE_LIMIT_REACHED').length};
 }
 async function write(operations,req,fingerprint,result,codeClaim){
  const marker={...requestKey(owner,req),fingerprint,result};
  try{await db.send(new TransactWriteCommand({TransactItems:[ownerCheck,...operations,put(platform,marker)]}));}
  catch(error){
   const saved=await get(db,platform,requestKey(owner,req));
   if(saved?.fingerprint===fingerprint)return saved.result;
   if(saved)fail('CAMPAIGN_REQUEST_CONFLICT');
   if(['TransactionCanceledException','ConditionalCheckFailedException'].includes(error.name)){
    if(await merchantCodeConflict(db,codeClaim))fail('OFFER_CODE_IN_USE');
    fail('CAMPAIGN_REVIEW_CHANGED');
   }
   throw error;
  }
  return result;
 }
 function applyRevisionTerms(child, row, terms, at){
  const next={...child,title:terms.title,value:terms.value,version:child.version+1,updated_at:at};
  if(terms.validTo!==row.validTo)next.valid_to=terms.validTo;
  for(const field of ['minimumOrderAmount','merchantAudience']){
   if(terms[field]===null)delete next[field];
   else next[field]=terms[field];
  }
  if(terms.firstOrderAtOrganization){next.firstOrderOnly=true;next.firstOrderScope='organization';}
  else {delete next.firstOrderOnly;delete next.firstOrderScope;}
  return next;
 }
 async function revisionFunding(row,states){
  const entries=row.pendingRevision?.fundingEntries??[];
  const rows=await scopedBranches(entries);
  return Promise.all(entries.map(async (entry,i)=>{
   const child=await get(db,discounts,{discountId:entry.discountId});
   const live=states.find(state=>state.view.businessId===entry.businessId);
   if(child?.campaignRevision?.id!==row.pendingRevision.id||child.businessId!==entry.businessId||
      child.campaignRevision.liveDiscountId!==live.view.discountId||child.status!=='inactive')
    fail('CAMPAIGN_REVIEW_CHANGED');
   const candidate=await inspectBranch(db,entry,child,rows[i],owner,now);
   return candidate.view;
  }));
 }
 async function retireRevision(draft){
  return Promise.all((draft?.fundingEntries??[]).map(async entry=>{
   const child=await get(db,discounts,{discountId:entry.discountId});
   if(child?.campaignRevision?.id!==draft.id||child.businessId!==entry.businessId||
      child.campaignOwnerId!==owner||child.status!=='inactive')fail('CAMPAIGN_REVIEW_CHANGED');
   return {Put:{TableName:discounts,Item:{...child,status:'ended',updated_at:at},...fence(child)}};
  }));
 }
 async function revise(input,row,key,fingerprint){
  const {children,states:liveStates}=await inspect(row);
  const basis=revisionBasis(row,children);
  if(input.action!=='DISCARD_REVISION'&&(!contentVersion(row)||!children.some(child=>child.status!=='inactive')||
     children.some(child=>!contentVersion(child)||!editableStates.includes(child.status)||
      child.legalHold||child.retentionHold||child.deletedAt||child.isDeleted)))
   fail('CAMPAIGN_REVISION_UNAVAILABLE');
  const draft=row.pendingRevision;
  if(input.review!==basis||(input.pendingId??null)!==(draft?.id??null))fail('CAMPAIGN_REVIEW_CHANGED');
  const parentFence=fenceFields(row,['version','branches','ownerId','organizationId','pendingRevision']);
  const save=record=>({Put:{TableName:platform,Item:record,...parentFence}});
  const outcome={id:row.id};
  if(input.action==='SAVE_REVISION'){
   const patch=input.terms;
   if(!patch||typeof patch!=='object'||Array.isArray(patch)||
      Object.keys(patch).some(field=>!revisionFields.includes(field)))fail('INVALID_MULTI_BRANCH_CAMPAIGN',400);
   const merged={...row};
   for(const [field,value] of Object.entries(patch)){
    if(value===null&&['merchantAudience','firstOrderAtOrganization','minimumOrderAmount'].includes(field))delete merged[field];
    else merged[field]=value;
   }
   const proposed=termsOf(parseDraft(merged,now));
   if(isDeepStrictEqual(proposed,termsOf(row)))fail('CAMPAIGN_REVISION_WITHOUT_CHANGES',400);
   const fundingEntries=[], fundingWrites=[];
   for(const [index,entry] of row.branches.entries()){
    if(entry.platformIqd===0)continue;
    const live=liveStates[index];
    if(live.binding&&!live.ledger)fail('CAMPAIGN_REVISION_NEEDS_FUNDING');
    const discountId=digest([row.id,input.requestId,entry.businessId]);
    const child=applyRevisionTerms(children[index],row,proposed,at);
    delete child.fundingTermsId;
    const campaignRevision={id:input.requestId,liveDiscountId:entry.discountId,
     ...(live.ledger?{budgetScope:ledgerScope(live.ledger.record)}:{})};
    fundingEntries.push({...entry,discountId});
    fundingWrites.push(put(discounts,{...child,id:discountId,discountId,campaignRevision,status:'inactive',usage_count:0,created_at:at}));
   }
   const pendingRevision={id:input.requestId,basis,terms:proposed,savedAt:at,fundingEntries};
   return write([save({...row,pendingRevision}),...await retireRevision(draft),...fundingWrites],
    input.requestId,fingerprint,outcome);
  }
  const {pendingRevision,...current}=row;
  if(!draft)fail('CAMPAIGN_REVIEW_CHANGED');
  if(input.action==='DISCARD_REVISION')
   return write([save(current),...await retireRevision(draft)],input.requestId,fingerprint,outcome);
  if(draft.basis!==basis)fail('CAMPAIGN_REVIEW_CHANGED');
  const updated={...current,version:row.version+1,updatedAt:at};
  for(const [field,value] of Object.entries(draft.terms)){
   if(value===null)delete updated[field];
   else updated[field]=value;
  }
  parseDraft(updated,now);
  const branchRows=await scopedBranches(row.branches);
  const candidates=children.map(child=>applyRevisionTerms(child,row,draft.terms,at));
  const states=await Promise.all(candidates.map(async (child,index)=>{
   const entry=row.branches[index],branch=branchRows[index];
   if(!entry.platformIqd)return inspectBranch(db,entry,child,branch,owner,now);
   const pending=draft.fundingEntries?.find(candidate=>candidate.businessId===entry.businessId);
   if(!pending)fail('CAMPAIGN_REVISION_NEEDS_FUNDING');
   const staged=await get(db,discounts,{discountId:pending.discountId});
   const live=liveStates[index];
   if(staged?.campaignRevision?.id!==draft.id||staged.campaignRevision.liveDiscountId!==child.discountId||
      staged.businessId!==entry.businessId||staged.campaignOwnerId!==owner||staged.status!=='inactive'||
      staged.version!==child.version||staged.valid_to!==child.valid_to||staged.valid_from!==child.valid_from||
      staged.legalHold||staged.retentionHold||staged.isDeleted||staged.deletedAt||
      (live.binding&&!live.ledger)||!isDeepStrictEqual(staged.campaignRevision.budgetScope,
       live.ledger?ledgerScope(live.ledger.record):undefined))fail('CAMPAIGN_REVIEW_CHANGED');
   const state=await inspectBranch(db,pending,staged,branch,owner,now);
   if(!state.binding||!state.ledger||!state.fundingPolicy)fail('CAMPAIGN_REVISION_NEEDS_FUNDING');
   child.fundingTermsId=staged.discountId;
   return {...state,staged,live};
  }));
  const ops=[save(updated),put(platform,{...revisionKey(owner,row.id,row.version),campaignId:row.id,
   version:row.version,terms:termsOf(row),nextTerms:draft.terms,branchTerms:children.map((child,index)=>({
    businessId:child.businessId,discountId:child.discountId,version:child.version,validTo:child.valid_to,
    ...(liveStates[index].binding
     ?{fundingPolicyId:liveStates[index].binding.policyId,
       fundingPolicyVersion:liveStates[index].binding.policyVersion}
     :{}),
   })),replacedAt:at,replacedBy:owner,requestId:input.requestId})];
  const guardTargets=new Set();
  for(const [index,state] of states.entries()){
   if(state.view.blocker)fail(state.view.blocker);
   if(state.staged){
    const {live,staged,binding}=state;
    ops.push({Put:{TableName:platform,Item:{...binding,...live.bindingKey},
     ...(live.binding?fenceFields(live.binding,['policyId','policyVersion','policyDigest']):{ConditionExpression:'attribute_not_exists(pk)'})}});
    ops.push({Put:{TableName:discounts,Item:{...staged,status:'ended',updated_at:at},...fence(staged)}});
   }
   for(const guard of state.guards){
    const {TableName,Key}=guard.ConditionCheck;
    const target=digest([TableName,Key]);
    if(!guardTargets.has(target)){ops.push(guard);guardTargets.add(target);}
   }
   ops.push({Put:{TableName:discounts,Item:candidates[index],...fence(children[index])}});
  }
  return write(ops,input.requestId,fingerprint,outcome);
 }
 return {
  async previewTerms(campaignId,businessId){
   if(!id(campaignId)||!id(businessId))fail('CAMPAIGN_UNAVAILABLE',404);
   const campaign=await get(db,platform,campaignKey(owner,campaignId));
   if(campaign?.ownerId!==owner||campaign.organizationId!==base.organizationId)fail('CAMPAIGN_UNAVAILABLE',404);
   const index=campaign.branches.findIndex(entry=>entry.businessId===businessId);
   if(index<0)fail('CAMPAIGN_BRANCH_SCOPE_INVALID',403);
   const {children,states}=await inspect(campaign);
   const child=children[index],branch=states[index].view;
   const split=branch.approvedFundingSplit;
   if(branch.state==='ended'||branch.funding!=='APPROVED'||!split||
      (branch.blocker&&branch.blocker!=='BUDGET_EXHAUSTED'))
    fail(branch.blocker||'FUNDING_APPROVAL_REQUIRED');
   return {
    terms:{
     type:child.type,value:child.value,calculationMode:child.calculationMode,
     applicability:child.applicability,applicableItemIds:child.applicable_item_ids,
     maxDiscountAmount:child.maxDiscountAmount,perCustomerLimit:child.perCustomerLimit,
     minimumOrderAmount:child.minimumOrderAmount,
     ...(child.unitDiscount?{unitDiscount:child.unitDiscount}:{}),
     validFrom:child.valid_from,validTo:child.valid_to,weeklySchedule:child.weeklySchedule,
     targetRegionIds:child.targetRegionIds,excludedRegionIds:child.excludedRegionIds,
     firstOrderAtOrganization:child.firstOrderScope==='organization',
     merchantAudience:child.merchantAudience,
    },
    funding:{...split,version:branch.fundingVersion,balance:branch.balance},
   };
  },
  async movements(campaignId,businessId,from,to,cursor){
   if(!id(campaignId)||!id(businessId))fail('CAMPAIGN_UNAVAILABLE',404);
   const campaign=await get(db,platform,campaignKey(owner,campaignId));
   if(campaign?.ownerId!==owner||campaign.organizationId!==base.organizationId)fail('CAMPAIGN_UNAVAILABLE',404);
   const index=campaign.branches.findIndex(entry=>entry.businessId===businessId);
   if(index<0)fail('CAMPAIGN_BRANCH_SCOPE_INVALID',403);
   const {states}=await inspect(campaign);
   const {view:branch,ledger}=states[index];
   return readOfferBudgetMovements(db,ledger,businessId,branch.discountId,from,to,cursor);
  },
  async publishedItems(businessId){
   if(!id(businessId))fail('CAMPAIGN_BRANCH_SCOPE_INVALID',403);
   await scopedBranches([{businessId}]);
   const key=branchKey(businessId),menu=await get(db,platform,key);
   if(menu?.businessId!==businessId||!id(menu.publishedVersion)||!Number.isSafeInteger(menu.productCount)||
      menu.productCount<1||menu.productCount>1000)fail('PUBLISHED_MENU_REQUIRED');
   const items=[];
   let cursor;
   do {
    const page=await db.send(new QueryCommand({TableName:platform,ConsistentRead:true,
     KeyConditionExpression:'pk=:pk AND begins_with(sk,:prefix)',
     ExpressionAttributeValues:{':pk':key.pk,':prefix':'MENU_VERSION#'+menu.publishedVersion+'#PRODUCT#'},
     Select:'SPECIFIC_ATTRIBUTES',ProjectionExpression:'product, #version',ExpressionAttributeNames:{'#version':'version'},ExclusiveStartKey:cursor}));
    for(const row of page.Items||[]){
     const product=row.product;
     if(row.version!==menu.publishedVersion||product?.businessId!==businessId||!id(product.productId))
      fail('PUBLISHED_PRODUCTS_UNAVAILABLE');
     items.push(product);
    }
    if(items.length>menu.productCount)fail('PUBLISHED_PRODUCTS_UNAVAILABLE');
    cursor=page.LastEvaluatedKey;
   }while(cursor);
   const latest=await get(db,platform,key);
   if(items.length!==menu.productCount||latest?.publishedVersion!==menu.publishedVersion)
    fail('CAMPAIGN_REVIEW_CHANGED');
   return items.filter(product=>product.isAvailable===true).map(product=>{
    const imageUrl=campaignImageUrl(product.imageUrl);
    return {
     productId:product.productId,name:product.name_ar||product.name||product.name_en||product.productId,
     ...(imageUrl?{imageUrl}:{}),
     ...(Array.isArray(product.optionGroups) && product.optionGroups.length ? {optionGroups:product.optionGroups} : {}),
    };
   });
  },
  async list(){
   const rows=[];
   let cursor;
   do {
    const page=await db.send(new QueryCommand({TableName:platform,ConsistentRead:true,
     KeyConditionExpression:'pk=:pk AND begins_with(sk,:prefix)',
     ExpressionAttributeValues:{':pk':campaignKey(owner,'').pk,':prefix':'CAMPAIGN#'},ExclusiveStartKey:cursor}));
    rows.push(...(page.Items||[]).filter(row=>row.organizationId===base.organizationId&&row.ownerId===owner));
    if(rows.length>100)fail('CAMPAIGN_LIST_TOO_LARGE');
    cursor=page.LastEvaluatedKey;
   }while(cursor);
   return (await Promise.all(rows.map(async row=>{
    try{return await view(row);}catch(error){if(error.status!==403)throw error;return null;}
   }))).filter(Boolean).sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
  },
  async act(input){
   if(input.gift!==undefined)fail('OFFER_GIFT_PREVIEW_ONLY');
   if(input.action!=='CREATE'&&input.buyGet!==undefined)fail('OFFER_BUY_GET_UNAVAILABLE',409);
   if(input.action!=='CREATE'&&input.unitDiscount!==undefined)fail('INVALID_UNIT_DISCOUNT_TERMS',409);
   if(!requestId(input.requestId))fail('REQUEST_ID_REQUIRED',400);
   const fingerprint=digest(input),previous=await get(db,platform,requestKey(owner,input.requestId));
   if(previous){
    if(previous.fingerprint!==fingerprint)fail('CAMPAIGN_REQUEST_CONFLICT');
    const record=await get(db,platform,campaignKey(owner,previous.result.id));
    if(record?.ownerId!==owner||record.organizationId!==base.organizationId)fail('CAMPAIGN_UNAVAILABLE',404);
    await scopedBranches(record.branches);
    return previous.result;
   }
   if(input.action!=='CREATE'&&input.templateRef!==undefined)fail('TEMPLATE_TERMS_LOCKED');
   if(input.action==='CREATE'){
    const templateRef=parseTemplateRef(input.templateRef);
    const draft=parseDraft(input,now),branches=await scopedBranches(draft.branches);
    const geography = await regionTerms(db,input);
    for (const [key, ids] of Object.entries(geography)) {
     if (ids.length) draft[key] = ids;
    }
    const campaignId=digest([owner,input.requestId]).slice(0,40);
    const entries=draft.branches.map(entry=>({...entry,discountId:digest([campaignId,entry.businessId])}));
    const row={...campaignKey(owner,campaignId),...draft,id:campaignId,ownerId:owner,
     organizationId:base.organizationId,branches:entries,createdAt:at,version:1};
    if(draft.privateCode!==undefined&&process.env.OFFERS_PRIVATE_CODES_ENABLED!=='true')fail('OFFER_CODES_UNAVAILABLE');
    const codeClaim=draft.privateCode===undefined?null:await merchantCodeClaim(db,draft.privateCode,campaignId);
    const ops=[...(codeClaim?[codeClaim]:[])];
    for(const [index,entry] of entries.entries()){
     const {businessId,discountId,itemIds}=entry;
     const child={discountId,id:discountId,businessId,title:draft.title,type:draft.type,value:draft.value,
      ...(entry.imageUrl?{imageUrl:entry.imageUrl}:{}),
      applicability:itemIds.length?'specificItems':'allItems',applicable_item_ids:itemIds,
      calculationMode:draft.unitDiscount?'perItem':'order',
      ...(draft.unitDiscount?{unitDiscount:draft.unitDiscount}:{}),
      valid_from:draft.validFrom,valid_to:draft.validTo,perCustomerLimit:draft.perCustomerLimit,usage_count:0,
      usage_limit:draft.usageLimit,maxDiscountAmount:draft.maxDiscountIqd,
      ...(draft.minimumOrderAmount?{minimumOrderAmount:draft.minimumOrderAmount}:{}),
      ...(draft.targetRegionIds?{targetRegionIds:draft.targetRegionIds}:{}),
      ...(draft.excludedRegionIds?{excludedRegionIds:draft.excludedRegionIds}:{}),
      ...(draft.privateCode?{privateCode:draft.privateCode}:{}),
      ...(entry.buyGet?{buyGet:entry.buyGet}:{}),
      ...(draft.merchantAudience?{merchantAudience:draft.merchantAudience}:{}),
      ...(draft.firstOrderAtOrganization?{firstOrderOnly:true,firstOrderScope:'organization'}:{}),
      ...(draft.weeklySchedule?{weeklySchedule:draft.weeklySchedule}:{}),
      status:'inactive',version:1,created_at:at,updated_at:at,campaignGroupId:campaignId,
      campaignOwnerId:owner,campaignMerchantIqd:entry.merchantIqd,campaignPlatformIqd:entry.platformIqd,
      ...(entry.platformIqd>0?{requiresSharedFunding:true}:{selfBudgetIqd:entry.merchantIqd})};
     if(templateRef){
      const {snapshot,condition}=await verifyTemplateWrite(db,{sub:owner,businessId},templateRef,
       {...child,minimum_order_amount:child.minimumOrderAmount},process.env);
      child.templateRef=templateRef;
      child.templateSnapshot=snapshot;
      if(index===0){
       row.templateRef=templateRef;
       row.templateSnapshot=snapshot;
       ops.push(condition);
      }
     }
     ops.push(check(businesses,{businessId},branches[index],branchFields),absent(deletion,businessKey(businessId)),put(discounts,child));
     if(entry.platformIqd===0){
      const scope=budget.selfScope(businessId,discountId);
      ops.push(put(platform,budget.initialize({...scope,id:scope.policyId,version:1},
       {merchantIqd:entry.merchantIqd,platformIqd:0},at)));
     }
    }
    return write([put(platform,row),...ops],input.requestId,fingerprint,{id:campaignId},codeClaim);
   }
   const ending=['END_BRANCH','END_ALL'].includes(input.action);
   const revisionAction=['SAVE_REVISION','PUBLISH_REVISION','DISCARD_REVISION'].includes(input.action);
   if(!id(input.id)||(!revisionAction&&!['PUBLISH','PAUSE','END_BRANCH','END_ALL'].includes(input.action)))fail('INVALID_CAMPAIGN_ACTION',400);
   const key=campaignKey(owner,input.id),row=await get(db,platform,key);
   if(!row||row.ownerId!==owner||row.organizationId!==base.organizationId)fail('CAMPAIGN_UNAVAILABLE',404);
   if(revisionAction){
    if(row.templateRef&&input.action!=='DISCARD_REVISION')fail('TEMPLATE_TERMS_LOCKED');
    if(!revisionsEnabled()&&input.action!=='DISCARD_REVISION')fail('CAMPAIGN_REVISION_UNAVAILABLE');
    return revise(input,row,key,fingerprint);
   }
   const {states,children}=await inspect(row);
   const selections=input.branches;
   if(!Array.isArray(selections)||!selections.length||
      new Set(selections.map(branch=>branch?.businessId)).size!==selections.length||
      selections.some(branch=>!id(branch?.businessId)||typeof branch.review!=='string'))fail('CAMPAIGN_BRANCH_SELECTION_REQUIRED',400);
   if(input.action==='END_BRANCH'&&selections.length!==1)fail('CAMPAIGN_BRANCH_SELECTION_REQUIRED',400);
   if(input.action==='END_ALL'&&states.some(({view:b})=>b.state!=='ended'&&
      !selections.some(entry=>entry.businessId===b.businessId)))fail('CAMPAIGN_BRANCH_SELECTION_REQUIRED',400);
   const pending=states.filter(({view:b})=>['inactive','paused'].includes(b.state));
   if(input.action==='PUBLISH'&&pending.some(({view:b})=>!selections.some(entry=>entry.businessId===b.businessId))&&input.partialConfirmed!==true)
    fail('PARTIAL_PUBLICATION_CONFIRMATION_REQUIRED');
   const ops=[check(platform,key,row,['version','branches','ownerId','organizationId'])];
   const guardTargets=new Set(), releases=new Map();
   let templateCondition;
   for(const {businessId:id,review} of selections){
    const index=row.branches.findIndex(b=>b.businessId===id),state=states[index],child=children[index];
    if(!state||(ending?state.view.endReview:state.view.review)!==review||!editableStates.includes(child.status)||
       child.legalHold||child.retentionHold||child.isDeleted||child.deletedAt)fail('CAMPAIGN_REVIEW_CHANGED');
    const activate=input.action==='PUBLISH';
    if(activate&&(child.status==='active'||state.view.blocker))fail(state.view.blocker||'CAMPAIGN_ALREADY_ACTIVE');
    if(activate&&row.templateRef&&!child.templatePublishedAt){
     const {condition}=await verifyTemplateWrite(db,{sub:owner,businessId:id},row.templateRef,
      {...child,minimum_order_amount:child.minimumOrderAmount},process.env);
     templateCondition=condition;
    }
    if(!activate&&!ending&&child.status!=='active')fail('CAMPAIGN_REVIEW_CHANGED');
    for(const guard of (activate?state.guards:state.guards.slice(0,2))){
     const operation=guard.ConditionCheck;
     const target=digest([operation.TableName,operation.Key]);
     if(!guardTargets.has(target)){ops.push(guard);guardTargets.add(target);}
    }
    if(ending){
     if(!state.view.canEnd)fail('CAMPAIGN_FUNDING_CLOSURE_UNAVAILABLE');
     const {ledger,binding,bindingKey}=state;
     ops.push(binding
      ?check(platform,bindingKey,binding,['policyId','policyVersion','policyDigest'])
      :absent(platform,bindingKey));
     if(ledger){
      const {table,record,key:ledgerKey}=ledger;
      if(record.closedAt||record.version>=Number.MAX_SAFE_INTEGER)fail('CAMPAIGN_REVIEW_CHANGED');
      const commitmentKey={pk:'BRANCH#'+id,sk:'OFFER_SPEND_COMMITMENT#'+child.discountId};
      const commitment=await get(db,platform,commitmentKey);
      const {merchant,platform:platformBalance}=state.view.balance;
      let closedDelegation;
      if(commitment){
       if(commitment.ownerId!==owner||commitment.branchId!==id||commitment.campaignId!==child.discountId||
          commitment.amountIqd!==merchant.allocatedIqd||typeof commitment.subjectId!=='string')
        fail('CAMPAIGN_FUNDING_CLOSURE_UNAVAILABLE');
       closedDelegation={ownerId:owner,subjectId:commitment.subjectId};
       releases.set(commitment.subjectId,(releases.get(commitment.subjectId)??0)+merchant.availableIqd);
      }
      ops.push(commitment
       ?check(platform,commitmentKey,commitment,['ownerId','branchId','campaignId','subjectId','amountIqd'])
       :absent(platform,commitmentKey));
      const closure={
       merchantReleasedIqd:merchant.availableIqd,platformReleasedIqd:platformBalance.availableIqd,
       merchantReservedIqd:merchant.reservedIqd,platformReservedIqd:platformBalance.reservedIqd,
       delegationReleasedIqd:commitment?merchant.availableIqd:0,
      };
      ops.push({Put:{TableName:table,Item:{...record,version:record.version+1,closedAt:at,closure,
       ...(closedDelegation?{closedDelegation,campaignGroupId:row.id}:{})},
       ...fenceFields(record,['version','merchant','platform','closedAt'])}});
     }
    }
    ops.push({Put:{TableName:discounts,Item:{...child,status:ending?'ended':activate?'active':'paused',updated_at:at,
    ...(activate&&row.templateRef&&!child.templatePublishedAt?{templatePublishedAt:at}:{})},...fence(child)}});
   }
   for(const [subjectId,amount] of releases){
    if(!amount)continue;
    const {Item:grant}=await db.send(new GetCommand(budget.delegationRead(platform,owner,subjectId)));
    ops.push(budget.releaseDelegation(platform,grant,owner,subjectId,amount));
   }
   if(templateCondition)ops.push(templateCondition);
   return write(ops,input.requestId,fingerprint,{id:row.id});
  },
 };
}
module.exports={createCampaignService,campaignKey,readAgreement};
