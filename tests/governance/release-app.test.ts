/**
 * 01c AC-20, AC-21: `.github/workflows/release-app.yml`, the only way an app reaches staging or production.
 * Started by hand from main; one app (Android or web) and one target per run; the commit is named, so production can
 * get exactly what staging was tested with. Production runs in the environment `prod-app` (required reviewer Raja),
 * because `prod` holds no secrets, ever.
 */
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';

import { parse } from 'yaml';

const WF = path.resolve(__dirname, '..', '..', '.github', 'workflows');
type Step = { name?: string; uses?: string; run?: string; if?: string; env?: Record<string, string>; with?: Record<string, unknown> };
type Job = { if?: string; environment?: unknown; permissions?: unknown; steps?: Step[] };
type Workflow = { on?: Record<string, unknown>; permissions?: unknown; concurrency?: unknown; env?: Record<string, string>; jobs?: Record<string, Job> };
const load = (f: string) => parse(readFileSync(path.join(WF, f), 'utf8')) as Workflow;
const wf = () => load('release-app.yml');
const job = (n: string) => wf().jobs?.[n] ?? {};
const at = (n: string, re: RegExp) => (job(n).steps ?? []).findIndex((s) => re.test(s.run ?? ''));
const APPS = ['android', 'web'];

describe('01c AC-20: release-app.yml', () => {
  test('manual only: target staging or prod, app android or web, and the commit; read-only token; one run per target', () => {
    expect(Object.keys(wf().on ?? {})).toEqual(['workflow_dispatch']);
    const { inputs } = wf().on?.workflow_dispatch as { inputs: Record<string, Record<string, unknown>> };
    expect(Object.keys(inputs)).toEqual(['target', 'app', 'commit']);
    expect(inputs.target).toMatchObject({ type: 'choice', required: true, options: ['staging', 'prod'], default: 'staging' });
    expect(inputs.app).toMatchObject({ type: 'choice', required: true, options: APPS });
    expect(inputs.commit).toMatchObject({ type: 'string', required: true });
    expect(wf().permissions).toEqual({ contents: 'read' });
    expect(wf().concurrency).toEqual({ group: 'release-app-${{ inputs.target }}', 'cancel-in-progress': false });
    expect(Object.keys(wf().jobs ?? {})).toEqual(APPS);
  });

  test.each(APPS)('%s: runs only when chosen, in staging or in prod-app, never in prod', (n) => {
    expect(job(n).if).toBe(`inputs.app == '${n}'`);
    expect(job(n).environment).toBe("${{ inputs.target == 'prod' && 'prod-app' || 'staging' }}");
    expect(job(n).permissions).toBeUndefined();
  });

  test.each(APPS)('%s: first proves the commit is on main and checks it out, before anything is installed', (n) => {
    const i = at(n, /merge-base --is-ancestor/);
    expect(i).toBe(1);
    const run = job(n).steps?.[i]?.run ?? '';
    expect(job(n).steps?.[0]?.with).toEqual({ 'fetch-depth': 0 });
    expect(run).toMatch(/refs\/heads\/main/);
    expect(run).toMatch(/\[0-9a-f\]\{40\}/);
    expect(run).toMatch(/git checkout --quiet --detach "\$COMMIT"/);
    expect(at(n, /^npm ci$/)).toBeGreaterThan(i);
  });

  test('inputs reach commands only through env, the only secret is EXPO_TOKEN, and no step hides a failure', () => {
    for (const n of APPS) {
      for (const s of job(n).steps ?? []) {
        expect(s.run ?? '').not.toMatch(/\$\{\{/);
        expect(s.if).toBeUndefined();
        expect(s).not.toHaveProperty('continue-on-error');
      }
      expect([...JSON.stringify(job(n)).matchAll(/secrets\.([A-Z_]+)/g)].map((m) => m[1])).toEqual(['EXPO_TOKEN']);
    }
  });

  test('android: the values of the EAS environment are checked for this target before the build starts', () => {
    const check = at('android', /check-eas-env\.mjs --target "\$TARGET" --expected-ref "\$SUPABASE_REF"/);
    const build = at('android', /\beas build\b/);
    expect(check).toBeGreaterThan(0);
    expect(build).toBeGreaterThan(check);
    const steps = job('android').steps ?? [];
    expect(steps[check].run).toMatch(/eas env:pull "\$EAS_ENVIRONMENT" --path "\$RUNNER_TEMP\/[a-z.]+" --non-interactive/);
    expect(steps[check].env).toMatchObject({ EAS_ENVIRONMENT: "${{ inputs.target == 'prod' && 'production' || 'preview' }}" });
    expect(steps[build].env).toEqual({ PROFILE: "${{ inputs.target == 'prod' && 'production' || 'staging' }}" });
    // Waits for the build: a failed EAS build must turn the run red (A15).
    expect(steps[build].run).toBe('eas build --profile "$PROFILE" --platform android --non-interactive');
  });

  test('web: built with public values of the target only, then handed to the web publish step', () => {
    const steps = job('web').steps ?? [];
    const build = at('web', /^npm run build:web$/);
    const publish = at('web', /publish-web\.mjs/);
    // These two are not checked by the publish step: without them errors go unseen and owners cannot give consent.
    const filled = at('web', /::error::\$name is not set/);
    expect(filled).toBeGreaterThan(0);
    expect(filled).toBeLessThan(build);
    expect(steps[filled].env).toEqual({ SENTRY_DSN: '${{ vars.SENTRY_DSN }}', SUPPORT_CONTACT: '${{ vars.SUPPORT_CONTACT }}' });
    expect(publish).toBe(steps.length - 1);
    expect(build).toBeGreaterThan(0);
    expect(build).toBeLessThan(publish);
    expect(steps[build].env).toEqual({
      EXPO_PUBLIC_SUPABASE_URL: '${{ vars.SUPABASE_URL }}',
      EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY: '${{ vars.SUPABASE_PUBLISHABLE_KEY }}',
      EXPO_PUBLIC_APP_ENV: "${{ inputs.target == 'prod' && 'production' || 'staging' }}",
      EXPO_PUBLIC_SENTRY_DSN: '${{ vars.SENTRY_DSN }}',
      EXPO_PUBLIC_SUPPORT_CONTACT: '${{ vars.SUPPORT_CONTACT }}',
    });
    expect(steps[publish].run).toBe('node scripts/web/publish-web.mjs --target "$TARGET" --expected-ref "$SUPABASE_REF" --dist apps/mobile/dist');
  });
});

describe('01c AC-21: nothing else releases an app', () => {
  test('only release-app.yml builds a staging or production profile, calls the publish step or uses prod-app; nothing submits to a store', () => {
    const other = readdirSync(WF).filter((f) => /\.ya?ml$/.test(f) && f !== 'release-app.yml');
    for (const f of other) {
      const text = JSON.stringify(load(f));
      expect({ f, hit: /publish-web|prod-app|--profile (staging|production)/.test(text) }).toEqual({ f, hit: false });
    }
    for (const f of [...other, 'release-app.yml']) expect(JSON.stringify(load(f))).not.toMatch(/eas submit|auto-submit/);
  });
});
