const test = require('node:test');
const assert = require('node:assert/strict');
const { createPairingSecretReader } = require('../functions/auth/merchant-pairing-secret');

const env = {
  AWS_LAMBDA_FUNCTION_NAME: 'order-receiver-regional-staging-unified-auth-v4-sam',
  AWS_REGION: 'us-east-1',
};
const key = Buffer.alloc(32, 7).toString('base64url');

test('Staging reads the dedicated secret once for simultaneous requests and caches it briefly', async () => {
  let reads = 0;
  let time = 0;
  const pairingKey = createPairingSecretReader({ env, now: () => time, read: async name => {
    assert.equal(name, '/whizz/staging/merchant-device-activation-key');
    reads++;
    return key;
  } });
  assert.deepEqual(await Promise.all([pairingKey(), pairingKey()]), [key, key]);
  assert.equal(reads, 1);
  time = 60_001;
  assert.equal(await pairingKey(), key);
  assert.equal(reads, 2);
});

test('unavailable or malformed secret fails closed and does not cache a failed read', async () => {
  let reads = 0;
  const pairingKey = createPairingSecretReader({ env, read: async () => ++reads === 1 ? 'invalid' : key });
  await assert.rejects(pairingKey(), { message: 'DEVICE_ACTIVATION_UNAVAILABLE', status: 503 });
  assert.equal(await pairingKey(), key);
});

test('other functions keep their configured keys and never read the Staging secret', async () => {
  const other = { ...env, AWS_LAMBDA_FUNCTION_NAME: 'merchant-production' };
  const pairingKey = createPairingSecretReader({ env: other, read: () => assert.fail('unexpected secret access') });
  assert.equal(await pairingKey(), undefined);
  assert.equal(await pairingKey({ ...other, MERCHANT_DEVICE_ACTIVATION_KEY: key }), key);
});
