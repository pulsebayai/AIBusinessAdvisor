#!/usr/bin/env node
// 01b A9 R2: summarise `supabase db diff --output-format json` for scripts/hosted/check-drift.sh.
//
//   supabase db diff … --output-format json | node scripts/hosted/drift-summary.mjs
//
// Reads the JSON ({ "diff": "<sql>" }) on stdin, never argv. Prints one `check-drift: ` line per
// summary line; exit 0 when the diff is empty, 1 when it is not, 1 on unexpected input.
// Each statement is reduced to its first code line cut before any literal, expression, grantee,
// default or body, so only keywords and identifiers are printed.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const PREFIX = 'check-drift: ';
const DIRECTION = 'db diff: DROP = in migration files, missing on target; CREATE = on target only';
const NO_DIFF = 'db diff: no differences';
const UNEXPECTED = 'db diff: unexpected output';
const MAX = 160;
const CUT = /\(|'|=|\$|\sAS\s|\sUSING\s|\sWITH\s|\sDEFAULT\s|\sTO\s|\sFROM\s/i;
const DOLLAR_TAG = /^\$([A-Za-z_][A-Za-z0-9_]*)?\$/;

/**
 * Splits SQL into statements on `;` at line end, outside single quotes, double-quoted identifiers,
 * dollar quotes and `--` comments. Returns the raw statement texts without the terminating `;`.
 */
function splitStatements(sql) {
  const out = [];
  let start = 0;
  let i = 0;
  const n = sql.length;
  while (i < n) {
    const c = sql[i];
    if (c === '-' && sql[i + 1] === '-') {
      const nl = sql.indexOf('\n', i);
      i = nl === -1 ? n : nl;
    } else if (c === "'" || c === '"') {
      let j = i + 1;
      for (;;) {
        const k = sql.indexOf(c, j);
        if (k === -1) { j = n; break; }
        if (sql[k + 1] === c) { j = k + 2; continue; }
        j = k + 1;
        break;
      }
      i = j;
    } else if (c === '$') {
      const m = DOLLAR_TAG.exec(sql.slice(i));
      if (m) {
        const close = sql.indexOf(m[0], i + m[0].length);
        i = close === -1 ? n : close + m[0].length;
      } else {
        i++;
      }
    } else if (c === ';') {
      let j = i + 1;
      while (j < n && (sql[j] === ' ' || sql[j] === '\t' || sql[j] === '\r')) j++;
      if (j >= n || sql[j] === '\n') {
        out.push(sql.slice(start, i));
        start = j;
      }
      i++;
    } else {
      i++;
    }
  }
  out.push(sql.slice(start));
  return out;
}

/** First code line of a statement (blank and `--` lines skipped), or '' when there is none. */
function firstCodeLine(stmt) {
  for (const line of stmt.split('\n')) {
    const t = line.trim();
    if (t && !t.startsWith('--')) return t;
  }
  return '';
}

function headline(line) {
  const cut = CUT.exec(line);
  const head = cut ? line.slice(0, cut.index) : line;
  return head.replace(/;\s*$/, '').replace(/"/g, '').replace(/\s+/g, ' ').trim().slice(0, MAX).trimEnd();
}

/** Summary lines (without the `check-drift: ` prefix) for a `db diff` SQL text. */
export function summarize(sql) {
  const heads = splitStatements(String(sql ?? '')).map(firstCodeLine).filter(Boolean);
  if (heads.length === 0) return [NO_DIFF];
  return [DIRECTION, ...heads.map((h) => `drift: ${headline(h)}`), `db diff: ${heads.length} statement(s) differ`];
}

/** CLI core: stdin text → { code, lines }. */
export function run(stdin) {
  let j;
  try {
    j = JSON.parse(stdin);
  } catch {
    return { code: 1, lines: [UNEXPECTED] };
  }
  if (!j || typeof j !== 'object' || typeof j.diff !== 'string') return { code: 1, lines: [UNEXPECTED] };
  const lines = summarize(j.diff);
  return { code: lines.length === 1 && lines[0] === NO_DIFF ? 0 : 1, lines };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  let stdin = '';
  try {
    stdin = readFileSync(0, 'utf8');
  } catch {
    stdin = '';
  }
  const res = run(stdin);
  process.stdout.write(res.lines.map((l) => `${PREFIX}${l}`).join('\n') + '\n');
  process.exitCode = res.code;
}
