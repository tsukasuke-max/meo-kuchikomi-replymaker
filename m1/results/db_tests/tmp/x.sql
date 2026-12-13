begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('01e5f43f-6db8-476d-894a-ee3581846244', null, null, null, null, null);
commit;
