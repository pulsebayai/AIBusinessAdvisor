-- Rollback of M1. Run after the rollbacks of M4, M2b, M2a and M3.
drop function if exists metrics.data_checks(uuid), metrics.business_metrics(uuid, text[]), metrics.metric_answer(uuid), metrics.current_run(uuid);
drop table if exists metrics.data_gate_status, metrics.metric_snapshot, metrics.metric_run, metrics.metric_certification, metrics.metric_definition;
drop type if exists metrics.cert_level, metrics.gate_state, metrics.gate;
do $$ declare t text; begin
  foreach t in array array['cdm.ledger','cdm.voucher','cdm.voucher_line','cdm.bill','cdm.bill_allocation','cdm.item',
      'cdm.stock_movement','app.source_link','app.replica_state','app.mapping_state','app.area_result','app.business'] loop
    execute format('drop policy if exists metrics_job_read on %s', t);
    execute format('revoke all on %s from metrics_job', t);
  end loop; end $$;
revoke all on cdm.party, cdm.cash_account from metrics_job;
revoke execute on function app.area_status(uuid, timestamptz), app.consent_open(uuid), app.cdm_mapping_version(),
  cdm.item_valuation(uuid, date) from metrics_job;
alter table app.business drop column if exists is_sample;
revoke insert (id, name, sector, business_type, state_code, created_at, updated_at),
       update (id, name, sector, business_type, state_code, created_at, updated_at) on app.business from service_role;
grant insert, update on app.business to service_role;
revoke usage on schema app, metrics, cdm from metrics_job;
revoke metrics_job from postgres;
drop role if exists metrics_job;
