-- Rollback of 06a M1. Removes stored actions and their history. Run before 05a's rollbacks.
select cron.unschedule('aiba-action-plan');
drop function metrics.run_actions(), metrics.plan_actions(uuid, bigint, date), metrics.actions(uuid), metrics.action_why(uuid, int),
  metrics.action_entries(uuid, uuid, int, int), metrics.readable_action(uuid), metrics.tap_action(uuid, text, text),
  metrics.record_figure_check(uuid, boolean, text), metrics.action_answer(uuid), metrics.calc_drivers(uuid, date, metrics.action_rule, jsonb),
  metrics.judge_actions(jsonb, jsonb, jsonb), metrics.is_working_day(jsonb, date), metrics.states_seen(text[]);
drop table metrics.action_plan_state, metrics.action_driver, metrics.action_record, metrics.action_event, metrics.action,
  metrics.action_certification, metrics.action_method;
drop type metrics.dismiss_reason, metrics.action_state, metrics.action_rule;
