begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('e0d44056-2dc4-42c6-97e7-8ba19dc7dfaa', null, null, null, null, null);
commit;
