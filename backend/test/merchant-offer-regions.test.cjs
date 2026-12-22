'use strict';

const assert = require('node:assert/strict');
const {test} = require('node:test');
const {regionTerms} = require('../functions/discounts/merchant_offer_regions');

const regions = [
    {regionId:'country', level:0, name:'Country', is_active:true},
    {regionId:'city', level:1, name:'City', parent_id:'country', is_active:true},
    {regionId:'closed', level:2, name:'Closed', parent_id:'city', is_active:false},
    {regionId:'district', level:2, name:'District', parent_id:'city', is_active:true},
];
const db = {
    async send({input}) {
        return {Items: input.TableName.endsWith('Derived_staging')
            ? regions.map(row => ({regionId:row.regionId, effective_is_active:row.is_active}))
            : regions};
    },
};

test('offer geography validates and normalizes active catalog regions', async () => {
    assert.deepEqual(await regionTerms(db, {
        targetRegionIds:['city','city'], excludedRegionIds:['district'],
    }), {targetRegionIds:['city'], excludedRegionIds:['district']});
    await assert.rejects(regionTerms(db, {excludedRegionIds:['closed']}), /INVALID_OFFER_REGIONS/);
    await assert.rejects(regionTerms(db, {targetRegionIds:['country']}), /INVALID_OFFER_REGIONS/);
    assert.deepEqual(await regionTerms(db, {}), {});
});
