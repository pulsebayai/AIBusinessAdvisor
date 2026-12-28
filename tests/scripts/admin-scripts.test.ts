/**
 * 04b plan step 5: the consent wording migration equals `consent-text.md`, and `09_admin_scripts_test.sql` runs the
 * admin scripts as they are (it holds a filled-in copy, because pgTAP runs in a container that sees only its folder).
 */
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';

const root = path.resolve(__dirname, '..', '..');
const read = (...p: string[]) => readFileSync(path.join(root, ...p), 'utf8');
const feature = path.join(root, 'sdlc', 'features', '04b-data-connection');
const migrations = path.join(root, 'supabase', 'migrations');

describe('consent wording tally-v1', () => {
  const generated = execFileSync(
    'node',
    [path.join(root, 'scripts', 'admin', 'consent-text-sql.mjs'), path.join(feature, 'consent-text.md')],
    { encoding: 'utf8' },
  );
  // The migration once it exists, the approved design until then.
  const migration = readdirSync(migrations).find((f) => f.endsWith('_consent_text_tally_v1.sql'));
  const file = migration ? path.join(migrations, migration) : path.join(feature, 'design', 'm2-consent_text_tally_v1.sql');

  it('is published exactly as written in consent-text.md', () => {
    expect(existsSync(file)).toBe(true);
    expect(readFileSync(file, 'utf8')).toBe(generated);
  });

  it('is published as not reviewed, so no real business can agree to it', () => {
    expect(generated).not.toMatch(/reviewed_on|reviewed_by_ref/);
  });
});

describe('admin scripts in 09_admin_scripts_test.sql', () => {
  const test = read('supabase', 'tests', '09_admin_scripts_test.sql');
  const block = (name: string) =>
    test.match(new RegExp(`pg_temp\\.${name}\\(\\).*?\\$script\\$\\n(.*?)\\n\\$script\\$`, 's'))?.[1] ?? '';
  /** The script's statement as a pattern: a placeholder in quotes matches any filled-in value. */
  const pattern = (file: string) => {
    const sql = read('scripts', 'admin', file);
    const escaped = sql.slice(sql.indexOf('do $$')).trim().replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    return new RegExp(`^${escaped.replace(/'__[A-Z_]+__'/g, "'[^'\\n]+'")}$`);
  };

  it.each([
    ['setup', 'setup-business.sql'],
    ['setup_blank', 'setup-business.sql'],
    ['setup_sample', 'setup-business.sql'],
    ['setup_stranger', 'setup-business.sql'],
    ['link_sample', 'link-tally-company.sql'],
  ])('%s is %s with its placeholders filled in', (name, file) => {
    expect(block(name)).toMatch(pattern(file));
  });

  it('setup-business.sql never writes a consent', () => {
    expect(read('scripts', 'admin', 'setup-business.sql')).not.toMatch(/into\s+app\.source_consent/i);
  });
});

describe('platform-admin.sql in 13_platform_admin_test.sql (09 AC-9)', () => {
  const script = read('scripts', 'admin', 'platform-admin.sql');
  const body = script.slice(script.indexOf('do $$')).trim();
  const blocks = [...read('supabase', 'tests', '13_platform_admin_test.sql').matchAll(/\$script\$\n(.*?)\n\$script\$/gs)].map((m) => m[1]);

  it('is tested exactly as it is, with its placeholders filled in', () => {
    const escaped = body.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/'__[A-Z_]+__'/g, "'[^'\\n]+'");
    expect(blocks).toHaveLength(4);
    for (const block of blocks) expect(block).toMatch(new RegExp(`^${escaped}$`));
  });
});
