begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('df891e0e-3de7-49dd-901a-39c34e134c20','9b89a2fa-81cd-44ef-a842-c1e9a02d0767','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
