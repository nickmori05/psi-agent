import { useEffect, useLayoutEffect, useMemo, useRef, useState, memo, type AnchorHTMLAttributes, type CSSProperties, type KeyboardEvent, type MouseEvent as ReactMouseEvent, type PointerEvent as ReactPointerEvent } from 'react';
import { flushSync } from 'react-dom';
import { Terminal as XTerm } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import { open as openDialog } from '@tauri-apps/plugin-dialog';
import Prism from 'prismjs';
import Markdown from 'react-markdown';
import remarkBreaks from 'remark-breaks';
import remarkGfm from 'remark-gfm';
import 'prismjs/components/prism-typescript';
import 'prismjs/components/prism-jsx';
import 'prismjs/components/prism-tsx';
import 'prismjs/components/prism-rust';
import 'prismjs/components/prism-python';
import 'prismjs/components/prism-json';
import 'prismjs/components/prism-swift';
import {
  ArrowLeft,
  ArrowRight,
  ArrowUp,
  Braces,
  Check,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Code2,
  ExternalLink,
  Copy,
  FileCode,
  FileText,
  Folder,
  FolderOpen,
  FolderPlus,
  GitBranch,
  Hash,
  Globe,
  Loader2,
  MessageSquare,
  MoreHorizontal,
  MousePointer2,
  PanelLeft,
  PanelRight,
  Paperclip,
  Pencil,
  Pin,
  Play,
  Plus,
  RefreshCw,
  Search,
  Settings,
  Shield,
  SlidersHorizontal,
  Sparkles,
  Square,
  Trash2,
  Terminal as TerminalIcon,
  Workflow,
  X,
} from 'lucide-react';
import SettingsView from './Settings';
import { commandDisplayLabel, highlightPromptCommands, slashCommands, type SlashCommand } from './lib/commands';
import { attachmentsFromFiles, clipboardImageFiles, MAX_MESSAGE_IMAGES, type AttachmentDraft } from './lib/attachments';
import { listRepoFiles, readRepoFile, type RepoFileEntry } from './lib/files';
import { loadPermissionMode, permissionModes, PERMISSION_MODE_STORAGE_KEY, type PermissionMode } from './lib/permissions';
import { estimateContextUsage, CONTEXT_LIMIT, CONTEXT_RING_CIRCUMFERENCE, CONTEXT_RING_RADIUS } from './lib/context';
import { branchOptions, modelOptions } from './lib/options';
import {
  answerAgentQuestion,
  cancelEngine,
  cancelSideEngine,
  getWorkspaceRoot,
  isTauriRuntime,
  listAgentQuestions,
  onEnginePermission,
  onEngineUpdate,
  promptEngine,
  promptSideEngine,
  respondEnginePermission,
  startEngine,
  sendSubagentMessage,
  stopAllSubagents,
  steerEngine,
  type EnginePermissionPayload,
} from './lib/engine';
import { openExternalUrl, useNativeFullscreen } from './lib/window';
import { rehypeStreamWords } from './lib/streamingMarkdown';
import { ensureTerminal, onTerminalOutput, resizeTerminal, writeTerminal } from './lib/terminal';
import { useCloudSync } from './lib/cloud';
import { MAX_HARNESS_QUESTIONS, mockHarnessQuestions, type HarnessQuestion } from './lib/questions';
import {
  cloneInitialSessions,
  type Message,
  type QuestionAnswer,
  type Repo,
  type Session,
  type ToolCard,
  type ToolName,
} from './data';

type RightTab = 'files' | 'terminal' | 'browser' | 'side' | 'subagents';
type ComposerAttachment = AttachmentDraft;
type QueuedMessage = { id: string; text: string; attachments: ComposerAttachment[]; sessionId: string };
type SideChatMessage = { id: string; role: 'user' | 'assistant'; text: string; attachments?: AttachmentDraft[] };
type BrowserOpenRequest = { url: string; id: number };
type SessionAgentActivity = {
  mainWorking: boolean;
  activeSubagents: number;
  subagents: Array<{ id: string; name: string; activity: 'running' | 'inactive' }>;
};

const TAB_MOTION_MS = 160;
const TAB_CLOSE_MS = 128;

type SimulationAction = { name: ToolName; label: string; detail: string; meta?: string };

const SIMULATION_PHASES: Array<{ narration: string; actions: SimulationAction[] }> = [
  {
    narration: 'I’ll trace how the chat activity feed is wired and find the smallest change that makes the turn unfold more clearly.',
    actions: [
      { name: 'think', label: 'Thinking', detail: 'Reading the request and choosing the first step' },
      { name: 'search_code', label: 'search_code', detail: '"activity-toggle" in src', meta: '6 matches' },
      { name: 'read_file', label: 'read_file', detail: 'src/App.tsx', meta: '284 lines' },
      { name: 'read_file', label: 'read_file', detail: 'src/styles.css', meta: '318 lines' },
      { name: 'think', label: 'Thinking', detail: 'Mapping the state handoff and identifying the components involved' },
    ],
  },
  {
    narration: 'The turn state lives in the message row. I’m separating the completed summary from the active working header now.',
    actions: [
      { name: 'think', label: 'Thinking', detail: 'Separating completed and active activity states' },
      { name: 'edit_file', label: 'edit_file', detail: 'src/App.tsx', meta: '+38 −14' },
      { name: 'edit_file', label: 'edit_file', detail: 'src/components/ActivityGroup.tsx', meta: '+64 −22' },
      { name: 'write_file', label: 'write_file', detail: 'src/styles.css', meta: '+21 −6' },
    ],
  },
  {
    narration: 'The split is in place. I’m running the build and checking the tool handoff before the next polish pass.',
    actions: [
      { name: 'run_command', label: 'run_command', detail: 'pnpm build', meta: 'passed in 2.1s' },
      { name: 'run_command', label: 'run_command', detail: 'pnpm test -- --run', meta: '14 passed' },
      { name: 'grep', label: 'grep', detail: '"activityOpen" in src', meta: '4 matches' },
      { name: 'think', label: 'Thinking', detail: 'Checking the transition timing and edge cases' },
    ],
  },
  {
    narration: 'The build is clean. I’m tightening the fade timing, spacing, and long-label truncation now.',
    actions: [
      { name: 'edit_file', label: 'edit_file', detail: 'src/styles.css', meta: '+17 −4' },
      { name: 'edit_file', label: 'edit_file', detail: 'src/App.tsx', meta: '+11 −2' },
      { name: 'write_file', label: 'write_file', detail: 'src/components/ActivityFeed.tsx', meta: '+42 −0' },
      { name: 'run_command', label: 'run_command', detail: 'pnpm build', meta: 'passed in 1.4s' },
    ],
  },
  {
    narration: 'The interaction is in good shape. I’m doing another review pass on the narration flow and keeping the remaining details tight.',
    actions: [
      { name: 'search_code', label: 'search_code', detail: '"summarizeTools" in src', meta: '2 matches' },
      { name: 'read_file', label: 'read_file', detail: 'src/App.tsx', meta: '326 lines' },
      { name: 'think', label: 'Thinking', detail: 'Reviewing the final flow for clarity' },
      { name: 'run_command', label: 'run_command', detail: 'git diff --stat', meta: '6 files changed' },
    ],
  },
];

const SIMULATION_UPDATES = [
  'I’ve mapped the activity state. I’m making the first changes now.',
  'The first pass is in. I’m running the build and checking the tool handoff.',
  'The build is clean. I’m tightening the spacing and transitions.',
  'The interaction is in good shape. I’m doing one more review pass.',
  'I’m continuing with the next verification pass.',
];


function engineToolName(title: string): ToolName {
  const value = title.toLowerCase();
  if (value === 'read' || value === 'read_file') return 'read_file';
  if (value === 'write' || value === 'write_file') return 'write_file';
  if (value === 'edit' || value === 'edit_file') return 'edit_file';
  if (value === 'apply_patch') return 'apply_patch';
  if (value === 'bash' || value === 'run_command' || value === 'shell') return 'run_command';
  if (value === 'grep' || value === 'search') return 'grep';
  if (value === 'glob' || value === 'search_code') return 'search_code';
  if (value === 'web_search' || value === 'web') return 'web_search';
  if (value === 'think') return 'think';
  return 'tool';
}

function engineToolDetail(raw: unknown): string {
  if (typeof raw === 'string') return raw.slice(0, 500);
  if (!raw || typeof raw !== 'object') return '';
  const record = raw as Record<string, unknown>;
  for (const key of ['file_path', 'path', 'command', 'cmd', 'pattern', 'query', 'url']) {
    const value = record[key];
    if (typeof value === 'string' && value.trim()) return value.slice(0, 500);
  }
  const parts = Object.entries(record).map(([key, value]) => {
    if (typeof value === 'string') return `${key}: ${value.slice(0, 120)}`;
    return null;
  }).filter((part): part is string => Boolean(part));
  return parts.join(' · ').slice(0, 500);
}

function engineToolResult(update: Record<string, unknown>): string {
  const content = Array.isArray(update.content) ? update.content : [];
  const texts: string[] = [];
  for (const part of content) {
    if (!part || typeof part !== 'object') continue;
    const inner = (part as { content?: unknown }).content;
    if (inner && typeof inner === 'object' && (inner as { type?: unknown }).type === 'text') {
      const text = (inner as { text?: unknown }).text;
      if (typeof text === 'string') texts.push(text);
    }
  }
  return texts.join('\n').slice(0, 1000);
}

const MAX_THOUGHT_DETAIL = 24000;

function trimThoughtDetail(value: string) {
  return value.length > MAX_THOUGHT_DETAIL ? `…${value.slice(-(MAX_THOUGHT_DETAIL - 1))}` : value;
}

function finishThinkCards(tools: ToolCard[]) {
  if (!tools.some((tool) => tool.name === 'think' && tool.status === 'working')) return tools;
  return tools.map((tool) => (
    tool.name === 'think' && tool.status === 'working' ? { ...tool, status: 'done' as const } : tool
  ));
}

function settleAssistantStep(message: Message): Message {
  if (message.role !== 'assistant') return message;
  return {
    ...message,
    working: false,
    tools: message.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
  };
}

function landSteeringMessage(session: Session, messageId: string): Session {
  const index = session.messages.findIndex((message) => message.role === 'user' && message.engineMessageId === messageId);
  if (index < 0) return session;
  const messages = session.messages.map((message, position) => position < index ? settleAssistantStep(message) : message);
  if (messages[index].tag === 'steering') messages[index] = { ...messages[index], tag: undefined };
  if (messages[index + 1]?.role !== 'assistant') {
    messages.splice(index + 1, 0, { id: uid(), role: 'assistant' as const, text: '', tools: [], working: true });
  }
  return { ...session, messages };
}

function applyEngineUpdate(session: Session, update: Record<string, unknown>): Session {
  const kind = typeof update.sessionUpdate === 'string' ? update.sessionUpdate : '';
  if (!kind) return session;
  const lastMessage = session.messages[session.messages.length - 1];
  if (lastMessage?.role === 'user' && lastMessage.engineMessageId && lastMessage.tag !== 'steering') {
    // A claimed steer with no assistant block yet: subsequent output belongs
    // below that user message, not in the previous turn's assistant block.
    const messages = session.messages.map(settleAssistantStep);
    messages.push({ id: uid(), role: 'assistant' as const, text: '', tools: [], working: true });
    session = { ...session, messages };
  }
  const messages = [...session.messages];
  let index = messages.length - 1;
  while (index >= 0 && (messages[index].role !== 'assistant' || !Array.isArray(messages[index].tools))) index -= 1;
  if (index < 0) return session;
  const current = messages[index];
  let next: Message = { ...current };
  const messageId = typeof update.messageId === 'string' ? update.messageId : undefined;

  if (kind === 'agent_message_chunk') {
    const content = update.content && typeof update.content === 'object'
      ? update.content as { type?: unknown; text?: unknown }
      : null;
    const text = content?.type === 'text' && typeof content.text === 'string' ? content.text : '';
    if (!text) return session;
    const breakBefore = Boolean(next.text && messageId && next.engineMessageId && messageId !== next.engineMessageId);
    next = {
      ...next,
      tools: finishThinkCards(next.tools ?? []),
      text: `${next.text}${breakBefore ? '\n\n' : ''}${text}`,
      engineMessageId: messageId ?? next.engineMessageId,
    };
  } else if (kind === 'agent_thought_chunk') {
    const content = update.content && typeof update.content === 'object'
      ? update.content as { type?: unknown; text?: unknown }
      : null;
    const text = content?.type === 'text' && typeof content.text === 'string' ? content.text : '';
    if (!text) return session;
    const id = `thought-${messageId ?? 'live'}`;
    let tools = [...(next.tools ?? [])];
    const existing = tools.findIndex((tool) => tool.id === id);
    if (existing >= 0) {
      tools[existing] = {
        ...tools[existing],
        label: 'Thinking',
        detail: trimThoughtDetail(`${tools[existing].detail ?? ''}${text}`),
        status: 'working',
      };
    } else {
      tools = finishThinkCards(tools);
      tools.push({ id, name: 'think', label: 'Thinking', detail: trimThoughtDetail(text), status: 'working' });
    }
    next = { ...next, tools };
  } else if (kind === 'tool_call' || kind === 'tool_call_update') {
    const toolCallId = typeof update.toolCallId === 'string' ? update.toolCallId : '';
    if (!toolCallId) return session;
    let tools = [...(next.tools ?? [])];
    const existing = tools.findIndex((tool) => tool.id === toolCallId);
    if (kind === 'tool_call') {
      tools = finishThinkCards(tools);
      const title = typeof update.title === 'string' ? update.title : 'Tool';
      const detail = engineToolDetail(update.rawInput);
      const card: ToolCard = {
        id: toolCallId,
        name: engineToolName(title),
        label: title,
        detail: detail || undefined,
        input: update.rawInput && typeof update.rawInput === 'object' ? update.rawInput as Record<string, unknown> : undefined,
        status: 'working',
      };
      if (existing >= 0) tools[existing] = { ...tools[existing], ...card, detail: card.detail || tools[existing].detail };
      else tools.push(card);
    } else if (existing >= 0) {
      const status = update.status === 'failed' ? 'failed' : update.status === 'completed' ? 'done' : 'working';
      const result = engineToolResult(update);
      tools[existing] = { ...tools[existing], status, meta: result || tools[existing].meta };
    }
    next = { ...next, tools };
  } else {
    return session;
  }

  messages[index] = next;
  return { ...session, updatedAt: 'now', messages };
}

function applySubagentUpdate(session: Session, name: string, update: Record<string, unknown>): Session {
  const threads = session.subagentThreads ?? {};
  const existing = threads[name] ?? [];
  const last = existing[existing.length - 1];
  const messages = last && last.role === 'assistant' && Array.isArray(last.tools)
    ? existing
    : [...existing, { id: uid(), role: 'assistant' as const, text: '', tools: [], working: false }];
  const updated = applyEngineUpdate({ ...session, messages }, update);
  return { ...session, subagentThreads: { ...threads, [name]: updated.messages } };
}

function applySubagentUserMessage(session: Session, name: string, text: string): Session {
  const threads = session.subagentThreads ?? {};
  const existing = threads[name] ?? [];
  return {
    ...session,
    subagentThreads: {
      ...threads,
      [name]: [
        ...existing,
        {
          id: uid(),
          role: 'user' as const,
          text,
          time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }),
        },
      ],
    },
  };
}

function mainThreadContext(session?: Session) {
  if (!session) return { label: 'Context', line: 'No main thread selected.', live: false };
  const tools = session.messages.flatMap((message) => message.tools ?? []);
  const working = [...tools].reverse().find((tool) => tool.status === 'working');
  const thought = [...tools].reverse().find((tool) => tool.name === 'think' && tool.detail);
  const latest = [...session.messages].reverse().find((message) => message.role === 'assistant' && message.text.trim());
  const clip = (value: string, max = 900) => value.length > max ? `${value.slice(0, max - 1)}…` : value;
  if (working) {
    return {
      label: 'Working',
      line: working.detail ? clip(`${working.label} — ${working.detail}`) : working.label,
      live: true,
    };
  }
  if (thought?.detail) return { label: 'Working', line: clip(thought.detail), live: false };
  if (latest) return { label: 'Latest', line: clip(latest.text), live: false };
  return { label: 'Context', line: 'No main-thread activity yet.', live: false };
}

function sideChatEnginePrompt(question: string, session?: Session) {
  const digest = (session?.messages ?? []).slice(-22).map((message) => {
    const text = message.text.trim();
    if (!text) return '';
    if (message.role === 'user') return `User: ${text}`;
    const tools = (message.tools ?? []).filter((tool) => tool.name !== 'think').slice(-10)
      .map((tool) => `[${tool.label}${tool.detail ? `: ${tool.detail.slice(0, 160)}` : ''}]`)
      .join(' ');
    return `Assistant: ${text}${tools ? `\nTools: ${tools}` : ''}`;
  }).filter(Boolean).join('\n\n').slice(-22000);
  const context = mainThreadContext(session);
  return [
    'You are Psi Code’s side chat. You are strictly read-only: never edit files, run mutating commands, install packages, or change external state. You may inspect the repository and the main thread. Do not ask the user to enable writes.',
    'Answer the user’s question directly and concisely for a deep engineering session. Inspect files when needed; do not restate the whole main thread.',
    `Main thread: ${session?.title ?? 'Untitled chat'} (${session?.messages.length ?? 0} messages). Current activity: ${context.label}${context.line ? ` — ${context.line}` : ''}.`,
    'Attached images, when present, are part of the user’s question.',
    '[Main thread digest]',
    digest || '(empty)',
    '[User question]',
    question,
  ].join('\n\n');
}

function sideChatReply(question: string, session: Session): string {
  const context = mainThreadContext(session);
  const q = question.toLowerCase();
  if (/(think|thinking|working|doing|status|stuck|current|now)/.test(q)) {
    if (context.label === 'Working') return `It's working: ${context.line}`;
    if (context.live) return `It's working on ${context.line}.`;
    return 'The main thread is idle right now.';
  }
  if (/(summar|recap|what happened|where are we|last|update|change)/.test(q)) {
    return context.label === 'Context' ? context.line : `Latest from the main thread — ${context.label.toLowerCase()}: ${context.line}`;
  }
  if (context.label === 'Context') return 'I can see the full main thread. Nothing has happened there yet.';
  return `I can see the full main thread, including its tools and activity. ${context.label}: ${context.line}`;
}

const TOOL_TITLES: Record<ToolName, string> = {
  web_search: 'Search',
  gmail_search: 'Gmail search',
  gmail_read: 'Gmail read',
  computer_task: 'Computer',
  read_file: 'Read',
  remember: 'Memory',
  search_code: 'Search',
  edit_file: 'Edit',
  write_file: 'Write',
  run_command: 'Bash',
  grep: 'Grep',
  apply_patch: 'Patch',
  think: 'Thinking',
  tool: 'Tool',
};

const isDiffTool = (name: ToolName) => name === 'edit_file' || name === 'write_file' || name === 'apply_patch';

type TabType = RightTab | 'select';
type PanelTab = { id: string; type: TabType };

const tabChoices: Array<{ id: RightTab; label: string; icon: typeof Folder; shortcut?: string }> = [
  { id: 'files', label: 'Files', icon: FolderOpen, shortcut: '⌘G' },
  { id: 'terminal', label: 'Terminal', icon: TerminalIcon },
  { id: 'browser', label: 'Browser', icon: Globe },
  { id: 'side', label: 'Side Chat', icon: MessageSquare, shortcut: '⇧⌘S' },
  { id: 'subagents', label: 'Subagents', icon: Workflow },
];
const tabMeta = Object.fromEntries(tabChoices.map((tab) => [tab.id, tab])) as Record<RightTab, typeof tabChoices[number]>;

type FileNode = {
  name: string;
  path: string;
  kind: 'folder' | 'file';
  children?: FileNode[];
};

