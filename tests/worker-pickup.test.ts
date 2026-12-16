import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createServer, type ServerResponse} from 'node:http';
import {once} from 'node:events';
import {setTimeout as delay} from 'node:timers/promises';
import {runPickup} from '../worker/pickup.js';

test('worker filters pings, retains a wake during a claim, reconnects and drains without overlap', async t => {
  let stream: ServerResponse | undefined, connections = 0;
  const state = (recordsCursor: number, collaborationCursor: number, tasksCursor = 0) =>
    'event: workspace\ndata: ' + JSON.stringify({recordsCursor, collaborationCursor, tasksCursor, agentPaused:false}) + '\n\n';
  const server = createServer((req, res) => {
    assert.equal(req.url, '/v1/updates');
    assert.equal(req.headers.authorization, 'Bearer fixture');
    stream = res;
    connections++;
    res.writeHead(200, {'Content-Type':'text/event-stream'});
    res.write(state(0, 0));
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  const stop = new AbortController();
  let calls = 0, active = 0, peak = 0;
  const errors: unknown[] = [];
  const loop = runPickup({
    url:'http://127.0.0.1:' + address.port, token:'fixture', signal:stop.signal,
    onError:error => errors.push(error),
    async check() {
      calls++;
      peak = Math.max(peak, ++active);
      await delay(25);
      active--;
      return calls === 4;
    },
  });
  t.after(async () => { stop.abort(); await loop; server.close(); server.closeAllConnections(); });
  const until = async (ready: () => boolean) => {
    const end = Date.now() + 2000;
    while (!ready() && Date.now() < end) await delay(5);
    assert.ok(ready(), 'missed wake or late poll, checks=' + calls);
  };
  await until(() => calls === 2 && !active);
  stream!.write(state(1, 0) + state(1, 0));
  await delay(60);
  assert.equal(calls, 2);
  const notice = state(1, 1);
  stream!.write(notice.slice(0, 27));
  stream!.write(notice.slice(27));
  await until(() => calls === 3);
  stream!.write(state(1, 1, 1));
  await until(() => calls >= 5 && !active);
  stream!.end();
  await until(() => connections === 2 && calls >= 7);
  assert.equal(peak, 1);
  assert.deepEqual(errors, []);
});

test('worker still checks the queue when the event endpoint is unavailable', async t => {
  const server = createServer((_, res) => { res.writeHead(404).end(); });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  assert.ok(address && typeof address !== 'string');
  const stop = new AbortController();
  let calls = 0;
  const timeout = setTimeout(() => stop.abort(), 5500);
  t.after(() => { clearTimeout(timeout); server.close(); server.closeAllConnections(); });
  await runPickup({
    url:'http://127.0.0.1:' + address.port, token:'fixture', signal:stop.signal,
    onError:error => assert.fail(String(error)), async check() { if (++calls === 2) stop.abort(); return false; },
  });
  assert.equal(calls, 2);
});
