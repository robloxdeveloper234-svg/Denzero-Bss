// Denzero Remote dashboard. Every request is signed with HMAC-SHA256 (Web Crypto) and every
// response signature is checked before it is shown. All game text is inserted with
// textContent, never as HTML.
'use strict';

const KEY_STORAGE = 'denzeroRemoteKey';
const POLL_MS = 1500;
const MAX_BACKOFF_MS = 15000;

const FEATURE_LABELS = {
  AutoFarm: 'AutoFarm', AutoProgression: 'Auto Progression', AutoPlanters: 'Harvest planters',
  AutoPlacePlanters: 'Place planters', AutoToys: 'Toys', AutoMobs: 'Mobs', AutoQuests: 'Auto quests',
  QuestObjectives: 'Quest objectives', ConvertHoney: 'Convert honey', CollectTokens: 'Collect tokens',
  FarmSprouts: 'Sprouts', FarmPuffshrooms: 'Puffshrooms', JumpFromMobs: 'Jump from mobs',
};

const COMMAND_LABELS = {
  start: 'Start', stop: 'Stop', pause: 'Pause', resume: 'Resume', set_field: 'Set field',
  set_feature: 'Set feature', reevaluate_goals: 'Re-evaluate goals', convert_now: 'Convert now',
  harvest_planters: 'Harvest planters', run_goal: 'Do current goal',
};

const $ = (id) => document.getElementById(id);
const encoder = new TextEncoder();

let hmacKey = null;
let clockOffset = 0;
let pollTimer = null;
let failures = 0;
let lastState = null;

// ---------------------------------------------------------------------------------------
// Crypto
// ---------------------------------------------------------------------------------------
async function importKey(secret) {
  return crypto.subtle.importKey('raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
}

async function sign(message) {
  const digest = await crypto.subtle.sign('HMAC', hmacKey, encoder.encode(message));
  let binary = '';
  for (const byte of new Uint8Array(digest)) binary += String.fromCharCode(byte);
  return btoa(binary);
}

class ApiError extends Error {
  constructor(message, status) { super(message); this.status = status; }
}

async function api(method, path, payload) {
  const body = payload === undefined ? '' : JSON.stringify(payload);
  const timestamp = String(Math.floor(Date.now() / 1000) + clockOffset);
  const nonce = crypto.randomUUID();
  const signature = await sign([timestamp, nonce, method, path, body].join('\n'));

  let response;
  try {
    response = await fetch(path, {
      method,
      headers: {
        'Content-Type': 'application/json',
        'X-Denzero-Time': timestamp,
        'X-Denzero-Nonce': nonce,
        'X-Denzero-Signature': signature,
      },
      body: method === 'GET' ? undefined : body,
      cache: 'no-store',
      credentials: 'omit',
    });
  } catch {
    throw new ApiError('relay unreachable', 0);
  }

  const text = await response.text();

  if (response.status === 401) {
    let info = {};
    try { info = JSON.parse(text); } catch { /* unsigned error body */ }
    if (info.error === 'clock' && typeof info.serverTime === 'number') {
      clockOffset = info.serverTime - Math.floor(Date.now() / 1000);
      throw new ApiError('clock adjusted', 401);
    }
    throw new ApiError('unauthorized', 401);
  }

  // Successful and validation answers are signed by the relay; check before trusting
  const responseTime = response.headers.get('X-Denzero-Time');
  const responseSignature = response.headers.get('X-Denzero-Signature');
  if (!responseTime || !responseSignature ||
      responseSignature !== await sign(['response', nonce, responseTime, text].join('\n'))) {
    throw new ApiError('response signature invalid', response.status);
  }

  let data;
  try { data = JSON.parse(text); } catch { throw new ApiError('malformed response', response.status); }
  if (!response.ok) throw new ApiError(data.error || ('HTTP ' + response.status), response.status);
  return data;
}

// ---------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------
function fmt(value) {
  return typeof value === 'number' && isFinite(value) ? Math.round(value).toLocaleString() : '-';
}

function setText(id, value) { $(id).textContent = value ?? '-'; }

function setDot(dotId, textId, kind, text) {
  $(dotId).className = 'dot ' + (kind || '');
  $(textId).textContent = text;
}

function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }

function el(tag, text, className) {
  const node = document.createElement(tag);
  if (text !== undefined && text !== null) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function toast(message) {
  const node = $('toast');
  node.textContent = message;
  node.classList.add('show');
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => node.classList.remove('show'), 2600);
}

function describeCommand(command) {
  const label = COMMAND_LABELS[command.type] || command.type;
  const args = command.args || {};
  if (command.type === 'set_field') return label + ': ' + args.field;
  if (command.type === 'set_feature') return (FEATURE_LABELS[args.feature] || args.feature) + (args.enabled ? ' on' : ' off');
  return label;
}

