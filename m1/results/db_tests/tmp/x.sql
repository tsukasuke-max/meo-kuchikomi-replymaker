begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('c807d9e9-7c4b-4602-9ad1-2dd35bb2c6b8', null, null, null, null, null);
commit;
