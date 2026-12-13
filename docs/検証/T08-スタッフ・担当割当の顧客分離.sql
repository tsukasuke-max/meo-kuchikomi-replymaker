-- 検証8（v6.2の追加）：スタッフ情報・担当割当の顧客分離（疑似定義による検証。Supabaseでの確認ではない）。架空データのみ
\pset format unaligned
\pset tuples_only on
-- 準備（架空）：顧客Bの口コミ・返信、両顧客の事案、不在の登録、内部の設定値
select store_content('bbbbbbbb-0000-0000-0000-000000000001','review_body','架空の口コミ本文（顧客B）') as bbody \gset
insert into reviews(id,client_id,store_id,review_type) values ('bbbbbbbb-0000-0000-0000-0000000000c1','bbbbbbbb-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-0000000000b1','standard');
insert into review_revisions(id,client_id,review_id,revision_no,state,star,observed_via,body_state,body_content_id,body_digest,observed_by)
 values ('bbbbbbbb-0000-0000-0000-0000000000d1','bbbbbbbb-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-0000000000c1',1,'active',4,'manual_import','present',:'bbody','digest-synthetic-b','11111111-0000-0000-0000-000000000006');
insert into reply_drafts(id,client_id,store_id,review_id,based_on_revision_id,assignee)
 values ('bbbbbbbb-0000-0000-0000-0000000000e1','bbbbbbbb-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-0000000000b1','bbbbbbbb-0000-0000-0000-0000000000c1','bbbbbbbb-0000-0000-0000-0000000000d1','11111111-0000-0000-0000-000000000006');
insert into case_classifications(client_id,review_id,review_revision_id,class,method) values ('bbbbbbbb-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-0000000000c1','bbbbbbbb-0000-0000-0000-0000000000d1','normal','rule');
insert into generation_judgments(id,client_id,draft_id,judgment,source) values ('bbbbbbbb-0000-0000-0000-0000000000f1','bbbbbbbb-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-0000000000e1','normal_reply','rule');
select open_incident('bbbbbbbb-0000-0000-0000-000000000001','posted_text_diverged','critical','synthetic incident b','post_attempt',gen_random_uuid()) as inc_b \gset
select open_incident('aaaaaaaa-0000-0000-0000-000000000001','posted_text_diverged','critical','synthetic incident a','post_attempt',gen_random_uuid()) as inc_a \gset
select verify.as_user('11111111-0000-0000-0000-000000000001');
insert into staff_availability(staff_id,kind,from_at,to_at,set_by) values ('11111111-0000-0000-0000-000000000007','training',now()-interval '1 hour',now()+interval '1 day','11111111-0000-0000-0000-000000000001');
insert into policy_settings(key,value,reason) values ('test.internal_setting','1','synthetic_test_value');
select verify.as_user('');

-- A. スタッフ表（本人・同じ顧客の同僚・管理者のみ。管理者は全員）
select verify.count_as('スタッフの分離','顧客Aの品質責任者：顧客Bのスタッフ（操作者B・品質責任者B）は見えない','authenticated','11111111-0000-0000-0000-000000000003',$$staff where id in ('11111111-0000-0000-0000-000000000006','11111111-0000-0000-0000-000000000007')$$,0);
select verify.count_as('スタッフの分離','顧客Aの品質責任者：見えるのは、本人・同じ顧客の同僚2人・管理者2人の5人','authenticated','11111111-0000-0000-0000-000000000003','staff',5);
select verify.count_as('スタッフの分離','顧客Aの操作者：顧客Bのスタッフは見えない','authenticated','11111111-0000-0000-0000-000000000005',$$staff where id in ('11111111-0000-0000-0000-000000000006','11111111-0000-0000-0000-000000000007')$$,0);
select verify.count_as('スタッフの分離','顧客Bの操作者：顧客Aの操作者・品質責任者は見えない（管理者は見える）','authenticated','11111111-0000-0000-0000-000000000006',$$staff where id in ('11111111-0000-0000-0000-000000000003','11111111-0000-0000-0000-000000000004','11111111-0000-0000-0000-000000000005')$$,0);
select verify.count_as('スタッフの分離','例外①：管理者（2人）は、全スタッフから見える（連絡先）','authenticated','11111111-0000-0000-0000-000000000006',$$staff where role = 'admin'$$,2);
select verify.count_as('スタッフの分離','管理者は、全スタッフ（7人）を読める','authenticated','11111111-0000-0000-0000-000000000001','staff',7);
select verify.error_as('スタッフの分離','person_ref（内部の識別子）は、利用者には読めない（品質責任者）','authenticated','11111111-0000-0000-0000-000000000003','select person_ref from staff','permission denied');
select verify.error_as('スタッフの分離','person_ref は、管理者にも API からは読めない（service_role のみ）','authenticated','11111111-0000-0000-0000-000000000001','select person_ref from staff','permission denied');
-- B. 担当割当
select verify.count_as('担当割当の分離','顧客Aの品質責任者：割当は顧客Aの3件のみ','authenticated','11111111-0000-0000-0000-000000000003','staff_assignments',3);
select verify.count_as('担当割当の分離','顧客Aの品質責任者：顧客Bの割当は見えない','authenticated','11111111-0000-0000-0000-000000000003',$$staff_assignments where client_id = 'bbbbbbbb-0000-0000-0000-000000000001'$$,0);
select verify.count_as('担当割当の分離','顧客Bの操作者：割当は顧客Bの2件のみ','authenticated','11111111-0000-0000-0000-000000000006','staff_assignments',2);
select verify.count_as('担当割当の分離','管理者：全ての割当（5件）','authenticated','11111111-0000-0000-0000-000000000001','staff_assignments',5);
-- C. 不在の登録
select verify.count_as('スタッフの分離','顧客Aの品質責任者：顧客Bのスタッフの不在の登録は見えない','authenticated','11111111-0000-0000-0000-000000000003','staff_availability',0);
select verify.count_as('スタッフの分離','顧客Bの品質責任者（本人）：自分の不在の登録は見える','authenticated','11111111-0000-0000-0000-000000000007','staff_availability',1);
-- D. 表示用ビュー（人数の表示が、分離後も正しい）
select verify.count_as('スタッフの分離','v_lead_coverage：顧客Aの品質責任者には、顧客Aの行のみ','authenticated','11111111-0000-0000-0000-000000000003','v_lead_coverage',1);
select verify.count_as('スタッフの分離','v_lead_coverage：顧客Aの割当済みの品質責任者は2人と表示（分離で減らない）','authenticated','11111111-0000-0000-0000-000000000003','v_lead_coverage where assigned_leads = 2',1);
