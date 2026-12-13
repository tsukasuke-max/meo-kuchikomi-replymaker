begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('482f7f21-658d-4703-92a5-b87e35105b34', 2);
select pg_sleep(3);
commit;
