-- 10: a delegate (such as the CFO) sees and does what an owner does, except consent and removing people. On its own,
-- because a new enum value cannot be used in the transaction that adds it.
alter type app.member_role add value if not exists 'delegate' after 'owner';
