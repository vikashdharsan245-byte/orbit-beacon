// "build" = copy src to dist and write environment-specific runtime config.
const fs = require('fs');
const path = require('path');

const src = path.join(__dirname, 'src');
const dist = path.join(__dirname, 'dist');
const apiBase = process.env.API_BASE_URL || 'http://localhost:3000/api';

fs.rmSync(dist, { recursive: true, force: true });
fs.mkdirSync(dist, { recursive: true });
for (const f of fs.readdirSync(src)) {
  fs.copyFileSync(path.join(src, f), path.join(dist, f));
}
fs.writeFileSync(
  path.join(dist, 'env.js'),
  'window.__API_BASE__ = ' + JSON.stringify(apiBase) + ';\n'
);
console.log('built to', dist);
