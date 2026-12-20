import { invoke, isTauri } from '@tauri-apps/api/core';
import { listen, type UnlistenFn } from '@tauri-apps/api/event';

export type EngineStatus = {
  id: string;
  name: string;
  available: boolean;
  binary: string | null;
  detail: string;
};

export type EngineAttachment = {
  mimeType: string;
  data: string;
};

export type EngineUpdatePayload = {
  uiSessionId: string | null;
  sessionId: string;
  update: Record<string, unknown>;
};

export type EnginePermissionPayload = {
  uiSessionId: string | null;
  requestId: number;
  sessionId: string;
  toolCall: Record<string, unknown>;
};

export function isTauriRuntime() {
  return isTauri();
}

export async function getEngineStatus(): Promise<EngineStatus | null> {
  if (!isTauriRuntime()) return null;
  return invoke<EngineStatus>('engine_status');
}

export async function getWorkspaceRoot(): Promise<string | null> {
  if (!isTauriRuntime()) return null;
  return invoke<string>('workspace_root');
}

export async function startEngine(permissionMode: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_start', { permissionMode });
}

export async function promptEngine(
  uiSessionId: string,
  text: string,
  model: string,
  permissionMode: string,
  cwd: string | null = null,
  attachments: EngineAttachment[] = [],
): Promise<Record<string, unknown>> {
  return invoke<Record<string, unknown>>('engine_prompt', {
    uiSessionId,
    text,
    model,
    permissionMode,
    cwd,
    attachments,
  });
}

export async function promptSideEngine(
  uiSessionId: string,
  text: string,
  model: string,
  cwd: string | null = null,
  attachments: EngineAttachment[] = [],
): Promise<Record<string, unknown>> {
  return invoke<Record<string, unknown>>('engine_side_prompt', {
    uiSessionId,
    text,
    model,
    cwd,
    attachments,
  });
}

export async function cancelSideEngine(uiSessionId: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_side_cancel', { uiSessionId });
}

export async function sendSubagentMessage(uiSessionId: string, name: string, text: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_subagent_message', { uiSessionId, name, text });
}

export async function stopAllSubagents(uiSessionId: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_subagents_stop_all', { uiSessionId });
}

export async function steerEngine(
  uiSessionId: string,
  text: string,
): Promise<Record<string, unknown>> {
  return invoke<Record<string, unknown>>('engine_steer', { uiSessionId, text });
}

export async function cancelEngine(uiSessionId: string): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_cancel', { uiSessionId });
}

export async function respondEnginePermission(requestId: number, allow: boolean): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('engine_permission_response', { requestId, allow });
}

export async function onEngineUpdate(handler: (payload: EngineUpdatePayload) => void): Promise<UnlistenFn> {
  if (!isTauriRuntime()) return () => {};
  return listen<EngineUpdatePayload>('engine:update', (event) => handler(event.payload));
}

export async function onEnginePermission(handler: (payload: EnginePermissionPayload) => void): Promise<UnlistenFn> {
  if (!isTauriRuntime()) return () => {};
  return listen<EnginePermissionPayload>('engine:permission', (event) => handler(event.payload));
}

export type PendingAgentQuestion = {
  id: string;
  sessionId: string;
  questions: unknown[];
  createdAt?: number;
};

export async function listAgentQuestions(): Promise<PendingAgentQuestion[]> {
  if (!isTauriRuntime()) return [];
  return invoke<PendingAgentQuestion[]>('list_agent_questions');
}

export async function answerAgentQuestion(id: string, answers: unknown): Promise<void> {
  if (!isTauriRuntime()) return;
  await invoke('answer_agent_question', { id, answers });
}
