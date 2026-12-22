'use strict';

const FAVORITES_INDEX = 'businessId-userId-index';
const excludedFromValue = new Set([
  'cancelled', 'canceled', 'canceled_by_user', 'canceled_by_store',
  'canceled_by_system', 'expired', 'rejected', 'returned',
]);

function parseAnalyticsPeriod(query) {
  const parse = value => {
    if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)) return NaN;
    const time = Date.parse(value);
    return Number.isFinite(time) && new Date(time).toISOString() === value ? time : NaN;
  };
  const { from, to } = query;
  const first = parse(from);
  const end = parse(to);
  if (!(first < end) || end - first > 366 * 24 * 60 * 60 * 1000) return null;
  return { from, to };
}

function offerAnalyticsDay(day, period) {
  if (typeof day !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(day)) return null;
  const midnight = Date.parse(day + 'T00:00:00.000Z');
  if (!Number.isFinite(midnight) || new Date(midnight).toISOString().slice(0, 10) !== day) return null;
  const baghdadMidnight = midnight - 3 * 60 * 60 * 1000;
  const from = new Date(baghdadMidnight).toISOString();
  const to = new Date(baghdadMidnight + 24 * 60 * 60 * 1000).toISOString();
  const range = {from: from > period.from ? from : period.from, to: to < period.to ? to : period.to};
  return range.from < range.to ? range : null;
}

function orderValueIqd(row) {
  const value = number => {
    if (typeof number !== 'number' && (typeof number !== 'string' || !number.trim())) return undefined;
    const parsed = Number(number);
    return Number.isFinite(parsed) && parsed >= 0 ? parsed : undefined;
  };
  const minor = value(row.pricing?.total);
  return value(row.totalAmount) ?? value(row.total) ??
    (minor === undefined ? value(row.amount) ?? 0 : minor / 1000);
}

function customerKey(value) {
  if (typeof value !== 'string') return '';
  const id = value.trim();
  return id.toLowerCase() === 'unknown' ? '' : id;
}

async function readPages(query, input, visit) {
  let cursor;
  do {
    const { Items, LastEvaluatedKey } = await query({ ...input, ExclusiveStartKey: cursor });
    for (const item of Items ?? []) visit(item);
    cursor = LastEvaluatedKey;
  } while (cursor);
}

async function readMerchantAnalytics({ query, ordersTable, favoritesTable, businessId, period, indexByStore = false }) {
  const partition = indexByStore ? 'storeId' : 'businessId';
  const customers = new Set();
  const favorites = new Set();
  let orderCount = 0;
  let orderValue = 0;
  await Promise.all([
    readPages(query, {
      TableName: ordersTable,
      IndexName: indexByStore ? 'GSI_StoreId' : 'GSI_BusinessId',
      KeyConditionExpression: partition + ' = :business AND createdAt BETWEEN :from AND :to',
      ProjectionExpression: 'PK, SK, orderId, businessId, storeId, createdAt, customerId, userId, #status, orderStatus, totalAmount, #total, pricing.#total, amount, isDeleted, deletedAt, deletionRequestId',
      ExpressionAttributeNames: { '#status': 'status', '#total': 'total' },
      ExpressionAttributeValues: { ':business': businessId, ':from': period.from, ':to': period.to },
    }, row => {
      if (row[partition] !== businessId ||
          (row.businessId && row.businessId !== businessId) ||
          (row.storeId && row.storeId !== businessId) ||
          row.SK !== 'META' || !row.orderId || row.PK !== 'ORDER#' + row.orderId ||
          row.createdAt < period.from || row.createdAt >= period.to ||
          row.isDeleted || row.deletedAt || row.deletionRequestId) return;
      orderCount++;
      const customer = customerKey(row.customerId) || customerKey(row.userId);
      if (customer) customers.add(customer);
      const status = String(row.status || row.orderStatus || '').trim().toLowerCase();
      if (!excludedFromValue.has(status)) orderValue += orderValueIqd(row);
    }),
    readPages(query, {
      TableName: favoritesTable,
      IndexName: FAVORITES_INDEX,
      KeyConditionExpression: 'businessId = :business',
      ProjectionExpression: 'businessId, userId',
      ExpressionAttributeValues: { ':business': businessId },
    }, row => {
      const customer = customerKey(row.userId);
      if (row.businessId === businessId && customer) favorites.add(customer);
    }),
  ]);
  return { orderCount, orderingCustomerCount: customers.size, orderValueIqd: orderValue, favoriteCustomerCount: favorites.size };
}

const openOfferOrderStatuses = new Set([
  'pending', 'confirmed', 'preparing', 'in_kitchen', 'ready', 'ready_for_pickup',
  'reassigning', 'assigned', 'heading_to_store', 'arrived_at_store', 'picked_up',
  'heading_to_customer', 'arrived_at_customer', 'on_the_way', 'returning', 'return_arrived',
]);

function moneyMinor(value) {
  if (value?.currency !== 'IQD' || value.scale !== 1000 || value.moneySchemaVersion !== 1 ||
      !Number.isSafeInteger(value.minorAmount) || value.minorAmount < 0) return null;
  return value.minorAmount;
}

