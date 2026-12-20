#!/usr/bin/env node
import http from 'node:http';
import { createPublicKey, timingSafeEqual, verify as verifySignature } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Firestore } from '@google-cloud/firestore';

const HERE = dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.PORT || 8080);
const TEAM_DOMAIN = (process.env.PSI_CODE_ACCESS_TEAM_DOMAIN || 'https://your-team.cloudflareaccess.com').replace(/\/$/, '');
const ACCESS_AUD = process.env.PSI_CODE_ACCESS_AUD || '922b5cc13063beaef0befbb19680849298acd80a5c68af1fe9fb7adf47f5bd10';
const OWNER_EMAIL = (process.env.PSI_CODE_OWNER_EMAIL || 'owner@example.com').toLowerCase();
const SYNC_TOKEN = (process.env.PSI_CODE_SYNC_TOKEN || '').trim();
const ALLOWED_ORIGINS = new Set((process.env.PSI_CODE_ALLOWED_ORIGINS || 'tauri://localhost,http://tauri.localhost,https://tauri.localhost,http://127.0.0.1:5173,http://localhost:5173').split(',').map((item) => item.trim()).filter(Boolean));
const MEMORY = process.env.PSI_CODE_STORE === 'memory';
const DEV_BYPASS = process.env.PSI_CODE_DEV_BYPASS === '1' && process.env.NODE_ENV !== 'production';
const MAX_SESSION_BYTES = 900 * 1024;
const MAX_BODY_BYTES = 8 * 1024 * 1024;
const SESSION_ID = /^[A-Za-z0-9_-]{1,220}$/;

const memory = { sessions: new Map(), repos: [] };
const db = MEMORY ? null : new Firestore({ projectId: process.env.GOOGLE_CLOUD_PROJECT || undefined });
const sessionsRef = db?.collection('psiCodeSessions');
const metaRef = db?.collection('psiCodeMeta').doc('state');

let accessKeys = null;
let accessKeysAt = 0;

async function getAccessKeys() {
  if (accessKeys && Date.now() - accessKeysAt < 60 * 60 * 1000) return accessKeys;
  const response = await fetch(`${TEAM_DOMAIN}/cdn-cgi/access/certs`);
  if (!response.ok) throw new Error(`Access certs ${response.status}`);
  const data = await response.json();
  accessKeys = Array.isArray(data.keys) ? data.keys : [];
  accessKeysAt = Date.now();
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
    if (payload.iss !== TEAM_DOMAIN) return false;
    const audiences = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    if (!audiences.includes(ACCESS_AUD)) return false;
    const now = Math.floor(Date.now() / 1000);
    if (typeof payload.exp !== 'number' || payload.exp <= now) return false;
    if (typeof payload.nbf === 'number' && payload.nbf > now + 30) return false;
    if (payload.email && String(payload.email).toLowerCase() !== OWNER_EMAIL) return false;
    const keys = await getAccessKeys();
    let jwk = keys.find((key) => key.kid === header.kid && key.kty === 'RSA');
    if (!jwk) {
      accessKeys = null;
      const refreshed = await getAccessKeys();
      jwk = refreshed.find((key) => key.kid === header.kid && key.kty === 'RSA');
    }
    if (!jwk) return false;
    const publicKey = createPublicKey({ key: jwk, format: 'jwk' });
    return verifySignature('RSA-SHA256', Buffer.from(`${parts[0]}.${parts[1]}`), publicKey, Buffer.from(parts[2], 'base64url'));
  } catch {
    return false;
  }
}

function safeEqual(left, right) {
  const a = Buffer.from(String(left));
  const b = Buffer.from(String(right));
  return a.length === b.length && timingSafeEqual(a, b);
}

function syncAuthorized(req) {
  if (!SYNC_TOKEN) return false;
  const header = req.headers.authorization || '';
  return header.startsWith('Bearer ') && safeEqual(header.slice(7), SYNC_TOKEN);
}

async function phoneAuthorized(req) {
  if (DEV_BYPASS) return true;
  return verifyAccessJwt(req.headers['cf-access-jwt-assertion']);
}

