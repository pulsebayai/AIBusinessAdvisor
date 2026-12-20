# Spec: 01a walking skeleton
Intent: ./intent.md · Status: approved (Raja, 2026-12-20) · Date: 2026-12-20 · Holds: architecture lock + schema lock
Merged by the orchestrator from the architect, designer and tester drafts. UX reference: ../../product/references/ui-reference.md

## User stories & acceptance criteria
### User stories (designer)
- **US-1** As an owner, I sign in with my email and a one-time code, so I need no password.
- **US-2** As an owner, I open the app and see my business name and how fresh my data is, before any advice exists.
- **US-3** As an owner, I can sign out on a shared phone.

| ID | Given | When | Then |
|---|---|---|---|
| UX-AC-1 | I am signed out | I open the app or any deep link (e.g. `/today`) | I see Sign-in. After I sign in, I land on Today |
| UX-AC-2 | Sign-in screen | I submit an invalid email | the field shows E1 and no request is sent |
| UX-AC-3 | Sign-in screen | I submit a valid email (known or unknown) | I see the OTP screen with S2, and the copy never reveals whether the account exists |
| UX-AC-4 | OTP screen | I enter a wrong code | I see E3, the field is cleared and refocused, and I stay on OTP |
| UX-AC-5 | OTP screen | I enter an expired code | I see E4 and "Send a new code" is enabled |
| UX-AC-6 | I just requested a code | I tap "Send a new code" within 60 s | the button is disabled and reads "Send a new code in 0:45" (counting down). At 0 it enables |
| UX-AC-7 | the server returns a rate-limit error | I request or verify | I see E5. No crash, and the input is kept |
| UX-AC-8 | I am offline or the request times out (10 s) | I submit on any screen | I see E2 with "Try again". My input is kept |
| UX-AC-9 | I enter a correct code and have exactly 1 membership | verification succeeds | Today opens in ≤ 2 s on a warm start, showing the business name, sector chip and S6 |
| UX-AC-10 | signed in with 0 memberships | the app loads | I see the No-business screen (S8) with a Sign out button. Today is not reachable |
| UX-AC-11 | signed in with ≥ 2 memberships | the app loads | Today opens on the business whose name sorts first (A→Z, ties by created date). The header names it. No picker in 01a (see Decisions) |
| UX-AC-12 | Today | data has never synced | the freshness line reads S6 with an icon, and the body shows empty state S7. No figures, no ₹, no placeholders that look like numbers |
| UX-AC-13 | Today | the business query fails (network or server) | the header still shows the brand, and the body shows E6 with "Try again". No stale name or figure is shown as fact |
| UX-AC-14 | Today | the RPC denies access (membership removed, RLS returns 0 rows) | I see E7 with Sign out |
| UX-AC-15 | Today | I open ☰ and tap Sign out | the session is cleared and I land on Sign-in with S9. Back/forward does not return to Today |
| UX-AC-16 | my session expired and cannot refresh | I open or resume the app | I land on Sign-in with E8 |

### Acceptance criteria (consolidated, tester) — these are the gate ACs
Copy strings (S1–S9, E1–E8) are exact per spec-ux.md. "Today" = route `/` under `(app)`.

**Auth and routing**
- **AC-1** (FR-1, UX-AC-3) Given Sign-in, when I submit a valid email (fixture or unknown), then the OTP screen shows S2 with that email, the copy is identical for known and unknown emails, and `signInWithOtp` is called once with `shouldCreateUser: true`.
- **AC-2** (UX-AC-2) Given Sign-in, when I submit an invalid email, then E1 shows under the field and no auth request is sent.
- **AC-3** (FR-1, FR-3, UX-AC-9) Given OTP for `owner@nexa.test` (1 membership), when I enter the correct code, then Today shows "Nexa Electronics (sample)", the sector chip "Electronics" and S6. The page's data comes only from `rpc('today_header')`.
- **AC-4** (FR-1, UX-AC-4) Given OTP, when I enter a wrong code, then E3 shows, the field is cleared and focused, and I stay on OTP.
- **AC-5** (FR-1, UX-AC-5) Given OTP, when the server reports the code as expired, then E4 shows and "Send a new code" is enabled. *(see C5)*
- **AC-6** (FR-1, UX-AC-6) Given a code was just sent, then "Send a new code" is disabled and reads "Send a new code in {m:ss}", counting down. At 0:00 it is enabled.
- **AC-7** (UX-AC-7) Given the server returns a rate-limit error on request or verify, then E5 shows, nothing crashes and the input is kept.
- **AC-8** (UX-AC-8) Given offline, or no response within 10 s, when I submit on any screen, then E2 shows with "Try again" and my input is kept.
- **AC-9** (FR-2, UX-AC-1) Given signed out, when I open `/` or a deep link, then I see Sign-in, and after sign-in I land on Today. Given a stored session, when I reload, then Today opens without sign-in.
- **AC-10** (FR-4, UX-AC-10) Given `nomember@nexa.test` is signed in (0 memberships), then S8 shows with the email and "Sign out", and navigating to `/` does not reach Today.
- **AC-11** (FR-4, UX-AC-11) Given `multi@nexa.test` (2 memberships), then Today opens on the business picked by the agreed rule, the header names it, and there is no picker. *(rule depends on C1)*
- **AC-12** (FR-3, UX-AC-12) Given Today with `freshness_status = 'not_synced'`, then the freshness line shows an icon and S6, the body shows S7, and the body has no digits and no "₹".
- **AC-13** (FR-5, UX-AC-13) Given Today, when `today_header` fails (network or 5xx), then the header shows the brand, the body shows E6 with "Try again", no business name from an earlier load is shown, and "Try again" recovers once the call succeeds. *(copy: C2)*
- **AC-14** (UX-AC-14) Given Today was loaded, when membership is removed and the RPC returns 0 rows, then E7 shows with "Sign out". *(see C4)*
- **AC-15** (FR-1, UX-AC-15) Given Today, when I open ☰ and tap "Sign out", then the session is cleared and Sign-in shows S9. Browser back does not return to Today. Sign-out completes even when the network call fails.
- **AC-16** (FR-2, UX-AC-16) Given a stored session whose refresh token is invalid, when I open the app, then I land on Sign-in with E8.

**Database, API and security**
- **AC-17** (FR-6, SM-5) Given a member of business A, when they call `today_header()` or select `app.business`/`app.membership`, then they see only A's rows and 0 rows of B. `today_header(<B id>)` returns 0 rows.
- **AC-18** (FR-6, NFR-Sec) Given `authenticated`, when it inserts, updates or deletes `app.business`/`app.membership`, then the statement is denied. `service_role` succeeds.
- **AC-19** (NFR-Sec, SM-5) Given `anon`, when it executes `metrics.today_header` or selects any `app` table, then permission is denied (0 rows readable).
- **AC-20** (Arch-3, SM-5) Given the local Data API, when a request asks for profile `src_tally`, `cdm`, `app`, `public` or `graphql_public`, then it is rejected. Only `metrics` is accepted. `anon`/`authenticated` hold no USAGE on `src_tally`/`cdm`.
- **AC-21** (FR-3, API) `metrics.today_header(uuid default null)` returns exactly `(business_id uuid, business_name text, sector text, role text, as_of timestamptz, freshness_status text)` with `as_of IS NULL` and `freshness_status = 'not_synced'`. It is `security invoker` with `search_path=''`, and only `authenticated` can execute it. `toTodayHeader` maps a row to `TodayHeader`. `gen:types` shows no drift.
- **AC-22** (NFR-Sec) Every table in `app` has RLS enabled and no INSERT/UPDATE/DELETE policy for `authenticated`. `app.is_member` is security definer with `search_path=''`. `supabase db lint --local --schema app,metrics,cdm,src_tally --level error --fail-on error` exits 0 (A5).
- **AC-23** (NFR-Perf) `today_header()` for the fixture owner runs in < 50 ms locally. *(see C7)*
- **AC-24** (FR-7, NFR-Privacy) The fixture loads 4 users and 2 businesses (incl. `multi@nexa.test`, C1). All emails end in `.test`, and `fixtures/**` has no GSTIN-, PAN- or Indian-mobile-shaped strings.
- **AC-25** (NFR-Sec) Given `apps/mobile/dist` contains `service_role`, `SERVICE_ROLE` or a secret-key-shaped string matching `sb_secret_[A-Za-z0-9_-]{16,}`, when `npm run build` runs, then it exits non-zero and names the file (A6). The bare prefix `sb_secret_` alone (a library literal) does not fail the build. A7: a JWT-shaped string whose decoded payload has `role` = `service_role` (legacy service-role key) also fails; a JWT whose role is `anon` (the public legacy anon key) does not. Output never contains the matched value: each finding prints file, marker type and at most the first 10 characters followed by `…`.
- **AC-26** (CLAUDE.md, intent) Each of lint, typecheck, test, test:db, test:e2e and build exits non-zero when its check fails.
- **AC-27** (NFR-Privacy) During e2e, no email, OTP or token appears in browser console output or test logs.

