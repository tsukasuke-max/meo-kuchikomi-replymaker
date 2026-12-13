begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('3ef30e54-12b6-44e9-8a0e-a2421c70de30', 2);
select pg_sleep(3);
commit;
