begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('579b8d29-98f9-4788-a004-1e291edab590', 2);
select pg_sleep(3);
commit;
