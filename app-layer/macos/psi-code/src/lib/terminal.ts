import { invoke } from '@tauri-apps/api/core';
import { listen, type UnlistenFn } from '@tauri-apps/api/event';

export type TerminalSessionInfo = {
  id: string;
  cwd: string;
  shell: string;
  buffer: string;
};

export type TerminalOutputPayload = {
  id: string;
  data: string;
};

export async function ensureTerminal(cwd: string): Promise<TerminalSessionInfo> {
  return invoke<TerminalSessionInfo>('terminal_ensure', { cwd });
}

export async function writeTerminal(id: string, data: string): Promise<void> {
  await invoke('terminal_write', { id, data });
}

export async function resizeTerminal(id: string, rows: number, cols: number): Promise<void> {
  await invoke('terminal_resize', { id, rows, cols });
}

export async function closeTerminal(id: string): Promise<void> {
  await invoke('terminal_close', { id });
}

export async function onTerminalOutput(handler: (payload: TerminalOutputPayload) => void): Promise<UnlistenFn> {
  return listen<TerminalOutputPayload>('terminal:output', (event) => handler(event.payload));
}
