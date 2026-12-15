// tiny static server for local dev / container runtime
const http = require('http');
const fs = require('fs');
const path = require('path');
const { resolveSafePath } = require('./safe-path');

const root = path.join(__dirname, fs.existsSync(path.join(__dirname, 'dist')) ? 'dist' : 'src');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json' };
const port = parseInt(process.env.PORT || '8080', 10);

http
  .createServer((req, res) => {
    const urlPath = (req.url || '/').split('?')[0];
    if (urlPath === '/healthz') {
      res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
      return res.end(JSON.stringify({ status: 'ok' }));
    }

    let file = resolveSafePath(root, req.url);
    if (!file) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
      return res.end('forbidden');
    }

    fs.readFile(file, (err, data) => {
      // SPA fallback: serve index.html for extensionless client routes
      if (err && !path.extname(urlPath) && urlPath !== '/') {
        const indexFile = path.join(root, 'index.html');
        return fs.readFile(indexFile, (err2, indexData) => {
          if (err2) {
            res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
            return res.end('not found');
          }
          res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
          return res.end(indexData);
        });
      }
      if (err) {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        return res.end('not found');
      }
      const ext = path.extname(file);
      const headers = { 'Content-Type': types[ext] || 'application/octet-stream' };
      if (ext === '.html') headers['Cache-Control'] = 'no-store';
      res.writeHead(200, headers);
      res.end(data);
    });
  })
  .listen(port, () => console.log('frontend on http://localhost:' + port));
