#!/usr/bin/env node
import http from 'node:http';
import { spawn } from 'node:child_process';
import { createPublicKey, randomUUID, verify as verifySignature } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline';

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = process.env.PSI_REPO || resolve(HERE, '..', '..');
const PORT = Number(process.env.PSI_REMOTE_PORT || 8788);
const ALLOWED_EMAIL = process.env.PSI_REMOTE_EMAIL || 'owner@example.com';
const PERMISSION_MODE = process.env.PSI_REMOTE_MODE === 'auto' ? 'auto' : 'ask';
const ACCESS_TEAM_DOMAIN = process.env.PSI_REMOTE_ACCESS_TEAM_DOMAIN || 'https://your-team.cloudflareaccess.com';
const ACCESS_AUD = process.env.PSI_REMOTE_ACCESS_AUD || '922b5cc13063beaef0befbb19680849298acd80a5c68af1fe9fb7adf47f5bd10';
const ACCESS_EMAIL = (process.env.PSI_REMOTE_EMAIL || 'owner@example.com').toLowerCase();
const DSH_BIN = process.env.PSI_HARNESS_BIN || process.env.DSH_BIN
  || ['/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh',
      '/Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness'].find((p) => existsSync(p));
const HOME = homedir();
const DSH_HOME = process.env.PSI_REMOTE_DSH_HOME || join(HOME, 'Library', 'Application Support', 'Psi Code', 'dsh-remote');

