-- 工程A 試験（【疑似環境での検証】。Supabase実機での確認ではない）。架空の顧客A・Bと架空のスタッフのみ。
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
-- ===== 準備：架空のアカウント（auth.users）と、最初の管理者（初期設定）。以降の登録は、すべて管理RPC経由 =====
insert into auth.users(id) values
 ('11111111-0000-0000-0000-000000000001'),('11111111-0000-0000-0000-000000000002'),('11111111-0000-0000-0000-000000000003'),
 ('11111111-0000-0000-0000-000000000004'),('11111111-0000-0000-0000-000000000005'),('11111111-0000-0000-0000-000000000007'),('11111111-0000-0000-0000-000000000009');
insert into verify.ids values ('A1','11111111-0000-0000-0000-000000000001'),('A2','11111111-0000-0000-0000-000000000002'),('QL','11111111-0000-0000-0000-000000000003'),
 ('OP1','11111111-0000-0000-0000-000000000004'),('OP2','11111111-0000-0000-0000-000000000005'),('NEW','11111111-0000-0000-0000-000000000007'),('OUT','11111111-0000-0000-0000-000000000009');
\set admin_uid 11111111-0000-0000-0000-000000000001
\set display_name 架空・統括管理者
\set person_ref P-001
\i C:/Users/info/Dev/meo-kuchikomi-reply/db/bootstrap_first_admin.sql
select verify.expect_true('B-初期','最初の管理者が登録され、監査記録に actor=NULL（認証基盤を経由しない操作）で残る',$$(select count(*)=1 from staff where role='admin') and (select count(*)=1 from audit_log where table_name='staff' and actor is null and detail->>'reason_declared'='bootstrap first admin')$$);

-- ===== 準備：管理RPC経由で、顧客・店舗・スタッフ・担当を作成 =====
do $$
declare cA uuid; cB uuid; sA uuid; sB uuid;
begin
  perform set_config('request.jwt.claim.sub', verify.id('A1')::text, true);
  execute 'set local role authenticated';
  cA := admin_create_client('架空顧客A'); cB := admin_create_client('架空顧客B');
  sA := admin_create_store(cA, '架空店舗A1'); sB := admin_create_store(cB, '架空店舗B1');
  perform admin_register_staff(verify.id('A2'), '架空・管理者2', 'admin', 'P-002', 'test setup');
  perform admin_register_staff(verify.id('QL'), '架空・品質責任者', 'quality_lead', 'P-003', 'test setup');
  perform admin_register_staff(verify.id('OP1'), '架空・運用担当者1', 'operator', 'P-004', 'test setup');
  perform admin_register_staff(verify.id('OP2'), '架空・運用担当者2', 'operator', 'P-005', 'test setup');
  perform admin_assign_client(verify.id('QL'), cA, 'test setup');
  perform admin_assign_client(verify.id('OP1'), cA, 'test setup');
  perform admin_assign_client(verify.id('OP2'), cB, 'test setup');
  execute 'reset role';
  insert into verify.ids values ('cA',cA),('cB',cB),('sA',sA),('sB',sB);
end $$;
select verify.expect_true('B-初期','管理RPC経由の準備が成功（顧客2・店舗2・スタッフ5・担当3）',$$(select count(*) from clients)=2 and (select count(*) from stores)=2 and (select count(*) from staff)=5 and (select count(*) from staff_assignments)=3$$);

