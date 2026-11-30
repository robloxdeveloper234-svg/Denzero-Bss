'use strict';

const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const config = require('./config');

const MAX_BODY_BYTES = 64 * 1024;

const CONTENT_SECURITY_POLICY = [
  "default-src 'none'",
  "script-src 'self'",
  "style-src 'self'",
  "img-src 'self' https://cdn.discordapp.com data:",
  "connect-src 'self'",
  "base-uri 'none'",
  "form-action 'self'",
  "frame-ancestors 'none'",
].join('; ');

function sha256(text) {
  return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
}

function randomToken(bytes = 32) {
  return crypto.randomBytes(bytes).toString('base64url');
}

function safeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && crypto.timingSafeEqual(x, y);
}

function setSecurityHeaders(res) {
  res.setHeader('Content-Security-Policy', CONTENT_SECURITY_POLICY);
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
  res.setHeader('Cache-Control', 'no-store');
  if (config.secure) {
    res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  }
}

function sendJson(res, status, body) {
  const text = JSON.stringify(body);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(text) });
  res.end(text);
}

function sendError(res, status, message) {
  sendJson(res, status, { error: message });
}

function redirect(res, location) {
  res.writeHead(302, { Location: location });
  res.end();
}

const PUBLIC_DIR = path.join(__dirname, '..', 'public');
const STATIC_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
};

// Only files that exist directly in public/ by exact name; no path traversal possible
const staticFiles = new Map();
for (const name of fs.readdirSync(PUBLIC_DIR)) {
  const type = STATIC_TYPES[path.extname(name)];
  if (type) staticFiles.set('/' + name, { file: path.join(PUBLIC_DIR, name), type });
}
staticFiles.set('/', staticFiles.get('/index.html'));

function sendStatic(res, urlPath) {
  const entry = staticFiles.get(urlPath);
  if (!entry) return false;
  const data = fs.readFileSync(entry.file);
  res.writeHead(200, { 'Content-Type': entry.type, 'Content-Length': data.length });
  res.end(data);
  return true;
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const declared = Number(req.headers['content-length'] || 0);
    if (declared > MAX_BODY_BYTES) {
      reject(Object.assign(new Error('body too large'), { status: 413 }));
      return;
    }

    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('body too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

async function readJson(req) {
  const text = await readBody(req);
  if (!text) return {};
  try {
    const value = JSON.parse(text);
    if (value === null || typeof value !== 'object' || Array.isArray(value)) throw new Error('not an object');
    return value;
  } catch {
    throw Object.assign(new Error('body is not a JSON object'), { status: 400 });
  }
}

function parseCookies(req) {
  const cookies = {};
  for (const part of (req.headers.cookie || '').split(';')) {
    const index = part.indexOf('=');
    if (index > 0) cookies[part.slice(0, index).trim()] = part.slice(index + 1).trim();
  }
  return cookies;
}

function serializeCookie(name, value, { maxAge, path: cookiePath = '/' } = {}) {
  const parts = [`${name}=${value}`, `Path=${cookiePath}`, 'HttpOnly', 'SameSite=Lax'];
  if (config.secure) parts.push('Secure');
  if (maxAge !== undefined) parts.push(`Max-Age=${maxAge}`);
  return parts.join('; ');
}

function clientIp(req) {
  if (config.trustProxy) {
    const forwarded = req.headers['x-forwarded-for'];
    if (typeof forwarded === 'string' && forwarded) return forwarded.split(',')[0].trim();
  }
  return req.socket.remoteAddress || 'unknown';
}

// Token buckets keyed by caller; old buckets are dropped by sweep()
const buckets = new Map();

function allow(key, capacity, refillPerSecond) {
  const time = Date.now() / 1000;
  let bucket = buckets.get(key);
  if (!bucket) {
    bucket = { tokens: capacity, updated: time };
    buckets.set(key, bucket);
  }
  bucket.tokens = Math.min(capacity, bucket.tokens + (time - bucket.updated) * refillPerSecond);
  bucket.updated = time;
  if (bucket.tokens < 1) return false;
  bucket.tokens -= 1;
  return true;
}

function sweepBuckets() {
  const cutoff = Date.now() / 1000 - 600;
  for (const [key, bucket] of buckets) {
    if (bucket.updated < cutoff) buckets.delete(key);
  }
}

module.exports = {
  sha256,
  randomToken,
  safeEqual,
  setSecurityHeaders,
  sendJson,
  sendError,
  redirect,
  sendStatic,
  readJson,
  parseCookies,
  serializeCookie,
  clientIp,
  allow,
  sweepBuckets,
};
