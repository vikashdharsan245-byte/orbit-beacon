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

const fs = require('fs');
const HEARTBEAT_FILE = process.env.HEARTBEAT_FILE || '/tmp/worker-heartbeat';
const HEARTBEAT_INTERVAL_MS = parseInt(process.env.HEARTBEAT_INTERVAL_MS || '5000', 10);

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

async function retryOrDeadLetter(raw, evt, error) {
  const safeEvent = evt && typeof evt === 'object' ? evt : { raw };
  const attempts = (safeEvent.attempts || 0) + 1;

  if (attempts >= config.maxAttempts) {
    await redis.lPush(
      DEAD_LETTER,
      JSON.stringify({ ...safeEvent, attempts, error: error.message })
    );
    await redis.lRem(PROCESSING, 1, raw);
    console.log('moved event to dead letter queue after', attempts, 'attempts');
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
  }, delay);
}

async function main() {
  await redis.connect();
  await recoverInFlight();
  writeHeartbeat();
  setInterval(writeHeartbeat, HEARTBEAT_INTERVAL_MS).unref();
  console.log('worker started');
  while (true) {
    writeHeartbeat();
    let raw = null;
    try {
      raw = await redis.blMove(QUEUE, PROCESSING, 'RIGHT', 'LEFT', 5);
    } catch (e) {
      console.log('failed to read from queue:', e.message);
      await sleep(config.baseBackoffMs);
      continue;
    }
    if (!raw) continue;

    const evt = parseEvent(raw);
    try {
      await handle(evt);
      await redis.lRem(PROCESSING, 1, raw);
    } catch (e) {
      console.log('failed to process event:', e.message);
      await retryOrDeadLetter(raw, evt, e);
    }
  }
}

main().catch((e) => {
  console.error('worker crashed:', e.message);
  process.exit(1);
});
