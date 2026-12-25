/** Spawns `run-with-exec.mjs` (see there) with a scenario and returns what it recorded. */
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

const harness = path.join(__dirname, 'run-with-exec.mjs');

export type ExecCall = { cmd: string; args: string[] };
export type Recorded = {
  result: unknown;
  prints: string[];
  asks: { question: string; hidden: boolean }[];
  calls: ExecCall[];
  stray: string;
  status: number | null;
};

export function runWithExec(modulePath: string, scenario: Record<string, unknown>): Recorded {
  const dir = mkdtempSync(path.join(tmpdir(), 'aiba-exec-'));
  const out = path.join(dir, 'out.json');
  const file = path.join(dir, 'scenario.json');
  writeFileSync(file, JSON.stringify({ ...scenario, out }));
  const res = spawnSync(process.execPath, [harness, modulePath, file], { encoding: 'utf8', timeout: 20_000, env: { PATH: process.env.PATH ?? '' } });
  try {
    const rec = JSON.parse(readFileSync(out, 'utf8')) as Omit<Recorded, 'status'>;
    return { ...rec, status: res.status };
  } catch {
    return { result: { harnessError: `no output (status ${res.status}): ${res.stderr.slice(0, 200)}` }, prints: [], asks: [], calls: [], stray: '', status: res.status };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}
