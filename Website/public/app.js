// Denzero website front end. Auth is the HttpOnly session cookie set by the Discord login;
// every state-changing request also sends the session's CSRF token. All game text is
// inserted with textContent, never as HTML.
'use strict';

const POLL_MS = 1500;
const MAX_BACKOFF_MS = 15000;
const RING_CIRCUMFERENCE = 2 * Math.PI * 52;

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

const PAGES = ['overview', 'quests', 'control', 'account'];
const CONFETTI_COLORS = ['#c27c0e', '#eaa53a', '#23864f', '#5cc488', '#5865f2', '#f0766b'];

const $ = (id) => document.getElementById(id);

let csrf = null;
let userId = null;
let pollTimer = null;
let failures = 0;
let questFilter = 'all';
let lastQuests = null;
let previousTaskState = new Map(); // quest id -> array of task completion flags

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

function compact(value) {
  if (typeof value !== 'number' || !isFinite(value)) return '-';
  return Intl.NumberFormat(undefined, { notation: 'compact', maximumFractionDigits: 1 }).format(value);
}

function pct(fraction) { return Math.round(Math.min(Math.max(fraction, 0), 1) * 100) + '%'; }

function setText(id, value) { $(id).textContent = value ?? '-'; }

function setWidth(id, fraction) { $(id).style.width = (Math.min(Math.max(fraction || 0, 0), 1) * 100).toFixed(1) + '%'; }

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

function svgIcon(path) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  const p = document.createElementNS(ns, 'path');
  p.setAttribute('d', path);
  svg.appendChild(p);
  return svg;
}
const CHECK_PATH = 'M9 16.2 4.8 12l-1.4 1.4L9 19 21 7l-1.4-1.4z';

function toast(message) {
  const node = $('toast');
  node.textContent = message;
  node.classList.add('show');
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => node.classList.remove('show'), 2800);
}

function when(seconds) {
  return seconds ? new Date(seconds * 1000).toLocaleString() : 'never';
}

function ago(seconds) {
  if (!seconds) return '';
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - seconds);
  if (diff < 60) return 'just now';
  if (diff < 3600) return Math.floor(diff / 60) + ' min ago';
  if (diff < 86400) return Math.floor(diff / 3600) + ' h ago';
  return Math.floor(diff / 86400) + ' d ago';
}

function describeCommand(command) {
  const label = COMMAND_LABELS[command.type] || command.type;
  const args = command.args || {};
  if (command.type === 'set_field') return label + ': ' + args.field;
  if (command.type === 'set_feature') return (FEATURE_LABELS[args.feature] || args.feature) + (args.enabled ? ' on' : ' off');
  return label;
}

// ---------------------------------------------------------------------------------------
// Navigation (hash based, so refresh keeps the page)
// ---------------------------------------------------------------------------------------
function showPage() {
  const page = PAGES.includes(location.hash.slice(1)) ? location.hash.slice(1) : 'overview';
  for (const name of PAGES) $('page-' + name).classList.toggle('hidden', name !== page);
  document.querySelectorAll('.nav-item').forEach((link) => {
    const active = link.dataset.page === page;
    link.classList.toggle('active', active);
    if (active) link.setAttribute('aria-current', 'page'); else link.removeAttribute('aria-current');
  });
  setText('pageTitle', $('page-' + page).dataset.title);
  window.scrollTo({ top: 0 });
}
window.addEventListener('hashchange', showPage);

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
    setText('keyStatus', 'Active key ' + key.prefix + '…, created ' + when(key.createdAt) + '. Last used by the script: ' + when(key.lastUsed) + '.');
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
    renderKey((await api('GET', '/api/me')).key);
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
// Quest progress
// ---------------------------------------------------------------------------------------
// A quest's percentage averages its tasks' own progress, so partly done tasks count;
// the done/left counts are whole tasks
function questStats(quest) {
  const tasks = quest.tasks || [];
  const done = tasks.filter((task) => task.complete).length;
  const fraction = quest.complete ? 1 : (tasks.length ? tasks.reduce((sum, task) => sum + (task.fraction || 0), 0) / tasks.length : 0);
  return { total: tasks.length, done, left: tasks.length - done, fraction };
}

function summarize(quests) {
  const active = quests.active || [];
  const completed = quests.completed || { count: 0, tasks: 0, names: [] };
  const ready = active.filter((quest) => quest.complete).length;

  let tasksDone = completed.tasks;
  let tasksLeft = 0;
  for (const quest of active) {
    const stats = questStats(quest);
    tasksDone += stats.done;
    tasksLeft += stats.left;
  }

  const total = completed.count + active.length;
  const completedCount = completed.count + ready;
  return {
    total,
    completed: completedCount,
    active: active.length,
    remaining: total - completedCount,
    ready,
    tasksDone,
    tasksLeft,
    overall: tasksDone + tasksLeft > 0 ? tasksDone / (tasksDone + tasksLeft) : 0,
  };
}