function applyCors(req, res) {
  const origin = req.headers.origin;
  if (!origin) return;
  if (!ALLOWED_ORIGINS.has(origin)) return;
  res.setHeader('Access-Control-Allow-Origin', origin);
  res.setHeader('Vary', 'Origin');
  res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type');
  res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
}

function json(res, status, value) {
  const body = JSON.stringify(value);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

function text(res, status, value, type = 'text/plain; charset=utf-8') {
  res.writeHead(status, { 'Content-Type': type, 'Cache-Control': 'no-store' });
  res.end(value);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.on('data', (chunk) => {
      body += chunk;
      if (body.length > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('request too large'), { status: 413 }));
        req.destroy();
      }
    });
    req.on('end', () => {
      if (!body) return resolve({});
      try { resolve(JSON.parse(body)); } catch { reject(Object.assign(new Error('invalid JSON'), { status: 400 })); }
    });
    req.on('error', reject);
  });
}

function validId(id) {
  return typeof id === 'string' && SESSION_ID.test(id);
}

function summarize(data) {
  return {
    id: data.id,
    title: data.title || 'Untitled chat',
    repo: data.repo || '',
    repoName: data.repoName || '',
    updatedAt: data.updatedAt || '',
    status: data.status || 'read',
    syncedAt: data.syncedAt || 0,
    messageCount: data.messageCount || 0,
    running: data.running === true,
    activeSubagents: Number.isFinite(data.activeSubagents) ? data.activeSubagents : 0,
  };
}

async function writeFirestore(sessions, repos, deleted) {
  const writes = [];
  const now = Date.now();
  for (const session of sessions) {
    if (!validId(session?.id)) throw Object.assign(new Error('invalid session id'), { status: 400 });
    const payload = {
      id: session.id,
      title: typeof session.title === 'string' ? session.title : 'Untitled chat',
      repo: typeof session.repo === 'string' ? session.repo : '',
      repoName: typeof session.repoName === 'string' ? session.repoName : '',
      updatedAt: typeof session.updatedAt === 'string' ? session.updatedAt : '',
      status: typeof session.status === 'string' ? session.status : 'read',
      syncedAt: now,
      running: session.running === true,
      activeSubagents: Number.isFinite(session.activeSubagents) ? session.activeSubagents : 0,
      messageCount: Array.isArray(session.messages) ? session.messages.length : 0,
      sessionJson: JSON.stringify(session),
    };
    if (Buffer.byteLength(payload.sessionJson) > MAX_SESSION_BYTES) {
      throw Object.assign(new Error(`session too large to sync: ${session.id}`), { status: 413 });
    }
    writes.push({ type: 'set', id: session.id, payload });
  }
  for (const id of deleted) {
    if (!validId(id)) continue;
    writes.push({ type: 'delete', id });
  }
  for (let index = 0; index < writes.length; index += 450) {
    const batch = db.batch();
    for (const write of writes.slice(index, index + 450)) {
      const ref = sessionsRef.doc(write.id);
      if (write.type === 'delete') batch.delete(ref);
      else batch.set(ref, write.payload);
    }
    await batch.commit();
  }
  if (Array.isArray(repos)) await metaRef.set({ repos, syncedAt: now }, { merge: true });
}

async function syncPayload(body) {
  const sessions = Array.isArray(body.sessions) ? body.sessions : [];
  const deleted = Array.isArray(body.deleted) ? body.deleted.filter(validId) : [];
  const repos = Array.isArray(body.repos) ? body.repos : null;
  if (MEMORY) {
    const now = Date.now();
    for (const session of sessions) {
      if (!validId(session?.id)) throw Object.assign(new Error('invalid session id'), { status: 400 });
      const payload = {
        ...session,
        repoName: typeof session.repoName === 'string' ? session.repoName : '',
        syncedAt: now,
        messageCount: Array.isArray(session.messages) ? session.messages.length : 0,
      };
      if (Buffer.byteLength(JSON.stringify(payload)) > MAX_SESSION_BYTES) {
        throw Object.assign(new Error(`session too large to sync: ${session.id}`), { status: 413 });
      }
      memory.sessions.set(session.id, payload);
    }
    for (const id of deleted) memory.sessions.delete(id);
    if (repos) memory.repos = repos;
    return { sessions: sessions.length, deleted: deleted.length, repos: repos?.length || 0 };
  }
  await writeFirestore(sessions, repos, deleted);
  return { sessions: sessions.length, deleted: deleted.length, repos: repos?.length || 0 };
}

