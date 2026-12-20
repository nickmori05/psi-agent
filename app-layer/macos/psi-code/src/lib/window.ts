import { useEffect, useState } from 'react';
import { getCurrentWindow } from '@tauri-apps/api/window';
import { invoke } from '@tauri-apps/api/core';
import { isTauriRuntime } from './engine';

export async function openExternalUrl(url: string): Promise<void> {
  if (!isTauriRuntime()) {
    window.open(url, '_blank', 'noopener,noreferrer');
    return;
  }
  await invoke('open_external', { url });
}

export function useNativeFullscreen() {
  const [fullscreen, setFullscreen] = useState(false);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    const win = getCurrentWindow();
    let cancelled = false;
    let unlisten: (() => void) | undefined;

    const refresh = () => {
      win.isFullscreen()
        .then((value) => {
          if (!cancelled) setFullscreen(value);
        })
        .catch(() => { /* ignore */ });
    };

    refresh();
    win.onResized(refresh)
      .then((stop) => {
        if (cancelled) stop();
        else unlisten = stop;
      })
      .catch(() => { /* ignore */ });

    return () => {
      cancelled = true;
      unlisten?.();
    };
  }, []);

  return fullscreen;
}
