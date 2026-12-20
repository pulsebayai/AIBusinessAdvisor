/** Spawns `call-export.mjs` (see there) and returns its parsed JSON line. */
import { spawnSync } from 'node:child_process';
import path from 'node:path';

const helper = path.join(__dirname, 'call-export.mjs');

export type CallResult = { ok: true; value: unknown } | { ok: false; error: string };

export function callExport(modulePath: string, exportName: string, args: unknown[]): CallResult {
  const res = spawnSync(process.execPath, [helper, modulePath, exportName, JSON.stringify(args)], {
    encoding: 'utf8',
    timeout: 20_000,
  });
  const line = res.stdout.trim().split('\n').pop() ?? '';
  try {
    return JSON.parse(line) as CallResult;
  } catch {
    return { ok: false, error: `helper output not JSON (status ${res.status}): ${res.stderr.slice(0, 300)}` };
  }
}
