const listView = document.getElementById('list-view');
const threadView = document.getElementById('thread-view');
const sessionList = document.getElementById('session-list');
const statusEl = document.getElementById('sync-status');
const threadTitle = document.getElementById('thread-title');
const threadMeta = document.getElementById('thread-meta');
const threadMessages = document.getElementById('thread-messages');
const refreshButton = document.getElementById('refresh');
const backButton = document.getElementById('back');

let sessions = [];
let currentId = null;
let listTimer = null;
let threadTimer = null;
let loadingThread = false;

const escapeText = (value) => (typeof value === 'string' ? value : '');

async function api(path) {
  const response = await fetch(path, { headers: { Accept: 'application/json' }, cache: 'no-store' });
  if (!response.ok) {
    const data = await response.json().catch(() => ({}));
    throw new Error(data.error || `HTTP ${response.status}`);
  }
  return response.json();
}

function formatTime(ms) {
  if (!Number.isFinite(Number(ms)) || Number(ms) <= 0) return 'unknown time';
  return new Date(Number(ms)).toLocaleString([], { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}

function repoLabel(session) {
  return session.repoName || session.repo || 'psi';
}

function renderList() {
  sessionList.replaceChildren();
  if (sessions.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'empty';
    empty.textContent = 'No synced chats yet. Keep Psi Code open on your Mac so it can sync.';
    sessionList.appendChild(empty);
    statusEl.textContent = 'Cloud history is ready and waiting for desktop sync.';
    return;
  }
  const running = sessions.filter((session) => session.running).length;
  statusEl.textContent = `${sessions.length} synced chat${sessions.length === 1 ? '' : 's'}${running ? ` · ${running} running` : ''} · read-only cloud history`;
  for (const session of sessions) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = `session-card${session.running ? ' running' : ''}`;
    button.dataset.sessionId = session.id;

    const top = document.createElement('div');
    top.className = 'session-card-top';
    const title = document.createElement('div');
    title.className = 'session-title';
    title.textContent = escapeText(session.title) || 'Untitled chat';
    const repo = document.createElement('div');
    repo.className = 'session-repo';
    repo.textContent = repoLabel(session);
    top.append(title, repo);

    const meta = document.createElement('div');
    meta.className = 'session-meta';
    const messages = document.createElement('span');
    messages.textContent = `${session.messageCount || 0} message${session.messageCount === 1 ? '' : 's'}`;
    if (session.running) {
      const live = document.createElement('span');
      live.className = 'running-label';
      live.textContent = session.activeSubagents > 0 ? `Running · ${session.activeSubagents} agent${session.activeSubagents === 1 ? '' : 's'}` : 'Running';
      meta.append(live);
    }
    const synced = document.createElement('span');
    synced.textContent = `Synced ${formatTime(session.syncedAt)}`;
    meta.append(messages, synced);

    button.append(top, meta);
    button.addEventListener('click', () => openSession(session.id));
    sessionList.appendChild(button);
  }
}

async function loadList() {
  try {
    const data = await api('/cloud/api/sessions');
    sessions = Array.isArray(data.sessions) ? data.sessions : [];
    renderList();
  } catch (error) {
    statusEl.textContent = `Could not load cloud chats: ${error.message}`;
  }
}

function setCurrentSession(id) {
  currentId = id;
  if (id) {
    history.replaceState(null, '', `#session=${encodeURIComponent(id)}`);
    listView.hidden = true;
    threadView.hidden = false;
  } else {
    history.replaceState(null, '', location.pathname);
    threadView.hidden = true;
    listView.hidden = false;
    threadTitle.textContent = 'Chat';
    threadMeta.textContent = '';
    threadMessages.replaceChildren();
  }
}

function appendMessage(message, index, total) {
  if (!message || typeof message !== 'object') return;
  const role = message.role === 'user' ? 'user' : 'assistant';
  const row = document.createElement('div');
  row.className = `message-row ${role}`;

  const label = document.createElement('div');
  label.className = 'message-label';
  label.textContent = role === 'user' ? 'You' : 'Psi Code';

  const bubble = document.createElement('div');
  bubble.className = 'bubble';
  let text = escapeText(message.text);
  if (!text && Array.isArray(message.questionAnswers) && message.questionAnswers.length) {
    text = message.questionAnswers.map((item) => `${item.question}\n${item.answer}`).join('\n\n');
  }
  if (!text && role === 'assistant') {
    text = 'Working…';
    bubble.classList.add('muted');
  }
  bubble.textContent = text;

  row.append(label, bubble);
  threadMessages.appendChild(row);
}

function renderThread(session) {
  threadTitle.textContent = escapeText(session.title) || 'Untitled chat';
  threadMeta.textContent = `${repoLabel(session)} · ${Array.isArray(session.messages) ? session.messages.length : 0} messages · Synced ${formatTime(session.syncedAt)}`;
  threadMessages.replaceChildren();
  const messages = Array.isArray(session.messages) ? session.messages : [];
  messages.forEach((message, index) => appendMessage(message, index, messages.length));
  if (messages.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'empty';
    empty.textContent = 'This chat has no messages yet.';
    threadMessages.appendChild(empty);
  }
}

async function loadThread(id) {
  if (loadingThread) return;
  loadingThread = true;
  try {
    const data = await api(`/cloud/api/sessions/${encodeURIComponent(id)}`);
    if (id !== currentId) return;
    renderThread(data.session || {});
  } catch (error) {
    threadMeta.textContent = `Could not load this chat: ${error.message}`;
  } finally {
    loadingThread = false;
  }
}

async function openSession(id) {
  if (!id) return;
  setCurrentSession(id);
  const summary = sessions.find((session) => session.id === id) || { id, title: 'Chat', messages: [], syncedAt: 0 };
  renderThread(summary);
  await loadThread(id);
}

function stopTimers() {
  if (listTimer) clearInterval(listTimer);
  if (threadTimer) clearInterval(threadTimer);
  listTimer = null;
  threadTimer = null;
}

function startTimers() {
  stopTimers();
  listTimer = setInterval(loadList, 10000);
  threadTimer = setInterval(() => { if (currentId) void loadThread(currentId); }, 2500);
}

backButton.addEventListener('click', () => {
  setCurrentSession(null);
  void loadList();
});
refreshButton.addEventListener('click', () => {
  void loadList();
  if (currentId) void loadThread(currentId);
});

const hash = new URLSearchParams(location.hash.slice(1));
const initialSession = hash.get('session');
await loadList();
if (initialSession && sessionStorage.getItem('psi-cloud-opened') !== initialSession) {
  sessionStorage.setItem('psi-cloud-opened', initialSession);
  await openSession(initialSession);
} else {
  setCurrentSession(null);
}
startTimers();