**CI and governance**
- **AC-28** (FR-8, SM-2) A PR changing only `sdlc/**` or `*.md` (A7: except `.claude/**`, `CLAUDE.md` and `REVIEW.md`, which always count as code) runs `docs-only`, skips static/db/e2e and gets a green `ci-gate` in ≤ 2 min. A code PR runs static, db and e2e (2 shards), and `ci-gate` is red if any of them fails.
- **AC-29** (FR-8, SM-1) PR CI median wall time ≤ 10 min over the last 10 code PRs (measured, not asserted).
- **AC-30** (FR-9, SM-6) The hook exits 2 with a reason for each blocked class 1–6 (protected ref, linked supabase write to a non-dev ref, eas update/build to production/staging, eas submit, git push to main incl. force, MCP write tools on a non-dev project) and **fails closed** when the ref is unknown. A7: class 2 still applies when Supabase CLI global flags precede or follow the subcommand (e.g. `supabase --workdir <dir> db push`, `supabase -o json db push`), the linked ref is read from `--workdir`/`SUPABASE_WORKDIR`/a preceding `cd` when given, and class 6 recognises server names with `_` before "supabase" (`mcp__claude_ai_Supabase__execute_sql`, `mcp__my_supabase__apply_migration`).
- **AC-31** (FR-9, SM-6) The hook exits 0 for the dev equivalents: `supabase db push` to the dev ref, `db reset --local`, `eas update --channel dev`, `git push origin feat/…`, MCP `execute_sql` on the dev ref.
- **AC-32** (FR-9) `.claude/settings.json` sets model `claude-opus-5-5` and wires the hook for `Bash` and `mcp__.*` (A2: every MCP tool; the hook decides which are Supabase). 7 agent files exist, each with `model: claude-opus-5-5`. Verifier has no Edit/Write, and reviewer has only Read/Grep/Glob. `REVIEW.md` and `sdlc/releases/_template.md` exist.

**Accessibility and layout (web build; native → 01b)**
- **AC-33** (A11Y-1, A11Y-7) Tab order is header → content → primary → secondary. Focus is visible, and Enter submits. The open menu traps focus, and Esc closes it and returns focus to ☰.
- **AC-34** (A11Y-2) On screen open, focus moves to the title (A4: Sign-in "Sign in"; OTP "Enter your code"; Today the header title — the business name when loaded, the brand "AI Business Advisor" while loading and on E6/E7; No business the S8 title). Errors sit in a live region (`polite`; `assertive` for E3/E4) and are linked to their field (`aria-describedby`).
- **AC-35** (A11Y-3, NFR-A11y) Names and roles match A11Y-3, incl. "Send a new code, available in 45 seconds" and "Data status: Not yet synced with Tally". The OTP field has `autocomplete="one-time-code"` and accepts a pasted code.
- **AC-36** (A11Y-4, A11Y-5, NFR-A11y) axe on Sign-in, OTP, No business, Today and the E6 state finds 0 serious/critical violations (incl. contrast). Every status has an icon plus words.
- **AC-37** (A11Y-6) Every tappable element is ≥ 44×44 px with ≥ 8 px spacing.
- **AC-38** (A11Y-8) With reduced motion set, loading shows static "Loading" and no spinner.
- **AC-39** (UX all screens) At 360 px width there is no horizontal scroll. At 200 % text the business name and email wrap and are never clipped.

## Functional requirements
- **FR-1 Sign-in (email OTP).** Owner enters email → `signInWithOtp` → enters 6-digit code → `verifyOtp({type:'email'})` → session persisted. Sign-out clears session and returns to sign-in. Wrong/expired code shows an inline error; resend allowed after 60 s.
- **FR-2 Route guard.** On launch the stored session is restored; no session → `/(auth)/sign-in`; session → `/(app)` (Today). Expired refresh token → sign-in.
- **FR-3 Today shell.** Shows business name and "as of" from `metrics.today_header()` only. `as_of` is `null` and `freshness_status = 'not_synced'` in 01a → the UI shows "Not yet synced". No other data source on Today.
- **FR-4 Membership cases.** 0 rows → empty state "No business is linked to this account yet." ≥ 1 rows → first row (ordered by `business.created_at, id`); no business switcher in 01a.
- **FR-5 Error state.** RPC error or offline → "Couldn't load. Try again" with retry; nothing cached is shown as current.
- **FR-6 Tenancy.** A member reads only their own memberships and the businesses they belong to. `authenticated` cannot write `business`/`membership`; writes are by `service_role` (seed, admin scripts) only.
- **FR-7 Fixture.** Synthetic Nexa org: business "Nexa Electronics (sample)" (electronics, distributor, KA), owner `owner@nexa.test`; second business "Other Traders (test)" with `other@nexa.test` for isolation tests; `nomember@nexa.test` with no membership. Tester owns the fixture (`fixtures/nexa/seed.sql`).
- **FR-8 PR CI.** `ci.yml` per "Repo & tooling layout"; docs-only PRs skip suites; one required check `ci-gate`.
- **FR-9 Governance.** `.claude/settings.json`, PreToolUse production gate, 7 agent files, `REVIEW.md`, `sdlc/releases/_template.md`.

## Non-functional requirements
- **Performance:** `metrics.today_header()` p95 < 50 ms on local with fixture data (index on `membership(user_id)`). PR CI median ≤ 10 min, docs-only ≤ 2 min. Cold start to Today is not measured in 01a (01b nightly, Maestro).
- **Security:** RLS enabled on every table in `app`; no INSERT/UPDATE/DELETE policies. Functions are `security invoker`, `set search_path = ''`, EXECUTE revoked from `PUBLIC`/`anon`. Only `metrics` is exposed through the Data API. The app bundle holds only the publishable/anon key; the `build` script fails if `apps/mobile/dist` contains `service_role`, `SERVICE_ROLE`, `sb_secret_[A-Za-z0-9_-]{16,}` (A6) or a JWT whose payload role is `service_role` (A7), and never prints the matched value (A7). No secrets in PR CI (local CLI keys are fixed demo keys [Certain]).
- **Accessibility hooks:** every input and button has `accessibilityLabel`/`accessibilityRole`; OTP field uses `textContentType="oneTimeCode"` and `autoComplete="one-time-code"`; touch targets ≥ 44×44 pt; "Not yet synced" is text, not just colour. e2e runs `@axe-core/playwright` on sign-in and Today: 0 serious/critical violations.
- **Privacy:** email lives only in `auth.users`; no PII columns in `app`. The app and CI logs never print emails, OTPs or tokens (the e2e helper reads the OTP from Mailpit and does not log it). Fixtures use only `.test` emails and synthetic names; no GSTIN/PAN/phone.

### Accessibility ACs (designer)
| ID | Given | When | Then |
|---|---|---|---|
| A11Y-1 | web export, keyboard only | I Tab through each screen | every control is reachable in visual order (header → content → primary → secondary), focus is visible (2px blue ring), and Enter submits forms |
| A11Y-2 | a screen opens or an error appears | a screen reader is on | focus moves to the screen title. Errors are announced (live region `polite`; `assertive` for E3/E4) and linked to the field |
| A11Y-3 | any control | read by TalkBack/VoiceOver | it has a role + name: "Email", "6-digit code", "Send code", "Verify", "Send a new code, available in 45 seconds", "Menu", "Sign out". The freshness line reads "Data status: Not yet synced with Tally" |
| A11Y-4 | any text | measured | contrast ≥ 4.5:1 (body) and ≥ 3:1 (input borders, focus ring), using ui-reference tokens |
| A11Y-5 | any status (error, freshness, sector) | shown | it carries an icon + words, never colour alone |
| A11Y-6 | any tappable element | measured | target ≥ 44×44pt, with ≥ 8pt between targets |
| A11Y-7 | Android switch access / iOS Full Keyboard Access | I step through | the order matches A11Y-1, and no focus traps except the open menu (Esc/back closes it and returns focus to ☰) |
| A11Y-8 | OS reduce-motion on | loading | the spinner is replaced with static text "Loading" |

