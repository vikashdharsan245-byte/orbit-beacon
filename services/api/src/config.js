// Config for the Beacon API. All values come from the environment so that
// credentials are never committed to source control.
function required(name) {
  const value = process.env[name];
  if (!value || value.trim() === '') {
    throw new Error('Missing required environment variable: ' + name);
  }
  return value;
}

function parseOrigins(value) {
  return (value || 'http://localhost:8080')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean);
}

module.exports = {
  port: parseInt(process.env.PORT || '3000', 10),
  db: {
    host: process.env.DB_HOST || 'localhost',
    port: parseInt(process.env.DB_PORT || '5432', 10),
    user: required('DB_USER'),
    password: required('DB_PASSWORD'),
    database: required('DB_NAME'),
  },
  redisUrl: process.env.REDIS_URL || 'redis://localhost:6379',
  jwtSecret: required('JWT_SECRET'),
  allowedOrigins: parseOrigins(process.env.ALLOWED_ORIGINS),
};
