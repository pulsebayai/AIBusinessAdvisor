// Side-effect module (A17 F2): imported first by `index.ts` so Sentry's global error handlers
// exist before any other app module evaluates (a module-load throw, e.g. `createClient` on a bad
// URL, is captured). Imports nothing but `./sentry`.
// Sentry is off unless a DSN and APP_ENV dev|staging|production were set at build time (AC-25).
import { initSentry } from './sentry';

initSentry();