// Quests already celebrated, per account, so a refresh doesn't replay the animation
function celebratedKey() { return 'denzero:celebrated:' + userId; }

function loadCelebrated() {
  try {
    const raw = localStorage.getItem(celebratedKey());
    return raw ? new Set(JSON.parse(raw)) : null;
  } catch {
    return null;
  }
}

function saveCelebrated(set) {
  try { localStorage.setItem(celebratedKey(), JSON.stringify([...set].slice(-500))); } catch { /* storage full or blocked */ }
}

function celebrate(card, name) {
  card.classList.remove('celebrate');
  void card.offsetWidth;
  card.classList.add('celebrate');
  toast('Quest complete: ' + name);

  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const rect = card.getBoundingClientRect();
  const layer = $('confetti');
  for (let i = 0; i < 36; i += 1) {
    const piece = document.createElement('i');
    const angle = Math.random() * Math.PI * 2;
    const distance = 80 + Math.random() * 160;
    piece.style.setProperty('--x', (rect.left + rect.width / 2) + 'px');
    piece.style.setProperty('--y', (rect.top + 40) + 'px');
    piece.style.setProperty('--dx', Math.cos(angle) * distance + 'px');
    piece.style.setProperty('--dy', Math.sin(angle) * distance + 120 + 'px');
    piece.style.setProperty('--r', (Math.random() * 720 - 360) + 'deg');
    piece.style.setProperty('--c', CONFETTI_COLORS[i % CONFETTI_COLORS.length]);
    layer.appendChild(piece);
    setTimeout(() => piece.remove(), 1300);
  }
}

function renderQuestSummary(summary) {
  setText('mTotal', String(summary.total));
  setText('mCompleted', String(summary.completed));
  setText('mActive', String(summary.active));
  setText('mRemaining', String(summary.remaining));
  setText('mTasksDone', fmt(summary.tasksDone));
  setText('mTasksLeft', fmt(summary.tasksLeft));
  setText('overallPercent', pct(summary.overall));
  $('ringValue').style.strokeDashoffset = String(RING_CIRCUMFERENCE * (1 - summary.overall));

  setText('overviewQuestPercent', pct(summary.overall));
  setWidth('overviewQuestBar', summary.overall);

  const badge = $('navQuestBadge');
  badge.textContent = String(summary.ready);
  badge.title = summary.ready + ' quest(s) ready to hand in';
  badge.classList.toggle('hidden', summary.ready === 0);
}

function questCard(quest, stats, state, justDoneTasks) {
  const card = el('article', null, 'card quest' + (state !== 'progress' ? ' is-complete' : '') + (state === 'done' ? ' handed-in' : ''));
  card.dataset.quest = quest.id;

  const top = el('div', null, 'quest-top');
  const titleBox = el('div');
  titleBox.appendChild(el('div', quest.name, 'quest-name'));
  const meta = el('div', null, 'quest-meta');
  if (quest.npc) meta.appendChild(el('span', quest.npc, 'tag'));
  if (quest.repeatable) meta.appendChild(el('span', 'Repeatable', 'tag'));
  titleBox.appendChild(meta);
  top.appendChild(titleBox);

  const badgeText = { progress: 'In progress', ready: 'Ready to hand in', done: 'Completed' }[state];
  top.appendChild(el('span', badgeText, 'badge badge-' + state));
  card.appendChild(top);

  if (state === 'done') {
    card.appendChild(el('div', 'Handed in. All tasks done.', 'quest-counts'));
    return card;
  }

  const progress = el('div', null, 'quest-progress');
  const meter = el('div', null, 'meter');
  const fill = el('div');
  fill.style.width = (stats.fraction * 100).toFixed(1) + '%';
  meter.appendChild(fill);
  progress.appendChild(meter);
  progress.appendChild(el('span', pct(stats.fraction), 'quest-percent'));
  card.appendChild(progress);

  const counts = el('div', null, 'quest-counts');
  for (const [label, value] of [['Tasks', stats.total], ['Done', stats.done], ['Left', stats.left]]) {
    const item = el('span', label + ' ');
    item.appendChild(el('b', String(value)));
    counts.appendChild(item);
  }
  card.appendChild(counts);

  const list = el('ul', null, 'tasks');
  quest.tasks.forEach((task, index) => {
    const item = el('li', null, 'task' + (task.complete ? ' complete' : '') + (justDoneTasks.has(index) ? ' just-done' : ''));
    const icon = el('span', null, 'task-icon');
    icon.appendChild(svgIcon(CHECK_PATH));
    item.appendChild(icon);

    const body = el('div');
    body.appendChild(el('div', task.text, 'task-text'));
    if (typeof task.goal === 'number' && typeof task.done === 'number') {
      const numbers = el('div', null, 'task-numbers');
      numbers.appendChild(el('span', compact(Math.min(task.done, task.goal)) + ' / ' + compact(task.goal)));
      if (!task.complete) {
        const mini = el('div', null, 'meter');
        const miniFill = el('div');
        miniFill.style.width = ((task.fraction || 0) * 100).toFixed(1) + '%';
        mini.appendChild(miniFill);
        numbers.appendChild(mini);
      }
      body.appendChild(numbers);
    }
    item.appendChild(body);
    list.appendChild(item);
  });
  card.appendChild(list);
  return card;
}