## Data model changes
Forward-only migrations in `supabase/migrations/`. Rollback SQL sits in `supabase/rollbacks/<same-name>.down.sql`, is never auto-applied and is tested once by hand (apply down, then up). `[db] major_version = 17` (hosted projects in this org run PG 17 [Certain, checked via MCP]).

**Decision — tenancy in schema `app`, not `public`.** `public` is exposed by default and gets Supabase's default grants to `anon`/`authenticated` [Likely]. A dedicated, unexposed `app` schema means a new table cannot leak by accident, and it keeps tenancy apart from source-mapped `cdm` and computed `metrics`. The app reaches it only through `metrics` RPCs (security invoker, so RLS still applies).

**Decision — create `cdm`, `metrics`, `src_tally` now, empty and locked.** This lets pgTAP prove now that `src_tally` is unreachable, and later features add tables, not schemas. **Decision — defer `replica_writer`, `cdm_mapper`, `metrics_job`** to 02/03/04, which first need them (roles are cluster-wide; unused roles are dead weight). `app_reader` = Supabase's built-in `authenticated` role.

**M1 `20261220000100_schemas.sql`**
```sql
create schema app; create schema metrics; create schema cdm; create schema src_tally;
revoke all on schema app, metrics, cdm, src_tally from public;
grant usage on schema app, metrics to authenticated, service_role;
grant usage on schema cdm, src_tally to service_role;
-- A1 (amended 2026-12-20): per-schema `alter default privileges in schema … revoke` is a no-op
-- (per-schema defaults can only add to the global ones), so the revoke is global for role postgres.
alter default privileges for role postgres revoke execute on functions from public;
```
Down: `alter default privileges for role postgres grant execute on functions to public; drop schema src_tally, cdm, metrics, app cascade;`

*Scope of the A1 statement.* It changes only functions (and procedures) created **after** it by role `postgres` (all our migrations), in any schema; nothing existing changes. Functions owned by `supabase_admin`, `supabase_auth_admin`, `supabase_storage_admin` (auth, storage, realtime, Supabase extensions) keep their own defaults. In `public`, Supabase's per-schema defaults for `postgres` still grant EXECUTE to `anon`, `authenticated`, `service_role`, so only the pseudo-role PUBLIC (and any role not named there, e.g. later `metrics_job`) needs an explicit grant — which is the intended least-privilege behaviour. A later `create extension` run by `postgres` gets functions without PUBLIC EXECUTE; the feature adding it grants what it needs. **Rule for every migration (01a and later):** keep the explicit `revoke execute … from public, anon` + `grant execute … to <roles>` right after each `create function` (as M2/M3 already do), so a function's privileges never depend on the default alone. Trigger functions (e.g. `app.set_updated_at`) need no EXECUTE grant: EXECUTE is checked at `create trigger` by the owner, not when the trigger fires.

**M2 `20261220000200_tenancy.sql`**
```sql
create type app.sector as enum ('electronics','liquor','edible_oil');
create type app.business_type as enum ('distributor','retailer','distributor_retailer');
create type app.member_role as enum ('owner','accountant','sales_staff');
create table app.business (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 120),
  sector app.sector not null,
  business_type app.business_type not null,
  state_code text not null check (state_code ~ '^[A-Z]{2}$'),  -- ISO 3166-2:IN suffix, e.g. KA
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create table app.membership (
  business_id uuid not null references app.business(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role app.member_role not null,
  created_at timestamptz not null default now(),
  primary key (business_id, user_id));
create index membership_user_id_idx on app.membership(user_id);
create function app.set_updated_at() returns trigger language plpgsql set search_path = ''
  as $$ begin new.updated_at := now(); return new; end $$;
create trigger business_set_updated_at before update on app.business
  for each row execute function app.set_updated_at();
alter table app.business enable row level security;
alter table app.membership enable row level security;
-- helper for all later RLS (cdm/metrics): definer avoids per-row policy recursion
create function app.is_member(p_business_id uuid, p_roles app.member_role[] default null)
  returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app.membership m
    where m.business_id = p_business_id and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles))) $$;
revoke execute on function app.is_member(uuid, app.member_role[]) from public, anon;
grant execute on function app.is_member(uuid, app.member_role[]) to authenticated, service_role;
create policy membership_select_own on app.membership for select to authenticated
  using (user_id = (select auth.uid()));
create policy business_select_member on app.business for select to authenticated
  using (app.is_member(id));
grant select on app.business, app.membership to authenticated;
grant all on app.business, app.membership to service_role;
```
Down: `drop table app.membership, app.business; drop function app.is_member, app.set_updated_at; drop type app.member_role, app.business_type, app.sector;`

**M3 `20261220000300_today_header.sql`**
```sql
create function metrics.today_header(p_business_id uuid default null)
returns table (business_id uuid, business_name text, sector text, role text,
               as_of timestamptz, freshness_status text)
language sql stable security invoker set search_path = '' as $$
  select b.id, b.name, b.sector::text, m.role::text, null::timestamptz, 'not_synced'::text
  from app.business b
  join app.membership m on m.business_id = b.id and m.user_id = (select auth.uid())
  where p_business_id is null or b.id = p_business_id
  order by b.created_at, b.id $$;
revoke execute on function metrics.today_header(uuid) from public, anon;
grant execute on function metrics.today_header(uuid) to authenticated;
```
`freshness_status` domain for later features: `not_synced | fresh | stale | being_checked`; 01a only returns `not_synced`. Down: `drop function metrics.today_header(uuid);`

**`supabase/config.jsonc` (A3, amended 2026-12-20; non-default keys only)** — Supabase CLI 3.7.0 `supabase init` writes `config.jsonc`; the builder runs `supabase init` with the pinned CLI and edits these keys in the generated file (keeping its comments). No `config.toml` (3.7.0 still reads TOML and offers `supabase config convert`, but `init --force` deletes it, and one file avoids drift). Check with `supabase config validate` (must report `valid: true`).
```jsonc
{
  "api": {
    "schemas": ["metrics"],              // never src_*; cdm added only for approved views (03/04)
    "extra_search_path": ["extensions"]
  },
  "db": {
    "major_version": 17,
    "seed": { "enabled": true, "sql_paths": ["../fixtures/nexa/seed.sql"] }   // relative to supabase/
  },
  "auth": {
    "site_url": "http://127.0.0.1:8081",
    "enable_signup": true,
    // C6: local/CI only — raised so e2e sign-ins are not throttled. Hosted limits are set in
    // the dashboard (01b) and are NOT taken from this file. E5 is unit-tested with a mocked 429.
    "rate_limit": { "email_sent": 1000 },
    "email": {
      "enable_signup": true,
      "enable_confirmations": false,
      "otp_length": 6,
      "otp_expiry": 600,
      "max_frequency": "60s",
      "template": {
        "magic_link": {
          "subject": "Your AI Business Advisor sign-in code",
          "content_path": "./supabase/templates/otp.html"   // relative to the project root; must contain {{ .Token }}
        }
      }
    }
  },
  "local_smtp": { "enabled": true, "port": 54324 }   // Mailpit web UI/API
}
```
[Certain] Verified 2026-12-20 with CLI 3.7.0 in a throwaway `supabase init` + `supabase config validate`: these keys are accepted; `content_path` resolves from the project root (`./templates/otp.html` is rejected); `api.schemas`, `db.seed.sql_paths`, `local_smtp` keep their names. [Likely] `auth.email.enable_signup` exists as in the TOML reference; the builder drops it if `validate` flags it (`auth.enable_signup` is the one that matters). GraphQL stays unexposed (`graphql_public` not in `schemas`).

## Existing code affected
None (new product).

## Backward compatibility & data migration
None (new product).

