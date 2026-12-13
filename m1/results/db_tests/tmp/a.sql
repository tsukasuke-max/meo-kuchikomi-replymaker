begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('2113be9f-a93a-466f-be9f-dc60d933b8a7', 2);
select pg_sleep(3);
commit;