function renderQuests(quests, live, updatedAt) {
  lastQuests = quests;
  const listNode = $('questList');

  if (!quests) {
    renderQuests.signature = null;
    clear(listNode);
    renderQuestSummary(summarize({ active: [], completed: { count: 0, tasks: 0, names: [] } }));
    setText('questSource', 'No quest data yet. Connect the script to see your quests.');
    $('questEmpty').classList.add('hidden');
    return;
  }

  setText('questSource', live ? 'Live from the script.' : 'Saved progress from ' + ago(updatedAt) + '. The script is offline, so this updates when it reconnects.');

  // The page polls every 1.5 s; only rebuild when the quests or the filter changed
  const signature = JSON.stringify(quests) + '#' + questFilter;
  if (signature === renderQuests.signature) return;
  renderQuests.signature = signature;

  const summary = summarize(quests);
  renderQuestSummary(summary);

  const active = quests.active || [];
  const completedNames = (quests.completed && quests.completed.names) || [];
  setText('countAll', String(active.length + completedNames.length));
  setText('countProgress', String(active.length - summary.ready));
  setText('countReady', String(summary.ready));
  setText('countDone', String(quests.completed ? quests.completed.count : 0));

  // Celebrations: first visit records what's already complete without animating it
  const celebrated = loadCelebrated();
  const firstVisit = celebrated === null;
  const seen = celebrated || new Set();
  const toCelebrate = [];

  const entries = [];
  for (const quest of active) {
    const stats = questStats(quest);
    const state = quest.complete ? 'ready' : 'progress';

    const before = previousTaskState.get(quest.id);
    const justDone = new Set();
    if (before) quest.tasks.forEach((task, index) => { if (task.complete && before[index] === false) justDone.add(index); });
    previousTaskState.set(quest.id, quest.tasks.map((task) => !!task.complete));

    if (quest.complete && !seen.has(quest.id)) {
      seen.add(quest.id);
      if (!firstVisit) toCelebrate.push(quest);
    }
    entries.push({ quest, stats, state, justDone });
  }
  for (const done of completedNames) {
    if (!seen.has(done.id)) seen.add(done.id); // handed in while away: no animation
    entries.push({ quest: { ...done, tasks: [] }, stats: { total: 0, done: 0, left: 0, fraction: 1 }, state: 'done', justDone: new Set() });
  }
  saveCelebrated(seen);

  // Newest handed-in quests first among completed ones
  const order = { progress: 0, ready: 1, done: 2 };
  entries.sort((a, b) => order[a.state] - order[b.state]);

  const visible = entries.filter(({ state }) => questFilter === 'all' || questFilter === state);
  const shownBefore = renderQuests.shown || new Set();
  const shownNow = new Set();
  clear(listNode);
  const cards = new Map();
  for (const entry of visible) {
    const card = questCard(entry.quest, entry.stats, entry.state, entry.justDone);
    const key = entry.state + ':' + entry.quest.id;
    if (!shownBefore.has(key)) card.classList.add('enter');
    shownNow.add(key);
    cards.set(entry.quest.id, card);
    listNode.appendChild(card);
  }
  renderQuests.shown = shownNow;

  const emptyText = {
    all: 'No quests yet.',
    progress: 'Nothing in progress.',
    ready: 'No quests waiting to be handed in.',
    done: 'No completed quests yet.',
  }[questFilter];
  setText('questEmpty', emptyText);
  $('questEmpty').classList.toggle('hidden', visible.length > 0);

  for (const quest of toCelebrate) {
    const card = cards.get(quest.id);
    if (card) celebrate(card, quest.name);
    else toast('Quest complete: ' + quest.name);
  }
}

