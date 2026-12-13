begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('c807d9e9-7c4b-4602-9ad1-2dd35bb2c6b8','6fd68e73-4a46-47e6-8bd8-d040eb55bdfd','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
