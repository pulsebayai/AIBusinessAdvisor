#!/usr/bin/env node
// 01b AC-30 (+ A1): Markdown evidence summary of a regression run.
//
//   node scripts/regression-summary.mjs <artifacts-dir> --run-url <url> --target <t> --mode <m>
//     --sha <sha> [--out <file>] [--ci-median <ci-timing --json file>]
//
// Reads every `**/*.xml` JUnit file (Jest, tap-junit pgTAP, Playwright, Maestro), every
// `reports/hosted/*.json` and every `**/local-only.list.json` (A1). Prints test names and counts
// only: never <failure>/<error> bodies or messages, never <system-out>/<system-err>.
// Exit 1 when no report exists or a file cannot be parsed (the file is named).
// No dependency: a small, strict JUnit reader (well-formedness is checked so a truncated file fails).
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const MAX_FAILING = 20;
const LOCAL_ONLY_LIST = 'local-only.list.json';

class Unparseable extends Error {
  constructor(file, why) {
    super(`${file}: not parseable (${why})`);
  }
}

// ---------- files ----------

function walk(dir) {
  const out = [];
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...walk(p));
    else if (e.isFile()) out.push(p);
  }
  return out.sort();
}

// ---------- minimal strict XML reader ----------

const ENTITIES = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" };
function decode(s) {
  return s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => {
    if (e[0] === '#') return String.fromCodePoint(e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
    return ENTITIES[e] ?? m;
  });
}

function parseAttrs(src, file) {
  const attrs = {};
  const re = /([A-Za-z_:][\w.:-]*)\s*=\s*("([^"]*)"|'([^']*)')/g;
  let rest = src;
  for (const m of src.matchAll(re)) {
    attrs[m[1]] = decode(m[3] ?? m[4] ?? '');
    rest = rest.replace(m[0], '');
  }
  if (rest.trim() !== '') throw new Unparseable(file, 'malformed attributes');
  return attrs;
}

/** Parse XML into { name, attrs, children } elements (text is ignored: it is never printed). */
export function parseXml(xml, file) {
  const root = { name: '#root', attrs: {}, children: [] };
  const stack = [root];
  let i = 0;
  while (i < xml.length) {
    const lt = xml.indexOf('<', i);
    if (lt < 0) break;
    if (xml.startsWith('<?', lt)) {
      const end = xml.indexOf('?>', lt);
      if (end < 0) throw new Unparseable(file, 'unterminated declaration');
      i = end + 2;
    } else if (xml.startsWith('<!--', lt)) {
      const end = xml.indexOf('-->', lt);
      if (end < 0) throw new Unparseable(file, 'unterminated comment');
      i = end + 3;
    } else if (xml.startsWith('<![CDATA[', lt)) {
      const end = xml.indexOf(']]>', lt);
      if (end < 0) throw new Unparseable(file, 'unterminated CDATA');
      i = end + 3;
    } else if (xml.startsWith('<!', lt)) {
      const end = xml.indexOf('>', lt);
      if (end < 0) throw new Unparseable(file, 'unterminated doctype');
      i = end + 1;
    } else {
      // find the closing '>' outside quotes
      let j = lt + 1;
      let q = null;
      for (; j < xml.length; j++) {
        const c = xml[j];
        if (q) {
          if (c === q) q = null;
        } else if (c === '"' || c === "'") q = c;
        else if (c === '>') break;
        else if (c === '<') throw new Unparseable(file, 'unexpected "<" inside a tag');
      }
      if (j >= xml.length) throw new Unparseable(file, 'unterminated tag');
      const body = xml.slice(lt + 1, j);
      i = j + 1;
      if (body.startsWith('/')) {
        const name = body.slice(1).trim();
        const top = stack.pop();
        if (!top || top === root || top.name !== name) throw new Unparseable(file, `mismatched </${name}>`);
        continue;
      }
      const selfClose = body.endsWith('/');
      const inner = selfClose ? body.slice(0, -1) : body;
      const nm = /^([A-Za-z_:][\w.:-]*)/.exec(inner);
      if (!nm) throw new Unparseable(file, 'bad tag name');
      const el = { name: nm[1], attrs: parseAttrs(inner.slice(nm[1].length), file), children: [] };
      stack[stack.length - 1].children.push(el);
      if (!selfClose) stack.push(el);
    }
  }
  if (stack.length !== 1) throw new Unparseable(file, `unclosed <${stack[stack.length - 1].name}>`);
  if (root.children.length === 0) throw new Unparseable(file, 'no root element');
  return root;
}

