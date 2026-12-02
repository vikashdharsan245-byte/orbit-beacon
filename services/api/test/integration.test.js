const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');
const { spawn } = require('node:child_process');

const runIntegration = process.env.RUN_INTEGRATION === '1';
const port = process.env.INTEGRATION_PORT || '3999';
const baseUrl = 'http://127.0.0.1:' + port;

function startProcess(script, readyText) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [script], {
      env: { ...process.env, PORT: port },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    let output = '';
    const timer = setTimeout(() => {
      child.kill();
      reject(new Error('process did not start: ' + output));
    }, 15000);

    const onData = (chunk) => {
      output += chunk.toString();
      if (output.includes(readyText)) {
        clearTimeout(timer);
        resolve(child);
      }
    };
    child.stdout.on('data', onData);
    child.stderr.on('data', onData);
    child.on('exit', (code) => {
      if (!output.includes(readyText)) {
        clearTimeout(timer);
        reject(new Error('process exited (' + code + '): ' + output));
      }
    });
  });
}

async function waitFor(fn, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  let lastError;
  while (Date.now() < deadline) {
    try {
      const value = await fn();
      if (value) return value;
    } catch (e) {
      lastError = e;
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  throw lastError || new Error('timed out waiting for condition');
}

test(
  'API, database, redis and worker work together',
  { skip: !runIntegration && 'set RUN_INTEGRATION=1 with DB and Redis available' },
  async () => {
    const api = await startProcess(path.join(__dirname, '..', 'src', 'index.js'), 'Beacon API listening');
    const worker = await startProcess(
      path.join(__dirname, '..', '..', 'worker', 'src', 'index.js'),
      'worker started'
    );
    try {
      const health = await fetch(baseUrl + '/health');
      assert.strictEqual(health.status, 200);

      const created = await fetch(baseUrl + '/api/orders', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ customer: 'Integration Test', item: 'Dosa' }),
      });
      assert.strictEqual(created.status, 201);
      const order = await created.json();
      assert.ok(order.id);

      const processed = await waitFor(async () => {
        const res = await fetch(baseUrl + '/api/orders/' + order.id);
        if (!res.ok) return null;
        const body = await res.json();
        return body.status === 'preparing' ? body : null;
      }, 15000);
      assert.ok(processed.eta_minutes != null);

      const injection = await fetch(
        baseUrl + '/api/orders?status=' + encodeURIComponent("placed' OR '1'='1")
      );
      assert.strictEqual(injection.status, 400);
    } finally {
      api.kill();
      worker.kill();
    }
  }
);
