begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000004',true);
select rpc_submit_reply('eedd075d-2197-43fc-8922-4305aa22771f', null, null, null, null, null);
commit;
