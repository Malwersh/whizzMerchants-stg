const test = require('node:test');
const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { gzipSync } = require('node:zlib');
const { canShowDriverPhoto, createDriverPhotoSigner } = require('../functions/shared/driver-order-photo');
const { restoreFinanceRolloutConfig } = require('../functions/shared/finance-rollout-config-208');
const { search } = require('../functions/auth/merchant_address_search');

test('an approved driver photo stays scoped to an active, non-deleted order and the driver object prefix', async () => {
  const driver = { approvedProfilePhotoUrl: 's3://test-bucket/drivers/another-driver/profile_selfie/photo.jpg' };
  assert.equal(canShowDriverPhoto({ status: 'assigned', driverId: 'driver-1' }), true);
  assert.equal(canShowDriverPhoto({ status: 'delivered', driverId: 'driver-1' }), false);
  assert.equal(canShowDriverPhoto({ status: 'assigned', driverId: 'driver-1', deletedAt: 'deleted' }), false);
  assert.equal(await createDriverPhotoSigner('test-bucket')('driver-1', driver), undefined);
});

test('the rollout bootstrap restores config only under the original canonical digest', () => {
  const decoded = '{"z":1,"a":2}';
  const encoded = 'GZIP208:' + gzipSync(decoded).toString('base64');
  const digest = createHash('sha256').update('{"a":2,"z":1}').digest('hex');
  const env = { FINANCE_ROLLOUT_CONFIG: encoded, FINANCE_ROLLOUT_SHA256: digest };
  assert.equal(restoreFinanceRolloutConfig(env), true);
  assert.equal(env.FINANCE_ROLLOUT_CONFIG, decoded);
  assert.throws(
    () => restoreFinanceRolloutConfig({ ...env, FINANCE_ROLLOUT_CONFIG: encoded, FINANCE_ROLLOUT_SHA256: 'invalid' }),
    /DIGEST_MISMATCH/
  );
});

test('address search keeps the deployed suggestion response, Iraq scope and input limits', async () => {
  const result = await search({ query: 'Najaf' }, async (method, path, query, body) => {
    assert.equal(method, 'POST');
    assert.equal(path, '/v2/suggest');
    assert.deepEqual(body.Filter, { IncludeCountries: ['IRQ'] });
    return { ResultItems: [
      { SuggestResultItemType: 'Place', Place: { PlaceId: 'id-1', Address: { Label: 'Najaf' } }, Title: 'Branch' },
      { SuggestResultItemType: 'Query', Title: 'Excluded' }
    ] };
  });
  assert.deepEqual(result, { suggestions: [{ placeId: 'id-1', title: 'Branch', subtitle: 'Najaf' }] });
  await assert.rejects(search({ query: 'ab' }), /INVALID_ADDRESS_SEARCH/);
  await assert.rejects(search({ placeId: 'id-1' }, async () => ({
    Position: [44, 32], Address: { Country: { Code3: 'USA' } }
  })), /PLACE_NOT_FOUND/);
});

test('the existing agreement proxy preserves funding-conflict responses and rejects a body-supplied financial session', async (t) => {
  const old = process.env.COMMERCIAL_ADMIN_ENABLED;
  process.env.COMMERCIAL_ADMIN_ENABLED = 'true';
  t.after(() => {
    if (old === undefined) delete process.env.COMMERCIAL_ADMIN_ENABLED;
    else process.env.COMMERCIAL_ADMIN_ENABLED = old;
  });
  const { route } = require('../functions/auth/commercial_agreements');
  const event = { httpMethod: 'POST', headers: { Authorization: 'Bearer synthetic-token' } };
  let sends = 0;
  const invoke = { async send(command) {
    sends++;
    const message = JSON.parse(Buffer.from(command.input.Payload).toString());
    assert.equal(message.action, 'commercial_owner');
    assert.equal(message.accessToken, 'synthetic-token');
    return { Payload: Buffer.from(JSON.stringify({ statusCode: 409, code: 'CAMPAIGN_PERIOD_CHANGED' })) };
  } };
  await assert.rejects(route(event, { financialAccess: {} }, invoke), /PAYOUT_FINANCIAL_INVALID_REQUEST/);
  assert.equal(sends, 0);
  await assert.rejects(route(event, {}, invoke), /FUNDING_TERMS_CHANGED/);
  assert.equal(sends, 1);
});