function completedOfferAmounts(order, offerId) {
  const pricing = order.commercialPricing?.calculation;
  const goods = pricing?.goodsDiscounts;
  if (!pricing?.branchId || pricing.branchId !== (order.storeId || order.businessId)) return null;
  if (!Array.isArray(goods) || goods.length !== 1 || goods[0].id !== offerId ||
      goods[0].target !== 'GOODS') return null;
  const [gross, discount, merchant, platform, commission] = [
    pricing.allocationInput?.goodsGross, goods[0].amount, goods[0].merchantShare,
    goods[0].platformShare, pricing.commission?.amount,
  ].map(moneyMinor);
  if ([gross, discount, merchant, platform, commission].includes(null) ||
      discount !== order.offerSnapshot.amount || merchant + platform !== discount ||
      discount > gross || commission > gross - merchant) return null;
  return {
    goodsGrossMinor: gross, customerGoodsMinor: gross - discount,
    merchantShareMinor: merchant, platformShareMinor: platform,
    merchantBeforeCommissionMinor: gross - merchant,
    merchantAfterCommissionMinor: gross - merchant - commission,
  };
}

async function readMerchantOfferAnalytics({ query, get, ordersTable, businessId, period, offerId, includeOrders = false }) {
  const base = new Map();
  for (const [index, partition] of [['GSI_StoreId', 'storeId'], ['GSI_BusinessId', 'businessId']]) {
    let pages = 0;
    await readPages(async input => {
      if (++pages > 10) throw Error('OFFER_ANALYTICS_PERIOD_TOO_LARGE');
      return query({...input, Limit: 200});
    }, {
      TableName: ordersTable,
      IndexName: index,
      KeyConditionExpression: partition + ' = :business AND createdAt BETWEEN :from AND :to',
      ProjectionExpression: 'PK, SK',
      ExpressionAttributeValues: { ':business': businessId, ':from': period.from, ':to': period.to },
    }, row => {
      if (row.SK !== 'META' || !row.PK?.startsWith('ORDER#')) return;
      base.set(row.PK, {PK: row.PK, SK: row.SK});
      if (base.size > 1000) throw Error('OFFER_ANALYTICS_PERIOD_TOO_LARGE');
    });
  }
  const totals = {
    goodsGrossMinor: 0, customerGoodsMinor: 0, merchantShareMinor: 0, platformShareMinor: 0,
    merchantBeforeCommissionMinor: 0, merchantAfterCommissionMinor: 0,
  };
  const daily = new Map();
  const orderDetails = [];
  let completed = 0, attributed = 0, returned = 0, canceled = 0, open = 0;
  const keys = [...base.values()];
  for (let offset = 0; offset < keys.length; offset += 16) {
    const orders = await Promise.all(keys.slice(offset, offset + 16).map(async Key =>
      (await get({
        TableName: ordersTable, Key, ConsistentRead: true,
        ProjectionExpression: 'PK, SK, orderId, businessId, storeId, createdAt, deliveredAt, #status, orderStatus, offerSnapshot, commercialPricing.calculation, isDeleted, deletedAt, deletionRequestId' +
          (includeOrders ? ', orderNumber, storeOrderNumber' : ''),
        ExpressionAttributeNames: {'#status': 'status'},
      })).Item));
    for (const order of orders) {
      if (!order || (order.storeId || order.businessId) !== businessId ||
          (order.storeId && order.storeId !== businessId) ||
          (order.businessId && order.businessId !== businessId) ||
          order.PK !== 'ORDER#' + order.orderId || order.SK !== 'META' ||
          !order.createdAt || order.createdAt < period.from || order.createdAt >= period.to ||
          order.isDeleted || order.deletedAt || order.deletionRequestId ||
          order.offerSnapshot?.source !== 'MERCHANT' ||
          order.offerSnapshot?.discountId !== offerId) continue;
      const createdAt = Date.parse(order.createdAt);
      if (!Number.isFinite(createdAt)) continue;
      const day = new Date(createdAt + 3 * 60 * 60 * 1000).toISOString().slice(0, 10);
      const counts = daily.get(day) ?? { day, completed: 0, returned: 0, canceled: 0, open: 0 };
      const status = String(order.status || order.orderStatus || '').trim().toLowerCase();
      const deliveredAt = Date.parse(order.deliveredAt);
      const completedBeforeReturn = status === 'returned' && deliveredAt >= createdAt;
      if (status === 'returned') {
        returned++;
        counts.returned++;
      } else if (excludedFromValue.has(status)) {
        canceled++;
        counts.canceled++;
      } else if (openOfferOrderStatuses.has(status)) {
        open++;
        counts.open++;
      }
      const isCompleted = status === 'delivered' || status === 'completed' || completedBeforeReturn;
      const amounts = isCompleted ? completedOfferAmounts(order, offerId) : null;
      if (isCompleted) {
        completed++;
        counts.completed++;
        if (amounts) {
          attributed++;
          for (const key of Object.keys(totals)) {
            totals[key] += amounts[key];
            if (!Number.isSafeInteger(totals[key])) throw Error('OFFER_ANALYTICS_OVERFLOW');
          }
        }
      }
      daily.set(day, counts);
      if (includeOrders) {
        orderDetails.push({
          orderId: order.orderId, orderNumber: order.orderNumber ?? order.orderId,
          storeOrderNumber: order.storeOrderNumber ?? null, createdAt: order.createdAt,
          group: status === 'returned' ? 'returned' : isCompleted ? 'completed' :
            excludedFromValue.has(status) ? 'canceled' : openOfferOrderStatuses.has(status) ? 'open' : 'other',
          amounts,
        });
      }
    }
  }
  return {
    completed, attributed, returned, canceled, open,
    readAt: new Date().toISOString(),
    daily: [...daily.values()].sort((a, b) => a.day.localeCompare(b.day)),
    totals: attributed > 0 ? totals : null,
    ...(includeOrders ? {orders: orderDetails.sort((a, b) =>
      b.createdAt.localeCompare(a.createdAt) || a.orderId.localeCompare(b.orderId))} : {}),
  };
}

module.exports = { FAVORITES_INDEX, parseAnalyticsPeriod, offerAnalyticsDay, readMerchantAnalytics, readMerchantOfferAnalytics };
