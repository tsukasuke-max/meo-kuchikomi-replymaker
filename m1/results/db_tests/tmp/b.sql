begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('cad6db7b-c1c9-45f6-914c-cb71e031adb5','1ca156b4-6a5e-4c25-b701-cad1bd7c93ec','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
