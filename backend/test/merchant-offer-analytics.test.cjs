'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const {offerAnalyticsDay, readMerchantOfferAnalytics} = require('../functions/orders/merchant-analytics.cjs');

const period = {from: '2026-01-01T00:00:00.000Z', to: '2026-02-01T00:00:00.000Z'};
const money = minorAmount => ({currency: 'IQD', scale: 1000, moneySchemaVersion: 1, minorAmount});

function row(id, changes = {}) {
    return {
        PK: 'ORDER#' + id, SK: 'META', orderId: id, storeId: 'branch',
        createdAt: period.from, status: 'delivered',
        offerSnapshot: {discountId: 'offer', source: 'MERCHANT', amount: 3000000},
        commercialPricing: {calculation: {
            branchId: 'branch',
            goodsDiscounts: [{
                id: 'offer', target: 'GOODS', amount: money(3000000),
                merchantShare: money(1800000), platformShare: money(1200000),
            }],
            allocationInput: {goodsGross: money(20000000)},
            commission: {amount: money(1820000)},
        }},
        ...changes,
    };
}

test('counts a branch order once across indexes and sums only verified historic goods shares', async () => {
    const rows = [
        row('matched'), row('legacy', {commercialPricing: undefined}),
        row('returned', {status: 'returned'}),
        row('completed-return', {status: 'returned', deliveredAt: '2026-01-02T01:00:00.000Z'}),
        row('open', {status: 'preparing', createdAt: '2026-01-01T22:00:00.000Z'}),
        row('canceled', {status: 'canceled_by_store'}),
        row('not-attributed', {offerSnapshot: undefined}),
        row('foreign', {businessId: 'other'}), row('deleted', {isDeleted: true}),
        row('exclusive-end', {createdAt: period.to}),
    ];
    let reads = 0;
    const result = await readMerchantOfferAnalytics({
        period, ordersTable: 'orders', businessId: 'branch', offerId: 'offer',
        query: async () => ({Items: rows.map(({PK, SK}) => ({PK, SK}))}),
        get: async ({Key}) => {
            reads++;
            return {Item: rows.find(item => item.PK === Key.PK)};
        },
    });
    assert.equal(reads, rows.length);
    const {readAt, ...analytics} = result;
    assert.ok(Number.isFinite(Date.parse(readAt)));
    assert.deepEqual(analytics, {
        completed: 3, attributed: 2, returned: 2, canceled: 1, open: 1,
        daily: [
            {day: '2026-01-01', completed: 3, returned: 2, canceled: 1, open: 0},
            {day: '2026-01-02', completed: 0, returned: 0, canceled: 0, open: 1},
        ],
        totals: {goodsGrossMinor: 40000000, customerGoodsMinor: 34000000,
            merchantShareMinor: 3600000, platformShareMinor: 2400000,
            merchantBeforeCommissionMinor: 36400000, merchantAfterCommissionMinor: 32760000},
    });
});

test('missing monetary snapshots stay unavailable and read failures never become zero results', async () => {
    const item = row('legacy', {commercialPricing: undefined});
    const args = {
        period, ordersTable: 'orders', businessId: 'branch', offerId: 'offer',
        query: async () => ({Items: [item]}),
    };
    const result = await readMerchantOfferAnalytics({...args, get: async () => ({Item: item})});
    assert.equal(result.completed, 1);
    assert.equal(result.totals, null);
    await assert.rejects(readMerchantOfferAnalytics({...args, get: async () => {
        throw Error('read failed');
    }}), /read failed/);
});

test('aggregates over 100 orders across pages and overlapping branch indexes', async () => {
    const rows = Array.from({ length: 135 }, (_, index) => row('page-order-' + index));
    const lookup = new Map(rows.map(item => [item.PK, item]));
    let requests = 0;
    const result = await readMerchantOfferAnalytics({
        period, ordersTable: 'orders', businessId: 'branch', offerId: 'offer',
        query: async ({ExclusiveStartKey}) => {
            requests++;
            const offset = ExclusiveStartKey?.offset ?? 0;
            const next = offset + 60;
            return {
                Items: rows.slice(offset, next).map(({PK, SK}) => ({PK, SK})),
                LastEvaluatedKey: next < rows.length ? {offset: next} : undefined,
            };
        },
        get: async ({Key}) => ({Item: lookup.get(Key.PK)}),
    });
    assert.equal(requests, 6);
    assert.equal(result.completed, 135);
    assert.equal(result.attributed, 135);
    assert.equal(result.totals.merchantShareMinor, 135 * 1800000);
    assert.equal(result.daily[0].completed, 135);
});

test('drilldown stays within the selected Baghdad day, branch and offer without contact data', async () => {
    const day = '2026-01-02';
    const range = offerAnalyticsDay(day, period);
    assert.deepEqual(range, {from: '2026-01-01T21:00:00.000Z', to: '2026-01-02T21:00:00.000Z'});
    assert.equal(offerAnalyticsDay('2026-01-32', period), null);
    assert.equal(offerAnalyticsDay('2026-01-31', {from: period.from, to: '2026-01-30T21:00:00.000Z'}), null);
    const rows = [
        row('open', {createdAt: range.from, status: 'pending', customerPhone: 'private'}),
        row('completed', {createdAt: '2026-01-02T00:00:00.000Z', storeOrderNumber: '0042'}),
        row('outside-day', {createdAt: range.to}),
        row('another-branch', {createdAt: range.from, storeId: 'other'}),
        row('another-offer', {createdAt: range.from, offerSnapshot: {source: 'MERCHANT', discountId: 'other'}}),
    ];
    const result = await readMerchantOfferAnalytics({
        period: range, ordersTable: 'orders', businessId: 'branch', offerId: 'offer', includeOrders: true,
        query: async ({ExpressionAttributeValues}) => {
            assert.equal(ExpressionAttributeValues[':business'], 'branch');
            return {Items: rows.map(({PK, SK}) => ({PK, SK}))};
        },
        get: async ({Key}) => ({Item: rows.find(item => item.PK === Key.PK)}),
    });
    assert.deepEqual(result.orders.map(order => order.orderId), ['completed', 'open']);
    assert.equal(result.orders[0].storeOrderNumber, '0042');
    assert.equal(result.orders[0].amounts.platformShareMinor, 1200000);
    assert.deepEqual(result.orders[1], {
        orderId: 'open', orderNumber: 'open', storeOrderNumber: null,
        createdAt: range.from, group: 'open', amounts: null,
    });
});