const RUST_ICON_PATH = "M23.8346 11.7033l-1.0073-.6236a13.7268 13.7268 0 00-.0283-.2936l.8656-.8069a.3483.3483 0 00-.1154-.578l-1.1066-.414a8.4958 8.4958 0 00-.087-.2856l.6904-.9587a.3462.3462 0 00-.2257-.5446l-1.1663-.1894a9.3574 9.3574 0 00-.1407-.2622l.49-1.0761a.3437.3437 0 00-.0274-.3361.3486.3486 0 00-.3006-.154l-1.1845.0416a6.7444 6.7444 0 00-.1873-.2268l.2723-1.153a.3472.3472 0 00-.417-.4172l-1.1532.2724a14.0183 14.0183 0 00-.2278-.1873l.0415-1.1845a.3442.3442 0 00-.49-.328l-1.076.491c-.0872-.0476-.1742-.0952-.2623-.1407l-.1903-1.1673A.3483.3483 0 0016.256.955l-.9597.6905a8.4867 8.4867 0 00-.2855-.086l-.414-1.1066a.3483.3483 0 00-.5781-.1154l-.8069.8666a9.2936 9.2936 0 00-.2936-.0284L12.2946.1683a.3462.3462 0 00-.5892 0l-.6236 1.0073a13.7383 13.7383 0 00-.2936.0284L9.9803.3374a.3462.3462 0 00-.578.1154l-.4141 1.1065c-.0962.0274-.1903.0567-.2855.086L7.744.955a.3483.3483 0 00-.5447.2258L7.009 2.348a9.3574 9.3574 0 00-.2622.1407l-1.0762-.491a.3462.3462 0 00-.49.328l.0416 1.1845a7.9826 7.9826 0 00-.2278.1873L3.8413 3.425a.3472.3472 0 00-.4171.4171l.2713 1.1531c-.0628.075-.1255.1509-.1863.2268l-1.1845-.0415a.3462.3462 0 00-.328.49l.491 1.0761a9.167 9.167 0 00-.1407.2622l-1.1662.1894a.3483.3483 0 00-.2258.5446l.6904.9587a13.303 13.303 0 00-.087.2855l-1.1065.414a.3483.3483 0 00-.1155.5781l.8656.807a9.2936 9.2936 0 00-.0283.2935l-1.0073.6236a.3442.3442 0 000 .5892l1.0073.6236c.008.0982.0182.1964.0283.2936l-.8656.8079a.3462.3462 0 00.1155.578l1.1065.4141c.0273.0962.0567.1914.087.2855l-.6904.9587a.3452.3452 0 00.2268.5447l1.1662.1893c.0456.088.0922.1751.1408.2622l-.491 1.0762a.3462.3462 0 00.328.49l1.1834-.0415c.0618.0769.1235.1528.1873.2277l-.2713 1.1541a.3462.3462 0 00.4171.4161l1.153-.2713c.075.0638.151.1255.2279.1863l-.0415 1.1845a.3442.3442 0 00.49.327l1.0761-.49c.087.0486.1741.0951.2622.1407l.1903 1.1662a.3483.3483 0 00.5447.2268l.9587-.6904a9.299 9.299 0 00.2855.087l.414 1.1066a.3452.3452 0 00.5781.1154l.8079-.8656c.0972.0111.1954.0203.2936.0294l.6236 1.0073a.3472.3472 0 00.5892 0l.6236-1.0073c.0982-.0091.1964-.0183.2936-.0294l.8069.8656a.3483.3483 0 00.578-.1154l.4141-1.1066a8.4626 8.4626 0 00.2855-.087l.9587.6904a.3452.3452 0 00.5447-.2268l.1903-1.1662c.088-.0456.1751-.0931.2622-.1407l1.0762.49a.3472.3472 0 00.49-.327l-.0415-1.1845a6.7267 6.7267 0 00.2267-.1863l1.1531.2713a.3472.3472 0 00.4171-.416l-.2713-1.1542c.0628-.0749.1255-.1508.1863-.2278l1.1845.0415a.3442.3442 0 00.328-.49l-.49-1.076c.0475-.0872.0951-.1742.1407-.2623l1.1662-.1893a.3483.3483 0 00.2258-.5447l-.6904-.9587.087-.2855 1.1066-.414a.3462.3462 0 00.1154-.5781l-.8656-.8079c.0101-.0972.0202-.1954.0283-.2936l1.0073-.6236a.3442.3442 0 000-.5892zm-6.7413 8.3551a.7138.7138 0 01.2986-1.396.714.714 0 11-.2997 1.396zm-.3422-2.3142a.649.649 0 00-.7715.5l-.3573 1.6685c-1.1035.501-2.3285.7795-3.6193.7795a8.7368 8.7368 0 01-3.6951-.814l-.3574-1.6684a.648.648 0 00-.7714-.499l-1.473.3158a8.7216 8.7216 0 01-.7613-.898h7.1676c.081 0 .1356-.0141.1356-.088v-2.536c0-.074-.0536-.0881-.1356-.0881h-2.0966v-1.6077h2.2677c.2065 0 1.1065.0587 1.394 1.2088.0901.3533.2875 1.5044.4232 1.8729.1346.413.6833 1.2381 1.2685 1.2381h3.5716a.7492.7492 0 00.1296-.0131 8.7874 8.7874 0 01-.8119.9526zM6.8369 20.024a.714.714 0 11-.2997-1.396.714.714 0 01.2997 1.396zM4.1177 8.9972a.7137.7137 0 11-1.304.5791.7137.7137 0 011.304-.579zm-.8352 1.9813l1.5347-.6824a.65.65 0 00.33-.8585l-.3158-.7147h1.2432v5.6025H3.5669a8.7753 8.7753 0 01-.2834-3.348zm6.7343-.5437V8.7836h2.9601c.153 0 1.0792.1772 1.0792.8697 0 .575-.7107.7815-1.2948.7815zm10.7574 1.4862c0 .2187-.008.4363-.0243.651h-.9c-.09 0-.1265.0586-.1265.1477v.413c0 .973-.5487 1.1846-1.0296 1.2382-.4576.0517-.9648-.1913-1.0275-.4717-.2704-1.5186-.7198-1.8436-1.4305-2.4034.8817-.5599 1.799-1.386 1.799-2.4915 0-1.1936-.819-1.9458-1.3769-2.3153-.7825-.5163-1.6491-.6195-1.883-.6195H5.4682a8.7651 8.7651 0 014.907-2.7699l1.0974 1.151a.648.648 0 00.9182.0213l1.227-1.1743a8.7753 8.7753 0 016.0044 4.2762l-.8403 1.8982a.652.652 0 00.33.8585l1.6178.7188c.0283.2875.0425.577.0425.8717zm-9.3006-9.5993a.7128.7128 0 11.984 1.0316.7137.7137 0 01-.984-1.0316zm8.3389 6.71a.7107.7107 0 01.9395-.3625.7137.7137 0 11-.9405.3635z";

function uid() {
  return typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : Math.random().toString(36).slice(2);
}

function titleFor(text: string) {
  const clean = text.replace(/\s+/g, ' ').trim();
  return clean.length > 30 ? `${clean.slice(0, 30)}…` : clean;
}

function modelSupportsImages(model: string) {
  return !model.toLowerCase().includes('pro');
}

const SESSIONS_STORAGE_KEY = 'psi-code:sessions';
const ACTIVE_SESSION_STORAGE_KEY = 'psi-code:active-session';

function loadStoredSessions(): Session[] {
  try {
    const parsed = JSON.parse(localStorage.getItem(SESSIONS_STORAGE_KEY) ?? 'null');
    if (Array.isArray(parsed) && parsed.length > 0) {
      const restored = parsed.filter((item): item is Session => Boolean(
        item && typeof item.id === 'string' && typeof item.title === 'string'
        && typeof item.repo === 'string' && Array.isArray(item.messages),
      )).map((session) => ({
        ...session,
        status: session.status === 'question' ? 'read' : session.status,
        messages: session.messages.map((message) => ({
          ...message,
          working: false,
          tools: message.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
        })),
      }));
      if (restored.length > 0) return restored;
    }
  } catch { /* ignore */ }
  return cloneInitialSessions();
}

