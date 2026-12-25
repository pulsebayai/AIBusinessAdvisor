-- Rollback of 06c M1 (20261226000601_insight_rules.sql). Nothing is stored, so nothing but the rules is lost. Run after
-- the M2 rollback and before 06a's and 05b's rollbacks.
drop function metrics.insights(uuid), metrics.insight_answer(uuid), metrics.judge_insights(jsonb, jsonb, jsonb, jsonb, jsonb);
drop table metrics.insight_certification, metrics.insight_method;
