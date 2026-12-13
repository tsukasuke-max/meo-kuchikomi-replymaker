begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('938f941d-2fed-4e42-86bd-71dff9940385', null, null, null, null, null);
commit;
