// Denzero website front end. Auth is the HttpOnly session cookie set by the Discord login;
// every state-changing request also sends the session's CSRF token. All game text is
// inserted with textContent, never as HTML.
'use strict';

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

let csrf = null;
let pollTimer = null;
let failures = 0;

// ---------------------------------------------------------------------------------------
// API
// ---------------------------------------------------------------------------------------
class ApiError extends Error {
  constructor(message, status) { super(message); this.status = status; }
}

async function api(method, path, payload) {
  const headers = { Accept: 'application/json' };
  if (method !== 'GET') {
    headers['Content-Type'] = 'application/json';
    headers['X-CSRF-Token'] = csrf || '';
  }

  let response;
  try {
    response = await fetch(path, {
      method,
      headers,
      body: payload === undefined ? undefined : JSON.stringify(payload),
      credentials: 'same-origin',
      cache: 'no-store',
    });
  } catch {
    throw new ApiError('website unreachable', 0);
  }

  let data = {};
  try { data = await response.json(); } catch { /* empty body */ }
  if (!response.ok) throw new ApiError(data.error || 'HTTP ' + response.status, response.status);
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

function when(seconds) {
  return seconds ? new Date(seconds * 1000).toLocaleString() : 'never';
}

function describeCommand(command) {
  const label = COMMAND_LABELS[command.type] || command.type;
  const args = command.args || {};
  if (command.type === 'set_field') return label + ': ' + args.field;
  if (command.type === 'set_feature') return (FEATURE_LABELS[args.feature] || args.feature) + (args.enabled ? ' on' : ' off');
  return label;
}

// ---------------------------------------------------------------------------------------
// Account and key
// ---------------------------------------------------------------------------------------
function renderAccount(me) {
  setText('username', me.user.username);
  const avatar = $('avatar');
  if (me.user.avatar) {
    avatar.src = 'https://cdn.discordapp.com/avatars/' + encodeURIComponent(me.user.id) + '/' + encodeURIComponent(me.user.avatar) + '.png?size=64';
    avatar.classList.remove('hidden');
  }
  renderKey(me.key);
}

function renderKey(key) {
  if (key) {
    setText('keyStatus', 'Active key ' + key.prefix + '…, created ' + when(key.createdAt) + ', last used by the script ' + when(key.lastUsed) + '.');
    $('createKeyButton').textContent = 'Regenerate key';
    $('revokeKeyButton').disabled = false;
  } else {
    setText('keyStatus', 'No key yet. Create one and paste it into the script.');
    $('createKeyButton').textContent = 'Create key';
    $('revokeKeyButton').disabled = true;
  }
}

$('createKeyButton').addEventListener('click', async () => {
  const replacing = $('createKeyButton').textContent.startsWith('Regenerate');
  if (replacing && !confirm('Regenerate the key? The script stops working until you paste the new one.')) return;
  try {
    const result = await api('POST', '/api/key');
    $('newKeyValue').textContent = result.key;
    $('newKey').classList.remove('hidden');
    const me = await api('GET', '/api/me');
    renderKey(me.key);
  } catch (error) {
    toast('Could not create a key: ' + error.message);
  }
});

$('copyKeyButton').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText($('newKeyValue').textContent);
    toast('Key copied');
  } catch {
    toast('Copy failed: select the key and copy it by hand');
  }
});

$('revokeKeyButton').addEventListener('click', async () => {
  if (!confirm('Revoke the key? The script disconnects immediately.')) return;
  try {
    await api('DELETE', '/api/key');
    $('newKey').classList.add('hidden');
    clear($('newKeyValue'));
    renderKey(null);
    toast('Key revoked');
  } catch (error) {
    toast('Could not revoke the key: ' + error.message);
  }
});

// ---------------------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------------------
function render(status) {
  const state = status.state;
  const online = status.agent && status.agent.online;
  setDot('agentDot', 'agentText', online ? 'ok' : 'bad', online ? 'Script connected' : 'Script offline');

  document.querySelectorAll('[data-command], #fieldButton, #features input').forEach((node) => { node.disabled = !online; });
  renderCommands(status.commands || []);

  if (!state || state.error) {
    setDot('runDot', 'runText', 'warn', state && state.error ? state.error : 'No data yet');
    return;
  }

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
    row.appendChild(el('td', Number(planter.growth).toFixed(1) + '%'));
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
      box.addEventListener('change', () => sendCommand('set_feature', { feature: key, enabled: box.checked }));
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

async function sendCommand(type, args) {
  try {
    const result = await api('POST', '/api/commands', { id: crypto.randomUUID(), type, args: args || {} });
    const label = describeCommand(result.command);
    toast(result.duplicate ? label + ' is already in progress' : label + ': ' + result.command.status);
    poll();
  } catch (error) {
    toast('Command not sent: ' + error.message);
  }
}

document.querySelectorAll('[data-command]').forEach((button) => {
  button.addEventListener('click', () => {
    const type = button.dataset.command;
    if (type === 'stop' && !confirm('Stop the script and cancel every queued task?')) return;
    sendCommand(type);
  });
});

$('fieldButton').addEventListener('click', () => {
  const field = $('fieldSelect').value;
  if (field) sendCommand('set_field', { field });
});

// ---------------------------------------------------------------------------------------
// Polling and session
// ---------------------------------------------------------------------------------------
async function poll() {
  clearTimeout(pollTimer);
  let delay = POLL_MS;
  try {
    render(await api('GET', '/api/status'));
    failures = 0;
  } catch (error) {
    if (error.status === 401) {
      showLogin('Your session ended. Log in again.');
      return;
    }
    failures += 1;
    delay = Math.min(POLL_MS * 2 ** failures, MAX_BACKOFF_MS);
    setDot('agentDot', 'agentText', 'bad', 'Website: ' + error.message + ', retrying in ' + Math.round(delay / 1000) + 's');
  }
  pollTimer = setTimeout(poll, delay);
}

function showLogin(message) {
  clearTimeout(pollTimer);
  csrf = null;
  $('app').classList.add('hidden');
  $('login').classList.remove('hidden');
  setText('loginError', message || '');
}

$('logoutButton').addEventListener('click', async () => {
  try { await api('POST', '/auth/logout'); } catch { /* the session is gone either way */ }
  showLogin('Logged out.');
});

async function start() {
  const failed = new URLSearchParams(location.search).get('login') === 'failed';
  if (location.search) history.replaceState(null, '', '/');

  try {
    const me = await api('GET', '/api/me');
    csrf = me.csrf;
    renderAccount(me);
    $('login').classList.add('hidden');
    $('app').classList.remove('hidden');
    poll();
  } catch (error) {
    showLogin(failed ? 'Discord login didn\'t complete. Try again.' : (error.status === 401 ? '' : 'Website error: ' + error.message));
  }
}

start();
