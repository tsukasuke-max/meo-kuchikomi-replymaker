-- 検証2：RLS・権限（【疑似定義による検証】。実際のSupabaseでの確認ではない）
\pset format unaligned
\pset tuples_only on
-- 顧客Aの口コミ1件、顧客Bの口コミ0件、という架空データに対する、見える範囲
select verify.count_as('RLS（疑似）','管理者（全顧客）：口コミ=1','authenticated','11111111-0000-0000-0000-000000000001','reviews',1);
select verify.count_as('RLS（疑似）','管理者（全顧客）：顧客=2','authenticated','11111111-0000-0000-0000-000000000001','clients',2);
select verify.count_as('RLS（疑似）','顧客Aの品質責任者：口コミ=1','authenticated','11111111-0000-0000-0000-000000000003','reviews',1);
select verify.count_as('RLS（疑似）','顧客Aの品質責任者：店舗=1（自分の顧客のみ）','authenticated','11111111-0000-0000-0000-000000000003','stores',1);
select verify.count_as('RLS（疑似）','顧客Aの品質責任者：顧客=1','authenticated','11111111-0000-0000-0000-000000000003','clients',1);
select verify.count_as('RLS（疑似）','顧客Bの操作者：顧客Aの口コミは見えない（0件）','authenticated','11111111-0000-0000-0000-000000000006','reviews',0);
select verify.count_as('RLS（疑似）','顧客Bの操作者：店舗=1（自分の顧客のみ）','authenticated','11111111-0000-0000-0000-000000000006','stores',1);
select verify.count_as('RLS（疑似）','顧客Bの操作者：返信の下書き=0（顧客Aのものは見えない）','authenticated','11111111-0000-0000-0000-000000000006','reply_drafts',0);
select verify.count_as('RLS（疑似）','顧客Bの操作者：保管庫の本文=0（顧客Aのものは見えない）','authenticated','11111111-0000-0000-0000-000000000006','content_blobs',0);
select verify.count_as('RLS（疑似）','顧客Aの操作者：保管庫の本文（口コミ本文）を読める範囲','authenticated','11111111-0000-0000-0000-000000000005','content_blobs',1);
select verify.count_as('RLS（疑似）','操作者は、スタッフ表で自分のみ（1件）','authenticated','11111111-0000-0000-0000-000000000005','staff',1);
select verify.count_as('RLS（疑似）','顧客Aの品質責任者：スタッフ表で全員が見える（7件。設計の確認事項）','authenticated','11111111-0000-0000-0000-000000000003','staff',7);
select verify.count_as('RLS（疑似）','未ログイン（uid なし）の authenticated：何も見えない（口コミ=0）','authenticated','','reviews',0);
select verify.error_as('権限（疑似）','anon：読み取り不可','anon','','select count(*) from reviews','permission denied');
select verify.error_as('権限（疑似）','authenticated：口コミの追加を拒否','authenticated','11111111-0000-0000-0000-000000000001',$$insert into reviews(client_id,store_id,review_type) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','standard')$$,'permission denied');
select verify.error_as('権限（疑似）','authenticated：店舗の更新を拒否','authenticated','11111111-0000-0000-0000-000000000001',$$update stores set name='x'$$,'permission denied');
select verify.error_as('権限（疑似）','authenticated：顧客の行の削除を拒否','authenticated','11111111-0000-0000-0000-000000000001','delete from clients','permission denied');
select verify.error_as('権限（疑似）','authenticated：追記専用の表への追加も拒否','authenticated','11111111-0000-0000-0000-000000000001',$$insert into system_action_log(client_id,actor_kind,job_name,reason_code,target_table,target_id) values ('aaaaaaaa-0000-0000-0000-000000000001','system_trigger','x','y','z',gen_random_uuid())$$,'permission denied');
select verify.error_as('権限（疑似）','anon：関数の実行を拒否（F6）','anon','','select app_role()','permission denied');
select verify.expect_true('権限（疑似）','anon／authenticated に、書き込み権限のある表が0件',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and (has_table_privilege('anon',c.oid,'insert,update,delete,truncate') or has_table_privilege('authenticated',c.oid,'insert,update,delete,truncate')))$$);
select verify.expect_true('権限（疑似）','anon に、読み取り権限のある表が0件',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v') and has_table_privilege('anon',c.oid,'select'))$$);
select verify.expect_true('権限（疑似）','anon に、実行権限のある関数が0件（拡張を含む）',$$(select count(*)=0 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and has_function_privilege('anon',p.oid,'execute'))$$);
select verify.expect_true('RLS（疑似）','全表でRLSが有効（134表）',$$(select count(*)=134 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relrowsecurity)$$);
select verify.expect_true('RLS（疑似）','RLS有効の全表に、読み取りのポリシーがある',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relrowsecurity and not exists (select 1 from pg_policies p where p.schemaname='public' and p.tablename=c.relname))$$);
select verify.expect_true('RLS（疑似）','全ビューが security_invoker（RLSを迂回しない）',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='v' and coalesce(c.reloptions::text,'') not like '%security_invoker=true%')$$);
