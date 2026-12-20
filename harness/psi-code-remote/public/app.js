(() => {
  const $ = (id) => document.getElementById(id);
  const sessionListEl = $('session-list');
  const titleEl = $('chat-title');
  const engineStateEl = $('engine-state');
  const activityEl = $('chat-activity');
  const messagesEl = $('messages');
  const composerEl = $('composer');
  const promptEl = $('prompt');
  const sendEl = $('send');
  const newChatEl = $('new-chat');
  const modeLabelEl = $('mode-label');
  const modalEl = $('permission-modal');
  const permissionToolEl = $('permission-tool');
  const permissionDetailEl = $('permission-detail');
  const allowEl = $('allow');
  const denyEl = $('deny');

  const state = {
    sessions: [],
    activeId: null,
    active: null,
    es: null,
    lastSeq: 0,
    permission: null,
    engineReady: false,
    creating: false,
    sending: false,
    mode: 'Ask',
  };

  async function api(path, options) {
    const res = await fetch(path, options);
    let data = {};
    try { data = await res.json(); } catch {}
    if (!res.ok) throw new Error(data.error || `${res.status} ${res.statusText}`);
    return data;
  }

  function titleFor(text) {
    const clean = text.replace(/\s+/g, ' ').trim();
    return clean.length > 46 ? `${clean.slice(0, 46)}…` : clean;
  }

  function sessionSummary(id) {
    return state.sessions.find((session) => session.id === id);
  }

  function syncSummary() {
    if (!state.active) return;
    const summary = sessionSummary(state.activeId);
    if (!summary) return;
    summary.title = state.active.title;
    summary.busy = state.active.busy;
    summary.updatedAt = state.active.updatedAt || summary.updatedAt;
  }

  function renderSessionList() {
    sessionListEl.replaceChildren();
    if (!state.sessions.length) {
      const empty = document.createElement('div');
      empty.className = 'sessions-empty';
      empty.textContent = 'No remote chats yet';
      sessionListEl.appendChild(empty);
      return;
    }
    for (const session of state.sessions) {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = `session-item${session.id === state.activeId ? ' active' : ''}`;
      button.title = session.title;
      button.addEventListener('click', () => selectSession(session.id));
      if (session.busy) {
        const spinner = document.createElement('span');
        spinner.className = 'session-spinner';
        spinner.setAttribute('aria-label', 'Working');
        button.appendChild(spinner);
      } else {
        const dot = document.createElement('span');
        dot.className = 'session-status';
        button.appendChild(dot);
      }
      const title = document.createElement('span');
      title.className = 'session-title';
      title.textContent = session.title || 'Remote chat';
      button.appendChild(title);
      sessionListEl.appendChild(button);
    }
  }

  function renderHeader() {
    if (!state.active) return;
    titleEl.textContent = state.active.title || 'Remote chat';
    const workingTools = state.active.messages
      .filter((message) => message.role === 'assistant' && message.working)
      .flatMap((message) => message.tools || [])
      .filter((tool) => tool.status !== 'completed' && tool.status !== 'failed');
    const latest = workingTools[workingTools.length - 1];
    if (state.active.busy) {
      activityEl.className = 'chat-activity working';
      activityEl.textContent = latest?.title ? `Working · ${latest.title}` : 'Working';
    } else {
      activityEl.className = 'chat-activity';
      activityEl.textContent = state.active.messages.length ? 'Ready' : '';
    }
    composerEl.classList.toggle('working', state.active.busy);
    sendEl.setAttribute('aria-label', state.active.busy ? 'Stop' : 'Send');
    sendEl.disabled = !state.active.busy && !promptEl.value.trim();
    promptEl.disabled = false;
    engineStateEl.textContent = state.engineReady ? 'Engine ready' : 'Starting engine';
    modeLabelEl.textContent = state.mode;
  }

  function makeToolRow(tool) {
    const status = tool.status === 'completed' ? 'done' : (tool.status === 'failed' ? 'failed' : 'working');
    const row = document.createElement('div');
    row.className = `tool-row ${status}`;
    const dot = document.createElement('span');
    dot.className = 'tool-dot';
    row.appendChild(dot);
    const name = document.createElement('span');
    name.className = 'tool-name';
    name.textContent = tool.title || tool.kind || 'tool';
    row.appendChild(name);
    const stateLabel = document.createElement('span');
    stateLabel.className = 'tool-state';
    stateLabel.textContent = status === 'working' ? 'working' : status;
    row.appendChild(stateLabel);
    return row;
  }

  function renderMessages(scroll = true) {
    if (!state.active) return;
    const atBottom = messagesEl.scrollHeight - messagesEl.scrollTop - messagesEl.clientHeight < 90;
    messagesEl.replaceChildren();
    if (!state.active.messages.length) {
      const empty = document.createElement('div');
      empty.className = 'empty-state';
      const mark = document.createElement('div');
      mark.className = 'empty-mark';
      mark.innerHTML = '<span></span>';
      const heading = document.createElement('h2');
      heading.textContent = 'Take Psi Code with you';
      const copy = document.createElement('p');
      copy.textContent = 'Start a chat here and it runs on the real harness on your Mac, in the Psi repository. Tool approvals show up on this screen.';
      empty.append(mark, heading, copy);
      messagesEl.appendChild(empty);
    } else {
      for (const message of state.active.messages) {
        const row = document.createElement('div');
        row.className = `message ${message.role}`;
        if (message.role === 'user') {
          const bubble = document.createElement('div');
          bubble.className = 'user-bubble';
          bubble.textContent = message.text;
          row.appendChild(bubble);
        } else if (message.role === 'error') {
          const bubble = document.createElement('div');
          bubble.className = 'error-bubble';
          bubble.textContent = message.text;
          row.appendChild(bubble);
        } else {
          const wrap = document.createElement('div');
          wrap.className = 'assistant-wrap';
          if (message.tools && message.tools.length) {
            const activity = document.createElement('div');
            activity.className = 'activity';
            const label = document.createElement('div');
            label.className = 'activity-title';
            label.textContent = `Activity · ${message.tools.length}`;
            activity.appendChild(label);
            for (const tool of message.tools) activity.appendChild(makeToolRow(tool));
            wrap.appendChild(activity);
          }
          if (message.text) {
            const text = document.createElement('div');
            text.className = 'assistant-text';
            text.textContent = message.text;
            wrap.appendChild(text);
          } else if (message.working) {
            const meta = document.createElement('div');
            meta.className = 'assistant-meta';
            meta.textContent = 'Thinking…';
            wrap.appendChild(meta);
          }
          row.appendChild(wrap);
        }
        messagesEl.appendChild(row);
      }
    }
    if (scroll && atBottom) messagesEl.scrollTop = messagesEl.scrollHeight;
  }

  function resetActive() {
    if (state.es) { state.es.close(); state.es = null; }
    state.lastSeq = 0;
    state.permission = null;
    modalEl.hidden = true;
    const summary = sessionSummary(state.activeId);
    state.active = {
      title: summary?.title || 'Remote chat',
      busy: Boolean(summary?.busy),
      updatedAt: Date.now(),
      messages: [],
    };
    // A replayed log can be large; keep memory bounded to the newest 2500 events.
    state.active.eventCount = 0;
    state.active.maxEvents = 2500;
    renderMessages(false);
  }

  function findAssistant(turnId) {
    let message = state.active.messages.find((entry) => entry.role === 'assistant' && entry.id === turnId);
    if (!message) {
      message = { role: 'assistant', id: turnId, text: '', tools: [], working: true };
      state.active.messages.push(message);
    }
    return message;
  }

  function addTool(turnId, update) {
    const message = findAssistant(turnId);
    const id = update.toolCallId;
    if (!id) return;
    let tool = message.tools.find((entry) => entry.id === id);
    if (!tool) {
      tool = { id };
      message.tools.push(tool);
    }
    Object.assign(tool, update);
    tool.id = id;
  }

  function handleEvent(event) {
    if (event.seq <= state.lastSeq) return;
    state.lastSeq = event.seq;
    if (!state.active) return;
    switch (event.type) {
      case 'title': {
        state.active.title = event.title;
        const summary = sessionSummary(state.activeId);
        if (summary) summary.title = event.title;
        break;
      }
      case 'user': {
        if (!state.active.messages.some((m) => m.role === 'user' && m.turnId === event.turnId)) {
          state.active.messages.push({ role: 'user', turnId: event.turnId, text: event.text });
        }
        break;
      }
      case 'turn_started': {
        state.active.busy = true;
        state.active.updatedAt = event.ts;
        findAssistant(event.turnId);
        break;
      }
      case 'assistant_delta': {
        const message = findAssistant(event.turnId);
        message.text += event.text;
        break;
      }
      case 'tool': {
        addTool(event.turnId, event.update || {});
        break;
      }
      case 'turn_done': {
        state.active.busy = false;
        state.active.updatedAt = event.ts;
        const message = findAssistant(event.turnId);
        message.working = false;
        for (const tool of message.tools) {
          if (tool.status !== 'failed') tool.status = 'completed';
        }
        break;
      }
      case 'error': {
        state.active.busy = false;
        state.active.updatedAt = event.ts;
        const message = findAssistant(event.turnId);
        message.working = false;
        state.active.messages.push({ role: 'error', text: event.message || 'The engine reported an error.' });
        break;
      }
      case 'permission': {
        state.permission = event.permission;
        showPermission(event.permission);
        break;
      }
      case 'permission_resolved': {
        if (state.permission && state.permission.id === event.permissionId) {
          state.permission = null;
          modalEl.hidden = true;
          permissionDetailEl.textContent = '';
        }
        break;
      }
      default:
        break;
    }
    syncSummary();
    renderSessionList();
    renderHeader();
    renderMessages();
  }

  function openEvents() {
    if (state.es) state.es.close();
    const id = state.activeId;
    if (!id) return;
    const es = new EventSource(`/api/sessions/${encodeURIComponent(id)}/events?since=0`);
    state.es = es;
    es.onopen = () => { state.engineReady = true; renderHeader(); };
    es.onmessage = (message) => {
      try { handleEvent(JSON.parse(message.data)); } catch {}
    };
    es.onerror = () => {
      activityEl.className = 'chat-activity';
      activityEl.textContent = 'Reconnecting…';
    };
  }

  function selectSession(id) {
    if (state.activeId === id) return;
    state.activeId = id;
    resetActive();
    renderSessionList();
    renderHeader();
    renderMessages(false);
    openEvents();
  }

  async function createSession() {
    if (state.creating) return;
    state.creating = true;
    newChatEl.disabled = true;
    engineStateEl.textContent = 'Starting engine';
    activityEl.className = 'chat-activity working';
    activityEl.textContent = 'Starting';
    try {
      const summary = await api('/api/sessions', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' });
      state.engineReady = true;
      state.sessions.unshift(summary);
      state.activeId = null;
      selectSession(summary.id);
    } catch (error) {
      const message = document.createElement('div');
      message.className = 'message error';
      const bubble = document.createElement('div');
      bubble.className = 'error-bubble';
      bubble.textContent = `Could not start a session: ${error.message}`;
      message.appendChild(bubble);
      messagesEl.replaceChildren(message);
      engineStateEl.textContent = 'Engine unavailable';
    } finally {
      state.creating = false;
      newChatEl.disabled = false;
      renderHeader();
    }
  }

  async function refreshSessions() {
    try {
      const data = await api('/api/sessions');
      state.sessions = data.sessions;
      state.engineReady = Boolean(data.ready) || Boolean(state.active);
      renderSessionList();
      renderHeader();
    } catch {}
  }

  function showPermission(permission) {
    state.permission = permission;
    const tool = permission.toolCall || {};
    permissionToolEl.textContent = tool.title || (tool.rawInput && JSON.stringify(tool.rawInput).slice(0, 300)) || 'A tool wants to run.';
    let detail = '';
    try { detail = JSON.stringify(tool.rawInput ?? {}, null, 2); } catch { detail = ''; }
    permissionDetailEl.textContent = detail;
    allowEl.disabled = false;
    denyEl.disabled = false;
    modalEl.hidden = false;
    allowEl.focus();
  }

  async function answerPermission(allow) {
    if (!state.permission || !state.activeId) return;
    const permission = state.permission;
    allowEl.disabled = true;
    denyEl.disabled = true;
    try {
      await api(`/api/sessions/${encodeURIComponent(state.activeId)}/permissions/${encodeURIComponent(permission.id)}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ allow }),
      });
      state.permission = null;
      modalEl.hidden = true;
    } catch (error) {
      permissionToolEl.textContent = `Could not answer: ${error.message}`;
      allowEl.disabled = false;
      denyEl.disabled = false;
    }
  }

  function resizePrompt() {
    promptEl.style.height = 'auto';
    promptEl.style.height = `${Math.min(promptEl.scrollHeight, 160)}px`;
  }

  async function sendPrompt() {
    if (!state.active) return;
    const text = promptEl.value.trim();
    if (!text || state.active.busy || state.sending) return;
    state.sending = true;
    promptEl.value = '';
    resizePrompt();
    try {
      await api(`/api/sessions/${encodeURIComponent(state.activeId)}/prompt`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text }),
      });
    } catch (error) {
      const message = document.createElement('div');
      message.className = 'message error';
      const bubble = document.createElement('div');
      bubble.className = 'error-bubble';
      bubble.textContent = error.message;
      message.appendChild(bubble);
      messagesEl.appendChild(message);
      messagesEl.scrollTop = messagesEl.scrollHeight;
      promptEl.value = text;
      resizePrompt();
    } finally {
      state.sending = false;
      renderHeader();
    }
  }

  promptEl.addEventListener('input', () => { resizePrompt(); renderHeader(); });
  promptEl.addEventListener('keydown', (event) => {
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
      event.preventDefault();
      if (state.active?.busy) return;
      void sendPrompt();
    }
  });
  composerEl.addEventListener('submit', (event) => {
    event.preventDefault();
    if (state.active?.busy) {
      void api(`/api/sessions/${encodeURIComponent(state.activeId)}/cancel`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' }).catch(() => {});
    } else {
      void sendPrompt();
    }
  });
  newChatEl.addEventListener('click', () => { void createSession(); });
  allowEl.addEventListener('click', () => { void answerPermission(true); });
  denyEl.addEventListener('click', () => { void answerPermission(false); });
  modalEl.addEventListener('click', (event) => { if (event.target === modalEl) { /* keep modal until answered */ } });

  window.addEventListener('resize', () => { renderHeader(); });

  async function init() {
    try {
      const data = await api('/api/sessions');
      state.sessions = data.sessions;
      state.engineReady = Boolean(data.ready);
      renderSessionList();
      if (state.sessions.length) {
        state.activeId = null;
        selectSession(state.sessions[0].id);
      } else {
        await createSession();
      }
    } catch (error) {
      engineStateEl.textContent = 'Connection problem';
      const message = document.createElement('div');
      message.className = 'message error';
      const bubble = document.createElement('div');
      bubble.className = 'error-bubble';
      bubble.textContent = error.message;
      message.appendChild(bubble);
      messagesEl.replaceChildren(message);
    }
    setInterval(() => { void refreshSessions(); }, 7000);
  }

  void init();
})();
