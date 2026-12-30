const test = require('node:test');
const assert = require('node:assert/strict');
const {firstAvailabilityIndex} = require('../functions/products/menu-first-availability');

const trackedSince = '2026-12-01T12:00:00Z';
const previous = firstByProduct => ({recommendationAvailability:{trackedSince,firstByProduct}});
const dish = (productId, createdAt, changes = {}) => ({productId, createdAt, isAvailable:true, ...changes});

test('legacy catalog and first publication establish coverage without relabeling items', () => {
 const products = [dish('old','2026-11-28T00:00:00Z'), dish('draft','2026-12-01T11:59:00Z')];
 assert.deepEqual(firstAvailabilityIndex(null, products, trackedSince), {trackedSince,firstByProduct:{}});
});

test('only new positively available products receive a date; edits and temporary hiding retain it', () => {
 const at = '2026-12-05T10:00:00Z';
 const initial = firstAvailabilityIndex(previous({}), [
  dish('old','2026-12-01T10:00:00Z'),
  dish('new','2026-12-02T10:00:00Z'),
  dish('zero','2026-12-02T10:00:00Z',{stock:0}),
  dish('hidden','2026-12-02T10:00:00Z',{isAvailable:false}),
  dish('options','2026-12-02T10:00:00Z',{optionGroups:[{required:true,options:[{isAvailable:false}]}]}),
 ], at);
 assert.deepEqual(initial.firstByProduct,{new:at});
 const amended = firstAvailabilityIndex(previous(initial.firstByProduct), [
  dish('new','2026-12-02T10:00:00Z',{updatedAt:'2026-12-06T00:00:00Z'}),
  dish('zero','2026-12-02T10:00:00Z',{stock:1}),
 ], '2026-12-06T00:00:00Z');
 assert.deepEqual(amended.firstByProduct,{new:at,zero:'2026-12-06T00:00:00Z'});
 const expired = firstAvailabilityIndex(previous(amended.firstByProduct), [
  dish('new','2026-12-02T10:00:00Z'),
 ], '2026-12-25T00:00:00Z');
 assert.deepEqual(expired.firstByProduct,{});
});