-- ===== 1. 顧客分離（正常なアクセス／他顧客の拒否） =====
select verify.count_as('1-分離','管理者：顧客=2（全顧客）','authenticated',verify.id('A1')::text,'clients',2);
select verify.count_as('1-分離','管理者：店舗=2','authenticated',verify.id('A1')::text,'stores',2);
select verify.count_as('1-分離','管理者：スタッフ=5','authenticated',verify.id('A1')::text,'staff',5);
select verify.count_as('1-分離','管理者：担当=3','authenticated',verify.id('A1')::text,'staff_assignments',3);
select verify.count_as('1-分離','品質責任者（顧客A担当）：顧客=1','authenticated',verify.id('QL')::text,'clients',1);
select verify.count_as('1-分離','品質責任者：顧客Bは見えない','authenticated',verify.id('QL')::text,$$clients where id = verify.id('cB')$$,0);
select verify.count_as('1-分離','品質責任者：店舗B1は見えない','authenticated',verify.id('QL')::text,$$stores where id = verify.id('sB')$$,0);
select verify.count_as('1-分離','運用担当者1（顧客A）：店舗=1（A1のみ）','authenticated',verify.id('OP1')::text,'stores',1);
select verify.count_as('1-分離','運用担当者2（顧客B）：顧客Aは見えない','authenticated',verify.id('OP2')::text,$$clients where id = verify.id('cA')$$,0);
select verify.count_as('1-分離','運用担当者2（顧客B）：顧客Bは見える','authenticated',verify.id('OP2')::text,$$clients where id = verify.id('cB')$$,1);
select verify.count_as('1-分離','運用担当者：スタッフ表は、自分のみ','authenticated',verify.id('OP1')::text,'staff',1);
select verify.count_as('1-分離','運用担当者：担当表は、自分の分のみ','authenticated',verify.id('OP1')::text,'staff_assignments',1);
select verify.count_as('1-分離','スタッフ未登録のアカウント：何も見えない（顧客）','authenticated',verify.id('OUT')::text,'clients',0);
select verify.count_as('1-分離','スタッフ未登録のアカウント：スタッフ表も見えない','authenticated',verify.id('OUT')::text,'staff',0);
select verify.count_as('1-分離','未ログイン（uid なし）の authenticated：何も見えない','authenticated','','clients',0);
select verify.error_as('1-分離','anon：表の読み取り不可','anon','','select count(*) from clients','permission denied');
select verify.val_as('1-分離','app_can_access：品質責任者は、顧客Aを許可・顧客Bを拒否','authenticated',verify.id('QL')::text,$$app_can_access(verify.id('cA'))::text||app_can_access(verify.id('cB'))::text$$,'truefalse');
select verify.val_as('1-分離','app_can_access：店舗を指定しても、他顧客の店舗は拒否','authenticated',verify.id('QL')::text,$$app_can_access(verify.id('cB'), verify.id('sB'))$$,'false');