function* descendants(el, name) {
  for (const c of el.children) {
    if (c.name === name) yield c;
    yield* descendants(c, name);
  }
}

/** Counts and failing names (names only) from one JUnit document. */
export function junitCounts(root) {
  const counts = { passed: 0, failed: 0, skipped: 0, errors: 0 };
  const failing = [];
  const all = [];
  for (const tc of descendants(root, 'testcase')) {
    const kids = new Set(tc.children.map((c) => c.name));
    const name = tc.attrs.name || tc.attrs.classname || '(unnamed)';
    let result;
    if (kids.has('error')) result = 'errors';
    else if (kids.has('failure')) result = 'failed';
    else if (kids.has('skipped')) result = 'skipped';
    else result = 'passed';
    counts[result]++;
    if (result === 'errors' || result === 'failed') failing.push(name);
    all.push({ name, result });
  }
  return { counts, failing, all };
}

// ---------- A1: @local-only list ----------

function countListTests(suites) {
  let n = 0;
  for (const s of suites ?? []) {
    for (const spec of s.specs ?? []) n += Array.isArray(spec.tests) ? spec.tests.length : 0;
    if (Array.isArray(s.suites)) n += countListTests(s.suites);
  }
  return n;
}

// ---------- markdown ----------

const cell = (s) => String(s).replace(/\|/g, '\\|').replace(/\r?\n/g, ' ');

function envOf(rel, target) {
  const base = path.basename(rel).toLowerCase();
  // Jest unit/governance (static job) runs on the runner, not against the target.
  if (base.startsWith('jest') || rel.toLowerCase().includes('static')) return 'runner';
  return target;
}

