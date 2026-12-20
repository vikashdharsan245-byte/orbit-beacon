// "build" = copy src to dist, fingerprint static JS/CSS assets, and write runtime config.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const src = path.join(__dirname, 'src');
const dist = path.join(__dirname, 'dist');
const apiBase = process.env.API_BASE_URL || '/api';

function hashContent(buffer) {
  return crypto.createHash('sha256').update(buffer).digest('hex').slice(0, 8);
}

fs.rmSync(dist, { recursive: true, force: true });
fs.mkdirSync(dist, { recursive: true });

const replacements = {};
for (const f of fs.readdirSync(src)) {
  const srcFile = path.join(src, f);
  const ext = path.extname(f);
  if (ext === '.js' || ext === '.css') {
    const content = fs.readFileSync(srcFile);
    const hash = hashContent(content);
    const base = path.basename(f, ext);
    const fingerprinted = `${base}.${hash}${ext}`;
    fs.writeFileSync(path.join(dist, fingerprinted), content);
    replacements[f] = fingerprinted;
  } else {
    fs.copyFileSync(srcFile, path.join(dist, f));
  }
}

const indexPath = path.join(dist, 'index.html');
if (fs.existsSync(indexPath)) {
  let html = fs.readFileSync(indexPath, 'utf8');
  for (const [orig, hashed] of Object.entries(replacements)) {
    html = html.split(`"${orig}"`).join(`"${hashed}"`);
  }
  fs.writeFileSync(indexPath, html);
}

fs.writeFileSync(
  path.join(dist, 'env.js'),
  'window.__API_BASE__ = ' + JSON.stringify(apiBase) + ';\n'
);
console.log('built to', dist, replacements);
