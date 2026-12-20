export type PermissionMode = 'ask' | 'auto';

export const PERMISSION_MODE_STORAGE_KEY = 'psi-code:permission-mode';

export const permissionModes: { value: PermissionMode; label: string; description: string; shortDescription: string }[] = [
  {
    value: 'ask',
    label: 'Ask',
    description: 'Runs edits inside the folder and routine actions without prompting. Asks before big, destructive, or out-of-folder actions.',
    shortDescription: 'Asks for risky or outside-folder actions',
  },
  {
    value: 'auto',
    label: 'Auto',
    description: 'Never asks. It can run any action without confirmation, including destructive actions and anything outside the folder.',
    shortDescription: 'No prompts, can run anything',
  },
];

export function loadPermissionMode(): PermissionMode {
  try {
    const saved = localStorage.getItem(PERMISSION_MODE_STORAGE_KEY);
    if (saved === 'auto') return 'auto';
  } catch { /* ignore */ }
  return 'ask';
}