export default function App() {
  const [sessions, setSessions] = useState<Session[]>(loadStoredSessions);
  const [activeId, setActiveId] = useState(() => {
    try { return localStorage.getItem(ACTIVE_SESSION_STORAGE_KEY) || 'general'; } catch { return 'general'; }
  });
  const [input, setInput] = useState('');
  const [attachments, setAttachments] = useState<ComposerAttachment[]>([]);
  const [busySessions, setBusySessions] = useState<Record<string, boolean>>({});
  const [pinnedSessions, setPinnedSessions] = useState<Record<string, boolean>>({});
  const activeIdRef = useRef(activeId);
  const lastActiveRepoPathRef = useRef<string | null>(null);
  const [repos, setRepos] = useState<Repo[]>(() => {
    try {
      const saved = JSON.parse(localStorage.getItem('psi-code:repos') ?? 'null');
      if (Array.isArray(saved)) {
        const cleaned = saved.filter((item): item is Repo => Boolean(
          item && typeof item.id === 'string' && typeof item.name === 'string' && typeof item.path === 'string',
        ));
        if (cleaned.length > 0) {
          if (!cleaned.some((item) => item.id === 'psi')) {
            cleaned.unshift({ id: 'psi', name: 'psi', path: '' });
          }
          return cleaned;
        }
      }
    } catch { /* ignore */ }
    return [{ id: 'psi', name: 'psi', path: '' }];
  });
  const [openRepos, setOpenRepos] = useState<Record<string, boolean>>({});
  const [sidebarOpen, setSidebarOpen] = useState(true);
  const [rightOpen, setRightOpen] = useState(true);
  const [rightWidth, setRightWidth] = useState(286);
  const [resizingRight, setResizingRight] = useState(false);
  const [openFile, setOpenFile] = useState<string | null>(null);
  const [browserRequest, setBrowserRequest] = useState<BrowserOpenRequest | null>(null);
  const [tabFiles, setTabFiles] = useState<Record<string, string>>({});
  const fileViewWidthBefore = useRef(286);
  const [panelTabs, setPanelTabs] = useState<PanelTab[]>([{ id: 'select-initial', type: 'select' }]);
  const [activeTabId, setActiveTabId] = useState('select-initial');
  const [closingTabId, setClosingTabId] = useState<string | null>(null);
  const [openingTabId, setOpeningTabId] = useState<string | null>(null);
  const [settingsOpen, setSettingsOpen] = useState(() => new URLSearchParams(window.location.search).has('settings'));
  const [settingsSection, setSettingsSection] = useState<'general' | 'models' | 'mcps' | 'permissions'>('general');
  const [theme, setTheme] = useState<'Dark' | 'System' | 'Light'>(() => {
    try {
      const saved = localStorage.getItem('psi-code:theme');
      return saved === 'System' || saved === 'Light' ? saved : 'Dark';
    } catch { return 'Dark'; }
  });
  const [systemDark, setSystemDark] = useState(() => window.matchMedia('(prefers-color-scheme: dark)').matches);
  const resolvedTheme = theme === 'System' ? (systemDark ? 'dark' : 'light') : theme.toLowerCase();

  useEffect(() => {
    const timers = sideTimers.current;
    return () => { Object.values(timers).forEach((timer) => window.clearTimeout(timer)); };
  }, []);

  useEffect(() => {
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    const update = () => setSystemDark(media.matches);
    media.addEventListener('change', update);
    return () => media.removeEventListener('change', update);
  }, []);

  const [model, setModel] = useState(() => {
    try {
      const saved = localStorage.getItem('psi-code:model');
      if (saved && modelOptions.includes(saved)) return saved;
    } catch { /* ignore */ }
    return 'DeepSeek V4.1 Flash';
  });

  useEffect(() => {
    try { localStorage.setItem('psi-code:model', model); } catch { /* ignore */ }
  }, [model]);


  function changeTheme(next: string) {
    if (next !== 'Dark' && next !== 'System' && next !== 'Light') return;
    setTheme(next);
    try { localStorage.setItem('psi-code:theme', next); } catch { /* ignore */ }
  }
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [paletteQuery, setPaletteQuery] = useState('');
  const [commandMenuDismissed, setCommandMenuDismissed] = useState(false);
  const [commandMenuIndex, setCommandMenuIndex] = useState(0);
  const [commandQuery, setCommandQuery] = useState<string | null>(null);
  const [commandStart, setCommandStart] = useState<number | null>(null);
  const [queuedMessages, setQueuedMessages] = useState<QueuedMessage[]>([]);
  const [sideChats, setSideChats] = useState<Record<string, SideChatMessage[]>>({});
  const [sideBusy, setSideBusy] = useState<Record<string, boolean>>({});
  const [sideFocusTick, setSideFocusTick] = useState(0);
  const nativeFullscreen = useNativeFullscreen();
  const [contextOpen, setContextOpen] = useState(false);
  const [modelMenuOpen, setModelMenuOpen] = useState(false);
  const [permissionMenuOpen, setPermissionMenuOpen] = useState(false);
  const permissionMenuScrollRef = useRef<number | null>(null);
  const permissionMenuWasOpenRef = useRef(false);
  const permissionMenuSessionRef = useRef<string | null>(null);
  const [branch, setBranch] = useState(() => {
    try {
      const saved = localStorage.getItem('psi-code:branch');
      if (saved && branchOptions.includes(saved)) return saved;
    } catch { /* ignore */ }
    return 'main';
  });
  const [branchMenuOpen, setBranchMenuOpen] = useState(false);
  const [branchQuery, setBranchQuery] = useState('');
  const [questionRequest, setQuestionRequest] = useState<{ questions: HarnessQuestion[]; sessionId: string; engineQuestionId?: string } | null>(null);
  const [questionIndex, setQuestionIndex] = useState(0);
  const [questionSelections, setQuestionSelections] = useState<Record<string, string>>({});
  const [questionOtherTexts, setQuestionOtherTexts] = useState<Record<string, string>>({});
  const [compactedContexts, setCompactedContexts] = useState<Record<string, string>>({});
  const [pendingCompaction, setPendingCompaction] = useState<{ sourceId: string } | null>(null);

  useEffect(() => {
    try { localStorage.setItem('psi-code:branch', branch); } catch { /* ignore */ }
  }, [branch]);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let cancelled = false;
    void getWorkspaceRoot().then((root) => {
      if (cancelled || !root) return;
      const name = root.split(/[\\/]/).filter(Boolean).pop() || 'psi';
      setRepos((prev) => prev.map((repo) => (
        repo.id === 'psi' ? { ...repo, name, path: root } : repo
      )));
    }).catch(() => {});
    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    try { localStorage.setItem('psi-code:repos', JSON.stringify(repos)); } catch { /* ignore */ }
  }, [repos]);

  useEffect(() => {
    const timer = window.setTimeout(() => {
      try { localStorage.setItem(SESSIONS_STORAGE_KEY, JSON.stringify(sessions)); } catch { /* ignore */ }
    }, 250);
    return () => window.clearTimeout(timer);
  }, [sessions]);

  useEffect(() => {
    try { localStorage.setItem(ACTIVE_SESSION_STORAGE_KEY, activeId); } catch { /* ignore */ }
  }, [activeId]);

  useEffect(() => {
    if (sessions.length > 0 && !sessions.some((session) => session.id === activeId)) {
      setActiveId(sessions[0].id);
    }
  }, [sessions, activeId]);

  const [permissionMode, setPermissionMode] = useState<PermissionMode>(() => loadPermissionMode());
  const [planMode, setPlanMode] = useState(() => {
    try { return localStorage.getItem('psi-code:plan-mode') === 'true'; } catch { return false; }
  });
  const [contextLimit, setContextLimit] = useState(() => {
    try {
      // Bump existing installs to the 1M main-agent context once; later
      // `/context` choices remain respected.
      if (localStorage.getItem('psi-code:context-limit-1m') !== 'true') {
        localStorage.setItem('psi-code:context-limit-1m', 'true');
        localStorage.setItem('psi-code:context-limit', String(CONTEXT_LIMIT));
        return CONTEXT_LIMIT;
      }
      const saved = Number(localStorage.getItem('psi-code:context-limit'));
      if (Number.isFinite(saved) && saved >= 16000 && saved <= CONTEXT_LIMIT) return saved;
    } catch { /* ignore */ }
    return CONTEXT_LIMIT;
  });
  const [sendBehavior, setSendBehavior] = useState(() => {
    try {
      const saved = localStorage.getItem('psi-code:send-behavior');
      if (saved === 'Queue' || saved === 'Interrupt') return saved;
    } catch { /* ignore */ }
    return 'Steer';
  });

  useEffect(() => {
    try { localStorage.setItem('psi-code:send-behavior', sendBehavior); } catch { /* ignore */ }
  }, [sendBehavior]);

  useEffect(() => {
    try { localStorage.setItem('psi-code:plan-mode', String(planMode)); } catch { /* ignore */ }
  }, [planMode]);

  useEffect(() => {
    try { localStorage.setItem('psi-code:context-limit', String(contextLimit)); } catch { /* ignore */ }
  }, [contextLimit]);

  useEffect(() => {
    if (!settingsOpen) setSettingsSection('general');
  }, [settingsOpen]);

  useEffect(() => {
    try { localStorage.setItem(PERMISSION_MODE_STORAGE_KEY, permissionMode); } catch { /* ignore */ }
  }, [permissionMode]);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let cancelled = false;
    setEngineReady(false);
    setSessionActivity({});
    startEngine(permissionMode)
      .then(() => { if (!cancelled) setEngineReady(true); })
      .catch(() => { if (!cancelled) setEngineReady(false); });
    return () => { cancelled = true; };
  }, [permissionMode]);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let disposed = false;
    let stopUpdates: (() => void) | undefined;
    let stopPermissions: (() => void) | undefined;
    onEngineUpdate((payload) => {
      if (disposed || !payload.uiSessionId) return;
      if (payload.uiSessionId.startsWith('side:')) {
        const sideSessionId = payload.uiSessionId.slice(5);
        const update = payload.update;
        if (update.sessionUpdate !== 'agent_message_chunk') return;
        const content = update.content && typeof update.content === 'object'
          ? update.content as { type?: unknown; text?: unknown }
          : null;
        const text = content?.type === 'text' && typeof content.text === 'string' ? content.text : '';
        if (!text) return;
        setSideChats((prev) => {
          const list = prev[sideSessionId] ?? [];
          const last = list[list.length - 1];
          if (last && last.role === 'assistant') {
            return { ...prev, [sideSessionId]: [...list.slice(0, -1), { ...last, text: last.text + text }] };
          }
          return { ...prev, [sideSessionId]: [...list, { id: `side-assistant-${Date.now()}`, role: 'assistant' as const, text }] };
        });
        return;
      }
      if (payload.update.sessionUpdate === 'psi_steering_claimed') {
        const messageId = typeof payload.update.messageId === 'string' ? payload.update.messageId : '';
        if (messageId) {
          claimedSteeringIdsRef.current.add(messageId);
          setSessions((prev) => prev.map((session) => (
            session.id === payload.uiSessionId ? landSteeringMessage(session, messageId) : session
          )));
        }
        return;
      }
      if (payload.update.sessionUpdate === 'psi_main_turn') {
        if (payload.update.first === false) {
          setSessions((prev) => prev.map((session) => {
            if (session.id !== payload.uiSessionId) return session;
            const messages = session.messages.map((message) => message.role !== 'assistant' ? message : {
              ...message,
              working: false,
              tools: message.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
            });
            return {
              ...session,
              messages: [...messages, { id: uid(), role: 'assistant' as const, text: '', tools: [], working: true }],
            };
          }));
        }
        return;
      }
      if (payload.update.sessionUpdate === 'psi_subagent_user') {
        if (typeof payload.update.subagentName === 'string' && typeof payload.update.text === 'string') {
          setSessions((prev) => prev.map((session) => (
            session.id === payload.uiSessionId
              ? applySubagentUserMessage(session, payload.update.subagentName as string, payload.update.text as string)
              : session
          )));
        }
        return;
      }
      if (typeof payload.update.subagentName === 'string' && payload.update.subagentName) {
        setSessions((prev) => prev.map((session) => (
          session.id === payload.uiSessionId
            ? applySubagentUpdate(session, payload.update.subagentName as string, payload.update)
            : session
        )));
        return;
      }
      if (payload.update.sessionUpdate === 'psi_agent_activity') {
        const mainWorking = payload.update.mainWorking === true;
        const activeSubagents = typeof payload.update.activeSubagents === 'number'
          ? Math.max(0, Math.floor(payload.update.activeSubagents))
          : 0;
        const subagents = Array.isArray(payload.update.subagents)
          ? payload.update.subagents.flatMap((item) => {
              if (!item || typeof item !== 'object') return [];
              const entry = item as Record<string, unknown>;
              if (typeof entry.name !== 'string') return [];
              return [{
                id: typeof entry.id === 'string' ? entry.id : '',
                name: entry.name,
                activity: entry.activity === 'running' ? 'running' as const : 'inactive' as const,
              }];
            })
          : [];
        setSessionActivity((prev) => ({
          ...prev,
          [payload.uiSessionId as string]: { mainWorking, activeSubagents, subagents },
        }));
        if (!mainWorking) {
          setSessions((prev) => prev.map((session) => {
            if (session.id !== payload.uiSessionId) return session;
            return {
              ...session,
              messages: session.messages.map((message) => message.role !== 'assistant' ? message : {
                ...message,
                working: false,
                tools: message.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
              }),
            };
          }));
        }
        return;
      }
      setSessions((prev) => prev.map((session) => (
        session.id === payload.uiSessionId ? applyEngineUpdate(session, payload.update) : session
      )));
    }).then((unlisten) => { if (disposed) unlisten(); else stopUpdates = unlisten; }).catch(() => {});
    onEnginePermission((payload) => {
      if (!disposed) setEnginePermission(payload);
    }).then((unlisten) => { if (disposed) unlisten(); else stopPermissions = unlisten; }).catch(() => {});
    return () => {
      disposed = true;
      stopUpdates?.();
      stopPermissions?.();
    };
  }, []);
  const [engineReady, setEngineReady] = useState(false);
  const [sessionActivity, setSessionActivity] = useState<Record<string, SessionAgentActivity>>({});
  useCloudSync(sessions, repos, sessionActivity);
  const [enginePermission, setEnginePermission] = useState<EnginePermissionPayload | null>(null);
  const [contextRingProgress, setContextRingProgress] = useState(0);
  const [activeFile, setActiveFile] = useState('');
  const [renaming, setRenaming] = useState(false);
  const [titleDraft, setTitleDraft] = useState('');
  const [renamingSessionId, setRenamingSessionId] = useState<string | null>(null);
  const [sessionTitleDraft, setSessionTitleDraft] = useState('');
  const [sessionMenu, setSessionMenu] = useState<{ id: string; top: number; left: number } | null>(null);
  const [repoMenu, setRepoMenu] = useState<{ id: string; top: number; left: number } | null>(null);
  const [repoPendingDelete, setRepoPendingDelete] = useState<Repo | null>(null);
  const skipSessionRenameCommit = useRef(false);
  const endRef = useRef<HTMLDivElement>(null);
  const threadRef = useRef<HTMLDivElement>(null);
  const threadInnerRef = useRef<HTMLDivElement>(null);
  const followFeedRef = useRef(false);
  const anchoredUserRef = useRef<HTMLElement | null>(null);
  const claimedSteeringIdsRef = useRef<Set<string>>(new Set());
  const lastQuestionAnchorRef = useRef<string | null>(null);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const openLinkRef = useRef<(url: string) => void>(() => {});
  const commandMenuRef = useRef<HTMLDivElement>(null);
  const composerMirrorRef = useRef<HTMLDivElement>(null);
  const questionCardRef = useRef<HTMLFormElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const simulationTimer = useRef<number | null>(null);
  const sideTimers = useRef<Record<string, number>>({});
  const simulationRef = useRef<{ sessionId: string; messageId: string; step: number; phase: number; toolIndex: number } | null>(null);

  const active = sessions.find((s) => s.id === activeId) ?? sessions[0];
  const activeRepo = repos.find((repo) => repo.id === active?.repo) ?? repos[0];

  useEffect(() => {
    const path = activeRepo?.path ?? '';
    if (lastActiveRepoPathRef.current === path) return;
    const hadRepo = lastActiveRepoPathRef.current !== null;
    lastActiveRepoPathRef.current = path;
    if (!hadRepo) return;
    setOpenFile(null);
    setActiveFile('');
    setTabFiles({});
  }, [activeRepo?.path]);

  useEffect(() => {
    const onClick = (event: MouseEvent) => {
      const target = event.target as Element | null;
      const anchor = target?.closest('a');
      if (!anchor) return;
      const href = anchor.getAttribute('href');
      if (!href) return;
      const inMarkdown = Boolean(anchor.closest('.markdown'));
      const opensNewWindow = !inMarkdown && anchor.getAttribute('target') === '_blank';
      if (!inMarkdown && !opensNewWindow) return;
      let url: URL;
      try {
        url = new URL(href, window.location.href);
      } catch {
        return;
      }
      if (url.protocol !== 'http:' && url.protocol !== 'https:') {
        if (inMarkdown) event.preventDefault();
        return;
      }
      event.preventDefault();
      event.stopPropagation();
      openLinkRef.current(url.toString());
    };
    document.addEventListener('click', onClick);
    return () => document.removeEventListener('click', onClick);
  }, []);

  const busy = Boolean(busySessions[activeId]);
  const activePanelTab = panelTabs.find((tab) => tab.id === activeTabId) ?? panelTabs[0] ?? null;
  const activeType = activePanelTab?.type ?? null;
  const lastActiveMessage = active?.messages[active.messages.length - 1];
  const activeAgentActivity = active ? sessionActivity[active.id] : undefined;
  const activeSubagents = activeAgentActivity?.activeSubagents ?? 0;
  const mainAgentWorking = activeAgentActivity?.mainWorking ?? Boolean(lastActiveMessage?.tools?.some((tool) => tool.status === 'working'));
  const showAgentsWorking = activeSubagents > 0 && !mainAgentWorking;
  const hasWorkingTool = Boolean(lastActiveMessage?.tools?.some((tool) => tool.status === 'working'));
  const toolCount = active?.messages.reduce((count, message) => count + (message.tools?.length ?? 0), 0) ?? 0;
  const threadQuestionKey = questionRequest?.questions[questionIndex]?.id ?? null;

  useEffect(() => {
    const thread = threadRef.current;
    if (!thread) return;
    if (lastQuestionAnchorRef.current !== threadQuestionKey) {
      lastQuestionAnchorRef.current = threadQuestionKey;
      anchoredUserRef.current = null;
    }
    const end = endRef.current;
    const pinned = Boolean(pinnedSessions[activeId]);
    updateThreadBottomSpace(thread, threadInnerRef.current, end, pinned);
    const userMessages = thread.querySelectorAll<HTMLElement>('.message.user:not([data-steering="true"])');
    const lastUser = userMessages[userMessages.length - 1];
    const anchorLastUser = () => {
      if (!lastUser) return;
      anchoredUserRef.current = lastUser;
      const threadRect = thread.getBoundingClientRect();
      const userRect = lastUser.getBoundingClientRect();
      const target = thread.scrollTop + (userRect.top - threadRect.top) - 10;
      thread.scrollTo({ top: Math.max(0, target), behavior: 'smooth' });
    };
    if (busy) {
      if (pinned) {
        if (lastUser && anchoredUserRef.current !== lastUser) {
          followFeedRef.current = false;
          anchorLastUser();
          return;
        }
        if (followFeedRef.current && end) {
          end.scrollIntoView({ behavior: 'smooth', block: 'end' });
        }
        return;
      }
      if (!end) return;
      if (!followFeedRef.current) {
        const endBottom = end.getBoundingClientRect().bottom;
        const viewBottom = thread.getBoundingClientRect().bottom;
        if (endBottom > viewBottom + 1) followFeedRef.current = true;
      }
      if (followFeedRef.current) {
        end.scrollIntoView({ behavior: 'smooth', block: 'end' });
      } else if (lastUser && anchoredUserRef.current !== lastUser) {
        anchorLastUser();
      }
      return;
    }
    followFeedRef.current = false;
    if (pinned) {
      if (lastUser && anchoredUserRef.current !== lastUser) anchorLastUser();
      return;
    }
    anchoredUserRef.current = null;
    endRef.current?.scrollIntoView({ behavior: 'smooth', block: 'end' });
  }, [active?.messages.length, toolCount, activeId, busy, pinnedSessions, threadQuestionKey]);

  useEffect(() => {
    const thread = threadRef.current;
    const inner = threadInnerRef.current;
    if (!thread || !inner) return;
    const update = () => updateThreadBottomSpace(
      thread,
      inner,
      endRef.current,
      Boolean(pinnedSessions[activeId]),
    );
    update();
    const observer = new ResizeObserver(update);
    observer.observe(inner);
    observer.observe(thread);
    return () => observer.disconnect();
  }, [active?.messages.length, toolCount, activeId, busy, pinnedSessions, threadQuestionKey]);

  useEffect(() => {
    const el = textareaRef.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${Math.min(el.scrollHeight, 160)}px`;
  }, [input]);
  const commandMenuOpen = commandQuery !== null && !commandMenuDismissed;
  const filteredCommands = commandQuery === null
    ? []
    : slashCommands
        .filter((item) => `${item.command} ${item.description}`.toLowerCase().includes(commandQuery))
        .sort((left, right) => {
          const leftMatches = left.command.toLowerCase().startsWith(commandQuery) ? 0 : 1;
          const rightMatches = right.command.toLowerCase().startsWith(commandQuery) ? 0 : 1;
          return leftMatches - rightMatches;
        });

  useEffect(() => {
    if (input !== '') return;
    setCommandQuery(null);
    setCommandStart(null);
    setCommandMenuDismissed(false);
  }, [input]);

  useEffect(() => {
    setCommandMenuIndex(0);
  }, [commandQuery]);

  useEffect(() => {
    if (!commandMenuOpen) return;
    commandMenuRef.current?.querySelector<HTMLElement>('.command-menu-item.active')?.scrollIntoView({ block: 'nearest' });
  }, [commandMenuIndex, commandMenuOpen, commandQuery]);

  useEffect(() => () => {
    if (simulationTimer.current !== null) window.clearInterval(simulationTimer.current);
  }, []);

  useEffect(() => {
    const handler = (event: globalThis.KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        setPaletteOpen((open) => !open);
      }
      if (event.key === 'Escape') {
        setPaletteOpen(false);
        setSessionMenu(null);
        setRepoMenu(null);
        setRepoPendingDelete(null);
        setPermissionMenuOpen(false);
        setContextOpen(false);
        setModelMenuOpen(false);
        setBranchMenuOpen(false);
      }
    };
    window.addEventListener('keydown', handler);
    return () => window.removeEventListener('keydown', handler);
  }, []);

  useEffect(() => {
    if (!sessionMenu) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.session-menu') || target?.closest('.session-menu-button')) return;
      setSessionMenu(null);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [sessionMenu]);

  useEffect(() => {
    if (!repoMenu) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.repo-menu')) return;
      setRepoMenu(null);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [repoMenu]);

  const sortedSessions = useMemo(
    () => [...sessions].sort((a, b) => Number(Boolean(b.pinned)) - Number(Boolean(a.pinned))),
    [sessions],
  );

  useEffect(() => { activeIdRef.current = activeId; }, [activeId]);

  useEffect(() => {
    if (!pendingCompaction) return;
    const source = sessions.find((session) => session.id === pendingCompaction.sourceId);
    if (!source || busySessions[source.id]) return;
    const summaryMessage = [...source.messages].reverse().find((message) => message.role === 'assistant' && message.text.trim());
    if (!summaryMessage) return;
    const summary = summaryMessage.text.trim();
    if (summary.startsWith('Engine error:')) {
      setPendingCompaction(null);
      return;
    }
    const id = `chat-${Date.now()}`;
    const title = `Compacted · ${source.title.startsWith('/') ? 'chat' : source.title}`;
    const compacted: Session = {
      id,
      title,
      repo: source.repo,
      updatedAt: 'now',
      status: 'read',
      messages: [{ id: uid(), role: 'assistant', text: `**Compacted context**\n\n${summary}` }],
    };
    setSessions((prev) => [compacted, ...prev]);
    setCompactedContexts((prev) => ({ ...prev, [id]: summary }));
    setActiveId(id);
    setSessionBusy(id, false);
    setPendingCompaction(null);
  }, [pendingCompaction, sessions, busySessions]);

  const contextUsage = useMemo(
    () => estimateContextUsage(active?.messages ?? [], contextLimit),
    [active?.messages, contextLimit],
  );

  const activeQueuedMessages = queuedMessages.filter((item) => item.sessionId === activeId);
  const questionActive = questionRequest?.sessionId === activeId;
  const currentQuestion = questionActive && questionRequest
    ? questionRequest.questions[questionIndex] ?? questionRequest.questions[0] ?? null
    : null;
  const questionOptions = currentQuestion
    ? [...currentQuestion.options].sort((a, b) => Number(Boolean(b.recommended)) - Number(Boolean(a.recommended)))
    : [];
  const questionSelected = currentQuestion ? questionSelections[currentQuestion.id] : undefined;
  const questionOtherText = currentQuestion ? questionOtherTexts[currentQuestion.id] ?? '' : '';

  useEffect(() => {
    if (!engineReady || !isTauriRuntime() || questionRequest) return;
    let cancelled = false;
    const check = async () => {
      if (cancelled || questionRequest) return;
      try {
        const pending = await listAgentQuestions();
        const next = pending.find((item) => (!item.createdAt || Date.now() - item.createdAt < 15 * 60 * 1000)
          && sessions.some((session) => session.id === item.sessionId)
          && Array.isArray(item.questions) && item.questions.length > 0);
        if (!next || cancelled) return;
        if (activeIdRef.current !== next.sessionId) setActiveId(next.sessionId);
        setQuestionRequest({
          questions: next.questions as HarnessQuestion[],
          sessionId: next.sessionId,
          engineQuestionId: next.id,
        });
        setQuestionIndex(0);
        setQuestionSelections({});
        setQuestionOtherTexts({});
      } catch {}
    };
    void check();
    const timer = window.setInterval(check, 1400);
    return () => { cancelled = true; window.clearInterval(timer); };
  }, [engineReady, questionRequest, sessions]);

  useEffect(() => {
    if (!questionActive || !currentQuestion) return;
    const frame = window.requestAnimationFrame(() => {
      const firstOption = questionCardRef.current?.querySelector<HTMLButtonElement>('.question-options .question-option:not(.question-option-input-row)');
      if (firstOption && document.activeElement !== firstOption) firstOption.focus();
    });
    return () => window.cancelAnimationFrame(frame);
  }, [questionActive, questionIndex, currentQuestion?.id]);

  useEffect(() => {
    if (busy || queuedMessages.length === 0) return;
    if (isTauriRuntime() && !engineReady) return;
    const next = queuedMessages.find((item) => item.sessionId === activeId);
    if (!next) return;
    setQueuedMessages((prev) => prev.filter((item) => item.id !== next.id));
    send(next.text, next.attachments, next.sessionId);
  }, [busy, queuedMessages, activeId, engineReady]);

  useEffect(() => {
    const frame = window.requestAnimationFrame(() => setContextRingProgress(contextUsage.percent));
    return () => window.cancelAnimationFrame(frame);
  }, [contextUsage.percent]);

  useEffect(() => {
    if (!contextOpen) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.context-meter') || target?.closest('.context-popover')) return;
      setContextOpen(false);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [contextOpen]);

  useEffect(() => {
    if (!modelMenuOpen) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.composer-model-select')) return;
      setModelMenuOpen(false);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [modelMenuOpen]);

  useEffect(() => {
    if (!permissionMenuOpen) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.composer-permission-select')) return;
      setPermissionMenuOpen(false);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [permissionMenuOpen]);

  useEffect(() => {
    if (busy) setPermissionMenuOpen(false);
  }, [busy]);

  useEffect(() => {
    const thread = threadRef.current;
    if (permissionMenuOpen) {
      permissionMenuWasOpenRef.current = true;
      permissionMenuScrollRef.current = thread?.scrollTop ?? null;
      permissionMenuSessionRef.current = activeIdRef.current;
      if (!thread) return;
      const remember = () => {
        permissionMenuScrollRef.current = threadRef.current?.scrollTop ?? null;
      };
      thread.addEventListener('scroll', remember, { passive: true });
      return () => thread.removeEventListener('scroll', remember);
    }
    if (!permissionMenuWasOpenRef.current) return;
    permissionMenuWasOpenRef.current = false;
    const top = permissionMenuScrollRef.current;
    if (top == null) return;
    let cancelled = false;
    const restore = () => {
      const current = threadRef.current;
      if (cancelled || !current || busy || permissionMenuSessionRef.current !== activeIdRef.current) return;
      if (Math.abs(current.scrollTop - top) > 1) current.scrollTop = top;
    };
    let frame = window.requestAnimationFrame(() => {
      restore();
      frame = window.requestAnimationFrame(restore);
    });
    const timer = window.setTimeout(restore, 100);
    const timer2 = window.setTimeout(restore, 260);
    return () => {
      cancelled = true;
      window.cancelAnimationFrame(frame);
      window.clearTimeout(timer);
      window.clearTimeout(timer2);
    };
  }, [permissionMenuOpen, busy]);

  useEffect(() => {
    if (!branchMenuOpen) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Element | null;
      if (target?.closest('.composer-branch-select')) return;
      setBranchMenuOpen(false);
    };
    document.addEventListener('pointerdown', close, true);
    return () => document.removeEventListener('pointerdown', close, true);
  }, [branchMenuOpen]);

  useEffect(() => {
    if (!modelMenuOpen) return;
    const zoom = () => setModelMenuOpen(false);
    window.addEventListener('resize', zoom);
    return () => window.removeEventListener('resize', zoom);
  }, [modelMenuOpen]);

  function setSessionBusy(sessionId: string, working: boolean) {
    setBusySessions((prev) => (prev[sessionId] === working ? prev : { ...prev, [sessionId]: working }));
  }

  function createChatInRepo(repoId: string) {
    if (!isTauriRuntime()) stop();
    const session: Session = {
      id: `chat-${Date.now()}`,
      title: 'New chat',
      repo: repoId,
      updatedAt: 'now',
      status: 'read',
      messages: [],
    };
    setSessions((prev) => [session, ...prev]);
    setActiveId(session.id);
    setInput('');
    setSessionBusy(session.id, false);
    setSettingsOpen(false);
    setOpenRepos((prev) => ({ ...prev, [repoId]: true }));
    window.setTimeout(() => textareaRef.current?.focus(), 0);
  }

  function newChat() {
    createChatInRepo(active?.repo ?? repos[0]?.id ?? 'psi');
  }

  function repoPathForSession(sessionId: string): string | null {
    const session = sessions.find((item) => item.id === sessionId);
    return repos.find((repo) => repo.id === session?.repo)?.path || null;
  }

  async function addRepository() {
    if (!isTauriRuntime()) return;
    let selected: string | string[] | null = null;
    try {
      selected = await openDialog({
        directory: true,
        multiple: false,
        title: 'Choose a repository folder',
      });
    } catch {
      return;
    }
    const path = typeof selected === 'string' ? selected.replace(/\/+$/, '') : '';
    if (!path) return;
    const existing = repos.find((repo) => repo.path.replace(/\/+$/, '') === path);
    if (existing) {
      setOpenRepos((prev) => ({ ...prev, [existing.id]: true }));
      createChatInRepo(existing.id);
      return;
    }
    const repo: Repo = {
      id: `repo-${Date.now()}`,
      name: path.split(/[\\/]/).filter(Boolean).pop() || 'repo',
      path,
    };
    setRepos((prev) => [...prev, repo]);
    setOpenRepos((prev) => ({ ...prev, [repo.id]: true }));
    createChatInRepo(repo.id);
  }

  function answerForQuestion(
    question: HarnessQuestion,
    selections = questionSelections,
    texts = questionOtherTexts,
  ) {
    const selected = selections[question.id];
    if (!selected) return null;
    if (selected === 'other') return texts[question.id]?.trim() || null;
    return question.options.find((item) => item.id === selected)?.label ?? null;
  }

  function finishQuestionSet(
    selections = questionSelections,
    texts = questionOtherTexts,
  ) {
    if (!questionRequest) return;
    const sessionId = questionRequest.sessionId;
    const answers: QuestionAnswer[] = questionRequest.questions
      .map((question) => {
        const answer = answerForQuestion(question, selections, texts);
        return answer ? { question: question.title, answer } : null;
      })
      .filter((entry): entry is QuestionAnswer => entry !== null);

    if (answers.length > 0) {
      const answerMessage: Message = {
        id: uid(),
        role: 'assistant',
        text: '',
        questionAnswers: answers,
      };
      setSessions((prev) =>
        prev.map((s) =>
          s.id === sessionId
            ? { ...s, updatedAt: 'now', messages: [...s.messages, answerMessage] }
            : s,
        ),
      );
    }

    const engineQuestionId = questionRequest.engineQuestionId;
    setQuestionRequest(null);
    setQuestionIndex(0);
    setQuestionSelections({});
    setQuestionOtherTexts({});
    if (engineQuestionId) {
      void answerAgentQuestion(engineQuestionId, answers);
      if (answers.length > 0) {
        const continuation: Message = { id: uid(), role: 'assistant', text: '', tools: [], working: true };
        setSessions((prev) => prev.map((s) =>
          s.id === sessionId ? { ...s, messages: [...s.messages, continuation] } : s,
        ));
      }
      return;
    }
    beginAssistantWork(sessionId);
  }

  function chooseQuestion(optionId: string) {
    if (!questionRequest || !currentQuestion) return;
    const nextSelections = { ...questionSelections, [currentQuestion.id]: optionId };
    setQuestionSelections(nextSelections);
    if (questionIndex < questionRequest.questions.length - 1) {
      setQuestionIndex((index) => index + 1);
      return;
    }
    finishQuestionSet(nextSelections, questionOtherTexts);
  }

  function chooseRecommendedQuestion() {
    if (!currentQuestion) return;
    const recommended = questionOptions.find((option) => option.recommended) ?? questionOptions[0];
    if (recommended) chooseQuestion(recommended.id);
  }

  function continueQuestionFlow() {
    if (!questionRequest || !questionSelected) return;
    if (questionSelected === 'other' && !questionOtherText.trim()) return;
    if (questionIndex < questionRequest.questions.length - 1) {
      setQuestionIndex((index) => index + 1);
      return;
    }
    finishQuestionSet();
  }

  function skipQuestion() {
    if (!questionRequest) return;
    const current = questionRequest.questions[questionIndex];
    if (!current) return;
    const nextSelections = { ...questionSelections };
    delete nextSelections[current.id];
    const nextTexts = { ...questionOtherTexts };
    delete nextTexts[current.id];
    if (questionIndex < questionRequest.questions.length - 1) {
      setQuestionSelections(nextSelections);
      setQuestionOtherTexts(nextTexts);
      setQuestionIndex((index) => index + 1);
      return;
    }
    finishQuestionSet(nextSelections, nextTexts);
  }

  function beginAssistantWork(sessionId: string) {
    const assistantId = uid();
    const assistant: Message = { id: assistantId, role: 'assistant', text: '', tools: [], working: true };
    setSessions((prev) =>
      prev.map((s) =>
        s.id === sessionId ? { ...s, messages: [...s.messages, assistant] } : s,
      ),
    );
    startSimulation(sessionId, assistantId);
  }

  function appendCommandNotice(sessionId: string, command: string, notice: string) {
    setSessions((prev) => prev.map((session) => session.id === sessionId ? {
      ...session,
      updatedAt: 'now',
      messages: [
        ...session.messages,
        { id: uid(), role: 'user' as const, text: command, time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) },
        { id: uid(), role: 'assistant' as const, text: notice },
      ],
    } : session));
  }

  function buildEnginePrompt(sessionId: string, text: string, usePlan?: boolean) {
    const context = compactedContexts[sessionId];
    const plan = usePlan ?? planMode;
    const parts: string[] = [];
    if (context) {
      parts.push(`Context from an earlier conversation that was compacted to save tokens. Use it as background and do not repeat it unless relevant:\n\n${context}`);
      setCompactedContexts((prev) => {
        if (!(sessionId in prev)) return prev;
        const next = { ...prev };
        delete next[sessionId];
        return next;
      });
    }
    if (plan) {
      parts.push('Plan mode is on. Do not edit files, run mutating commands, or change external state. Inspect read-only as needed and return a concrete implementation plan. The user request follows.');
    }
    parts.push(text);
    return parts.join('\n\n');
  }

  function startEngineTurn(sessionId: string, text: string, attached: ComposerAttachment[], engineTextOverride?: string) {
    attached = attached.slice(0, MAX_MESSAGE_IMAGES);
    setPinnedSessions((prev) => prev[sessionId] ? prev : { ...prev, [sessionId]: true });
    const messageText = text || `[${attached.length} image${attached.length === 1 ? '' : 's'} attached]`;
    const user: Message = {
      id: uid(),
      role: 'user',
      text: messageText,
      time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }),
      ...(attached.length ? { attachments: attached.map(({ id, name, mediaType, thumbnail }) => ({ id, name, mediaType, thumbnail })) } : {}),
    };
    const assistantId = uid();
    const assistant: Message = { id: assistantId, role: 'assistant', text: '', tools: [], working: true };
    setSessions((prev) => prev.map((session) => (
      session.id === sessionId
        ? {
            ...session,
            title: session.messages.length === 0 ? titleFor(messageText) : session.title,
            updatedAt: 'now',
            status: 'read',
            messages: [...session.messages, user, assistant],
          }
        : session
    )));
    attached.forEach((item) => URL.revokeObjectURL(item.url));
    setSessionBusy(sessionId, true);
    const engineAttachments = attached.map((item) => ({ mimeType: item.mediaType, data: item.data }));
    void promptEngine(sessionId, engineTextOverride ?? messageText, model, permissionMode, repoPathForSession(sessionId), engineAttachments)
      .then(() => {
        setSessions((prev) => prev.map((session) => session.id !== sessionId ? session : {
          ...session,
          messages: session.messages.map((message) => message.role !== 'assistant' ? message : {
            ...message,
            working: false,
            tools: message.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
          }),
        }));
        setEnginePermission((current) => current?.uiSessionId === sessionId ? null : current);
        if (activeIdRef.current !== sessionId) {
          setSessions((prev) => prev.map((session) => session.id === sessionId ? { ...session, status: 'unread' } : session));
        }
        setSessionBusy(sessionId, false);
      })
      .catch((error: unknown) => {
        const message = typeof error === 'string' ? error : error instanceof Error ? error.message : 'Engine error';
        setSessions((prev) => prev.map((session) => session.id !== sessionId ? session : {
          ...session,
          messages: session.messages.map((item) => item.role !== 'assistant' ? item : {
            ...item,
            working: false,
            tools: item.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
            ...(item.id === assistantId ? {
              text: item.text ? `${item.text}\n\nEngine error: ${message}` : `Engine error: ${message}`,
            } : {}),
          }),
        }));
        setEnginePermission((current) => current?.uiSessionId === sessionId ? null : current);
        setSessionBusy(sessionId, false);
      });
  }

  function startNewTurn(sessionId: string, text: string, attached: ComposerAttachment[]) {
    attached = attached.slice(0, MAX_MESSAGE_IMAGES);
    setPinnedSessions((prev) => prev[sessionId] ? prev : { ...prev, [sessionId]: true });
    const messageText = text || `[${attached.length} image${attached.length === 1 ? '' : 's'} attached]`;
    const user: Message = {
      id: uid(),
      role: 'user',
      text: messageText,
      time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }),
      ...(attached.length ? { attachments: attached.map(({ id, name, mediaType, thumbnail }) => ({ id, name, mediaType, thumbnail })) } : {}),
    };
    setSessions((prev) =>
      prev.map((s) =>
        s.id === sessionId
          ? {
              ...s,
              title: s.messages.length === 0 ? titleFor(messageText) : s.title,
              updatedAt: 'now',
              status: 'read',
              messages: [...s.messages, user],
            }
          : s,
      ),
    );
    attached.forEach((item) => URL.revokeObjectURL(item.url));
    setSessionBusy(sessionId, true);
    setQuestionRequest({ questions: mockHarnessQuestions.slice(0, MAX_HARNESS_QUESTIONS), sessionId });
    setQuestionIndex(0);
    setQuestionSelections({});
    setQuestionOtherTexts({});
  }

  function appendSteeringMessage(sessionId: string, text: string, attached: ComposerAttachment[]) {
    attached = attached.slice(0, MAX_MESSAGE_IMAGES);
    const messageText = text || `[${attached.length} image${attached.length === 1 ? '' : 's'} attached]`;
    const messageId = uid();
    const user: Message = {
      id: messageId,
      role: 'user',
      text: messageText,
      time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }),
      tag: 'steering',
      steered: true,
      ...(attached.length ? { attachments: attached.map(({ id, name, mediaType, thumbnail }) => ({ id, name, mediaType, thumbnail })) } : {}),
    };
    setSessions((prev) =>
      prev.map((s) =>
        s.id === sessionId
          ? { ...s, updatedAt: 'now', messages: [...s.messages, user] }
          : s,
      ),
    );
    attached.forEach((item) => URL.revokeObjectURL(item.url));
    return messageId;
  }

  function removeQueuedMessage(id: string) {
    setQueuedMessages((prev) => {
      const target = prev.find((item) => item.id === id);
      target?.attachments.forEach((item) => URL.revokeObjectURL(item.url));
      return prev.filter((item) => item.id !== id);
    });
  }

  function messageSubagent(name: string, text: string) {
    const trimmed = text.trim();
    if (!trimmed) return;
    if (isTauriRuntime()) void sendSubagentMessage(activeId, name, trimmed).catch(() => {});
  }

  function send(raw?: string, attachedOverride?: ComposerAttachment[], targetSessionId?: string) {
    const text = (raw ?? input).trim();
    const attached = (attachedOverride ?? attachments).slice(0, MAX_MESSAGE_IMAGES);
    const targetId = targetSessionId ?? active?.id;
    if (!targetId || (!text && attached.length === 0)) return;
    if (attached.length > 0 && !modelSupportsImages(model)) return;

    const command = text.match(/^\/([^\s]+)(?:\s+([\s\S]*))?$/);
    const clearComposer = () => {
      if (attachedOverride === undefined) {
        setInput('');
        setAttachments([]);
      }
    };
    if (command && command[1].toLowerCase() === 'side') {
      clearComposer();
      openSideChat(command[2]?.trim());
      return;
    }
    if (command && ['permissions', 'context', 'plan', 'recap', 'security-review', 'compact'].includes(command[1].toLowerCase())) {
      const name = command[1].toLowerCase();
      const args = (command[2] ?? '').trim();
      const targetBusy = Boolean(busySessions[targetId]);
      if (name === 'permissions') {
        if (!args) {
          setSettingsSection('permissions');
          setSettingsOpen(true);
          clearComposer();
          return;
        }
        const nextMode = args.toLowerCase();
        if (nextMode !== 'ask' && nextMode !== 'auto') {
          appendCommandNotice(targetId, text, 'Use `/permissions ask` or `/permissions auto`.');
          clearComposer();
          return;
        }
        if (targetBusy) {
          appendCommandNotice(targetId, text, 'Finish the current turn before changing permission mode.');
          clearComposer();
          return;
        }
        setPermissionMode(nextMode);
        appendCommandNotice(targetId, text, `Permission mode set to **${nextMode === 'auto' ? 'Auto' : 'Ask'}**.`);
        clearComposer();
        return;
      }
      if (name === 'context') {
        if (!args) {
          setContextOpen(true);
          clearComposer();
          return;
        }
        const match = args.replace(/[,_\s]/g, '').match(/^(\d+(?:\.\d+)?)(k|m)?$/i);
        if (!match) {
          appendCommandNotice(targetId, text, 'Use `/context <number>` (for example `/context 200000` or `/context 256k`).');
          clearComposer();
          return;
        }
        const suffix = (match[2] || '').toLowerCase();
        const value = Math.round(Number(match[1]) * (suffix === 'm' ? 1_000_000 : suffix === 'k' ? 1_000 : 1));
        if (!Number.isFinite(value) || value < 16000 || value > CONTEXT_LIMIT) {
          appendCommandNotice(targetId, text, 'Context window must be between **16,000** and **1,000,000** tokens.');
          clearComposer();
          return;
        }
        setContextLimit(value);
        clearComposer();
        return;
      }
      if (name === 'plan') {
        if (!args) {
          const next = !planMode;
          setPlanMode(next);
          appendCommandNotice(targetId, text, next ? 'Plan mode is **on**. I’ll plan without editing until you turn it off with `/plan off`.' : 'Plan mode is **off**.');
          clearComposer();
          return;
        }
        if (args.toLowerCase() === 'off') {
          setPlanMode(false);
          appendCommandNotice(targetId, text, 'Plan mode is **off**.');
          clearComposer();
          return;
        }
        if (!engineReady || !isTauriRuntime()) {
          appendCommandNotice(targetId, text, 'The live engine is not connected.');
          clearComposer();
          return;
        }
        if (targetBusy) {
          appendCommandNotice(targetId, text, 'Finish the current turn before starting a plan.');
          clearComposer();
          return;
        }
        const enginePrompt = buildEnginePrompt(targetId, args, true);
        clearComposer();
        startEngineTurn(targetId, text, [], enginePrompt);
        return;
      }
      if (name === 'recap' || name === 'security-review') {
        if (!engineReady || !isTauriRuntime()) {
          appendCommandNotice(targetId, text, 'The live engine is not connected.');
          clearComposer();
          return;
        }
        if (targetBusy) {
          appendCommandNotice(targetId, text, 'Finish the current turn before running this command.');
          clearComposer();
          return;
        }
        const instruction = name === 'recap'
          ? 'Recap this session’s current state and recent work. Include the goal, what changed, what is verified, open issues, and the next best step. Be concise and do not use tools.'
          : 'Perform a focused security review of the current repository changes and the most security-sensitive code paths. Look for secret exposure, auth bypasses, unsafe command execution, data exfiltration, and dependency risk. Do not modify files. Return only concrete findings with file and line references, plus any important areas you could not verify.';
        const enginePrompt = buildEnginePrompt(targetId, instruction, false);
        clearComposer();
        startEngineTurn(targetId, text, [], enginePrompt);
        return;
      }
      if (name === 'compact') {
        if (!engineReady || !isTauriRuntime()) {
          appendCommandNotice(targetId, text, 'The live engine is not connected.');
          clearComposer();
          return;
        }
        if (targetBusy) {
          appendCommandNotice(targetId, text, 'Finish the current turn before compacting the conversation.');
          clearComposer();
          return;
        }
        const instruction = 'Summarize this conversation as a compact handoff for continuing work in a fresh context. Include the goal, key decisions, changed files, commands and tests run, verified results, open issues, and next steps. Output only the summary and do not use tools.';
        const enginePrompt = buildEnginePrompt(targetId, instruction, false);
        setPendingCompaction({ sourceId: targetId });
        clearComposer();
        startEngineTurn(targetId, text, [], enginePrompt);
        return;
      }
    }

    if (isTauriRuntime()) {
      if (busy || !engineReady) {
        // Steer is a real mid-turn injection when the engine supports it. Show
        // it immediately; if the bridge rejects it, fall back to the queue.
        if (
          busy
          && engineReady
          && sendBehavior === 'Steer'
          && targetSessionId === undefined
          && attached.length === 0
        ) {
          const optimisticId = appendSteeringMessage(targetId, text, attached);
          if (attachedOverride === undefined) {
            setInput('');
            setAttachments([]);
          }
          void steerEngine(targetId, text).then((result) => {
            const engineMessageId = typeof result.messageId === 'string' ? result.messageId : undefined;
            if (!engineMessageId) return;
            const claimed = claimedSteeringIdsRef.current.has(engineMessageId);
            setSessions((prev) => prev.map((session) => {
              if (session.id !== targetId) return session;
              const withId: Session = {
                ...session,
                messages: session.messages.map((item) => item.id === optimisticId ? { ...item, engineMessageId } : item),
              };
              return claimed ? landSteeringMessage(withId, engineMessageId) : withId;
            }));
          }).catch((error: unknown) => {
            const message = typeof error === 'string'
              ? error
              : error instanceof Error ? error.message : 'Steer failed';
            setSessions((prev) => prev.map((session) => session.id !== targetId ? session : {
              ...session,
              messages: session.messages.filter((item) => item.id !== optimisticId),
            }));
            setQueuedMessages((prev) => [
              ...prev,
              { id: uid(), text, attachments: attached, sessionId: targetId },
            ]);
            console.warn(`Engine steer failed; queued the message instead: ${message}`);
          });
          return;
        }
        setQueuedMessages((prev) => [...prev, { id: uid(), text, attachments: attached, sessionId: targetId }]);
        if (busy && engineReady && sendBehavior === 'Interrupt') {
          // Cancel the in-flight turn. The queued message is sent when the
          // current prompt settles and busy clears, not before the ACP turn ends.
          void cancelEngine(targetId);
        }
        if (attachedOverride === undefined) {
          setInput('');
          setAttachments([]);
        }
        return;
      }
      if (attachedOverride === undefined) {
        setInput('');
        setAttachments([]);
      }
      startEngineTurn(targetId, text, attached, buildEnginePrompt(targetId, text));
      return;
    }

    if (busy) {
      if (sendBehavior === 'Queue') {
        setQueuedMessages((prev) => [
          ...prev,
          { id: uid(), text, attachments: attached, sessionId: targetId },
        ]);
        setInput('');
        setAttachments([]);
        return;
      }
      if (sendBehavior === 'Steer') {
        appendSteeringMessage(targetId, text, attached);
        setInput('');
        setAttachments([]);
        return;
      }
      if (sendBehavior === 'Interrupt') {
        stop();
      }
    }

    if (attachedOverride === undefined) {
      setInput('');
      setAttachments([]);
    }
    startNewTurn(targetId, text, attached);
  }
  async function addAttachments(files: FileList | File[] | null) {
    if (!files) return;
    const room = Math.max(0, MAX_MESSAGE_IMAGES - attachments.length);
    if (room === 0) return;
    const next = await attachmentsFromFiles(Array.from(files).slice(0, room));
    if (next.length) setAttachments((prev) => [...prev, ...next].slice(0, MAX_MESSAGE_IMAGES));
  }

  function removeAttachment(id: string) {
    setAttachments((prev) => {
      const target = prev.find((item) => item.id === id);
      if (target) URL.revokeObjectURL(target.url);
      return prev.filter((item) => item.id !== id);
    });
  }

  function refreshSlashQuery(value: string, caret: number) {
    const before = value.slice(0, caret);
    const match = before.match(/(?:^|\s)\/([^\s]*)$/);
    if (!match) {
      setCommandQuery(null);
      setCommandStart(null);
      return;
    }
    setCommandQuery(match[1].toLowerCase());
    setCommandStart(caret - match[1].length - 1);
  }

  function applySlashCommand(command: SlashCommand) {
    if (command.command === 'side') {
      setInput('');
      setAttachments([]);
      setCommandQuery(null);
      setCommandStart(null);
      setCommandMenuDismissed(true);
      setCommandMenuIndex(0);
      openSideChat();
      return;
    }
    if (command.command !== 'context') {
      setInput('');
      setAttachments([]);
      setCommandQuery(null);
      setCommandStart(null);
      setCommandMenuDismissed(true);
      setCommandMenuIndex(0);
      send(`/${command.command}`, []);
      return;
    }
    const textarea = textareaRef.current;
    if (!textarea || commandStart === null) return;
    const label = `/${command.command}`;
    const end = textarea.selectionEnd;
    const following = input.slice(end);
    const trailing = /^\s/.test(following) ? '' : ' ';
    const next = `${input.slice(0, commandStart)}${label}${trailing}${following}`;
    setInput(next);
    setCommandQuery(null);
    setCommandStart(null);
    setCommandMenuDismissed(true);
    setCommandMenuIndex(0);
    const caret = commandStart + label.length + trailing.length;
    requestAnimationFrame(() => {
      const editor = textareaRef.current;
      if (!editor) return;
      editor.focus();
      editor.setSelectionRange(caret, caret);
    });
  }

  function onKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (commandMenuOpen) {
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        setCommandMenuIndex((index) => filteredCommands.length ? (index + 1) % filteredCommands.length : 0);
        return;
      }
      if (event.key === 'ArrowUp') {
        event.preventDefault();
        setCommandMenuIndex((index) => filteredCommands.length ? (index - 1 + filteredCommands.length) % filteredCommands.length : 0);
        return;
      }
      if (event.key === 'Escape') {
        event.preventDefault();
        setCommandMenuDismissed(true);
        return;
      }
      if ((event.key === 'Enter' && !event.shiftKey) || event.key === 'Tab') {
        if (filteredCommands.length > 0) {
          event.preventDefault();
          applySlashCommand(filteredCommands[Math.min(commandMenuIndex, filteredCommands.length - 1)]);
          return;
        }
      }
    }
    if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault();
      send();
    }
  }

  function startSimulation(sessionId: string, messageId: string) {
    if (simulationTimer.current !== null) window.clearInterval(simulationTimer.current);
    simulationRef.current = { sessionId, messageId, step: 0, phase: 0, toolIndex: 0 };
    const tick = () => {
      const sim = simulationRef.current;
      if (!sim) return;
      const sessionId = sim.sessionId;
      const currentMessageId = sim.messageId;
      const phaseIndex = sim.phase % SIMULATION_PHASES.length;
      const currentPhase = SIMULATION_PHASES[phaseIndex];

      if (sim.toolIndex >= currentPhase.actions.length) {
        const nextPhaseIndex = (phaseIndex + 1) % SIMULATION_PHASES.length;
        const nextMessageId = uid();
        const nextAction = SIMULATION_PHASES[nextPhaseIndex].actions[0];
        const updateText = SIMULATION_UPDATES[sim.phase % SIMULATION_UPDATES.length];
        const step = sim.step;
        sim.step += 1;
        const tool: ToolCard = {
          id: `${nextMessageId}-sim-${step}`,
          name: nextAction.name,
          label: nextAction.label,
          detail: nextAction.detail,
          meta: nextAction.meta,
          status: 'working',
        };
        setSessions((prev) =>
          prev.map((s) =>
            s.id !== sessionId
              ? s
              : {
                  ...s,
                  updatedAt: 'now',
                  messages: [
                    ...s.messages.map((m) =>
                      m.id === currentMessageId
                        ? { ...m, tools: m.tools?.map((t) => ({ ...t, status: 'done' as const })) }
                        : m,
                    ),
                    { id: nextMessageId, role: 'assistant', text: updateText, tools: [tool] },
                  ],
                },
          ),
        );
        sim.messageId = nextMessageId;
        sim.phase = nextPhaseIndex;
        sim.toolIndex = 1;
        return;
      }

      const action = currentPhase.actions[sim.toolIndex];
      const step = sim.step;
      sim.step += 1;
      const tool: ToolCard = {
        id: `${currentMessageId}-sim-${step}`,
        name: action.name,
        label: action.label,
        detail: action.detail,
        meta: action.meta,
        status: 'working',
      };

      setSessions((prev) =>
        prev.map((s) =>
          s.id !== sessionId
            ? s
            : {
                ...s,
                updatedAt: 'now',
                messages: s.messages.map((m) =>
                  m.id !== currentMessageId
                    ? m
                    : {
                        ...m,
                        tools: [...(m.tools ?? []).map((t) => ({ ...t, status: 'done' as const })), tool],
                      },
                ),
              },
        ),
      );
      sim.phase = phaseIndex;
      sim.toolIndex += 1;
    };
    tick();
    simulationTimer.current = window.setInterval(tick, 850);
  }

  function stop() {
    if (engineReady) {
      void cancelEngine(activeId);
      setSessions((prev) => prev.map((s) => s.id !== activeId ? s : {
        ...s,
        messages: s.messages.map((m) => m.working || m.tools?.some((tool) => tool.status === 'working') ? {
          ...m,
          working: false,
          tools: m.tools?.map((tool) => tool.status === 'working' ? { ...tool, status: 'done' as const } : tool),
        } : m),
      }));
    }
    setQuestionRequest(null);
    setQuestionIndex(0);
    setQuestionSelections({});
    setQuestionOtherTexts({});
    if (simulationTimer.current !== null) {
      window.clearInterval(simulationTimer.current);
      simulationTimer.current = null;
    }
    const sim = simulationRef.current;
    simulationRef.current = null;
    if (sim) {
      setSessions((prev) =>
        prev.map((s) =>
          s.id !== sim.sessionId
            ? s
            : {
                ...s,
                messages: s.messages.map((m) =>
                  m.id !== sim.messageId
                    ? m
                    : {
                        ...m,
                        text: m.text || 'Stopped.',
                        tools: m.tools?.map((t) => ({ ...t, status: 'done' as const })),
                      },
                ),
              },
        ),
      );
    }
    setSessionBusy(activeId, false);
  }

  function addTab(type: TabType = 'select') {
    if (openFile !== null) {
      setOpenFile(null);
      setActiveFile('');
      setRightWidth(fileViewWidthBefore.current);
    }
    const id = `tab-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
    setPanelTabs((prev) => [...prev, { id, type }]);
    setActiveTabId(id);
    setOpeningTabId(id);
    window.setTimeout(() => {
      setOpeningTabId((current) => (current === id ? null : current));
    }, TAB_MOTION_MS);
  }

  function openBrowserFromLink(url: string) {
    const browserTab = panelTabs.find((tab) => tab.type === 'browser');
    if (openFile !== null) {
      setOpenFile(null);
      setActiveFile('');
      setRightWidth(fileViewWidthBefore.current);
    }
    if (browserTab) setActiveTabId(browserTab.id);
    else addTab('browser');
    setRightOpen(true);
    setRightWidth((width) => Math.min(720, Math.max(width, 560)));
    setBrowserRequest({ url, id: Date.now() + Math.random() });
  }

  function openUiLink(url: string) {
    let parsed: URL;
    try {
      parsed = new URL(url, window.location.href);
    } catch {
      return;
    }
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return;
    const host = parsed.hostname.replace(/^\[|\]$/g, '').toLowerCase();
    const local = host === 'localhost' || host === '127.0.0.1' || host === '0.0.0.0' || host === '::1' || host.endsWith('.localhost');
    if (local) {
      openBrowserFromLink(parsed.toString());
      return;
    }
    if (isTauriRuntime()) {
      void openExternalUrl(parsed.toString()).catch(() => openBrowserFromLink(parsed.toString()));
    } else {
      void openExternalUrl(parsed.toString()).catch(() => {});
    }
  }

  openLinkRef.current = openUiLink;

  function openSubagents() {
    const subagentTab = panelTabs.find((tab) => tab.type === 'subagents');
    if (subagentTab) {
      setActiveTabId(subagentTab.id);
    } else {
      addTab('subagents');
    }
    setRightOpen(true);
  }

  function openSideChat(question?: string) {
    const sideTab = panelTabs.find((tab) => tab.type === 'side');
    if (sideTab) {
      if (openFile !== null) {
        setOpenFile(null);
        setActiveFile('');
        setRightWidth(fileViewWidthBefore.current);
      }
      setActiveTabId(sideTab.id);
    } else {
      addTab('side');
    }
    setRightOpen(true);
    setRightWidth((width) => Math.min(720, Math.max(width, 360)));
    setSideFocusTick((tick) => tick + 1);
    if (question?.trim()) window.setTimeout(() => sendSideMessage(question.trim(), [], activeId), 0);
  }

  function stopAllRunningSubagents(sessionId: string = activeId) {
    if (isTauriRuntime()) void stopAllSubagents(sessionId).catch(() => {});
  }

  function stopSideMessage(sessionId: string = activeId) {
    const timer = sideTimers.current[sessionId];
    if (timer !== undefined) {
      window.clearTimeout(timer);
      delete sideTimers.current[sessionId];
      setSideBusy((prev) => ({ ...prev, [sessionId]: false }));
      return;
    }
    if (isTauriRuntime()) void cancelSideEngine(`side:${sessionId}`).catch(() => {});
  }

  function sendSideMessage(text: string, attachments: AttachmentDraft[] = [], sessionId: string = activeId) {
    attachments = attachments.slice(0, MAX_MESSAGE_IMAGES);
    const trimmed = text.trim();
    if ((!trimmed && attachments.length === 0) || sideBusy[sessionId]) return;
    const session = sessions.find((item) => item.id === sessionId);
    if (!session) return;
    const promptText = trimmed || `[${attachments.length} image${attachments.length === 1 ? '' : 's'} attached]`;
    setSideChats((prev) => ({
      ...prev,
      [sessionId]: [
        ...(prev[sessionId] ?? []),
        { id: uid(), role: 'user' as const, text: trimmed, ...(attachments.length ? { attachments } : {}) },
      ],
    }));
    setSideBusy((prev) => ({ ...prev, [sessionId]: true }));
    if (engineReady && isTauriRuntime()) {
      const engineAttachments = attachments.map((item) => ({ mimeType: item.mediaType, data: item.data }));
      void promptSideEngine(`side:${sessionId}`, sideChatEnginePrompt(promptText, session), model, repoPathForSession(sessionId), engineAttachments)
        .then(() => {
          setSideBusy((prev) => ({ ...prev, [sessionId]: false }));
        })
        .catch((error: unknown) => {
          const message = typeof error === 'string' ? error : error instanceof Error ? error.message : 'Side chat engine error';
          setSideChats((prev) => ({
            ...prev,
            [sessionId]: [...(prev[sessionId] ?? []), { id: uid(), role: 'assistant' as const, text: `Engine error: ${message}` }],
          }));
          setSideBusy((prev) => ({ ...prev, [sessionId]: false }));
      });
      return;
    }
    const reply = sideChatReply(promptText, session);
    const timer = window.setTimeout(() => {
      setSideChats((prev) => ({
        ...prev,
        [sessionId]: [...(prev[sessionId] ?? []), { id: uid(), role: 'assistant' as const, text: reply }],
      }));
      setSideBusy((prev) => ({ ...prev, [sessionId]: false }));
      delete sideTimers.current[sessionId];
    }, 450);
    sideTimers.current[sessionId] = timer;
  }

  function activateTab(id: string) {
    if (id === activeTabId) return;
    const target = panelTabs.find((tab) => tab.id === id);
    const targetFile = target?.type === 'files' ? tabFiles[id] ?? null : null;
    if (targetFile) {
      if (openFile === null) fileViewWidthBefore.current = rightWidth;
      setOpenFile(targetFile);
      setActiveFile(targetFile);
      setRightOpen(true);
      setRightWidth((width) => Math.min(720, Math.max(width, 600)));
    } else if (openFile !== null) {
      setOpenFile(null);
      setActiveFile('');
      setRightWidth(fileViewWidthBefore.current);
    } else {
      setActiveFile('');
    }
    setActiveTabId(id);
  }

  function toggleRightPanel() {
    if (!rightOpen && panelTabs.length === 0) addTab('select');
    setRightOpen((v) => !v);
  }

  function startResize(event: ReactPointerEvent<HTMLDivElement>) {
    event.preventDefault();
    event.stopPropagation();
    const handle = event.currentTarget;
    const pointerId = event.pointerId;
    const startX = event.clientX;
    const startWidth = rightWidth;
    document.body.style.cursor = 'col-resize';
    document.body.style.userSelect = 'none';
    setResizingRight(true);
    try {
      handle.setPointerCapture(pointerId);
    } catch { /* ignore */ }

    const onMove = (moveEvent: PointerEvent) => {
      if (moveEvent.pointerId !== pointerId) return;
      const next = Math.min(720, Math.max(220, startWidth + (startX - moveEvent.clientX)));
      setRightWidth(next);
    };
    const finish = () => {
      document.body.style.cursor = '';
      document.body.style.userSelect = '';
      setResizingRight(false);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', finish);
      window.removeEventListener('pointercancel', finish);
      try {
        if (handle.hasPointerCapture(pointerId)) handle.releasePointerCapture(pointerId);
      } catch { /* ignore */ }
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', finish);
    window.addEventListener('pointercancel', finish);
  }

  function openFileView(path: string) {
    if (openFile === null) fileViewWidthBefore.current = rightWidth;
    setActiveFile(path);
    setOpenFile(path);
    setTabFiles((prev) => ({ ...prev, [activeTabId]: path }));
    setRightOpen(true);
    setRightWidth((width) => Math.min(720, Math.max(width, 600)));
  }

  function closeFileView() {
    setOpenFile(null);
    setActiveFile('');
    setRightWidth(fileViewWidthBefore.current);
    setTabFiles((prev) => {
      if (!(activeTabId in prev)) return prev;
      const next = { ...prev };
      delete next[activeTabId];
      return next;
    });
  }

  function chooseTabType(type: RightTab) {
    if (!activePanelTab || activePanelTab.type !== 'select') return;
    if (type === 'files') {
      setOpenFile(null);
      setActiveFile('');
    }
    setPanelTabs((prev) =>
      prev.map((tab) => (tab.id === activePanelTab.id ? { ...tab, type } : tab)),
    );
  }

  function closeTab(id: string) {
    if (closingTabId) return;
    const index = panelTabs.findIndex((tab) => tab.id === id);
    setClosingTabId(id);
    window.setTimeout(() => {
      const next = panelTabs.filter((tab) => tab.id !== id);
      setPanelTabs(next);
      setTabFiles((prev) => {
        if (!(id in prev)) return prev;
        const nextFiles = { ...prev };
        delete nextFiles[id];
        return nextFiles;
      });
      if (activeTabId === id) {
        const nextTab = next[Math.min(index, next.length - 1)];
        const targetFile = nextTab?.type === 'files' ? tabFiles[nextTab.id] ?? null : null;
        if (targetFile) {
          if (openFile === null) fileViewWidthBefore.current = rightWidth;
          setOpenFile(targetFile);
          setActiveFile(targetFile);
          setRightOpen(true);
          setRightWidth((width) => Math.min(720, Math.max(width, 600)));
        } else {
          if (openFile !== null) {
            setOpenFile(null);
            setActiveFile('');
            setRightWidth(fileViewWidthBefore.current);
          } else {
            setActiveFile('');
          }
        }
        setActiveTabId(nextTab?.id ?? '');
      }
      if (next.length === 0) {
        setRightOpen(false);
      }
      setClosingTabId(null);
    }, TAB_CLOSE_MS);
  }

  function startRename() {
    if (!active) return;
    setTitleDraft(active.title);
    setRenaming(true);
  }

  function commitRename() {
    const value = titleDraft.trim();
    if (value && active) {
      setSessions((prev) =>
        prev.map((s) => (s.id === activeId ? { ...s, title: value } : s)),
      );
    }
    setRenaming(false);
  }

  function startSessionRename(session: Session) {
    if (!isTauriRuntime()) stop();
    setActiveId(session.id);
    setRenamingSessionId(session.id);
    setSessionTitleDraft(session.title);
  }

  function commitSessionRename() {
    if (skipSessionRenameCommit.current) {
      skipSessionRenameCommit.current = false;
      return;
    }
    const value = sessionTitleDraft.trim();
    if (value && renamingSessionId) {
      setSessions((prev) =>
        prev.map((s) => (s.id === renamingSessionId ? { ...s, title: value } : s)),
      );
    }
    setRenamingSessionId(null);
  }

  function cancelSessionRename() {
    skipSessionRenameCommit.current = true;
    setRenamingSessionId(null);
  }

  function toggleSessionPin(id: string) {
    const apply = () => {
      setSessionMenu(null);
      setSessions((prev) =>
        prev.map((s) => (s.id === id ? { ...s, pinned: !s.pinned } : s)),
      );
    };
    const doc = document as Document & { startViewTransition?: (update: () => void) => unknown };
    if (typeof doc.startViewTransition === 'function') {
      doc.startViewTransition(() => {
        flushSync(apply);
      });
    } else {
      apply();
    }
  }

  function deleteSession(id: string) {
    const index = sessions.findIndex((s) => s.id === id);
    if (index < 0) return;
    setSessionMenu(null);
    if (id === activeId) stop();
    const remaining = sessions.filter((s) => s.id !== id);
    if (remaining.length === 0) {
      const fresh: Session = {
        id: `chat-${Date.now()}`,
        title: 'New chat',
        repo: sessions[index]?.repo ?? activeRepo?.id ?? 'psi',
        updatedAt: 'now',
        status: 'read',
        messages: [],
      };
      setSessions([fresh]);
      setActiveId(fresh.id);
      setInput('');
      setSessionBusy(fresh.id, false);
      return;
    }
    setSessions(remaining);
    if (id === activeId) {
      setActiveId(remaining[Math.min(index, remaining.length - 1)].id);
    }
  }

  function openRepoMenu(event: ReactMouseEvent<HTMLButtonElement>, repo: Repo) {
    event.preventDefault();
    event.stopPropagation();
    setSessionMenu(null);
    const menuWidth = 176;
    const menuHeight = 52;
    setRepoMenu({
      id: repo.id,
      top: Math.max(8, Math.min(event.clientY, window.innerHeight - menuHeight - 8)),
      left: Math.max(8, Math.min(event.clientX, window.innerWidth - menuWidth - 8)),
    });
  }

  function requestDeleteRepository() {
    if (!repoMenu) return;
    const repo = repos.find((item) => item.id === repoMenu.id);
    setRepoMenu(null);
    if (repo) setRepoPendingDelete(repo);
  }

  function confirmDeleteRepository() {
    const repo = repoPendingDelete;
    if (!repo) return;
    setRepoPendingDelete(null);
    if (repos.length <= 1) return;

    const removedSessions = sessions.filter((session) => session.repo === repo.id);
    const removedIds = new Set(removedSessions.map((session) => session.id));
    const remaining = sessions.filter((session) => session.repo !== repo.id);
    const activeRemoved = removedIds.has(activeId) || removedIds.has(active?.id ?? '');

    if (activeRemoved && busySessions[activeId]) stop();
    if (engineReady) {
      for (const session of removedSessions) {
        if (session.id !== activeId && busySessions[session.id]) void cancelEngine(session.id);
      }
    }

    setSessionMenu(null);
    setQuestionRequest((current) => current && removedIds.has(current.sessionId) ? null : current);
    setQueuedMessages((prev) => prev.filter((item) => !removedIds.has(item.sessionId)));
    setBusySessions((prev) => {
      const next = { ...prev };
      for (const id of removedIds) delete next[id];
      return next;
    });
    setPinnedSessions((prev) => {
      const next = { ...prev };
      for (const id of removedIds) delete next[id];
      return next;
    });
    setOpenRepos((prev) => {
      const next = { ...prev };
      delete next[repo.id];
      return next;
    });
    setRepos((prev) => prev.filter((item) => item.id !== repo.id));
    setSessions(remaining);

    if (activeRemoved) {
      if (remaining.length > 0) {
        setActiveId(remaining[0].id);
      } else {
        const nextRepo = repos.find((item) => item.id !== repo.id);
        if (nextRepo) createChatInRepo(nextRepo.id);
      }
    }
  }

  function openSessionMenu(event: ReactMouseEvent<HTMLButtonElement>, session: Session) {
    event.preventDefault();
    event.stopPropagation();
    setRepoMenu(null);
    const rect = event.currentTarget.getBoundingClientRect();
    const menuHeight = 112;
    const top = rect.bottom + menuHeight + 8 < window.innerHeight
      ? rect.bottom + 4
      : Math.max(8, rect.top - menuHeight - 4);
    setSessionMenu((current) =>
      current?.id === session.id
        ? null
        : { id: session.id, top, left: Math.max(8, Math.min(rect.right - 142, window.innerWidth - 150)) },
    );
  }

  function paletteAction(action: string) {
    setPaletteOpen(false);
    setPaletteQuery('');
    if (action === 'new') newChat();
    if (action === 'settings') setSettingsOpen(true);
    if (action === 'sidebar') setSidebarOpen((v) => !v);
    if (action === 'right') setRightOpen((v) => !v);
    if (action === 'term') {
      setRightOpen(true);
      addTab('terminal');
    }
    if (action === 'side') openSideChat();
    if (action === 'subagents') openSubagents();
    if (action === 'focus') textareaRef.current?.focus();
  }

  function sessionRow(session: Session) {
    return (
                <div
                  key={session.id}
                  className={`session-item-wrap ${sessionMenu?.id === session.id ? 'menu-open' : ''}`}
                  style={{ viewTransitionName: `session-${session.id}` } as CSSProperties}
                >
                  {renamingSessionId === session.id ? (
                    <div className={`session-item editing ${session.id === activeId ? 'active' : ''}`}>
                      <span
                        className={`session-cube ${sessionMarker(session.status, Boolean(busySessions[session.id]), questionRequest?.sessionId === session.id)}`}
                        aria-label={sessionMarker(session.status, Boolean(busySessions[session.id]), questionRequest?.sessionId === session.id)}
                      ><PsiCubeIcon /></span>
                      <input
                        className="session-title-input"
                        autoFocus
                        value={sessionTitleDraft}
                        onChange={(e) => setSessionTitleDraft(e.target.value)}
                        onFocus={(e) => e.currentTarget.select()}
                        onBlur={commitSessionRename}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter') {
                            e.preventDefault();
                            e.currentTarget.blur();
                          } else if (e.key === 'Escape') {
                            e.preventDefault();
                            cancelSessionRename();
                          }
                        }}
                        aria-label="Chat name"
                      />
                      <span className="session-time">{session.updatedAt}</span>
                    </div>
                  ) : (
                    <>
                      <button
                        className={`session-item ${session.id === activeId ? 'active' : ''}`}
                        onClick={() => {
                          if (!isTauriRuntime()) stop();
                          setActiveId(session.id);
                          setSessions((prev) => prev.map((item) => (
                            item.id === session.id && item.status === 'unread' ? { ...item, status: 'read' } : item
                          )));
                        }}
                        onDoubleClick={(e) => {
                          e.preventDefault();
                          startSessionRename(session);
                        }}
                        title="Double-click to rename"
                      >
                        <span
                          className={`session-cube ${sessionMarker(session.status, Boolean(busySessions[session.id]), questionRequest?.sessionId === session.id)}`}
                          aria-label={sessionMarker(session.status, Boolean(busySessions[session.id]), questionRequest?.sessionId === session.id)}
                        ><PsiCubeIcon /></span>
                        <span className="session-title">{session.title}</span>
                        {session.pinned && <Pin size={10} className="session-pin" aria-hidden="true" />}
                        <span className="session-time">{session.updatedAt}</span>
                      </button>
                      <button
                        type="button"
                        className="session-menu-button"
                        onClick={(e) => openSessionMenu(e, session)}
                        aria-label="Chat options"
                        title="Chat options"
                      >
                        <MoreHorizontal size={15} />
                      </button>
                    </>
                  )}
                </div>
    );
  }

  const paletteItems = [
    { id: 'new', label: 'New Chat', hint: '⌘N', icon: Plus },
    { id: 'focus', label: 'Focus Composer', hint: '', icon: MessageSquare },
    { id: 'settings', label: 'Open Settings', hint: '⌘,', icon: Settings },
    { id: 'sidebar', label: 'Toggle Left Sidebar', hint: '', icon: PanelLeft },
    { id: 'right', label: 'Toggle Right Panel', hint: '', icon: PanelRight },
    { id: 'term', label: 'Show Terminal', hint: '', icon: TerminalIcon },
    { id: 'side', label: 'Open Side Chat', hint: '', icon: MessageSquare },
    { id: 'subagents', label: 'Open Subagents', hint: '', icon: Workflow },
  ].filter((item) => item.label.toLowerCase().includes(paletteQuery.toLowerCase()));

  return (
    <div className={`app-shell theme-${resolvedTheme} ${sidebarOpen ? '' : 'sidebar-closed'} ${isTauriRuntime() ? 'native-shell' : ''} ${nativeFullscreen ? 'fullscreen-shell' : ''}`}>
      <aside className={`sidebar ${sidebarOpen ? 'open' : 'closed'}`} aria-hidden={!sidebarOpen}>
        <div className="sidebar-inner">
          <div className="sidebar-top sidebar-top-minimal" data-tauri-drag-region />

          <button className="new-chat" onClick={newChat}>
            <Plus size={15} />
            <span>New Chat</span>
          </button>

          <nav className="primary-nav">
            <button className="nav-item" onClick={() => setSettingsOpen(true)}>
              <SlidersHorizontal size={16} />
              <span>Customize</span>
            </button>
          </nav>

          <div className="sidebar-section-title">
            <span>Repos</span>
            <button className="ghost-icon" onClick={addRepository} aria-label="Add repository">
              <FolderPlus size={14} />
            </button>
          </div>

          <div className="repo-scroll">
            {repos.map((repo) => {
              const repoExpanded = openRepos[repo.id] !== false;
              const repoChats = sortedSessions.filter((session) => session.repo === repo.id);
              return (
                <div className="repo-group" key={repo.id}>
                  <button
                    className="repo-heading"
                    onClick={() => setOpenRepos((prev) => ({ ...prev, [repo.id]: !(prev[repo.id] !== false) }))}
                    onContextMenu={(event) => openRepoMenu(event, repo)}
                    aria-expanded={repoExpanded}
                    aria-haspopup="menu"
                    title={repo.path ? `${repo.path} · Right-click to delete` : `${repo.name} · Right-click to delete`}
                  >
                    {repoExpanded ? <FolderOpen size={15} /> : <Folder size={15} />}
                    <span>{repo.name}</span>
                    <ChevronDown
                      size={13}
                      className="repo-chevron"
                      style={{ transform: repoExpanded ? 'none' : 'rotate(-90deg)' }}
                    />
                  </button>
                  <div className={`repo-sessions ${repoExpanded ? 'open' : 'closed'}`}>
                    <div className="repo-sessions-inner">
                      <div className="session-list">
                        {repoChats.map((session) => sessionRow(session))}
                      </div>
                    </div>
                  </div>
                </div>
              );
            })}
          </div>

        </div>
      </aside>

      <button
        className="icon-button panel-toggle-fixed panel-toggle-left"
        onClick={() => setSidebarOpen((open) => !open)}
        aria-label={sidebarOpen ? 'Collapse sidebar' : 'Open sidebar'}
        title={sidebarOpen ? 'Collapse sidebar' : 'Open sidebar'}
      >
        <PanelLeft size={16} />
      </button>

      <main className="main-pane">
        <header className="topbar" data-tauri-drag-region>
          <div className="topbar-left">
            <div className="topbar-title">
              {renaming ? (
                <input
                  className="title-input"
                  autoFocus
                  value={titleDraft}
                  onChange={(e) => setTitleDraft(e.target.value)}
                  onBlur={commitRename}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      commitRename();
                    } else if (e.key === 'Escape') {
                      setRenaming(false);
                    }
                  }}
                  aria-label="Chat name"
                />
              ) : (
                <span>{active?.title ?? 'New chat'}</span>
              )}
              {!renaming && (
                <button className="title-edit" onClick={startRename} aria-label="Rename chat" title="Rename chat">
                  <Pencil size={12} />
                </button>
              )}
            </div>
          </div>

        </header>

        <div
          className="thread"
          ref={threadRef}
          onScroll={(event) => {
            if (!busy || !pinnedSessions[activeId]) return;
            const threadRect = event.currentTarget.getBoundingClientRect();
            const endRect = endRef.current?.getBoundingClientRect();
            followFeedRef.current = Boolean(endRect && Math.abs(threadRect.bottom - endRect.bottom) <= 24);
          }}
        >
          <div ref={threadInnerRef} className={`thread-inner ${busy ? 'working' : ''} ${pinnedSessions[activeId] ? 'pinned' : ''}`}>
            {active?.messages.length === 0 ? (
              <EmptyState onSuggestion={(value) => send(value)} />
            ) : (
              active?.messages.map((message) => <MessageRow key={message.id} message={message} />)
            )}

            {showAgentsWorking && (
              <div className="working-row agents-working-row" role="status">
                <span className="agents-working-cube" aria-hidden="true"><PsiCubeIcon /></span>
                <span className="activity-working">Agents working</span>
              </div>
            )}
            <div ref={endRef} />
          </div>
        </div>

        <div className={`composer-wrap ${questionActive ? 'question-active' : ''}`}>
          {activeQueuedMessages.length > 0 && (
            <div className="composer-queue">
              <div className="composer-queue-head">Queued</div>
              {activeQueuedMessages.map((item) => (
                <div className="composer-queue-item" key={item.id}>
                  <span className="composer-queue-text">{item.text || `[${item.attachments.length} image${item.attachments.length === 1 ? '' : 's'} attached]`}</span>
                  <button
                    type="button"
                    onClick={() => removeQueuedMessage(item.id)}
                    aria-label="Remove queued message"
                    title="Remove queued message"
                  >
                    <X size={10} />
                  </button>
                </div>
              ))}
            </div>
          )}
          {attachments.length > 0 && (
            <div className="composer-attachments">
              {attachments.map((item) => (
                <div className="composer-attachment" key={item.id}>
                  <img src={item.url} alt={item.name} />
                  <button
                    type="button"
                    onClick={() => removeAttachment(item.id)}
                    aria-label={`Remove ${item.name}`}
                  >
                    <X size={10} />
                  </button>
                </div>
              ))}
            </div>
          )}
          {attachments.length > 0 && !modelSupportsImages(model) && (
            <div className="composer-model-warning">
              Images require DeepSeek V4.1 Flash. Switch the model to send screenshots.
            </div>
          )}
          {questionActive && (
            <form
              ref={questionCardRef}
              className="question-card"
              role="dialog"
              aria-labelledby="harness-question-title"
              onSubmit={(event) => {
                event.preventDefault();
                if (questionSelected) continueQuestionFlow();
                else chooseRecommendedQuestion();
              }}
            >
              <div className="question-head">
                <span className="question-eyebrow">Question</span>
                <div className="question-nav">
                  <button
                    type="button"
                    className="question-nav-button"
                    onClick={() => setQuestionIndex((index) => Math.max(0, index - 1))}
                    disabled={questionIndex === 0}
                    aria-label="Previous question"
                  >
                    <ChevronLeft size={13} />
                  </button>
                  <span className="question-progress">{questionIndex + 1} / {questionRequest.questions.length}</span>
                  <button
                    type="button"
                    className="question-nav-button"
                    onClick={() => setQuestionIndex((index) => Math.min(questionRequest.questions.length - 1, index + 1))}
                    disabled={questionIndex === questionRequest.questions.length - 1}
                    aria-label="Next question"
                  >
                    <ChevronRight size={13} />
                  </button>
                </div>
              </div>
              <h2 id="harness-question-title">{currentQuestion?.title}</h2>
              <div className="question-options" role="radiogroup" aria-label="Answer choices">
                {questionOptions.map((option, index) => (
                  <button
                    key={option.id}
                    type="button"
                    role="radio"
                    aria-checked={questionSelected === option.id}
                    className={`question-option ${questionSelected === option.id ? 'active' : ''}`}
                    onClick={() => chooseQuestion(option.id)}
                    autoFocus={index === 0}
                  >
                    <span className="question-letter" aria-hidden="true">{String.fromCharCode(65 + index)}</span>
                    <span className="question-option-label">{option.label}</span>
                    {option.recommended && <span className="question-recommended">Recommended</span>}
                  </button>
                ))}
                {currentQuestion?.allowOther !== false && (
                  questionSelected === 'other' ? (
                    <div className="question-option active question-option-input-row">
                      <span className="question-letter" aria-hidden="true">{String.fromCharCode(65 + questionOptions.length)}</span>
                      <input
                        className="question-option-input"
                        autoFocus
                        value={questionOtherText}
                        onChange={(event) => currentQuestion && setQuestionOtherTexts((prev) => ({ ...prev, [currentQuestion.id]: event.target.value }))}
                        placeholder="Say something"
                        aria-label="Say something"
                      />
                    </div>
                  ) : (
                    <button
                      type="button"
                      role="radio"
                      aria-checked={false}
                      className="question-option"
                      onClick={() => currentQuestion && setQuestionSelections((prev) => ({ ...prev, [currentQuestion.id]: 'other' }))}
                    >
                      <span className="question-letter" aria-hidden="true">{String.fromCharCode(65 + questionOptions.length)}</span>
                      <span className="question-option-label">Say something</span>
                    </button>
                  )
                )}
              </div>
              <div className="question-actions">
                <button
                  type="button"
                  className="question-skip"
                  onClick={skipQuestion}
                >
                  Skip
                </button>
                <button
                  type="submit"
                  className="question-submit"
                  disabled={!questionSelected || (questionSelected === 'other' && !questionOtherText.trim())}
                >
                  {questionIndex === questionRequest.questions.length - 1 ? 'Continue' : 'Next'}
                </button>
              </div>
            </form>
          )}
          {enginePermission && (() => {
            const request = enginePermission;
            const title = typeof request.toolCall.title === 'string' ? request.toolCall.title : 'Tool action';
            const detail = engineToolDetail(request.toolCall.rawInput);
            return (
              <div className="permission-popover" role="alertdialog" aria-label="Permission request">
                <div className="permission-popover-copy">
                  <div className="permission-popover-title">
                    <span className="permission-kicker">Allow</span>
                    <span className="permission-tool">{title}</span>
                  </div>
                  {detail && <div className="permission-popover-detail" title={detail}>{detail}</div>}
                </div>
                <div className="permission-actions">
                  <button
                    type="button"
                    className="permission-deny"
                    onClick={() => {
                      setEnginePermission(null);
                      void respondEnginePermission(request.requestId, false);
                    }}
                  >
                    Deny
                  </button>
                  <button
                    type="button"
                    className="permission-allow"
                    onClick={() => {
                      setEnginePermission(null);
                      void respondEnginePermission(request.requestId, true);
                    }}
                  >
                    Allow once
                  </button>
                </div>
              </div>
            );
          })()}
          <div className="composer">
            <input
              ref={fileInputRef}
              className="composer-file-input"
              type="file"
              accept="image/*"
              multiple
              onChange={(event) => {
                addAttachments(event.target.files);
                event.target.value = '';
              }}
            />
            <button
              className="composer-plus"
              onClick={() => fileInputRef.current?.click()}
              aria-label="Attach image"
            >
              <Paperclip size={12} />
            </button>
            <div className="composer-editor">
              <div ref={composerMirrorRef} className="composer-mirror" aria-hidden="true">
                {highlightPromptCommands(input)}
                {'\u200b'}
              </div>
              <textarea
                ref={textareaRef}
                value={input}
                onChange={(e) => {
                  const value = e.target.value;
                  setInput(value);
                  setCommandMenuDismissed(false);
                  setCommandMenuIndex(0);
                  refreshSlashQuery(value, e.target.selectionStart);
                }}
                onSelect={(e) => refreshSlashQuery(e.currentTarget.value, e.currentTarget.selectionStart)}
                onScroll={(e) => {
                  if (composerMirrorRef.current) composerMirrorRef.current.scrollTop = e.currentTarget.scrollTop;
                }}
                onPaste={(event) => {
                  const files = clipboardImageFiles(event.clipboardData);
                  if (files.length === 0) return;
                  event.preventDefault();
                  void addAttachments(files);
                }}
                onDragOver={(event) => {
                  if (Array.from(event.dataTransfer.types).includes('Files')) event.preventDefault();
                }}
                onDrop={(event) => {
                  const files = Array.from(event.dataTransfer.files).filter((file) => file.type.startsWith('image/'));
                  if (files.length === 0) return;
                  event.preventDefault();
                  void addAttachments(files);
                }}
                onBlur={() => setCommandMenuDismissed(true)}
                onKeyDown={onKeyDown}
                rows={1}
                placeholder={planMode ? 'Plan a task — no edits' : 'Say something'}
                aria-label="Message Psi Code"
              />
            </div>
            {commandMenuOpen && (
              <div
                className="command-menu"
                role="listbox"
                aria-label="Slash commands"
                onMouseDown={(event) => event.preventDefault()}
              >
                <div className="command-menu-head">Commands</div>
                <div ref={commandMenuRef} className="command-menu-list">
                  {filteredCommands.length > 0 ? filteredCommands.map((command, index) => {
                    return (
                      <button
                        key={command.command}
                        type="button"
                        className={`command-menu-item ${index === commandMenuIndex ? 'active' : ''}`}
                        role="option"
                        aria-selected={index === commandMenuIndex}
                        onMouseEnter={() => setCommandMenuIndex(index)}
                        onClick={() => applySlashCommand(command)}
                      >
                        <span className="command-menu-label">/{command.command}{command.usage ? ` ${command.usage}` : ''}</span>
                        <span className="command-menu-description">{command.description}</span>
                      </button>
                    );
                  }) : (
                    <div className="command-menu-empty">No matching commands</div>
                  )}
                </div>
              </div>
            )}
            {busy ? (
              <button className="send-button stop" onClick={stop} aria-label="Stop">
                <Square size={13} fill="currentColor" />
              </button>
            ) : (
              <button
                className="send-button"
                onClick={() => send()}
                disabled={(!input.trim() && attachments.length === 0) || (attachments.length > 0 && !modelSupportsImages(model))}
                aria-label="Send"
              >
                <ArrowUp size={16} strokeWidth={2.6} />
              </button>
            )}
          </div>
          <div className="composer-meta">
            <span><Folder size={12} /> psi</span>
            {planMode && (
              <span className="plan-mode-chip" title="Plan only · no edits">
                <span className="plan-mode-dot" /> Plan only
              </span>
            )}
            <div className="composer-branch-select">
              <button
                type="button"
                className={`composer-branch-button ${branchMenuOpen ? 'open' : ''}`}
                onClick={() => {
                  setBranchMenuOpen((open) => !open);
                  setBranchQuery('');
                }}
                aria-haspopup="listbox"
                aria-expanded={branchMenuOpen}
                title="Branch"
              >
                <GitBranch size={12} aria-hidden="true" />
                <span className="composer-branch-name">{branch}</span>
                <ChevronDown size={11} className="composer-branch-chevron" aria-hidden="true" />
              </button>
              {branchMenuOpen && (
                <div className="branch-menu" role="dialog" aria-label="Select branch">
                  <div className="branch-menu-search">
                    <Search size={12} aria-hidden="true" />
                    <input
                      autoFocus
                      value={branchQuery}
                      onChange={(event) => setBranchQuery(event.target.value)}
                      onKeyDown={(event) => {
                        if (event.key === 'Enter') {
                          event.preventDefault();
                          const match = branchOptions.find((option) => option.toLowerCase().includes(branchQuery.trim().toLowerCase()));
                          if (match) {
                            setBranch(match);
                            setBranchMenuOpen(false);
                          }
                        } else if (event.key === 'Escape') {
                          event.preventDefault();
                          setBranchMenuOpen(false);
                        }
                      }}
                      placeholder="Search branches"
                      aria-label="Search branches"
                      spellCheck={false}
                    />
                  </div>
                  <div className="branch-menu-list" role="listbox">
                    {branchOptions
                      .filter((option) => option.toLowerCase().includes(branchQuery.trim().toLowerCase()))
                      .map((option) => (
                        <button
                          key={option}
                          type="button"
                          className={`branch-menu-option ${branch === option ? 'active' : ''}`}
                          role="option"
                          aria-selected={branch === option}
                          onClick={() => {
                            setBranch(option);
                            setBranchMenuOpen(false);
                          }}
                        >
                          <span className="branch-menu-option-label">{option}</span>
                          {branch === option && <Check size={12} />}
                        </button>
                      ))}
                    {!branchOptions.some((option) => option.toLowerCase().includes(branchQuery.trim().toLowerCase())) && (
                      <div className="branch-menu-empty">No branches found</div>
                    )}
                  </div>
                </div>
              )}
            </div>
            <span className="meta-spacer" />
            <div className="composer-permission-select">
              <button
                type="button"
                className={`composer-permission-button ${permissionMenuOpen ? 'open' : ''}`}
                onClick={() => setPermissionMenuOpen((open) => !open)}
                aria-haspopup="listbox"
                aria-expanded={permissionMenuOpen}
                aria-label={`Permission mode: ${permissionModes.find((item) => item.value === permissionMode)?.label ?? 'Ask'}`}
                title={busy ? 'Finish the current turn before changing permission mode' : 'Permission mode'}
                disabled={busy}
              >
                <Shield size={12} aria-hidden="true" />
                <span className="composer-permission-name">
                  {permissionModes.find((item) => item.value === permissionMode)?.label ?? 'Ask'}
                </span>
                <ChevronDown size={11} className="composer-permission-chevron" aria-hidden="true" />
              </button>
              {permissionMenuOpen && (
                <div className="composer-permission-menu" role="listbox" aria-label="Permission mode">
                  <div className="composer-permission-menu-head">Permissions</div>
                  {permissionModes.map((item) => (
                    <button
                      key={item.value}
                      type="button"
                      className={`composer-permission-option ${permissionMode === item.value ? 'active' : ''}`}
                      role="option"
                      aria-selected={permissionMode === item.value}
                      title={item.description}
                      onClick={() => {
                        setPermissionMode(item.value);
                        setPermissionMenuOpen(false);
                      }}
                    >
                      <span className="composer-permission-option-copy">
                        <span className="composer-permission-option-label">{item.label}</span>
                        <span className="composer-permission-option-description">{item.shortDescription}</span>
                      </span>
                      {permissionMode === item.value && <Check size={12} />}
                    </button>
                  ))}
                </div>
              )}
            </div>
            <div className="composer-model-select">
              <button
                type="button"
                className={`composer-model-button ${modelMenuOpen ? 'open' : ''}`}
                onClick={() => setModelMenuOpen((open) => !open)}
                aria-haspopup="listbox"
                aria-expanded={modelMenuOpen}
                title="Default model"
              >
                <span className="composer-model-name">{model}</span>
                <ChevronDown size={11} className="composer-model-chevron" aria-hidden="true" />
              </button>
              {modelMenuOpen && (
                <div className="composer-model-menu" role="listbox" aria-label="Default model">
                  <div className="composer-model-menu-head">DeepSeek</div>
                  <div className="composer-model-list">
                    {modelOptions.map((option) => (
                      <button
                        key={option}
                        type="button"
                        className={`composer-model-option ${model === option ? 'active' : ''}`}
                        role="option"
                        aria-selected={model === option}
                        onClick={() => {
                          setModel(option);
                          setModelMenuOpen(false);
                        }}
                      >
                        <span className="composer-model-option-label">{option}</span>
                        {model === option && <Check size={12} />}
                      </button>
                    ))}
                  </div>
                </div>
              )}
            </div>
            <button
              type="button"
              className={`context-meter ${contextOpen ? 'open' : ''}`}
              onClick={() => setContextOpen((open) => !open)}
              aria-label={`Context usage ${Math.round(contextUsage.percent)} percent`}
              aria-expanded={contextOpen}
              title="Context usage"
            >
              <svg className="context-ring" viewBox="0 0 20 20" aria-hidden="true">
                <circle className="context-ring-track" cx="10" cy="10" r={CONTEXT_RING_RADIUS} />
                <circle
                  className="context-ring-fill"
                  cx="10"
                  cy="10"
                  r={CONTEXT_RING_RADIUS}
                  style={{
                    strokeDasharray: `${CONTEXT_RING_CIRCUMFERENCE}`,
                    strokeDashoffset: `${CONTEXT_RING_CIRCUMFERENCE * (1 - Math.min(100, contextRingProgress) / 100)}`,
                  }}
                />
              </svg>
              <span className="context-meter-label">{Math.round(contextUsage.percent)}%</span>
            </button>
            {contextOpen && (
              <div className="context-popover" role="dialog" aria-label="Context breakdown">
                <div className="context-popover-head">
                  <div>
                    <div className="context-popover-title">Context</div>
                    <div className="context-popover-sub">
                      {contextUsage.total.toLocaleString()} of {contextUsage.limit.toLocaleString()} tokens
                    </div>
                  </div>
                  <div className="context-popover-percent">{Math.round(contextUsage.percent)}%</div>
                </div>
                <div className="context-bar" aria-hidden="true">
                  {contextUsage.parts.map((part) => (
                    <span
                      key={part.key}
                      className={`context-bar-seg context-${part.key}`}
                      style={{ width: `${(part.tokens / contextUsage.total) * 100}%` }}
                    />
                  ))}
                </div>
                <div className="context-legend">
                  {contextUsage.parts.map((part) => (
                    <div className="context-legend-row" key={part.key}>
                      <span className={`context-legend-dot context-${part.key}`} />
                      <span>{part.label}</span>
                      <span className="context-legend-value">{part.tokens.toLocaleString()}</span>
                    </div>
                  ))}
                </div>
                <div className="context-popover-foot">
                  {Math.max(0, contextUsage.limit - contextUsage.total).toLocaleString()} tokens available
                </div>
              </div>
            )}
          </div>
        </div>
      </main>

      <aside
        className={`right-panel ${rightOpen ? 'open' : 'closed'} ${resizingRight ? 'resizing' : ''}`}
        aria-hidden={!rightOpen}
        style={{ '--right-width': `${rightWidth}px` } as CSSProperties}
      >
        <div
          className="right-resizer"
          onPointerDown={startResize}
          role="separator"
          aria-orientation="vertical"
          aria-label="Resize side panel"
          title="Drag to resize"
        />
        <div className="right-inner">
          <div className="right-tabbar">
            <div className="right-tab-scroll">
              {panelTabs.map((tab) => {
                const isSelect = tab.type === 'select';
                const meta = tab.type === 'select' ? null : tabMeta[tab.type];
                const Icon = meta?.icon;
                const label = isSelect ? 'Select tab' : meta!.label;
                return (
                  <div key={tab.id} className={`panel-tab ${isSelect ? 'is-select' : ''} ${activeTabId === tab.id ? 'active' : ''} ${closingTabId === tab.id ? 'closing' : ''} ${openingTabId === tab.id ? 'opening' : ''}`}>
                    <button className="panel-tab-main" onClick={() => activateTab(tab.id)}>
                      {Icon && <Icon size={14} />}
                      <span>{label}</span>
                    </button>
                    <button
                      className="panel-tab-close"
                      onClick={() => closeTab(tab.id)}
                      aria-label={`Close ${label}`}
                    >
                      <X size={22} />
                    </button>
                  </div>
                );
              })}
              <button
                className="tab-add"
                onClick={() => addTab('select')}
                aria-label="New tab"
                title="New tab"
              >
                <Plus size={14} />
              </button>
            </div>
          </div>
          <div className={`right-content ${activeType === 'select' ? 'is-empty' : ''} ${activeType === 'terminal' ? 'terminal-view' : ''} ${activeType === 'side' ? 'side-chat-view' : ''} ${activeType === 'browser' ? 'browser-view' : ''} ${activeType === 'subagents' ? 'subagents-view' : ''} ${closingTabId !== null && closingTabId === activeTabId ? 'leaving' : ''}`}>
            {activeType === 'select' && (
              <div className="right-empty">
                <div className="right-empty-title">What should we do</div>
                <div className="option-grid">
                  {tabChoices.map((choice) => {
                    const Icon = choice.icon;
                    return (
                      <button
                        key={choice.id}
                        className="option-card"
                        onClick={() => chooseTabType(choice.id)}
                      >
                        <Icon size={16} />
                        <span>{choice.label}</span>
                      </button>
                    );
                  })}
                </div>
              </div>
            )}
            {activeType === 'files' && (openFile ? (
              <FileViewer
                file={openFile}
                repoPath={activeRepo?.path ?? ''}
                repoName={activeRepo?.name ?? ''}
                onBack={closeFileView}
              />
            ) : (
              <FilesPane
                repoPath={activeRepo?.path ?? ''}
                repoName={activeRepo?.name ?? ''}
                activeFile={activeFile}
                onSelect={openFileView}
              />
            ))}
            {activeType === 'terminal' && <TerminalPane cwd={activeRepo?.path ?? ''} />}
            {activeType === 'browser' && <BrowserPane openRequest={browserRequest} />}
            {activeType === 'subagents' && (
              <SubagentsPane
                session={active}
                activeSubagents={sessionActivity[activeId]?.activeSubagents ?? 0}
                subagentStates={sessionActivity[activeId]?.subagents ?? []}
                onSend={messageSubagent}
                onStopAll={() => stopAllRunningSubagents()}
              />
            )}
            {activeType === 'side' && (
              <SideChatPane
                messages={sideChats[activeId] ?? []}
                busy={Boolean(sideBusy[activeId])}
                focusTick={sideFocusTick}
                model={model}
                onSend={(text, attachments) => sendSideMessage(text, attachments)}
                onStop={() => stopSideMessage()}
              />
            )}
          </div>
        </div>
      </aside>

      {paletteOpen && (
        <div className="palette-overlay" onClick={() => setPaletteOpen(false)}>
          <div className="palette" onClick={(e) => e.stopPropagation()}>
            <div className="palette-search">
              <Search size={15} />
              <input
                autoFocus
                value={paletteQuery}
                onChange={(e) => setPaletteQuery(e.target.value)}
                placeholder="Type a command…"
              />
              <kbd>esc</kbd>
            </div>
            <div className="palette-list">
              {paletteItems.map((item) => {
                const Icon = item.icon;
                return (
                  <button key={item.id} className="palette-item" onClick={() => paletteAction(item.id)}>
                    <Icon size={15} />
                    <span>{item.label}</span>
                    {item.hint && <kbd>{item.hint}</kbd>}
                  </button>
                );
              })}
              {paletteItems.length === 0 && <div className="palette-empty">No commands</div>}
            </div>
          </div>
        </div>
      )}

      <button
        className="icon-button panel-toggle-fixed"
        onClick={toggleRightPanel}
        aria-label={rightOpen ? 'Collapse side panel' : 'Open side panel'}
        title={rightOpen ? 'Collapse side panel' : 'Open side panel'}
      >
        <PanelRight size={16} />
      </button>

      {sessionMenu && (() => {
        const session = sessions.find((item) => item.id === sessionMenu.id);
        if (!session) return null;
        return (
          <div
            className="session-menu"
            role="menu"
            style={{ top: sessionMenu.top, left: sessionMenu.left }}
            onPointerDown={(e) => e.stopPropagation()}
          >
            <button
              type="button"
              className="session-menu-item"
              role="menuitem"
              onClick={() => {
                setSessionMenu(null);
                startSessionRename(session);
              }}
            >
              <Pencil size={12} /> Rename
            </button>
            <button
              type="button"
              className="session-menu-item"
              role="menuitem"
              onClick={() => toggleSessionPin(session.id)}
            >
              <Pin size={12} /> {session.pinned ? 'Unpin' : 'Pin'}
            </button>
            <button
              type="button"
              className="session-menu-item destructive"
              role="menuitem"
              onClick={() => deleteSession(session.id)}
            >
              <Trash2 size={12} /> Delete
            </button>
          </div>
        );
      })()}

      {repoMenu && (() => {
        const repo = repos.find((item) => item.id === repoMenu.id);
        if (!repo) return null;
        const count = sessions.filter((session) => session.repo === repo.id).length;
        return (
          <div
            className="session-menu repo-menu"
            role="menu"
            style={{ top: repoMenu.top, left: repoMenu.left }}
            onPointerDown={(event) => event.stopPropagation()}
          >
            <button
              type="button"
              className="session-menu-item destructive"
              role="menuitem"
              onClick={requestDeleteRepository}
              title={count > 0 ? `Deletes this repo and its ${count} chat${count === 1 ? '' : 's'}` : 'Deletes this repo'}
            >
              <Trash2 size={12} /> Delete repository
            </button>
          </div>
        );
      })()}

      {repoPendingDelete && (() => {
        const onlyRepo = repos.length <= 1;
        const chatCount = sessions.filter((session) => session.repo === repoPendingDelete.id).length;
        const copy = onlyRepo
          ? 'Add another repository folder first. Files on disk are not touched.'
          : chatCount > 0
            ? `"${repoPendingDelete.name}" and ${chatCount} ${chatCount === 1 ? 'chat' : 'chats'} will be removed from Psi Code and cloud history. Files on disk are not touched.`
            : `"${repoPendingDelete.name}" will be removed from Psi Code. Files on disk are not touched.`;
        return (
          <div
            className="repo-confirm-overlay"
            onPointerDown={(event) => {
              if (event.target === event.currentTarget) setRepoPendingDelete(null);
            }}
          >
            <div
              className="repo-confirm-dialog"
              role="alertdialog"
              aria-modal="true"
              aria-labelledby="repo-confirm-title"
            >
              <div id="repo-confirm-title" className="repo-confirm-title">
                {onlyRepo ? 'Keep at least one repository' : 'Delete repository?'}
              </div>
              <div className="repo-confirm-copy">{copy}</div>
              <div className="repo-confirm-actions">
                {onlyRepo ? (
                  <>
                    <button
                      type="button"
                      className="repo-confirm-button"
                      onClick={() => {
                        setRepoPendingDelete(null);
                        void addRepository();
                      }}
                      autoFocus
                    >
                      Add repository…
                    </button>
                    <button
                      type="button"
                      className="repo-confirm-button"
                      onClick={() => setRepoPendingDelete(null)}
                    >
                      Close
                    </button>
                  </>
                ) : (
                  <>
                    <button
                      type="button"
                      className="repo-confirm-button"
                      onClick={() => setRepoPendingDelete(null)}
                      autoFocus
                    >
                      Cancel
                    </button>
                    <button
                      type="button"
                      className="repo-confirm-button destructive"
                      onClick={confirmDeleteRepository}
                    >
                      Delete repository
                    </button>
                  </>
                )}
              </div>
            </div>
          </div>
        );
      })()}

      {settingsOpen && (
        <SettingsView
          onClose={() => setSettingsOpen(false)}
          theme={theme}
          onThemeChange={changeTheme}
          model={model}
          onModelChange={setModel}
          sendBehavior={sendBehavior}
          onSendBehaviorChange={setSendBehavior}
          permissionMode={permissionMode}
          onPermissionModeChange={setPermissionMode}
          initialSection={settingsSection}
        />
      )}



    </div>
  );
}

