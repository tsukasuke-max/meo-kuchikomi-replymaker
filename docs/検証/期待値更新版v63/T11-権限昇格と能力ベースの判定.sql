-- 検証11（v6.2の追加）：権限昇格の防止（他の顧客の行への書き込み）、app_role() の固定判定の解消、能力ベースの判定（疑似定義による検証）
\pset format unaligned
\pset tuples_only on
-- A. 他の顧客の行への書き込み（DBの検査で拒否。RPCの実装前でも、DBが拒否することの確認）
select verify.as_user('11111111-0000-0000-0000-000000000007');
select verify.expect_error('権限昇格','顧客Bの品質責任者は、顧客Aの返信を承認できない','insert into approvals(client_id,draft_id,version_id,decision) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000e1'',''aaaaaaaa-0000-0000-0000-000000000524'',''approved'')','not allowed for this client');
select verify.expect_error('権限昇格','顧客Bの品質責任者は、顧客Aの返信を差し戻せない','insert into approvals(client_id,draft_id,version_id,decision,reason) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000e1'',''aaaaaaaa-0000-0000-0000-000000000524'',''rejected'',''wrong_content'')','not allowed for this client');
select verify.expect_error('権限昇格','顧客Bの品質責任者は、顧客Aの口コミの案件区分を変更できない','insert into case_classifications(client_id,review_id,review_revision_id,class,method,reason) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000c1'',''aaaaaaaa-0000-0000-0000-0000000000d1'',''normal'',''staff'',''lowered'')','not allowed for this client');
select verify.expect_error('権限昇格','顧客Bの品質責任者は、顧客Aの返信の判定を追加できない','insert into generation_judgments(client_id,draft_id,judgment,source) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000e1'',''normal_reply'',''quality_lead'')','not allowed for this client');
select verify.expect_error('権限昇格','顧客Bの品質責任者は、顧客Aのスタッフの不在を登録できない','insert into staff_availability(staff_id,kind,from_at,to_at,set_by) values (''11111111-0000-0000-0000-000000000003'',''other'',now(),now()+interval ''1 day'',''11111111-0000-0000-0000-000000000007'')','not allowed for this staff');
select verify.as_user('11111111-0000-0000-0000-000000000006');
select verify.expect_error('権限昇格','顧客Bの操作者は、顧客Aの口コミの「本文なし」を確認できない','insert into review_body_confirmations(client_id,review_revision_id,basis,confirmed_by) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000d1'',''gbp_console_original'',''11111111-0000-0000-0000-000000000006'')','not allowed for this client');
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_error('権限昇格','操作者は、承認できない（能力 approve_reply_quality がない）','insert into approvals(client_id,draft_id,version_id,decision) values (''aaaaaaaa-0000-0000-0000-000000000001'',''aaaaaaaa-0000-0000-0000-0000000000e1'',''aaaaaaaa-0000-0000-0000-000000000524'',''approved'')','quality lead only');
select verify.as_user('11111111-0000-0000-0000-000000000003');
select verify.expect_error('権限昇格','品質責任者は、削除を実行できない（能力 erasure_execute がない）','select execute_erasure(gen_random_uuid())','admin only');
select verify.as_user('');
-- B. app_role() の固定判定が、ポリシー・関数に残っていない
select verify.expect_true('能力ベース','ポリシーに、ロール名の固定判定（app_role() = ／ IN）が残っていない',$$(select count(*) = 0 from pg_policies where schemaname = 'public' and qual ~ 'app_role\(\) (= ANY|= ''|<> ''|IN)')$$);
select verify.expect_true('能力ベース','関数に、ロール名の固定判定が残っていない（ロールの名前付けの current_actor_kind と、app_role 自身を除く）',$$(select count(*) = 0 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname not in ('app_role','current_actor_kind') and p.prosrc ~* 'app_role\(\)\s*(is distinct from|not in|in\s*\(|=\s*''|is null|is not null)')$$);
-- C. 能力を剥奪すると、読めなくなる（能力ベースになっていることの確認）。剥奪の後、元に戻す
select verify.count_as('能力ベース','（剥奪前）品質責任者は、全社の設定値（policy_settings）を読める','authenticated','11111111-0000-0000-0000-000000000003','policy_settings',5);
delete from role_capabilities where role = 'quality_lead' and capability = 'candidate_view';
select verify.count_as('能力ベース','能力 candidate_view を剥奪すると、品質責任者は、全社の設定値を読めない','authenticated','11111111-0000-0000-0000-000000000003','policy_settings',0);
select verify.count_as('能力ベース','能力 candidate_view を剥奪すると、改善候補・回帰の表も読めない','authenticated','11111111-0000-0000-0000-000000000003','(select 1 from improvement_candidates union all select 1 from regression_runs union all select 1 from prompt_templates) x',0);
insert into role_capabilities(role, capability) values ('quality_lead','candidate_view');
select verify.count_as('能力ベース','（復元後）品質責任者は、再び読める','authenticated','11111111-0000-0000-0000-000000000003','policy_settings',5);
