'use strict';

async function regionTerms(db, data) {
    const keys = ['targetRegionIds', 'excludedRegionIds'];
    const supplied = keys.filter(key => data[key] !== undefined);
    if (!supplied.length) return {};
    const invalid = () => Object.assign(Error('INVALID_OFFER_REGIONS'), {status: 400});
    const result = {};
    for (const key of supplied) {
        const ids = data[key];
        if (!Array.isArray(ids) || ids.length > 30 ||
            ids.some(id => typeof id !== 'string' || !id.trim() || id.length > 150)) throw invalid();
        result[key] = [...new Set(ids)].sort();
    }
    if (Object.values(result).some(ids => ids.length)) {
        const {items} = await require('../auth/onboarding_regions').list(db);
        const active = new Set(items.filter(region => region.level > 0).map(region => region.id));
        if (Object.values(result).some(ids => ids.some(id => !active.has(id)))) throw invalid();
    }
    return result;
}
module.exports = {regionTerms};
