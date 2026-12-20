#!/usr/bin/env bash
# 01b AC-14 (deploy-dev `drift`, regression `hosted-checks`): dev must match the migration files.
# Fails when (1) a migration file is not in the target's migration history, (2) the history has a
# version with no file, or (3) `supabase db diff` over app,metrics,cdm,src_tally prints any SQL.
# Prints versions and object names only; never the DB URL (nor its password). Needs Docker
# (db diff builds a shadow database from supabase/migrations) and the Supabase CLI on PATH.
set -euo pipefail

: "${SUPABASE_DB_URL:?SUPABASE_DB_URL is not set}"
cd "$(dirname "$0")/../.."

# In GitHub Actions, mask the password part too (the whole URL is masked as a secret already).
if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  db_password="$(node -e 'try { process.stdout.write(decodeURIComponent(new URL(process.argv[1]).password)) } catch {}' "$SUPABASE_DB_URL")"
  if [ -n "$db_password" ]; then echo "::add-mask::${db_password}"; fi
  unset db_password
fi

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
node -e '
  const j = JSON.parse(process.argv[1]);
  if (typeof j.diff !== "string") { console.log("check-drift: db diff: unexpected output"); process.exit(1); }
  const sql = j.diff.trim();
  if (!sql) { console.log("check-drift: db diff: no differences"); process.exit(0); }
  const stmts = sql.split(/;\s*\n/).map((s) => s.trim()).filter(Boolean);
  for (const s of stmts) {
    const head = s.split("\n")[0];
    const verb = (head.match(/^[A-Z][A-Z ]*?(?=\s+"|\s+[a-z_]|$)/) ?? ["SQL"])[0].trim();
    const names = [...head.matchAll(/"([^"]+)"\."([^"]+)"/g)].map((m) => `${m[1]}.${m[2]}`);
    console.log(`check-drift: drift: ${verb} ${names.join(", ") || "(unnamed object)"}`);
  }
  console.log(`check-drift: db diff: ${stmts.length} statement(s) differ`);
  process.exit(1);
' "$diff_json" || rc=1

exit "$rc"