async function listSessions() {
  if (MEMORY) {
    return [...memory.sessions.values()]
      .sort((a, b) => (b.syncedAt || 0) - (a.syncedAt || 0))
      .map(summarize);
  }
  const snapshot = await sessionsRef.orderBy('syncedAt', 'desc').limit(500).get();
  return snapshot.docs.map((doc) => summarize({ id: doc.id, ...doc.data() }));
}

async function getSession(id) {
  if (!validId(id)) return null;
  if (MEMORY) return memory.sessions.get(id) || null;
  const doc = await sessionsRef.doc(id).get();
  if (!doc.exists) return null;
  const data = doc.data();
  try {
    const session = JSON.parse(data.sessionJson);
    return { ...session, repoName: data.repoName || session.repoName || '', syncedAt: data.syncedAt || 0 };
  } catch {
    return null;
  }
}

async function getRepos() {
  if (MEMORY) return memory.repos;
  const doc = await metaRef.get();
  return doc.exists ? (doc.data().repos || []) : [];
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
};

function servePublic(res, file) {
  try {
    const data = readFileSync(join(HERE, 'public', file));
    const type = MIME[file.slice(file.lastIndexOf('.'))] || 'application/octet-stream';
    res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'no-store' });
    res.end(data);
  } catch {
    text(res, 404, 'not found');
  }
}

const server = http.createServer(async (req, res) => {
  applyCors(req, res);
  try {
    const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
    const path = url.pathname;
    if (path.startsWith('/api/') && req.headers.origin && !ALLOWED_ORIGINS.has(req.headers.origin)) {
      return json(res, 403, { error: 'origin not allowed' });
    }
    if (req.method === 'OPTIONS') {
      res.writeHead(204);
      res.end();
      return;
    }
    if (req.method === 'GET' && path === '/health') {
      json(res, 200, { ok: true, service: 'psi-code-cloud' });
      return;
    }
    if (req.method === 'GET' && path === '/') {
      json(res, 200, { ok: true, service: 'psi-code-cloud', phone: '/cloud/' });
      return;
    }
    if (req.method === 'POST' && path === '/api/sync') {
      if (!syncAuthorized(req)) return json(res, 401, { error: 'unauthorized' });
      const body = await readBody(req);
      const result = await syncPayload(body);
      return json(res, 200, { ok: true, ...result });
    }
    if (req.method === 'GET' && path === '/cloud/api/sessions') {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      return json(res, 200, { sessions: await listSessions() });
    }
    if (req.method === 'GET' && path.startsWith('/cloud/api/sessions/')) {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      const id = decodeURIComponent(path.slice('/cloud/api/sessions/'.length));
      const session = await getSession(id);
      if (!session) return json(res, 404, { error: 'not found' });
      return json(res, 200, { session });
    }
    if (req.method === 'GET' && path === '/cloud/api/repos') {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      return json(res, 200, { repos: await getRepos() });
    }
    if (req.method === 'GET' && (path === '/cloud' || path === '/cloud/')) {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      servePublic(res, 'cloud.html');
      return;
    }
    if (req.method === 'GET' && path === '/cloud/app.js') {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      servePublic(res, 'app.js');
      return;
    }
    if (req.method === 'GET' && path === '/cloud/style.css') {
      if (!(await phoneAuthorized(req))) return json(res, 403, { error: 'forbidden' });
      servePublic(res, 'style.css');
      return;
    }
    text(res, 404, 'not found');
  } catch (error) {
    console.error('cloud error', error?.message || error);
    const status = typeof error?.status === 'number' ? error.status : 500;
    json(res, status, { error: status === 500 ? 'internal error' : error.message });
  }
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Psi Code Cloud listening on ${PORT}${MEMORY ? ' (memory store)' : ''}`);
});