// Stable Markdown plugin/component references and memoization keep link DOM
// intact across app re-renders; otherwise a composer blur can replace the
// anchor and swallow the click.
const MARKDOWN_REMARK_PLUGINS = [remarkGfm, remarkBreaks];
const MARKDOWN_REHYPE_PLUGINS = [rehypeStreamWords];
const MARKDOWN_COMPONENTS = {
  a: ({ node: _node, ...props }: { node?: unknown } & AnchorHTMLAttributes<HTMLAnchorElement>) => (
    <a {...props} target="_blank" rel="noreferrer" />
  ),
};

const MarkdownContent = memo(function MarkdownContent({ text, wordFade = false }: { text: string; wordFade?: boolean }) {
  return (
    <Markdown
      remarkPlugins={MARKDOWN_REMARK_PLUGINS}
      rehypePlugins={wordFade ? MARKDOWN_REHYPE_PLUGINS : undefined}
      components={MARKDOWN_COMPONENTS}
    >
      {text}
    </Markdown>
  );
});

function sessionMarker(status: string, working: boolean, pendingQuestion: boolean) {
  if (pendingQuestion || status === 'question') return 'question';
  if (working) return 'working';
  return status;
}

/**
 * Keep the latest user message reachable at the top of the thread without
 * leaving a full extra screen of empty scroll range after the content.
 * If the agent's content extends past that anchor, no spacer is added and
 * the bottom of the last message is the lowest scroll position.
 */
