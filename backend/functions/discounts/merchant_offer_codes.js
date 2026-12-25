'use strict';
const { GetCommand, ScanCommand } = require('@aws-sdk/lib-dynamodb');

function normalizePrivateOfferCode(input) {
    if (typeof input !== 'string' || input.length > 80) {
        throw Object.assign(Error('INVALID_MERCHANT_OFFER_CODE'), {status:400});
    }
    const code = input.trim().replace(/[٠-٩۰-۹]/g, digit => {
        const point = digit.charCodeAt(0);
        return String(point - (point >= 0x06f0 ? 0x06f0 : 0x0660));
    });
    if (!/^[a-zA-Z0-9_-]{1,40}$/.test(code)) throw Object.assign(Error('INVALID_MERCHANT_OFFER_CODE'), {status:400});
    return code.toUpperCase();
}

// The platform editors already claim codes in this table in their write transaction.
const codeRegistryTable = 'staging-PlatformStaff';
async function merchantCodeClaim(db, code, discountId) {
    let cursor;
    for (let page = 0; page < 100; page++) {
        const result = await db.send(new ScanCommand({
            TableName: 'WizzCentral_Platform_Discounts',
            ConsistentRead: true,
            Select: 'SPECIFIC_ATTRIBUTES',
            ProjectionExpression: '#code',
            ExpressionAttributeNames: {'#code':'code'},
            ExclusiveStartKey: cursor,
        }));
        if ((result.Items || []).some(row => {
            try { return normalizePrivateOfferCode(row.code) === code; }
            catch { return false; }
        })) throw Object.assign(Error('OFFER_CODE_IN_USE'), {status:409});
        cursor = result.LastEvaluatedKey;
        if (!cursor) {
            return {Update:{
                TableName:codeRegistryTable,
                Key:{pk:'OFFER_CODE#'+code,sk:'OWNER'},
                UpdateExpression:'SET offerId=:id',
                ConditionExpression:'attribute_not_exists(offerId) OR offerId=:id',
                ExpressionAttributeValues:{':id':'MERCHANT#'+discountId},
            }};
        }
    }
    throw Object.assign(Error('OFFER_CODES_UNAVAILABLE'), {status:503});
}

async function merchantCodeConflict(db, operation) {
    if (!operation) return false;
    const claim = operation.Update;
    const {Item} = await db.send(new GetCommand({
        TableName:claim.TableName, Key:claim.Key, ConsistentRead:true,
    }));
    return !!Item?.offerId && Item.offerId !== claim.ExpressionAttributeValues[':id'];
}

module.exports = { normalizePrivateOfferCode, merchantCodeClaim, merchantCodeConflict };
