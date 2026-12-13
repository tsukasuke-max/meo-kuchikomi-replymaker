begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('7e34d02f-5f58-48e6-8837-ddd89e91025a', 2);
select pg_sleep(3);
commit;
