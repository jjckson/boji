// Keep browser dependencies in the standalone website package, outside the gateway image.
import { spawnSync } from 'node:child_process';
const result = spawnSync(process.execPath, ['website/scripts/validate-ui.mjs'], { stdio: 'inherit' });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
