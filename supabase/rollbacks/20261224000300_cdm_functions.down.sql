-- Rollback for M10 20261224000300_cdm_functions.sql. Never auto-applied; run by hand only (second of the 03a downs:
-- M11, M10, M9, then M8).
select cron.unschedule(j) from unnest(array['aiba-cdm-map','aiba-cdm-maintain']) j where exists (select from cron.job where jobname = j);
drop function if exists cdm.run_mapping(text, boolean), cdm.map_link(bigint, uuid, text), cdm.maintain(),
  cdm.purge_link(uuid), metrics.today_checks(uuid), metrics.data_status(uuid), app.area_status(uuid, timestamptz),
  app.consent_open(uuid), cdm.classify_voucher_types(uuid), cdm.classify_groups(uuid), cdm.src_fingerprint(uuid),
  cdm.src_pull_finished_at(bigint, uuid), cdm.src_inventory_lines(uuid), cdm.src_ledger_lines(uuid),
  cdm.src_vouchers(uuid), cdm.src_masters(uuid),
  cdm.voucher_base_effect(text), cdm.class_area(text), cdm.reserved_class(text), cdm.parse_tally_date(text),
  cdm.parse_days(text), cdm.parse_qty(text), cdm.parse_amount(text), cdm.tally_text(jsonb);
revoke usage on schema cdm from replica_writer;
