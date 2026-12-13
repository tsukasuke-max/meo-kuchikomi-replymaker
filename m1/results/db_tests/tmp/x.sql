begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('0c49eb11-74fb-4c26-9529-707b8d03d687', null, null, null, null, null);
commit;
