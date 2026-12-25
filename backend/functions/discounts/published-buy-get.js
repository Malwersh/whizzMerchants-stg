'use strict';

const {planBuyGet}=require('../shared/buy-get-benefit');

async function validatePublishedBuyGet(db,businessId,terms,budgetIqd){
 const {lines,conditions}=await require('../shared/branch-product-pricing')
  .createStagingOrderGoodsPricing({db})
  .price({branchId:businessId,items:[{productId:terms.productId,quantity:3}]});
 if(!conditions.some(op=>op.ConditionCheck?.Key?.sk==='MENU_VERSION#ACTIVE'))
  throw Object.assign(Error('GOODS_PRICING_UNAVAILABLE'),{status:409});
 const eligible=lines.filter(line=>line.productId===terms.productId&&
  (line.lineId??line.productId)===terms.lineId&&!line.optionPrices?.some(option=>option.unitChargeMinor>0));
 const plan=planBuyGet(eligible.map(line=>({lineId:terms.lineId,quantity:line.quantity,price:line.unitPrice.minorAmount})),terms);
 if(!plan.groups)throw Object.assign(Error('INVALID_BUY_GET_TERMS'),{status:409});
 if(plan.amount/1000>budgetIqd)throw Object.assign(Error('INVALID_GOODS_CAMPAIGN_BUDGET'),{status:400});
 return conditions;
}

module.exports={validatePublishedBuyGet};