function updateThreadBottomSpace(
  thread: HTMLElement | null,
  inner: HTMLElement | null,
  end: HTMLElement | null,
  pinned: boolean,
) {
  if (!thread || !inner) return;
  const clear = () => {
    if (inner.style.paddingBottom !== '') inner.style.paddingBottom = '';
  };
  if (!pinned) {
    clear();
    return;
  }
  const userMessages = thread.querySelectorAll<HTMLElement>('.message.user:not([data-steering="true"])');
  const lastUser = userMessages[userMessages.length - 1];
  if (!lastUser || !end) {
    clear();
    return;
  }
  const threadRect = thread.getBoundingClientRect();
  const userTop = thread.scrollTop + lastUser.getBoundingClientRect().top - threadRect.top;
  const threadBottomPadding = parseFloat(getComputedStyle(thread).paddingBottom) || 0;
  const contentBottom = thread.scrollTop + end.getBoundingClientRect().bottom - threadRect.top + threadBottomPadding;
  // The 10px matches the user-message scroll margin.
  const spacer = Math.max(0, Math.ceil((userTop - 10) + thread.clientHeight - contentBottom));
  const next = spacer > 0 ? `${spacer}px` : '';
  if (inner.style.paddingBottom !== next) inner.style.paddingBottom = next;
}

