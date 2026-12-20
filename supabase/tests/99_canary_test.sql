begin;
select plan(1);
select ok(false, 'canary');
select * from finish();
rollback;
