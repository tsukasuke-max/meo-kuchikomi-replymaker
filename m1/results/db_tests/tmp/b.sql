begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('01e5f43f-6db8-476d-894a-ee3581846244','c94f73c7-e292-487b-9c16-becd3909e889','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
