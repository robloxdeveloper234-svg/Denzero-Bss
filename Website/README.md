# Denzero website

Users log in with Discord, get one API key for their account, and paste it into the Denzero
script. The same page then shows that script's status and sends it commands.

```
Denzero script ──HTTPS + API key──▶ website ◀──HTTPS + session cookie── browser (Discord login)
```

Node.js 22.13 or newer, no npm packages (it uses the built-in `node:sqlite`).

## 1. Create the Discord application

1. <https://discord.com/developers/applications> → **New Application**.
2. **OAuth2** → copy the **Client ID** and **Client Secret**.
3. **OAuth2 → Redirects** → add `https://<your domain>/auth/discord/callback`
   (and `http://localhost:3000/auth/discord/callback` if you test locally).

The site asks only for the `identify` scope: Discord id, name and avatar.

## 2. Configure

Copy `.env.example` to `.env` and fill in `PUBLIC_URL`, `DISCORD_CLIENT_ID` and
`DISCORD_CLIENT_SECRET`. `.env` and `data/` are git-ignored; never commit them.

## 3. Run

Local test:

```sh
npm start            # reads .env; open http://localhost:3000
```

Server, with Docker:

```sh
docker build -t denzero-website .
docker run -d --name denzero --restart unless-stopped --env-file .env \
  -v denzero-data:/data -p 127.0.0.1:3000:3000 denzero-website
```

Put an HTTPS reverse proxy in front of port 3000. With Caddy (gets certificates by itself):

```
denzero.example.com {
    reverse_proxy 127.0.0.1:3000
}
```

Keep `TRUST_PROXY=1` only when such a proxy sets `X-Forwarded-For`; it's used for rate limits.

## 4. Point the script at it

Set `CONFIG.ServiceUrl` at the top of `Remote.luau` to your `PUBLIC_URL` before
publishing the script. Users can still override it under **Config → Remote Control → Website**.

## Security

- **API keys** are `dz_` plus 43 random characters, shown once when created. The database
  stores only their SHA-256 hash. One key per account; regenerating or revoking it disconnects
  the script immediately.
- **Browser sessions** are random tokens in an `HttpOnly`, `SameSite=Lax`, `Secure`
  `__Host-` cookie, valid 7 days, stored hashed. Every state-changing request must carry the
  session's CSRF token and, if the browser sends one, a matching `Origin`.
- **Discord login** uses the authorization-code flow with a random `state` checked against
  a short-lived cookie. The Discord access token is used once to read the profile and is not
  stored.
- Every response carries a strict Content-Security-Policy, HSTS (on https), `nosniff`,
  `no-referrer` and frame blocking. The page builds all game text with `textContent`.
- Rate limits: logins 10 per IP then 1 per 10 s; bad API keys 20 per IP then 1 per 5 s;
  sync 2 per second per account; commands 1 per second per account (bursts of 10).
- The log records method, path (without query string), status and time; never headers,
  bodies, keys, cookies or OAuth codes.

## API

### Script: `POST /api/agent/sync`

`Authorization: Bearer dz_…`

```json
{
  "sessionId": "<uuid per script run>",
  "state": "<status snapshot encoded as a JSON string>",
  "results": [ { "id": "<command id>", "status": "queued|executed|failed|cancelled|rejected", "detail": "..." } ]
}
```

Response: `{ "serverTime": N, "commands": [ { "id", "type", "args", "createdAt" } ] }`.
Returned commands move to `delivered`. 401 means the key is wrong or revoked, 429 that the
script syncs too fast.

### Browser (session cookie)

| Method | Path | Notes |
| --- | --- | --- |
| `GET` | `/auth/discord` | Starts the Discord login |
| `GET` | `/auth/discord/callback` | Discord redirects here |
| `POST` | `/auth/logout` | CSRF |
| `GET` | `/api/me` | User, CSRF token, key prefix and dates |
| `POST` | `/api/key` | CSRF. Creates or replaces the key; the only response that contains it |
| `DELETE` | `/api/key` | CSRF. Revokes the key |
| `GET` | `/api/status` | Script online state, latest snapshot, last 30 commands, quest progress (`quests`, `questsLive`, `questsUpdatedAt`) |
| `POST` | `/api/commands` | CSRF. `{ "id", "type", "args" }` |

### Quest progress

The script reads its quests through the game's own Quests module and sends them in every
snapshot as `quests`:

```json
{
  "active": [ { "id", "name", "npc", "repeatable", "complete",
                "tasks": [ { "text", "done", "goal", "fraction", "complete" } ] } ],
  "completed": { "count", "tasks", "names": [ { "id", "name", "npc" } ] }
}
```

`complete` on an active quest means every task is done and it can be handed in. The website
saves the latest copy per account in `quest_snapshots` whenever it changes, so the Quests page
keeps showing progress after a refresh, a website restart, or while the script is offline
(`questsLive: false`). The page remembers which quests it already celebrated in the browser's
`localStorage`, so the completion animation plays once.

### Commands

| `type` | `args` | Effect in Denzero |
| --- | --- | --- |
| `start`, `resume` | – | Resume automation |
| `pause` | – | Pause; queued tasks are kept |
| `stop` | – | Pause and cancel every queued task |
| `set_field` | `field` | Change the farming field (must be unlocked) |
| `set_feature` | `feature`, `enabled` | `AutoFarm`, `AutoProgression`, `AutoPlanters`, `AutoPlacePlanters`, `AutoToys`, `AutoMobs`, `AutoQuests`, `QuestObjectives`, `ConvertHoney`, `CollectTokens`, `FarmSprouts`, `FarmPuffshrooms`, `JumpFromMobs` |
| `reevaluate_goals` | – | Re-read progression, retry failed goals |
| `convert_now` | – | Queue a conversion |
| `harvest_planters` | – | Queue harvesting ready planters |
| `run_goal` | – | Queue the current goal if it can be done now |

Gameplay commands go through the script's task queue. A command is acknowledged with status
`received`; the same `id` twice, or the same command while one is still in flight, returns the
existing command with `"duplicate": true`.

Lifecycle:

```
received ─▶ delivered ─▶ queued ─▶ executed | failed | cancelled
                     └─▶ executed | rejected      (immediate commands)
received ─▶ expired      not picked up within 60 s (script offline)
delivered ─▶ failed      no result within 120 s
queued ─▶ cancelled      script went offline or restarted
```

The script also cancels commands more than 60 s old by the server clock, so a reconnect never
replays stale commands. Command state lives in memory; a website restart drops it.
