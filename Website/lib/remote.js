'use strict';

// Per-user agent state and command queue, held in memory. A restart loses in-flight
// commands, which the script handles like any other stale command.
//
// Command lifecycle:
//   received -> delivered -> queued -> executed | failed | cancelled
//                        \-> executed | rejected            (immediate commands)
//   received -> expired      not picked up within COMMAND_TTL (script offline)
//   delivered -> failed      no result within RESULT_TIMEOUT
//   queued -> cancelled      script went offline or restarted (new sessionId)

const AGENT_OFFLINE = 10;
const COMMAND_TTL = 60;
const RESULT_TIMEOUT = 120;
const MAX_COMMANDS = 200;
const MAX_STATE_BYTES = 64 * 1024;

const COMMAND_TYPES = new Set([
  'start', 'stop', 'pause', 'resume', 'set_field', 'set_feature',
  'reevaluate_goals', 'convert_now', 'harvest_planters', 'run_goal',
]);
const FEATURES = new Set([
  'AutoFarm', 'AutoProgression', 'AutoPlanters', 'AutoPlacePlanters', 'AutoToys', 'AutoMobs',
  'AutoQuests', 'QuestObjectives', 'ConvertHoney', 'CollectTokens', 'FarmSprouts', 'FarmPuffshrooms',
  'JumpFromMobs',
]);
const AGENT_STATUSES = new Set(['queued', 'executed', 'failed', 'cancelled', 'rejected']);
const FINAL_STATUSES = new Set(['executed', 'failed', 'cancelled', 'rejected', 'expired']);
const IN_FLIGHT = new Set(['received', 'delivered', 'queued']);
const ID_PATTERN = /^[A-Za-z0-9-]{8,64}$/;

const now = () => Math.floor(Date.now() / 1000);
const accounts = new Map();

function account(userId) {
  let entry = accounts.get(userId);
  if (!entry) {
    entry = { agent: { lastSeen: 0, sessionId: null, state: null }, commands: [], index: new Map(), questsJson: null };
    accounts.set(userId, entry);
  }
  return entry;
}

function setStatus(command, status, detail) {
  command.status = status;
  if (typeof detail === 'string') command.detail = detail.slice(0, 200);
  command.updatedAt = now();
}

function publicCommand(command) {
  const { id, type, args, status, detail, createdAt, updatedAt } = command;
  return { id, type, args, status, detail, createdAt, updatedAt };
}

function agentOnline(entry) {
  return entry.agent.lastSeen > 0 && now() - entry.agent.lastSeen <= AGENT_OFFLINE;
}

function expire(entry) {
  const time = now();
  const online = agentOnline(entry);

  for (const command of entry.commands) {
    if (command.status === 'received' && time - command.createdAt > COMMAND_TTL) {
      setStatus(command, 'expired', 'the script did not pick it up in time');
    } else if (command.status === 'delivered' && time - command.updatedAt > RESULT_TIMEOUT) {
      setStatus(command, 'failed', 'no result from the script (disconnected?)');
    } else if (command.status === 'queued' && !online) {
      setStatus(command, 'cancelled', 'the script went offline');
    }
  }

  while (entry.commands.length > MAX_COMMANDS) {
    entry.index.delete(entry.commands.shift().id);
  }
}

// Returns validated args, or a string explaining what's wrong
function validateArgs(type, raw) {
  const args = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  if (type === 'set_field') {
    if (typeof args.field !== 'string' || !/^[A-Za-z ]{1,64}$/.test(args.field)) return 'args.field must be a field name';
    return { field: args.field };
  }
  if (type === 'set_feature') {
    if (!FEATURES.has(args.feature)) return 'args.feature is not a known feature';
    if (typeof args.enabled !== 'boolean') return 'args.enabled must be true or false';
    return { feature: args.feature, enabled: args.enabled };
  }
  return {};
}

function addCommand(userId, payload) {
  const entry = account(userId);
  const { id, type } = payload;

  if (typeof id !== 'string' || !ID_PATTERN.test(id)) return { error: 'id must be 8-64 letters, digits or dashes' };
  if (!COMMAND_TYPES.has(type)) return { error: 'unknown command type' };

  const args = validateArgs(type, payload.args);
  if (typeof args === 'string') return { error: args };

  // A retried request with the same id gets the original back
  if (entry.index.has(id)) return { command: entry.index.get(id), duplicate: true };

  // The same command still in flight isn't stacked a second time
  const signature = type + '|' + JSON.stringify(args);
  for (const command of entry.commands) {
    if (command.signature === signature && IN_FLIGHT.has(command.status)) return { command, duplicate: true };
  }

  const time = now();
  const command = { id, type, args, signature, status: 'received', detail: '', createdAt: time, updatedAt: time };
  entry.commands.push(command);
  entry.index.set(id, command);
  expire(entry);
  return { command, duplicate: false };
}

function agentSync(userId, payload) {
  const entry = account(userId);
  const time = now();

  if (typeof payload.sessionId !== 'string' || !ID_PATTERN.test(payload.sessionId)) {
    return { error: 'sessionId missing' };
  }

  // A new script session can't finish what the old one queued
  if (entry.agent.sessionId && entry.agent.sessionId !== payload.sessionId) {
    for (const command of entry.commands) {
      if (command.status === 'delivered' || command.status === 'queued') {
        setStatus(command, 'cancelled', 'the script restarted');
      }
    }
  }

  entry.agent.sessionId = payload.sessionId;
  entry.agent.lastSeen = time;

  // The snapshot arrives as a JSON string; keep it only if it parses to an object
  if (typeof payload.state === 'string' && payload.state.length <= MAX_STATE_BYTES) {
    try {
      const state = JSON.parse(payload.state);
      if (state && typeof state === 'object' && !Array.isArray(state)) entry.agent.state = state;
    } catch {
      // Keep the previous snapshot
    }
  }

  if (Array.isArray(payload.results)) {
    for (const result of payload.results.slice(0, 100)) {
      const command = result && typeof result.id === 'string' ? entry.index.get(result.id) : null;
      if (command && AGENT_STATUSES.has(result.status) && !FINAL_STATUSES.has(command.status)) {
        setStatus(command, result.status, typeof result.detail === 'string' ? result.detail : '');
      }
    }
  }

  expire(entry);

  const deliver = [];
  for (const command of entry.commands) {
    if (command.status === 'received') {
      setStatus(command, 'delivered', 'sent to the script');
      deliver.push({ id: command.id, type: command.type, args: command.args, createdAt: command.createdAt });
    }
  }

  return { serverTime: time, commands: deliver };
}

function status(userId) {
  const entry = account(userId);
  expire(entry);
  return {
    serverTime: now(),
    agent: { online: agentOnline(entry), lastSeen: entry.agent.lastSeen },
    state: entry.agent.state,
    commands: entry.commands.slice(-30).reverse().map(publicCommand),
  };
}

// The quest part of the latest snapshot as JSON, when it changed since the last call
// (so the caller only writes it to the database on a change)
function takeQuestChange(userId) {
  const entry = account(userId);
  const quests = entry.agent.state && entry.agent.state.quests;
  if (!quests || typeof quests !== 'object') return null;
  const json = JSON.stringify(quests);
  if (json === entry.questsJson) return null;
  entry.questsJson = json;
  return json;
}

// A revoked or replaced key disconnects the script immediately
function forgetAgent(userId) {
  const entry = accounts.get(userId);
  if (entry) {
    entry.agent = { lastSeen: 0, sessionId: null, state: null };
    expire(entry);
  }
}

module.exports = { addCommand, agentSync, status, forgetAgent, publicCommand, takeQuestChange };
