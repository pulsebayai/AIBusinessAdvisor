#!/usr/bin/env bash
# 01b AC-14 (deploy-dev `drift`, regression `hosted-checks`): dev must match the migration files.
# Fails when (1) a migration file is not in the target's migration history, (2) the history has a
# version with no file, or (3) `supabase db diff` over app,metrics,cdm,src_tally prints any SQL.
# Prints versions and object names only; never the DB URL (nor its password). Needs Docker
# (db diff builds a shadow database from supabase/migrations) and the Supabase CLI on PATH.
# Env: SUPABASE_DB_URL, SUPABASE_REF (checked by scripts/hosted/db-guard.mjs first).
set -euo pipefail

: "${SUPABASE_DB_URL:?SUPABASE_DB_URL is not set}"
cd "$(dirname "$0")/../.."

# A8 R1/N11: prove the DB URL is this job's dev project (SUPABASE_REF) and mask its password
# before any supabase call. The guard reads the URL from env; it is never a node argument.
node scripts/hosted/db-guard.mjs

rc=0

# (1) + (2): migration history vs files.
list_json="$(supabase migration list --remote="$SUPABASE_DB_URL" --output-format json)"
node -e '
  const j = JSON.parse(process.argv[1]);
  const rows = Array.isArray(j.migrations) ? j.migrations : null;
  if (!rows) { console.log("check-drift: migration list: unexpected output"); process.exit(1); }
  let bad = 0;
  for (const r of rows) {
    const l = (r.local ?? "").trim(), rem = (r.remote ?? "").trim();
    if (l && !rem) { console.log(`check-drift: migration file not applied on target: ${l}`); bad++; }
    if (rem && !l) { console.log(`check-drift: target history has a version with no file: ${rem}`); bad++; }
  }
  console.log(`check-drift: migration history: ${rows.length} versions, ${bad} mismatches`);
  process.exit(bad ? 1 : 0);
' "$list_json" || rc=1

# (3): schema diff, migration files (shadow) vs target.
diff_json="$(supabase db diff --remote="$SUPABASE_DB_URL" --schema app,metrics,cdm,src_tally --output-format json)"
# A9 R2: names only (no literals, expressions or bodies); the JSON goes on stdin, never argv.
node scripts/hosted/drift-summary.mjs <<< "$diff_json" || rc=1

exit "$rc"
