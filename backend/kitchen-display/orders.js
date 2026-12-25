'use strict';
const {kitchenTables}=require('./tables');
const {QueryCommand,GetCommand}=require('@aws-sdk/lib-dynamodb');
const statuses=['confirmed','in_kitchen','preparing','ready','ready_for_pickup','reassigning','assigned','heading_to_store','arrived_at_store'];
const unavailable=()=>{throw Object.assign(Error('KITCHEN_SNAPSHOT_INCOMPLETE'),{status:503});};

function ticketOption(entry) {
 const label=(typeof entry==='string'?entry:entry?.name)?.trim?.();
 if(!label)return null;
 const count=/\s*[×xX]\s*([0-9٠-٩۰-۹]+)$/.exec(label);
 const name=count?label.slice(0,count.index).trim():label;
 if(!name)return null;
 const rawQuantity=count?.[1]??entry?.quantity;
 const value=typeof rawQuantity==='string'&&/^[0-9٠-٩۰-۹]+$/.test(rawQuantity)
  ? Number(rawQuantity.replace(/[٠-٩۰-۹]/g,digit=>
    String(digit.charCodeAt(0)-(digit<='٩'?0x660:0x6f0))))
  : rawQuantity;
 const quantity=Number.isSafeInteger(value)&&value>0?value:undefined;
 return {name,...(quantity!==undefined?{quantity}:{})};
}

const optionKey=name=>name.replace(/\s*[：:]\s*/g,':').replace(/\s+/g,' ').toLowerCase();
function ticketOptions(item) {
 const legacy=Array.isArray(item.modifiers)&&item.modifiers.length
  ? item.modifiers
  : Array.isArray(item.selectedOptions)?item.selectedOptions:[];
 const options=new Map();
 for(const entry of legacy){
  const option=ticketOption(entry);
  if(option&&!options.has(optionKey(option.name)))options.set(optionKey(option.name),option);
 }
 const summaries=Array.isArray(item.optionSummary)?item.optionSummary.filter(label=>typeof label==='string'):[];
 const canonical=new Map();
 for(const label of summaries){
  const option=ticketOption(label);
  if(option)canonical.set(optionKey(option.name),option);
 }
 const exactCounts=new Map(options);
 const canonicalNameCounts=new Map();
 for(const key of canonical.keys()){
  const name=key.split(':').at(-1);
  canonicalNameCounts.set(name,(canonicalNameCounts.get(name)||0)+1);
 }
 const projectedSummaries=[];
 for(const [key,option] of canonical){
  const name=key.split(':').at(-1);
  const quantity=option.quantity??exactCounts.get(key)?.quantity??
   (canonicalNameCounts.get(name)===1?exactCounts.get(name)?.quantity:undefined);
  options.delete(key);
  options.delete(name);
  projectedSummaries.push({name:option.name,...(quantity!==undefined?{quantity}:{})});
 }
 return [...options.values(),...projectedSummaries];
}

function project(order){
 if(!statuses.includes(order.status)||order.merchantHandover?.state==='HANDED_TO_DRIVER')return null;
 const orderId=order.orderId||order.PK?.replace(/^ORDER#/,'');
 const counter=/^[0-9]{4,16}$/.test(typeof order.storeOrderNumber==='string'?order.storeOrderNumber:'')
  ? order.storeOrderNumber : null;
 return {orderId,orderNumber:counter||order.orderNumber||order.orderNumber_gsi||orderId,
  status:order.status,revision:Number.isSafeInteger(order.rev)?order.rev:null,createdAt:order.createdAt,updatedAt:order.updatedAt,
  confirmedAt:order.confirmedAt,
  inKitchenAt:order.inKitchenAt,
  readyAt:order.readyAt,
  estimatedPreparationTime:Number.isFinite(order.estimatedPreparationTime)&&order.estimatedPreparationTime>0
   ? order.estimatedPreparationTime : undefined,
  preparationNotes:order.notes||order.orderNotes||'',
  cancellationRequested:order.exceptionCancellation?.state==='REQUESTED',
  items:(Array.isArray(order.items)?order.items:[]).map(item=>({name:item.name||item.dishName||item.productName,quantity:item.quantity,
   ...(item.benefitKind === 'MERCHANT_GIFT' ? {benefitKind: item.benefitKind} : {}),
   notes:item.notes||item.specialInstructions||'',
   options:ticketOptions(item)}))};
}
// Branch projection discovers keys with strong reads. Canonical rows are read
// again, so delayed stream updates cannot resurrect cancelled/handover orders.
async function snapshot({db,authorize,token,table=kitchenTables().orders}){
 if(!table)unavailable();
 const access=await authorize(token,'read'),ids=new Set();
 const state=(await db.send(new GetCommand({TableName:kitchenTables().platform,Key:{pk:'KITCHEN_INDEX_STATE',sk:'CURRENT'},ConsistentRead:true}))).Item;
 if(state?.status!=='READY')unavailable();
 let cursor;do{
  const result=await db.send(new QueryCommand({TableName:kitchenTables().platform,KeyConditionExpression:'pk=:p AND begins_with(sk,:s)',ExpressionAttributeValues:{':p':'BRANCH#'+access.businessId,':s':'KITCHEN_ORDER#'},ConsistentRead:true,Limit:100,...(cursor?{ExclusiveStartKey:cursor}:{})}));
  for(const row of result.Items||[])if(typeof row.orderId==='string')ids.add('ORDER#'+row.orderId);
  if(ids.size>500)unavailable();cursor=result.LastEvaluatedKey;
 }while(cursor);
 const orders=[];
 // Bounded batches keep large kitchens from exhausting connections.
 const keys=[...ids];for(let start=0;start<keys.length;start+=20){
  const rows=await Promise.all(keys.slice(start,start+20).map(async PK=>(await db.send(new GetCommand({TableName:table,Key:{PK,SK:'META'},ConsistentRead:true}))).Item));
  for(const row of rows){if(!row||(row.storeId||row.businessId)!==access.businessId)continue;const safe=project(row);if(safe)orders.push(safe);}
 }
 // Revoke/owner changes during a slow snapshot must also prevent delivery.
 await authorize(token,'read');
 return {orders:orders.sort((a,b)=>String(a.createdAt).localeCompare(String(b.createdAt))),screen:access.screen,businessName:access.businessName,...(access.branchName?{branchName:access.branchName}:{})};
}
module.exports={snapshot,project};
