import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { AccountHub } from '../service/hub.js';
import { runServerBackup } from '../scripts/backup-server.js';

test('服务器在线 SQLite 备份覆盖主库、多租户库与附件，并通过完整性校验与过期清理', async () => {
  const root = mkdtempSync(resolve(tmpdir(), 'boji-server-backup-'));
  const runtimeDir = resolve(root, 'runtime');
  const dataDir = resolve(runtimeDir, 'data');
  const backupsDir = resolve(root, 'backups');
  try {
    const legacy = new Store(dataDir);
    const owner = legacy.createClient('备份测试手机', 'owner');
    legacy.saveRecord({
      id: 'w1', kind: 'workout', expectedVersion: 0, requestID: 'req-1',
      data: { title: '备份校验训练', occurredAt: new Date().toISOString(), status: 'completed', notes: '', exercises: [] },
    }, { actor: owner });
    writeFileSync(resolve(dataDir, 'attachments', 'att-1'), Buffer.from('fake-jpeg'));

    const hub = new AccountHub(resolve(runtimeDir, 'accounts-hub'), { legacyRoot: dataDir });
    const acct = hub.createInvitedAccount('测试租户');
    hub.tenant(acct.accountID);

    // 创建一个 20 天前的旧快照，验证自动清理
    const staleDir = resolve(backupsDir, 'boji-2020-01-01T00-00-00-000Z');
    mkdirSync(staleDir, { recursive: true });
    const oldDate = new Date(Date.now() - 20 * 24 * 60 * 60 * 1000);
    utimesSync(staleDir, oldDate, oldDate);

    // 刻意在不关闭数据库连接（WAL 活跃）的情况下执行在线备份
    const result = await runServerBackup({ runtimeDir, dataDir, backupsDir, keepDays: 14 });
    assert.ok(result.databases.some(d => d.endsWith('workspace.sqlite')));
    assert.ok(result.databases.some(d => d.includes('accounts-hub')));
    assert.ok(existsSync(resolve(result.snapshotDir, 'manifest.json')));
    assert.equal(JSON.parse(readFileSync(resolve(result.snapshotDir, 'manifest.json'), 'utf8')).integrity, 'ok');
    assert.ok(existsSync(resolve(result.snapshotDir, 'runtime', 'data', 'attachments', 'att-1')));
    assert.deepEqual(result.pruned, ['boji-2020-01-01T00-00-00-000Z']);
    assert.equal(existsSync(staleDir), false);

    hub.close();
    legacy.close();
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