// ---------------------------------------------------------------------------------------
// Rendering
// ---------------------------------------------------------------------------------------
function render(status) {
  const state = status.state;
  const online = status.agent && status.agent.online;
  setDot('agentDot', 'agentText', online ? 'ok' : 'bad', online ? 'Automation connected' : 'Automation offline');

  const controls = document.querySelectorAll('[data-command], #fieldButton, #features input');
  controls.forEach((node) => { node.disabled = !online; });

  renderCommands(status.commands || []);

  if (!state || state.error) {
    setDot('runDot', 'runText', 'warn', state && state.error ? state.error : 'No data yet');
    return;
  }
  lastState = state;

  if (state.paused) setDot('runDot', 'runText', 'warn', 'Paused');
  else if (state.automation) setDot('runDot', 'runText', 'ok', 'Running');
  else setDot('runDot', 'runText', '', 'Nothing enabled');

  setText('task', state.task);
  setText('selectedField', state.selectedField || 'none selected');
  setText('farmingField', state.farmingField ? state.farmingField + (state.farmingActive ? '' : ' (paused for a task)') : 'not farming');
  renderFieldSelect(state);

  setText('honey', fmt(state.honey));
  setText('gained', state.session && state.session.gained != null ? '+' + fmt(state.session.gained) + ' in ' + state.session.minutes + ' min' : '-');
  setText('rate', state.session && state.session.perHour != null ? fmt(state.session.perHour) + ' / hour' : '-');
  setText('pollen', fmt(state.pollen) + ' / ' + fmt(state.capacity));
  setText('conversion', describeConversion(state.conversion));

  setText('activeTask', state.activeTask || 'nothing');
  const queue = $('queue');
  clear(queue);
  for (const item of state.queue || []) queue.appendChild(el('li', item.name + '  (waiting ' + item.waited + 's)'));
  $('queueEmpty').classList.toggle('hidden', (state.queue || []).length > 0 || !!state.activeTask);

  renderGoal(state);
  renderHive(state.hive);
  renderPlanters(state);
  renderFeatures(state.features || {});
  $('log').textContent = (state.log || []).slice().reverse().join('\n');
}

function describeConversion(conversion) {
  if (!conversion) return '-';
  if (conversion.stage) return 'converting: ' + conversion.stage;
  if (conversion.pending) return 'owed, retrying';
  const last = conversion.last;
  if (!last) return 'none yet';
  const outcome = last.ok ? '+' + fmt(last.gained) + ' honey' : 'failed (' + last.reason + ')';
  return 'last ' + outcome + ', ' + last.ago + 's ago';
}

function renderFieldSelect(state) {
  const select = $('fieldSelect');
  if (document.activeElement === select) return;
  const fields = state.fields || [];
  const signature = fields.join('|') + '#' + (state.selectedField || '');
  if (select.dataset.signature === signature) return;
  select.dataset.signature = signature;
  clear(select);
  for (const field of fields) {
    const option = el('option', field);
    option.value = field;
    if (field === state.selectedField) option.selected = true;
    select.appendChild(option);
  }
}

function renderGoal(state) {
  const goal = state.goal;
  if (!goal) {
    setText('goalTitle', state.features && state.features.AutoProgression ? 'No reachable goal right now' : 'Auto Progression is off');
    setText('goalNeed', '');
    $('goalBar').style.width = '0';
  } else {
    setText('goalTitle', goal.title);
    if (goal.free) {
      setText('goalNeed', 'Free action, runs next');
      $('goalBar').style.width = '100%';
    } else {
      const need = goal.need || 0;
      setText('goalNeed', need > 0 ? 'Needs ' + fmt(need) + ' more honey (costs ' + fmt(goal.honey) + ')' : 'Affordable: buying on the next pass');
      const fraction = goal.honey > 0 ? Math.min(Math.max((state.honey || 0) / goal.honey, 0), 1) : 1;
      $('goalBar').style.width = (fraction * 100).toFixed(1) + '%';
    }
  }
  const list = $('goals');
  clear(list);
  for (const item of state.goals || []) list.appendChild(el('li', item.title + ' (' + item.note + ')'));
}

function renderHive(hive) {
  const list = $('hive');
  clear(list);
  if (!hive) {
    list.appendChild(el('dt', 'Hive'));
    list.appendChild(el('dd', 'Turn on Auto Progression to read it'));
    return;
  }
  const rows = [
    ['Bees', hive.bees + ' in ' + hive.unlocked + ' cells (' + hive.empty + ' empty, ' + hive.locked + ' locked)'],
    ['Colours', hive.red + ' red, ' + hive.blue + ' blue, ' + hive.colorless + ' colorless'],
    ['Gifted', String(hive.gifted)],
    ['Average level', String(hive.averageLevel)],
    ['Best colour', hive.color || 'no preference'],
    ['Next zone', hive.nextGate || '-'],
  ];
  for (const [slot, item] of Object.entries(hive.gear || {}).sort()) rows.push([slot, item]);
  for (const [key, value] of rows) {
    list.appendChild(el('dt', key));
    list.appendChild(el('dd', value));
  }
}

function renderPlanters(state) {
  const body = $('planters');
  clear(body);
  for (const planter of state.planters || []) {
    const row = el('tr');
    row.appendChild(el('td', planter.type));
    row.appendChild(el('td', planter.field || '?'));
    row.appendChild(el('td', planter.growth.toFixed(1) + '%'));
    body.appendChild(row);
  }
  setText('planterNote', ((state.planters || []).length === 0 ? 'No planters out. ' : '') +
    'Limit ' + state.planterLimit + ', harvest at ' + state.planterGrowth + '%.');
}

