begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('a32f8f95-7f89-4553-91e9-6b070bf2fa78', 2);
select pg_sleep(3);
commit;
