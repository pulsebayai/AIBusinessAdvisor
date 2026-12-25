-- Rollback of 20261225000700_health_seed.sql (05a M2). Recorded ratings go first, because they refer to the method.
delete from metrics.health_snapshot;
delete from metrics.benchmark_range;
delete from metrics.health_certification;
delete from metrics.health_method;
