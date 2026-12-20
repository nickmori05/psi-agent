import { models } from '../data';

export const modelOptions = [...new Set(models.map((option) => option.name))];
export const branchOptions = [
  'main',
  'feature/context-tracker',
  'feature/slash-commands',
  'design/settings-refresh',
  'fix/chat-row-actions',
];