document.querySelectorAll('.seg').forEach((button) => {
  button.addEventListener('click', () => {
    questFilter = button.dataset.filter;
    document.querySelectorAll('.seg').forEach((other) => {
      other.classList.toggle('active', other === button);
      other.setAttribute('aria-selected', String(other === button));
    });
    if (lastQuests) renderQuests(lastQuests, renderQuests.live, renderQuests.updatedAt);
  });
});

// ---------------------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------------------
function render(status) {
  const state = status.state;
  const online = status.agent && status.agent.online;
  const onlineText = online ? 'Script connected' : 'Script offline';
  setDot('agentDot', 'agentText', online ? 'ok' : 'bad', onlineText);
  setDot('agentDotTop', 'agentTextTop', online ? 'ok' : 'bad', online ? 'Connected' : 'Offline');

  document.querySelectorAll('[data-command], #fieldButton, #features input').forEach((node) => { node.disabled = !online; });
  renderCommands(status.commands || []);

  renderQuests.live = status.questsLive;
  renderQuests.updatedAt = status.questsUpdatedAt;
  renderQuests(status.quests, status.questsLive, status.questsUpdatedAt);

  if (!state || state.error) {
    setDot('runDot', 'runText', 'warn', state && state.error ? state.error : 'No data yet');
    return;
  }

  if (state.paused) setDot('runDot', 'runText', 'warn', 'Paused');
  else if (state.automation) setDot('runDot', 'runText', 'ok', 'Running');
  else setDot('runDot', 'runText', '', 'Nothing enabled');

  setText('task', state.task);
  const farming = state.farmingField ? state.farmingField + (state.farmingActive ? '' : ' (paused for a task)') : 'not farming';
  setText('farmingField', farming);
  setText('farmingFieldControl', farming);
  setText('selectedField', state.selectedField || 'none selected');
  renderFieldSelect(state);

  setText('honey', fmt(state.honey));
  setText('gained', state.session && state.session.gained != null ? '+' + fmt(state.session.gained) + ' this session' : 'Session starting');
  setText('rate', state.session && state.session.perHour != null ? fmt(state.session.perHour) : '-');
  setText('sessionTime', state.session ? state.session.minutes + ' min running' : '-');
  setText('pollen', compact(state.pollen) + ' / ' + compact(state.capacity));
  setWidth('pollenBar', state.capacity > 0 ? state.pollen / state.capacity : 0);
  setText('conversion', describeConversion(state.conversion));

  setText('activeTask', state.activeTask || 'nothing');
  const queue = $('queue');
  clear(queue);
  for (const item of state.queue || []) queue.appendChild(el('li', item.name + ' (waiting ' + item.waited + 's)'));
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
    setWidth('goalBar', 0);
  } else {
    setText('goalTitle', goal.title);
    if (goal.free) {
      setText('goalNeed', 'Free action, runs next');
      setWidth('goalBar', 1);
    } else {
      const need = goal.need || 0;
      setText('goalNeed', need > 0 ? 'Needs ' + fmt(need) + ' more honey (costs ' + fmt(goal.honey) + ')' : 'Affordable: buying on the next pass');
      setWidth('goalBar', goal.honey > 0 ? (state.honey || 0) / goal.honey : 1);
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
  if ((state.planters || []).length === 0) {
    const row = el('tr');
    const cell = el('td', 'No planters out.', 'muted');
    cell.colSpan = 3;
    row.appendChild(cell);
    body.appendChild(row);
  }
  setText('planterNote', 'Limit ' + state.planterLimit + ', harvest at ' + state.planterGrowth + '%.');
}

function renderFeatures(features) {
  const container = $('features');
  if (!container.dataset.built) {
    for (const key of Object.keys(FEATURE_LABELS)) {
      const label = el('label', null, 'switch');
      label.appendChild(el('span', FEATURE_LABELS[key]));
      const box = document.createElement('input');
      box.type = 'checkbox';
      box.dataset.feature = key;
      box.addEventListener('change', () => sendCommand('set_feature', { feature: key, enabled: box.checked }));
      label.appendChild(box);
      label.appendChild(el('span', null, 'track'));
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
    setDot('agentDot', 'agentText', 'bad', 'Website unreachable, retrying');
    setDot('agentDotTop', 'agentTextTop', 'bad', 'Retrying');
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
  if (location.search) history.replaceState(null, '', '/' + location.hash);

  try {
    const me = await api('GET', '/api/me');
    csrf = me.csrf;
    userId = me.user.id;
    renderAccount(me);
    $('login').classList.add('hidden');
    $('app').classList.remove('hidden');
    showPage();
    poll();
  } catch (error) {
    showLogin(failed ? 'Discord login didn\'t complete. Try again.' : (error.status === 401 ? '' : 'Website error: ' + error.message));
  }
}

start();
