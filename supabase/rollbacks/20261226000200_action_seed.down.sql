-- Rollback of 20261226000200_action_seed.sql (06a M2). Stored actions go first, because they refer to the method.
delete from metrics.action_plan_state;   -- otherwise the next pass would think today is already planned
delete from metrics.action_record;
delete from metrics.action;
delete from metrics.action_certification;
delete from metrics.action_method;
