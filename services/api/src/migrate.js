// Runs each .sql file in /migrations once, in order. Applied migrations are
// recorded in schema_migrations so re-running is safe.
const fs = require('fs');
const path = require('path');
const pool = require('./db');

async function runMigrations({ closePool = false } = {}) {
  const dir = path.join(__dirname, '..', 'migrations');
  await pool.query(
    'CREATE TABLE IF NOT EXISTS schema_migrations (' +
      'name TEXT PRIMARY KEY, ' +
      'applied_at TIMESTAMPTZ NOT NULL DEFAULT now())'
  );

  const appliedResult = await pool.query('SELECT name FROM schema_migrations');
  const applied = new Set(appliedResult.rows.map((row) => row.name));

  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
  for (const f of files) {
    if (applied.has(f)) {
      console.log('skipping', f, '(already applied)');
      continue;
    }
    console.log('running', f);
    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(fs.readFileSync(path.join(dir, f), 'utf8'));
      await client.query('INSERT INTO schema_migrations (name) VALUES ($1)', [f]);
      await client.query('COMMIT');
    } catch (e) {
      await client.query('ROLLBACK');
      throw e;
    } finally {
      client.release();
    }
  }
  console.log('migrations done');
  if (closePool) {
    await pool.end();
  }
}

if (require.main === module) {
  runMigrations({ closePool: true }).catch((e) => {
    console.error('migration failed:', e.message);
    process.exit(1);
  });
}

module.exports = { runMigrations };