-- ===== 2. 権限外の操作・書き込み経路の拒否 =====
select verify.error_as('2-権限','運用担当者：顧客の作成を拒否','authenticated',verify.id('OP1')::text,$$select admin_create_client('x')$$,'permission denied');
select verify.error_as('2-権限','品質責任者：スタッフの役割変更を拒否','authenticated',verify.id('QL')::text,$$select admin_set_staff_role(verify.id('OP1'),'admin','t')$$,'permission denied');
select verify.error_as('2-権限','運用担当者：スタッフの登録を拒否','authenticated',verify.id('OP1')::text,$$select admin_register_staff(verify.id('NEW'),'x','operator','P-099','t')$$,'permission denied');
select verify.error_as('2-権限','運用担当者：担当の割当を拒否','authenticated',verify.id('OP1')::text,$$select admin_assign_client(verify.id('OP1'),verify.id('cB'),'t')$$,'permission denied');
select verify.error_as('2-権限','運用担当者：監査連鎖の検証を拒否','authenticated',verify.id('OP1')::text,$$select admin_verify_audit_chain()$$,'permission denied');
select verify.error_as('2-権限','スタッフ未登録のアカウント：管理RPCを拒否','authenticated',verify.id('OUT')::text,$$select admin_create_client('x')$$,'permission denied');
select verify.error_as('2-権限','uid なし：管理RPCを拒否','authenticated','',$$select admin_create_client('x')$$,'permission denied');
select verify.error_as('2-権限','anon：管理RPCの実行を拒否','anon','',$$select admin_create_client('x')$$,'permission denied');
select verify.error_as('2-権限','運用担当者：自分の役割を、直接UPDATE（昇格）できない','authenticated',verify.id('OP1')::text,$$update staff set role='admin' where id = auth.uid()$$,'permission denied');
select verify.error_as('2-権限','運用担当者：担当を、直接INSERTできない','authenticated',verify.id('OP1')::text,$$insert into staff_assignments(staff_id,client_id) values (auth.uid(), verify.id('cB'))$$,'permission denied');
select verify.error_as('2-権限','運用担当者：顧客を、直接DELETEできない','authenticated',verify.id('OP1')::text,$$delete from clients$$,'permission denied');
select verify.error_as('2-権限','管理者でも、表への直接UPDATEはできない（RPCのみ）','authenticated',verify.id('A1')::text,$$update staff set role='operator'$$,'permission denied');
select verify.error_as('2-権限','管理者でも、監査記録への直接INSERTはできない','authenticated',verify.id('A1')::text,$$insert into audit_log(db_user,action,table_name,chain_hash) values ('x','x','x','x')$$,'permission denied');
select verify.error_as('2-権限','管理者でも、監査記録のUPDATEはできない','authenticated',verify.id('A1')::text,$$update audit_log set action='x'$$,'permission denied');
select verify.error_as('2-権限','authenticated：app_gate を、読めない','authenticated',verify.id('A1')::text,$$select * from app_gate$$,'permission denied');
select verify.error_as('2-権限','authenticated：app_gate を、更新できない','authenticated',verify.id('A1')::text,$$update app_gate set open=false$$,'permission denied');
select verify.error_as('2-権限','authenticated：role_capabilities を、書けない','authenticated',verify.id('A1')::text,$$insert into role_capabilities(role,capability) values ('operator','manage_staff')$$,'permission denied');
select verify.error_as('2-権限','authenticated：内部関数 audit_write を、直接実行できない','authenticated',verify.id('A1')::text,$$select audit_write('x','x','x','{}'::jsonb)$$,'permission denied');
select verify.error_as('2-権限','authenticated：内部関数 _set_reason を、直接実行できない','authenticated',verify.id('A1')::text,$$select _set_reason('x')$$,'permission denied');
select verify.error_as('2-権限','service_role：表を読めない（通常処理に使わない・権限なし）','service_role','',$$select count(*) from clients$$,'permission denied');
select verify.error_as('2-権限','service_role：管理RPCを実行できない','service_role','',$$select admin_create_client('x')$$,'permission denied');

-- ===== 3. 自己昇格・権限昇格の拒否 =====
select verify.error_as('3-昇格','管理者：自分の役割を変更できない','authenticated',verify.id('A1')::text,$$select admin_set_staff_role(verify.id('A1'),'operator','t')$$,'self-modification');
select verify.error_as('3-昇格','管理者：自分を無効化できない','authenticated',verify.id('A1')::text,$$select admin_set_staff_active(verify.id('A1'),false,'t')$$,'self-modification');
select verify.error_as('3-昇格','管理者：自分に担当を割り当てられない','authenticated',verify.id('A1')::text,$$select admin_assign_client(verify.id('A1'),verify.id('cA'),'t')$$,'self-modification');
select verify.error_as('3-昇格','管理者：自分自身を、スタッフとして再登録できない','authenticated',verify.id('A1')::text,$$select admin_register_staff(verify.id('A1'),'x','admin','P-777','t')$$,'self-modification');
select verify.error_as('3-昇格','理由なしの役割変更を拒否','authenticated',verify.id('A1')::text,$$select admin_set_staff_role(verify.id('OP1'),'quality_lead','')$$,'reason is required');
select verify.error_as('3-昇格','同一人物（person_ref）の2アカウント登録を拒否','authenticated',verify.id('A1')::text,$$select admin_register_staff(verify.id('NEW'),'x','quality_lead','P-004','t')$$,'duplicate key|unique');
select verify.error_as('3-昇格','認証アカウントが存在しない uuid の登録を拒否','authenticated',verify.id('A1')::text,$$select admin_register_staff('99999999-0000-0000-0000-000000000009','x','operator','P-098','t')$$,'foreign key|violates');
select verify.error_as('3-昇格','スタッフの削除を拒否（DB所有者でも。無効化で運用）','postgres','',$$delete from staff where id = verify.id('OP2')$$,'cannot be deleted');
select verify.error_as('3-昇格','スタッフの id／person_ref の変更を拒否','postgres','',$$update staff set person_ref='P-XXX' where id = verify.id('OP2')$$,'immutable');
select verify.error_as('3-昇格','最後の有効な管理者を、失えない（DB所有者でも）','postgres','',$$update staff set active=false where id = verify.id('A1'); update staff set role='operator' where id = verify.id('A2')$$,'last active admin');
select verify.ok_as('3-昇格','管理者2が、管理者1を無効化できる（管理者が2名いれば成立）','authenticated',verify.id('A2')::text,$$select admin_set_staff_active(verify.id('A1'),false,'test')$$);
select verify.error_as('3-昇格','店舗単位の担当（store_id あり）は、現時点で拒否（顧客単位のみ）','postgres','',$$insert into staff_assignments(staff_id,client_id,store_id) values (verify.id('OP2'),verify.id('cB'),verify.id('sB'))$$,'chk_assign_client_level');

