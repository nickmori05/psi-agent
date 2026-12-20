import { invoke, isTauri } from '@tauri-apps/api/core';

export type RepoFileEntry = {
  name: string;
  path: string;
  kind: 'folder' | 'file';
};

export type RepoFilesResult = {
  entries: RepoFileEntry[];
  truncated: boolean;
};

export async function listRepoFiles(root: string): Promise<RepoFilesResult> {
  if (!isTauri()) return { entries: [], truncated: false };
  return invoke<RepoFilesResult>('list_repo_files', { root });
}

export async function readRepoFile(root: string, path: string): Promise<string> {
  if (!isTauri()) throw new Error('The file browser is only available in the desktop app');
  return invoke<string>('read_repo_file', { root, path });
}
