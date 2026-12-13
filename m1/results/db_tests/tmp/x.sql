begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('cad6db7b-c1c9-45f6-914c-cb71e031adb5', null, null, null, null, null);
commit;