function readSecret(file) {
  try {
    for (const line of readFileSync(join(REPO, file), 'utf8').split(/\r?\n/)) {
      if (line.startsWith('PSI_API_KEY=')) return line.slice('PSI_API_KEY='.length).trim().replace(/^["']|["']$/g, '');
    }
  } catch {}
  return '';
}
const API_KEY = process.env.DEEPSEEK_API_KEY || process.env.PSI_API_KEY || readSecret('.env');

if (!DSH_BIN) { console.error('DeepSeek Harness CLI not found'); process.exit(1); }
if (!API_KEY) { console.error('No DeepSeek API key found'); process.exit(1); }
if (!existsSync(join(REPO, 'app-layer', 'macos', 'psi-code'))) {
  console.error(`Psi repo not found at ${REPO}`);
  process.exit(1);
}
mkdirSync(DSH_HOME, { recursive: true });
mkdirSync(join(HOME, '.psi', 'mcp'), { recursive: true });

function mcpServers() {
  const npx = existsSync('/opt/homebrew/bin/npx') ? '/opt/homebrew/bin/npx' : 'npx';
  const node = existsSync('/opt/homebrew/bin/node') ? '/opt/homebrew/bin/node' : 'node';
  const servers = [
    { name: 'filesystem', command: npx, args: ['-y', '@modelcontextprotocol/server-filesystem', REPO], env: [] },
    { name: 'memory', command: npx, args: ['-y', '@modelcontextprotocol/server-memory'], env: [{ name: 'MEMORY_FILE_PATH', value: join(HOME, '.psi', 'mcp', 'memory.json') }] },
    { name: 'thinking', command: npx, args: ['-y', '@modelcontextprotocol/server-sequential-thinking'], env: [] },
  ];
  const knowledge = join(REPO, 'harness', 'psi-knowledge-mcp', 'index.js');
  if (existsSync(knowledge)) servers.push({ name: 'knowledge', command: node, args: [knowledge], env: [] });
  return servers;
}

class Engine {
  constructor(mode, onUpdate, onPermission) {
    this.mode = mode;
    this.onUpdate = onUpdate;
    this.onPermission = onPermission;
    this.pending = new Map();
    this.tools = new Map();
    this.nextId = 1;
    this.child = null;
    this.ready = null;
  }

  async ensure() {
    if (this.ready) return this.ready;
    this.ready = this.start().catch((error) => {
      this.ready = null;
      throw error;
    });
    return this.ready;
  }

  async start() {
    const env = { ...process.env };
    for (const key of Object.keys(env)) {
      if (key.endsWith('_API_KEY') || key.endsWith('_TOKEN') || key.endsWith('_SECRET') || key.startsWith('DSH_')) delete env[key];
    }
    Object.assign(env, {
      DSH_HOME,
      DEEPSEEK_API_KEY: API_KEY,
      DSH_PERMISSION_MODE: this.mode === 'auto' ? 'danger-full-access' : 'workspace-write',
      PATH: `/opt/homebrew/bin:/usr/local/bin:${env.PATH || ''}`,
    });
    this.child = spawn(DSH_BIN, ['--profile', 'acp'], {
      cwd: REPO,
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    this.child.on('exit', (code, signal) => {
      this.ready = null;
      for (const pending of this.pending.values()) pending.reject(new Error(`engine exited (${code ?? signal})`));
      this.pending.clear();
      this.child = null;
    });
    this.child.on('error', (error) => console.error('engine spawn error:', error.message));
    createInterface({ input: this.child.stderr }).on('line', (line) => {
      if (line.trim() && !line.includes('DEEPSEEK_API_KEY')) console.error('[dsh]', line);
    });
    const lines = createInterface({ input: this.child.stdout });
    lines.on('line', (line) => {
      if (!line.trim()) return;
      try { this.handleMessage(JSON.parse(line)); } catch {}
    });
    await this.request('initialize', { protocolVersion: 1, clientCapabilities: {} }, 120000);
  }

  request(method, params, timeout = 0) {
    const id = this.nextId++;
    const promise = new Promise((resolve, reject) => {
      const entry = { resolve, reject };
      if (timeout > 0) {
        entry.timer = setTimeout(() => {
          this.pending.delete(id);
          reject(new Error(`${method} timed out`));
        }, timeout);
      }
      this.pending.set(id, entry);
      try {
        this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
      } catch (error) {
        this.pending.delete(id);
        if (entry.timer) clearTimeout(entry.timer);
        reject(error);
      }
    });
    return promise;
  }

  async handleMessage(message) {
    const id = message.id;
    if (message.method) {
      if (id !== undefined) {
        if (message.method === 'session/request_permission') {
          const params = message.params || {};
          const sessionId = params.sessionId || '';
          const toolCall = params.toolCall || {};
          const toolKey = `${sessionId}:${toolCall.toolCallId || ''}`;
          if (toolCall.toolCallId) this.tools.set(toolKey, { ...(this.tools.get(toolKey) || {}), ...toolCall });
          const requestId = randomUUID();
          try {
            const allow = await this.onPermission({ mode: this.mode, sessionId, requestId, toolCall: this.tools.get(toolKey) || toolCall });
            this.reply(id, { outcome: { outcome: 'selected', optionId: allow ? 'allow-once' : 'reject-once' } });
          } catch {
            this.reply(id, { outcome: { outcome: 'selected', optionId: 'reject-once' } });
          }
        } else {
          this.replyError(id, -32601, 'method unsupported by Psi Code Remote');
        }
        return;
      }
      if (message.method === 'session/update') {
        const params = message.params || {};
        const update = params.update || {};
        if ((update.sessionUpdate === 'tool_call' || update.sessionUpdate === 'tool_call_update') && update.toolCallId) {
          const key = `${params.sessionId}:${update.toolCallId}`;
          this.tools.set(key, { ...(this.tools.get(key) || {}), ...update });
        }
        this.onUpdate(params.sessionId, update);
      }
      return;
    }
    if (id === undefined) return;
    const pending = this.pending.get(id);
    if (!pending) return;
    this.pending.delete(id);
    if (pending.timer) clearTimeout(pending.timer);
    if (message.error) pending.reject(new Error(message.error.message || 'engine error'));
    else pending.resolve(message.result || {});
  }

  reply(id, result) {
    if (!this.child) return;
    try { this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n'); } catch {}
  }

  replyError(id, code, message) {
    if (!this.child) return;
    try { this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, error: { code, message } }) + '\n'); } catch {}
  }

  async newSession() {
    await this.ensure();
    const result = await this.request('session/new', { cwd: REPO, mcpServers: mcpServers() }, 180000);
    return result.sessionId;
  }

  async prompt(sessionId, text) {
    return this.request('session/prompt', { sessionId, prompt: [{ type: 'text', text }] });
  }

  cancel(sessionId) {
    if (!this.child) return;
    try { this.child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'session/cancel', params: { sessionId } }) + '\n'); } catch {}
  }
}

const sessions = new Map();
const pendingPermissions = new Map();
const engineRef = { engine: null };

function newSessionId() {
  return randomUUID();
}

const engine = new Engine(PERMISSION_MODE,
  (acpSessionId, update) => handleUpdate(acpSessionId, update),
  (permission) => handlePermission(permission),
);
engineRef.engine = engine;

function handlePermission({ mode, sessionId, requestId, toolCall }) {
  const session = sessions.get(sessionId);
  if (!session) return Promise.resolve(false);
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      pendingPermissions.delete(requestId);
      resolve(false);
    }, 10 * 60 * 1000);
    pendingPermissions.set(requestId, { resolve, timer, sessionId });
    addEvent(session, { type: 'permission', permission: { id: requestId, toolCall } });
  });
}

