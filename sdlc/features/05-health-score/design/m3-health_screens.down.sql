-- Rollback of 05b M3. Deletes the owners' answers; a business type already changed stays.
drop function metrics.set_business_type(uuid, app.business_type),
  metrics.save_health_feedback(uuid, metrics.health_vital, metrics.health_rating, text),
  metrics.health_detail(uuid, metrics.health_vital);
drop table metrics.health_feedback;
