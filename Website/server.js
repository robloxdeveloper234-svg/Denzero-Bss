'use strict';

// Denzero website: Discord login, one API key per account, and the remote-control dashboard.
// Run behind an HTTPS reverse proxy (see README.md). No third-party packages.

const http = require('node:http');
const config = require('./lib/config');
const db = require('./lib/db');
const discord = require('./lib/discord');
const remote = require('./lib/remote');
const {
  sha256, randomToken, safeEqual, setSecurityHeaders, sendJson, sendError, redirect, sendStatic,
  readJson, parseCookies, serializeCookie, clientIp, allow, sweepBuckets,
} = require('./lib/http');

// __Host- cookies can't be set by subdomains or over plain http
const SESSION_COOKIE = config.secure ? '__Host-dz_session' : 'dz_session';
const STATE_COOKIE = config.secure ? '__Host-dz_oauth' : 'dz_oauth';
const KEY_PREFIX = 'dz_';
const KEY_PATTERN = /^dz_[A-Za-z0-9_-]{43}$/;

function log(message) {
  console.log(`${new Date().toISOString()}  ${message}`);
}

// ---------------------------------------------------------------------------------------
// Sessions
// ---------------------------------------------------------------------------------------
function getSession(req) {
  const token = parseCookies(req)[SESSION_COOKIE];
  if (!token || token.length > 128) return null;
  const tokenHash = sha256(token);
  const row = db.getSession(tokenHash);
  return row ? { userId: row.user_id, csrf: row.csrf, tokenHash } : null;
}

// State-changing requests from the browser must come from this site and carry the
// session's CSRF token (SameSite=Lax already blocks most cross-site posts)
function checkCsrf(req, session) {
  const origin = req.headers.origin;
  if (origin && origin !== config.publicUrl) return false;
  return safeEqual(req.headers['x-csrf-token'], session.csrf);
}

// ---------------------------------------------------------------------------------------
// Handlers
// ---------------------------------------------------------------------------------------
function startLogin(req, res) {
  const state = randomToken(24);
  res.setHeader('Set-Cookie', serializeCookie(STATE_COOKIE, state, { maxAge: 600 }));
  redirect(res, discord.authorizeUrl(state));
}

async function finishLogin(req, res, url) {
  const code = url.searchParams.get('code');
  const state = url.searchParams.get('state');
  const expected = parseCookies(req)[STATE_COOKIE];
  const clearState = serializeCookie(STATE_COOKIE, '', { maxAge: 0 });

  if (url.searchParams.get('error') || !code || !state || !safeEqual(state, expected)) {
    res.setHeader('Set-Cookie', clearState);
    redirect(res, '/?login=failed');
    return;
  }

  let user;
  try {
    user = await discord.fetchUser(await discord.exchangeCode(code));
  } catch (error) {
    log(`login failed: ${error.message}`);
    res.setHeader('Set-Cookie', clearState);
    redirect(res, '/?login=failed');
    return;
  }

  db.upsertUser(user.id, user.username, user.avatar);

  const token = randomToken(32);
  const maxAge = config.sessionDays * 86400;
  db.createSession(sha256(token), user.id, randomToken(24), db.now() + maxAge);

  res.setHeader('Set-Cookie', [clearState, serializeCookie(SESSION_COOKIE, token, { maxAge })]);
  log(`login ${user.id}`);
  redirect(res, '/');
}

function logout(req, res, session) {
  db.deleteSession(session.tokenHash);
  res.setHeader('Set-Cookie', serializeCookie(SESSION_COOKIE, '', { maxAge: 0 }));
  sendJson(res, 200, { ok: true });
}

function me(res, session) {
  const user = db.getUser(session.userId);
  if (!user) return sendError(res, 401, 'not logged in');
  const key = db.getApiKeyInfo(session.userId);
  sendJson(res, 200, {
    user: { id: user.id, username: user.username, avatar: user.avatar },
    csrf: session.csrf,
    key: key ? { prefix: key.prefix, createdAt: key.created_at, lastUsed: key.last_used } : null,
  });
}

// The only time a key is ever shown; the database keeps its hash
function createKey(res, session) {
  const key = KEY_PREFIX + randomToken(32);
  const prefix = key.slice(0, 9);
  db.setApiKey(session.userId, sha256(key), prefix);
  remote.forgetAgent(session.userId);
  log(`key created for ${session.userId}`);
  sendJson(res, 200, { key, prefix });
}

function revokeKey(res, session) {
  db.deleteApiKey(session.userId);
  remote.forgetAgent(session.userId);
  log(`key revoked for ${session.userId}`);
  sendJson(res, 200, { ok: true });
}

