const test = require('node:test');
const assert = require('node:assert/strict');
const { operation } = require('../functions/shared/merchant-administration');

const product = (method, body, query = {}) => operation('menu', {
  path: method === 'POST' ? '/products' : '/products/p1',
  httpMethod: method, queryStringParameters: query,
}, body);

test('personal price edits require only price grant and mixed edits require all grants', () => {
  assert.deepEqual(product('PUT', { price: 1500, requestId: 'retry' }), ['menu.price.write']);
  assert.deepEqual(product('PUT', { price: 1500, name: 'changed' }), ['menu.price.write', 'menu.edit']);
  assert.deepEqual(product('PUT', { price: 1500, imageUrl: 'image' }), ['menu.price.write', 'menu.images.write']);
  assert.deepEqual(product('DELETE', {}), ['menu.delete']);
  assert.deepEqual(product('POST', {}, { upload: 'product-image' }), ['menu.images.write']);
  for (const field of ['ownerId', 'imageUrls', 'stock', 'isAvailable']) {
    assert.throws(() => product('PUT', { price: 1500, [field]: 1 }), { status: 403 });
  }
});

test('administrative order monitoring binds branch and allows only GET', () => {
  const request = {
    path: '/merchant/orders/a',
    httpMethod: 'GET',
    pathParameters: { businessId: 'a' },
    queryStringParameters: { businessId: 'a' },
  };
  assert.deepEqual(operation('orders', request, {}), ['orders.read']);
  assert.deepEqual(operation('orders', {
    ...request, queryStringParameters: { businessId: 'a', view: 'analytics' },
  }, {}), ['reports.sales.read']);
  assert.throws(() => operation('orders', { ...request, httpMethod: 'PUT' }, {}), { status: 403 });
  assert.throws(() => operation('orders', {
    ...request, pathParameters: { businessId: 'b' },
  }, {}), { status: 403 });
});

test('personal administration rejects pending and revoked memberships even with saved grants', async () => {
  const { membership } = require('../functions/shared/merchant-administration');
  for (const status of ['PENDING', 'REVOKED']) {
    const db = {
      async send(command) {
        const { TableName, Key } = command.input;
        if (TableName === 'WhizzMerchants_Businesses') {
          return { Item: { businessId: 'a', ownerId: 'o', cognitoUserId: 'o', status: 'approved' } };
        }
        if (TableName === 'staging-MerchantPlatform') {
          assert.deepEqual(Key, { pk: 'BRANCH#a', sk: 'MEMBER#staff' });
          return { Item: { status, businessId: 'a', ownerId: 'o', subjectId: 'staff', version: 1 } };
        }
        assert.equal(TableName, 'staging-AccountDeletion');
        return {};
      },
    };
    await assert.rejects(membership(db, 'staff', 'a'), { status: 403 });
  }
});

test('delegated POS returns configuration without keys and requires the current manager grant', async () => {
  const { managerSettings } = require('../functions/auth/branch_devices');
  const access = {
    b: { posSettings: { enabled: true, systemType: 'custom', apiKey: 'server-secret' } },
    m: { grant: { roleId: 'BRANCH_MANAGER' } },
    authorization: { permissions: ['branch.status.write'] },
    common: [],
  };
  const db = { send: async () => ({}) };
  const input = { action: 'manager_pos_settings' };
  assert.deepEqual(await managerSettings(db, access, input), {
    enabled: true, systemType: 'custom', apiKeyConfigured: true,
  });
  await assert.rejects(managerSettings(db, { ...access, authorization: { permissions: [] } }, input));
  await assert.rejects(managerSettings(db, access, { ...input, apiKey: 'replacement' }));
});

test('KDS list is branch scoped, projects public fields and fences the result', async t => {
  const { managerSettings } = require('../functions/auth/branch_devices');
  const previous = process.env.KITCHEN_DISPLAY_ENABLED;
  process.env.KITCHEN_DISPLAY_ENABLED = 'true';
  t.after(() => {
    if (previous === undefined) delete process.env.KITCHEN_DISPLAY_ENABLED;
    else process.env.KITCHEN_DISPLAY_ENABLED = previous;
  });
  let transactions = 0, revoke = false;
  const input = { action: 'manager_kitchen_screens', operation: 'list' };
  const access = {
    b: { businessId: 'a', ownerId: 'owner' },
    s: { subjectId: 'staff' },
    m: { grant: { roleId: 'BRANCH_MANAGER' } },
    authorization: { permissions: ['branch.status.write'] },
    common: [],
  };
  const db = { send: async command => {
    if (command.input.TransactItems) {
      transactions++;
      if (revoke && transactions === 2) throw Object.assign(Error('revoked'), { name: 'TransactionCanceledException' });
      return {};
    }
    assert.equal(command.input.ExpressionAttributeValues[':pk'], 'BRANCH#a');
    return { Items: [{ screenId: 'screen', name: 'Kitchen', secretHash: 'secret', pairKey: 'private' }] };
  } };
  const result = await managerSettings(db, access, input);
  assert.equal(result.screens[0].screenId, 'screen');
  assert.equal(result.screens[0].secretHash, undefined);
  assert.equal(result.screens[0].pairKey, undefined);
  assert.equal(transactions, 2);
  await assert.rejects(managerSettings(db, access, {
    ...input, operation: 'revoke', screenId: 'screen', baseVersion: 1,
  }), { message: 'OWNER_REQUIRED', status: 403 });
  assert.equal(transactions, 2);
  transactions = 0;
  revoke = true;
  await assert.rejects(managerSettings(db, access, input), { status: 409 });
});
