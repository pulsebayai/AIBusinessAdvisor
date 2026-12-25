-- Rollback of 07 M1. Nothing else depends on it; an app that calls it shows its load error.
drop function if exists metrics.classic_dashboard(uuid);