-- ===== 4. 担当の変更・解除・無効化が、即時に反映 =====
select verify.ok_as('4-反映','管理者：運用担当者2に、顧客Aの担当を追加','authenticated',verify.id('A1')::text,$$select admin_assign_client(verify.id('OP2'),verify.id('cA'),'test')$$,true);
select verify.count_as('4-反映','追加後：運用担当者2は、顧客Aも見える（顧客=2）','authenticated',verify.id('OP2')::text,'clients',2);
select verify.ok_as('4-反映','管理者：運用担当者2の顧客Aの担当を解除','authenticated',verify.id('A1')::text,$$select admin_unassign_client(verify.id('OP2'),verify.id('cA'),'test')$$,true);
select verify.count_as('4-反映','解除後：運用担当者2は、顧客Aが見えない','authenticated',verify.id('OP2')::text,$$clients where id = verify.id('cA')$$,0);
select verify.error_as('4-反映','存在しない担当の解除を拒否','authenticated',verify.id('A1')::text,$$select admin_unassign_client(verify.id('OP2'),verify.id('cA'),'test')$$,'assignment not found');
select verify.ok_as('4-反映','管理者：運用担当者1を無効化','authenticated',verify.id('A1')::text,$$select admin_set_staff_active(verify.id('OP1'),false,'test')$$,true);
select verify.count_as('4-反映','無効化後：運用担当者1は、何も見えない（顧客）','authenticated',verify.id('OP1')::text,'clients',0);
select verify.count_as('4-反映','無効化後：運用担当者1は、スタッフ表も見えない','authenticated',verify.id('OP1')::text,'staff',0);
select verify.val_as('4-反映','無効化後：app_role() は NULL・has_cap は偽','authenticated',verify.id('OP1')::text,$$coalesce(app_role()::text,'null')||has_cap('verify_post')::text$$,'nullfalse');
select verify.error_as('4-反映','無効なスタッフへの担当の割当を拒否','authenticated',verify.id('A1')::text,$$select admin_assign_client(verify.id('OP1'),verify.id('cB'),'test')$$,'active staff');
select verify.ok_as('4-反映','管理者：運用担当者1を再有効化','authenticated',verify.id('A1')::text,$$select admin_set_staff_active(verify.id('OP1'),true,'test')$$,true);
select verify.count_as('4-反映','再有効化後：運用担当者1は、顧客Aが見える','authenticated',verify.id('OP1')::text,'clients',1);
select verify.ok_as('4-反映','管理者：品質責任者の役割を管理者へ変更（権限の反映確認）','authenticated',verify.id('A1')::text,$$select admin_set_staff_role(verify.id('QL'),'admin','test')$$,true);
select verify.val_as('4-反映','変更後：manage_staff あり・全顧客が見える','authenticated',verify.id('QL')::text,$$has_cap('manage_staff')::text||(select count(*) from clients)::text$$,'true2');
select verify.ok_as('4-反映','管理者：役割を、品質責任者へ戻す','authenticated',verify.id('A1')::text,$$select admin_set_staff_role(verify.id('QL'),'quality_lead','test')$$,true);
select verify.val_as('4-反映','戻した後：manage_staff なし・顧客=1','authenticated',verify.id('QL')::text,$$has_cap('manage_staff')::text||(select count(*) from clients)::text$$,'false1');
select verify.ok_as('4-反映','管理者1を、管理者2が再有効化（元の状態へ）','authenticated',verify.id('A2')::text,$$select admin_set_staff_active(verify.id('A1'),true,'test')$$,true);

