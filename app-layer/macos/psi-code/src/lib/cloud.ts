import { invoke, isTauri } from '@tauri-apps/api/core';
import { useEffect, useRef, useState } from 'react';
import type { Repo, Session } from '../data';

export type CloudConfig = {
  url: string;
  token: string;
};

export type CloudSession = {
  id: string;
  title: string;
  repo: string;
  repoName: string;
  updatedAt: string;
  status: Session['status'];
  running: boolean;
  activeSubagents: number;
  pinned?: boolean;
  messages: Array<{
    id: string;
    role: 'user' | 'assistant';
    text: string;
    time?: string;
    tag?: 'steering';
    questionAnswers?: Session['messages'][number]['questionAnswers'];
    tools?: Array<{ id: string; name: string; label: string; status: string }>;
  }>;
};

export async function getCloudConfig(): Promise<CloudConfig | null> {
  if (!isTauri()) return null;
  return invoke<CloudConfig | null>('cloud_config');
}

function sessionIsWorking(session: Session) {
  const childMessages = Object.values(session.subagentThreads ?? {}).flat();
  return [...session.messages, ...childMessages].some((message) => (
    message.working || message.tools?.some((tool) => tool.status === 'working')
  ));
}

export function cloudSession(
  session: Session,
  repoName: string,
  activity?: { mainWorking: boolean; activeSubagents: number },
): CloudSession {
  const running = activity
    ? activity.mainWorking || activity.activeSubagents > 0
    : sessionIsWorking(session);
  return {
    id: session.id,
    title: session.title,
    repo: session.repo,
    repoName,
    updatedAt: session.updatedAt,
    status: session.status,
    running,
    activeSubagents: activity?.activeSubagents ?? 0,
    ...(session.pinned ? { pinned: true } : {}),
    messages: session.messages.map((message) => ({
      id: message.id,
      role: message.role,
      text: message.text,
      ...(message.time ? { time: message.time } : {}),
      ...(message.tag ? { tag: message.tag } : {}),
      ...(message.questionAnswers?.length ? { questionAnswers: message.questionAnswers } : {}),
      ...(message.tools?.length ? {
        tools: message.tools.map((tool) => ({
          id: tool.id,
          name: tool.name,
          label: tool.label,
          status: tool.status,
        })),
      } : {}),
    })),
  };
}

export async function pushCloud(
  config: CloudConfig,
  payload: { sessions: CloudSession[]; deleted: string[]; repos?: Repo[] },
): Promise<void> {
  const response = await fetch(`${config.url}/api/sync`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${config.token}`,
    },
    body: JSON.stringify(payload),
  });
  if (!response.ok) {
    const data = await response.json().catch(() => ({}));
    throw new Error(data.error || `Cloud sync HTTP ${response.status}`);
  }
}

export function useCloudSync(
  sessions: Session[],
  repos: Repo[],
  activity: Record<string, { mainWorking: boolean; activeSubagents: number }> = {},
) {
  const [config, setConfig] = useState<CloudConfig | null>(null);
  const configRef = useRef<CloudConfig | null>(null);
  const lastSessionsRef = useRef<Map<string, string>>(new Map());
  const lastReposRef = useRef('');
  const inFlightRef = useRef(false);
  const pendingRef = useRef(false);
  const retryRef = useRef<number | null>(null);
  const flushRef = useRef<() => Promise<void>>(async () => {});

  useEffect(() => {
    if (!isTauri()) return;
    let cancelled = false;
    void getCloudConfig().then((next) => {
      if (cancelled || !next) return;
      configRef.current = next;
      setConfig(next);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, []);

  const scheduleRetry = () => {
    if (retryRef.current !== null) return;
    retryRef.current = window.setTimeout(() => {
      retryRef.current = null;
      void flushRef.current();
    }, 4000);
  };

  const flush = async () => {
    const currentConfig = configRef.current;
    if (!currentConfig) return;
    if (inFlightRef.current) {
      pendingRef.current = true;
      return;
    }
    inFlightRef.current = true;
    try {
      const changed: Array<{ session: CloudSession; stable: string }> = [];
      const snapshots = new Map<string, string>();
      for (const session of sessions) {
        const repoName = repos.find((repo) => repo.id === session.repo)?.name ?? session.repo;
        const payload = cloudSession(session, repoName, activity[session.id]);
        const stable = JSON.stringify(payload);
        snapshots.set(session.id, stable);
        if (lastSessionsRef.current.get(session.id) !== stable) changed.push({ session: payload, stable });
      }
      const deleted = [...lastSessionsRef.current.keys()].filter((id) => !snapshots.has(id));
      const reposStable = JSON.stringify(repos);
      const reposChanged = lastReposRef.current !== reposStable;
      if (changed.length === 0 && deleted.length === 0 && !reposChanged) return;
      await pushCloud(currentConfig, {
        sessions: changed.map((item) => item.session),
        deleted,
        ...(reposChanged ? { repos } : {}),
      });
      for (const item of changed) lastSessionsRef.current.set(item.session.id, item.stable);
      for (const id of deleted) lastSessionsRef.current.delete(id);
      if (reposChanged) lastReposRef.current = reposStable;
      if (retryRef.current !== null) {
        window.clearTimeout(retryRef.current);
        retryRef.current = null;
      }
    } catch (error) {
      console.warn('Cloud sync failed:', error instanceof Error ? error.message : error);
      scheduleRetry();
    } finally {
      inFlightRef.current = false;
      if (pendingRef.current) {
        pendingRef.current = false;
        queueMicrotask(() => { void flushRef.current(); });
      }
    }
  };

  flushRef.current = flush;

  useEffect(() => {
    if (!config) return;
    const timer = window.setTimeout(() => { void flushRef.current(); }, 650);
    return () => window.clearTimeout(timer);
  }, [sessions, repos, activity, config]);

  useEffect(() => () => {
    if (retryRef.current !== null) window.clearTimeout(retryRef.current);
  }, []);
}
