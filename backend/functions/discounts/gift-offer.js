'use strict';

const {readBranchOptionSelection} = require('../shared/branch-product-options');

function giftTerms(terms) {
    const hasOptions = !!terms && Object.hasOwn(terms, 'selectedOptions');
    const expectedKeys = hasOptions
        ? 'minimumPaidIqd,productId,selectedOptions,version'
        : 'minimumPaidIqd,productId,version';
    if (!terms || Array.isArray(terms) || Object.keys(terms).sort().join(',') !== expectedKeys ||
        terms.version !== 1 || typeof terms.productId !== 'string' ||
        !/^[-\w]{1,150}$/.test(terms.productId) ||
        !Number.isSafeInteger(terms.minimumPaidIqd) || terms.minimumPaidIqd < 1 || terms.minimumPaidIqd > 1_000_000_000) {
        throw Object.assign(Error('INVALID_GIFT_TERMS'), {status: 400});
    }
    let selectedOptions;
    if (hasOptions) {
        try {
            selectedOptions = readBranchOptionSelection(terms.selectedOptions);
        } catch {
            throw Object.assign(Error('INVALID_GIFT_TERMS'), {status: 400});
        }
    }
    return {version: 1, productId: terms.productId, minimumPaidIqd: terms.minimumPaidIqd,
        ...(selectedOptions ? {selectedOptions} : {})};
}

async function validatePublishedGift(db, businessId, terms, budgetIqd) {
    const {GetCommand} = require('@aws-sdk/lib-dynamodb');
    const pricing = require('../shared/branch-product-pricing').createStagingOrderGoodsPricing({db});
    const {conditions, goodsGross} = await pricing.price({
        branchId: businessId,
        items: [{productId: terms.productId, quantity: 1,
            ...(terms.selectedOptions ? {selectedOptions: terms.selectedOptions} : {})}],
    }).catch(error => {
        if (error.code === 'GOODS_UNAVAILABLE') {
            throw Object.assign(Error('GIFT_PRODUCT_UNAVAILABLE'), {status: 409});
        }
        if (error.code === 'INVALID_GOODS_SELECTION' || error.code === 'GOODS_PRICING_UNSUPPORTED') {
            throw Object.assign(Error('INVALID_GIFT_TERMS'), {status: 409});
        }
        throw error;
    });
    const productCheck = conditions.find(operation =>
        operation.ConditionCheck?.Key?.productId === terms.productId)?.ConditionCheck;
    if (!productCheck || !conditions.some(operation => operation.ConditionCheck?.Key?.sk === 'MENU_VERSION#ACTIVE')) {
        throw Object.assign(Error('GIFT_PUBLISHED_MENU_REQUIRED'), {status: 409});
    }
    if (goodsGross.minorAmount > budgetIqd * 1000) {
        throw Object.assign(Error('INVALID_GOODS_CAMPAIGN_BUDGET'), {status: 400});
    }
    const {Item: product} = await db.send(new GetCommand({
        TableName: productCheck.TableName, Key: productCheck.Key, ConsistentRead: true,
    }));
    const stock = product?.stock;
    if (product?.businessId !== businessId || product?.isAvailable !== true ||
        (stock !== undefined && (!Number.isSafeInteger(stock) || stock < 1 || stock > 1_000_000))) {
        throw Object.assign(Error('GIFT_STOCK_UNAVAILABLE'), {status: 409});
    }

    productCheck.ConditionExpression += stock === undefined
        ? ' AND attribute_not_exists(#giftStock)' : ' AND #giftStock = :giftStock';
    productCheck.ExpressionAttributeNames = {...productCheck.ExpressionAttributeNames, '#giftStock': 'stock'};
    if (stock !== undefined) productCheck.ExpressionAttributeValues = {...productCheck.ExpressionAttributeValues, ':giftStock': stock};
    return conditions;
}

module.exports = {giftTerms, validatePublishedGift};
