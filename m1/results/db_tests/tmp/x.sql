begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('df891e0e-3de7-49dd-901a-39c34e134c20', null, null, null, null, null);
commit;
