import type { Message } from '../data';

export const CONTEXT_LIMIT = 1000000;
export const CONTEXT_RING_RADIUS = 7.5;
export const CONTEXT_RING_CIRCUMFERENCE = 2 * Math.PI * CONTEXT_RING_RADIUS;

export function estimateContextUsage(messages: Message[], limit = CONTEXT_LIMIT) {
  const conversation = Math.max(800, Math.ceil(messages.reduce((total, message) => {
    const text = message.text?.length ?? 0;
    const tools = (message.tools ?? []).reduce(
      (toolTotal, tool) => toolTotal + tool.label.length + (tool.detail?.length ?? 0) + (tool.meta?.length ?? 0),
      0,
    );
    return total + text + tools;
  }, 0) / 4));
  const system = 13200;
  const tools = 4800;
  const memory = 1400;
  const parts = [
    { key: 'system', label: 'System prompt', tokens: system },
    { key: 'conversation', label: 'Conversation', tokens: conversation },
    { key: 'tools', label: 'Tool results', tokens: tools },
    { key: 'memory', label: 'Memory', tokens: memory },
  ];
  const total = parts.reduce((sum, part) => sum + part.tokens, 0);
  return { parts, total, limit, percent: Math.min(100, (total / limit) * 100) };
}
