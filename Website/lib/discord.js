'use strict';

// Discord OAuth2 authorization-code flow with the "identify" scope only: the site learns
// the account's id, username and avatar, nothing else.
// Endpoints: https://discord.com/developers/docs/topics/oauth2

const config = require('./config');

const AUTHORIZE_URL = 'https://discord.com/oauth2/authorize';
const TOKEN_URL = 'https://discord.com/api/oauth2/token';
const ME_URL = 'https://discord.com/api/users/@me';

const redirectUri = () => `${config.publicUrl}/auth/discord/callback`;

function authorizeUrl(state) {
  const params = new URLSearchParams({
    client_id: config.discordClientId,
    response_type: 'code',
    redirect_uri: redirectUri(),
    scope: 'identify',
    state,
  });
  return `${AUTHORIZE_URL}?${params}`;
}

async function exchangeCode(code) {
  const response = await fetch(TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
    body: new URLSearchParams({
      client_id: config.discordClientId,
      client_secret: config.discordClientSecret,
      grant_type: 'authorization_code',
      code,
      redirect_uri: redirectUri(),
    }),
    signal: AbortSignal.timeout(10000),
  });

  if (!response.ok) throw new Error(`Discord token exchange failed (HTTP ${response.status})`);
  const data = await response.json();
  if (typeof data.access_token !== 'string') throw new Error('Discord returned no access token');
  return data.access_token;
}

async function fetchUser(accessToken) {
  const response = await fetch(ME_URL, {
    headers: { Authorization: `Bearer ${accessToken}`, Accept: 'application/json' },
    signal: AbortSignal.timeout(10000),
  });

  if (!response.ok) throw new Error(`Discord user lookup failed (HTTP ${response.status})`);
  const user = await response.json();

  if (typeof user.id !== 'string' || !/^\d{5,25}$/.test(user.id)) throw new Error('Discord returned an invalid user');

  return {
    id: user.id,
    username: String(user.global_name || user.username || 'Discord user').slice(0, 64),
    avatar: typeof user.avatar === 'string' && /^(a_)?[0-9a-f]{32}$/.test(user.avatar) ? user.avatar : null,
  };
}

module.exports = { authorizeUrl, exchangeCode, fetchUser };
