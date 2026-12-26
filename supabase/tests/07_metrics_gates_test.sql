-- 04a metrics-and-gates, plan step 8 (M2b: calc_gates): spec AC-8 (and AC-9's gate side), §Gates (amendment A1),
-- §Clarifications A2; plan §Interfaces (gate reasons, first match wins; measures).
-- Oracle: company_m_gate (M at 2026-05-31) and company_m_variant_gate (all 4 gates for each of the 27 variants (03c adds opening_bills):
-- a company on each side of every threshold, the three failing areas, not-applicable cases), from
-- supabase/tests/fixtures/metrics/company-m{,.answers,.variants}.psql (fixtures/metrics/*.sql are symlinks).
-- Compared exactly: exactly one row per gate G1-G4; state and reason equal; measures equal as jsonb (every key present,
-- JSON null where the answer is null; percentages as stored, i.e. rounded to 4 places).
-- Usability: calc_gates reads app.area_status(business, mapped_as_of) (A2), so M's sync time of 31 May 2026, long past
-- the 48 h limit at now(), must not change a gate.
-- Each variant runs in its own subtransaction (applies change_sql, takes the diagnostic, rolls back).
-- A missing function fails its named assertions (errors are caught and shown as 'ERROR <sqlstate> <message>').
-- Hosted dev (`app.test_target = 'hosted'`): every case loads Company M, so all skip; structure is checked in
-- 07_metrics_values_test.sql.
begin;
select plan(30);

create function pg_temp.hosted() returns boolean language sql stable as $$
  select coalesce(current_setting('app.test_target', true), '') = 'hosted' $$;

select pg_temp.hosted() as hosted \gset
\if :hosted
select skip('hosted: Company M is written rows (rolled back); calc_gates runs only locally', 30);
\else
set local client_min_messages = warning;
\ir fixtures/metrics/company-m.psql
\ir fixtures/metrics/company-m.answers.psql
\ir fixtures/metrics/company-m.variants.psql
reset client_min_messages;

create temp table gate_got (tag text not null, gate text, state text, reason text, measures jsonb);

-- calc_gates(M, 31 May) into gate_got[p_tag], compared with M's gates (p_variant null) or the variant's.
create function pg_temp.gate_cmp(p_tag text, p_variant text) returns text language plpgsql as $$
declare r text;
begin
  delete from pg_temp.gate_got where tag = p_tag;
  begin
    execute format('insert into pg_temp.gate_got select %L, g.gate::text, g.state::text, g.reason, g.measures
                      from metrics.calc_gates(%L::uuid, %L::date) g', p_tag, '14a00000-0000-4000-8000-00000000004d', '2026-05-31');
  exception when others then
    return format('ERROR metrics.calc_gates(link, 2026-05-31): %s %s', sqlstate, sqlerrm);
  end;
  with w as (select gate, state, reason, measures from pg_temp.company_m_gate
              where p_variant is null and as_of_date = '2026-05-31'
             union all
             select gate, state, reason, measures from pg_temp.company_m_variant_gate
              where variant = p_variant and as_of_date = '2026-05-31'),
       g as (select * from pg_temp.gate_got where tag = p_tag),
       lines as (
         select 1 o, format('dup %s x%s', gate, count(*)) l from g group by gate having count(*) > 1
         union all
         select 2, format('missing %s want %s/%s %s', w.gate, w.state, w.reason, w.measures) from w
          where not exists (select from g where g.gate = w.gate)
         union all
         select 3, format('extra %s got %s/%s %s', g.gate, g.state, g.reason, g.measures) from g
          where not exists (select from w where w.gate = g.gate)
         union all
         select 4, format('wrong %s got %s/%s %s want %s/%s %s', w.gate, g.state, g.reason, g.measures, w.state, w.reason, w.measures)
           from g join w using (gate)
          where g.state is distinct from w.state or g.reason is distinct from w.reason or g.measures is distinct from w.measures)
  select coalesce(string_agg(l, '; ' order by o, l), '') into r from lines;
  return r;
end $$;

-- Apply a variant in a subtransaction, evaluate p_check (returns text), roll the variant back, return the text.
create function pg_temp.in_variant(p_variant text, p_check text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute (select change_sql from pg_temp.company_m_variant where name = p_variant);
    execute p_check into r;
    raise exception using errcode = 'T0R01';
  exception
    when sqlstate 'T0R01' then null;
    when others then r := format('ERROR in variant %s: %s %s', p_variant, sqlstate, sqlerrm);
  end;
  return r;
end $$;

-- ============================================================================================================
-- Company M
-- ============================================================================================================
select is(pg_temp.gate_cmp('m', null), '',
  'AC-8 calc_gates on company M at 31 May: G1 pass ok, G2 fail supplier_due_dates, G3 pass ok, G4 pass ok, measures exact');
select is((select coalesce(string_agg(gate, ',' order by gate), 'no rows') from pg_temp.gate_got where tag = 'm'),
  'G1,G2,G3,G4', 'calc_gates returns exactly 4 rows, one per gate');
-- Precondition (area_status at now() says every area is too old) and the gates' usability reasons from the run above.
select is((select string_agg(area || ':' || status || '/' || reason, ' ' order by area)
             from app.area_status('b4a00000-0000-4000-8000-00000000004d', now()) where area in ('bills', 'cash_bank', 'stock'))
          || ' | ' || coalesce((select string_agg(gate || ':' || state || '/' || reason, ' ' order by gate)
                                  from pg_temp.gate_got where tag = 'm'), 'no rows'),
          'bills:being_checked/too_old cash_bank:being_checked/too_old stock:being_checked/too_old | '
          || (select string_agg(gate || ':' || state || '/' || reason, ' ' order by gate) from pg_temp.company_m_gate),
  'A2: calc_gates judges usability at mapped_as_of, so a sync time older than 48 h at now() changes no gate (no *_not_usable)');

-- ============================================================================================================
-- Every variant (27; 03c added opening_bills): each side of every threshold, failing areas, not-applicable cases
-- ============================================================================================================
select is(pg_temp.in_variant(v.name, format('select pg_temp.gate_cmp(%L, %L)', 'v:' || v.name, v.name)), '',
  format('AC-8 calc_gates on variant %s: %s', v.name,
         (select string_agg(gate || ' ' || state || '/' || reason, ', ' order by gate) from pg_temp.company_m_variant_gate g
           where g.variant = v.name)))
  from pg_temp.company_m_variant v
 order by v.name;
\endif

select * from finish();
rollback;