export function summarize(dir, opts) {
  const files = walk(dir);
  const rel = (f) => path.relative(dir, f).split(path.sep).join('/');
  const xmlFiles = files.filter((f) => f.toLowerCase().endsWith('.xml'));
  const perfFiles = files.filter((f) => /(^|\/)reports\/hosted\/[^/]+\.json$/.test(rel(f)));
  const listFiles = files.filter((f) => path.basename(f) === LOCAL_ONLY_LIST);
  if (xmlFiles.length === 0 && perfFiles.length === 0) {
    throw new Error(`no report found under ${dir} (no JUnit *.xml, no reports/hosted/*.json)`);
  }

  const suites = xmlFiles.map((f) => {
    let root;
    try {
      root = parseXml(readFileSync(f, 'utf8'), rel(f));
    } catch (e) {
      if (e instanceof Unparseable) throw e;
      throw new Unparseable(rel(f), 'read error');
    }
    return { file: rel(f), ...junitCounts(root) };
  });

  const hosted = [];
  for (const f of perfFiles) {
    let data;
    try {
      data = JSON.parse(readFileSync(f, 'utf8'));
    } catch {
      throw new Unparseable(rel(f), 'not JSON');
    }
    hosted.push({ file: rel(f), data });
  }

  let excluded = 'not reported';
  if (listFiles.length) {
    let n = 0;
    for (const f of listFiles) {
      let data;
      try {
        data = JSON.parse(readFileSync(f, 'utf8'));
      } catch {
        throw new Unparseable(rel(f), 'not JSON');
      }
      if (!data || !Array.isArray(data.suites)) throw new Unparseable(rel(f), 'no top-level "suites" array');
      n += countListTests(data.suites);
    }
    excluded = String(n);
  }

  const L = [];
  L.push(`# Regression summary — ${opts.target} / ${opts.mode}`);
  L.push('');
  L.push(`- Target: ${opts.target}`);
  L.push(`- Mode: ${opts.mode}`);
  L.push(`- Commit: ${opts.sha}`);
  L.push(`- Run: ${opts.runUrl}`);
  L.push(`- Date (UTC): ${new Date().toISOString().slice(0, 10)}`);
  L.push('');
  L.push('## Suites');
  L.push('');
  L.push('| Suite | Env | Passed | Failed | Skipped | Errors |');
  L.push('|---|---|---|---|---|---|');
  for (const s of suites) {
    const c = s.counts;
    L.push(`| ${cell(s.file)} | ${envOf(s.file, opts.target)} | ${c.passed} | ${c.failed} | ${c.skipped} | ${c.errors} |`);
  }
  L.push('');
  L.push(`Excluded @local-only tests: ${excluded}`);

  const withFailures = suites.filter((s) => s.failing.length);
  if (withFailures.length) {
    L.push('');
    L.push('## Failing tests (names only)');
    for (const s of withFailures) {
      L.push('');
      L.push(`### ${cell(s.file)}`);
      for (const n of s.failing.slice(0, MAX_FAILING)) L.push(`- ${cell(n)}`);
      if (s.failing.length > MAX_FAILING) L.push(`- … and ${s.failing.length - MAX_FAILING} more`);
    }
  }

  const hostedSuites = suites.filter((s) => /(^|\/)hosted[^/]*\.xml$/i.test(s.file));
  L.push('');
  L.push('## Hosted checks');
  L.push('');
  if (hostedSuites.length) {
    L.push('| Check | Result |');
    L.push('|---|---|');
    for (const s of hostedSuites) for (const t of s.all) L.push(`| ${cell(t.name)} | ${t.result === 'passed' ? 'pass' : t.result === 'skipped' ? 'skipped' : 'FAIL'} |`);
  } else L.push('Not run.');

  L.push('');
  L.push('## Perf');
  L.push('');
  const perf = hosted.filter((h) => Array.isArray(h.data?.results));
  if (perf.length) {
    for (const h of perf) {
      L.push(`Dataset: ${cell(h.data.dataset ?? 'unknown')} · Formula: ${cell(h.data.formula ?? 'unknown')}`);
      L.push('');
      L.push('| RPC | User | p50 ms | p95 ms | max ms | Threshold ms | Pass |');
      L.push('|---|---|---|---|---|---|---|');
      for (const r of h.data.results) {
        L.push(`| ${cell(r.rpc)} | ${cell(r.user)} | ${r.p50_ms} | ${r.p95_ms} | ${r.max_ms} | ${r.threshold_ms} | ${r.pass ? 'yes' : 'NO'} |`);
      }
      L.push('');
    }
  } else L.push('Not run.');

  if (opts.ciMedian !== undefined) {
    let line = 'PR CI median (AC-2): not available';
    try {
      const j = JSON.parse(readFileSync(opts.ciMedian, 'utf8'));
      if (j && j.median_min !== null && j.median_min !== undefined) {
        line = `PR CI median (AC-2): ${j.median_min} min over ${j.n} code runs (limit 10 min)`;
      } else if (j && typeof j.n === 'number') line = `PR CI median (AC-2): not available (n = ${j.n})`;
    } catch {
      // informational only (spec regression.yml job 10: `ci-timing … || true`)
    }
    L.push('');
    L.push(line);
  }
  L.push('');
  return L.join('\n');
}

function parseArgs(argv) {
  const o = {};
  const pos = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const take = () => {
      const v = argv[++i];
      if (v === undefined) throw new Error(`${a} needs a value`);
      return v;
    };
    if (a === '--run-url') o.runUrl = take();
    else if (a === '--target') o.target = take();
    else if (a === '--mode') o.mode = take();
    else if (a === '--sha') o.sha = take();
    else if (a === '--out') o.out = take();
    else if (a === '--ci-median') o.ciMedian = take();
    else if (a.startsWith('-')) throw new Error(`unknown argument: ${a}`);
    else pos.push(a);
  }
  if (pos.length !== 1) throw new Error('usage: regression-summary.mjs <artifacts-dir> --run-url <url> --target <t> --mode <m> --sha <sha> [--out <file>] [--ci-median <file>]');
  for (const k of ['runUrl', 'target', 'mode', 'sha']) if (!o[k]) throw new Error(`missing --${k.replace('runUrl', 'run-url')}`);
  o.dir = pos[0];
  return o;
}

export function main(argv) {
  const o = parseArgs(argv);
  const md = summarize(o.dir, o);
  if (o.out) writeFileSync(o.out, md);
  process.stdout.write(md);
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (e) {
    process.stderr.write(`regression-summary: ${e?.message ?? e}\n`);
    process.exitCode = 1;
  }
}
