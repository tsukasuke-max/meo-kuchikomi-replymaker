begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','22222222-0000-0000-0000-000000000003',true);
select rpc_approve_reply('e0d44056-2dc4-42c6-97e7-8ba19dc7dfaa','7bf119e8-3f4c-4494-979a-da9950dddc97','6e28cc51c62978d02f4f197499bf7d147f38d4c2d0542fc6ee540c1d29ac2fcb',null,null);
commit;
