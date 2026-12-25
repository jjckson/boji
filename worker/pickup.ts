import { setTimeout as sleep } from 'node:timers/promises';

// The stream is a hint. Only a successful claim grants the right to run a task.
async function watchWork(url: string, token: string, signal: AbortSignal, wake: () => void, connected: (value: boolean) => void, discover?: () => void) {
  let retry = 500;
  while (!signal.aborted) {
    const connection = new AbortController();
    const start = Date.now();
    try {
      const response = await fetch(url, {
        headers: {Authorization: 'Bearer ' + token, Accept: 'text/event-stream'},
        redirect: 'error',
        signal: AbortSignal.any([signal, connection.signal, AbortSignal.timeout(35000)]),
      });
      if (!response.ok || !response.body || !response.headers.get('content-type')?.startsWith('text/event-stream')) {
        await response.body?.cancel();
        throw new Error('No update stream');
      }
      let pending = '', previous = '';
      for await (const chunk of response.body.pipeThrough(new TextDecoderStream())) {
        pending += chunk;
        if (pending.length > 65536) break;
        const lines = pending.split('\n');
        pending = lines.pop()!;
        for (const line of lines) {
          if (!line.startsWith('data:')) continue;
          const update = JSON.parse(line.slice(5));
          if (update.discover === true) discover?.();
          connected(Number.isInteger(update.collaborationCursor) && Number.isInteger(update.tasksCursor));
          // Always recheck after reconnect. Ignore rest timers, record writes and pings.
          const key = JSON.stringify([update.collaborationCursor, update.tasksCursor, update.agentPaused]);
          if (key !== previous) { previous = key; wake(); }
        }
      }
    } catch {
      // Older services, proxies and offline networks still have the periodic check.
    } finally {
      connected(false);
      connection.abort();
    }
    if (signal.aborted) return;
    retry = Date.now() - start >= 10000 ? 250 : Math.min(retry * 2, 10000);
    await sleep(retry, undefined, {signal}).catch(() => {});
  }
}

export async function runPickup(options: {
  url: string, token: string, signal: AbortSignal, updatesPath?: string, discover?: () => void,
  check: () => Promise<boolean>, onError: (error: unknown) => void,
}) {
  const {url, token, signal, check, onError} = options;
  let pending = true, streaming = false;
  let notify: (() => void) | undefined;
  const wake = () => { pending = true; notify?.(); };
  signal.addEventListener('abort', wake, {once: true});
  const stream = watchWork(url+(options.updatesPath??'/v1/updates'), token, signal, wake, value => {
    if (streaming && !value) wake();
    streaming = value;
  }, options.discover);
  while (!signal.aborted) {
    if (!pending) {
      await new Promise<void>(resolve => {
        const timer = setTimeout(resolve, streaming ? 10000 : 2500);
        notify = () => { clearTimeout(timer); resolve(); };
      });
      notify = undefined;
    }
    if (signal.aborted) break;
    pending = false;
    try {
      // Keep one consumer, and retain notifications received during claim or execution.
      if (await check()) pending = true;
    } catch (error) {
      onError(error);
      await sleep(2500, undefined, {signal}).catch(() => {});
    }
  }
  signal.removeEventListener('abort', wake);
  await stream;
}
