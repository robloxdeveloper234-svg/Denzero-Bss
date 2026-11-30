'use strict';

// Users, API keys and sessions in SQLite (node:sqlite, built into Node >= 22.13).
// Secrets are stored only as SHA-256 hashes: a leaked database can't be used to log in or
// to drive anyone's script.

const fs = require('node:fs');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const config = require('./config');

fs.mkdirSync(config.dataDir, { recursive: true });
const db = new DatabaseSync(path.join(config.dataDir, 'denzero.db'));

db.exec(`
  PRAGMA journal_mode = WAL;
  PRAGMA foreign_keys = ON;

  CREATE TABLE IF NOT EXISTS users (
    id          TEXT PRIMARY KEY,   -- Discord user id
    username    TEXT NOT NULL,
    avatar      TEXT,
    created_at  INTEGER NOT NULL,
    last_login  INTEGER NOT NULL
  );

  -- One active key per user; regenerating replaces it
  CREATE TABLE IF NOT EXISTS api_keys (
    user_id     TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    key_hash    TEXT NOT NULL UNIQUE,
    prefix      TEXT NOT NULL,      -- first characters, shown so users can tell keys apart
    created_at  INTEGER NOT NULL,
    last_used   INTEGER
  );

  CREATE TABLE IF NOT EXISTS sessions (
    token_hash  TEXT PRIMARY KEY,
    user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    csrf        TEXT NOT NULL,
    expires_at  INTEGER NOT NULL
  );

  CREATE INDEX IF NOT EXISTS sessions_user ON sessions(user_id);

  -- Last quest progress the script reported, so the page has it after refreshes,
  -- restarts and while the script is offline
  CREATE TABLE IF NOT EXISTS quest_snapshots (
    user_id     TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    data        TEXT NOT NULL,
    updated_at  INTEGER NOT NULL
  );
`);

const now = () => Math.floor(Date.now() / 1000);

const statements = {
  upsertUser: db.prepare(`
    INSERT INTO users (id, username, avatar, created_at, last_login) VALUES (?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET username = excluded.username, avatar = excluded.avatar, last_login = excluded.last_login
  `),
  getUser: db.prepare('SELECT id, username, avatar FROM users WHERE id = ?'),

  setKey: db.prepare(`
    INSERT INTO api_keys (user_id, key_hash, prefix, created_at, last_used) VALUES (?, ?, ?, ?, NULL)
    ON CONFLICT(user_id) DO UPDATE SET key_hash = excluded.key_hash, prefix = excluded.prefix,
      created_at = excluded.created_at, last_used = NULL
  `),
  deleteKey: db.prepare('DELETE FROM api_keys WHERE user_id = ?'),
  getKeyInfo: db.prepare('SELECT prefix, created_at, last_used FROM api_keys WHERE user_id = ?'),
  findKey: db.prepare('SELECT user_id FROM api_keys WHERE key_hash = ?'),
  touchKey: db.prepare('UPDATE api_keys SET last_used = ? WHERE user_id = ?'),

  createSession: db.prepare('INSERT INTO sessions (token_hash, user_id, csrf, expires_at) VALUES (?, ?, ?, ?)'),
  getSession: db.prepare('SELECT user_id, csrf, expires_at FROM sessions WHERE token_hash = ?'),
  deleteSession: db.prepare('DELETE FROM sessions WHERE token_hash = ?'),
  deleteUserSessions: db.prepare('DELETE FROM sessions WHERE user_id = ?'),
  purgeSessions: db.prepare('DELETE FROM sessions WHERE expires_at < ?'),

  saveQuests: db.prepare(`
    INSERT INTO quest_snapshots (user_id, data, updated_at) VALUES (?, ?, ?)
    ON CONFLICT(user_id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at
  `),
  getQuests: db.prepare('SELECT data, updated_at FROM quest_snapshots WHERE user_id = ?'),
};

module.exports = {
  now,

  upsertUser(id, username, avatar) {
    const time = now();
    statements.upsertUser.run(id, username, avatar, time, time);
  },
  getUser: (id) => statements.getUser.get(id),

  setApiKey: (userId, keyHash, prefix) => statements.setKey.run(userId, keyHash, prefix, now()),
  deleteApiKey: (userId) => statements.deleteKey.run(userId),
  getApiKeyInfo: (userId) => statements.getKeyInfo.get(userId),
  findUserIdByKeyHash(keyHash) {
    const row = statements.findKey.get(keyHash);
    return row ? row.user_id : null;
  },
  touchApiKey: (userId) => statements.touchKey.run(now(), userId),

  createSession: (tokenHash, userId, csrf, expiresAt) => statements.createSession.run(tokenHash, userId, csrf, expiresAt),
  getSession(tokenHash) {
    const row = statements.getSession.get(tokenHash);
    if (!row) return null;
    if (row.expires_at < now()) {
      statements.deleteSession.run(tokenHash);
      return null;
    }
    return row;
  },
  deleteSession: (tokenHash) => statements.deleteSession.run(tokenHash),
  deleteUserSessions: (userId) => statements.deleteUserSessions.run(userId),
  purgeExpiredSessions: () => statements.purgeSessions.run(now()),

  saveQuests: (userId, json) => statements.saveQuests.run(userId, json, now()),
  getQuests(userId) {
    const row = statements.getQuests.get(userId);
    if (!row) return null;
    try {
      return { data: JSON.parse(row.data), updatedAt: row.updated_at };
    } catch {
      return null;
    }
  },
};