## API / interfaces
- **Client** (`apps/mobile/src/lib/supabase.ts`): `createClient<Database, 'metrics'>(EXPO_PUBLIC_SUPABASE_URL, EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY, { db: { schema: 'metrics' }, auth: { storage: AsyncStorage (native) | default localStorage (web), autoRefreshToken: true, persistSession: true, detectSessionInUrl: false } })`. Plus the `AppState` listener calling `startAutoRefresh`/`stopAutoRefresh` (Supabase Expo pattern [Likely]).
- **Calls (complete list for 01a):** `auth.signInWithOtp({ email, options: { shouldCreateUser: true } })`, `auth.verifyOtp({ email, token, type: 'email' })`, `auth.getSession()`, `auth.onAuthStateChange`, `auth.signOut()`, `rpc('today_header')` (no args in 01a).
- **`packages/shared` (`@aiba/shared`)**: `src/database.types.ts`, generated by `npm run gen:types` = `supabase gen types typescript --local --schema metrics > packages/shared/src/database.types.ts` and committed. CI fails on drift. `src/today.ts`: `type FreshnessStatus = 'not_synced'|'fresh'|'stale'|'being_checked'`, `type TodayHeader = { businessId: string; businessName: string; sector: string; role: 'owner'|'accountant'|'sales_staff'; asOf: string|null; freshnessStatus: FreshnessStatus }`, and `toTodayHeader(row)` mapper.
- **Env vars (names only):** `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` (local: from `supabase status -o env`, `PUBLISHABLE_KEY` or `ANON_KEY` [Likely]), `E2E_MAILPIT_URL` (default `http://127.0.0.1:54324`), `E2E_BASE_URL` (default `http://127.0.0.1:8081`). 01b adds `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD`, `EXPO_TOKEN` as GitHub secrets, not used in PR CI.

## Repo & tooling layout
- **Monorepo: npm workspaces** (`apps/*`, `packages/*`). Matches the `npm run` commands in CLAUDE.md, needs no extra tool, and Expo supports it without hoisting config [Likely]. No Turborepo. Node **24 LTS** (`.nvmrc`, `engines.node ">=24.3"`); Expo SDK 58 needs ≥ 22.13 / ≥ 24.3 [Certain, SDK 58 changelog].
- **Expo SDK 58** (stable since 2026-10-15, RN 0.88; SDK 59 is beta [Certain]). `app.json`: `web.output = "single"`. SDK 58 defaults Expo Router to `"server"` [Certain], and a static SPA is what Playwright serves. Routes: `app/_layout.tsx`, `app/(auth)/sign-in.tsx`, `app/(app)/_layout.tsx` (guard), `app/(app)/index.tsx` (Today).
- **Layout:** `apps/mobile/`, `packages/shared/`, `supabase/{config.jsonc,migrations/,rollbacks/,templates/otp.html,tests/}`, `fixtures/nexa/`, `e2e/`, `tests/hooks/`, `scripts/`, `.claude/`, `.github/workflows/ci.yml`, `REVIEW.md`, `sdlc/releases/_template.md`, `eslint.config.js` (flat, `eslint-config-expo/flat`), root `jest.config.js` (projects: `apps/mobile` preset `jest-expo`, `packages/shared` preset `ts-jest`, `tests/hooks` node), `playwright.config.ts`. `supabase` CLI is a pinned exact devDependency; `supabase/setup-cli` in CI uses the same version.
- **Root scripts** (each exits non-zero on failure):
  | script | runs |
  |---|---|
  | `lint` | `eslint .` |
  | `typecheck` | `npm run typecheck --workspaces --if-present` (each `tsc --noEmit`) |
  | `test` | `jest --ci` (JUnit via `jest-junit` → `reports/junit/jest.xml`) |
  | `test:db` | `supabase db reset --local && supabase db lint --local --schema app,metrics,cdm,src_tally --level error --fail-on error && supabase test db` (needs `supabase start`; DB rebuilt from migrations + seed). A5: `--fail-on error` is required (CLI 3.7.0 defaults `--fail-on none`, which always exits 0); `--schema` scopes lint to our schemas (unscoped, a Supabase-managed `extensions` function errors on a stock stack). **Rule:** any feature that adds objects to a schema not in this list (e.g. `public`, `src_<source>`) adds that schema to `--schema` in the same PR |
  | `test:e2e` | `playwright test` (JUnit + HTML → `reports/`; `webServer` = `npm run build:web && npx serve -s apps/mobile/dist -l 8081`; needs `supabase start` + `EXPO_PUBLIC_*`) |
  | `build` | `npm run build --workspaces --if-present` (shared: `tsc -p tsconfig.build.json`; mobile: `expo export -p web -p android --output-dir dist`, then `scripts/check-bundle-secrets.mjs`, pattern `service_role\|SERVICE_ROLE\|sb_secret_[A-Za-z0-9_-]{16,}`, A6, plus the service-role JWT check and redacted output, A7 — see "Bundle secrets check (A7)" below) |
  | `build:web` | `npm run build:web -w apps/mobile` (`expo export -p web --output-dir dist`) |
  | `gen:types` | as above |
- **`ci.yml`** (on `pull_request` to main + `workflow_dispatch`; `concurrency: ci-${{ github.ref }}`, cancel-in-progress; every job `timeout-minutes: 15`; `permissions: contents: read`):
  1. `changes`: two `dorny/paths-filter@v3` steps (both `token: ''`, checkout `fetch-depth: 0`). Step `filter`: `predicate-quantifier: every`, filter `code: ['**', '!sdlc/**', '!**/*.md']`. Step `governance` (A7; default quantifier `some`): filter `governance: ['.claude/**', 'CLAUDE.md', 'REVIEW.md']`. Job output `code: ${{ steps.filter.outputs.code == 'true' || steps.governance.outputs.governance == 'true' }}` (renders `true`/`false`). A7 reason: `.claude/agents/*.md`, `CLAUDE.md` and `REVIEW.md` steer the agents and are asserted by `tests/governance/config.test.ts`; a `*.md` exclusion must not let them skip the suite. A single `every` filter cannot re-include paths, hence the second step.
  2. `docs-only` (if `code != 'true'`): prints `git diff --name-only origin/main...HEAD`, exit 0.
  3. `static` (if code): setup-node 24 + npm cache, `npm ci`, lint, typecheck, test, build; uploads `reports/junit`.
  4. `db` (if code): `npm ci`, `supabase/setup-cli@v1`, `supabase start -x studio,imgproxy,realtime,storage-api,edge-runtime,logflare,vector,supavisor`, `npm run test:db`, `npm run gen:types && git diff --exit-code packages/shared/src/database.types.ts`; uploads pgTAP output as JUnit. A7: `supabase test db` prints pg_prove's summary, not TAP, so the `pgTAP → JUnit` step (`if: always()`) re-runs each `supabase/tests/*_test.sql` through `psql` and pipes it to `tap-junit@6.0.0`. That step sets **`shell: bash`** (runs `bash --noprofile --norc -eo pipefail`, so a failing `psql` is not masked by the pipe), every `psql` call carries **`-v ON_ERROR_STOP=1`**, and the loop does not stop at the first failure: `rc=0; for f in …; do PGOPTIONS=… psql "$DB_URL" -X -q -At -v ON_ERROR_STOP=1 -f "$f" 2>&1 | npx --yes tap-junit@6.0.0 … || rc=1; done; psql … -v ON_ERROR_STOP=1 -c 'drop extension if exists pgtap'; exit "$rc"`. A red here means the JUnit evidence is incomplete (an uncaught SQL error or a converter failure); `npm run test:db` stays the pass/fail source for the tests themselves.
  5. `e2e` (if code; matrix `shard: [1/2, 2/2]`): `supabase start -x studio,imgproxy,realtime,storage-api,edge-runtime,logflare,vector,supavisor,postgres-meta`, export keys from `supabase status -o env`, `npx playwright install --with-deps chromium`, `npm run test:e2e -- --shard=${{ matrix.shard }}`; uploads `reports/`.
  6. `ci-gate` (`if: always()`, needs all): fails unless `code != 'true'` or static, db and e2e all succeeded. **Only required check in branch protection.**
  Artifacts `retention-days: 90` (public repo max); release evidence is copied into the repo (01b).
