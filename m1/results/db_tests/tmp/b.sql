begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('0c49eb11-74fb-4c26-9529-707b8d03d687','c433f722-dd4e-449a-924d-abc91f5c8ebc','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