function renderFeatures(features) {
  const container = $('features');
  if (!container.dataset.built) {
    for (const key of Object.keys(FEATURE_LABELS)) {
      const label = el('label');
      const box = document.createElement('input');
      box.type = 'checkbox';
      box.dataset.feature = key;
      box.addEventListener('change', () => {
        sendCommand('set_feature', { feature: key, enabled: box.checked });
      });
      label.appendChild(box);
      label.appendChild(el('span', FEATURE_LABELS[key]));
      container.appendChild(label);
    }
    container.dataset.built = '1';
  }
  for (const box of container.querySelectorAll('input')) {
    if (document.activeElement !== box && box.dataset.feature in features) box.checked = !!features[box.dataset.feature];
  }
}

function renderCommands(commands) {
  const body = $('commands');
  clear(body);
  for (const command of commands.slice(0, 15)) {
    const row = el('tr');
    row.appendChild(el('td', new Date(command.createdAt * 1000).toLocaleTimeString()));
    row.appendChild(el('td', describeCommand(command)));
    row.appendChild(el('td', command.status, 'status-' + command.status));
    row.appendChild(el('td', command.detail || ''));
    body.appendChild(row);
  }
  if (commands.length === 0) {
    const row = el('tr');
    const cell = el('td', 'No commands sent yet.', 'muted');
    cell.colSpan = 4;
    row.appendChild(cell);
    body.appendChild(row);
  }
}

// ---------------------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------------------
async function sendCommand(type, args) {
  try {
    const result = await api('POST', '/api/commands', { id: crypto.randomUUID(), type, args: args || {} });
    const label = describeCommand(result.command);
    toast(result.duplicate ? label + ' is already in progress' : label + ': ' + result.command.status);
    poll(true);
  } catch (error) {
    toast('Command not sent: ' + error.message);
  }
}

document.querySelectorAll('[data-command]').forEach((button) => {
  button.addEventListener('click', () => {
    const type = button.dataset.command;
    if (type === 'stop' && !confirm('Stop the automation and cancel every queued task?')) return;
    sendCommand(type);
  });
});

$('fieldButton').addEventListener('click', () => {
  const field = $('fieldSelect').value;
  if (field) sendCommand('set_field', { field });
});

// ---------------------------------------------------------------------------------------
// Polling and login
// ---------------------------------------------------------------------------------------
async function poll(immediate) {
  clearTimeout(pollTimer);
  if (!hmacKey) return;

  let delay = POLL_MS;
  try {
    const status = await api('GET', '/api/status');
    failures = 0;
    setDot('relayDot', 'relayText', 'ok', 'Relay connected');
    render(status);
  } catch (error) {
    if (error.message === 'clock adjusted') {
      delay = 100;
    } else if (error.status === 401) {
      logout('That key was refused by the relay.');
      return;
    } else {
      failures += 1;
      delay = Math.min(POLL_MS * 2 ** failures, MAX_BACKOFF_MS);
      setDot('relayDot', 'relayText', 'bad', 'Relay: ' + error.message + ', retrying in ' + Math.round(delay / 1000) + 's');
      setDot('agentDot', 'agentText', '', 'Automation: unknown');
    }
  }
  if (!immediate || hmacKey) pollTimer = setTimeout(() => poll(false), delay);
}

async function login(secret) {
  secret = (secret || '').trim();
  if (secret.length < 32) {
    $('loginError').textContent = 'That key is too short.';
    return;
  }
  hmacKey = await importKey(secret);
  try {
    await api('GET', '/api/status');
  } catch (error) {
    if (error.message === 'clock adjusted') {
      try { await api('GET', '/api/status'); } catch (retry) { return loginFailed(retry); }
    } else {
      return loginFailed(error);
    }
  }
  sessionStorage.setItem(KEY_STORAGE, secret);
  $('keyInput').value = '';
  $('login').classList.add('hidden');
  $('app').classList.remove('hidden');
  poll(false);
}

function loginFailed(error) {
  hmacKey = null;
  $('loginError').textContent = error.status === 401 ? 'The relay refused that key.' : 'Could not reach the relay: ' + error.message;
}

function logout(message) {
  clearTimeout(pollTimer);
  hmacKey = null;
  sessionStorage.removeItem(KEY_STORAGE);
  $('app').classList.add('hidden');
  $('login').classList.remove('hidden');
  $('loginError').textContent = message || '';
}

$('keyButton').addEventListener('click', () => login($('keyInput').value));
$('keyInput').addEventListener('keydown', (event) => { if (event.key === 'Enter') login($('keyInput').value); });
$('logoutButton').addEventListener('click', () => logout('Key forgotten.'));

if (!window.isSecureContext || !crypto.subtle) {
  $('loginError').textContent = 'Open the dashboard at http://localhost (or over https) so the browser allows Web Crypto.';
} else if (sessionStorage.getItem(KEY_STORAGE)) {
  login(sessionStorage.getItem(KEY_STORAGE));
}
