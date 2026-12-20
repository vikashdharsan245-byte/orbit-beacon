const express = require('express');
const cors = require('cors');
const _ = require('lodash');

const config = require('./config');
const pool = require('./db');
const redis = require('./redis');
const { runMigrations } = require('./migrate');
const { validateOrder, formatOrder, isValidStatus } = require('./utils');

const app = express();
app.use(cors({ origin: config.allowedOrigins }));
app.use(express.json());

console.log('Starting Beacon API on port', config.port);

async function checkPostgres() {
  const timeoutMs = parseInt(process.env.HEALTHCHECK_TIMEOUT_MS || '2000', 10);
  let timer;
  try {
    await Promise.race([
      pool.query('SELECT 1'),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('postgres health check timeout')), timeoutMs);
      }),
    ]);
    return { ok: true };
  } catch (e) {
    console.error('health check: postgres unavailable:', e.message);
    return { ok: false };
  } finally {
    clearTimeout(timer);
  }
}

async function checkRedis() {
  const timeoutMs = parseInt(process.env.HEALTHCHECK_TIMEOUT_MS || '2000', 10);
  let timer;
  try {
    await Promise.race([
      redis.ping(),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('redis health check timeout')), timeoutMs);
      }),
    ]);
    return { ok: true };
  } catch (e) {
    console.error('health check: redis unavailable:', e.message);
    return { ok: false };
  } finally {
    clearTimeout(timer);
  }
}

async function healthHandler(req, res) {
  const [pg, rd] = await Promise.all([checkPostgres(), checkRedis()]);
  const postgres = pg.ok ? 'healthy' : 'unhealthy';
  const redisStatus = rd.ok ? 'healthy' : 'unhealthy';
  const healthy = pg.ok && rd.ok;
  res.status(healthy ? 200 : 503).json({
    status: healthy ? 'healthy' : 'unhealthy',
    postgres,
    redis: redisStatus,
  });
}

function versionHandler(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  res.json({
    commit_sha: process.env.COMMIT_SHA || 'unknown',
    build_time: process.env.BUILD_TIME || 'unknown',
    github_username: process.env.GITHUB_USERNAME || 'unknown',
  });
}

app.get('/health', healthHandler);
app.get('/api/health', healthHandler);
app.get('/version', versionHandler);
app.get('/api/version', versionHandler);

app.get('/api/orders', async (req, res) => {
  try {
    const params = [];
    let sql = 'SELECT * FROM orders';
    if (req.query.status !== undefined) {
      if (!isValidStatus(req.query.status)) {
        return res.status(400).json({ error: 'invalid status' });
      }
      sql += ' WHERE status = $1';
      params.push(req.query.status);
    }
    sql += ' ORDER BY id DESC LIMIT 100';
    const result = await pool.query(sql, params);
    res.json(result.rows.map(formatOrder));
  } catch (e) {
    console.error('failed to list orders:', e);
    res.status(500).json({ error: 'internal server error' });
  }
});

app.get('/api/orders/:id', async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id) || id <= 0) {
    return res.status(400).json({ error: 'invalid order id' });
  }
  try {
    const result = await pool.query('SELECT * FROM orders WHERE id = $1', [id]);
    if (result.rows.length === 0) {
      return res.status(404).json({ error: 'not found' });
    }
    res.json(formatOrder(result.rows[0]));
  } catch (e) {
    console.error('failed to fetch order:', e);
    res.status(500).json({ error: 'internal server error' });
  }
});

app.post('/api/orders', async (req, res) => {
  const check = validateOrder(req.body);
  if (!check.ok) {
    return res.status(400).json({ error: check.error });
  }
  try {
    const data = _.pick(req.body, ['customer', 'item']);
    const result = await pool.query(
      'INSERT INTO orders (customer, item) VALUES ($1, $2) RETURNING *',
      [data.customer, data.item]
    );
    const order = result.rows[0];
    await redis.lPush('order_events', JSON.stringify({ id: order.id, item: order.item, distanceKm: 2 }));
    res.status(201).json(formatOrder(order));
  } catch (e) {
    console.error('failed to create order:', e);
    res.status(500).json({ error: 'internal server error' });
  }
});

// Return generic errors for unhandled failures (for example invalid JSON bodies)
// so that internal messages and stack traces never reach clients.
app.use((err, req, res, next) => {
  console.error('unhandled request error:', err);
  if (res.headersSent) {
    return next(err);
  }
  const status = err.status >= 400 && err.status < 500 ? err.status : 500;
  res.status(status).json({ error: status === 500 ? 'internal server error' : 'invalid request' });
});

async function main() {
  await runMigrations();
  await redis.connect();
  app.listen(config.port, () => console.log('Beacon API listening on', config.port));
}

main().catch((e) => {
  console.error('failed to start Beacon API:', e.message);
  process.exit(1);
});