function handleUpdate(acpSessionId, update) {
  const session = sessions.get(acpSessionId);
  if (!session) return;
  const kind = update.sessionUpdate;
  if (kind === 'agent_message_chunk') {
    const text = update.content?.text || '';
    if (text) addEvent(session, { type: 'assistant_delta', turnId: session.currentTurnId, text });
  } else if (kind === 'agent_thought_chunk') {
    const text = update.content?.text || '';
    if (text) addEvent(session, { type: 'thought_delta', turnId: session.currentTurnId, text });
  } else if (kind === 'tool_call' || kind === 'tool_call_update') {
    addEvent(session, { type: 'tool', turnId: session.currentTurnId, update });
  } else if (kind === 'usage_update') {
    addEvent(session, { type: 'usage', usage: update });
  }
}

function addEvent(session, event) {
  const enriched = { seq: ++session.seq, ts: Date.now(), ...event };
  session.events.push(enriched);
  for (const subscriber of session.subscribers) {
    try { subscriber.write(`data: ${JSON.stringify(enriched)}\n\n`); } catch {}
  }
}

function createSessionSummary(session) {
  return { id: session.id, title: session.title, busy: session.busy, updatedAt: session.updatedAt, createdAt: session.createdAt };
}

async function createSession() {
  const acpSessionId = await engine.newSession();
  const session = {
    id: acpSessionId,
    acpSessionId,
    title: 'New chat',
    createdAt: Date.now(),
    updatedAt: Date.now(),
    busy: false,
    currentTurnId: null,
    seq: 0,
    events: [],
    subscribers: new Set(),
    mode: PERMISSION_MODE,
  };
  sessions.set(acpSessionId, session);
  return session;
}

function titleFor(text) {
  const clean = text.replace(/\s+/g, ' ').trim();
  return clean.length > 46 ? `${clean.slice(0, 46)}…` : clean;
}

function promptSession(session, text) {
  if (session.busy) return false;
  const turnId = randomUUID();
  session.currentTurnId = turnId;
  session.busy = true;
  session.updatedAt = Date.now();
  if (session.title === 'New chat') {
    session.title = titleFor(text) || 'New chat';
    addEvent(session, { type: 'title', title: session.title });
  }
  addEvent(session, { type: 'user', turnId, text });
  addEvent(session, { type: 'turn_started', turnId });
  engine.prompt(session.acpSessionId, text).then((result) => {
    addEvent(session, { type: 'turn_done', turnId, stopReason: result?.stopReason || 'end_turn' });
  }).catch((error) => {
    addEvent(session, { type: 'error', turnId, message: error instanceof Error ? error.message : String(error) });
  }).finally(() => {
    session.busy = false;
    session.currentTurnId = null;
    session.updatedAt = Date.now();
  });
  return true;
}

let accessKeys = null;
let accessKeysFetchedAt = 0;

async function getAccessKeys() {
  if (accessKeys && Date.now() - accessKeysFetchedAt < 60 * 60 * 1000) return accessKeys;
  const response = await fetch(`${ACCESS_TEAM_DOMAIN}/cdn-cgi/access/certs`);
  if (!response.ok) throw new Error(`Access certs ${response.status}`);
  const data = await response.json();
  accessKeys = Array.isArray(data.keys) ? data.keys : [];
  accessKeysFetchedAt = Date.now();
  return accessKeys;
}

async function verifyAccessJwt(token) {
  if (typeof token !== 'string') return false;
  const parts = token.split('.');
  if (parts.length !== 3) return false;
  try {
    const header = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    if (header.alg !== 'RS256' || !header.kid) return false;
    if (payload.iss !== ACCESS_TEAM_DOMAIN) return false;
    const audiences = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    if (!audiences.includes(ACCESS_AUD)) return false;
    const now = Math.floor(Date.now() / 1000);
    if (typeof payload.exp !== 'number' || payload.exp <= now) return false;
    if (typeof payload.nbf === 'number' && payload.nbf > now + 30) return false;
    if (payload.email && String(payload.email).toLowerCase() !== ACCESS_EMAIL) return false;
    const keys = await getAccessKeys();
    let jwk = keys.find((key) => key.kid === header.kid && key.kty === 'RSA');
    if (!jwk) {
      accessKeys = null;
      const refreshed = await getAccessKeys();
      jwk = refreshed.find((key) => key.kid === header.kid && key.kty === 'RSA');
    }
    if (!jwk) return false;
    const publicKey = createPublicKey({ key: jwk, format: 'jwk' });
    const signature = Buffer.from(parts[2], 'base64url');
    return verifySignature('RSA-SHA256', Buffer.from(`${parts[0]}.${parts[1]}`), publicKey, signature);
  } catch {
    return false;
  }
}

async function authorized(req) {
  const cloudflare = Boolean(req.headers['cf-ray'] || req.headers['cf-connecting-ip']);
  if (!cloudflare) {
    const address = req.socket.remoteAddress || '';
    return address === '127.0.0.1' || address === '::1' || address === '::ffff:127.0.0.1';
  }
  return verifyAccessJwt(req.headers['cf-access-jwt-assertion']);
}

