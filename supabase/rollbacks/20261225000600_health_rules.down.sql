-- Rollback of 05a M1, after the seed (M2) rollback.
select cron.unschedule('aiba-health-record');
drop function metrics.record_health(), metrics.health_ranges(uuid), metrics.health_score(uuid), metrics.health_vitals(uuid),
  metrics.vital_answer(uuid), metrics.score_vitals(jsonb, metrics.health_rating[]), metrics.rate_vitals(jsonb, jsonb);
drop table metrics.health_snapshot, metrics.benchmark_range, metrics.health_certification, metrics.health_method;
drop type metrics.health_rating, metrics.health_vital;