function PsiCubeIcon() {
  return (
    <svg viewBox="0 0 48 48" fill="none" aria-hidden="true">
      <path className="cube-fill" d="M24 7 40 16v16L24 41 8 32V16Z" />
      <path className="cube-lines" d="M8 16l16 9 16-9M24 25v16" />
    </svg>
  );
}

type AttachmentPreview = { id: string; name: string; thumbnail?: string; url?: string };

function MessageAttachmentStrip({ attachments, className }: { attachments: AttachmentPreview[]; className: string }) {
  const visible = attachments.slice(0, 3);
  const extra = attachments.length - visible.length;
  return (
    <div className={className}>
      {visible.map((attachment) => {
        const source = attachment.thumbnail || attachment.url;
        return source ? (
          <img
            key={attachment.id}
            src={source}
            alt={attachment.name}
            title={attachment.name}
          />
        ) : (
          <span key={attachment.id} className="user-message-attachment-chip">
            <Paperclip size={10} /> {attachment.name}
          </span>
        );
      })}
      {extra > 0 && (
        <span className="message-attachment-more" title={`${extra} more image${extra === 1 ? '' : 's'}`} aria-label={`${extra} more image${extra === 1 ? '' : 's'}`}>
          +{extra}
        </span>
      )}
    </div>
  );
}