- **Bundle secrets check (A7)** — `scripts/check-bundle-secrets.mjs <dir>`, every file read as `latin1` (unchanged):
  - Marker types, checked in each file: `literal` = `/service_role|SERVICE_ROLE/`; `sb_secret` = `/sb_secret_[A-Za-z0-9_-]{16,}/` (A6); `service_role_jwt` = each match of `/eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g` whose payload (2nd dot-separated segment) decodes with `Buffer.from(seg, 'base64url').toString('utf8')` to JSON that parses to an object with `role === 'service_role'`. A payload that does not decode/parse, or has any other role (`anon`, `authenticated`), is not a finding — the public anon JWT is expected in the bundle. The decision uses the parsed `role` field only, not a text search of the payload.
  - Output (stderr), one line per (file, marker type), first match of that type only: `check-bundle-secrets: <relative file>: <type> marker "<first min(10, length) chars>…"`, e.g. `… service_role_jwt marker "eyJhbGciOi…"`, `… sb_secret marker "sb_secret_…"`, `… literal marker "service_ro…"`. Then the existing summary line. The matched value is **never** printed beyond those 10 characters — not on stdout, not in an error message, not in a thrown exception (wrap decode/parse in try/catch and drop the error text). Exit codes unchanged (0 clean, 1 finding or bad dir).
  - Tester cases (AC-25, `tests/scripts/check-bundle-secrets.test.ts`): JWTs are **built at test run time** (`base64url(JSON.stringify(header)) + '.' + base64url(JSON.stringify(payload)) + '.' + 'c2lnbmF0dXJl'`), never committed as literals (public repo; push protection). Payload `{"iss":"supabase-demo","role":"service_role","exp":…}` → exit 1, stderr has the file name, `service_role_jwt`, `eyJ` + 7 chars + `…`, and does **not** contain the token, its payload segment or the string `service_role` outside the type label; payload `role: "anon"` → exit 0; a JWT-shaped string whose payload does not decode to JSON (e.g. `eyJabc.eyJabc.def`) → exit 0; a 31-char `sb_secret_…` key → exit 1 and stderr does not contain the key's characters after the prefix; the `literal` case prints `service_ro…` only.
- **`.claude/settings.json`**
  ```json
  { "model": "claude-opus-5-5",
    "hooks": { "PreToolUse": [
      { "matcher": "Bash", "hooks": [{ "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/production-gate.sh" }] },
      { "matcher": "mcp__.*", "hooks": [{ "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/production-gate.sh" }] } ] },
    "permissions": { "deny": ["Bash(eas submit:*)", "Bash(git push origin main:*)"] } }
  ```
