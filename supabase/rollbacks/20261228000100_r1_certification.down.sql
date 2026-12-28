-- Rollback of the R1 certification: the rules are provisional again, so only the sample business sees them.
delete from metrics.metric_certification where level = 'certified' and approved_by_ref = 'CA-1' and version = 1;
delete from metrics.health_certification where level = 'certified' and approved_by_ref = 'CA-1' and version = 1;
delete from metrics.action_certification where level = 'certified' and approved_by_ref = 'CA-1' and version = 1;
delete from metrics.insight_certification where level = 'certified' and approved_by_ref = 'CA-1' and version = 1;
