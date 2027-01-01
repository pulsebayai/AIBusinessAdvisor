# 08 Web app (PWA) as a second channel
Requested by Raja 2026-12-25 ("we will use PWA as another channel of access"). Dev only: nothing is published to staging or production before Raja approves the write-up "Web app (PWA) for real businesses: what it needs". The dev address and install support are 01b A19 and A20.

## Rules
- **W1 Content policy.** The root `build:web` ends with `scripts/web/web-csp.mjs`, which writes a policy into the page: only the app's own scripts run, and the page talks only to its own origin, its exact Supabase host and Sentry. Never `*.supabase.co` (anyone can own a project). Because it is part of `build:web`, every web e2e test runs under it.
- **W2 Sign-in limits (web only).** A browser session ends after 7 days unused or 30 days in total, with the existing message E8. Total time comes from the token's `amr` sign-in time, which a refresh keeps (proven by the 31-day e2e test); "used" means the app was opened, clicked or typed in, not a background refresh. `apps/mobile/src/lib/webSession.ts`.
  - **Limit of this rule:** the browser enforces it, so it does not stop someone who copied the tokens. Production also needs the same limits in Supabase Auth (Pro plan).
- **W3 Sign out everywhere (web and Android).** Menu item above Sign out; `signOut({ scope: 'global' })`. Success → Sign-in with S9. Failure → E11 and the owner stays signed in; it never claims a sign-out that did not happen. Other devices stop at their next token refresh, within an hour.
- **W4 No embedding.** Needs a response header, because a `<meta>` policy cannot carry `frame-ancestors`. Expo writes headers only with `web.output: static` or `server`, not `single` [Certain, tried 2026-12-25]. So the export is `static`: one HTML page per route, headers `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff` and `Referrer-Policy: no-referrer` from the `expo-router` plugin in `app.json`, and the page itself moves from `public/index.html` to `app/+html.tsx`. The policy (W1) is written into every page, and each page's own inline script is allowed by its hash. `deploy-dev` checks the header on the live address. Expo's host sends `X-Frame-Options: DENY` as `Content-Security-Policy: frame-ancestors 'none'`, which does the same (seen live 2027-01-01), so the checks accept either. It edits `app.json` and moves the native fingerprint, so it merges together with the production thread's `app.json` change (one Android build). **Merged 2027-01-01 (PR 73), live on dev.**
  - **Build values:** a static export runs the app's code while building, so it needs the public Supabase values. The compile check `npm run build` (never published) falls back to local placeholders; `build:web` has no fallback and fails without them.
  - **For later screens:** static export writes one page per fixed route. A route with a parameter (`[id]`) needs a check that opening its address directly works on the live site.
- **W5 Right environment.** `scripts/web/check-web-build.mjs --target … --expected-ref … --dist …` refuses a build whose policy or scripts name any Supabase project but the target's, a dev ref for staging or prod, and any missing argument. `deploy-dev` runs it before publishing.
- **W6 Publish step.** `scripts/web/publish-web.mjs --target staging|prod --expected-ref … --dist …` publishes a finished build: W5 check, bundle secrets check, app name for the target, `eas deploy` to the target's own address (`aibusinessadvisor--staging.expo.app`, or `aibusinessadvisor.expo.app` for `prod`: Expo's free address for the pilot, approved by Raja 2026-12-25; own domain before a wider launch), then the live check (this build, and W4's header). No default target; it runs only in GitHub Actions on `main`. Publishing still needs Raja's approval each time. Only `release-app.yml` calls it (01c AC-20); a test asserts that.

## Copy
- Menu: "Sign out everywhere" · "Use this if a phone or computer is lost. Other devices sign out within an hour"
- E11: "We couldn't sign you out everywhere. You're still signed in. Check your internet and try again."

## Actions on the web
- Consent (04b): giving and withdrawing both work on the web. Withdrawing never asks for a fresh code (it must be as easy as giving, and the copy is rebuilt from Tally after consent is given again). A fresh code for giving, on web and Android alike, is approved (Raja, 2026-12-25): a later change to `metrics.give_consent`, checked on the server.
- Action cards (06): same as Android, no web-only code. Every tap goes through one server function (owner only, consent open, stored as an event); undo works until Sunday night of the same week.
- Raja (2026-12-25): the web app gets every feature the Android app has. Features that send messages or assign work first need a stronger web sign-in (session in an HttpOnly cookie held by our own server, plus a fresh code per sensitive action). Reminder buttons do not work on iPhone web apps.

## Tests
`apps/mobile/src/lib/webSession.test.ts` (W2 rules) · `TodayScreen.test.tsx` (W3) · `tests/scripts/web-build.test.ts` (W1, W5) · `tests/governance/web-install.test.ts` (W4) · `tests/scripts/publish-web.test.ts` (W6) · `tests/governance/workflows.test.ts` (W5 in the deploy) · `e2e/web-channel.spec.ts` (W1–W3 in a browser against a real auth server).

## Architecture notes for the lock holder (05)
Decision rows to add: 01b A19, A20; 08 W1–W6.
