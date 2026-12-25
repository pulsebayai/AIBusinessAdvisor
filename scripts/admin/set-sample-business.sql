-- 04a: mark the "Nexa live sample" business on dev as sample data, so provisional metric definitions show for it
-- (spec §Certification, plan step 11). Run by Raja in the dev SQL editor. Not a migration; never run in CI or on prod
-- (production's one sample business comes from setup-production-sample.sql):
-- on a real business this flag would show figures no accountant has certified.
-- Finds the business by the exact name that link-tally-company.sql gives it. Raises, and changes nothing, unless
-- exactly one business has that name. Running it again changes nothing.
do $$
declare
  v_ids uuid[];
begin
  select array_agg(b.id) into v_ids from app.business b where b.name = 'Nexa live sample';
  if coalesce(cardinality(v_ids), 0) <> 1 then
    raise exception 'set-sample-business: expected exactly 1 sample business, found %', coalesce(cardinality(v_ids), 0)
      using errcode = 'P0002';
  end if;
  update app.business set is_sample = true where id = v_ids[1] and not is_sample;
  raise notice 'set-sample-business: business % is marked as sample', v_ids[1];
end $$;