function json(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; if (body.length > 2_000_000) req.destroy(); });
    req.on('end', () => {
      if (!body) return resolve({});
      try { resolve(JSON.parse(body)); } catch (error) { reject(error); }
    });
    req.on('error', reject);
  });
}

function serveFile(res, path, type) {
  try {
    const data = readFileSync(join(HERE, 'public', path));
    res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'no-store' });
    res.end(data);
  } catch {
    res.writeHead(404); res.end('not found');
  }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  if (!(await authorized(req))) {
    res.writeHead(403, { 'Content-Type': 'text/plain' });
    res.end('Cloudflare Access authentication required');
    return;
  }
  if (url.pathname === '/health') return json(res, 200, { ok: true });
  if (!['GET', 'HEAD'].includes(req.method || 'GET')) {
    const origin = req.headers.origin;
    if (origin && origin !== 'https://code.example.com' && !origin.startsWith('http://127.0.0.1') && !origin.startsWith('http://localhost')) {
      res.writeHead(403, { 'Content-Type': 'text/plain' });
      res.end('Cross-origin request refused');
      return;
    }
  }
  if (url.pathname === '/' || url.pathname === '/index.html') return serveFile(res, 'index.html', 'text/html; charset=utf-8');
  if (url.pathname === '/app.js') return serveFile(res, 'app.js', 'text/javascript; charset=utf-8');
  if (url.pathname === '/style.css') return serveFile(res, 'style.css', 'text/css; charset=utf-8');
  if (req.method === 'GET' && url.pathname === '/api/sessions') {
    const list = [...sessions.values()].sort((a, b) => b.updatedAt - a.updatedAt).map(createSessionSummary);
    return json(res, 200, { sessions: list, ready: Boolean(engine.ready) });
  }
  if (req.method === 'POST' && url.pathname === '/api/sessions') {
    try {
      const session = await createSession();
      return json(res, 201, createSessionSummary(session));
    } catch (error) {
      return json(res, 500, { error: error instanceof Error ? error.message : String(error) });
    }
  }
  const match = url.pathname.match(/^\/api\/sessions\/([^/]+)(?:\/(events|prompt|cancel|permissions\/([^/]+)))?$/);
  if (match) {
    const session = sessions.get(decodeURIComponent(match[1]));
    if (!session) return json(res, 404, { error: 'session not found' });
    const action = match[2] || '';
    if (req.method === 'GET' && action === 'events') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache, no-transform',
        Connection: 'keep-alive',
        'X-Accel-Buffering': 'no',
      });
      res.write(': connected\n\n');
      const since = Number(url.searchParams.get('since') || 0);
      for (const event of session.events) if (event.seq > since) res.write(`data: ${JSON.stringify(event)}\n\n`);
      const subscriber = { write: (chunk) => res.write(chunk) };
      session.subscribers.add(subscriber);
      const heartbeat = setInterval(() => { try { res.write(': ping\n\n'); } catch {} }, 15000);
      req.on('close', () => { clearInterval(heartbeat); session.subscribers.delete(subscriber); });
      return;
    }
    if (req.method === 'POST' && action === 'prompt') {
      let body;
      try { body = await readBody(req); } catch { return json(res, 400, { error: 'invalid JSON' }); }
      const text = typeof body.text === 'string' ? body.text.trim() : '';
      if (!text) return json(res, 400, { error: 'empty prompt' });
      if (!promptSession(session, text)) return json(res, 409, { error: 'session is already working' });
      return json(res, 202, { ok: true });
    }
    if (req.method === 'POST' && action === 'cancel') {
      engine.cancel(session.acpSessionId);
      return json(res, 202, { ok: true });
    }
    if (req.method === 'POST' && action.startsWith('permissions/')) {
      let body;
      try { body = await readBody(req); } catch { return json(res, 400, { error: 'invalid JSON' }); }
      const permissionId = decodeURIComponent(action.slice('permissions/'.length));
      const pending = pendingPermissions.get(permissionId);
      if (!pending) return json(res, 404, { error: 'permission request not found' });
      const allow = Boolean(body.allow);
      clearTimeout(pending.timer);
      pendingPermissions.delete(permissionId);
      addEvent(session, { type: 'permission_resolved', permissionId, allow });
      pending.resolve(allow);
      return json(res, 200, { ok: true });
    }
  }
  res.writeHead(404, { 'Content-Type': 'text/plain' });
  res.end('not found');
});

engine.ensure().then(() => console.log('Psi Code engine ready')).catch((error) => console.error('engine failed:', error.message));
server.listen(PORT, '127.0.0.1', () => {
  console.log(`Psi Code Remote listening on http://127.0.0.1:${PORT} (${PERMISSION_MODE} mode)`);
});