function MessageRow({ message }: { message: Message }) {
  const isUser = message.role === 'user';
  const tools = message.tools ?? [];
  const currentTool = tools[tools.length - 1];
  const allDone = tools.length === 0 || tools.every((tool) => tool.status !== 'working');
  const isWorking = tools.some((tool) => tool.status === 'working');
  const activityKey = `psi-code:activity:${message.id}`;
  const activityPreference = useRef<boolean | null>(null);
  const [activityOpen, setActivityOpen] = useState(() => {
    try {
      const saved = localStorage.getItem(activityKey);
      activityPreference.current = saved === null ? null : saved === 'true';
      return activityPreference.current ?? false;
    } catch {
      return false;
    }
  });
  const activityBodyRef = useRef<HTMLDivElement>(null);
  const assistantTextRef = useRef<HTMLDivElement>(null);
  const lastStreamWordRef = useRef('');
  const prevAllDone = useRef(allDone);

  useEffect(() => {
    if (!prevAllDone.current && allDone) {
      activityPreference.current = false;
      setActivityOpen(false);
      try { localStorage.setItem(activityKey, 'false'); } catch { /* ignore */ }
    }
    prevAllDone.current = allDone;
  }, [allDone, activityKey]);

  useEffect(() => {
    if (!isWorking || !activityBodyRef.current) return;
    activityBodyRef.current.scrollTo({ top: activityBodyRef.current.scrollHeight, behavior: 'smooth' });
  }, [tools.length, isWorking]);

  useLayoutEffect(() => {
    if (!message.text) return;
    const root = assistantTextRef.current;
    if (!root) return;
    const words = root.querySelectorAll<HTMLElement>('.stream-word');
    const last = words[words.length - 1];
    if (!last) return;
    const lastText = last.textContent ?? '';
    if (lastText === lastStreamWordRef.current) return;
    lastStreamWordRef.current = lastText;
    last.animate(
      [{ opacity: 0.25 }, { opacity: 1 }],
      { duration: 170, easing: 'cubic-bezier(.2, .75, .2, 1)' },
    );
  }, [message.text]);

  function toggleActivity() {
    setActivityOpen((open) => {
      const next = !open;
      activityPreference.current = next;
      try { localStorage.setItem(activityKey, String(next)); } catch { /* ignore */ }
      return next;
    });
  }

  return (
    <div className={`message ${message.role}`} data-steering={message.role === 'user' && (message.steered || message.tag === 'steering' || Boolean(message.engineMessageId)) ? 'true' : undefined}>
      {isUser ? (
        <div className="user-message">
          {message.attachments?.length ? (
            <MessageAttachmentStrip attachments={message.attachments} className="user-message-attachments" />
          ) : null}
          <div className="user-bubble markdown"><MarkdownContent text={message.text} /></div>
          {(message.tag || message.time) && (
            <div className="user-message-meta">
              {message.tag === 'steering' && <span className="message-tag">steering</span>}
              {message.time && <span className="user-time">{message.time}</span>}
            </div>
          )}
        </div>
      ) : (
        <div className="assistant-content">
          {message.working && !message.text && tools.length === 0 && (
            <div className="working-row" role="status">
              <span className="activity-working">Working</span>
            </div>
          )}
          {tools.length > 0 && (
            <div className="activity-group">
              <button
                type="button"
                className={`activity-toggle ${activityOpen ? 'open' : ''}`}
                onClick={toggleActivity}
                aria-expanded={activityOpen}
              >
                {allDone ? (
                  <span className="activity-summary">{summarizeTools(tools)}</span>
                ) : !activityOpen && currentTool ? (
                  <>
                    <span className="activity-working">Working</span>
                    <span className="activity-current" key={currentTool.id}>
                      {currentTool.name !== 'think' && (
                        <span className="activity-current-label">{TOOL_TITLES[currentTool.name] ?? currentTool.label}</span>
                      )}
                      <span className="activity-current-detail">{currentTool.detail}</span>
                      {isDiffTool(currentTool.name) && currentTool.meta && <DiffCounts meta={currentTool.meta} />}
                    </span>
                  </>
                ) : (
                  <>
                    <span className="activity-working">Working</span>
                    <span className="activity-count">{tools.length} step{tools.length === 1 ? '' : 's'}</span>
                  </>
                )}
              </button>
              <div className={`activity-collapse ${activityOpen ? 'open' : 'closed'}`}>
                <div className="activity-collapse-inner">
                  <div className="activity-body" ref={activityBodyRef}>
                    {tools.map((tool) => <ToolCardView key={tool.id} tool={tool} />)}
                    {message.computer && (
                      <div className="computer-label"><MousePointer2 size={12} /> Psi Computer</div>
                    )}
                  </div>
                </div>
              </div>
            </div>
          )}
          {message.questionAnswers?.length ? (
            <div className="questions-sent-card">
              <div className="questions-sent-head">
                <span className="questions-sent-badge" aria-hidden="true"><Check size={11} strokeWidth={2.4} /></span>
                <span>Questions sent</span>
                <span className="questions-sent-count">{message.questionAnswers.length} answered</span>
              </div>
              <div className="questions-sent-list">
                {message.questionAnswers.map((entry, index) => (
                  <div className="questions-sent-row" key={`${entry.question}-${index}`}>
                    <div className="questions-sent-question">{entry.question}</div>
                    <div className="questions-sent-answer">{entry.answer}</div>
                  </div>
                ))}
              </div>
            </div>
          ) : (
            message.text && <div ref={assistantTextRef} className="assistant-text markdown"><MarkdownContent text={message.text} wordFade /></div>
          )}
        </div>
      )}
    </div>
  );
}

function summarizeTools(tools: ToolCard[]) {
  let files = 0;
  let searches = 0;
  let edits = 0;
  let commands = 0;
  let thoughts = 0;
  let computer = 0;
  let memory = 0;
  let agents = 0;
  let questions = 0;

  for (const tool of tools) {
    if (tool.name === 'read_file') files += 1;
    else if (tool.name === 'search_code' || tool.name === 'grep' || tool.name === 'web_search' || tool.name === 'gmail_search') searches += 1;
    else if (tool.name === 'edit_file' || tool.name === 'write_file' || tool.name === 'apply_patch') edits += 1;
    else if (tool.name === 'run_command') commands += 1;
    else if (tool.name === 'think') thoughts += 1;
    else if (tool.name === 'computer_task') computer += 1;
    else if (tool.name === 'remember') memory += 1;
    if (tool.label === 'subagent' || tool.label === 'subagent_fork') agents += 1;
    if (tool.label === 'mcp__questions__ask_user_question') questions += 1;
  }

  const plural = (count: number, singular: string, pluralWord = `${singular}s`) => `${count} ${count === 1 ? singular : pluralWord}`;
  const parts: string[] = [];
  if (files) parts.push(`Explored ${plural(files, 'file')}`);
  if (searches) parts.push(plural(searches, 'search', 'searches'));
  if (edits) parts.push(`Edited ${plural(edits, 'file')}`);
  if (commands) parts.push(`Ran ${plural(commands, 'command')}`);
  if (agents) parts.push(`Consulted ${plural(agents, 'subagent')}`);
  if (questions) parts.push(`Asked ${plural(questions, 'question')}`);
  if (!parts.length) {
    if (computer) parts.push('Used the computer');
    else if (memory) parts.push('Updated memory');
    else if (thoughts) parts.push('Worked');
    else parts.push(plural(tools.length, 'tool'));
  }
  return parts.join(', ');
}

function DiffCounts({ meta }: { meta: string }) {
  const parts = meta.split(' ');
  return (
    <span className="activity-diff">
      {parts.map((part, index) => (
        <span
          key={`${part}-${index}`}
          className={part.startsWith('+') ? 'diff-added' : part.startsWith('−') || part.startsWith('-') ? 'diff-removed' : ''}
        >
          {part}
        </span>
      ))}
    </span>
  );
}

const FRIENDLY_TOOL_LABELS: Record<string, string> = {
  subagent: 'Subagent',
  subagent_fork: 'Subagent fork',
  wait_agent: 'Wait for agent',
  send_message: 'Message agent',
  list_agents: 'List agents',
};

function toolDisplayLabel(tool: ToolCard) {
  if (FRIENDLY_TOOL_LABELS[tool.label]) return FRIENDLY_TOOL_LABELS[tool.label];
  if (tool.name !== 'tool') return TOOL_TITLES[tool.name] ?? tool.label;
  if (tool.label.startsWith('mcp__')) {
    const parts = tool.label.split('__');
    const server = parts[1] || 'MCP';
    const name = parts.slice(2).join(' ').replace(/_/g, ' ');
    return `${server.charAt(0).toUpperCase()}${server.slice(1)} · ${name}`;
  }
  return tool.label;
}

function ToolCardView({ tool }: { tool: ToolCard }) {
  const [open, setOpen] = useState(false);

  return (
    <div className={`activity-item ${open ? 'open' : ''}`}>
      <button
        type="button"
        className="activity-row"
        onClick={() => setOpen((value) => !value)}
        aria-expanded={open}
      >
        <span className="activity-label">{toolDisplayLabel(tool)}</span>
        <span className="activity-detail">{tool.detail}</span>
        {isDiffTool(tool.name) && tool.meta && <DiffCounts meta={tool.meta} />}
        <span className={`activity-status ${tool.status}`}>
          {tool.status === 'working' ? <Loader2 size={11} className="spin" /> : tool.status === 'failed' ? <X size={11} /> : <Check size={11} />}
        </span>
      </button>
      {open && (
        <div className="activity-item-body">
          {tool.detail && (
            <pre className="activity-output">
              {tool.name === 'run_command' ? `$ ${tool.detail}` : tool.detail}
            </pre>
          )}
          {tool.meta && <div className="activity-meta-line">{tool.meta}</div>}
        </div>
      )}
    </div>
  );
}

function EmptyState({ onSuggestion }: { onSuggestion: (text: string) => void }) {
  return (
    <div className="empty-state">
      <img src="/psi-logo.png" alt="" className="empty-logo" />
      <h1>What are we building?</h1>
      <p>DeepSeek Harness is connected to this repository. Ask for a change, a review, or a plan.</p>
      <div className="suggestion-grid">
        {['Review the current changes', 'Plan a small feature', 'Run a security review', 'Explain this codebase'].map((suggestion) => (
          <button key={suggestion} onClick={() => onSuggestion(suggestion)}>
            {suggestion}
            <ChevronRight size={13} />
          </button>
        ))}
      </div>
    </div>
  );
}

function FileTypeIcon({ name }: { name: string }) {
  const ext = name.includes('.') ? name.split('.').pop()!.toLowerCase() : '';
  if (ext === 'rs') {
    return (
      <svg className="file-type-icon rust" viewBox="0 0 24 24" aria-hidden="true">
        <path d={RUST_ICON_PATH} fill="currentColor" />
      </svg>
    );
  }
  if (ext === 'ts' || ext === 'tsx') return <span className="file-type-icon ts" aria-hidden="true">TS</span>;
  if (ext === 'json') return <Braces size={14} className="file-type-icon json" />;
  if (ext === 'css') return <Hash size={14} className="file-type-icon css" />;
  if (ext === 'html') return <Code2 size={14} className="file-type-icon html" />;
  if (ext === 'py') return <span className="file-type-icon py" aria-hidden="true">PY</span>;
  if (ext === 'swift') return <span className="file-type-icon swift" aria-hidden="true">SW</span>;
  if (ext === 'md') return <FileText size={14} className="file-type-icon md" />;
  return <FileCode size={14} className="file-type-icon default" />;
}

function FileNodeView({
  node,
  depth,
  expanded,
  onToggle,
  activeFile,
  onSelect,
}: {
  node: FileNode;
  depth: number;
  expanded: Set<string>;
  onToggle: (path: string) => void;
  activeFile: string;
  onSelect: (path: string) => void;
}) {
  const isFolder = node.kind === 'folder';
  const isOpen = expanded.has(node.path);
  const isActive = !isFolder && activeFile === node.path;

  return (
    <div className="file-node">
      <button
        type="button"
        className={`file-row ${isFolder ? 'folder-row' : ''} ${isFolder && isOpen ? 'open' : ''} ${isActive ? 'active' : ''}`}
        style={{ paddingLeft: `${8 + depth * 12}px`, '--file-highlight-left': `${8 + depth * 12 + (isFolder ? 0 : 13)}px` } as CSSProperties}
        onClick={() => (isFolder ? onToggle(node.path) : onSelect(node.path))}
        aria-expanded={isFolder ? isOpen : undefined}
      >
        {isFolder ? (
          <ChevronRight size={12} className="file-chevron" />
        ) : (
          <span className="file-chevron-spacer" />
        )}
        {isFolder ? (
          isOpen ? <FolderOpen size={15} className="folder-icon" /> : <Folder size={15} className="folder-icon" />
        ) : (
          <FileTypeIcon name={node.name} />
        )}
        <span className="file-name">{node.name}</span>
      </button>
      {isFolder && node.children && (
        <div className={`file-children ${isOpen ? 'open' : ''}`}>
          <div className="file-children-inner">
            {node.children.map((child) => (
              <FileNodeView
                key={child.path}
                node={child}
                depth={depth + 1}
                expanded={expanded}
                onToggle={onToggle}
                activeFile={activeFile}
                onSelect={onSelect}
              />
            ))}
          </div>
        </div>
      )}
    </div>
  );
}

const EXTENSION_ALIASES: Record<string, string> = {
  rs: 'rust',
  py: 'python',
  ts: 'typescript',
  tsx: 'typescript react',
  js: 'javascript',
  json: 'json',
  css: 'stylesheet css',
  html: 'html',
  swift: 'swift',
  md: 'markdown',
  sh: 'shell',
};

function flattenNodes(nodes: FileNode[]): FileNode[] {
  const all: FileNode[] = [];
  for (const node of nodes) {
    all.push(node);
    if (node.children) all.push(...flattenNodes(node.children));
  }
  return all;
}

function fuzzyScore(query: string, text: string): number {
  const q = query.toLowerCase();
  const t = text.toLowerCase();
  if (!q) return 0;
  const direct = t.indexOf(q);
  if (direct >= 0) return 1000 - direct;
  let qi = 0;
  let score = 0;
  let streak = 0;
  for (let i = 0; i < t.length && qi < q.length; i += 1) {
    if (t[i] === q[qi]) {
      score += 1 + streak * 3;
      if (i === 0 || ['/', '.', '-', '_', ' '].includes(t[i - 1])) score += 5;
      qi += 1;
      streak += 1;
    } else {
      streak = 0;
    }
  }
  return qi === q.length ? score : -1;
}

function searchFiles(tree: FileNode[], query: string): FileNode[] {
  const tokens = query.toLowerCase().split(/\s+/).filter(Boolean);
  const scored: Array<{ file: FileNode; score: number }> = [];
  for (const file of flattenNodes(tree)) {
    const ext = file.name.includes('.') ? file.name.split('.').pop()!.toLowerCase() : '';
    const alias = EXTENSION_ALIASES[ext] ?? '';
    const nameText = `${file.name} ${alias}`;
    let total = 0;
    let matched = true;
    for (const token of tokens) {
      const nameScore = fuzzyScore(token, nameText);
      const pathScore = fuzzyScore(token, file.path);
      if (nameScore < 0 && pathScore < 0) {
        matched = false;
        break;
      }
      total += Math.max(nameScore, 0) * 2 + Math.max(pathScore, 0);
    }
    if (matched) scored.push({ file, score: total });
  }
  return scored.sort((a, b) => b.score - a.score).map((item) => item.file);
}

function buildFileTree(entries: RepoFileEntry[]): FileNode[] {
  const roots: FileNode[] = [];
  const folders = new Map<string, FileNode>();
  for (const entry of entries) {
    const node: FileNode = {
      name: entry.name,
      path: entry.path,
      kind: entry.kind,
      ...(entry.kind === 'folder' ? { children: [] } : {}),
    };
    const slash = entry.path.lastIndexOf('/');
    const parent = slash >= 0 ? folders.get(entry.path.slice(0, slash)) : null;
    if (parent?.children) parent.children.push(node);
    else roots.push(node);
    if (entry.kind === 'folder') folders.set(entry.path, node);
  }
  return roots;
}

