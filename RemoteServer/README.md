# DenzeroRemote

A small relay that lets you watch and control Denzero from a browser. It runs on your PC,
listens on `localhost` only, and needs nothing beyond Windows PowerShell 5.1.

```
Denzero (Roblox) ──signed HTTP──▶ DenzeroRemote (localhost:8787) ◀──signed HTTP── Browser dashboard
```

## Setup

1. Start the relay and copy the API key to the clipboard:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\DenzeroRemote.ps1 -CopyKey
   ```

   The first run generates a key in `%APPDATA%\DenzeroRemote\apikey.txt` and restricts the
   file to your Windows account. The key is never printed. `-NewKey` replaces it (everything
   using the old key stops working), `-Port 9000` changes the port.

2. In Denzero: **Config → Remote Control**, paste the key into **API Key**, then turn on
   **Enable Remote Control**. The status line should read `Connected`.

3. Open <http://localhost:8787/> and paste the same key. The dashboard keeps it in
   `sessionStorage` only, so closing the tab forgets it.

Use `localhost`, not `127.0.0.1`: the relay only answers to that host name, and browsers only
allow Web Crypto on `localhost` or https pages.

### Reaching it from another device

The relay deliberately refuses anything but this PC. To use the dashboard elsewhere, put an
authenticated HTTPS tunnel in front of it (for example Tailscale Serve or an SSH tunnel) rather
than opening the port. Denzero itself only accepts `http://localhost:PORT`,
`http://127.0.0.1:PORT` or an `https://` address as the relay address.

## Authentication

Every API request carries three headers:

| Header | Value |
| --- | --- |
| `X-Denzero-Time` | Unix time in seconds |
| `X-Denzero-Nonce` | 8–64 letters, digits or `-`, never reused |
| `X-Denzero-Signature` | base64 HMAC-SHA256 of the canonical string, keyed with the API key (UTF-8) |

Canonical string (fields joined with `\n`):

```
<X-Denzero-Time>
<X-Denzero-Nonce>
<HTTP method>
<path, e.g. /api/status>
<raw request body, empty for GET>
```

The relay refuses (HTTP 401) a request that is more than 60 s off its clock, reuses a nonce,
or has a wrong signature. A clock refusal returns `{"error":"clock","serverTime":N}` so clients
can correct their offset; no other 401 says more than the reason.

Every authenticated response is signed too, and clients must check it before acting:

```
X-Denzero-Time:      <relay time>
X-Denzero-Signature: base64 HMAC-SHA256 of "response\n<request nonce>\n<X-Denzero-Time>\n<raw response body>"
```

The API key itself is never sent over the connection.

## Endpoints

All bodies are JSON, at most 64 KB.

### `GET /` and `GET /dashboard.js`
The dashboard. No authentication; it contains no data. Served with a strict
Content-Security-Policy.

### `GET /api/status` (dashboard)
```json
{
  "serverTime": 1796066814,
  "agent": { "online": true, "lastSeen": 1796066813 },
  "state": { ...latest snapshot from Denzero, or null... },
  "commands": [ { "id", "type", "args", "status", "detail", "createdAt", "updatedAt" } ]
}
```
`commands` holds the 30 most recent, newest first. The agent counts as offline 10 s after its
last sync.

### `POST /api/commands` (dashboard)
```json
{ "id": "<uuid>", "type": "set_field", "args": { "field": "Sunflower Field" } }
```
Response: `{ "command": {...}, "duplicate": false }`. The returned status `received` is the
acknowledgement. If the same `id` is sent again, or the same command is still in flight, the
existing command comes back with `"duplicate": true` and nothing new is queued.

| `type` | `args` | Effect in Denzero |
| --- | --- | --- |
| `start`, `resume` | – | Resume automation (clears Stop Everything) |
| `pause` | – | Pause; queued tasks are kept |
| `stop` | – | Pause and cancel every queued task |
| `set_field` | `field` (name) | Change the selected farming field (must be unlocked) |
| `set_feature` | `feature`, `enabled` (bool) | Toggle `AutoFarm`, `AutoProgression`, `AutoPlanters`, `AutoPlacePlanters`, `AutoToys`, `AutoMobs`, `AutoQuests`, `QuestObjectives`, `ConvertHoney`, `CollectTokens`, `FarmSprouts`, `FarmPuffshrooms`, `JumpFromMobs` |
| `reevaluate_goals` | – | Re-read progression and retry failed goals |
| `convert_now` | – | Queue a honey conversion |
| `harvest_planters` | – | Queue harvesting every planter at the harvest threshold |
| `run_goal` | – | Queue the current progression goal if it can be done now |

Gameplay commands (`convert_now`, `harvest_planters`, `run_goal`) go onto Denzero's task queue
like any other task; they never bypass it. The others change settings or pause state directly.

### `POST /api/agent/sync` (Denzero)
```json
{
  "sessionId": "<uuid per script run>",
  "state": "<snapshot encoded as a JSON string>",
  "results": [ { "id": "<command id>", "status": "queued|executed|failed|cancelled|rejected", "detail": "..." } ]
}
```
Response: `{ "serverTime": N, "commands": [ { "id", "type", "args", "createdAt" } ] }`.
Returned commands move to `delivered`. Denzero sends this once a second while connected and
backs off up to 30 s when the relay is unreachable.

## Command lifecycle

```
received ─▶ delivered ─▶ queued ─▶ executed | failed | cancelled
                     └─▶ executed | rejected      (immediate commands)
received ─▶ expired      not picked up within 60 s (Denzero offline)
delivered ─▶ failed      no result within 120 s
queued ─▶ cancelled      Denzero went offline or restarted (new sessionId)
```

Denzero also ignores a command id it has already handled and cancels any command more than 60 s
old by the relay's clock, so a reconnect never replays stale commands.

## What's stored where

| Where | What |
| --- | --- |
| `%APPDATA%\DenzeroRemote\apikey.txt` | The key, readable by your account only |
| Executor workspace `Denzero/remote.json` | Relay address, key and the enable switch, in plain text: anything that can read your executor folder can read it. Use **Forget API Key** in Denzero to delete it from there. |
| Browser `sessionStorage` | The key, until the tab closes |

The relay logs requests as `method path (reason)` and command ids and statuses. It never logs
headers, bodies or the key.
