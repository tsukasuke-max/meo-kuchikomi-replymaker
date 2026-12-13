begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_select_candidate('4ca01e12-9d1e-4d26-a38e-41f883f835c6', 2);
select pg_sleep(3);
commit;
