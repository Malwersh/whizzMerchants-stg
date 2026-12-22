'use strict';

const {QueryCommand}=require('@aws-sdk/lib-dynamodb');

const iqd=value=>Number.isSafeInteger(value)&&value>=0&&value<=1_000_000_000;
const reference=value=>typeof value==='string'&&/^[A-Za-z0-9][A-Za-z0-9_:#.-]{0,149}$/.test(value);
const fail=(code,status=409)=>{throw Object.assign(Error(code),{status});};

async function readOfferBudgetMovements(db,ledger,businessId,discountId,from,to,cursor){
  const boundary=(day,offset=0)=>{
   if(typeof day!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(day))fail('CAMPAIGN_INVALID_MOVEMENT_PERIOD',400);
   const value=Date.parse(day+'T00:00:00.000Z');
   if(!Number.isFinite(value)||new Date(value).toISOString().slice(0,10)!==day)
    fail('CAMPAIGN_INVALID_MOVEMENT_PERIOD',400);
   return value-10800000+offset;
  };
  const start=boundary(from),end=boundary(to,86400000);
  if(start>=end||end-start>93*86400000)fail('CAMPAIGN_INVALID_MOVEMENT_PERIOD',400);
  if(!ledger)return {items:[],nextCursor:null,coverage:'NO_VERIFIED_LEDGER'};
  const low='MOVEMENT#'+new Date(start).toISOString(),high='MOVEMENT#'+new Date(end).toISOString();
  const {pk}=ledger.key;
  let exclusiveStartKey;
  if(cursor!==undefined){
   try{
    if(typeof cursor!=='string'||cursor.length>1000)throw Error();
    const decoded=JSON.parse(Buffer.from(cursor,'base64url').toString());
    if(decoded.pk!==pk||decoded.low!==low||decoded.high!==high||
       typeof decoded.sk!=='string'||decoded.sk<=low||decoded.sk>=high)throw Error();
    exclusiveStartKey={pk,sk:decoded.sk};
   }catch{fail('CAMPAIGN_INVALID_MOVEMENT_CURSOR',400);}
  }
  const page=await db.send(new QueryCommand({
   TableName:ledger.table,ConsistentRead:true,KeyConditionExpression:'pk=:pk AND sk BETWEEN :low AND :high',
   ExpressionAttributeValues:{':pk':pk,':low':low,':high':high},
   ScanIndexForward:false,Limit:25,...(exclusiveStartKey?{ExclusiveStartKey:exclusiveStartKey}:{}),
  }));
  const items=(page.Items||[]).map(row=>{
   const instant=Date.parse(row.at);
   if(row.pk!==pk||row.kind!=='GOODS_CAMPAIGN_BUDGET_MOVEMENT'||row.schemaVersion!==1||
      row.branchId!==businessId||row.campaignId!==discountId||
      row.policyId!==ledger.record.policyId||!Number.isSafeInteger(row.policyVersion)||row.policyVersion<1||row.policyVersion>ledger.record.policyVersion||
      !Number.isSafeInteger(row.version)||row.version<1||
      !Number.isFinite(instant)||instant<start||instant>=end||row.at!==new Date(instant).toISOString()||
      row.sk!=='MOVEMENT#'+row.at+'#'+String(row.version).padStart(16,'0')||
      !['RESERVE','CONSUME','RELEASE','REVERSE'].includes(row.operation)||
      !iqd(row.merchantIqd)||!iqd(row.platformIqd)||!reference(row.orderId)||
      row.refundId!==undefined&&!reference(row.refundId))fail('CAMPAIGN_MOVEMENT_PROOF_INVALID');
   const {sk,operation,at,orderId,merchantIqd,platformIqd,refundId}=row;
   return {id:sk,operation,at,orderId,merchantIqd,platformIqd,...(refundId?{refundId}:{})};
  });
  return {items,coverage:'RECORDED_MOVEMENTS_ONLY',
   nextCursor:page.LastEvaluatedKey?Buffer.from(JSON.stringify({pk,sk:page.LastEvaluatedKey.sk,low,high})).toString('base64url'):null};
}

module.exports={readOfferBudgetMovements};
