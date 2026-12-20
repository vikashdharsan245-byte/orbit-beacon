const fs = require('fs');
const { createClient } = require('redis');
const { Pool } = require('pg');
const { nextStatus, estimateEta } = require('./process');

function required(name) {
  const value = process.env[name];
  if (!value || value.trim() === '') {
    throw new Error('Missing required environment variable: ' + name);
  }
  return value;
}

const config = {
  db: {
    host: process.env.DB_HOST || 'localhost',
    port: parseInt(process.env.DB_PORT || '5432', 10),
    user: required('DB_USER'),
    password: required('DB_PASSWORD'),
    database: required('DB_NAME'),
  },
  redisUrl: process.env.REDIS_URL || 'redis://localhost:6379',
  maxAttempts: parseInt(process.env.WORKER_MAX_ATTEMPTS || '5', 10),
  baseBackoffMs: parseInt(process.env.WORKER_BASE_BACKOFF_MS || '1000', 10),
};

const QUEUE = 'order_events';
const PROCESSING = 'order_events_processing';
const DEAD_LETTER = 'order_events_dead';

const pool = new Pool(config.db);

const redis = createClient({ url: config.redisUrl });
redis.on('error', (e) => console.log('redis error', e.message));

const HEARTBEAT_FILE = process.env.HEARTBEAT_FILE || '/tmp/worker-heartbeat';
const DB_CHECK_INTERVAL_MS = parseInt(process.env.DB_CHECK_INTERVAL_MS || '15000', 10);

let shuttingDown = false;
let lastDbCheckAt = 0;
let lastDbHealthy = false;

function writeHeartbeat() {
  try {
    fs.writeFileSync(HEARTBEAT_FILE, String(Date.now()));
  } catch (e) {
    console.log('failed to write heartbeat:', e.message);
  }
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function checkPostgresHealth(force = false) {
  const now = Date.now();
  if (!force && lastDbHealthy && now - lastDbCheckAt < DB_CHECK_INTERVAL_MS) {
    return true;
  }
  try {
    await pool.query('SELECT 1');
    lastDbHealthy = true;
    lastDbCheckAt = now;
    return true;
  } catch (e) {
    lastDbHealthy = false;
    lastDbCheckAt = now;
    console.log('postgres health check failed:', e.message);
    return false;
  }
}

async function recoverInFlight() {
  let moved = 0;
  try {
    while (true) {
      const item = await redis.lMove(PROCESSING, QUEUE, 'LEFT', 'RIGHT');
      if (!item) break;
      moved += 1;
    }
  } catch (e) {
    console.log('failed to recover in-flight events:', e.message);
  }
  if (moved > 0) {
    console.log('recovered', moved, 'in-flight event(s)');
  }
}

async function handle(evt) {
  if (!evt || typeof evt !== 'object' || !evt.id) {
    throw new Error('invalid event payload');
  }
  const eta = estimateEta(evt.distanceKm || 2);
  await pool.query('UPDATE orders SET status = $1, eta_minutes = $2 WHERE id = $3', [
    nextStatus('placed'),
    eta,
    evt.id,
  ]);
  console.log('handled order', evt.id);
}

function parseEvent(raw) {
  try {
    return JSON.parse(raw);
  } catch (e) {
    return null;
  }
}

async function moveToDeadLetter(raw, safeEvent, attempts, reason) {
  await redis.lPush(
    DEAD_LETTER,
    JSON.stringify({ ...safeEvent, attempts, error: reason })
  );
  await redis.lRem(PROCESSING, 1, raw);
}

async function retryOrDeadLetter(raw, evt, error) {
  const safeEvent = evt && typeof evt === 'object' ? evt : { raw };
  const attempts = (safeEvent.attempts || 0) + 1;

  if (!evt || attempts >= config.maxAttempts) {
    await moveToDeadLetter(raw, safeEvent, attempts, error.message);
    console.log('moved event to dead letter queue after', attempts, 'attempt(s)');
    return;
  }

  const delay = config.baseBackoffMs * 2 ** (attempts - 1);
  setTimeout(async () => {
    try {
      await redis.lPush(QUEUE, JSON.stringify({ ...safeEvent, attempts }));
      await redis.lRem(PROCESSING, 1, raw);
    } catch (e) {
      console.log('failed to requeue event:', e.message);
    }
  }, delay).unref();
}

async function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  console.log('worker shutting down on', signal);
  try {
    await redis.quit();
  } catch (_) {}
  try {
    await pool.end();
  } catch (_) {}
  process.exit(0);
}

async function main() {
  await redis.connect();
  await checkPostgresHealth(true);
  await recoverInFlight();
  if (lastDbHealthy) {
    writeHeartbeat();
  }

  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  console.log('worker started');
  while (!shuttingDown) {
    let raw = null;
    try {
      raw = await redis.blMove(QUEUE, PROCESSING, 'RIGHT', 'LEFT', 5);
    } catch (e) {
      console.log('failed to read from queue:', e.message);
      await sleep(config.baseBackoffMs);
      continue;
    }

    const dbOk = await checkPostgresHealth(false);
    if (dbOk) {
      // Only update heartbeat when Redis blMove succeeded and Postgres is reachable
      writeHeartbeat();
    }

    if (!raw) continue;

    const evt = parseEvent(raw);
    if (!evt) {
      await retryOrDeadLetter(raw, null, new Error('malformed JSON event'));
      continue;
    }

    try {
      await handle(evt);
      lastDbHealthy = true;
      lastDbCheckAt = Date.now();
      await redis.lRem(PROCESSING, 1, raw);
      writeHeartbeat();
    } catch (e) {
      lastDbHealthy = false;
      console.log('failed to process event:', e.message);
      await retryOrDeadLetter(raw, evt, e);
    }
  }
}

main().catch((e) => {
  console.error('worker crashed:', e.message);
  process.exit(1);
});
