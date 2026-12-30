'use strict';

const lookbackMs = 14 * 86400000;
const maxEntries = 1000;

function firstAvailabilityIndex(previous, products, publishedAt) {
 const now = Date.parse(publishedAt);
 // Existing menus can have items exposed from before this index was introduced.
 // Start tracking only after a successful immutable menu publication.
 const previousIndex = previous?.recommendationAvailability;
 const trackedSince = previousIndex?.trackedSince || publishedAt;
 const trackingStarted = Date.parse(trackedSince);
 const entries = new Map(Object.entries(previousIndex?.firstByProduct || {}).filter(([, at]) =>
  Date.parse(at) <= now && now - Date.parse(at) <= lookbackMs));
 for (const product of products) {
  if (entries.size >= maxEntries) break;
  const {productId, createdAt, isAvailable, stock} = product;
  if (typeof productId !== 'string' || !/^[-a-z0-9_]{1,128}$/i.test(productId) ||
      entries.has(productId) || isAvailable !== true ||
      (stock !== undefined && (!Number.isSafeInteger(stock) || stock <= 0))) continue;

  const created = Date.parse(createdAt);
  if (!(created > trackingStarted && created <= now && now - created <= lookbackMs)) continue;
  if (Array.isArray(product.optionGroups) && product.optionGroups.some(group =>
   group?.required === true && (!Array.isArray(group.options) || !group.options.some(option => option?.isAvailable === true)))) continue;
  entries.set(productId, publishedAt);
 }
 return {trackedSince, firstByProduct: Object.fromEntries(entries)};
}

module.exports = {firstAvailabilityIndex};