- **`production-gate.sh`**: a 2-line wrapper → `exec node "$(dirname "$0")/production-gate.mjs"` (no jq dependency). It reads hook JSON on stdin and blocks with **exit 2** plus a reason on stderr [Certain: exit 2 blocks PreToolUse]. Refs come from `.claude/hooks/refs.json` `{ "dev": ["yyzwkuhxkuodzpatpkfc"] }`; any other ref is blocked (fail closed), so the Tally sync ref never needs to be written in this public repo; staging/prod refs are added there when created. Blocked:
  1. Any command containing a `protected` ref (Tally sync DB, staging, prod), including in `psql`/`postgres://` URLs.
  2. `supabase (db push|db reset --linked|migration (up|repair)|functions deploy|secrets set|config push|link)` unless `--local`, or the target ref (`--project-ref` or `supabase/.temp/project-ref`) is in `dev`. **Fails closed** if the ref is unknown.
     **A7 — CLI global flags and working directory** (CLI 3.7.0 `supabase --help`, GLOBAL FLAGS; cobra-style flags may sit anywhere in argv):
     - Before reading the subcommand, remove every global flag wherever it appears. Value flags (remove the flag and the next word, or the single `--flag=value` word): `--workdir`, `--profile`, `--network-id`, `--output`, `-o` (also the attached form `-o<value>`), `--output-format`, `--log-level`, `--dns-resolver`, `--agent`, `--completions`. Boolean flags (remove the word): `--debug`, `--experimental`, `--yes`, `--wizard`, `--help`, `-h`, `--version`, `-v`. Keep the `--workdir` value (last one wins).
     - On the remaining args `rest`: the subcommand words are read from the front. If `rest[0]` is a flag and any non-flag word follows anywhere in `rest`, **block** (class 2, "unrecognised flag before the subcommand; failing closed"). If `rest[0]` ∈ {`db`, `migration`, `migrations`, `functions`, `secrets`, `config`} and `rest[1]` is a flag while any non-flag word follows, **block** the same way. Otherwise `(a, b)` = `rest[0], rest[1]` and the write kinds are as listed above (`migrations` is the CLI alias of `migration`). `flagValue`/`hasFlag` for `--local`, `--linked`, `--db-url`, `--project-ref` read `rest`.
     - Working directory for `linkedRef`, first match wins: the kept `--workdir` value; else an inline `SUPABASE_WORKDIR=<dir>` assignment on the same command (the env-stripping in `normalize` must hand it back); else the directory of the last `cd <dir>`/`pushd <dir>` segment earlier in the same Bash command; else `process.env.SUPABASE_WORKDIR`; else `projectDir`. A relative dir resolves against `payload.cwd ?? projectDir`; a leading `~` expands to `os.homedir()`; a dir containing `$`, `` ` `` or a glob character (`*?[`) cannot be resolved statically → **block** (fail closed). Mirror the CLI's lookup: a `--workdir` or `SUPABASE_WORKDIR` dir is used exactly as given (CLI 3.7.0: no upward search); a `cd`/`pushd` dir or `projectDir` is searched upward to the first ancestor that has a `supabase/` folder. `linkedRef(dir)` then reads `<dir>/supabase/.temp/project-ref`; missing → unknown → block (unchanged).
     - Tester cases (AC-30, linked ref file in a temp dir): `supabase --workdir <tmp-nondev> db push` → 2; `supabase --workdir=<tmp-dev> db push` → 0; `supabase -o json db push` with a non-dev link → 2; `supabase --profile x --network-id y db push` non-dev → 2; `supabase --debug db push --linked` non-dev → 2; `supabase --unknown-flag val db push` → 2; `SUPABASE_WORKDIR=<tmp-nondev> supabase db push` → 2; `cd <tmp-nondev> && supabase db push` → 2; `supabase --workdir "$X" db push` → 2; AC-31 guards: `supabase -o env status` → 0, `supabase --workdir <tmp-nondev> db reset --local` → 0, `supabase --help` → 0.
  3. `eas update` with `--channel|--branch` `production` or `staging`; `eas build --profile production`.
  4. `eas submit` (any).
  5. `git push` whose refspec targets `main` (`main`, `HEAD:main`, `:main`, `refs/heads/main`) or a bare `git push` while `git branch --show-current` = `main`; any `--force`/`-f` to main.
  6. MCP (A2, amended 2026-12-20): any Supabase MCP server, whatever its name or case — `mcp__Supabase__*`, `mcp__supabase__*`, `mcp__Supabase_ee297c89__*`, `mcp__SUPABASE_<suffix>__*`. The hook parses the tool name with
     `SUPABASE_TOOL = /^mcp__((?:[A-Za-z0-9-]|_(?!_))*supabase(?:[A-Za-z0-9-]|_(?!_))*)__(.+)$/i` (A7; group 1 = server, group 2 = tool). The server part is any run of letters, digits, `-` and **single** `_` that contains "supabase" anywhere, so it can never cross the first `__` (Claude Code names tools `mcp__<server>__<tool>` and turns spaces/dots in server names into `_`, e.g. "claude.ai Supabase" → `claude_ai_Supabase`). The tool part is everything after, any characters, so an odd tool name (e.g. with `-`) is still recognised and, failing `SUPABASE_READ`, treated as a write. A name that does not match is not Supabase → exit 0. Superseded A2 regex: `[A-Za-z0-9-]*` before "supabase" excluded `_`, so `mcp__claude_ai_Supabase__execute_sql` was not recognised (fail open). Tester cases (A7): `mcp__claude_ai_Supabase__execute_sql` and `mcp__my_supabase__apply_migration` on a non-dev `project_id` → 2 and on dev → 0; `mcp__claude_ai_Supabase__list_tables` any ref → 0; `mcp__supabase__deploy-fn` non-dev → 2; `mcp__Gmail__supabase_query` → 0 (server is Gmail); `mcp__claude_ai_Gmail__send_message` → 0. For a match, the tool is a **read** only if it matches
     `SUPABASE_READ = /^(list_[a-z0-9_]+|get_[a-z0-9_]+|search_docs|generate_typescript_types|query_logs|submit_feedback|delete_feedback)$/i`;
     **every other tool is a write** (fail closed for tools added later). Known writes today: `apply_migration`, `execute_sql`, `run_notebook` (can run non-read SQL), `create_notebook`, `delete_notebook`, `deploy_edge_function`, `create_edge_function_secret`, `create_branch`, `merge_branch`, `reset_branch`, `rebase_branch`, `delete_branch`, `pause_project`, `restore_project`, `create_project`. A write is allowed only when `tool_input.project_id` is a string in `dev`; missing/empty/non-string `project_id` → blocked (so branch tools that take only `branch_id`, and org-level `create_project`, are always blocked from dev sessions — intended). The connected Supabase accounts also hold unrelated prod projects [Certain, checked].
  Allowed dev equivalents: `supabase db push` linked to the dev ref, `supabase db reset --local`, `eas update --channel dev`, `git push origin feat/...`, MCP `execute_sql` on the dev ref. Tester covers all of these in `tests/hooks/production-gate.test.ts` (spawns the hook with JSON fixtures).
- **`.claude/agents/`**: `sdlc-planner.md`, `sdlc-architect.md`, `sdlc-designer.md`, `sdlc-tester.md`, `sdlc-builder.md`, `sdlc-verifier.md`, `sdlc-reviewer.md`, each `model: claude-opus-5-5`. Verifier: tools `Read, Grep, Glob, Bash` (runs the 6 commands; no Edit/Write). Reviewer: `Read, Grep, Glob`. Builder's and tester's prompts carry the test-path boundary from architecture.md.

## UX flows & screens
Flow: Launch → (session?) → no: **Sign-in** → **OTP** → membership count: 0 → **No business** · ≥1 → **Today**. Today → ☰ → Sign out → Sign-in. Loading = a full-screen brand mark + spinner, labelled "Loading", shown at most once per launch. No tab bar in R1.

**Sign-in (email).** Purpose: start OTP. Entry: launch signed out, sign-out, expired session. Layout: brand mark, title "Sign in", body S1, `TextField` "Email" (keyboard email, autocomplete `email`, autocapitalize off), primary button "Send code". States: empty (button enabled; validation on submit), loading ("Sending…", disabled), error E1/E2/E5 inline under the field, success → OTP.

**OTP entry.** Purpose: verify the code. Layout: back ("Change email"), title "Enter your code", S2 with the email shown, **one** `TextField` "6-digit code" (numeric, `autocomplete="one-time-code"`, maxLength 6, accepts paste; not 6 separate boxes), primary "Verify", ghost "Send a new code" + countdown. Auto-submits at 6 digits. States: loading ("Checking…"), error E3/E4/E5/E2, success → route by membership.

**No business.** Purpose: an honest dead end, not a blank screen. Layout: `EmptyState` with S8, signed-in email shown, ghost "Sign out". There is no self-serve create in 01a (businesses come from the fixture/admin).

**Business picker: not in 01a (recommend).** No business data is shown yet, so picking matters only for the name. Every fixture owner has one business. Build it with the R2 accountant invite, where multi-business users first appear. Until then, use the deterministic rule in UX-AC-11.

**Focus target (A4).** Each screen passes its title element to `ScreenContainer titleRef`, which focuses it once on mount. Sign-in: "Sign in". OTP: "Enter your code". Today: the `AppHeader` title `Text` — it shows the business name when `ready` and the brand "AI Business Advisor" while loading and on E6/E7; it is one element across those states, so focus is not moved again on load/retry (E6/E7 are announced by their live region). No business: the `EmptyState` title (S8). The title is programmatically focusable but not in the Tab order (web `tabIndex={-1}`), so AC-33 tab order is unchanged.

**Today shell.** Layout: `AppHeader` with the brand mark, business name (wraps, never truncated), ☰ (44pt) · `Chip` sector · `FreshnessLine` state `never` (S6). Body: `EmptyState` S7. States: loading (header skeleton blocks + "Loading your business", no fake text), success, error E6, no-permission E7. The sector chip shows the business's sector label, or "Sector not set" (neutral chip) if the field is empty.

**Sign-out.** ☰ opens `AppMenu` with one item: "Sign out" with helper "You'll need a new code to sign in again". No confirmation dialog: the action is low-cost and reversible. Loading: the item is disabled while it runs. If the network fails, the local session is still cleared (sign-out never blocks).

**All screens.** Width 360dp: single column, 16 padding, no horizontal scroll, buttons full width. Font scale 200%: everything reflows and wraps. The header scrolls with the content (not sticky) so it never covers more than a third of the screen. No clipped or truncated text except the email, which wraps. Safe areas respected; the keyboard never hides the active field or the primary button (scroll into view).

### Copy (exact strings)
- S1 "Enter your email. We'll send you a 6-digit code to sign in."
- S2 "We sent a 6-digit code to {email}. It can take a minute to arrive. Check your spam folder too."
- S6 "Not yet synced with Tally"
- S7 title "Your advice will appear here" · body "Once your Tally data is connected and checked, you'll see your business health and the 1–2 things to do today."
- S8 title "No business linked yet" · body "{email} isn't linked to a business. Ask the person who set up AI Business Advisor to add you, or sign in with a different email."
- S9 "You've signed out."
- E1 "Enter a valid email, like name@business.com."
- E2 "Can't connect. Check your internet and try again."
- E3 "That code didn't work. Check it and try again."
- E4 "This code has expired. Send a new code."
- E5 "Too many tries. Please wait a few minutes and try again."
- E6 "We couldn't load your business. Try again."
- E7 "You don't have access to this business any more. Sign out and sign in with another email."
- E8 "You were signed out for your security. Sign in again."
- Buttons: "Send code", "Sending…", "Verify", "Checking…", "Send a new code", "Send a new code in {m:ss}", "Change email", "Try again", "Sign out". Loading: "Loading", "Loading your business".

### Designer notes for architect
1. No business picker in 01a; deterministic first-by-name (UX-AC-11).
2. Generic OTP confirmation for unknown emails (no account enumeration). The architect decides `shouldCreateUser`. If it is false, the generic copy still holds.
3. The sector chip needs a `business.sector` (or similar) field in 01a, or it always shows "Sector not set" until 05 (sector_profile).
4. 60-s resend and 6-digit length assume Supabase defaults. Keep auth config and copy in step.

## Test strategy
| AC | Level | Test file | Regression | Prod smoke-safe |
|---|---|---|---|---|
| 1, 2, 4–8 | unit (Jest+RNTL, mocked client, fake timers) | `apps/mobile/src/features/auth/SignInScreen.test.tsx`, `OtpScreen.test.tsx` | yes | n/a |
| 1, 3, 4, 9, 10, 11, 15 | e2e (Playwright, real local auth + Mailpit) | `e2e/auth.spec.ts`, `e2e/today.spec.ts` | yes | no (signs in) |
| 9, 16 | unit + e2e (corrupt stored refresh token) | `apps/mobile/src/navigation/AuthGate.test.tsx`, `e2e/session.spec.ts` | yes | no |
| 12, 13, 14 | unit + e2e (`page.route` → 500 / empty) | `apps/mobile/src/features/today/TodayScreen.test.tsx`, `e2e/today.spec.ts` | yes | no |
| 17–19, 21, 22, 24 | DB pgTAP | `supabase/tests/00_fixture_test.sql`, `01_schemas_test.sql`, `02_rls_isolation_test.sql`, `03_today_header_test.sql` | yes | no (needs seed) |
| 20 | e2e API (anon key, HTTP `Accept-Profile`) + pgTAP privs | `e2e/api/exposure.spec.ts`, `01_schemas_test.sql` | yes | **yes** (anon, read-only) |
| 19 (anon RPC denied) | e2e API | `e2e/api/exposure.spec.ts` | yes | **yes** |
| 21 (mapper) | unit | `packages/shared/src/today.test.ts` | yes | n/a |
| 23 | pgTAP `performs_ok` (mean of 20) | `supabase/tests/04_perf_test.sql` | yes | no |
| 24 (PII scan) | script test | `tests/fixtures/pii-scan.test.ts` | yes | n/a |
| 25 | script test (temp dist dir) | `tests/scripts/check-bundle-secrets.test.ts` | yes | n/a |
| 26 | CI proof: canary PR with one deliberate failure per script, then reverted | run links in plan.md | — | — |
| 27 | e2e (collects console, asserts no fixture email or 6-digit code) | `e2e/auth.spec.ts` | yes | n/a |
| 28, 29 | CI proof (docs-only PR + code PR; timing from `gh run list`) | run links in plan.md | — | — |
| 30, 31 | script test (spawns hook with JSON stdin) | `tests/hooks/production-gate.test.ts` + `fixtures/hooks/*.json` | yes | n/a |
| 32 | script test (parses front matter/JSON) | `tests/governance/config.test.ts` | yes | n/a |
| 33–39 | e2e + `@axe-core/playwright`, `emulateMedia({reducedMotion})`, viewport 360, bounding boxes | `e2e/a11y.spec.ts` | yes | Sign-in page only: **yes** |
| — app opens | e2e smoke (Sign-in renders) | `e2e/smoke/app-opens.spec.ts` | yes | **yes** |

**Fixtures.** `fixtures/nexa/seed.sql` (tester-owned, loaded by `db reset`/`supabase start`): "Nexa Electronics (sample)" (electronics, distributor, KA) with `owner@nexa.test`; "Other Traders (test)" with `other@nexa.test`; `nomember@nexa.test`; `multi@nexa.test`, a member of both businesses. Names and `created_at` are set so that name order ≠ created order, which pins the C1 rule. UUIDs are fixed and readable. All names are synthetic, with no GSTIN/PAN/phone. pgTAP files each run in `begin … rollback`, using `set local role` plus `request.jwt.claims` to impersonate users. **OTP in e2e:** `e2e/helpers/mailpit.ts` records the time, triggers "Send code", then `expect.poll`s Mailpit `GET /api/v1/search?query=to:"<email>"` for a message newer than that time, fetches `/api/v1/message/{ID}`, extracts `\b\d{6}\b` and never logs it. **Rate limits:** OTP is limited to 1 request per email per 60 s, and local email sends per hour are capped. So the main flows sign in each fixture user once in a Playwright `setup` project and reuse `storageState`. Tests that must request codes repeatedly use per-run users `e2e-<runId>-<n>@nexa.test`, created with the local service key by `e2e/helpers/users.ts` (refuses any URL that is not 127.0.0.1). **Reset:** `globalSetup` deletes all Mailpit messages. PR CI gets a fresh DB per job. Locally, `npm run test:db` resets, and e2e users are unique per run.

**Seen failing first.** Tests are committed before code, and the red run's output is recorded in plan.md with the *expected* failure reason. pgTAP: `has_function`/`has_table` fail. Jest: the module or screen is missing, or an assertion fails. Playwright: the route or text is not found. Hook: the builder first lands a stub that exits 0, so block cases fail on the assertion, not on ENOENT. A red caused by a syntax or config error does not count. CI proofs start with a red `ci-gate` on a canary PR.

**Flake controls.** No `sleep`/`waitForTimeout`. Use web-first assertions (`toBeVisible`, `toHaveText`), `expect.poll` for Mailpit, and fake timers for the 60 s and 10 s timers (unit level only; e2e checks only that the countdown starts). `page.route` simulates network faults instead of real outages. Every Playwright run uses `retries: 0` locally and `1` in CI, and any retry is reported as flaky in the artifact. A7: `playwright.config.ts` sets `failOnFlakyTests: !!process.env.CI`, so a test that fails and then passes on retry fails the run (never retry into green); the one CI retry stays for diagnosis (trace + flaky label in the report). Shards share no users. Performance asserts use a mean of N runs with headroom.

**Not tested in 01a** (→ 01b Maestro/manual or later): native AsyncStorage persistence, AppState refresh, iOS/Android autofill of the OTP, TalkBack/VoiceOver announcements, switch access (A11Y-7 native), keyboard-covers-field, safe areas, the ≤ 2 s warm start (UX-AC-9 timing), cold start, hosted dev config (exposed schemas, SMTP, template), nightly/regression.yml, and EAS dev deploy (SM-3, SM-4).

## Proposed architecture changes
1. **Tenancy schema:** `business`/`membership` live in `app` (unexposed). The app reaches them only through `metrics` security-invoker RPCs. `app.is_member(business_id, roles)` is the RLS helper for every later `cdm`/`metrics` table.
2. **Postgres roles:** `app_reader` = Supabase `authenticated`. `replica_writer`/`cdm_mapper`/`metrics_job` are created by 02/03/04.
3. **Exposed schemas = `["metrics"]` only.** `public` and `graphql_public` are not exposed. `cdm` views are exposed only when a feature spec approves them.
4. **Tooling:** npm workspaces, Node 24, Expo SDK 58 with `web.output: "single"`. Migrations are forward-only with hand-run rollback files. `ci-gate` is the single required check.
5. The production gate also covers Supabase MCP tools, not only Bash — every MCP tool goes through the hook (`mcp__.*`), which recognises any Supabase server name and treats unknown Supabase tools as writes (A2).

## Risks & areas of concern
- **Seeding auth users** (`auth.users` + `auth.identities` rows in the fixture) depends on GoTrue's internal columns and can break on CLI upgrades [Likely]. Mitigation: one pgTAP smoke test that the fixture users exist, and the CLI is pinned.
- **10-min CI target:** 3 parallel `supabase start` jobs each pull images (~1–3 min) [Likely]. Expo export of web + android adds ~1–2 min. If over budget: drop `-p android` from PR `build` (keep it nightly), or cache Docker images.
- **Hosted vs local config drift:** hosted dev's exposed schemas, OTP template and SMTP are set in the dashboard / `supabase config push`, not by `config.jsonc` alone [Uncertain]. The 01b nightly hosted checks cover this.
- **Web is a proxy for native:** Playwright proves the web build only; native auth storage and AppState refresh go unproven until Maestro (01b). Native tokens sit unencrypted in AsyncStorage; acceptable for dev, revisit before the pilot.
- **Expo Router rework in SDK 58** (some APIs moved or were removed [Certain]): older examples will mislead the builder; follow SDK 58 docs only.
- **Hook bypass:** a determined agent can evade string matching (scripts, aliases). Branch protection on main and the absence of staging/prod credentials in dev sessions are the real controls; the hook is a guard rail.
- **Hook class 2 is a list of known write subcommands** (A7 review): CLI 3.7.0 also has remote-capable commands outside the list (`db query --remote[=<ref>]`, `storage cp/mv/rm`, `branches create/update/delete`, `seed buckets`, `pull`). They are not blocked today; see the A7 handoff (open issue for an A8 decision).
- **Dev project ref unknown:** "AIBusinessAdvisor" is not visible to the Supabase MCP account I checked, so the `dev` ref in `refs.json` and the region (ap-south-1) are unconfirmed.

## Conflict resolutions (approved by Raja, 2026-12-20)
- C1 business order: alphabetical by name, ties by created_at (UX-AC-11 wins; FR-4 SQL changes).
- C2 copy: UX strings win.
- C3 Today route stays `/`; UX-AC-1 uses `/`.
- C4 removed membership: client stores last business id; if it no longer resolves, show E7.
- C5 wrong vs expired code: if Supabase returns one error, show one merged message "Code is wrong or expired. Request a new one."
- C6 raise local/CI `auth.rate_limit.email_sent` in config.jsonc (A3; was `[auth.rate_limit]` in config.toml); E5 tested by unit test with a mocked 429.
- C7 PR gate = mean of 20 runs < 50 ms; true p95 nightly in 01b.
- C8 "Sector not set" chip dropped.
- C9 Jest node project covers `tests/**`.
- C10 native back-nav after sign-out and focus-ring style → manual checklist.

### Original conflict list (tester)
- **C1 Business order (FR-4 vs UX-AC-11):** the architect orders by `business.created_at, id` in the SQL. The designer orders by name A→Z, ties by created date. AC-11 cannot be written until one rule is chosen. The fixture is built so that the two rules pick different businesses.
- **C2 Copy (FR-4/FR-5 vs S8/E6):** "No business is linked to this account yet." vs S8, and "Couldn't load. Try again" vs E6. I assume the UX copy wins; please confirm.
- **C3 Deep link `/today` (UX-AC-1):** the architect's routes have Today at `/`, and no `/today` route exists. Either add an alias route or change the AC to use `/`.
- **C4 E7 vs S8 cannot be told apart (UX-AC-14):** with RLS, losing membership returns 0 rows, exactly like having 0 memberships (S8). E7 can only show if the client remembers a prior business (stale-state rule) or the server returns a distinct signal. Decide which; until then AC-14 is ambiguous.
- **C5 Expired vs wrong code (UX-AC-4/5):** Supabase Auth may return the same error (`otp_expired`, "Token has expired or is invalid") for both cases [Likely]. If so, E3 vs E4 cannot be distinguished. The architect should confirm the error codes from the pinned CLI. E2E cannot wait for the 600 s expiry, so AC-5 is unit-level only.
- **C6 Rate limits missing from `config.toml`:** the local `[auth.rate_limit] email_sent` default is very low per hour [Likely], which would break e2e. It needs a raised local value (not hosted). The designer's E5 path also needs a way to trigger the limit.
- **C7 Perf NFR (< 50 ms p95):** a p95 cannot be measured reliably in pgTAP on shared CI runners. I propose a mean of 20 runs < 50 ms as the gate, with the true p95 measured in the 01b nightly on scaled data.
- **C8 "Sector not set" chip (spec-ux):** `business.sector` is `NOT NULL`, so that state cannot happen and is not tested. Drop it from 01a UX or accept that it is untested.
- **C9 Jest projects:** the architect lists only `tests/hooks` as a node project. `tests/scripts`, `tests/fixtures` and `tests/governance` need including (e.g. `tests/**`). This is a builder config change.
- **C10 Untestable as an automated AC:** "Back/forward does not return to Today" on native, and focus-ring colour/width (A11Y-1 "2px blue"), are manual checklist items only.

## Open questions
**Resolved 2026-12-20:** dev project = "Dev-aibusinessadvisor", ref `yyzwkuhxkuodzpatpkfc`, ap-south-1, Postgres 17 (separate Supabase account; the Tally sync DB is in neither connected account). Use this as the `dev` ref in `refs.json`.

1. **AIBusinessAdvisor project ref and region.** It is not listed under the Supabase account connected here. (a) Paste the project ref from Settings → General, and confirm it is in Mumbai (ap-south-1) — **recommended**; (b) connect the account/org that owns it to the Supabase connector. The production gate fails closed until a dev ref is recorded.
2. **Sign-ups on hosted dev.** (a) Open in dev; new users see "No business linked" until a business is linked by hand — **recommended for 01a**; (b) closed, users created by admin only. Pilot/prod will be invite-only either way (later roadmap item).

## Out of scope
See intent.md. Regression workflow, smoke suite, Sentry, hosted dev deploy and EAS → 01b.

## Amendments (2026-12-20)
Architect, on the feature branch holding the architecture + schema locks. Each is written in place above.
- **A1 — M1 default privileges (tester step-3 finding).** Replaced the two no-op `alter default privileges in schema app|metrics revoke execute on functions from public` with `alter default privileges for role postgres revoke execute on functions from public;`. Down adds `alter default privileges for role postgres grant execute on functions to public;`. Per-function `revoke … from public, anon` / `grant` after every `create function` stays mandatory (belt and braces). Side effects reviewed under M1 (Supabase-managed roles untouched; `public` keeps Supabase's grants to anon/authenticated/service_role). `supabase/tests/01_schemas_test.sql` is unchanged.
- **A2 — F1 production gate covers every Supabase MCP server (Raja approved 2026-12-20).** `.claude/settings.json` MCP matcher `mcp__Supabase__.*` → `mcp__.*`. Hook class 6 uses `SUPABASE_TOOL` (case-insensitive, any server suffix) and a read allowlist `SUPABASE_READ`; every other Supabase tool is a write and needs `project_id` in `dev`. Changes AC-32 (matcher pin) and adds AC-30/31 cases: tester adds fixtures for `mcp__Supabase_ee297c89__execute_sql` and `apply_migration` (non-dev → 2, dev → 0), `mcp__supabase__execute_sql` (lowercase), an unknown future tool (e.g. `mcp__Supabase__drop_everything` non-dev → 2), `run_notebook` non-dev → 2, `get_project`/`list_tables` on any ref → 0, and a non-Supabase MCP tool (e.g. `mcp__Gmail__send_message`) → 0. Changing the AC-32 pin needs Raja's OK (given with the F1 approval).
- **A3 — CLI config format.** Supabase CLI 3.7.0 writes `supabase/config.jsonc`; the spec's TOML block is translated to JSONC (same keys; C6 rate-limit note kept as a comment; `content_path` fixed to `./supabase/templates/otp.html`, project-root relative). Layout, risk and C6 text now name `config.jsonc`.
- **A4 — AC-34 focus-to-title on Today / No business (verifier steps 8–9 minor).** Approved additive optional prop `titleRef?: RefObject<TextInstance | null>` on `AppHeader` and `EmptyState` (same type as the frozen `ScreenContainer.titleRef`; a named prop, not React 19's `ref`, because the component's root is a `View`, not the title). Each passes it to its title `Text` (`AppHeader`: the business-name/brand `Text`; `EmptyState`: the title `Text`), which is focusable by script only (web `tabIndex={-1}`). `TodayScreen` and `NoBusinessScreen` create the ref and pass it to both the component and `ScreenContainer`. Today's title = business name when ready, brand on loading/E6/E7; No business = S8 title. Optional and additive, so every existing call site (and 05–07) compiles unchanged. AC-34 and UX "Focus target" updated; plan Decisions note added.
- **A5 — scoped, failing `db lint` (builder step-3 deviation, verifier steps 3/4–5).** `test:db` lint = `supabase db lint --local --schema app,metrics,cdm,src_tally --level error --fail-on error`. Root scripts and AC-22 updated. Rule: a feature adding objects to another schema adds it to `--schema` in the same PR (02 adds nothing new — `src_tally` is already listed; any `src_<source>` or `public` use must be added).
- **A6 — bundle-secrets pattern (builder step-7 deviation, verifier steps 6–7 advisory).** Confirmed `service_role|SERVICE_ROLE|sb_secret_[A-Za-z0-9_-]{16,}`. The bare `sb_secret_` prefix is a supabase-js literal (`startsWith("sb_secret_")`) and appears in Hermes string tables; real secret keys carry ~31 base64url chars after the prefix, so ≥ 16 still catches them (and truncated copies) with no allow-list to maintain. Rejected: allow-listing the library literal (brittle across supabase-js/Hermes versions; an allow-list in a security check fails open). AC-25 and NFR Security updated; tester may add a case that the bare prefix passes and a 16-char key fails.
- **A7 — PR #1 review hardening (reviewer findings 1–7).** Written in place: (1) class 6 `SUPABASE_TOOL` = `/^mcp__((?:[A-Za-z0-9-]|_(?!_))*supabase(?:[A-Za-z0-9-]|_(?!_))*)__(.+)$/i` — recognises `_` before "supabase" (`mcp__claude_ai_Supabase__*`, `mcp__my_supabase__*`) and any tool-name characters; (2) bundle check never prints a matched value: file + marker type + first ≤ 10 chars + `…`; (3) bundle check decodes every JWT-shaped string and fails on payload `role === 'service_role'`; the anon JWT passes; (4) `ci.yml` `changes` adds a second `paths-filter` step `governance: ['.claude/**', 'CLAUDE.md', 'REVIEW.md']` OR-ed into `code`, so those paths are never docs-only; (5) `playwright.config.ts` `failOnFlakyTests: !!process.env.CI`, CI `retries: 1` kept for diagnosis; (6) `pgTAP → JUnit` step `shell: bash` (pipefail), `psql -v ON_ERROR_STOP=1`, loop collects `rc` and exits non-zero after all files; (7) hook class 2 strips CLI 3.7.0 global flags (with and without values) anywhere in argv, fails closed on an unrecognised flag before the subcommand, and resolves the linked ref from `--workdir` → inline `SUPABASE_WORKDIR` → preceding `cd`/`pushd` → env `SUPABASE_WORKDIR` → project dir. ACs 25, 28, 30 updated; NFR Security, Root scripts `build`, `ci.yml` items 1 and 4, Flake controls, Risks updated. No change to migrations, app code contracts or AC-32. Tester adds the cases listed under each item, then builder.

### A8 (2026-12-20, orchestrator, per the gate's approved fail-closed principle)
The production gate flips to an allowlist for the Supabase CLI: any `supabase` subcommand not on a local/read allowlist (e.g. `start`, `stop`, `status`, `init`, `test db`, `db reset --local`, `db lint --local`, `migration new|list --local|up --local`, `gen types --local`, `config validate`, `--help`, `--version`) is treated as a hosted write and needs a target ref in `dev`; with no resolvable ref it is blocked. Covers `db query --remote`, `storage cp|mv|rm`, `branches *`, `seed buckets`, `pull` and future subcommands.

### A9 (2026-12-20, Raja approved via decision card)
Resend button accessible name equals its visible text: "Send a new code in m:ss" (WCAG 2.5.3 Label in Name). Supersedes the AC-35 pattern "Send a new code, available in N seconds"; the existing OtpScreen unit test expectation changes accordingly.
