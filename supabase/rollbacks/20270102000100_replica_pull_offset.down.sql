-- Back to 20261222000400: minutes 0, 5, 10 and so on.
select cron.schedule('aiba-tally-replica-pull', '*/5 * * * *', $$select src_tally.run_pull()$$);