async function agentSync(req, res) {
  const ip = clientIp(req);
  const header = req.headers.authorization || '';
  const key = header.startsWith('Bearer ') ? header.slice(7).trim() : '';

  if (!KEY_PATTERN.test(key)) {
    if (!allow(`badkey:${ip}`, 20, 0.2)) return sendError(res, 429, 'too many attempts');
    return sendError(res, 401, 'unauthorized');
  }

  const userId = db.findUserIdByKeyHash(sha256(key));
  if (!userId) {
    if (!allow(`badkey:${ip}`, 20, 0.2)) return sendError(res, 429, 'too many attempts');
    return sendError(res, 401, 'unauthorized');
  }

  if (!allow(`sync:${userId}`, 5, 2)) return sendError(res, 429, 'syncing too fast');

  const payload = await readJson(req);
  const result = remote.agentSync(userId, payload);
  if (result.error) return sendError(res, 400, result.error);

  db.touchApiKey(userId);
  const questJson = remote.takeQuestChange(userId);
  if (questJson) db.saveQuests(userId, questJson);
  sendJson(res, 200, result);
}

// Live state from the script, with quest progress falling back to the last saved copy
function status(res, session) {
  const result = remote.status(session.userId);
  const live = result.state && result.state.quests;
  const saved = live ? null : db.getQuests(session.userId);
  result.quests = live || (saved ? saved.data : null);
  result.questsLive = Boolean(live);
  result.questsUpdatedAt = live ? result.serverTime : (saved ? saved.updatedAt : null);
  if (result.state) {
    // Copy: the stored snapshot must keep its quests for takeQuestChange
    result.state = { ...result.state };
    delete result.state.quests;
  }
  sendJson(res, 200, result);
}

async function newCommand(req, res, session) {
  if (!allow(`command:${session.userId}`, 10, 1)) return sendError(res, 429, 'too many commands');
  const result = remote.addCommand(session.userId, await readJson(req));
  if (result.error) return sendError(res, 400, result.error);
  sendJson(res, 200, { command: remote.publicCommand(result.command), duplicate: result.duplicate });
}

// ---------------------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------------------
async function route(req, res) {
  const url = new URL(req.url, config.publicUrl);
  const { pathname } = url;
  const method = req.method;

  if (method === 'GET' && sendStatic(res, pathname)) return;

  if (method === 'GET' && pathname === '/auth/discord') {
    if (!allow(`login:${clientIp(req)}`, 10, 0.1)) return sendError(res, 429, 'too many login attempts');
    return startLogin(req, res);
  }
  if (method === 'GET' && pathname === '/auth/discord/callback') return finishLogin(req, res, url);

  // The script authenticates with its API key
  if (method === 'POST' && pathname === '/api/agent/sync') return agentSync(req, res);

  // Everything else is the logged-in browser
  if (!pathname.startsWith('/api/') && pathname !== '/auth/logout') return sendError(res, 404, 'not found');

  const session = getSession(req);
  if (!session) return sendError(res, 401, 'not logged in');

  if (method !== 'GET' && !checkCsrf(req, session)) return sendError(res, 403, 'bad CSRF token');

  switch (`${method} ${pathname}`) {
    case 'GET /api/me': return me(res, session);
    case 'GET /api/status': return status(res, session);
    case 'POST /api/commands': return newCommand(req, res, session);
    case 'POST /api/key': return createKey(res, session);
    case 'DELETE /api/key': return revokeKey(res, session);
    case 'POST /auth/logout': return logout(req, res, session);
    default: return sendError(res, 404, 'not found');
  }
}

const server = http.createServer(async (req, res) => {
  const started = Date.now();
  setSecurityHeaders(res);

  // Path only: the callback's query string carries the OAuth code. The once-a-second
  // sync and status polls are left out to keep the log readable.
  const pathOnly = (req.url || '').split('?')[0];
  res.on('finish', () => {
    if (pathOnly !== '/api/agent/sync' && pathOnly !== '/api/status') {
      log(`${req.method} ${pathOnly} ${res.statusCode} ${Date.now() - started}ms`);
    }
  });

  try {
    await route(req, res);
  } catch (error) {
    if (!res.headersSent) sendError(res, error.status || 500, error.status ? error.message : 'internal error');
    if (!error.status) log(`error: ${error.stack || error.message}`);
  }
});

server.requestTimeout = 15000;
server.headersTimeout = 10000;

setInterval(() => {
  db.purgeExpiredSessions();
  sweepBuckets();
}, 600000).unref();

server.listen(config.port, config.host, () => {
  log(`Denzero website listening on ${config.host}:${config.port}, public URL ${config.publicUrl}`);
});
