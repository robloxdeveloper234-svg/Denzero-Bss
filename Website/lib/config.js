'use strict';

// Everything secret or deployment-specific comes from the environment (see .env.example).

function required(name) {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Missing environment variable ${name} (see .env.example)`);
  }
  return value;
}

const publicUrl = new URL(required('PUBLIC_URL'));
const isLocal = ['localhost', '127.0.0.1'].includes(publicUrl.hostname);

if (publicUrl.protocol !== 'https:' && !isLocal) {
  throw new Error('PUBLIC_URL must use https:// (plain http is only allowed for localhost)');
}

module.exports = Object.freeze({
  port: Number(process.env.PORT || 3000),
  host: process.env.HOST || '0.0.0.0',
  publicUrl: publicUrl.origin,
  secure: publicUrl.protocol === 'https:',
  discordClientId: required('DISCORD_CLIENT_ID'),
  discordClientSecret: required('DISCORD_CLIENT_SECRET'),
  dataDir: process.env.DATA_DIR || './data',
  // Only set when a reverse proxy you control sets X-Forwarded-For
  trustProxy: process.env.TRUST_PROXY === '1',
  sessionDays: 7,
});
