#!/usr/bin/env node
import { homedir } from 'node:os';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';

function readLocal(name) {
  try {
    return readFileSync(join(homedir(), '.psi', 'knowledge', name), 'utf8').trim();
  } catch {
    return '';
  }
}

const API_URL = (process.env.PSI_KNOWLEDGE_URL || readLocal('url')).replace(/\/$/, '');
const API_TOKEN = process.env.PSI_KNOWLEDGE_TOKEN || readLocal('token');

async function api(path, { method = 'GET', body } = {}) {
  if (!API_URL || !API_TOKEN) throw new Error('Psi knowledge API is not configured');
  const response = await fetch(API_URL + path, {
    method,
    headers: {
      Authorization: `Bearer ${API_TOKEN}`,
      ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let data;
  try { data = text ? JSON.parse(text) : {}; } catch { data = text; }
  if (!response.ok) {
    const detail = typeof data === 'object' && data?.detail ? data.detail : response.statusText;
    throw new Error(`Psi knowledge API ${response.status}: ${detail}`);
  }
  return data;
}

const server = new Server(
  { name: 'psi-knowledge', version: '0.1.0' },
  { capabilities: { tools: {} } },
);

const tools = [
  {
    name: 'knowledge_search',
    description: 'Search the shared Psi knowledge store by text, kind, and/or tag.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', description: 'Words to search for in titles, bodies, kinds, sources, and tags.' },
        kind: { type: 'string', description: 'Optional kind filter: fact, note, venture, insight, resource, etc.' },
        tag: { type: 'string', description: 'Optional exact tag to filter by.' },
        limit: { type: 'integer', minimum: 1, maximum: 200, default: 25 },
      },
    },
  },
  {
    name: 'knowledge_list',
    description: 'List the newest entries in the shared Psi knowledge store.',
    inputSchema: {
      type: 'object',
      properties: {
        kind: { type: 'string' },
        tag: { type: 'string' },
        limit: { type: 'integer', minimum: 1, maximum: 200, default: 25 },
      },
    },
  },
  {
    name: 'knowledge_read',
    description: 'Read one entry from the shared Psi knowledge store by id.',
    inputSchema: {
      type: 'object',
      properties: { id: { type: 'string' } },
      required: ['id'],
    },
  },
  {
    name: 'knowledge_write',
    description: 'Save a new entry to the shared Psi knowledge store.',
    inputSchema: {
      type: 'object',
      properties: {
        kind: { type: 'string', default: 'note' },
        title: { type: 'string' },
        body: { type: 'string' },
        tags: { type: 'array', items: { type: 'string' } },
        source: { type: 'string' },
        confidence: { type: 'number', minimum: 0, maximum: 1 },
        metadata: { type: 'object' },
      },
      required: ['title'],
    },
  },
  {
    name: 'knowledge_update',
    description: 'Update an existing entry in the shared Psi knowledge store.',
    inputSchema: {
      type: 'object',
      properties: {
        id: { type: 'string' },
        kind: { type: 'string' },
        title: { type: 'string' },
        body: { type: 'string' },
        tags: { type: 'array', items: { type: 'string' } },
        source: { type: 'string' },
        confidence: { type: 'number', minimum: 0, maximum: 1 },
        metadata: { type: 'object' },
      },
      required: ['id'],
    },
  },
  {
    name: 'knowledge_delete',
    description: 'Delete an entry from the shared Psi knowledge store by id.',
    inputSchema: {
      type: 'object',
      properties: { id: { type: 'string' } },
      required: ['id'],
    },
  },
];

server.setRequestHandler(ListToolsRequestSchema, async () => ({ tools }));

server.setRequestHandler(CallToolRequestSchema, async (request) => {
  const name = request.params.name;
  const args = request.params.arguments ?? {};
  try {
    let result;
    if (name === 'knowledge_search') {
      const params = new URLSearchParams();
      if (args.query) params.set('q', String(args.query));
      if (args.kind) params.set('kind', String(args.kind));
      if (args.tag) params.set('tag', String(args.tag));
      params.set('limit', String(args.limit ?? 25));
      result = await api(`/v1/knowledge?${params}`);
    } else if (name === 'knowledge_list') {
      const params = new URLSearchParams();
      if (args.kind) params.set('kind', String(args.kind));
      if (args.tag) params.set('tag', String(args.tag));
      params.set('limit', String(args.limit ?? 25));
      result = await api(`/v1/knowledge?${params}`);
    } else if (name === 'knowledge_read') {
      result = await api(`/v1/knowledge/${encodeURIComponent(String(args.id))}`);
    } else if (name === 'knowledge_write') {
      const { title, ...rest } = args;
      result = await api('/v1/knowledge', { method: 'POST', body: { ...rest, title } });
    } else if (name === 'knowledge_update') {
      const { id, ...patch } = args;
      result = await api(`/v1/knowledge/${encodeURIComponent(String(id))}`, { method: 'PATCH', body: patch });
    } else if (name === 'knowledge_delete') {
      result = await api(`/v1/knowledge/${encodeURIComponent(String(args.id))}`, { method: 'DELETE' });
    } else {
      throw new Error(`unknown tool: ${name}`);
    }
    return { content: [{ type: 'text', text: JSON.stringify(result, null, 2) }] };
  } catch (error) {
    return { content: [{ type: 'text', text: error instanceof Error ? error.message : String(error) }], isError: true };
  }
});

await server.connect(new StdioServerTransport());
