const test = require('node:test');
const assert = require('node:assert');
const {
  validateOrder,
  formatOrder,
  isValidStatus,
  MAX_CUSTOMER_LENGTH,
  MAX_ITEM_LENGTH,
} = require('../src/utils');

test('validateOrder accepts a good order', () => {
  assert.strictEqual(validateOrder({ customer: 'Asha', item: 'Dosa' }).ok, true);
});

test('validateOrder rejects a missing customer', () => {
  assert.strictEqual(validateOrder({ item: 'Dosa' }).ok, false);
});

test('validateOrder rejects an empty item', () => {
  assert.strictEqual(validateOrder({ customer: 'Asha', item: '  ' }).ok, false);
});

test('validateOrder rejects non-string fields', () => {
  assert.strictEqual(validateOrder({ customer: { evil: true }, item: 'Dosa' }).ok, false);
  assert.strictEqual(validateOrder({ customer: 'Asha', item: 42 }).ok, false);
});

test('validateOrder rejects non-object bodies', () => {
  assert.strictEqual(validateOrder(null).ok, false);
  assert.strictEqual(validateOrder([]).ok, false);
  assert.strictEqual(validateOrder('order').ok, false);
});

test('validateOrder rejects overlong fields', () => {
  const longCustomer = 'a'.repeat(MAX_CUSTOMER_LENGTH + 1);
  const longItem = 'a'.repeat(MAX_ITEM_LENGTH + 1);
  assert.strictEqual(validateOrder({ customer: longCustomer, item: 'Dosa' }).ok, false);
  assert.strictEqual(validateOrder({ customer: 'Asha', item: longItem }).ok, false);
});

test('isValidStatus only allows known statuses', () => {
  assert.strictEqual(isValidStatus('placed'), true);
  assert.strictEqual(isValidStatus('delivered'), true);
  assert.strictEqual(isValidStatus("placed' OR '1'='1"), false);
  assert.strictEqual(isValidStatus('lost'), false);
  assert.strictEqual(isValidStatus(undefined), false);
});

test('formatOrder adds eta text', () => {
  assert.strictEqual(formatOrder({ id: 1, eta_minutes: 12 }).eta_text, '12 min');
  assert.strictEqual(formatOrder({ id: 2, eta_minutes: null }).eta_text, 'calculating...');
});
