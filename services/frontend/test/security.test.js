const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const { resolveSafePath } = require('../safe-path');

const root = path.join(__dirname, '..', 'src');

test('resolves the index page', () => {
  assert.strictEqual(resolveSafePath(root, '/'), path.join(root, 'index.html'));
});

test('resolves a file inside the document root', () => {
  assert.strictEqual(resolveSafePath(root, '/app.js'), path.join(root, 'app.js'));
});

test('blocks parent directory traversal', () => {
  assert.strictEqual(resolveSafePath(root, '/../../etc/passwd'), null);
});

test('blocks encoded parent directory traversal', () => {
  assert.strictEqual(resolveSafePath(root, '/%2e%2e/%2e%2e/etc/passwd'), null);
});

test('blocks null byte paths', () => {
  assert.strictEqual(resolveSafePath(root, '/app.js%00.png'), null);
});

test('blocks malformed percent encoding', () => {
  assert.strictEqual(resolveSafePath(root, '/%zz'), null);
});

test('frontend rendering does not use innerHTML', () => {
  const source = fs.readFileSync(path.join(root, 'app.js'), 'utf8');
  assert.strictEqual(source.includes('innerHTML'), false);
});
