begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('938f941d-2fed-4e42-86bd-71dff9940385','67220d87-927b-4f5f-bf16-014e37f6cdce','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
