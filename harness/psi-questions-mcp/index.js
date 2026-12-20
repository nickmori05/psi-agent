#!/usr/bin/env node
import { mkdir, readFile, unlink, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';

const DIR = join(homedir(), '.psi', 'questions');
const SESSION_ID = process.env.PSI_PARENT_SESSION_ID || 'unknown';
const ANSWER_TIMEOUT_MS = 15 * 60 * 1000;

await mkdir(DIR, { recursive: true });

function sleep(ms) { return new Promise((resolve) => setTimeout(resolve, ms)); }

function normalize(questions) {
  return (Array.isArray(questions) ? questions : []).slice(0, 6).map((item, index) => {
    const raw = item && typeof item === 'object' ? item : {};
    const options = Array.isArray(raw.options) ? raw.options : [];
    return {
      id: `q${index}`,
      title: String(raw.question || raw.title || raw.header || 'Question').slice(0, 500),
      options: options.slice(0, 8).map((option, optionIndex) => {
        const value = option && typeof option === 'object' ? option : { label: String(option) };
        return {
          id: `q${index}-o${optionIndex}`,
          label: String(value.label || value.text || value.name || `Option ${optionIndex + 1}`).slice(0, 200),
          recommended: Boolean(value.recommended),
        };
      }),
      allowOther: raw.allowOther !== false,
    };
  }).filter((question) => question.title);
}

async function pathExists(path) {
  try { await readFile(path); return true; } catch { return false; }
}

const server = new Server(
  { name: 'psi-questions', version: '0.1.0' },
  { capabilities: { tools: {} } },
);

server.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [{
    name: 'ask_user_question',
    description: 'Ask the user a structured question in Psi Code and wait for their answer. Use this for user-owned choices, approval of a plan, or missing information. The question card appears in the app; do not also repeat the options in prose.',
    inputSchema: {
      type: 'object',
      properties: {
        questions: {
          type: 'array',
          minItems: 1,
          maxItems: 6,
          items: {
            type: 'object',
            properties: {
              id: { type: 'string' },
              question: { type: 'string', description: 'The question to show the user.' },
              header: { type: 'string', description: 'Optional short heading.' },
              options: {
                type: 'array',
                items: {
                  type: 'object',
                  properties: {
                    label: { type: 'string' },
                    description: { type: 'string' },
                    recommended: { type: 'boolean' },
                  },
                  required: ['label'],
                },
              },
              multiSelect: { type: 'boolean' },
            },
            required: ['question'],
          },
        },
      },
      required: ['questions'],
    },
  }],
}));

server.setRequestHandler(CallToolRequestSchema, async (request) => {
  if (request.params.name !== 'ask_user_question') {
    return { content: [{ type: 'text', text: `unknown tool: ${request.params.name}` }], isError: true };
  }
  const questions = normalize(request.params.arguments?.questions);
  if (!questions.length) {
    return { content: [{ type: 'text', text: 'ask_user_question needs at least one question' }], isError: true };
  }
  const id = randomUUID();
  const questionPath = join(DIR, `${id}.json`);
  const answerPath = join(DIR, `${id}.answer.json`);
  await writeFile(questionPath, JSON.stringify({ id, sessionId: SESSION_ID, questions, createdAt: Date.now() }), { mode: 0o600 });
  const deadline = Date.now() + ANSWER_TIMEOUT_MS;
  let payload = null;
  while (Date.now() < deadline) {
    await sleep(250);
    if (await pathExists(answerPath)) {
      try { payload = JSON.parse(await readFile(answerPath, 'utf8')); } catch { payload = { answers: [] }; }
      break;
    }
  }
  await unlink(questionPath).catch(() => {});
  await unlink(answerPath).catch(() => {});
  if (!payload) {
    return { content: [{ type: 'text', text: 'The user did not answer before the question timed out.' }], isError: true };
  }
  const answers = Array.isArray(payload.answers) ? payload.answers : [];
  return {
    content: [{
      type: 'text',
      text: JSON.stringify({
        questions: questions.map((question) => ({ id: question.id, title: question.title })),
        answers,
      }, null, 2),
    }],
  };
});

await server.connect(new StdioServerTransport());