function FilesPane({
  repoPath,
  repoName,
  activeFile,
  onSelect,
}: {
  repoPath: string;
  repoName: string;
  activeFile: string;
  onSelect: (file: string) => void;
}) {
  const [entries, setEntries] = useState<RepoFileEntry[]>([]);
  const [expanded, setExpanded] = useState<Set<string>>(new Set());
  const [fileQuery, setFileQuery] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [reloadKey, setReloadKey] = useState(0);
  const [truncated, setTruncated] = useState(false);
  const tree = useMemo(() => buildFileTree(entries), [entries]);

  useEffect(() => {
    if (!repoPath) {
      setEntries([]);
      setExpanded(new Set());
      setError('No repository folder selected');
      setLoading(false);
      return;
    }
    let cancelled = false;
    setLoading(true);
    setError(null);
    void listRepoFiles(repoPath)
      .then((result) => {
        if (cancelled) return;
        setEntries(result.entries);
        setTruncated(result.truncated);
        setExpanded(new Set(
          result.entries
            .filter((entry) => entry.kind === 'folder' && entry.path.split('/').length <= 2)
            .map((entry) => entry.path),
        ));
      })
      .catch((reason: unknown) => {
        if (cancelled) return;
        setEntries([]);
        setTruncated(false);
        setError(typeof reason === 'string' ? reason : reason instanceof Error ? reason.message : 'Could not read repository files');
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => { cancelled = true; };
  }, [repoPath, reloadKey]);

  function toggleFolder(path: string) {
    setExpanded((prev) => {
      const next = new Set(prev);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });
  }

  const query = fileQuery.trim();
  const results = useMemo(() => (query ? searchFiles(tree, query) : []), [query, tree]);

  function revealFolder(path: string) {
    setExpanded((prev) => {
      const next = new Set(prev);
      let current = '';
      for (const part of path.split('/')) {
        current = current ? `${current}/${part}` : part;
        next.add(current);
      }
      return next;
    });
    setFileQuery('');
  }
  return (
    <div className="files-pane">
      <div className="files-repo-head">
        <span className="files-repo-name" title={repoPath || repoName}>
          <Folder size={12} />
          {repoName || 'Repository'}
        </span>
        <button
          type="button"
          className="files-repo-refresh"
          onClick={() => setReloadKey((key) => key + 1)}
          aria-label="Refresh files"
          title="Refresh files"
        >
          <RefreshCw size={11} />
        </button>
      </div>
      <div className="file-search">
        <Search size={12} />
        <input
          value={fileQuery}
          onChange={(event) => setFileQuery(event.target.value)}
          placeholder="Search files and folders"
          aria-label="Search files"
        />
        {fileQuery && (
          <button
            type="button"
            className="file-search-clear"
            onClick={() => setFileQuery('')}
            aria-label="Clear file search"
          >
            <X size={11} />
          </button>
        )}
      </div>

      {loading && entries.length === 0 ? (
        <div className="file-search-empty">Loading files…</div>
      ) : error ? (
        <div className="file-search-empty">{error}</div>
      ) : query ? (
        <div className="file-tree search-results">
          {results.map((node) => {
            const name = node.name;
            const isActive = node.kind === 'file' && activeFile === node.path;
            return (
              <button
                key={node.path}
                type="button"
                className={`file-row search-result ${isActive ? 'active' : ''}`}
                style={{ paddingLeft: '6px', '--file-highlight-left': '10px' } as CSSProperties}
                onClick={() => (node.kind === 'folder' ? revealFolder(node.path) : onSelect(node.path))}
              >
                {node.kind === 'folder'
                  ? <Folder size={12} className="folder-icon" />
                  : <FileTypeIcon name={name} />}
                <span className="search-result-name">{name}</span>
                <span className="search-result-path">{node.path}</span>
              </button>
            );
          })}
          {results.length === 0 && (
            <div className="file-search-empty">No matching files</div>
          )}
        </div>
      ) : tree.length === 0 ? (
        <div className="file-search-empty">This folder is empty</div>
      ) : (
        <div className="file-tree">
          {tree.map((node) => (
            <FileNodeView
              key={node.path}
              node={node}
              depth={0}
              expanded={expanded}
              onToggle={toggleFolder}
              activeFile={activeFile}
              onSelect={onSelect}
            />
          ))}
          {truncated && (
            <div className="file-search-empty">Showing the first 20,000 entries</div>
          )}
        </div>
      )}
    </div>
  );
}

function escapeCode(value: string) {
  return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

function FileViewer({
  file,
  repoPath,
  repoName,
  onBack,
}: {
  file: string;
  repoPath: string;
  repoName: string;
  onBack: () => void;
}) {
  const [content, setContent] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const fileName = file.split('/').pop() ?? file;
  const displayPath = repoName ? `${repoName} / ${file}` : file;
  const visiblePath = displayPath.length > 46 ? `…${displayPath.slice(-45)}` : displayPath;
  const ext = fileName.includes('.') ? fileName.split('.').pop()!.toLowerCase() : '';
  const language = ext === 'tsx' ? 'tsx'
    : ext === 'ts' ? 'typescript'
      : ext === 'rs' ? 'rust'
        : ext === 'py' ? 'python'
          : ext === 'css' ? 'css'
            : ext === 'json' ? 'json'
              : ext === 'html' ? 'markup'
                : ext === 'swift' ? 'swift'
                  : 'plaintext';

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    setContent(null);
    void readRepoFile(repoPath, file)
      .then((text) => {
        if (!cancelled) {
          setContent(text);
          setLoading(false);
        }
      })
      .catch((reason: unknown) => {
        if (!cancelled) {
          setError(typeof reason === 'string' ? reason : reason instanceof Error ? reason.message : 'Could not read file');
          setLoading(false);
        }
      });
    return () => { cancelled = true; };
  }, [repoPath, file]);

  const lines = useMemo(() => {
    if (content === null) return [];
    const grammar = Prism.languages[language];
    return content.split('\n').map((line) => {
      const value = line || ' ';
      return grammar ? Prism.highlight(value, grammar, language) : escapeCode(value);
    });
  }, [content, language]);

  async function copyContent() {
    if (content === null) return;
    try {
      await navigator.clipboard.writeText(content);
    } catch {
      const textarea = document.createElement('textarea');
      textarea.value = content;
      textarea.style.position = 'fixed';
      textarea.style.opacity = '0';
      document.body.appendChild(textarea);
      textarea.select();
      document.execCommand('copy');
      textarea.remove();
    }
    setCopied(true);
    window.setTimeout(() => setCopied(false), 1400);
  }

  return (
    <div className="file-viewer">
      <div className="file-viewer-head">
        <button className="file-viewer-back" onClick={onBack} aria-label="Back to files" title="Back to files">
          <ArrowLeft size={18} />
        </button>
        <FileTypeIcon name={fileName} />
        <div className="file-viewer-meta">
          <strong>{fileName}</strong>
          <span title={displayPath}>{visiblePath}</span>
        </div>
        <button
          className="file-viewer-copy"
          onClick={copyContent}
          disabled={content === null}
          aria-label="Copy file contents"
          title={copied ? 'Copied' : 'Copy file contents'}
        >
          {copied ? <Check size={14} /> : <Copy size={14} />}
        </button>
      </div>
      <div className="file-viewer-body">
        {loading ? (
          <div className="file-search-empty">Loading file…</div>
        ) : error ? (
          <div className="file-search-empty">{error}</div>
        ) : (
          <div className="code-lines">
            {lines.map((line, index) => (
              <div className="code-line" key={`${index}-${line}`}>
                <span className="line-no">{index + 1}</span>
                <code dangerouslySetInnerHTML={{ __html: line }} />
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

function TerminalPane({ cwd }: { cwd: string }) {
  const hostRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const host = hostRef.current;
    if (!host || !cwd || !isTauriRuntime()) return;
    const terminal = new XTerm({
      fontFamily: '"SF Mono", Menlo, Monaco, Consolas, "Liberation Mono", monospace',
      fontSize: 12.5,
      lineHeight: 1.2,
      cursorBlink: true,
      scrollback: 5000,
      theme: {
        background: '#050607',
        foreground: '#d7d9de',
        cursor: '#d7d9de',
        cursorAccent: '#050607',
        selectionBackground: 'rgba(255, 255, 255, 0.18)',
      },
    });
    const fit = new FitAddon();
    terminal.loadAddon(fit);
    terminal.open(host);
    let disposed = false;
    let sessionId = '';
    let stopOutput: (() => void) | undefined;
    let fitFrame = 0;

    const resize = () => {
      try {
        fit.fit();
      } catch {
        /* the pane can briefly have no size while tabs animate */
      }
    };

    const scheduleFit = () => {
      window.cancelAnimationFrame(fitFrame);
      fitFrame = window.requestAnimationFrame(() => {
        if (!disposed) resize();
      });
    };

    terminal.onData((data) => {
      if (sessionId) void writeTerminal(sessionId, data).catch(() => {});
    });
    terminal.onResize(({ rows, cols }) => {
      if (sessionId) void resizeTerminal(sessionId, rows, cols).catch(() => {});
    });

    const observer = new ResizeObserver(scheduleFit);
    observer.observe(host);
    window.addEventListener('resize', scheduleFit);
    scheduleFit();
    terminal.focus();

    void (async () => {
      try {
        const stop = await onTerminalOutput((payload) => {
          if (payload.id === sessionId) terminal.write(payload.data);
        });
        if (disposed) {
          stop();
          return;
        }
        stopOutput = stop;
        const info = await ensureTerminal(cwd);
        if (disposed) return;
        sessionId = info.id;
        if (info.buffer) terminal.write(info.buffer);
        scheduleFit();
        terminal.focus();
      } catch (error) {
        if (!disposed) {
          terminal.write(`\r\nTerminal error: ${typeof error === 'string' ? error : 'could not start shell'}\r\n`);
        }
      }
    })();

    return () => {
      disposed = true;
      window.cancelAnimationFrame(fitFrame);
      observer.disconnect();
      window.removeEventListener('resize', scheduleFit);
      stopOutput?.();
      terminal.dispose();
    };
  }, [cwd]);

  if (!isTauriRuntime() || !cwd) {
    return (
      <div className="terminal-pane">
        <div className="terminal-note">
          {cwd ? 'The terminal runs inside the Psi Code desktop app.' : 'No repository selected for this chat.'}
        </div>
      </div>
    );
  }

  return (
    <div className="terminal-pane">
      <div ref={hostRef} className="terminal-host" />
    </div>
  );
}

function normalizeBrowserUrl(value: string): string {
  const raw = value.trim();
  if (!raw) return '';
  if (/^https?:\/\//i.test(raw)) return raw;
  if (/^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(\/|$)/i.test(raw)) return `http://${raw}`;
  if (/^[^\s/]+:\d+(\/|$)/.test(raw)) return `http://${raw}`;
  if (/^[\w.-]+\.[a-z]{2,}(:\d+)?(\/|$)/i.test(raw)) return `https://${raw}`;
  return `https://www.google.com/search?igu=1&q=${encodeURIComponent(raw)}`;
}

function BrowserPane({ openRequest }: { openRequest: BrowserOpenRequest | null }) {
  const [history, setHistory] = useState<string[]>([]);
  const [index, setIndex] = useState(-1);
  const [input, setInput] = useState('');
  const [reloadKey, setReloadKey] = useState(0);
  const current = index >= 0 ? history[index] : null;

  useEffect(() => {
    if (!openRequest) return;
    const target = normalizeBrowserUrl(openRequest.url);
    if (!target) return;
    setHistory([target]);
    setIndex(0);
    setInput(target);
    setReloadKey((key) => key + 1);
  }, [openRequest?.id]);

  function navigate(value: string) {
    const target = normalizeBrowserUrl(value);
    if (!target) return;
    const next = [...history.slice(0, index + 1), target];
    setHistory(next);
    setIndex(next.length - 1);
    setInput(target);
  }

  function move(delta: number) {
    const nextIndex = index + delta;
    if (nextIndex < 0 || nextIndex >= history.length) return;
    setIndex(nextIndex);
    setInput(history[nextIndex]);
  }

  function openExternally() {
    const target = normalizeBrowserUrl(current ?? input);
    if (target) void openExternalUrl(target).catch(() => {});
  }

  return (
    <div className="browser-pane">
      <div className="browser-toolbar">
        <button
          className="browser-nav-button"
          onClick={() => move(-1)}
          disabled={index <= 0}
          aria-label="Back"
          title="Back"
        >
          <ArrowLeft size={20} strokeWidth={3} />
        </button>
        <button
          className="browser-nav-button"
          onClick={() => move(1)}
          disabled={index >= history.length - 1}
          aria-label="Forward"
          title="Forward"
        >
          <ArrowRight size={20} strokeWidth={3} />
        </button>
        <button
          className="browser-nav-button"
          onClick={() => {
            if (current) setReloadKey((key) => key + 1);
            else navigate(input);
          }}
          aria-label="Reload"
          title="Reload"
        >
          <RefreshCw size={19} strokeWidth={2.4} />
        </button>
        <form
          className="browser-address"
          onSubmit={(event) => {
            event.preventDefault();
            navigate(input);
          }}
        >
          <Search size={13} />
          <input
            value={input}
            onChange={(event) => setInput(event.target.value)}
            placeholder="Search or enter URL"
            aria-label="Search or enter URL"
            spellCheck={false}
          />
        </form>
        <button
          className="browser-nav-button browser-external-button"
          onClick={openExternally}
          disabled={!current && !input.trim()}
          aria-label="Open in external browser"
          title="Open in external browser"
        >
          <ExternalLink size={16} strokeWidth={2.2} />
        </button>
      </div>
      <div className="browser-body">
        {current ? (
          <iframe
            key={`${current}-${reloadKey}`}
            className="browser-frame"
            src={current}
            title="Browser"
            sandbox="allow-scripts allow-same-origin allow-forms allow-popups allow-popups-to-escape-sandbox allow-downloads allow-modals"
            referrerPolicy="no-referrer"
          />
        ) : (
          <EmptyPane
            icon={Globe}
            title="No page loaded"
            detail="Enter a URL or localhost preview above. Some sites block embedding — use the external button in the toolbar."
          />
        )}
      </div>
    </div>
  );
}

type SubagentRun = {
  key: string;
  name: string;
  description: string;
  prompt: string;
  status: string;
};

function subagentRuns(session?: Session): SubagentRun[] {
  if (!session) return [];
  const runs: SubagentRun[] = [];
  for (const message of session.messages) {
    for (const tool of message.tools ?? []) {
      if (tool.label === 'subagent' || tool.label === 'subagent_fork') {
        const input = tool.input ?? {};
        const name = typeof input.name === 'string' && input.name.trim() ? input.name.trim() : 'subagent';
        runs.push({
          key: tool.id,
          name,
          description: typeof input.description === 'string' ? input.description : '',
          prompt: typeof input.prompt === 'string' ? input.prompt : tool.detail ?? '',
          status: tool.status === 'failed' ? 'failed' : tool.status === 'working' ? 'starting' : 'running',
        });
      }
    }
  }
  return runs;
}

function SubagentsPane({
  session,
  activeSubagents,
  subagentStates,
  onSend,
  onStopAll,
}: {
  session?: Session;
  activeSubagents: number;
  subagentStates: Array<{ id: string; name: string; activity: 'running' | 'inactive' }>;
  onSend: (name: string, text: string) => void;
  onStopAll: () => void;
}) {
  const runs = useMemo(() => subagentRuns(session), [session]);
  const [selectedKey, setSelectedKey] = useState<string | null>(null);
  const [draft, setDraft] = useState('');
  const threadMessagesRef = useRef<HTMLDivElement>(null);
  const selected = runs.find((run) => run.key === selectedKey);
  const selectedThread = selected ? session?.subagentThreads?.[selected.name] ?? [] : [];
  const selectedThreadVersion = selectedThread.reduce((total, message) => (
    total + message.text.length + (message.tools?.length ?? 0)
    + (message.tools?.reduce((count, tool) => count + (tool.detail?.length ?? 0) + (tool.status === 'working' ? 1 : 0), 0) ?? 0)
  ), 0);
  const statusByName = new Map(subagentStates.map((state) => [state.name, state.activity]));
  const displayState = (run: SubagentRun) => {
    if (run.status === 'failed') return 'failed';
    const activity = statusByName.get(run.name);
    if (activity === 'running') return 'running';
    if (activity === 'inactive') return 'done';
    return run.status === 'starting' ? 'starting' : 'done';
  };
  const activeRuns = runs.filter((run) => ['running', 'starting'].includes(displayState(run)));
  const doneRuns = runs.filter((run) => !activeRuns.includes(run));
  const titleFor = (run: SubagentRun) => run.description.trim() || run.name;
  const titleCounts = new Map<string, number>();
  for (const run of runs) {
    const title = titleFor(run);
    titleCounts.set(title, (titleCounts.get(title) ?? 0) + 1);
  }
  const feedTitleFor = (run: SubagentRun) => {
    const title = titleFor(run);
    return (titleCounts.get(title) ?? 0) > 1 && run.name && run.name !== 'subagent' ? `${title} · ${run.name}` : title;
  };
  const stateLabel = (run: SubagentRun) => {
    const state = displayState(run);
    return state === 'running' ? 'Working' : state === 'starting' ? 'Starting' : state === 'failed' ? 'Failed' : 'Done';
  };
  const cubeClass = (run: SubagentRun) => {
    const state = displayState(run);
    if (state === 'failed') return 'failed';
    return state === 'running' || state === 'starting' ? 'working' : 'read';
  };
  const renderRunRow = (run: SubagentRun) => (
    <button
      key={run.key}
      type="button"
      role="listitem"
      className="session-item subagent-thread-row"
      title={feedTitleFor(run)}
      onClick={() => setSelectedKey(run.key)}
    >
      <span className={`session-cube ${cubeClass(run)}`} aria-hidden="true"><PsiCubeIcon /></span>
      <span className="session-title">{feedTitleFor(run)}</span>
      <span className="session-time subagent-thread-state">{stateLabel(run)}</span>
    </button>
  );

  useEffect(() => {
    if (selectedKey && !runs.some((run) => run.key === selectedKey)) setSelectedKey(null);
  }, [runs, selectedKey]);

  useEffect(() => {
    const el = threadMessagesRef.current;
    if (!el) return;
    // Show the latest child activity instead of leaving the long delegated task
    // as the only visible thing in the detail pane.
    el.scrollTop = selectedThread.length > 0 ? el.scrollHeight : 0;
  }, [selectedKey, selectedThreadVersion]);

  function submit() {
    if (!selected || !draft.trim()) return;
    onSend(selected.name, draft.trim());
    setDraft('');
  }

  if (!runs.length) {
    return (
      <div className="subagents-pane">
        <EmptyPane
          icon={Workflow}
          title="No subagents yet"
          detail="Ask Psi Code to delegate work with the subagent tool. Runs appear here, and you can message them directly."
        />
      </div>
    );
  }

  if (selected) {
    return (
      <div className="subagents-pane">
        <div className="subagent-detail">
          <div className="subagent-detail-top">
            <button className="subagent-back" type="button" onClick={() => setSelectedKey(null)}>
              <ChevronLeft size={14} />
              <span>Subagents</span>
            </button>
            {activeSubagents > 0 && (
              <button className="send-button stop subagents-stop-all" type="button" onClick={onStopAll} aria-label="Stop all subagents" title="Stop all subagents">
                <Square size={13} fill="currentColor" />
              </button>
            )}
          </div>
          <div className="subagent-detail-head">
            <div className="subagent-thread-name">{titleFor(selected)}</div>
            <div className="subagent-thread-status">{selected.name} · {stateLabel(selected)}</div>
          </div>
          <div ref={threadMessagesRef} className="subagent-thread-messages">
            <div className="subagent-child-thread">
              <MessageRow
                key={`task-${selected.key}`}
                message={{
                  id: `subagent-task-${selected.key}`,
                  role: 'user',
                  text: selected.prompt || 'No prompt recorded.',
                }}
              />
              {selectedThread.map((message) => <MessageRow key={message.id} message={message} />)}
            </div>
          </div>
          <form
            className="composer subagent-composer"
            onSubmit={(event) => {
              event.preventDefault();
              submit();
            }}
          >
            <div className="composer-editor">
              <textarea
                rows={1}
                value={draft}
                onChange={(event) => setDraft(event.target.value)}
                onKeyDown={(event) => {
                  if (event.key === 'Enter' && !event.shiftKey) {
                    event.preventDefault();
                    submit();
                  }
                }}
                placeholder={`Message ${titleFor(selected)}…`}
                aria-label={`Message subagent ${selected.name}`}
              />
            </div>
            <button type="submit" className="send-button" disabled={!draft.trim()} aria-label="Send to subagent">
              <ArrowUp size={16} strokeWidth={2.6} />
            </button>
          </form>
        </div>
      </div>
    );
  }

  return (
    <div className="subagents-pane">
      <div className="subagents-head">
        <div>
          <div className="subagents-title">Subagents</div>
          <div className="subagents-sub">Delegated work from this chat</div>
        </div>
        <div className="subagents-head-actions">
          <span className="subagents-count">{runs.length}</span>
          {activeSubagents > 0 && (
            <button className="send-button stop subagents-stop-all" type="button" onClick={onStopAll} aria-label="Stop all subagents" title="Stop all subagents">
              <Square size={13} fill="currentColor" />
            </button>
          )}
        </div>
      </div>
      <div className="subagents-list" role="list">
        {activeRuns.length > 0 && (
          <div className="subagents-section">
            <div className="sidebar-section-title subagents-section-title">
              <span>Working</span>
              <span>{activeRuns.length}</span>
            </div>
            {activeRuns.map(renderRunRow)}
          </div>
        )}
        {doneRuns.length > 0 && (
          <div className="subagents-section">
            <div className="sidebar-section-title subagents-section-title">
              <span>Done</span>
              <span>{doneRuns.length}</span>
            </div>
            {doneRuns.map(renderRunRow)}
          </div>
        )}
      </div>
    </div>
  );
}

function SideChatPane({
  messages,
  busy,
  focusTick,
  model,
  onSend,
  onStop,
}: {
  messages: SideChatMessage[];
  busy: boolean;
  focusTick: number;
  model: string;
  onSend: (text: string, attachments: AttachmentDraft[]) => void;
  onStop: () => void;
}) {
  const [draft, setDraft] = useState('');
  const [attachments, setAttachments] = useState<AttachmentDraft[]>([]);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const endRef = useRef<HTMLDivElement>(null);
  const suggestions = ['What is happening right now?', 'What changed?', 'What should we do next?'];

  useEffect(() => {
    inputRef.current?.focus();
  }, [focusTick]);

  useEffect(() => {
    const el = inputRef.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${Math.min(el.scrollHeight, 160)}px`;
  }, [draft]);

  useEffect(() => {
    endRef.current?.scrollIntoView({ block: 'end' });
  }, [messages.length, busy]);

  async function addSideAttachments(files: FileList | File[] | null) {
    if (!files) return;
    const room = Math.max(0, MAX_MESSAGE_IMAGES - attachments.length);
    if (room === 0) return;
    const next = await attachmentsFromFiles(Array.from(files).slice(0, room));
    if (next.length) setAttachments((prev) => [...prev, ...next].slice(0, MAX_MESSAGE_IMAGES));
  }

  function removeSideAttachment(id: string) {
    setAttachments((prev) => {
      const target = prev.find((item) => item.id === id);
      if (target) URL.revokeObjectURL(target.url);
      return prev.filter((item) => item.id !== id);
    });
  }

  function submit() {
    const text = draft.trim();
    if ((!text && attachments.length === 0) || busy || (attachments.length > 0 && !modelSupportsImages(model))) return;
    onSend(text, attachments);
    setDraft('');
    setAttachments([]);
  }

  return (
    <div className="side-chat">
      <div className="side-chat-messages">
        {messages.length === 0 && !busy ? (
          <div className="side-chat-empty">
            <div className="side-chat-empty-icon"><MessageSquare size={20} /></div>
            <strong>Ask about this thread</strong>
            <div className="side-chat-suggestions">
              {suggestions.map((suggestion) => (
                <button
                  key={suggestion}
                  type="button"
                  className="side-chat-suggestion"
                  onClick={() => onSend(suggestion, [])}
                >
                  {suggestion}
                </button>
              ))}
            </div>
          </div>
        ) : (
          messages.map((message) => (
            <div key={message.id} className={`side-chat-message ${message.role}`}>
              {message.attachments?.length ? (
                <MessageAttachmentStrip attachments={message.attachments} className="side-chat-message-attachments" />
              ) : null}
              <div className="side-chat-bubble markdown">
                {message.text ? (
                  <MarkdownContent text={message.text} wordFade={message.role === 'assistant'} />
                ) : null}
              </div>
            </div>
          ))
        )}
        {busy && (
          <div className="side-chat-working">
            <div className="working-row" role="status">
              <span className="activity-working">Working</span>
            </div>
          </div>
        )}
        <div ref={endRef} />
      </div>
      <div className="side-chat-composer-wrap">
        <input
          ref={fileInputRef}
          className="composer-file-input"
          type="file"
          accept="image/*"
          multiple
          onChange={(event) => {
            void addSideAttachments(event.target.files);
            event.target.value = '';
          }}
        />
        {attachments.length > 0 && (
          <div className="composer-attachments">
            {attachments.map((attachment) => (
              <div className="composer-attachment" key={attachment.id}>
                <img src={attachment.url} alt={attachment.name} />
                <button
                  type="button"
                  onClick={() => removeSideAttachment(attachment.id)}
                  aria-label={`Remove ${attachment.name}`}
                >
                  <X size={10} />
                </button>
              </div>
            ))}
          </div>
        )}
        {attachments.length > 0 && !modelSupportsImages(model) && (
          <div className="side-chat-model-warning">
            Images require DeepSeek V4.1 Flash. Switch the main chat model to use screenshots here.
          </div>
        )}
        <form
          className="composer side-chat-composer"
          onSubmit={(event) => {
            event.preventDefault();
            submit();
          }}
        >
          <button
            type="button"
            className="composer-plus"
            onClick={() => fileInputRef.current?.click()}
            aria-label="Attach image"
            title="Attach image"
          >
            <Paperclip size={12} />
          </button>
          <div className="composer-editor">
            <textarea
              ref={inputRef}
              rows={1}
              value={draft}
              onChange={(event) => setDraft(event.target.value)}
              onPaste={(event) => {
                const files = clipboardImageFiles(event.clipboardData);
                if (files.length === 0) return;
                event.preventDefault();
                void addSideAttachments(files);
              }}
              onDragOver={(event) => {
                if (Array.from(event.dataTransfer.types).includes('Files')) event.preventDefault();
              }}
              onDrop={(event) => {
                const files = Array.from(event.dataTransfer.files).filter((file) => file.type.startsWith('image/'));
                if (files.length === 0) return;
                event.preventDefault();
                void addSideAttachments(files);
              }}
              onKeyDown={(event) => {
                if (event.key === 'Enter' && !event.shiftKey) {
                  event.preventDefault();
                  submit();
                }
              }}
              placeholder="Ask about this thread…"
              aria-label="Ask in side chat"
            />
          </div>
          {busy ? (
            <button type="button" className="send-button stop" onClick={onStop} aria-label="Stop side chat">
              <Square size={13} fill="currentColor" />
            </button>
          ) : (
            <button
              type="submit"
              className="send-button"
              disabled={(!draft.trim() && attachments.length === 0) || (attachments.length > 0 && !modelSupportsImages(model))}
              aria-label="Send side-chat message"
            >
              <ArrowUp size={16} strokeWidth={2.6} />
            </button>
          )}
        </form>
      </div>
    </div>
  );
}

function EmptyPane({ icon: Icon, title, detail }: { icon: typeof Globe; title: string; detail: string }) {
  return (
    <div className="empty-pane">
      <Icon size={20} />
      <strong>{title}</strong>
      <p>{detail}</p>
    </div>
  );
}
