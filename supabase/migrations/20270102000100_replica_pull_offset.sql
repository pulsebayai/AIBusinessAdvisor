-- 02: the Tally copy still runs every 5 minutes, now at minutes 2, 7, 12 and so on. At minutes 5, 15, 25 and so on it
-- met another job on the Tally sync DB: those reads took about 1.4 s instead of 0.4 s (dev, 5 days to 2027-01-01).
-- Scheduling an existing name only replaces its time; the command and the job stay the same.
select cron.schedule('aiba-tally-replica-pull', '2-59/5 * * * *', $$select src_tally.run_pull()$$);
