import { DatabaseSync, backup } from 'node:sqlite';
import { chmodSync, cpSync, existsSync, mkdirSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { dataRoot, runtimeRoot } from '../service/paths.js';

export interface ServerBackupOptions {
  runtimeDir?: string;
  dataDir?: string;
  backupsDir?: string;
  keepDays?: number;
  now?: Date;
}

export interface ServerBackupResult {
  snapshotDir: string;
  databases: string[];
  pruned: string[];
  createdAt: string;
}

function collectSQLiteFiles(root: string, out: string[] = []): string[] {
  if (!existsSync(root)) return out;
  for (const entry of readdirSync(root, { withFileTypes: true })) {
    if (entry.name === 'backups' || entry.name === 'attachments') continue;
    const full = resolve(root, entry.name);
    if (entry.isDirectory()) {
      collectSQLiteFiles(full, out);
    } else if (entry.isFile() && entry.name.endsWith('.sqlite')) {
      out.push(full);
    }
  }
  return out;
}

function collectAttachmentDirs(root: string, out: string[] = []): string[] {
  if (!existsSync(root)) return out;
  for (const entry of readdirSync(root, { withFileTypes: true })) {
    if (entry.name === 'backups') continue;
    const full = resolve(root, entry.name);
    if (entry.isDirectory()) {
      if (entry.name === 'attachments') out.push(full);
      else collectAttachmentDirs(full, out);
    }
  }
  return out;
}

/**
 * Online, WAL-safe SQLite backup for both standalone and hosted multi-tenant Boji servers.
 * Uses SQLite's online backup API, verifies PRAGMA integrity_check on every snapshot,
 * copies attachments, enforces 0700/0600 permissions, and prunes old snapshots.
 */
export async function runServerBackup(options: ServerBackupOptions = {}): Promise<ServerBackupResult> {
  const runtimeDir = resolve(options.runtimeDir ?? runtimeRoot);
  const dataDir = resolve(options.dataDir ?? dataRoot);
  const backupsDir = resolve(options.backupsDir ?? process.env.BOJI_BACKUP_DIR ?? resolve(runtimeDir, 'backups'));
  const keepDays = Math.max(1, Number(options.keepDays ?? process.env.BOJI_BACKUP_KEEP_DAYS ?? 14));
  const now = options.now ?? new Date();
  const stamp = now.toISOString().replace(/[:.]/g, '-');
  const snapshotDir = resolve(backupsDir, `boji-${stamp}`);

  mkdirSync(snapshotDir, { recursive: true, mode: 0o700 });

  const searchRoots = Array.from(new Set([runtimeDir, dataDir]));
  const sqliteFiles = Array.from(new Set(searchRoots.flatMap(root => collectSQLiteFiles(root)))).sort();
  const attachmentDirs = Array.from(new Set(searchRoots.flatMap(root => collectAttachmentDirs(root)))).sort();

  const backedUp: string[] = [];
  for (const sourcePath of sqliteFiles) {
    const baseRoot = sourcePath.startsWith(runtimeDir + '/') || sourcePath === runtimeDir ? runtimeDir : dataDir;
    const rel = relative(baseRoot, sourcePath);
    const prefix = baseRoot === runtimeDir ? 'runtime' : 'data';
    const targetPath = resolve(snapshotDir, prefix, rel);
    mkdirSync(dirname(targetPath), { recursive: true, mode: 0o700 });

    const sourceDB = new DatabaseSync(sourcePath, { readOnly: true });
    try {
      await backup(sourceDB, targetPath);
    } finally {
      sourceDB.close();
    }

    chmodSync(targetPath, 0o600);
    const verifyDB = new DatabaseSync(targetPath, { readOnly: true });
    try {
      const check = verifyDB.prepare('PRAGMA integrity_check').get() as { integrity_check?: string } | undefined;
      if (check?.integrity_check !== 'ok') {
        throw new Error(`SQLite 备份完整性检查失败：${sourcePath}`);
      }
    } finally {
      verifyDB.close();
    }
    backedUp.push(`${prefix}/${rel}`);
  }

  for (const sourceAttachments of attachmentDirs) {
    const baseRoot = sourceAttachments.startsWith(runtimeDir + '/') || sourceAttachments === runtimeDir ? runtimeDir : dataDir;
    const rel = relative(baseRoot, sourceAttachments);
    const prefix = baseRoot === runtimeDir ? 'runtime' : 'data';
    const targetDir = resolve(snapshotDir, prefix, rel);
    mkdirSync(dirname(targetDir), { recursive: true, mode: 0o700 });
    cpSync(sourceAttachments, targetDir, { recursive: true });
  }

  writeFileSync(
    resolve(snapshotDir, 'manifest.json'),
    JSON.stringify({ createdAt: now.toISOString(), integrity: 'ok', databases: backedUp, keepDays }, null, 2),
    { mode: 0o600 },
  );

  // Prune older snapshots beyond retention window (never delete the snapshot just created).
  const cutoffMs = now.getTime() - keepDays * 24 * 60 * 60 * 1000;
  const pruned: string[] = [];
  if (existsSync(backupsDir)) {
    for (const entry of readdirSync(backupsDir, { withFileTypes: true })) {
      if (!entry.isDirectory() || !entry.name.startsWith('boji-')) continue;
      const candidate = resolve(backupsDir, entry.name);
      if (candidate === snapshotDir) continue;
      const mtimeMs = statSync(candidate).mtimeMs;
      if (mtimeMs < cutoffMs) {
        rmSync(candidate, { recursive: true, force: true });
        pruned.push(entry.name);
      }
    }
  }

  return { snapshotDir, databases: backedUp, pruned, createdAt: now.toISOString() };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const result = await runServerBackup();
  console.log(JSON.stringify({ ok: true, ...result }));
}