-- ===== 5. 能力の行列 =====
select verify.val_as('5-能力','管理者：manage_staff=真・verify_post=偽','authenticated',verify.id('A1')::text,$$has_cap('manage_staff')::text||has_cap('verify_post')::text$$,'truefalse');
select verify.val_as('5-能力','品質責任者：manage_staff=偽・verify_post=真','authenticated',verify.id('QL')::text,$$has_cap('manage_staff')::text||has_cap('verify_post')::text$$,'falsetrue');
select verify.val_as('5-能力','運用担当者：manage_staff=偽・verify_post=真','authenticated',verify.id('OP2')::text,$$has_cap('manage_staff')::text||has_cap('verify_post')::text$$,'falsetrue');
select verify.expect_true('5-能力','能力は2件・割当は3件のみ（付与範囲が最小）',$$(select count(*)=2 from capabilities) and (select count(*)=3 from role_capabilities)$$);

-- ===== 6. ゲート（開放時・閉鎖時） =====
select verify.val_as('6-ゲート','開放時：anon が、状態を確認できる','anon','',$$app_gate_status()$$,'true');
update app_gate set open = false;
select verify.val_as('6-ゲート','閉鎖中：状態の確認（app_gate_status）は、anon で可能（最小限の状態情報）','anon','',$$app_gate_status()$$,'false');
select verify.val_as('6-ゲート','閉鎖中：authenticated も状態を確認できる','authenticated',verify.id('A1')::text,$$app_gate_status()$$,'false');
select verify.count_as('6-ゲート','閉鎖中：管理者でも、顧客が見えない','authenticated',verify.id('A1')::text,'clients',0);
select verify.count_as('6-ゲート','閉鎖中：管理者でも、スタッフが見えない','authenticated',verify.id('A1')::text,'staff',0);
select verify.count_as('6-ゲート','閉鎖中：担当が見えない','authenticated',verify.id('A1')::text,'staff_assignments',0);
select verify.count_as('6-ゲート','閉鎖中：監査記録が見えない','authenticated',verify.id('A1')::text,'audit_log',0);
select verify.count_as('6-ゲート','閉鎖中：運用担当者も、店舗が見えない','authenticated',verify.id('OP1')::text,'stores',0);
select verify.val_as('6-ゲート','閉鎖中：app_role() は NULL・has_cap・app_can_access は偽','authenticated',verify.id('A1')::text,$$coalesce(app_role()::text,'null')||has_cap('manage_staff')::text||app_can_access(verify.id('cA'))::text$$,'nullfalsefalse');
select verify.error_as('6-ゲート','閉鎖中：管理RPCを拒否（顧客の作成）','authenticated',verify.id('A1')::text,$$select admin_create_client('x')$$,'permission denied');
select verify.error_as('6-ゲート','閉鎖中：管理RPCを拒否（役割の変更）','authenticated',verify.id('A1')::text,$$select admin_set_staff_role(verify.id('OP2'),'quality_lead','t')$$,'permission denied');
select verify.error_as('6-ゲート','閉鎖中：監査連鎖の検証も拒否','authenticated',verify.id('A1')::text,$$select admin_verify_audit_chain()$$,'permission denied');
update app_gate set open = true;
select verify.count_as('6-ゲート','開放後：管理者の顧客が見える（復帰）','authenticated',verify.id('A1')::text,'clients',2);
select verify.expect_true('6-ゲート','ゲートの開閉が、監査記録に残る（閉鎖・開放の2件）',$$(select count(*)=2 from audit_log where table_name='app_gate')$$);
select verify.error_as('6-ゲート','ゲートの行を、削除できない（DB所有者でも）','postgres','','delete from app_gate','not allowed');
select verify.error_as('6-ゲート','ゲートの行を、追加できない（1行のみ）','postgres','','insert into app_gate(id) values (false)','not allowed|violates');
select verify.error_as('6-ゲート','ゲートの TRUNCATE を拒否','postgres','','truncate app_gate','not allowed');

