begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('10a7c261-d3d0-4ddd-8165-4a618a9a9c38', 2);
select pg_sleep(3);
commit;
