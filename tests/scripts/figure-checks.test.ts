/**
 * 06b PR-D step 4: the admin query scripts/admin/figure-checks.sql (plan-06b "PR-D (step 4), settled"): which cards
 * wait for a figure check after "Figure looks wrong". Read-only, no names. Its behaviour is tested by
 * supabase/tests/09_figure_checks_test.sql, which holds a copy of the statement (pgTAP sees only its own folder);
 * this file fails when the copy and the script differ, and checks the script by its text.
 * Choice (tester, 2026-12-25): the script is `--` comment lines (what it is for, how to run it, read-only) followed by
 * exactly the one statement; the statement starts with `select`.
 * PR-D review change 8 (2026-12-25): the statement also gives `figures_as_of` (the day of the record it picks); one
 * comment line, on a line of its own, shows how to read that record's figures: `select figures from
 * metrics.action_record where action_id = ... and as_of_date = <figures_as_of>` (the words in that order).
 */
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(__dirname, '..', '..');
const file = path.join(root, 'scripts', 'admin', 'figure-checks.sql');
const script = () => readFileSync(file, 'utf8');
/** The script without its comment lines and blank lines. */
const statement = () =>
  script()
    .split('\n')
    .filter((l) => !/^\s*--/.test(l) && l.trim() !== '')
    .join('\n')
    .trim();
const pgtap = readFileSync(path.join(root, 'supabase', 'tests', '09_figure_checks_test.sql'), 'utf8');
const block = pgtap.match(/pg_temp\.figure_checks_sql\(\).*?\$script\$\n(.*?)\n\$script\$/s)?.[1] ?? '';

describe('scripts/admin/figure-checks.sql', () => {
  it('exists', () => {
    expect(existsSync(file)).toBe(true);
  });

  it('is the statement tested in 09_figure_checks_test.sql, word for word', () => {
    expect(block).not.toBe('');
    expect(statement()).toBe(block.trim());
  });

  it('is one select and nothing else: no write, no DDL, no session change', () => {
    const sql = statement().replace(/'[^']*'/g, "''");
    expect(sql).toMatch(/^select\s/i);
    expect(sql.replace(/;\s*$/, '')).not.toContain(';');
    expect(sql).not.toMatch(
      /\b(insert|update|delete|merge|truncate|create|alter|drop|grant|revoke|call|do|perform|copy|vacuum|analyze|lock|notify|set|reset|begin|commit|for\s+update|for\s+share)\b/i,
    );
    expect(sql).not.toMatch(/\b(record_figure_check|tap_action|run_actions|plan_actions|pg_advisory)\w*/i);
  });

  it('names nobody: no name, email, figure or detail is read', () => {
    const sql = statement();
    expect(sql).not.toMatch(/\bcdm\./i); // ledgers and items hold the names
    expect(sql).not.toMatch(/\bauth\./i);
    expect(sql).not.toMatch(/\bapp\.(business|membership)\b/i);
    expect(sql).not.toMatch(/\b(name|email|figures|details|amount|acted_amount)\b/i);
  });

  it('reads only the action tables', () => {
    const tables = [...statement().matchAll(/\b(?:metrics|app|cdm|auth|public|src_tally|vault|extensions)\.[a-z_]+/gi)].map((m) => m[0]);
    expect(tables.length).toBeGreaterThan(0);
    for (const t of tables) expect(['metrics.action', 'metrics.action_event', 'metrics.action_record']).toContain(t);
  });

  it('says in its comments that it is read-only and how to run it', () => {
    const comments = script()
      .split('\n')
      .filter((l) => /^\s*--/.test(l))
      .join('\n');
    expect(comments).toMatch(/read-only/i);
    expect(comments).toMatch(/record_figure_check/);
  });

  it('PR-D review change 8: names the day of the record (figures_as_of) and says in a comment how to read its figures', () => {
    expect(statement()).toMatch(/\bas\s+figures_as_of\b/i);
    const lines = script()
      .split('\n')
      .filter((l) => /^\s*--/.test(l));
    // e.g. "-- select figures from metrics.action_record where action_id = '<action_id>' and as_of_date = '<figures_as_of>';"
    expect(lines.some((l) => /\bselect\b.*\bfigures\b.*\bfrom\s+metrics\.action_record\b.*\bfigures_as_of\b/i.test(l))).toBe(true);
  });
});