-- ===== 7. 迂回の検査（表・ビュー・関数・検索パス） =====
select verify.expect_true('7-迂回','anon に、権限のある表が0件',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','m','p') and has_table_privilege('anon',c.oid,'select,insert,update,delete,truncate,references,trigger'))$$);
select verify.expect_true('7-迂回','service_role に、権限のある表が0件（通常処理に使わない）',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','m','p') and has_table_privilege('service_role',c.oid,'select,insert,update,delete,truncate,references,trigger'))$$);
select verify.expect_true('7-迂回','authenticated に、書き込み権限のある表が0件',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','m','p') and has_table_privilege('authenticated',c.oid,'insert,update,delete,truncate,references,trigger'))$$);
select verify.expect_true('7-迂回','authenticated の読み取り権限は、5表のみ',$$(select string_agg(c.relname,',' order by c.relname)='audit_log,clients,staff,staff_assignments,stores' from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','m','p') and has_table_privilege('authenticated',c.oid,'select'))$$);
select verify.expect_true('7-迂回','PUBLIC への権限が、表・関数にない',$$not exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','S','v') and exists (select 1 from aclexplode(coalesce(c.relacl, acldefault((case when c.relkind='S' then 's' else 'r' end)::"char", c.relowner))) a where a.grantee=0)) and not exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and exists (select 1 from aclexplode(coalesce(p.proacl, acldefault('f'::"char",p.proowner))) a where a.grantee=0))$$);
select verify.expect_true('7-迂回','authenticated が実行できる関数は、設計した14件のみ',$$(select count(*)=14 and bool_and(p.proname in ('app_gate_status','app_role','has_cap','app_can_access') or p.proname like 'admin\_%') from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and has_function_privilege('authenticated',p.oid,'execute'))$$);
select verify.expect_true('7-迂回','anon が実行できる関数は、app_gate_status のみ',$$(select count(*)=1 and min(p.proname)='app_gate_status' from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and has_function_privilege('anon',p.oid,'execute'))$$);
select verify.expect_true('7-迂回','service_role が実行できる関数が0件',$$(select count(*)=0 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and has_function_privilege('service_role',p.oid,'execute'))$$);
select verify.expect_true('7-迂回','全関数に search_path = pg_catalog, public, pg_temp が固定',$$(select count(*)=0 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and not (coalesce(p.proconfig,'{}'::text[]) @> array['search_path=pg_catalog, public, pg_temp']))$$);
select verify.expect_true('7-迂回','public の全オブジェクト（表・関数・列挙型）の所有者が app_owner（スーパーユーザーでない）',$$(select count(*)=0 from (select relowner o from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' union all select proowner from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' union all select typowner from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='public' and t.typtype='e') x where o <> (select oid from pg_roles where rolname='app_owner')) and (select not rolsuper and not rolbypassrls and not rolcanlogin from pg_roles where rolname='app_owner')$$);
select verify.expect_true('7-迂回','全表で RLS が有効（8表）',$$(select count(*)=8 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relrowsecurity)$$);
select verify.expect_true('7-迂回','public に、ビューが0件（将来のビューは security_invoker 必須）',$$(select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('v','m'))$$);
create view public.t_view_invoker with (security_invoker = true) as select * from clients;
grant select on public.t_view_invoker to authenticated;
select verify.count_as('7-迂回','security_invoker のビュー経由でも、他顧客は見えない（運用担当者2：顧客B のみ）','authenticated',verify.id('OP2')::text,'t_view_invoker',1);
select verify.error_as('7-迂回','ビュー経由の書き込みも拒否','authenticated',verify.id('OP2')::text,$$update t_view_invoker set name='x'$$,'permission denied');
drop view public.t_view_invoker;
select verify.seq_as('7-迂回','pg_temp の同名の表（偽の staff／app_gate）で、権限判定を偽装できない','authenticated',verify.id('OUT')::text,
  $$create temp table staff(id uuid, role staff_role, active boolean); insert into staff values (auth.uid(),'admin',true); create temp table app_gate(open boolean); insert into app_gate values (true); create temp table role_capabilities(role staff_role, capability text); insert into role_capabilities values ('admin','manage_staff')$$,
  $$coalesce(app_role()::text,'null')||has_cap('manage_staff')::text||app_can_access(verify.id('cA'))::text$$,'nullfalsefalse');
select verify.seq_as('7-迂回','pg_temp の偽の clients／staff で、RLSの読み取りが広がらない（スタッフ未登録）','authenticated',verify.id('OUT')::text,
  $$create temp table clients(id uuid, name text); create temp table staff(id uuid, role staff_role, active boolean)$$,$$(select count(*) from public.clients)$$,'0');
select verify.undetermined('7-迂回','authenticated による request.jwt.claim.sub の自己設定（なりすまし）','疑似環境では、DB直結のロールが、セッション変数でなりすませる。Supabaseでは、PostgREST がJWTから設定し、利用者はDB直結できない設計だが、【実機で未確認】');

-- ===== 8. 監査記録 =====
select verify.expect_true('8-監査','管理者の操作の監査記録に、actor（auth.uid）が残る（役割変更）',$$exists (select 1 from audit_log where table_name='staff' and action='UPDATE' and actor=verify.id('A1') and detail->>'old_role'='quality_lead' and detail->>'role'='admin' and detail->>'reason_declared'='test')$$);
select verify.expect_true('8-監査','接続ロール（session_user）が、全件に記録される',$$(select count(*)=0 from audit_log where db_user is null or db_user='')$$);
select verify.expect_true('8-監査','申告された理由は reason_declared（申告）として区別され、理由のない操作には付かない',$$exists (select 1 from audit_log where table_name='clients' and action='INSERT' and not detail ? 'reason_declared')$$);
select verify.expect_true('8-監査','監査記録に、顧客名・スタッフ名が含まれない',$$(select count(*)=0 from audit_log where detail::text like '%架空%')$$);
select verify.expect_true('8-監査','顧客・店舗・スタッフ・担当・ゲートの変更が記録されている（5表）',$$(select count(distinct table_name)=5 from audit_log)$$);
select verify.seq_as('8-監査','能力の割当の変更（DB所有者の操作）が、監査記録に残る','postgres','',$$insert into role_capabilities values ('operator','manage_staff')$$,$$exists (select 1 from audit_log where table_name='role_capabilities' and row_id='operator:manage_staff')$$,'true');
select verify.val_as('8-監査','連鎖の検証：整合している','authenticated',verify.id('A1')::text,$$(admin_verify_audit_chain()->>'ok')$$,'true');
select verify.error_as('8-監査','監査記録のUPDATEを拒否（DB所有者でも）','postgres','',$$update audit_log set action='x'$$,'not allowed');
select verify.error_as('8-監査','監査記録のDELETEを拒否','postgres','','delete from audit_log','not allowed');
select verify.error_as('8-監査','監査記録のTRUNCATEを拒否','postgres','','truncate audit_log','not allowed');
-- 改ざんの検知：トリガーを無効化できるDB所有者が改ざんした場合、連鎖の検証が検知する（防止ではなく、検知）
alter table audit_log disable trigger trg_audit_immutable;
update audit_log set detail = detail || '{"tampered":true}'::jsonb where id = (select min(id)+2 from audit_log);
select verify.val_as('8-監査','改ざん（内容の書き換え）を、連鎖の検証が検知する','authenticated',verify.id('A1')::text,$$(admin_verify_audit_chain()->>'ok')||'/'||(admin_verify_audit_chain()->>'first_bad_id')$$,'false/'||(select min(id)+2 from audit_log)::text);
update audit_log set detail = detail - 'tampered' where id = (select min(id)+2 from audit_log);
delete from audit_log where id = (select min(id)+3 from audit_log);
select verify.val_as('8-監査','欠落（中間の行の削除）を、連鎖の検証が検知する','authenticated',verify.id('A1')::text,$$(admin_verify_audit_chain()->>'ok')$$,'false');
alter table audit_log enable trigger trg_audit_immutable;
select verify.expect_true('8-監査','改ざん試験の後、トリガーが再有効化されている',$$(select count(*)=1 from pg_trigger where tgname='trg_audit_immutable' and tgenabled='O')$$);
select verify.undetermined('8-監査','末尾の行の削除の検知','末尾の行の削除は、ハッシュ連鎖だけでは検知できない（残存リスク。工程Bで、外部への定期的な最新ハッシュの記録を検討）。この試験で削除した1行は、検証用DB上の試験データで、以降の連鎖の検証は不整合のまま（意図的）');
select verify.undetermined('0-Supabase','個人別ロール・プーラー接続・既定の権限・Auth管理API・auth.users への REFERENCES 付与','Supabase実機でのみ確認可能。本試験は、疑似環境で、これらの挙動を保証しない');
select verify.error_as('8-監査','監査対象の表の TRUNCATE を拒否（DB所有者でも）','postgres','','truncate staff_assignments','not allowed');
select verify.error_as('8-監査','顧客表の TRUNCATE を拒否','postgres','','truncate clients cascade','not allowed');
select verify.error_as('8-監査','capabilities の全消去（CASCADE）を拒否','postgres','','truncate capabilities cascade','not allowed');
select verify.error_as('8-監査','role_capabilities の全消去を拒否','postgres','','truncate role_capabilities','not allowed');
select verify.error_as('3-昇格','1文で複数の管理者を同時に無効化しても、最後の管理者を失えない','postgres','',$$update staff set active=false where role='admin'$$,'last active admin');
select verify.error_as('3-昇格','1文で複数の管理者の役割を同時に変更しても、最後の管理者を失えない','postgres','',$$update staff set role='operator' where role='admin'$$,'last active admin');
begin transaction isolation level repeatable read;
select verify.error_as('3-昇格','REPEATABLE READ での管理者の変更を拒否（admin_floor が実行され、保護が成立しないため拒否）','postgres','',$$update staff set active=false where id = verify.id('A2')$$,'admin changes require READ COMMITTED isolation');
commit;
begin transaction isolation level serializable;
select verify.error_as('3-昇格','SERIALIZABLE での管理者の変更も拒否（READ COMMITTED のみ許可）','postgres','',$$update staff set active=false where id = verify.id('A2')$$,'admin changes require READ COMMITTED isolation');
commit;
select verify.seq_as('7-迂回','将来の関数の既定権限：app_owner が作る新しい関数は、PUBLIC・anon・authenticated・service_role から実行できない','postgres','',$$set local role app_owner; create function public.t_future_fn() returns int language sql as 'select 1'; reset role$$,$$has_function_privilege('anon','public.t_future_fn()','execute')::text||has_function_privilege('authenticated','public.t_future_fn()','execute')::text||has_function_privilege('service_role','public.t_future_fn()','execute')::text$$,'falsefalsefalse');
select verify.expect_true('7-迂回','app_owner のメンバー関係がない・inherit/replication なし',$$(select count(*)=0 from pg_auth_members m join pg_roles r on r.oid in (m.member,m.roleid) where r.rolname='app_owner') and (select not rolinherit and not rolreplication from pg_roles where rolname='app_owner')$$);
