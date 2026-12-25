import { execFileSync, spawn } from 'node:child_process';
import { resolve } from 'node:path';

const queue = resolve('scripts/ios_queue.py');
export const simulatorFlags = ['-jobs', '2', 'OTHER_SWIFT_FLAGS=$(inherited) -j2', '-parallel-testing-enabled', 'NO'];

export async function acquireIOS(): Promise<void> {
  // validate-rest-ui.py calls the training validator under its own lock.
  if (process.env.BOJI_IOS_QUEUE_PARENT === String(process.ppid)) return;
  // Keep the advisory lock through setup, tests and teardown. Closing the
  // parent end of stdin on Node exit releases the helper, even on failure.
  const holder = spawn('python3', [queue, 'hold'], {stdio: ['pipe', 'pipe', 'inherit']});
  await new Promise<void>((resolve, reject) => {
    holder.once('error', reject);
    holder.once('exit', code => reject(new Error('Boji iOS queue exited: ' + code)));
    holder.stdout.once('data', () => resolve());
  });
  holder.stdout.destroy();
  (holder.stdin as import('node:net').Socket).unref();
  holder.unref();
}

export function readySimulator(udid: string, restoreShutdown = false) {
  if (restoreShutdown) process.once('exit', () => {
    try {
      // A rejected preflight can leave the original device powered off.
      const {devices} = JSON.parse(execFileSync('xcrun', ['simctl', 'list', 'devices', '--json'], {encoding:'utf8', timeout:30_000}));
      const target = (Object.values(devices).flat() as {udid:string; state:string}[]).find(d => d.udid === udid);
      if (!target || target.state === 'Shutdown') return;
      execFileSync('xcrun', ['simctl', 'shutdown', udid], {timeout: 90_000});
    } catch (error) {
      console.error('Could not restore simulator to Shutdown', udid, error);
      process.exitCode = 1;
    }
  });
  execFileSync('python3', [queue, 'ready', udid], {stdio: 'inherit'});
}

// Older UI scripts formerly used a single fixed simulator UUID.
export function legacyDestination() {
  const udid = process.env.BOJI_PLAN_SIMULATOR_ID ?? 'E44A95E8-E874-496A-A2EE-A624DC240C42';
  const {devices} = JSON.parse(execFileSync('xcrun', ['simctl', 'list', 'devices', 'available', '--json'], {encoding:'utf8'}));
  const device = (Object.values(devices).flat() as {udid:string; name:string; state:string}[]).find(d => d.udid === udid);
  if (!device || (process.env.BOJI_PLAN_SIMULATOR_ID && !device.name.startsWith('Boji Plan UI Validation'))) {
    throw new Error('Set BOJI_PLAN_SIMULATOR_ID to a dedicated Boji Plan UI Validation simulator.');
  }
  readySimulator(udid, device.state === 'Shutdown');
  return 'platform=iOS Simulator,id=' + udid;
}
