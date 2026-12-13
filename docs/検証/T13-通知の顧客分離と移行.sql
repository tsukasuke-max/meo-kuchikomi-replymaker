-- 検証13（v6.3の追加）：通知の顧客間分離・整合・移行（疑似定義による検証。顧客A・Bの架空データ。Supabaseでの確認ではない）
\pset format unaligned
\pset tuples_only on
select verify.as_user('');
-- 準備：顧客Bの事案を、もう1件（通知は、open_incident が、顧客つきで作る）
select open_incident('bbbbbbbb-0000-0000-0000-000000000001','posted_text_diverged','critical','synthetic incident b2','post_attempt',gen_random_uuid()) as inc_b2 \gset
select id as inc_a from incidents where title = 'synthetic incident a' \gset
select id as inc_b from incidents where title = 'synthetic incident b' \gset
select count(*) as n_admin_client from notification_outbox where target_role = 'admin' and scope in ('client','global') \gset
select count(*) as n_ql_a from notification_outbox where target_role = 'quality_lead' and scope = 'client' and client_id = 'aaaaaaaa-0000-0000-0000-000000000001' \gset
select count(*) as n_ql_b from notification_outbox where target_role = 'quality_lead' and scope = 'client' and client_id = 'bbbbbbbb-0000-0000-0000-000000000001' \gset
select verify.expect_true('通知の分離','（前提）通知は、顧客A・顧客Bの両方に実在する',format($f$%s > 0 and %s > 0$f$,:n_ql_a,:n_ql_b));
select verify.expect_true('通知の分離','open_incident が作る通知は、すべて scope=client で、顧客IDがある（顧客のない通知がない）',$$(select count(*) = 0 from notification_outbox where kind = 'incident_opened' and (scope <> 'client' or client_id is null))$$);
-- A. 顧客間の分離
select verify.count_as('通知の分離','顧客Aの品質責任者に、顧客Bの通知が見えない','authenticated','11111111-0000-0000-0000-000000000003',$$notification_outbox where client_id = 'bbbbbbbb-0000-0000-0000-000000000001'$$,0);
select verify.count_as('通知の分離','顧客Aの品質責任者に見えるのは、顧客Aの品質責任者宛ての通知のみ','authenticated','11111111-0000-0000-0000-000000000003','notification_outbox',:n_ql_a);
select verify.count_as('通知の分離','顧客Bの品質責任者に、顧客Aの通知が見えない','authenticated','11111111-0000-0000-0000-000000000007',$$notification_outbox where client_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,0);
select verify.count_as('通知の分離','顧客Bの品質責任者に見えるのは、顧客Bの品質責任者宛ての通知のみ','authenticated','11111111-0000-0000-0000-000000000007','notification_outbox',:n_ql_b);
select verify.count_as('通知の分離','操作者には、品質責任者・管理者宛ての通知が見えない','authenticated','11111111-0000-0000-0000-000000000005','notification_outbox',0);
select verify.count_as('通知の分離','管理者には、管理者宛ての通知（顧客A・B）が見える','authenticated','11111111-0000-0000-0000-000000000001','notification_outbox',:n_admin_client);
select verify.count_as('通知の分離','管理者宛ての通知は、品質責任者には見えない（同じ顧客でも）','authenticated','11111111-0000-0000-0000-000000000003',$$notification_outbox where target_role = 'admin'$$,0);
-- B. 整合の検査（制約・トリガー）
select verify.expect_error('通知の整合','scope=client で、顧客IDがない通知は作れない',$$insert into notification_outbox(kind,target_role,scope) values ('incident_opened','admin','client')$$,'chk_notification_scope');
select verify.expect_error('通知の整合','scope=global は、全社の種類のみ（incident_opened は不可）',$$insert into notification_outbox(kind,target_role,scope) values ('incident_opened','admin','global')$$,'chk_notification_scope');
select verify.expect_error('通知の整合','scope=personal は、宛先の人が必須',$$insert into notification_outbox(kind,scope) values ('handover_started','personal')$$,'chk_notification_scope');
select verify.expect_error('通知の整合','scope=unresolved に、顧客IDは付けられない',$$insert into notification_outbox(kind,target_role,scope,client_id) values ('incident_opened','admin','unresolved','aaaaaaaa-0000-0000-0000-000000000001')$$,'chk_notification_scope');
select verify.expect_error('通知の整合','参照先（事案A）と異なる顧客（B）の通知は作れない',format($f$insert into notification_outbox(kind,target_role,scope,client_id,ref_type,ref_id) values ('incident_opened','admin','client','bbbbbbbb-0000-0000-0000-000000000001','incident',%L)$f$,:'inc_a'),'does not match its reference');
select verify.expect_error('通知の整合','担当していない人（顧客Bの操作者）を、顧客Aの通知の宛先にできない',$$insert into notification_outbox(kind,target_staff,scope,client_id) values ('approval_warn','11111111-0000-0000-0000-000000000006','client','aaaaaaaa-0000-0000-0000-000000000001')$$,'not assigned to the client');
select verify.expect_ok('通知の整合','担当している人を、宛先にできる',$$insert into notification_outbox(kind,target_staff,scope,client_id) values ('approval_warn','11111111-0000-0000-0000-000000000003','client','aaaaaaaa-0000-0000-0000-000000000001')$$);
select verify.expect_error('通知の整合','通知の宛先・顧客・種類は、後から変更できない（送信済みの時刻のみ更新可）',format($f$update notification_outbox set client_id = 'bbbbbbbb-0000-0000-0000-000000000001' where ref_id = %L and target_role = 'admin'$f$,:'inc_a'),'immutable');
select verify.expect_ok('通知の整合','送信済みの時刻（sent_at）は、更新できる',format($f$update notification_outbox set sent_at = now() where ref_id = %L and target_role = 'admin'$f$,:'inc_a'));
-- C. 全社の通知（顧客に紐づかない）：管理者のみ
select verify.expect_true('通知の分離','（T06の削除で）バックアップ未確認の全社の通知が作られている',$$(select count(*) >= 1 from notification_outbox where scope = 'global' and kind = 'backup_attestation_due')$$);
select verify.expect_ok('通知の分離','全社の通知（backup_attestation_due）を作れる',$$insert into notification_outbox(kind,target_role,scope) values ('backup_attestation_due','admin','global')$$,true);
select count(*) as n_global from notification_outbox where scope = 'global' \gset
select verify.count_as('通知の分離','全社の通知（T06の削除で作られた、バックアップ未確認の通知を含む）は、管理者に見える','authenticated','11111111-0000-0000-0000-000000000001',$$notification_outbox where scope = 'global'$$,:n_global);
select verify.count_as('通知の分離','全社の通知は、品質責任者・操作者に見えない','authenticated','11111111-0000-0000-0000-000000000003',$$notification_outbox where scope = 'global'$$,0);
-- D. 既存データの移行：参照先から顧客が一意に決まるもののみ。他は保留（推測しない）。架空の旧形式（scope なし＝既定の unresolved）の行で検証
insert into notification_outbox(kind,target_role,ref_type,ref_id) values ('incident_opened','admin','incident',:'inc_a');
insert into notification_outbox(kind,target_role,ref_type,ref_id) values ('incident_opened','admin','incident',:'inc_b');
insert into notification_outbox(kind,target_role,ref_type,ref_id) values ('incident_opened','admin','incident',gen_random_uuid());
insert into notification_outbox(kind,target_role) values ('approval_warn','quality_lead');
insert into notification_outbox(kind,target_role,ref_type,ref_id) values ('review_warn','quality_lead','unknown_kind_x',gen_random_uuid());
select verify.count_as('通知の保留','（移行前）旧形式の5行は、保留（unresolved）として入る。顧客を推測しない','authenticated','11111111-0000-0000-0000-000000000001',$$notification_outbox where scope = 'unresolved'$$,5);
select verify.count_as('通知の保留','（移行前）保留の通知は、管理者以外には見えない（顧客Aの品質責任者）','authenticated','11111111-0000-0000-0000-000000000003',$$notification_outbox where scope = 'unresolved'$$,0);
select migrate_notifications_v63()::text as mig \gset
select verify.expect_true('通知の移行','移行：参照先から一意に決まる2件のみ移行し、3件は保留',format($f$%L::jsonb = '{"migrated": 2, "held": 3}'::jsonb$f$,:'mig'));
select verify.expect_true('通知の移行','移行した通知の顧客は、参照先（事案）の顧客と一致する（事案A・Bの管理者宛て通知：事案ごとに2件、すべて scope=client・顧客が一致）',$$(select count(*) = 4 and count(*) filter (where n.scope = 'client' and n.client_id = i.client_id) = 4 from notification_outbox n join incidents i on i.id = n.ref_id where n.ref_type = 'incident' and n.target_role = 'admin' and i.title in ('synthetic incident a','synthetic incident b'))$$);
select verify.expect_true('通知の移行','保留の3件は、顧客IDがない（推測していない）',$$(select count(*) = 3 from notification_outbox where scope = 'unresolved' and client_id is null)$$);
select verify.expect_true('通知の移行','保留の理由が記録される（参照先なし・参照先が見つからない・種類が不明）',$$(select string_agg(reason_code, ',' order by reason_code) = 'no_reference,reference_not_found,reference_type_unknown' from notification_unresolved)$$);
select verify.expect_true('通知の移行','移行は冪等（再実行しても、変わらない）',$$migrate_notifications_v63() = '{"migrated": 0, "held": 0}'::jsonb$$);
select verify.count_as('通知の保留','（移行後）保留の通知は、管理者のみに見える（3件）','authenticated','11111111-0000-0000-0000-000000000001',$$notification_outbox where scope = 'unresolved'$$,3);
select verify.count_as('通知の保留','（移行後）保留の通知は、品質責任者に見えない','authenticated','11111111-0000-0000-0000-000000000007',$$notification_outbox where scope = 'unresolved'$$,0);
select verify.count_as('通知の保留','保留の記録の表は、管理者のみ読める','authenticated','11111111-0000-0000-0000-000000000001','notification_unresolved',3);
select verify.count_as('通知の保留','保留の記録の表は、品質責任者には見えない','authenticated','11111111-0000-0000-0000-000000000003','notification_unresolved',0);
select verify.expect_error('通知の保留','保留の記録は、更新できない（追記専用）','update notification_unresolved set reason_code = ''no_reference''','append|mutat|not allowed|forbid');
select verify.leak_scan('通知の分離','（再走査）顧客Aの品質責任者から、顧客Bの行が見えない（新設の表を含む全表）','11111111-0000-0000-0000-000000000003','bbbbbbbb-0000-0000-0000-000000000001');
select verify.leak_scan('通知の分離','（再走査）顧客Bの品質責任者から、顧客Aの行が見えない（新設の表を含む全表）','11111111-0000-0000-0000-000000000007','aaaaaaaa-0000-0000-0000-000000000001');
