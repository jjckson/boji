import { createDemoServer } from './demo-server.js';

const host = process.env.BOJI_DEMO_HOST ?? '127.0.0.1';
const port = Number(process.env.BOJI_DEMO_PORT ?? 8790);
const publicURL = process.env.BOJI_DEMO_PUBLIC_URL ?? 'https://getboji.com/demo/mcp';
const rateLimitPerMinute = Number(process.env.BOJI_DEMO_RATE_LIMIT ?? 60);

const demo = createDemoServer({ publicURL, rateLimitPerMinute });

await demo.app.listen({ host, port });
console.log(
  JSON.stringify({
    ok: true,
    service: 'boji-demo-mcp',
    mode: 'read_only',
    listen: `http://${host}:${port}`,
    publicURL,
    dataset: demo.summary,
  }),
);

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    void demo.close().finally(() => process.exit(0));
  });
}
