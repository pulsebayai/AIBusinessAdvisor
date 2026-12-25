-- Rollback of M3. Fails if any metric value still points at a definition: roll back the job and calculations first.
delete from metrics.metric_certification;
delete from metrics.metric_definition;
