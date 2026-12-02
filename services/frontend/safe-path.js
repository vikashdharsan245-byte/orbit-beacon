const path = require('path');

// Resolve a request URL to a file inside root, or null if it would escape root.
function resolveSafePath(root, requestUrl) {
  const rootPath = path.resolve(root);
  const pathname = (requestUrl || '/').split('?')[0].split('#')[0];

  let decoded;
  try {
    decoded = decodeURIComponent(pathname);
  } catch (e) {
    return null;
  }

  if (decoded.includes('\0')) {
    return null;
  }
  if (decoded === '/') {
    decoded = '/index.html';
  }

  const resolved = path.resolve(rootPath, '.' + decoded);
  if (resolved !== rootPath && !resolved.startsWith(rootPath + path.sep)) {
    return null;
  }
  return resolved;
}

module.exports = { resolveSafePath };
