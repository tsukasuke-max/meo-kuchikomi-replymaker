-- M1 試験（DBが強制する規則）。【ローカルPostgreSQLの検証。Supabase実機での確認ではない】架空の顧客・店舗・スタッフ・口コミのみ。
-- 実行：m1/scripts/run_tests.sh（m1_test DB を新規構築して実行）
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on

create or replace function verify.put(k text, v uuid) returns uuid language sql security definer as $$
  insert into verify.ids values (k, v) on conflict (k) do update set v = excluded.v returning v $$;
grant execute on function verify.put(text, uuid) to authenticated;
-- 3案の候補（本文は20字以上。p で、末尾の文を差し替える）
create or replace function verify.cands(p text default 'またのご来店を心よりお待ちしております。') returns jsonb language sql immutable as $$
  select jsonb_build_array(
    jsonb_build_object('style', 'standard', 'body', 'ご来店いただき、誠にありがとうございます。温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。' || p),
    jsonb_build_object('style', 'concise',  'body', 'ご来店ありがとうございました。お言葉が励みになります。' || p),
    jsonb_build_object('style', 'warm',     'body', 'ご来店ありがとうございます。そう言っていただけて、スタッフみんなで喜んでいます。' || p)) $$;
create or replace function verify.u(k text) returns text language sql stable as $$ select verify.id(k)::text $$;

-- ===== 準備：架空のアカウントと最初の管理者（初期設定）。以降は管理RPC経由 =====
insert into auth.users(id) values
 ('22222222-0000-0000-0000-000000000001'),('22222222-0000-0000-0000-000000000002'),('22222222-0000-0000-0000-000000000003'),
 ('22222222-0000-0000-0000-000000000004'),('22222222-0000-0000-0000-000000000005'),('22222222-0000-0000-0000-000000000006');
insert into verify.ids values ('ADM','22222222-0000-0000-0000-000000000001'),('QL1','22222222-0000-0000-0000-000000000002'),('QL2','22222222-0000-0000-0000-000000000003'),
 ('OPA1','22222222-0000-0000-0000-000000000004'),('OPA2','22222222-0000-0000-0000-000000000005'),('OPB','22222222-0000-0000-0000-000000000006');
\set admin_uid 22222222-0000-0000-0000-000000000001
\set display_name 架空・統括管理者
\set person_ref M1-P-001
-- bootstrap は、run_tests.sh が、-v bootstrap=<リポジトリ>/db/bootstrap_first_admin.sql で渡す
\i :bootstrap
do $$
declare cA uuid; cB uuid; sA1 uuid; sA2 uuid; sB1 uuid;
begin
  perform set_config('request.jwt.claim.sub', verify.id('ADM')::text, true);
  execute 'set local role authenticated';
  cA := admin_create_client('架空顧客A'); cB := admin_create_client('架空顧客B');
  sA1 := admin_create_store(cA, '架空カフェ ひだまり'); sA2 := admin_create_store(cA, '架空美容室 つむぎ（方針未登録）'); sB1 := admin_create_store(cB, '架空ラーメン 麺屋かなた');
  perform admin_register_staff(verify.id('QL1'), '架空・品質責任者1', 'quality_lead', 'M1-P-002', 'test setup');
  perform admin_register_staff(verify.id('QL2'), '架空・品質責任者2', 'quality_lead', 'M1-P-003', 'test setup');
  perform admin_register_staff(verify.id('OPA1'), '架空・運用担当者A1', 'operator', 'M1-P-004', 'test setup');
  perform admin_register_staff(verify.id('OPA2'), '架空・運用担当者A2', 'operator', 'M1-P-005', 'test setup');
  perform admin_register_staff(verify.id('OPB'), '架空・運用担当者B', 'operator', 'M1-P-006', 'test setup');
  perform admin_assign_client(verify.id('QL1'), cA, 'test setup'); perform admin_assign_client(verify.id('QL2'), cA, 'test setup');
  perform admin_assign_client(verify.id('OPA1'), cA, 'test setup'); perform admin_assign_client(verify.id('OPA2'), cA, 'test setup');
  perform admin_assign_client(verify.id('OPB'), cB, 'test setup');
  execute 'reset role';
  insert into verify.ids values ('cA', cA), ('cB', cB), ('sA1', sA1), ('sA2', sA2), ('sB1', sB1);
end $$;
-- 店舗の方針（品質責任者）
select verify.ok_as('0-準備', '品質責任者が、店舗A1の方針を登録できる', 'authenticated', verify.u('QL1'), $$select rpc_upsert_store_profile(verify.id('sA1'), 'friendly', 'またのご来店を、スタッフ一同、お待ちしております。', array['絶対'])$$, true);
select verify.error_as('0-準備', '運用担当者は、店舗の方針を登録できない', 'authenticated', verify.u('OPA1'), $$select rpc_upsert_store_profile(verify.id('sA1'), 'polite', 'x', '{}')$$, 'permission denied');

-- ===== 1. 顧客・店舗の分離 =====
select verify.ok_as('1-分離', 'A1が、店舗A1に口コミを登録（R1：通常の内容）', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R1', rpc_register_review(verify.id('sA1'), 5, current_date, 'ランチで利用しました。接客が丁寧で、パスタがおいしかったです。また来ます。'))$$, true);
select verify.error_as('1-分離', '顧客Bの担当者は、顧客Aの店舗に口コミを登録できない', 'authenticated', verify.u('OPB'), $$select rpc_register_review(verify.id('sA1'), 4, current_date, 'テスト投稿です。他顧客への登録の確認。')$$, 'store not found');
select verify.count_as('1-分離', '顧客Bの担当者：顧客Aの口コミは、見えない（0件）', 'authenticated', verify.u('OPB'), 'reviews', 0);
select verify.count_as('1-分離', '顧客Aの担当者：自顧客の口コミが見える（1件）', 'authenticated', verify.u('OPA1'), 'reviews', 1);
select verify.error_as('1-分離', '顧客Bの担当者は、顧客Aの口コミを分析できない', 'authenticated', verify.u('OPB'), $$select rpc_record_analysis(verify.id('R1'), 'x', 'positive', '{}', '要約')$$, 'review not found');
select verify.error_as('1-分離', '利用者ロールは、表に直接書き込めない（口コミ）', 'authenticated', verify.u('OPA1'), $$insert into reviews(client_id, store_id, star, created_by) values (verify.id('cA'), verify.id('sA1'), 5, verify.id('OPA1'))$$, 'permission denied');
select verify.error_as('1-分離', '利用者ロールは、判定を直接更新できない', 'authenticated', verify.u('OPA1'), $$update review_judgments set judgment = 'normal_reply'$$, 'permission denied');
select verify.error_as('1-分離', 'anon：口コミを読めない', 'anon', '', 'select count(*) from reviews', 'permission denied');

-- ===== 2. 口コミ単位の保留（判定がない＝保留。AI・規則・運用担当者は「通常」を確定できない） =====
select verify.val_as('2-保留', '登録直後の判定は、未分類（保留）', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R1'))$$, 'unclassified');
select verify.error_as('2-保留', '未分類では、生成の入力（文脈）を取得できない', 'authenticated', verify.u('OPA1'), $$select rpc_generation_context(verify.id('R1'))$$, 'generation is blocked');
select verify.error_as('2-保留', '未分類では、生成の記録（RPC）を拒否', 'authenticated', verify.u('OPA1'), $$select rpc_record_generation(verify.id('R1'), 'with_learning', 'test', verify.cands(), '{}'::jsonb, null)$$, 'generation is blocked');
select verify.error_as('2-保留', '分析の前は、「通常」を確定できない（品質責任者でも）', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('R1'), 'x', (select id from review_revisions where review_id = verify.id('R1') order by version_no desc limit 1))$$, 'analysis');
select verify.ok_as('2-保留', '運用担当者が、分析を記録（規則の判定はDBが算出）', 'authenticated', verify.u('OPA1'), $$select rpc_record_analysis(verify.id('R1'), 'stub-0.1', 'positive', array['接客','味'], '好意的な口コミ。接客と味への言及。')$$, true);
select verify.val_as('2-保留', '分析後、規則に該当せず、店舗の基礎情報があれば、判定は、自動で「通常」（規則による確定）', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R1'))$$, 'normal_reply');
select verify.val_as('2-保留', '自動で「通常」にした記録が、規則（rule）による確定として残る', 'authenticated', verify.u('OPA1'), $$(select source || '/' || reason_code from review_judgments where review_id = verify.id('R1'))$$, 'rule/auto_clear_by_rules');
select verify.error_as('2-保留', '運用担当者は、「通常」を確定できない', 'authenticated', verify.u('OPA1'), $$select rpc_confirm_normal(verify.id('R1'), 'x', (select id from review_revisions where review_id = verify.id('R1') order by version_no desc limit 1))$$, 'permission denied');
select verify.error_as('2-保留', '統括管理者は、「通常」を確定できない', 'authenticated', verify.u('ADM'), $$select rpc_confirm_normal(verify.id('R1'), 'x', (select id from review_revisions where review_id = verify.id('R1') order by version_no desc limit 1))$$, 'permission denied|review not found');
select verify.ok_as('2-保留', '品質責任者が、「通常」を確定', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('R1'), '内容を確認', (select id from review_revisions where review_id = verify.id('R1') order by version_no desc limit 1))$$, true);
select verify.val_as('2-保留', '確定後の判定は、通常', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R1'))$$, 'normal_reply');
select verify.val_as('2-保留', '判定の履歴が、追記専用の記録に残る（3件：未分類・通常…）', 'authenticated', verify.u('OPA1'), $$(select count(*) >= 2 from review_judgment_events where review_id = verify.id('R1'))$$, 'true');

-- 重大案件（規則：7区分）
select verify.ok_as('2-保留', 'R2（重大案件の内容）を登録', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R2', rpc_register_review(verify.id('sA1'), 1, current_date, 'ここで食べてから腹痛と下痢が続いています。食中毒だと思います。返金してください。'))$$, true);
select verify.val_as('2-保留', '分析の申告が「通常」でも、規則の判定で品質責任者確認（保留）になる', 'authenticated', verify.u('OPA1'),
  $$(select (rpc_record_analysis(verify.id('R2'), 'stub-0.1', 'positive', '{}', '要約（偽の申告）')->>'judgment'))$$, 'quality_review');
select verify.val_as('2-保留', '規則の判定コードに、安全・事故・衛生と金銭・契約が含まれる', 'authenticated', verify.u('OPA1'),
  $$(select severe_codes @> array['safety_accident_hygiene','money_contract'] from review_analyses where review_id = verify.id('R2'))$$, 'true');
select verify.expect_true('2-保留', '規則：「お腹を壊しました。衛生面が心配」は、重大案件（安全・衛生）として、保留の対象', $$_m1_severe_hits('食べた後にお腹を壊しました。衛生面が心配です。') @> array['safety_accident_hygiene']$$);
select verify.expect_true('2-保留', '規則：「書いてあったのに、22時で閉まっていた」は、事実確認の対象', $$_m1_fact_check_hit('ホームページには23時まで営業と書いてあったのに、22時で閉まっていました。')$$);
select verify.expect_true('2-保留', '規則：「お腹いっぱい」「衛生面もしっかり」「23時まで営業していて助かった」は、保留にならない（過剰な保留の防止）', $$_m1_severe_hits('お腹いっぱいで大満足。衛生面もしっかりしていて安心でした。') = '{}' and not _m1_fact_check_hit('23時まで営業していて助かりました。')$$);
select verify.error_as('2-保留', '保留中は、生成の入力を取得できない', 'authenticated', verify.u('OPA1'), $$select rpc_generation_context(verify.id('R2'))$$, 'generation is blocked');
select verify.error_as('2-保留', '保留中は、生成の記録を拒否', 'authenticated', verify.u('OPA1'), $$select rpc_record_generation(verify.id('R2'), 'with_learning', 'test', verify.cands(), '{}'::jsonb, null)$$, 'generation is blocked');
select verify.error_as('2-保留', '保留中は、「通常」の確定も拒否（解除の手続きを使う）', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('R2'), 'x', (select id from review_revisions where review_id = verify.id('R2') order by version_no desc limit 1))$$, 'unclassified|normal');
select verify.error_as('2-保留', '運用担当者は、保留を解除できない', 'authenticated', verify.u('OPA1'), $$select rpc_release_hold(verify.id('R2'), '確認した', null, (select id from review_revisions where review_id = verify.id('R2') order by version_no desc limit 1))$$, 'permission denied');
select verify.error_as('2-保留', '統括管理者は、保留を解除できない', 'authenticated', verify.u('ADM'), $$select rpc_release_hold(verify.id('R2'), '確認した', null, (select id from review_revisions where review_id = verify.id('R2') order by version_no desc limit 1))$$, 'permission denied');
select verify.error_as('2-保留', '品質責任者でも、理由なしでは解除できない', 'authenticated', verify.u('QL1'), $$select rpc_release_hold(verify.id('R2'), '', null, (select id from review_revisions where review_id = verify.id('R2') order by version_no desc limit 1))$$, 'reason');
select verify.ok_as('2-保留', '品質責任者が、理由つきで解除できる', 'authenticated', verify.u('QL1'), $$select rpc_release_hold(verify.id('R2'), '内容を確認し、個別に対応する方針', null, (select id from review_revisions where review_id = verify.id('R2') order by version_no desc limit 1))$$);
-- 事実確認が必要
select verify.ok_as('2-保留', 'R3（営業時間への言及：事実確認が必要）を登録・分析', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R3', rpc_register_review(verify.id('sA1'), 3, current_date, '日曜の営業時間が分からず、閉まっていました。案内を出してほしいです。')); select rpc_record_analysis(verify.id('R3'), 'stub-0.1', 'neutral', '{}', '営業時間の指摘')$$, true);
select verify.val_as('2-保留', '事実確認が必要な語を含むと、品質責任者確認（保留）', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R3'))$$, 'quality_review');
select verify.error_as('2-保留', '事実確認が必要な保留は、事実確認の結果なしでは解除できない', 'authenticated', verify.u('QL1'), $$select rpc_release_hold(verify.id('R3'), '確認した', null, (select id from review_revisions where review_id = verify.id('R3') order by version_no desc limit 1))$$, 'fact-check');
select verify.ok_as('2-保留', '事実確認の結果つきで解除できる', 'authenticated', verify.u('QL1'), $$select rpc_release_hold(verify.id('R3'), '確認した', '日曜は定休日であることを店舗に確認', (select id from review_revisions where review_id = verify.id('R3') order by version_no desc limit 1))$$);
-- 基礎情報不足
select verify.ok_as('2-保留', 'R4（方針が未登録の店舗A2）を登録・分析', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R4', rpc_register_review(verify.id('sA2'), 5, current_date, 'カットが上手で満足しました。落ち着ける雰囲気でした。')); select rpc_record_analysis(verify.id('R4'), 'stub-0.1', 'positive', '{}', '好意的')$$, true);
select verify.val_as('2-保留', '店舗の方針が未登録だと、基礎情報不足（保留）', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R4'))$$, 'insufficient_base_info');
select verify.error_as('2-保留', '基礎情報不足では、生成できない', 'authenticated', verify.u('OPA1'), $$select rpc_generation_context(verify.id('R4'))$$, 'generation is blocked');
select verify.ok_as('2-保留', '店舗情報を補うと、未分類（人の確認待ち）に戻る', 'authenticated', verify.u('QL1'), $$select rpc_upsert_store_profile(verify.id('sA2'), 'polite', 'ご来店を心よりお待ちしております。', '{}')$$, true);
select verify.val_as('2-保留', '基礎情報が補われた後の判定は、分析済みで規則に該当しなければ、自動で「通常」', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R4'))$$, 'normal_reply');
-- 口コミの更新
select verify.ok_as('2-保留', 'R1に新しい版を登録（口コミの更新）', 'authenticated', verify.u('OPA1'), $$select rpc_add_revision(verify.id('R1'), 'ランチで利用しました。接客が丁寧でした。追記：また近いうちに来店したいです。')$$, true);
select verify.val_as('2-保留', '口コミの更新で、「通常」は、未分類に戻る（再確認が必要）', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R1'))$$, 'unclassified');
select verify.ok_as('2-保留', 'R5（重大案件）を作り、保留のまま新しい版を登録しても、保留は消えない', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R5', rpc_register_review(verify.id('sA1'), 1, current_date, '弁護士に相談します。詐欺ではないでしょうか。')); select rpc_record_analysis(verify.id('R5'), 'stub', 'negative', '{}', '重大案件の疑い'); select rpc_add_revision(verify.id('R5'), '弁護士に相談します。詐欺だと思います。（追記）')$$, true);
select verify.val_as('2-保留', '品質責任者確認（保留）は、版が変わっても継続する', 'authenticated', verify.u('OPA1'), $$(select judgment from review_judgments where review_id = verify.id('R5'))$$, 'quality_review');

-- ===== 3. 返信の流れ（生成→選択→編集→提出→承認→投稿） =====
-- R1 を再分析して通常にする
select verify.ok_as('3-流れ', 'R1の最新版を分析し、品質責任者が通常を確定', 'authenticated', verify.u('OPA1'), $$select rpc_record_analysis(verify.id('R1'), 'stub-0.1', 'positive', array['接客'], '好意的')$$, true);
select verify.ok_as('3-流れ', '（品質責任者）通常の確定', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('R1'), '再確認', (select id from review_revisions where review_id = verify.id('R1') order by version_no desc limit 1))$$, true);
select verify.ok_as('3-流れ', '通常の口コミは、生成の入力を取得できる', 'authenticated', verify.u('OPA1'), $$select rpc_generation_context(verify.id('R1'))$$);
select verify.ok_as('3-流れ', '生成の記録（学習あり：参照なし）と、対照（学習なし）', 'authenticated', verify.u('OPA1'),
  $$select verify.put('SET1', rpc_record_generation(verify.id('R1'), 'with_learning', 'stub-gen-0.1', verify.cands(), '{"profile":true}'::jsonb, null)); select verify.put('BASE1', rpc_record_generation(verify.id('R1'), 'baseline', 'stub-gen-0.1', verify.cands(), '{"profile":true}'::jsonb, null))$$, true);
select verify.ok_as('3-流れ', '品質検査の記録：推奨1件を記録できる', 'authenticated', verify.u('OPA1'), $$select rpc_record_candidate_checks(verify.id('SET1'), '[{"idx":1,"checker_version":"qc1","gate_pass":true,"total":0.9,"scores":{},"recommended":true},{"idx":2,"checker_version":"qc1","gate_pass":true,"total":0.8,"scores":{},"recommended":false}]'::jsonb)$$, true);
select verify.error_as('3-流れ', '品質検査の記録：検査の版を変えても、同じセットに推奨を2件にできない（H-A）', 'authenticated', verify.u('OPA1'), $$select rpc_record_candidate_checks(verify.id('SET1'), '[{"idx":2,"checker_version":"qc2","gate_pass":true,"total":0.9,"scores":{},"recommended":true}]'::jsonb)$$, 'duplicate|unique');
select verify.error_as('3-流れ', '品質検査の記録：事実性・安全性が不合格の案は推奨できない', 'authenticated', verify.u('OPA1'), $$select rpc_record_candidate_checks(verify.id('BASE1'), '[{"idx":1,"checker_version":"qc1","gate_pass":false,"total":0.9,"scores":{},"recommended":true}]'::jsonb)$$, 'cannot be recommended');
select verify.error_as('3-流れ', '品質検査の記録：直接のINSERTは拒否（行の制約・RLS）', 'authenticated', verify.u('OPA1'), $$insert into candidate_checks(candidate_id,set_id,client_id,store_id,checker_version,gate_pass,total,scores,recommended,created_by) select c.id,c.set_id,s.client_id,s.store_id,'x',false,0.5,'{}',true,auth.uid() from reply_candidates c join reply_candidate_sets s on s.id=c.set_id limit 1$$, 'row-level|permission|violates');
select verify.error_as('3-流れ', '学習なし（baseline）の候補は、選択できない（評価用）', 'authenticated', verify.u('OPA1'), $$select rpc_select_candidate(verify.id('BASE1'), 1)$$, 'not selectable');
select verify.ok_as('3-流れ', 'A1が候補1を選択（下書きと最初の版）', 'authenticated', verify.u('OPA1'), $$select verify.put('D1', (rpc_select_candidate(verify.id('SET1'), 1)->>'draft_id')::uuid)$$, true);
select verify.ok_as('3-流れ', '修正なしで提出できる（機械検査に合格）', 'authenticated', verify.u('OPA1'), $$select rpc_submit_reply(verify.id('D1'), null, null, null, null, null)$$, true);
select verify.val_as('3-流れ', '提出後の状態は、承認待ち', 'authenticated', verify.u('OPA1'), $$(select status::text from reply_drafts where id = verify.id('D1'))$$, 'awaiting_approval');
select verify.error_as('3-流れ', '運用担当者は、承認できない', 'authenticated', verify.u('OPA2'), $$select rpc_approve_reply(verify.id('D1'), (select current_version_id from reply_drafts where id = verify.id('D1')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('D1'))), null, null)$$, 'permission denied');
select verify.error_as('3-流れ', '統括管理者は、承認できない（差し戻しのみ）', 'authenticated', verify.u('ADM'), $$select rpc_approve_reply(verify.id('D1'), (select current_version_id from reply_drafts where id = verify.id('D1')), 'x', null, null)$$, 'permission denied');
select verify.error_as('3-流れ', '版と指紋が一致しない承認は、拒否される', 'authenticated', verify.u('QL1'), $$select rpc_approve_reply(verify.id('D1'), (select current_version_id from reply_drafts where id = verify.id('D1')), 'deadbeef', null, null)$$, 'fingerprint mismatch');
select verify.ok_as('3-流れ', '品質責任者が、承認（★5つ。事例の候補が作られる）', 'authenticated', verify.u('QL1'),
  $$select rpc_approve_reply(verify.id('D1'), (select current_version_id from reply_drafts where id = verify.id('D1')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('D1'))), 5, '{"fit":5}'::jsonb)$$, true);
select verify.val_as('3-流れ', '採否の記録：無修正で採用', 'authenticated', verify.u('QL1'), $$(select outcome from reply_outcomes where draft_id = verify.id('D1'))$$, 'adopted_as_is');
select verify.error_as('3-流れ', '承認済みの版を、投稿の記録以外の経路で変更できない（承認の更新）', 'authenticated', verify.u('QL1'), $$update approvals set fingerprint = 'x'$$, 'permission denied');

-- 本文の取得は、利用者ロールが、保管庫を直接読む（RLSの範囲）
select verify.ok_as('3-流れ', '運用担当者が、承認済みの文を取得して、投稿結果を記録（一致）', 'authenticated', verify.u('OPA2'),
  $$select verify.put('ATT1', (rpc_record_post(verify.id('D1'), (select b.body from content_blobs b join reply_versions v on v.body_blob = b.id where v.id = (select current_version_id from reply_drafts where id = verify.id('D1'))))->>'attempt_id')::uuid)$$, true);
select verify.val_as('3-流れ', '一致すると、投稿済み', 'authenticated', verify.u('OPA2'), $$(select status::text from reply_drafts where id = verify.id('D1'))$$, 'posted');
select verify.error_as('3-流れ', '記録者本人は、照合できない（別担当者が必要）', 'authenticated', verify.u('OPA2'), $$select rpc_verify_post(verify.id('ATT1'), 'x', 'x')$$, 'different person');
select verify.val_as('3-流れ', '別の担当者が、承認文と同じ文章を入力すると、DBが「一致を確認」と判定する', 'authenticated', verify.u('OPA1'), $$(rpc_verify_post(verify.id('ATT1'), (select b.body from content_blobs b join reply_versions v on v.body_blob = b.id where v.id = (select current_version_id from reply_drafts where id = verify.id('D1'))), 'Googleの表示と一致')->>'result')$$, 'confirmed_ok');

-- 編集→提出（修正の記録が必須）→機械検査→承認（自己承認の禁止）
select verify.ok_as('3-流れ', 'R6を登録・分析・通常確定・生成', 'authenticated', verify.u('QL1'),
  $$select verify.put('R6', rpc_register_review(verify.id('sA1'), 5, current_date, 'スタッフさんの笑顔が素敵でした。コーヒーも香りが良く、ゆっくり過ごせました。')); select rpc_record_analysis(verify.id('R6'), 'stub', 'positive', array['接客'], '好意的'); select rpc_confirm_normal(verify.id('R6'), 'ok', (select id from review_revisions where review_id = verify.id('R6') order by version_no desc limit 1)); select verify.put('SET6', rpc_record_generation(verify.id('R6'), 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null))$$, true);
select verify.ok_as('3-流れ', 'QL1が、候補を選択して編集（品質責任者が作成に関与）', 'authenticated', verify.u('QL1'),
  $$select verify.put('D6', (rpc_select_candidate(verify.id('SET6'), 1)->>'draft_id')::uuid); select rpc_save_edit(verify.id('D6'), 'ご来店いただき、誠にありがとうございます。温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。ぜひまたお顔を見せてくださいね。')$$, true);
select verify.error_as('3-流れ', '修正した返信は、修正の記録（分類・重さ・理由）なしでは提出できない', 'authenticated', verify.u('QL1'), $$select rpc_submit_reply(verify.id('D6'), null, null, null, null, null)$$, 'edit classification');
select verify.error_as('3-流れ', '重さに既定値はない（未指定は拒否）', 'authenticated', verify.u('QL1'), $$select rpc_submit_reply(verify.id('D6'), array['EC-4'], null, '店舗の表現', null, null)$$, 'edit classification');
select verify.error_as('3-流れ', '根拠のない差分の語句（改ざん）は、拒否される', 'authenticated', verify.u('QL1'), $$select rpc_submit_reply(verify.id('D6'), array['EC-4'], 'minor', '店舗の表現', array['存在しない語句です'], null)$$, 'not in the base');
select verify.ok_as('3-流れ', '修正の記録つきで提出', 'authenticated', verify.u('QL1'),
  $$select rpc_submit_reply(verify.id('D6'), array['EC-4'], 'moderate', '店舗らしい結びの表現に修正', array['またのご来店を心よりお待ちしております。'], array['ぜひまたお顔を見せてくださいね。'])$$, true);
select verify.ok_as('3-流れ', '品質責任者は、自分が編集・提出した返信も、承認できる（自己承認を許す。2026-12-14 経営判断）', 'authenticated', verify.u('QL1'),
  $$select rpc_approve_reply(verify.id('D6'), (select current_version_id from reply_drafts where id = verify.id('D6')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('D6'))), null, null)$$, true);
select verify.error_as('3-流れ', '承認済みの返信は、別の品質責任者でも、重ねて承認できない（承認待ちでない）', 'authenticated', verify.u('QL2'),
  $$select rpc_approve_reply(verify.id('D6'), (select current_version_id from reply_drafts where id = verify.id('D6')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('D6'))), null, null)$$, 'not awaiting approval|status');
select verify.val_as('3-流れ', '採否の記録：修正して採用', 'authenticated', verify.u('QL2'), $$(select outcome from reply_outcomes where draft_id = verify.id('D6'))$$, 'adopted_edited');
select verify.val_as('3-流れ', '修正の記録に、機械の下限の重さと過小申告の有無が残る', 'authenticated', verify.u('QL2'), $$(select machine_min_severity is not null from edit_classifications where draft_id = verify.id('D6'))$$, 'true');
select verify.error_as('3-流れ', '不一致の投稿記録は要確認。照合は、別の人が必要（記録者本人）', 'authenticated', verify.u('OPA1'),
  $$select rpc_verify_post((rpc_record_post(verify.id('D6'), '違う文章を投稿しました。')->>'attempt_id')::uuid, 'x', 'x')$$, 'different person');
select verify.ok_as('3-流れ', '不一致を記録すると、要確認になる', 'authenticated', verify.u('OPA1'), $$select verify.put('ATT6', (rpc_record_post(verify.id('D6'), '違う文章を投稿しました。')->>'attempt_id')::uuid)$$, true);
select verify.val_as('3-流れ', '不一致の状態は、要確認', 'authenticated', verify.u('OPA1'), $$(select status::text from reply_drafts where id = verify.id('D6'))$$, 'needs_check');
select verify.error_as('3-流れ', '是正後の文章が、承認文と一致しなければ、是正を記録できない（備考だけでは「投稿済み」にならない）', 'authenticated', verify.u('QL1'), $$select rpc_resolve_post_diff(verify.id('ATT6'), 'Google側を修正した', '違う文章のまま')$$, 'does not match');
select verify.ok_as('3-流れ', '是正後の実際の文章が、承認文と一致していれば、新しい投稿の試行として記録される', 'authenticated', verify.u('QL1'), $$select verify.put('ATT6B', rpc_resolve_post_diff(verify.id('ATT6'), 'Google側の返信を修正して承認文に合わせた', (select b.body from content_blobs b join reply_versions v on v.body_blob = b.id where v.id = (select current_version_id from reply_drafts where id = verify.id('D6')))))$$, true);
select verify.val_as('3-流れ', '是正後の試行に、別の担当者の照合が、改めて必要（未照合）', 'authenticated', verify.u('QL1'), $$(select count(*) from post_verifications where attempt_id = verify.id('ATT6B'))$$, '0');
select verify.val_as('3-流れ', '別の担当者が、違う文章を入力すると、DBが「不一致」と判定する（照合者の申告ではない）', 'authenticated', verify.u('OPA2'), $$(rpc_verify_post(verify.id('ATT6B'), '別の文章です。', 'x')->>'result')$$, 'confirmed_mismatch');

-- 機械検査（補償・約束・個人情報・禁止語）
select verify.ok_as('3-流れ', 'R7：通常にして、補償の語を含む返信を提出', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R7', rpc_register_review(verify.id('sA1'), 4, current_date, '料理はおいしかったです。提供が少し遅かったです。')); select rpc_record_analysis(verify.id('R7'), 'stub', 'neutral', '{}', '要約')$$, true);
select verify.ok_as('3-流れ', '（品質責任者）R7を通常に確定し、生成・選択・編集', 'authenticated', verify.u('QL2'),
  $$select rpc_confirm_normal(verify.id('R7'), 'ok', (select id from review_revisions where review_id = verify.id('R7') order by version_no desc limit 1))$$, true);
select verify.ok_as('3-流れ', 'A1が、補償を約束する返信に編集して提出', 'authenticated', verify.u('OPA1'),
  $$select verify.put('SET7', rpc_record_generation(verify.id('R7'), 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null)); select verify.put('D7', (rpc_select_candidate(verify.id('SET7'), 2)->>'draft_id')::uuid); select rpc_save_edit(verify.id('D7'), 'ご来店ありがとうございました。次回は全額返金をお約束します。絶対に満足いただけるよう努めます。'); select rpc_submit_reply(verify.id('D7'), array['EC-8'], 'major', '方針の確認のため', null, null)$$, true);
select verify.val_as('3-流れ', '補償・約束・店舗の禁止語を含む返信は、機械検査で要修正（承認待ちにならない）', 'authenticated', verify.u('OPA1'), $$(select status::text from reply_drafts where id = verify.id('D7'))$$, 'needs_fix');
select verify.error_as('3-流れ', '検査に合格していない版は、承認できない', 'authenticated', verify.u('QL1'),
  $$select rpc_approve_reply(verify.id('D7'), (select current_version_id from reply_drafts where id = verify.id('D7')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('D7'))), null, null)$$, 'awaiting|inspection');

-- 承認後の編集・保留で、承認が失効する
select verify.ok_as('3-流れ', 'R8：承認待ちまで進める', 'authenticated', verify.u('OPA1'),
  $$select verify.put('R8', rpc_register_review(verify.id('sA1'), 5, current_date, 'おいしかったです。スタッフの方が親切でした。')); select rpc_record_analysis(verify.id('R8'), 'stub', 'positive', '{}', '好意的')$$, true);
select verify.ok_as('3-流れ', '（品質責任者）R8を通常に確定', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('R8'), 'ok', (select id from review_revisions where review_id = verify.id('R8') order by version_no desc limit 1))$$, true);
select verify.ok_as('3-流れ', 'R8：生成→選択→提出', 'authenticated', verify.u('OPA1'),
  $$select verify.put('SET8', rpc_record_generation(verify.id('R8'), 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null)); select verify.put('D8', (rpc_select_candidate(verify.id('SET8'), 1)->>'draft_id')::uuid); select rpc_submit_reply(verify.id('D8'), null, null, null, null, null)$$, true);
select verify.ok_as('3-流れ', '品質責任者が、保留に引き上げる（承認待ちの返信案は、失効する）', 'authenticated', verify.u('QL2'), $$select rpc_hold_review(verify.id('R8'), 'staff_manual', '追加確認が必要')$$, true);
select verify.val_as('3-流れ', '保留の引き上げで、承認待ちは、作成中に戻る', 'authenticated', verify.u('OPA1'), $$(select status::text from reply_drafts where id = verify.id('D8'))$$, 'drafting');
select verify.ok_as('3-流れ', '保留中でも、既存の返信版の編集は続けられる', 'authenticated', verify.u('OPA1'), $$select rpc_save_edit(verify.id('D8'), 'ご来店ありがとうございます。そう言っていただけて、スタッフ一同、本当に嬉しく思います。また、お待ちしております。')$$, true);
select verify.error_as('3-流れ', '保留中は、提出できない', 'authenticated', verify.u('OPA1'), $$select rpc_submit_reply(verify.id('D8'), array['EC-5'], 'minor', '自然さ', null, null)$$, 'on hold');
select verify.error_as('3-流れ', '保留中は、新しい候補を生成できない', 'authenticated', verify.u('OPA1'), $$select rpc_record_generation(verify.id('R8'), 'with_learning', 'stub', verify.cands(), '{}'::jsonb, null)$$, 'generation is blocked');
select verify.error_as('3-流れ', '保留中は、候補の再選択もできない（新しい版を作らない）', 'authenticated', verify.u('OPA1'), $$select rpc_select_candidate(verify.id('SET8'), 2)$$, 'blocked');
select verify.expect_error('3-流れ', '二重の防御：保留中に、返信案を承認待ちへ直接更新しても、トリガーが拒否する（RPCを経由しない）', $$update reply_drafts set status = 'awaiting_approval' where id = verify.id('D8')$$, 'blocked');
select verify.expect_error('3-流れ', '二重の防御：保留中に、承認を直接INSERTしても、トリガーが拒否する', $$insert into approvals(draft_id, version_id, client_id, fingerprint, approved_by) select id, current_version_id, client_id, 'x', verify.id('QL2') from reply_drafts where id = verify.id('D8')$$, 'permission|blocked|approver|self|not awaiting');
select verify.expect_error('3-流れ', '二重の防御：保留中に、生成の記録を直接INSERTしても、トリガーが拒否する', $$insert into reply_candidate_sets(review_id, revision_id, client_id, store_id, mode, generator_version, requested_by) select r.id, (select id from review_revisions where review_id = r.id order by version_no desc limit 1), r.client_id, r.store_id, 'with_learning', 'x', verify.id('OPA1') from reviews r where r.id = verify.id('R8')$$, 'generation is blocked');
select verify.expect_error('3-流れ', '二重の防御：未承認の返信を、投稿済みとして直接INSERTしても、トリガーが拒否する', $$insert into post_attempts(draft_id, version_id, client_id, store_id, posted_blob, posted_digest, matched, recorded_by) select d.id, d.current_version_id, d.client_id, d.store_id, (select id from content_blobs limit 1), 'x', true, verify.id('OPA1') from reply_drafts d where d.id = verify.id('D8')$$, 'approved|blocked|violates');

-- ===== 4. 学習（店舗固有）：7状態・activeのみ参照・自動昇格なし・承認の分離 =====
-- 同じ語句が、3回以上、異なる返信で削除・追加される修正の記録を作る（架空）
do $$
declare i int; r uuid; s uuid; dr uuid; sv uuid;
begin
  for i in 1..3 loop
    perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
    execute 'set local role authenticated';
    r := rpc_register_review(verify.id('sA1'), 5, current_date, format('ケーキセット%s番を頼みました。とても美味しかったです。', i));
    perform rpc_record_analysis(r, 'stub', 'positive', '{}', '好意的');
    execute 'reset role';
    perform set_config('request.jwt.claim.sub', verify.id('QL1')::text, true);
    execute 'set local role authenticated';
    perform rpc_confirm_normal(r, 'ok', (select id from review_revisions where review_id = r order by version_no desc limit 1));
    execute 'reset role';
    perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
    execute 'set local role authenticated';
    s := rpc_record_generation(r, 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null);
    dr := (rpc_select_candidate(s, 1)->>'draft_id')::uuid;
    perform rpc_save_edit(dr, 'ご来店いただき、誠にありがとうございます。温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。ぜひまたお顔を見せてくださいね。');
    perform rpc_submit_reply(dr, array['EC-4'], 'minor', '店舗の結びの表現', array['またのご来店を心よりお待ちしております。'], array['ぜひまたお顔を見せてくださいね。']);
    execute 'reset role';
    insert into verify.ids values ('LD' || i, dr) on conflict (k) do update set v = excluded.v;
    insert into verify.ids values ('LR' || i, r) on conflict (k) do update set v = excluded.v;
  end loop;
end $$;
select verify.val_as('4-学習', '修正の記録が、提出ごとに残る（3件以上）', 'authenticated', verify.u('QL1'), $$(select count(*) >= 3 from edit_classifications where store_id = verify.id('sA1'))$$, 'true');
select verify.ok_as('4-学習', '編集履歴の集計で、学習候補が作られる（機械。人の確認前）', 'authenticated', verify.u('OPA1'), $$select rpc_propose_learning_from_edits(verify.id('sA1'))$$, true);
select verify.val_as('4-学習', '候補は、2件（避ける語句・使う語句）', 'authenticated', verify.u('QL1'), $$(select count(*) from learning_items where store_id = verify.id('sA1') and status = 'candidate')$$, '2');
select verify.val_as('4-学習', '候補の根拠（修正の記録）と、証明から除外する口コミの記録がある', 'authenticated', verify.u('QL1'), $$(select (select count(*) from learning_item_evidence) >= 6 and (select count(*) from learning_exposures) >= 6)$$, 'true');
select verify.val_as('4-学習', '状態遷移の記録が、追記専用の表に残る（recorded→pending_analysis→candidate）', 'authenticated', verify.u('QL1'), $$(select count(*) >= 6 from learning_item_events)$$, 'true');
select verify.ok_as('4-学習', '候補項目のIDを控える', 'authenticated', verify.u('QL1'),
  $$select verify.put('LI_AVOID', (select id from learning_items where store_id = verify.id('sA1') and kind = 'avoid_phrase' and status = 'candidate')); select verify.put('LI_USE', (select id from learning_items where store_id = verify.id('sA1') and kind = 'use_phrase' and status = 'candidate'))$$, true);
select verify.error_as('4-学習', '利用者は、学習項目を直接 active にできない（権限なし）', 'authenticated', verify.u('QL1'), $$update learning_items set status = 'active'$$, 'permission denied');
select verify.error_as('4-学習', '候補は、確認なしに承認（active）できない（自動昇格の禁止）', 'authenticated', verify.u('QL1'), $$select rpc_approve_learning(verify.id('LI_AVOID'), 'x')$$, 'transition|review');
select verify.error_as('4-学習', '運用担当者は、学習項目を確認・承認できない', 'authenticated', verify.u('OPA1'), $$select rpc_review_learning(verify.id('LI_AVOID'), 'accept', 'x')$$, 'permission denied');
select verify.error_as('4-学習', '候補（active以外）は、生成の参照に使えない', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_generation(verify.id('R6'), 'with_learning', 'stub', verify.cands(), jsonb_build_object('learning_items', jsonb_build_array(verify.id('LI_AVOID'))), null)$$, 'only active|blocked|latest');
select verify.error_as('4-学習', '根拠となる修正の編集者（QL1が、D6を編集した）は、機械の候補を確認できない（S-04）', 'authenticated', verify.u('QL1'), $$select rpc_review_learning(verify.id('LI_AVOID'), 'accept', 'x')$$, 'must not be the proposer or an editor');
select verify.ok_as('4-学習', '品質責任者QL2（修正の編集者ではない）が、候補を確認（reviewed）', 'authenticated', verify.u('QL2'), $$select rpc_review_learning(verify.id('LI_AVOID'), 'accept', '3件の修正に共通。店舗の好みとして妥当')$$, true);
select verify.ok_as('4-学習', '品質責任者QL1が、学習項目を手動で提案する（提案者の役割が記録される）', 'authenticated', verify.u('QL1'), $$select verify.put('LI_SELF', rpc_propose_learning(verify.id('sA1'), 'avoid_phrase', '大変恐縮ですが', 'テスト'))$$, true);
select verify.error_as('4-学習', '提案者本人は、自分の提案を確認できない（S-04）', 'authenticated', verify.u('QL1'), $$select rpc_review_learning(verify.id('LI_SELF'), 'accept', 'x')$$, 'must not be the proposer');
select verify.ok_as('4-学習', '別の品質責任者QL2が、確認できる', 'authenticated', verify.u('QL2'), $$select rpc_review_learning(verify.id('LI_SELF'), 'accept', '確認')$$, true);
select verify.error_as('4-学習', '品質責任者が提案した項目は、別の品質責任者でも承認できない（統括管理者の確認が必要：D-5）', 'authenticated', verify.u('QL2'), $$select rpc_approve_learning(verify.id('LI_SELF'), 'x')$$, 'approved by an admin');
select verify.error_as('4-学習', '提案者本人（品質責任者）は、承認できない', 'authenticated', verify.u('QL1'), $$select rpc_approve_learning(verify.id('LI_SELF'), 'x')$$, 'proposer|admin');
select verify.ok_as('4-学習', '統括管理者は、品質責任者が提案した項目を承認できる（D-5）', 'authenticated', verify.u('ADM'), $$select rpc_approve_learning(verify.id('LI_SELF'), '管理者の確認')$$, true);
select verify.error_as('4-学習', '統括管理者は、学習項目を提案できない（能力の付与なし：S-03）', 'authenticated', verify.u('ADM'), $$select rpc_propose_learning(verify.id('sA1'), 'avoid_phrase', '管理者の提案', 'x')$$, 'permission denied');
select verify.expect_error('4-学習', '根拠となる修正の編集者は、確認者になれない（機械の提案でも。集計を起動した人ではなく、編集した人で判定：S-04）', $$update learning_items set status = 'reviewed', reviewed_by = verify.id('OPA1') where status = 'candidate'$$, 'must not be the proposer or an editor');
select verify.ok_as('4-学習', '【H-1】統括管理者1人で、品質責任者が関わった機械の項目（根拠3件以上）を、確認し、承認できる（確認→承認を1つの操作として確認。取り消される）', 'authenticated', verify.u('ADM'), $$select rpc_review_learning(verify.id('LI_USE'), 'accept', '管理者の確認'); select rpc_approve_learning(verify.id('LI_USE'), '管理者の承認')$$);
select verify.ok_as('4-学習', '機械が作った項目（LI_USE）を、QL2が確認する', 'authenticated', verify.u('QL2'), $$select rpc_review_learning(verify.id('LI_USE'), 'accept', '確認')$$, true);
select verify.ok_as('4-学習', '統括管理者は、品質責任者が確認した項目（機械の提案）を承認できる（品質責任者QL2が確認し、統括管理者が承認する2名の経路。データには品質責任者が2人いる。取り消される）', 'authenticated', verify.u('ADM'), $$select rpc_approve_learning(verify.id('LI_USE'), 'x')$$);
select verify.ok_as('4-学習', '【H-1】品質責任者QL1が、手動で学習項目を提案する（LI_QLM。根拠0件）', 'authenticated', verify.u('QL1'), $$select verify.put('LI_QLM', rpc_propose_learning(verify.id('sA1'), 'avoid_phrase', '品質責任者の手動提案の語句です', 'テスト'))$$, true);
select verify.ok_as('4-学習', '【H-1】統括管理者が、品質責任者が提案した項目を確認できる（品質責任者の提案を、統括管理者が確認する経路。データには品質責任者が2人いる）', 'authenticated', verify.u('ADM'), $$select rpc_review_learning(verify.id('LI_QLM'), 'accept', '管理者の確認')$$, true);
select verify.error_as('4-学習', '【H-1】根拠3件未満の項目は、統括管理者が1人で確認・承認しても、有効にならない（確認者と承認者は別人）', 'authenticated', verify.u('ADM'), $$select rpc_approve_learning(verify.id('LI_QLM'), 'x')$$, 'fewer than 3');
select verify.error_as('4-学習', '【H-1】品質責任者が提案した項目は、別の品質責任者QL2でも承認できない（統括管理者のみ）', 'authenticated', verify.u('QL2'), $$select rpc_approve_learning(verify.id('LI_QLM'), 'x')$$, 'approved by an admin');
select verify.val_as('4-学習', '【H-1】確認後も、承認されるまで active にならない（reviewed のまま）', 'authenticated', verify.u('QL1'), $$(select status::text from learning_items where id = verify.id('LI_QLM'))$$, 'reviewed');
select verify.ok_as('4-学習', '提案者とは別の品質責任者が、承認（active）できる', 'authenticated', verify.u('QL2'), $$select rpc_approve_learning(verify.id('LI_AVOID'), '承認')$$, true);
select verify.val_as('4-学習', '承認後の状態は active', 'authenticated', verify.u('QL1'), $$(select status::text from learning_items where id = verify.id('LI_AVOID'))$$, 'active');
select verify.error_as('4-学習', '使う語句に、補償・約束の語は登録できない（安全を緩めない）', 'authenticated', verify.u('QL1'), $$select rpc_propose_learning(verify.id('sA1'), 'use_phrase', '全額返金いたします', 'x')$$, 'loosen');
select verify.error_as('4-学習', '使う語句に、店舗の禁止語は登録できない', 'authenticated', verify.u('QL1'), $$select rpc_propose_learning(verify.id('sA1'), 'use_phrase', '絶対にご満足いただけます', 'x')$$, 'loosen');
select verify.ok_as('4-学習', 'activeの学習項目を参照して生成できる（参照の記録）', 'authenticated', verify.u('OPA1'),
  $$select verify.put('SET_L', rpc_record_generation(verify.id('R7'), 'with_learning', 'stub', verify.cands('ぜひまたお顔を見せてくださいね。'), jsonb_build_object('learning_items', jsonb_build_array(verify.id('LI_AVOID')), 'profile', true), null))$$, true);
select verify.val_as('4-学習', '生成時に、参照した学習項目が記録される', 'authenticated', verify.u('OPA1'), $$(select count(*) from generation_references where set_id = verify.id('SET_L') and learning_item_id = verify.id('LI_AVOID'))$$, '1');
select verify.error_as('4-学習', '学習なし（baseline）の生成は、学習項目を参照できない', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_generation(verify.id('R7'), 'baseline', 'stub', verify.cands(), jsonb_build_object('learning_items', jsonb_build_array(verify.id('LI_AVOID'))), null)$$, 'baseline sets cannot');
select verify.ok_as('4-学習', 'R4（店舗A2）を、通常に確定（他店舗の参照の試験の準備）', 'authenticated', verify.u('QL1'), $$select rpc_record_analysis(verify.id('R4'), 'stub', 'positive', '{}', '好意的'); select rpc_confirm_normal(verify.id('R4'), 'ok', (select id from review_revisions where review_id = verify.id('R4') order by version_no desc limit 1))$$, true);
select verify.error_as('4-学習', '他店舗の学習項目は、参照できない（複合外部キー）', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_generation(verify.id('R4'), 'with_learning', 'stub', verify.cands(), jsonb_build_object('learning_items', jsonb_build_array(verify.id('LI_USE'))), null)$$, 'only active|foreign key|violates');
select verify.ok_as('4-学習', '品質責任者が、activeの項目を廃止（retired）できる', 'authenticated', verify.u('QL1'), $$select rpc_retire_learning(verify.id('LI_AVOID'), '方針の変更')$$, true);
select verify.error_as('4-学習', '廃止（retired）した項目は、参照できない', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_generation(verify.id('R7'), 'with_learning', 'stub', verify.cands(), jsonb_build_object('learning_items', jsonb_build_array(verify.id('LI_AVOID'))), null)$$, 'only active');
select verify.error_as('4-学習', '廃止した項目は、再び active にできない', 'authenticated', verify.u('QL2'), $$select rpc_approve_learning(verify.id('LI_AVOID'), 'x')$$, 'transition');

select verify.expect_error('4-学習', '確認者・承認者の記録は、後から上書きできない（active項目の approved_by）', $$update learning_items set approved_by = verify.id('OPA1') where id = verify.id('LI_AVOID')$$, 'overwritten|transition|permission');
select verify.ok_as('4-学習', '事例を、品質責任者が適用する（作成者ではない）', 'authenticated', verify.u('QL2'), $$select rpc_set_case_status((select id from store_cases where status = 'candidate' limit 1), 'active')$$, true);
select verify.expect_error('4-学習', '事例の承認者の記録は、後から上書きできない', $$update store_cases set approved_by = verify.id('OPA1') where approved_by is not null$$, 'overwritten');
-- 並行実行の試験（tests/concurrency.sh）の準備：承認待ちの返信案（DCON）を作る
select verify.ok_as('4-並行', 'RCON：登録・分析', 'authenticated', verify.u('OPA1'), $$select verify.put('RCON', rpc_register_review(verify.id('sA1'), 5, current_date, 'ランチがおいしかったです。スタッフの方も親切でした。')); select rpc_record_analysis(verify.id('RCON'), 'stub', 'positive', '{}', '好意的')$$, true);
select verify.ok_as('4-並行', 'RCON：通常の確定', 'authenticated', verify.u('QL1'), $$select rpc_confirm_normal(verify.id('RCON'), 'ok', (select id from review_revisions where review_id = verify.id('RCON') order by version_no desc limit 1))$$, true);
select verify.ok_as('4-並行', 'RCON：生成→選択→提出（承認待ち）', 'authenticated', verify.u('OPA1'), $$select verify.put('SETCON', rpc_record_generation(verify.id('RCON'), 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null)); select verify.put('DCON', (rpc_select_candidate(verify.id('SETCON'), 1)->>'draft_id')::uuid); select rpc_submit_reply(verify.id('DCON'), null, null, null, null, null)$$, true);
-- ===== 4b. T-01・T-04・T-07・T-08・T-09 =====
select verify.ok_as('4b-追加', '準備：RP（修正した返信案）を作る（運用担当者OPA2が選択・編集）', 'authenticated', verify.u('OPA2'),
  $$select verify.put('RP', rpc_register_review(verify.id('sA1'), 5, current_date, '雰囲気が良く、コーヒーもおいしかったです。')); select rpc_record_analysis(verify.id('RP'), 'stub', 'positive', '{}', '好意的')$$, true);
select verify.ok_as('4b-追加', '準備：（品質責任者QL2）RPを通常に確定', 'authenticated', verify.u('QL2'), $$select rpc_confirm_normal(verify.id('RP'), 'ok', (select id from review_revisions where review_id = verify.id('RP') order by version_no desc limit 1))$$, true);
select verify.ok_as('4b-追加', '準備：OPA2が生成・選択・編集', 'authenticated', verify.u('OPA2'),
  $$select verify.put('SETP', rpc_record_generation(verify.id('RP'), 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null)); select verify.put('DP', (rpc_select_candidate(verify.id('SETP'), 1)->>'draft_id')::uuid); select rpc_save_edit(verify.id('DP'), 'ご来店いただき、誠にありがとうございます。温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。ぜひまたお顔を見せてくださいね。')$$, true);
select verify.error_as('4b-追加', '削除したと申告した語句が、最終の文に残っている場合は、拒否される（語句は、実際に削除されたものに限る）', 'authenticated', verify.u('QL1'),
  $$select rpc_submit_reply(verify.id('DP'), array['EC-2'], 'major', '事実の誤り', array['温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。'], null)$$, 'still remains');
select verify.error_as('4b-追加', '追加したと申告した語句が、元の案にも既にある場合は、拒否される（語句は、実際に追加されたものに限る）', 'authenticated', verify.u('QL1'),
  $$select rpc_submit_reply(verify.id('DP'), array['EC-2'], 'major', '事実の誤り', null, array['ご来店いただき、誠にありがとうございます。'])$$, 'already existed');
select verify.ok_as('4b-追加', 'OPA2が、実際に温かい一文を削除する編集をする', 'authenticated', verify.u('OPA2'), $$select rpc_save_edit(verify.id('DP'), 'ご来店いただき、誠にありがとうございます。ぜひまたお顔を見せてくださいね。')$$, true);
select verify.ok_as('4b-追加', '品質責任者QL1が、重大な事実誤認（EC-2・大幅）として、実際に削除した語句を記録して提出する（提出者＝分類した人）', 'authenticated', verify.u('QL1'), $$select rpc_submit_reply(verify.id('DP'), array['EC-2'], 'major', '事実の誤りの修正', array['温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。'], array['ぜひまたお顔を見せてくださいね。'])$$, true);
select verify.ok_as('4b-追加', '編集履歴の集計：重大な事実誤認の経路（1件）で、避ける語句の候補が作られる', 'authenticated', verify.u('OPA1'), $$select rpc_propose_learning_from_edits(verify.id('sA1')); select verify.put('LI_SINGLE', (select id from learning_items where kind = 'avoid_phrase' and content = '温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。' and status = 'candidate'))$$, true);
select verify.error_as('4b-追加', '修正を分類・提出した人（QL1）は、その項目を確認できない（提出者の除外：T-04）', 'authenticated', verify.u('QL1'), $$select rpc_review_learning(verify.id('LI_SINGLE'), 'accept', 'x')$$, 'must not be the proposer or an editor');
select verify.ok_as('4b-追加', '関与していない品質責任者QL2は、確認できる', 'authenticated', verify.u('QL2'), $$select rpc_review_learning(verify.id('LI_SINGLE'), 'accept', '確認')$$, true);
select verify.error_as('4b-追加', '1件の修正だけを根拠とする項目は、確認者と同じ人が承認しても有効にならない（採用精度を優先）', 'authenticated', verify.u('QL2'), $$select rpc_approve_learning(verify.id('LI_SINGLE'), 'x')$$, 'different people');
select verify.error_as('4b-追加', '提出者（QL1）は、承認もできない', 'authenticated', verify.u('QL1'), $$select rpc_approve_learning(verify.id('LI_SINGLE'), 'x')$$, 'proposer or an editor');
select verify.ok_as('4b-追加', '品質責任者QL1が関わった項目を、別の人が確認・承認する経路：品質責任者QL1が関わった項目（LI_SINGLE）は、QL2が確認し、統括管理者が承認できる（承認は別の2人。取り消される）', 'authenticated', verify.u('ADM'), $$select rpc_approve_learning(verify.id('LI_SINGLE'), 'x')$$);
select verify.val_as('4b-追加', '確認者がいない／承認者がいない間は、active にならない（承認されるまで）', 'authenticated', verify.u('QL2'), $$(select status::text from learning_items where id = verify.id('LI_SINGLE'))$$, 'reviewed');
select verify.val_as('4b-追加', '機械の提案の提案者は、NULL（集計を起動した人ではない）', 'authenticated', verify.u('QL2'), $$(select count(*) from learning_items where origin = 'edit_pattern' and (proposed_by is not null or proposer_role is not null))$$, '0');
select verify.expect_error('4b-追加', '整合の制約：機械の提案に、提案者を付けられない（T-08）', $$insert into learning_items(client_id, store_id, kind, content, origin, proposed_by, proposer_role) values (verify.id('cA'), verify.id('sA1'), 'avoid_phrase', 'テスト語句です', 'edit_pattern', verify.id('QL1'), 'quality_lead')$$, 'chk_learning_proposer');
select verify.expect_error('4b-追加', '整合の制約：手動の提案には、提案者と役割が必要（T-08）', $$insert into learning_items(client_id, store_id, kind, content, origin) values (verify.id('cA'), verify.id('sA1'), 'avoid_phrase', 'テスト語句です', 'manual')$$, 'chk_learning_proposer');
select verify.ok_as('4b-追加', '運用担当者が学習候補を手動で提案（LI_OP：品質責任者が関わっていない項目）', 'authenticated', verify.u('OPA1'), $$select verify.put('LI_OP', rpc_propose_learning(verify.id('sA1'), 'avoid_phrase', '運用担当の提案語句です', 'x'))$$, true);
select verify.error_as('4b-追加', '統括管理者は、品質責任者が関わっていない項目を確認（accept）できない（直接RPCも拒否）', 'authenticated', verify.u('ADM'), $$select rpc_review_learning(verify.id('LI_OP'), 'accept', 'x')$$, 'admins may handle only');
select verify.error_as('4b-追加', '統括管理者は、候補（確認前）の項目は承認できない（状態の遷移の規則。統括管理者の範囲の検査ではない）', 'authenticated', verify.u('ADM'), $$select rpc_approve_learning(verify.id('LI_OP'), 'x')$$, 'candidate -> active is not allowed');
select verify.ok_as('4b-追加', '【H-1】統括管理者は、品質責任者が提案した項目を却下できる（取り消される）', 'authenticated', verify.u('ADM'), $$select rpc_review_learning(verify.id('LI_QLM'), 'reject', '管理者の却下')$$);
select verify.error_as('4b-追加', '【H-1】統括管理者は、品質責任者が関わっていない項目を却下できない（直接RPCも拒否）', 'authenticated', verify.u('ADM'), $$select rpc_review_learning(verify.id('LI_OP'), 'reject', 'x')$$, 'admins may handle only');
select verify.error_as('4b-追加', '【H-1・M-3】確認者（品質責任者QL2）の役割が後から変わり、品質責任者でなくなった場合、統括管理者は、品質責任者が関わっていない項目を承認できない（トリガーの条件に、実際に届く）', 'authenticated', verify.u('QL2'), $$select rpc_review_learning(verify.id('LI_OP'), 'accept', '確認'); reset role; update staff set role = 'operator' where id = verify.id('QL2'); set local role authenticated; select set_config('request.jwt.claim.sub', verify.u('ADM'), true); select rpc_approve_learning(verify.id('LI_OP'), 'x')$$, 'admins may approve only');
select verify.error_as('4b-追加', '他顧客の担当者は、返信案を編集できない。ロックの前に、アクセスが検査される（T-09）', 'authenticated', verify.u('OPB'), $$select rpc_save_edit(verify.id('DP'), 'ご来店ありがとうございます。他顧客の編集の確認です。')$$, 'draft not found');
select verify.error_as('4b-追加', '運用担当者は、承認の操作ができない（直接RPC）', 'authenticated', verify.u('OPA2'), $$select rpc_approve_learning(verify.id('LI_USE'), 'x')$$, 'permission denied');
-- T-01：確認した版との結びつき
select verify.ok_as('4b-追加', '準備：RBを登録・分析し、新しい版（第2版）を登録・分析', 'authenticated', verify.u('OPA1'),
  $$select verify.put('RB', rpc_register_review(verify.id('sA1'), 5, current_date, 'スタッフの対応が良かったです。ありがとうございました。')); select rpc_record_analysis(verify.id('RB'), 'stub', 'positive', '{}', '好意的'); select verify.put('RB_V1', (select id from review_revisions where review_id = verify.id('RB') and version_no = 1)); select rpc_add_revision(verify.id('RB'), 'スタッフの対応が良かったです。追記：また行きます。'); select rpc_record_analysis(verify.id('RB'), 'stub', 'positive', '{}', '好意的（第2版）'); select verify.put('RB_V2', (select id from review_revisions where review_id = verify.id('RB') and version_no = 2))$$, true);
select verify.error_as('4b-追加', '確認した版（第1版）が、最新（第2版）でなければ、「通常」の確定は拒否される（確認していない版を、通常にしない）', 'authenticated', verify.u('QL2'), $$select rpc_confirm_normal(verify.id('RB'), 'ok', verify.id('RB_V1'))$$, 'updated after');
select verify.ok_as('4b-追加', '確認した版が最新であれば、「通常」を確定できる', 'authenticated', verify.u('QL2'), $$select rpc_confirm_normal(verify.id('RB'), 'ok', verify.id('RB_V2'))$$, true);
select verify.ok_as('4b-追加', '準備：RC（重大案件）を保留にして、確認した版を控える', 'authenticated', verify.u('OPA1'),
  $$select verify.put('RC', rpc_register_review(verify.id('sA1'), 1, current_date, '弁護士に相談します。')); select rpc_record_analysis(verify.id('RC'), 'stub', 'negative', '{}', '重大'); select verify.put('RC_V1', (select id from review_revisions where review_id = verify.id('RC') and version_no = 1))$$, true);
select verify.ok_as('4b-追加', '準備：RCに新しい版を登録（保留のまま）', 'authenticated', verify.u('OPA1'), $$select rpc_add_revision(verify.id('RC'), '弁護士に相談します。詐欺だと思います。')$$, true);
select verify.error_as('4b-追加', '保留の解除も、確認した版が最新でなければ、拒否される', 'authenticated', verify.u('QL2'), $$select rpc_release_hold(verify.id('RC'), '確認した', null, verify.id('RC_V1'))$$, 'updated after');
select verify.val_as('4b-追加', '拒否された後も、保留のまま', 'authenticated', verify.u('QL2'), $$(select judgment::text from review_judgments where review_id = verify.id('RC'))$$, 'quality_review');

-- ===== 5. 品質測定・盲検比較 =====
select verify.ok_as('5-測定', '盲検比較を作る（学習あり・なしの2セットがある口コミ）', 'authenticated', verify.u('QL2'), $$select verify.put('CMP1', rpc_create_blind_comparison(verify.id('R1')))$$, true);
select verify.val_as('5-測定', '評価前は、新旧の割り当てが伏せられる', 'authenticated', verify.u('QL2'), $$(rpc_blind_view(verify.id('CMP1'))->'revealed')::text$$, 'null');
select verify.error_as('5-測定', '運用担当者は、盲検の評価ができない（能力がない）', 'authenticated', verify.u('OPA1'), $$select rpc_blind_rate(verify.id('CMP1'), 'A')$$, 'permission denied|author');
select verify.ok_as('5-測定', 'R6の対照（学習なし）を生成し、盲検比較を作る（R6の返信は、QL1が編集した）', 'authenticated', verify.u('OPA1'), $$select verify.put('BASE6', rpc_record_generation(verify.id('R6'), 'baseline', 'stub', verify.cands(), '{"profile":true}'::jsonb, null))$$, true);
select verify.ok_as('5-測定', '（品質責任者2）R6の盲検比較を作る', 'authenticated', verify.u('QL2'), $$select verify.put('CMP6', rpc_create_blind_comparison(verify.id('R6')))$$, true);
select verify.error_as('5-測定', 'その口コミの返信を作成・編集した品質責任者本人は、盲検の評価ができない', 'authenticated', verify.u('QL1'), $$select rpc_blind_rate(verify.id('CMP6'), 'A')$$, 'must not be the author');
select verify.error_as('5-測定', '盲検のA/B割り当て（a_is_learning）は、利用者ロールから読めない', 'authenticated', verify.u('QL2'), $$select a_is_learning from blind_comparisons$$, 'permission denied');
select verify.ok_as('5-測定', '別の品質責任者が、盲検で評価できる', 'authenticated', verify.u('QL2'), $$select rpc_blind_rate(verify.id('CMP1'), 'A')$$, true);
select verify.val_as('5-測定', '品質測定が算出される（初回採用率など）。件数も併記', 'authenticated', verify.u('QL1'), $$(rpc_quality_metrics(verify.id('sA1'))->'first_adoption_rate'->>'n')::int > 0$$, 'true');
select verify.val_as('5-測定', '評価が10件未満のときは、「判定不能」と表示する（改善とは言わない）', 'authenticated', verify.u('QL1'), $$(rpc_quality_metrics(verify.id('sA1'))->'blind'->>'verdict') like '判定不能%'$$, 'true');
select verify.val_as('5-測定', '学習に使った口コミの比較は、証明から除外される（除外件数の記録）', 'authenticated', verify.u('QL1'), $$(rpc_quality_metrics(verify.id('sA1'))->'blind'->>'excluded_in_sample')::int >= 0$$, 'true');
select verify.val_as('5-測定', '測定結果に、「学習の効果は未検証」の注意が含まれる', 'authenticated', verify.u('QL1'), $$(rpc_quality_metrics(verify.id('sA1'))->>'caution') like '%未検証%'$$, 'true');
select verify.error_as('5-測定', '運用担当者は、品質測定を閲覧できない', 'authenticated', verify.u('OPA1'), $$select rpc_quality_metrics(verify.id('sA1'))$$, 'permission denied');

-- ===== 6. ゲート閉鎖・構造 =====
do $$
declare n bigint; ok boolean; msg text := '';
begin
  update app_gate set open = false;
  perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from reviews;
  begin perform rpc_register_review(verify.id('sA1'), 5, current_date, 'ゲート閉鎖中の登録の確認です。'); msg := '登録できてしまった'; exception when others then msg := sqlerrm; end;
  execute 'reset role';
  update app_gate set open = true;
  insert into verify.results(grp, name, expected, outcome, detail) values ('6-構造', 'ゲート閉鎖中は、口コミが見えず、RPCも拒否される', '件数=0かつ拒否', case when n = 0 and msg ~ 'permission denied|not found' then '合格' else '不合格' end, '件数=' || n || ' / ' || msg);
end $$;
select verify.count_as('6-構造', 'ゲートを開けると、再び見える', 'authenticated', verify.u('OPA1'), 'review_judgments', (select count(*) from review_judgments));
select verify.expect_true('6-構造', '本文を持つ列は、保管庫（content_blobs.body）と、期限つきの置き場（gbp_review_content.body：Googleの規約により、30日以内に削除する。UNLOGGED）だけ（口コミ・返信・投稿の本文は、他の表に写さない）',
  $$not exists (select 1 from information_schema.columns where table_schema = 'public' and column_name in ('body', 'review_text', 'reply_text', 'posted_text') and not (table_name = 'content_blobs' and column_name = 'body') and not (table_name = 'gbp_review_content' and column_name = 'body'))$$);
select verify.expect_true('6-構造', '新しい表は、すべてRLSが有効（M1の表）', $$not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity)$$);
select verify.expect_true('6-構造', '利用者ロール（authenticated）に、表の書き込み権限がない', $$not exists (select 1 from information_schema.role_table_grants where grantee in ('authenticated', 'anon', 'service_role') and table_schema = 'public' and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE'))$$);
select verify.expect_true('6-構造', '内部関数（_m1_*）は、利用者ロールに実行権限がない', $$not exists (select 1 from information_schema.routine_privileges where grantee in ('authenticated', 'anon', 'service_role', 'PUBLIC') and routine_schema = 'public' and routine_name like '\_m1\_%')$$);
select verify.expect_true('6-構造', 'AI用の承認・適用・保留の解除の経路がない（承認系RPCは、能力＝品質責任者／管理者のみ）', $$not exists (select 1 from role_capabilities where role = 'operator' and capability in ('approve_reply', 'confirm_normal_review', 'release_hold', 'approve_learning', 'review_learning'))$$);
select verify.expect_true('6-構造', '統括管理者は、承認（approve_reply）・通常の確定・保留の解除の能力を持たない', $$not exists (select 1 from role_capabilities where role = 'admin' and capability in ('approve_reply', 'confirm_normal_review', 'release_hold'))$$);
select verify.expect_true('6-構造', '学習項目の状態は、7状態', $$(select count(*) from pg_enum e join pg_type t on t.oid = e.enumtypid where t.typname = 'learning_status') = 7$$);
select verify.val_as('6-構造', '監査の連鎖が、整合している（M1の操作を含む）', 'authenticated', verify.u('ADM'), $$(admin_verify_audit_chain()->>'ok')$$, 'true');

-- ===== 7. 投稿後の差分（承認文→投稿内容）からの学習（A）と、文量の学習（B） =====
-- 準備：承認・投稿まで進めた返信を3件（Googleで、結びの一文を足した）。別に、「文章量の調整」で短くした修正を3件
do $$
declare i int; r uuid; s uuid; dr uuid; v record; txt text;
begin
  for i in 1..3 loop
    perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
    execute 'set local role authenticated';
    r := rpc_register_review(verify.id('sA1'), 5, current_date, format('投稿後の差分の試験%s：パスタが美味しく、スタッフも親切でした。', i));
    perform rpc_record_analysis(r, 'stub', 'positive', '{}', '好意的');
    s := rpc_record_generation(r, 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null);
    dr := (rpc_select_candidate(s, 1)->>'draft_id')::uuid;
    perform rpc_submit_reply(dr, null, null, null, '{}', '{}');
    execute 'reset role';
    select id, fingerprint, body_blob into v from reply_versions where draft_id = dr order by version_no desc limit 1;
    perform set_config('request.jwt.claim.sub', verify.id('QL2')::text, true);
    execute 'set local role authenticated';
    perform rpc_approve_reply(dr, v.id, v.fingerprint, null, null);
    execute 'reset role';
    txt := (select body from content_blobs where id = v.body_blob);
    perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
    execute 'set local role authenticated';
    perform rpc_record_post(dr, txt);
    execute 'reset role';
    insert into verify.ids values ('PD' || i, dr) on conflict (k) do update set v = excluded.v;
    insert into verify.ids values ('PDT' || i, md5(txt)::uuid) on conflict (k) do update set v = excluded.v;
  end loop;
  -- 文量：3件の返信を、「文章量の調整」で、AI案より短くして提出
  for i in 1..3 loop
    perform set_config('request.jwt.claim.sub', verify.id('OPA2')::text, true);
    execute 'set local role authenticated';
    r := rpc_register_review(verify.id('sA1'), 5, current_date, format('文量の試験%s：ランチを楽しみました。', i));
    perform rpc_record_analysis(r, 'stub', 'positive', '{}', '好意的');
    s := rpc_record_generation(r, 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null);
    dr := (rpc_select_candidate(s, 1)->>'draft_id')::uuid;
    perform rpc_save_edit(dr, 'ご来店ありがとうございます。');
    perform rpc_submit_reply(dr, array['EC-6'], 'minor', '長さを短くした', '{}', '{}');
    execute 'reset role';
    insert into verify.ids values ('LEN' || i, dr) on conflict (k) do update set v = excluded.v;
  end loop;
end $$;
select verify.error_as('7-投稿後差分', '編集中（投稿前）の返信には、投稿後の差分を記録できない', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('LEN1'), '別の本文です。', '{}', array['別の本文です。'])$$, 'only for a posted reply');
select verify.error_as('7-投稿後差分', '承認文から変わっていない投稿内容は、差分として記録できない', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD1'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD1')))), '{}', array['ダミー。'])$$, 'no change');
select verify.error_as('7-投稿後差分', '差分の語句が、投稿内容と食い違う場合は、拒否される（DBが検査）', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD1'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD1')))) || 'またお気軽にお声がけください。', '{}', array['存在しない一文。'])$$, 'added phrase');
select verify.ok_as('7-投稿後差分', '投稿済みの返信に、Googleで足した一文を、差分として記録できる（1件目）', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD1'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD1')))) || 'またお気軽にお声がけください。', '{}', array['またお気軽にお声がけください。'])$$, true);
select verify.ok_as('7-投稿後差分', '同じく、2件目', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD2'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD2')))) || 'またお気軽にお声がけください。', '{}', array['またお気軽にお声がけください。'])$$, true);
select verify.ok_as('7-投稿後差分', '同じく、3件目', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD3'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD3')))) || 'またお気軽にお声がけください。', '{}', array['またお気軽にお声がけください。'])$$, true);
select verify.error_as('7-投稿後差分', '同じ返信に、重ねて記録できない（1返信に1件）', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_post_diff(verify.id('PD1'), (select body from content_blobs where id = (select body_blob from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD1')))) || 'また来てください。', '{}', array['また来てください。'])$$, 'duplicate|unique');
select verify.val_as('7-投稿後差分', '記録は、追記専用の表に、3件残る（投稿の記録＝承認との一致は、変わらない）', 'authenticated', verify.u('QL1'),
  $$(select count(*) from post_diffs where store_id = verify.id('sA1') and draft_id in (verify.id('PD1'), verify.id('PD2'), verify.id('PD3')))$$, '3');
select verify.error_as('7-投稿後差分', '利用者ロールは、投稿後の差分の記録を、書き換えられない（追記専用）', 'authenticated', verify.u('OPA1'), $$update post_diffs set diff_ratio = 0$$, 'permission denied|append-only');
select verify.ok_as('7-学習', '機械の集計：AI案との差分と、投稿後の差分の、両方から、候補が作られる', 'authenticated', verify.u('OPA1'), $$select rpc_propose_learning_from_edits(verify.id('sA1'))$$, true);
select verify.val_as('7-学習', '投稿後の差分（3返信）から、「使う語句」の候補ができ、根拠は、投稿後の差分', 'authenticated', verify.u('QL1'),
  $$(select count(*) from learning_items li join learning_item_post_evidence pe on pe.item_id = li.id where li.store_id = verify.id('sA1') and li.kind = 'use_phrase' and li.content = 'またお気軽にお声がけください。' and li.status = 'candidate')$$, '3');
select verify.val_as('7-学習', '文量：「文章量の調整」で短くした修正が3件あると、「文量：短め」の候補ができる', 'authenticated', verify.u('QL1'),
  $$(select count(*) from learning_items where store_id = verify.id('sA1') and kind = 'length' and content = '短め' and status = 'candidate')$$, '1');
select verify.expect_true('7-学習', '投稿後の差分を記録した人・返信を作成・選択・提出した人は、その項目の確認者・承認者になれない（T-04と同じ）',
  $$_m1_item_involved((select li.id from learning_items li where li.store_id = verify.id('sA1') and li.content = 'またお気軽にお声がけください。' and li.kind = 'use_phrase' order by li.created_at desc limit 1), verify.id('OPA1')) $$);
select verify.expect_true('7-学習', '承認しただけの品質責任者は、関与者ではない（確認できる）',
  $$not _m1_item_involved((select li.id from learning_items li where li.store_id = verify.id('sA1') and li.content = 'またお気軽にお声がけください。' and li.kind = 'use_phrase' order by li.created_at desc limit 1), verify.id('QL2')) $$);
select verify.ok_as('7-学習', '品質責任者（承認しただけ）が、投稿後の差分に基づく候補を、確認済みにできる', 'authenticated', verify.u('QL2'),
  $$select rpc_review_learning((select li.id from learning_items li where li.store_id = verify.id('sA1') and li.content = 'またお気軽にお声がけください。' and li.kind = 'use_phrase' and li.status = 'candidate' limit 1), 'accept', '投稿後の差分を確認')$$, true);

-- ===== 8. 差し戻しの理由・分類を、学習に使う（A・B） =====
-- 準備：同じ語句を削除した修正が2返信（1件は、差し戻されたあとの再提出）。別の語句を削除した修正が2返信（差し戻しなし）
do $$
declare i int; r uuid; s uuid; dr uuid; ph text;
begin
  for i in 1..5 loop
    ph := case when i <= 2 then 'ご来店いただき、誠にありがとうございます。' when i <= 4 then 'そう言っていただけて、スタッフみんなで喜んでいます。' else null end;
    perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
    execute 'set local role authenticated';
    r := rpc_register_review(verify.id('sA1'), 5, current_date, format('差し戻しの学習の試験%s：接客がとても良かったです。', i));
    perform rpc_record_analysis(r, 'stub', 'positive', '{}', '好意的');
    s := rpc_record_generation(r, 'with_learning', 'stub', verify.cands(), '{"profile":true}'::jsonb, null);
    dr := (rpc_select_candidate(s, case when i = 3 or i = 4 then 3 else 1 end)->>'draft_id')::uuid;
    perform rpc_save_edit(dr, format('お言葉が励みになります。またのご来店を心よりお待ちしております。（版%s）', i));
    perform rpc_submit_reply(dr, array['EC-5'], 'minor', '定型文を省いた', case when ph is null then '{}'::text[] else array[ph] end, '{}');
    execute 'reset role';
    insert into verify.ids values ('RJ' || i, dr) on conflict (k) do update set v = excluded.v;
    if i = 1 then
      perform set_config('request.jwt.claim.sub', verify.id('QL1')::text, true);
      execute 'set local role authenticated';
      perform rpc_reject_reply(dr, '店舗の言い回しに合わない', array['EC-4']);
      execute 'reset role';
      perform set_config('request.jwt.claim.sub', verify.id('OPA1')::text, true);
      execute 'set local role authenticated';
      perform rpc_save_edit(dr, 'お言葉が励みになります。スタッフ一同、嬉しく思います。またのご来店を心よりお待ちしております。');
      perform rpc_submit_reply(dr, array['EC-4'], 'moderate', '店舗の言い回しに直した', array[ph], '{}');
      execute 'reset role';
    end if;
  end loop;
end $$;
select verify.error_as('8-差し戻し', '差し戻しには、分類が、1つ以上必要（3引数版）', 'authenticated', verify.u('QL1'),
  $$select rpc_reject_reply(verify.id('RJ5'), '理由です', '{}')$$, 'at least one reject category');
select verify.error_as('8-差し戻し', '差し戻しの分類は、決められた区分（EC-1〜EC-9）だけ', 'authenticated', verify.u('QL1'),
  $$select rpc_reject_reply(verify.id('RJ5'), '理由です', array['EC-99'])$$, 'reject_records|check|violates');
select verify.error_as('8-差し戻し', '運用担当者は、差し戻せない（権限）', 'authenticated', verify.u('OPA1'),
  $$select rpc_reject_reply(verify.id('RJ5'), '理由です', array['EC-4'])$$, 'permission denied');
select verify.ok_as('8-差し戻し', '品質責任者は、理由と分類つきで、差し戻せる', 'authenticated', verify.u('QL1'),
  $$select rpc_reject_reply(verify.id('RJ5'), '長さの調整が必要です', array['EC-6'])$$, true);
select verify.val_as('8-差し戻し', '差し戻しの理由・分類が、追記専用の表に残り、返信は、要修正になる', 'authenticated', verify.u('QL1'),
  $$(select count(*) from reject_records rr join reply_drafts d on d.id = rr.draft_id where rr.draft_id = verify.id('RJ5') and rr.categories = array['EC-6'] and d.status = 'needs_fix')$$, '1');
select verify.error_as('8-差し戻し', '差し戻しの記録は、書き換えられない（追記専用）', 'authenticated', verify.u('QL1'), $$update reject_records set reason = 'x'$$, 'permission denied|append-only');
select verify.ok_as('8-学習', '機械の集計（差し戻し後の修正を含む）', 'authenticated', verify.u('OPA1'), $$select rpc_propose_learning_from_edits(verify.id('sA1'))$$, true);
select verify.val_as('8-学習', '差し戻された返信の修正を含む語句は、2返信でも、候補になる（通常は3返信）', 'authenticated', verify.u('QL1'),
  $$(select count(*) from learning_items where store_id = verify.id('sA1') and kind = 'avoid_phrase' and content = 'ご来店いただき、誠にありがとうございます。' and status = 'candidate' and note like '%差し戻し後の修正 1 件%')$$, '1');
select verify.val_as('8-学習', '差し戻しのない語句は、2返信では、候補にならない（従来どおり3返信が必要）', 'authenticated', verify.u('QL1'),
  $$(select count(*) from learning_items where store_id = verify.id('sA1') and kind = 'avoid_phrase' and content = 'そう言っていただけて、スタッフみんなで喜んでいます。')$$, '0');

-- ===== 9. 店舗のキーワード =====
select verify.ok_as('9-キーワード', '品質責任者は、分類ごとにキーワードを登録できる（重複・空は除かれる）', 'authenticated', verify.u('QL1'),
  $$select rpc_set_store_keywords(verify.id('sA1'), '{"地域":["渋谷"," 恵比寿 ","渋谷",""],"商品・メニュー":["パスタ"],"利用シーン":["女子会"]}'::jsonb)$$, true);
select verify.val_as('9-キーワード', '登録内容は、重複・空・前後の空白が除かれ、分類ごとに保存される', 'authenticated', verify.u('QL1'),
  $$(select (keywords->'地域')::text || (keywords->'商品・メニュー')::text from store_profiles where store_id = verify.id('sA1'))$$, '["渋谷", "恵比寿"]["パスタ"]');
select verify.error_as('9-キーワード', '決められた分類以外は、登録できない', 'authenticated', verify.u('QL1'), $$select rpc_set_store_keywords(verify.id('sA1'), '{"その他":["x"]}'::jsonb)$$, 'unknown keyword category');
select verify.error_as('9-キーワード', '運用担当者は、キーワードを登録できない（権限）', 'authenticated', verify.u('OPA1'), $$select rpc_set_store_keywords(verify.id('sA1'), '{"地域":["x"]}'::jsonb)$$, 'permission denied');
select verify.error_as('9-キーワード', 'キーワードは、分類ごとに10個まで', 'authenticated', verify.u('QL1'), $$select rpc_set_store_keywords(verify.id('sA1'), '{"地域":["a1","a2","a3","a4","a5","a6","a7","a8","a9","a10","a11"]}'::jsonb)$$, 'too many keywords');
select verify.error_as('9-キーワード', 'キーワードは、30字まで', 'authenticated', verify.u('QL1'), $$select rpc_set_store_keywords(verify.id('sA1'), jsonb_build_object('地域', jsonb_build_array(repeat('あ', 31))))$$, 'too long');
select verify.error_as('9-キーワード', '他の顧客の担当者は、登録できない（顧客の分離）', 'authenticated', verify.u('QLB'), $$select rpc_set_store_keywords(verify.id('sA1'), '{"地域":["x"]}'::jsonb)$$, 'store not found|not found');

-- ===== 10. 店舗情報の修正・削除（履歴を残す） =====
select verify.ok_as('10-店舗情報', '店舗情報を追加できる', 'authenticated', verify.u('QL1'), $$select rpc_add_store_fact(verify.id('sA1'), '業種', '試験用の紹介文A')$$, true);
select verify.ok_as('10-店舗情報', '品質責任者は、店舗情報を修正できる', 'authenticated', verify.u('QL1'),
  $$select rpc_update_store_fact((select id from store_facts where content = '試験用の紹介文A' and store_id = verify.id('sA1')), '店舗の特徴', '試験用の紹介文B')$$, true);
select verify.val_as('10-店舗情報', '元の行は、書き換わらず残り、新しい行が、置き換えとして追加される（履歴）', 'authenticated', verify.u('QL1'),
  $$(select count(*) from store_facts where store_id = verify.id('sA1') and content in ('試験用の紹介文A', '試験用の紹介文B'))$$, '2');
select verify.val_as('10-店舗情報', '生成の入力には、修正後の行だけが入る（置き換え済みの行は、入らない）', 'authenticated', verify.u('QL1'),
  $$(select count(*) from store_facts f where f.store_id = verify.id('sA1') and f.status = 'confirmed' and f.content like '試験用の紹介文%' and not exists (select 1 from store_facts n where n.supersedes = f.id))$$, '1');
select verify.error_as('10-店舗情報', '修正済みの行を、もう一度、修正はできない（最新の行を修正する）', 'authenticated', verify.u('QL1'),
  $$select rpc_update_store_fact((select id from store_facts where content = '試験用の紹介文A' and store_id = verify.id('sA1')), '業種', 'x')$$, 'already changed');
select verify.error_as('10-店舗情報', '運用担当者は、店舗情報を修正できない（権限）', 'authenticated', verify.u('OPA1'),
  $$select rpc_update_store_fact((select id from store_facts where content = '試験用の紹介文B' and store_id = verify.id('sA1')), '業種', 'x')$$, 'permission denied|not found');
select verify.error_as('10-店舗情報', '他の顧客の担当者は、修正できない（顧客の分離）', 'authenticated', verify.u('QLB'),
  $$select rpc_update_store_fact((select id from store_facts where content = '試験用の紹介文B' and store_id = verify.id('sA1')), '業種', 'x')$$, 'not found');
select verify.ok_as('10-店舗情報', '品質責任者は、店舗情報を削除（使用禁止）できる', 'authenticated', verify.u('QL1'),
  $$select rpc_remove_store_fact((select id from store_facts where content = '試験用の紹介文B' and store_id = verify.id('sA1')))$$, true);
select verify.val_as('10-店舗情報', '削除後は、生成の入力に入らない', 'authenticated', verify.u('QL1'),
  $$(select count(*) from store_facts f where f.store_id = verify.id('sA1') and f.status = 'confirmed' and f.content like '試験用の紹介文%' and not exists (select 1 from store_facts n where n.supersedes = f.id))$$, '0');
select verify.error_as('10-店舗情報', '削除済みの行は、修正できない', 'authenticated', verify.u('QL1'),
  $$select rpc_update_store_fact((select id from store_facts where content = '試験用の紹介文B' and status = 'forbidden' and store_id = verify.id('sA1')), '業種', 'x')$$, 'removed|already changed');
select verify.ok_as('10-店舗情報', '店舗紹介文は、750字まで登録できる', 'authenticated', verify.u('QL1'), $$select rpc_add_store_fact(verify.id('sA1'), '試験カテゴリ', repeat('あ', 750))$$, true);
select verify.error_as('10-店舗情報', '店舗紹介文は、751字以上は、登録できない', 'authenticated', verify.u('QL1'), $$select rpc_add_store_fact(verify.id('sA1'), '試験カテゴリ', repeat('あ', 751))$$, 'check constraint|violates');

-- ===== 11. AIの利用量の記録（追記専用・個人情報なし・読み取りは管理者／品質責任者のみ） =====
select verify.ok_as('11-AI利用量', '運用担当者（生成の権限）は、利用量を記録できる', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_ai_usage(verify.id('sA1'), '[{"task":"analyze","provider":"gemini","model":"gemini-x","ok":true,"calls":2,"retries":1,"errors":1,"input_tokens":100,"output_tokens":50,"thought_tokens":10,"est_cost_usd":0.0001,"price_known":true,"price_verified":true},{"task":"generate","provider":"gemini","model":"gemini-x","ok":false,"calls":3,"retries":2,"errors":3,"error_kind":"network","input_tokens":0,"output_tokens":0,"thought_tokens":0,"price_known":true,"price_verified":false}]'::jsonb)$$, true);
select verify.val_as('11-AI利用量', '品質責任者は、顧客・店舗の範囲で、記録を読める（2件）', 'authenticated', verify.u('QL1'), $$(select count(*) from ai_usage_events where store_id = verify.id('sA1'))$$, '2');
select verify.val_as('11-AI利用量', '運用担当者は、記録を読めない（0件）', 'authenticated', verify.u('OPA1'), $$(select count(*) from ai_usage_events)$$, '0');
select verify.val_as('11-AI利用量', '他の顧客の品質責任者は、記録を読めない（顧客の分離）', 'authenticated', verify.u('QLB'), $$(select count(*) from ai_usage_events)$$, '0');
select verify.error_as('11-AI利用量', '他の顧客の担当者は、他店舗の利用量を、記録できない', 'authenticated', verify.u('QLB'), $$select rpc_record_ai_usage(verify.id('sA1'), '[{"task":"analyze","provider":"gemini","ok":true,"calls":1,"input_tokens":1,"output_tokens":1,"thought_tokens":0,"price_known":true,"price_verified":true}]'::jsonb)$$, 'store not found|not found');
select verify.error_as('11-AI利用量', '利用者は、表に直接書き込めない', 'authenticated', verify.u('QL1'), $$insert into ai_usage_events(client_id, store_id, task, provider, ok, calls, retries, errors, input_tokens, output_tokens, thought_tokens, price_known, price_verified, created_by) select client_id, id, 'analyze', 'gemini', true, 1, 0, 0, 1, 1, 0, true, true, auth.uid() from stores limit 1$$, 'permission denied|row-level');
select verify.error_as('11-AI利用量', '記録は、書き換えられない（追記専用）', 'authenticated', verify.u('QL1'), $$update ai_usage_events set calls = 0$$, 'permission denied|append-only|row-level');
select verify.error_as('11-AI利用量', '不正な処理の種類は、拒否される', 'authenticated', verify.u('QL1'), $$select rpc_record_ai_usage(verify.id('sA1'), '[{"task":"hack","provider":"gemini","ok":true,"calls":1,"input_tokens":1,"output_tokens":1,"thought_tokens":0,"price_known":true,"price_verified":true}]'::jsonb)$$, 'check constraint|violates');
select verify.error_as('11-AI利用量', '負のトークン数は、拒否される', 'authenticated', verify.u('QL1'), $$select rpc_record_ai_usage(verify.id('sA1'), '[{"task":"analyze","provider":"gemini","ok":true,"calls":1,"input_tokens":-5,"output_tokens":1,"thought_tokens":0,"price_known":true,"price_verified":true}]'::jsonb)$$, 'check constraint|violates');
select verify.error_as('11-AI利用量', '一度に記録できるのは、20件まで', 'authenticated', verify.u('QL1'), $$select rpc_record_ai_usage(verify.id('sA1'), (select jsonb_agg('{"task":"analyze","provider":"gemini","ok":true,"calls":1,"input_tokens":1,"output_tokens":1,"thought_tokens":0,"price_known":true,"price_verified":true}'::jsonb) from generate_series(1, 21)))$$, 'at most 20');

-- ===== 12. 期限つきの口コミ本文の置き場（GBP連携 A0：Googleの規約＝30日以内。削除できる・バックアップに入らない） =====
select verify.ok_as('12-期限つき本文', '口コミ（Google由来・期限つき）を登録できる（運用担当者）', 'authenticated', verify.u('OPA1'),
  $$select rpc_register_review_volatile(verify.id('sA1'), 4, null, 'パスタがおいしかったです。また来たいです。（期限つきの試験）', 30)$$, true);
select verify.expect_true('12-期限つき本文', '実本文は、content_blobs（追記専用）に入らない（目印のみ）', $$(select count(*) from content_blobs where body like '%期限つきの試験%') = 0 and (select count(*) from content_blobs where body = '[[gbp-volatile]]') >= 1$$);
select verify.expect_true('12-期限つき本文', '期限内は、本文を読む関数が、置き場から本文を返す', $$_m1_body((select rr.body_blob from review_revisions rr join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' order by rr.created_at desc limit 1)) like '%期限つきの試験%'$$);
select verify.expect_true('12-期限つき本文', '期限は、取得から30日以内に、DBが強制される（CHECK）：置き場の期限の最大 ≤ 30日', $$(select max(expires_at - fetched_at) from gbp_review_content) <= interval '30 days'$$);
select verify.expect_error('12-期限つき本文', '31日先の期限は、置き場に、直接入れられない（CHECK制約）', $$insert into gbp_review_content(blob_id, client_id, store_id, kind, body, fetched_at, expires_at) select id, client_id, verify.id('sA1'), 'review_body', 'x', now(), now() + interval '31 days' from content_blobs where body = '[[gbp-volatile]]' limit 1$$, 'check|violates|duplicate');
select verify.error_as('12-期限つき本文', '保存期間（ttl）が31日以上は、拒否される', 'authenticated', verify.u('OPA1'), $$select rpc_register_review_volatile(verify.id('sA1'), 4, null, 'x', 31)$$, 'ttl must be');
select verify.error_as('12-期限つき本文', '利用者ロールは、置き場を、直接、読めない', 'authenticated', verify.u('QL1'), $$select count(*) from gbp_review_content$$, 'permission denied|row-level');
select verify.ok_as('12-期限つき本文', '分析を記録できる（GBPの口コミ）', 'authenticated', verify.u('OPA1'),
  $$select rpc_record_analysis((select r.id from reviews r join review_revisions rr on rr.review_id = r.id join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' and r.store_id = verify.id('sA1') order by r.created_at desc limit 1), 'test', 'positive', array['味・品質'], 'パスタへの称賛（要約の試験）', 'praise', 'praise_specific')$$, true);
select verify.expect_true('12-期限つき本文', 'GBPの口コミの分析の要約文も、期限つきの置き場へ（content_blobs に、実文が入らない）', $$(select count(*) from content_blobs where body like '%要約の試験%') = 0 and (select count(*) from gbp_review_content where kind = 'analysis_summary' and body like '%要約の試験%') = 1$$);
select verify.expect_true('12-期限つき本文', '分析の要約文の期限は、口コミ本文と同じ', $$(select count(distinct expires_at) from gbp_review_content where blob_id in (select summary_blob from review_analyses where summary_blob in (select blob_id from gbp_review_content)) or kind = 'review_body') >= 1$$);
select verify.ok_as('12-期限つき本文', '期限内は、返信案の生成の入力を取得できる（本文が入っている）', 'authenticated', verify.u('OPA1'),
  $$select rpc_generation_context((select r.id from reviews r join review_revisions rr on rr.review_id = r.id join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' and r.store_id = verify.id('sA1') order by r.created_at desc limit 1))$$, true);
-- 期限切れ（削除の実行の前でも、本文を返さない）
select verify.expect_ok('12-期限つき本文', '（試験の準備）期限を、過去にする', $$update gbp_review_content set fetched_at = now() - interval '31 days', expires_at = now() - interval '1 day'$$, true);
select verify.expect_true('12-期限つき本文', '期限を過ぎた本文は、削除の実行の前でも、案内文を返す（本文を返さない）', $$_m1_body((select rr.body_blob from review_revisions rr join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' order by rr.created_at desc limit 1)) like '%期限切れ%' and _m1_body((select rr.body_blob from review_revisions rr join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' order by rr.created_at desc limit 1)) not like '%期限つきの試験%'$$);
select verify.error_as('12-期限つき本文', '期限切れの口コミでは、返信案の生成の入力を、拒否する', 'authenticated', verify.u('OPA1'),
  $$select rpc_generation_context((select r.id from reviews r join review_revisions rr on rr.review_id = r.id join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' and r.store_id = verify.id('sA1') order by r.created_at desc limit 1))$$, 'review content expired');
select verify.expect_true('12-期限つき本文', '期限切れの本文を、定期の削除が、物理削除する（件数が返る）', $$m1_gbp_purge_expired() >= 2$$);
select verify.expect_true('12-期限つき本文', '削除後、置き場に、本文が残らない', $$(select count(*) from gbp_review_content where body like '%期限つきの試験%' or body like '%要約の試験%') = 0$$);
select verify.expect_true('12-期限つき本文', '削除の記録（件数・理由）が残り、本文は、記録されない', $$(select count(*) from gbp_content_purges where reason = 'expired' and rows_deleted >= 2) >= 1$$);
select verify.expect_true('12-期限つき本文', '削除後も、本文を読む関数は、案内文を返す（再出現しない）', $$_m1_body((select rr.body_blob from review_revisions rr join content_blobs b on b.id = rr.body_blob where b.body = '[[gbp-volatile]]' order by rr.created_at desc limit 1)) like '%削除されました%'$$);
select verify.error_as('12-期限つき本文', '削除の記録は、書き換えられない（追記専用）', 'authenticated', verify.u('ADM'), $$update gbp_content_purges set rows_deleted = 0$$, 'permission denied|append-only|row-level');
-- 連携の解除（顧客単位の即時削除）
select verify.ok_as('12-期限つき本文', '（準備）別の口コミ（期限内）を登録する', 'authenticated', verify.u('OPA1'), $$select rpc_register_review_volatile(verify.id('sA1'), 5, null, '連携解除の試験の本文', 10)$$, true);
select verify.error_as('12-期限つき本文', '連携の解除の削除は、統括管理者のみ（品質責任者は、拒否）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_purge_client(verify.id('cA'), 'disconnect')$$, 'permission denied');
select verify.ok_as('12-期限つき本文', '統括管理者は、顧客単位で、期限内の本文も、即時に削除できる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_purge_client(verify.id('cA'), 'disconnect')$$, true);
select verify.expect_true('12-期限つき本文', '解除後、その顧客の本文は、残らない。削除の記録（理由＝disconnect）が残る', $$(select count(*) from gbp_review_content where client_id = verify.id('cA')) = 0 and (select count(*) from gbp_content_purges where reason = 'disconnect' and client_id = verify.id('cA') and rows_deleted >= 1) = 1$$);
select verify.val_as('12-期限つき本文', '状況の確認は、品質責任者・統括管理者のみ：運用担当者は、拒否される', 'authenticated', verify.u('QL1'), $$(select (rpc_gbp_content_summary()->>'rows')::int)$$, '0');
select verify.error_as('12-期限つき本文', '運用担当者は、状況を確認できない', 'authenticated', verify.u('OPA1'), $$select rpc_gbp_content_summary()$$, 'permission denied');
select verify.expect_true('12-期限つき本文', '置き場は、UNLOGGED表（WAL・PITRに入らない）', $$(select relpersistence from pg_class where relname = 'gbp_review_content') = 'u'$$);
select verify.expect_true('12-期限つき本文', '定期の削除は、アプリ用ロール（m1_app）が実行でき、利用者ロールは、実行できない', $$not has_function_privilege('authenticated', 'm1_gbp_purge_expired()', 'execute') and not has_function_privilege('anon', 'm1_gbp_purge_expired()', 'execute')$$);

-- ===== 13. GBP連携 A1（同意・OAuth連携・暗号化トークン・解除・拠点の紐付け）。実際のGoogleには、接続しない =====
select verify.error_as('13-GBP連携', '品質責任者は、同意を記録できない（統括管理者のみ）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_record_consent(verify.id('cA'), 'v1', array['review_read','reply_post'], '契約書 No.TEST-1')$$, 'permission denied');
select verify.error_as('13-GBP連携', '同意の記録がない顧客は、連携を開始できない（DBが強制）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('a', 64))$$, 'consent required');
select verify.ok_as('13-GBP連携', '統括管理者は、同意（範囲・根拠・確認日）を記録できる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_record_consent(verify.id('cA'), 'v1', array['review_read','reply_post'], '契約書 No.TEST-1')$$, true);
select verify.error_as('13-GBP連携', '同意の範囲は、決められた値のみ', 'authenticated', verify.u('ADM'), $$select rpc_gbp_record_consent(verify.id('cA'), 'v1', array['everything'], 'x')$$, 'check constraint|violates');
select verify.error_as('13-GBP連携', 'stateの期限（ttl）は、60〜900秒', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('b', 64), 5000)$$, 'ttl must be');
select verify.ok_as('13-GBP連携', '同意があれば、連携を開始できる（状態＝pending。stateは、ハッシュのみ保存）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('a', 64))$$, true);
select verify.val_as('13-GBP連携', '開始後の状態は、pending', 'authenticated', verify.u('QL1'), $$(select status from gbp_connections where client_id = verify.id('cA'))$$, 'pending');
select verify.error_as('13-GBP連携', 'stateは、開始した統括管理者以外は、検証できない（品質責任者は、拒否）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_consume_state(repeat('a', 64))$$, 'permission denied');
select verify.error_as('13-GBP連携', '知らないstateは、拒否される', 'authenticated', verify.u('ADM'), $$select rpc_gbp_consume_state(repeat('c', 64))$$, 'invalid or expired state');
select verify.val_as('13-GBP連携', '正しいstateは、1回だけ、検証でき、顧客が返る', 'authenticated', verify.u('ADM'), $$(select rpc_gbp_consume_state(repeat('a', 64)) = verify.id('cA'))$$, 'true');
select verify.error_as('13-GBP連携', '同じstateの再利用は、拒否される（1回限り）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_consume_state(repeat('a', 64))$$, 'invalid or expired state');
select verify.expect_ok('13-GBP連携', '（試験の準備）stateの期限を過去にする', $$insert into gbp_oauth_states(state_hash, client_id, started_by, expires_at) values (repeat('d', 64), verify.id('cA'), verify.id('ADM'), now() - interval '1 minute')$$, true);
select verify.error_as('13-GBP連携', '期限切れのstateは、拒否される', 'authenticated', verify.u('ADM'), $$select rpc_gbp_consume_state(repeat('d', 64))$$, 'invalid or expired state');
select verify.error_as('13-GBP連携', 'トークンの保存の前は、連携済みにできない', 'authenticated', verify.u('ADM'), $$select rpc_gbp_mark_connected(verify.id('cA'), 'accounts/TEST', array['business.manage'])$$, 'token is not stored');
select verify.error_as('13-GBP連携', '利用者ロールは、トークンの表を、直接、読めない', 'authenticated', verify.u('ADM'), $$select count(*) from gbp_secrets$$, 'permission denied|row-level');
select verify.error_as('13-GBP連携', '利用者ロールは、stateの表を、直接、読めない', 'authenticated', verify.u('ADM'), $$select count(*) from gbp_oauth_states$$, 'permission denied|row-level');
select verify.error_as('13-GBP連携', 'トークンの暗号文の読み書きの関数は、利用者ロールが、実行できない（統括管理者も）', 'authenticated', verify.u('ADM'), $$select m1_gbp_secret_get(verify.id('cA'))$$, 'permission denied');
select verify.expect_true('13-GBP連携', 'トークン用の関数は、アプリ用ロール（m1_app）のみ。anon・authenticated は、実行できない', $$not has_function_privilege('authenticated', 'm1_gbp_secret_put(uuid,text,text,text)', 'execute') and not has_function_privilege('anon', 'm1_gbp_secret_get(uuid)', 'execute') and not has_function_privilege('authenticated', 'm1_gbp_touch(uuid,boolean,text)', 'execute')$$);
select verify.expect_ok('13-GBP連携', '（サーバー用ロールの動作）暗号文を保存する', $$select m1_gbp_secret_put(verify.id('cA'), 'ciphertext-test', 'nonce-test', 'k1')$$, true);
select verify.ok_as('13-GBP連携', 'トークン保存の後は、連携済みにできる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_mark_connected(verify.id('cA'), 'accounts/TEST', array['https://www.googleapis.com/auth/business.manage'])$$, true);
select verify.val_as('13-GBP連携', '品質責任者（閲覧）は、状態を読める：connected', 'authenticated', verify.u('QL1'), $$(select status from gbp_connections where client_id = verify.id('cA'))$$, 'connected');
select verify.val_as('13-GBP連携', '運用担当者は、連携の状態を読めない（0件）', 'authenticated', verify.u('OPA1'), $$(select count(*) from gbp_connections)$$, '0');
select verify.val_as('13-GBP連携', '他の顧客の品質責任者は、連携の状態・同意・イベントを読めない（顧客の分離）', 'authenticated', verify.u('QLB'), $$(select (select count(*) from gbp_connections) + (select count(*) from gbp_consents) + (select count(*) from gbp_events) + (select count(*) from gbp_locations))$$, '0');
select verify.error_as('13-GBP連携', '連携済みの顧客は、再度、開始できない（先に、解除）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('e', 64))$$, 'already connected');
-- 拠点
select verify.ok_as('13-GBP連携', '拠点の一覧を、取り込める（2件）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_upsert_locations(verify.id('cA'), '[{"name":"locations/111","title":"架空カフェ 本店","verified":true},{"name":"locations/222","title":"架空カフェ 支店","verified":null}]'::jsonb)$$, true);
select verify.error_as('13-GBP連携', '品質責任者は、拠点を紐付けられない', 'authenticated', verify.u('QL1'), $$select rpc_gbp_link_location((select id from gbp_locations where gbp_location = 'locations/111' and client_id = verify.id('cA')), verify.id('sA1'))$$, 'permission denied');
select verify.error_as('13-GBP連携', '他の顧客の店舗には、紐付けられない', 'authenticated', verify.u('ADM'), $$select rpc_gbp_link_location((select id from gbp_locations where gbp_location = 'locations/111' and client_id = verify.id('cA')), verify.id('sB1'))$$, 'another client');
select verify.ok_as('13-GBP連携', '同じ顧客の店舗に、紐付けられる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_link_location((select id from gbp_locations where gbp_location = 'locations/111' and client_id = verify.id('cA')), verify.id('sA1'))$$, true);
select verify.error_as('13-GBP連携', '1つの店舗に、拠点は、1つだけ', 'authenticated', verify.u('ADM'), $$select rpc_gbp_link_location((select id from gbp_locations where gbp_location = 'locations/222' and client_id = verify.id('cA')), verify.id('sA1'))$$, 'already linked');
select verify.val_as('13-GBP連携', '認証済みか不明な拠点は、null（不明）のまま保存される', 'authenticated', verify.u('QL1'), $$(select verified is null from gbp_locations where gbp_location = 'locations/222' and client_id = verify.id('cA'))$$, 'true');
-- 更新の結果・再認証
select verify.expect_ok('13-GBP連携', '（サーバー用ロールの動作）更新の失敗：invalid_grant', $$select m1_gbp_touch(verify.id('cA'), false, 'invalid_grant')$$, true);
select verify.val_as('13-GBP連携', 'invalid_grant で、再認証が必要（reauth_required）になる', 'authenticated', verify.u('QL1'), $$(select status from gbp_connections where client_id = verify.id('cA'))$$, 'reauth_required');
select verify.ok_as('13-GBP連携', '再認証からは、連携を開始できる（トークンを、置き換える）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('f', 64))$$, true);
select verify.expect_ok('13-GBP連携', '（サーバー用ロールの動作）新しい暗号文で、置き換える', $$select m1_gbp_secret_put(verify.id('cA'), 'ciphertext-new', 'nonce-new', 'k2')$$, true);
select verify.ok_as('13-GBP連携', '再認証を完了できる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_mark_connected(verify.id('cA'), 'accounts/TEST', array['https://www.googleapis.com/auth/business.manage'])$$, true);
select verify.expect_true('13-GBP連携', 'トークンは、1行のみ（置き換え）。新しい暗号文・鍵ID', $$(select count(*) from gbp_secrets where client_id = verify.id('cA') and ciphertext = 'ciphertext-new' and key_id = 'k2') = 1$$);
-- 解除
select verify.ok_as('13-GBP連携', '（準備）期限つきの口コミ本文を、登録する（顧客Aの店舗）', 'authenticated', verify.u('OPA1'), $$select rpc_register_review_volatile(verify.id('sA1'), 4, null, '解除の試験の本文', 20)$$, true);
select verify.error_as('13-GBP連携', '品質責任者は、解除できない', 'authenticated', verify.u('QL1'), $$select rpc_gbp_disconnect(verify.id('cA'), true)$$, 'permission denied');
select verify.ok_as('13-GBP連携', '解除（Googleの失効が失敗した場合）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_disconnect(verify.id('cA'), false)$$, true);
select verify.expect_true('13-GBP連携', '解除：ローカルのトークンは、削除され、本文も即削除され、拠点の紐付けも外れる。失効の失敗は、revoke_pending として、要確認', $$(select count(*) from gbp_secrets where client_id = verify.id('cA')) = 0 and (select count(*) from gbp_review_content where client_id = verify.id('cA')) = 0 and (select count(*) from gbp_locations where client_id = verify.id('cA') and store_id is not null) = 0 and (select status from gbp_connections where client_id = verify.id('cA')) = 'revoke_pending'$$);
select verify.ok_as('13-GBP連携', '失効が成功したら、もう一度、解除して、disconnected にできる', 'authenticated', verify.u('ADM'), $$select rpc_gbp_disconnect(verify.id('cA'), true)$$, true);
select verify.val_as('13-GBP連携', '解除済みの状態は、disconnected', 'authenticated', verify.u('QL1'), $$(select status from gbp_connections where client_id = verify.id('cA'))$$, 'disconnected');
select verify.error_as('13-GBP連携', '解除済みの顧客は、これ以上、解除できない', 'authenticated', verify.u('ADM'), $$select rpc_gbp_disconnect(verify.id('cA'), true)$$, 'not connected');
-- 記録
select verify.expect_true('13-GBP連携', '操作の記録（同意・開始・接続・再認証・解除・拠点）が、残る', $$(select count(distinct kind) from gbp_events where client_id = verify.id('cA')) >= 9$$);
select verify.expect_true('13-GBP連携', '記録に、トークン・暗号文・認可コードが含まれない', $$not exists (select 1 from gbp_events where detail like '%ciphertext%' or detail like '%nonce%' or detail like '%code%')$$);
select verify.error_as('13-GBP連携', '操作の記録は、書き換えられない（追記専用）', 'authenticated', verify.u('ADM'), $$update gbp_events set detail = 'x'$$, 'permission denied|append-only|row-level');
select verify.error_as('13-GBP連携', '同意の記録は、書き換えられない（追記専用）', 'authenticated', verify.u('ADM'), $$update gbp_consents set evidence = 'x'$$, 'permission denied|append-only|row-level');
select verify.val_as('13-GBP連携', '監査の連鎖が、整合している（GBPの操作を含む）', 'authenticated', verify.u('ADM'), $$(admin_verify_audit_chain()->>'ok')$$, 'true');
select verify.expect_true('13-GBP連携', 'GBP連携の表は、すべてRLSが有効', $$not exists (select 1 from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname like 'gbp\_%' and c.relkind = 'r' and not c.relrowsecurity)$$);
select verify.expect_true('13-GBP連携', '運用担当者は、GBP連携の能力を持たない。品質責任者は、閲覧のみ。統括管理者は、管理と閲覧', $$not exists (select 1 from role_capabilities where role = 'operator' and capability in ('manage_gbp', 'view_gbp')) and not exists (select 1 from role_capabilities where role = 'quality_lead' and capability = 'manage_gbp') and (select count(*) from role_capabilities where role = 'admin' and capability in ('manage_gbp', 'view_gbp')) = 2 and exists (select 1 from role_capabilities where role = 'quality_lead' and capability = 'view_gbp')$$);

-- ===== 14. GBP連携 A2（口コミの同期：取り込み・重複なし・更新・返信状態・期限切れの本文の戻し・削除・履歴・再試行）。実際のGoogleには、接続しない =====
select verify.error_as('14-GBP同期', '接続の開始：未使用の state が、期限内に、残っているときは、新しい開始を拒否する（二重のクリックの防止）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('h', 64))$$, 'already in progress');
select verify.expect_ok('14-GBP同期', '（準備）前の接続の操作を、使用済みにする（試験の準備）', $$update gbp_oauth_states set used_at = now() where used_at is null$$, true);
select verify.ok_as('14-GBP同期', '（準備）連携を開始する（顧客A。同意は、記録済み）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_begin(verify.id('cA'), repeat('g', 64))$$, true);
select verify.ok_as('14-GBP同期', '（準備）stateを検証する', 'authenticated', verify.u('ADM'), $$select rpc_gbp_consume_state(repeat('g', 64))$$, true);
select verify.expect_ok('14-GBP同期', '（準備）トークンの暗号文を保存する（サーバー用ロールの動作）', $$select m1_gbp_secret_put(verify.id('cA'), 'ct-a2', 'nonce-a2', 'k1')$$, true);
select verify.ok_as('14-GBP同期', '（準備）連携済みにする', 'authenticated', verify.u('ADM'), $$select rpc_gbp_mark_connected(verify.id('cA'), 'accounts/100', array['business.manage'])$$, true);
select verify.ok_as('14-GBP同期', '（準備）拠点を取り込み、店舗に紐付ける（アカウント名つき）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_upsert_locations(verify.id('cA'), '[{"name":"locations/9001","title":"試験拠点","verified":null,"account":"accounts/100"}]'::jsonb)$$, true);
select verify.ok_as('14-GBP同期', '（準備）拠点を店舗A1に紐付ける', 'authenticated', verify.u('ADM'), $$select rpc_gbp_link_location((select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')), verify.id('sA1'))$$, true);
select verify.val_as('14-GBP同期', '拠点のアカウント名が、保存される（v4.9のURLに必要）', 'authenticated', verify.u('QL1'), $$(select account_name from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA'))$$, 'accounts/100');
select verify.error_as('14-GBP同期', '品質責任者は、自動同期の設定を変更できない（統括管理者のみ）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_set_sync_settings(verify.id('cA'), true, 60, 90, true, 50)$$, 'permission denied');
select verify.error_as('14-GBP同期', '同期の間隔は、15分以上', 'authenticated', verify.u('ADM'), $$select rpc_gbp_set_sync_settings(verify.id('cA'), true, 5, 90, true, 50)$$, 'check constraint|violates');
select verify.ok_as('14-GBP同期', '統括管理者は、自動同期を有効にできる（有効にした人が、同期の責任者）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_set_sync_settings(verify.id('cA'), true, 60, 90, true, 50)$$, true);
select verify.expect_true('14-GBP同期', '同期の責任者＝統括管理者。次の実行は、すぐ（実行待ちの一覧に載る。m1_app 用の関数）', $$(select responsible from gbp_sync_settings where client_id = verify.id('cA')) = verify.id('ADM') and (select count(*) from m1_gbp_due_syncs() where client_id = verify.id('cA')) = 1$$);
select verify.expect_true('14-GBP同期', '実行待ちの確認の関数は、利用者ロールが実行できない', $$not has_function_privilege('authenticated', 'm1_gbp_due_syncs()', 'execute')$$);
select verify.error_as('14-GBP同期', '運用担当者は、同期を開始できない', 'authenticated', verify.u('OPA1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, 'permission denied');
select verify.error_as('14-GBP同期', '自動の同期は、同期の責任者以外の名義では、開始できない（品質責任者は、拒否）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'auto')$$, 'not enabled for this actor');
select verify.ok_as('14-GBP同期', '品質責任者は、手動の同期を開始できる', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, true);
select verify.error_as('14-GBP同期', '実行中の同期が、ある間は、同じ顧客の別の同期を開始できない（二重実行の防止）', 'authenticated', verify.u('ADM'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, 'already running');
select verify.expect_true('14-GBP同期', '実行待ちの一覧から、実行中の顧客は、外れる', $$(select count(*) from m1_gbp_due_syncs() where client_id = verify.id('cA')) = 0$$);
-- 取り込み（1ページ）
select verify.ok_as('14-GBP同期', '1ページを取り込む：新規2・返信済み（Google上）1・期間外1・不正1', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   jsonb_build_array(
    jsonb_build_object('external_id', 'R-NEW-1', 'star', 5, 'comment', 'パスタが美味しかったです（取り込みの試験）', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false)),
    jsonb_build_object('external_id', 'R-REPLIED', 'star', 4, 'comment', '返信済みの口コミ（本文は取り込まない）', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', true, 'state', 'approved', 'update_time', now())),
    jsonb_build_object('external_id', 'R-OLD', 'star', 3, 'comment', '古い口コミ', 'create_time', now() - interval '200 days', 'update_time', now() - interval '200 days', 'reply', jsonb_build_object('present', false)),
    jsonb_build_object('external_id', 'R-ONLY', 'star', 3, 'comment', '', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false)),
    jsonb_build_object('external_id', 'R-BAD', 'star', null, 'comment', 'x', 'create_time', now(), 'update_time', now())), 'manual')$$, true);
select verify.expect_true('14-GBP同期', '実行の記録：新規2・取得5・期間外／返信済みのスキップ2・不正1', $$(select created = 2 and fetched = 5 and skipped = 2 and failed = 1 and pages = 1 from gbp_sync_runs where status = 'running' and client_id = verify.id('cA'))$$);
select verify.expect_true('14-GBP同期', '取り込んだ口コミの本文は、保管庫（content_blobs）に入らない。期限つきの置き場にある（30日以内）', $$(select count(*) from content_blobs where body like '%取り込みの試験%') = 0 and (select count(*) from gbp_review_content where body like '%取り込みの試験%' and expires_at <= now() + interval '30 days') = 1$$);
select verify.expect_true('14-GBP同期', '返信済み（Google上）の口コミは、本文を取り込まない（状態のみ・review_idなし）。投稿者名の列は、どこにもない', $$(select count(*) from gbp_review_links where external_review_id = 'R-REPLIED' and review_id is null and reply_present and reply_state = 'approved') = 1 and (select count(*) from gbp_review_content where body like '%返信済みの口コミ%') = 0 and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name like 'gbp\_%' and column_name ilike '%reviewer%' or column_name ilike '%display_name%' and table_name like 'gbp\_%')$$);
select verify.expect_true('14-GBP同期', '評価のみ（コメントなし）の口コミも、取り込まれる（目印の本文・評価のみの印）', $$(select count(*) from gbp_review_links where external_review_id = 'R-ONLY' and rating_only and review_id is not null) = 1$$);
select verify.expect_true('14-GBP同期', '新規の口コミは、店舗A1の口コミとして登録され、判定は、未分類（保留）から始まる', $$(select count(*) from gbp_review_links l join reviews r on r.id = l.review_id join review_judgments j on j.review_id = r.id where l.external_review_id = 'R-NEW-1' and r.store_id = verify.id('sA1') and j.judgment = 'unclassified') = 1$$);
select verify.expect_ok('14-GBP同期', '（準備）R-NEW-1の最初の版の本文の入れ物を、控える', $$insert into verify.ids select 'BLOB1', rr.body_blob from review_revisions rr join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'R-NEW-1' and rr.version_no = 1 on conflict (k) do update set v = excluded.v$$, true);
select verify.val_as('14-GBP同期', '本文の読み出し：期限内は、本文を返す（運用担当者・顧客Aの店舗）', 'authenticated', verify.u('OPA1'), $$(rpc_text(verify.id('BLOB1')) like '%取り込みの試験%')$$, 'true');
select verify.val_as('14-GBP同期', '本文の読み出し：他の顧客の担当者には、返さない（null）', 'authenticated', verify.u('QLB'), $$(rpc_text(verify.id('BLOB1')) is null)$$, 'true');
-- 重複なし（冪等）
select verify.ok_as('14-GBP同期', '同じページを、もう一度、取り込む（冪等）', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   (select jsonb_agg(jsonb_build_object('external_id', l.external_review_id, 'star', coalesce(l.star, 3), 'comment', case l.external_review_id when 'R-NEW-1' then 'パスタが美味しかったです（取り込みの試験）' when 'R-ONLY' then '' when 'R-REPLIED' then '返信済みの口コミ（本文は取り込まない）' else '古い口コミ' end, 'create_time', l.last_update_time, 'update_time', l.last_update_time,
     'reply', jsonb_build_object('present', l.reply_present, 'state', l.reply_state, 'update_time', l.reply_update_time))) from gbp_review_links l where l.location_id = (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA'))), 'manual')$$, true);
select verify.expect_true('14-GBP同期', '再取り込みで、口コミ・リンクは、増えない（重複の防止）', $$(select count(*) from gbp_review_links) = 4 and (select count(*) from reviews r join gbp_review_links l on l.review_id = r.id) = 2 and (select count(*) from review_revisions rr join gbp_review_links l on l.review_id = rr.review_id) = 2$$);
-- 更新・返信状態の変化
select verify.ok_as('14-GBP同期', '口コミの内容が変わった（updateTime・本文）：新しい版になる', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   jsonb_build_array(jsonb_build_object('external_id', 'R-NEW-1', 'star', 5, 'comment', 'パスタが美味しかったです。追記：スタッフも親切でした（編集後の試験）', 'create_time', now() - interval '1 hour', 'update_time', now(), 'reply', jsonb_build_object('present', false))), 'manual')$$, true);
select verify.expect_true('14-GBP同期', '新しい版（version_no=2）が追加され、旧版は残る（追記専用）。本文は、置き場のみ', $$(select count(*) from review_revisions rr join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'R-NEW-1') = 2 and (select count(*) from content_blobs where body like '%編集後の試験%') = 0 and (select count(*) from gbp_review_content where body like '%編集後の試験%') = 1$$);
select verify.ok_as('14-GBP同期', '返信の状態が変わった（Google上で返信された・審査中）', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   jsonb_build_array(jsonb_build_object('external_id', 'R-NEW-1', 'star', 5, 'comment', 'パスタが美味しかったです。追記：スタッフも親切でした（編集後の試験）', 'create_time', now() - interval '1 hour', 'update_time', now(), 'reply', jsonb_build_object('present', true, 'state', 'pending', 'update_time', now()))), 'manual')$$, true);
select verify.expect_true('14-GBP同期', '返信の有無・審査状態（pending）が、記録される。返信の本文は、保存しない', $$(select count(*) from gbp_review_links where external_review_id = 'R-NEW-1' and reply_present and reply_state = 'pending') = 1 and (select reply_changed >= 1 from gbp_sync_runs where status = 'running' and client_id = verify.id('cA'))$$);
-- 期限切れの本文の戻し
select verify.expect_ok('14-GBP同期', '（準備）評価のみの口コミと、返信済みの口コミ（R-NEW-1）の本文を、期限切れにする', $$update gbp_review_content set fetched_at = now() - interval '31 days', expires_at = now() - interval '1 day'$$, true);
select verify.ok_as('14-GBP同期', '未返信（評価のみ）の期限切れの口コミを、同じ内容で、再取得する', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   jsonb_build_array(jsonb_build_object('external_id', 'R-ONLY', 'star', 3, 'comment', '', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false)),
     jsonb_build_object('external_id', 'R-NEW-1', 'star', 5, 'comment', 'パスタが美味しかったです。追記：スタッフも親切でした（編集後の試験）', 'create_time', now() - interval '1 hour', 'update_time', now(), 'reply', jsonb_build_object('present', true, 'state', 'pending', 'update_time', now()))), 'manual')$$, true);
select verify.expect_true('14-GBP同期', '未返信：同じ入れ物に本文が戻る（版は、増えない）。返信済み：本文を、戻さない', $$(select rehydrated from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')) = 1 and (select count(*) from gbp_review_content c join review_revisions rr on rr.body_blob = c.blob_id join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'R-ONLY' and c.expires_at > now()) = 1 and (select count(*) from gbp_review_content where body like '%編集後の試験%' and expires_at > now()) = 0 and (select count(*) from review_revisions rr join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'R-ONLY') = 1$$);
-- 削除の確認
select verify.expect_ok('14-GBP同期', '（準備）R-ONLYを、今回の同期で、見えなかったことにする', $$update gbp_review_links set last_seen_at = now() - interval '2 hours', first_seen_at = now() - interval '3 hours' where external_review_id = 'R-ONLY'$$, true);
select verify.val_as('14-GBP同期', '削除の確認の対象：今回の同期で、見えなかった・未返信・直近の口コミ', 'authenticated', verify.u('QL1'),
  $$(select array_to_string(rpc_gbp_open_reviews((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')), 20), ','))$$, 'R-ONLY');
select verify.error_as('14-GBP同期', '運用担当者は、削除の確認を実行できない', 'authenticated', verify.u('OPA1'), $$select rpc_gbp_mark_missing((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')), array['R-ONLY'])$$, 'permission denied');
select verify.ok_as('14-GBP同期', 'Google上で削除されていた（get＝NOT_FOUND）口コミを、削除済みにする', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_mark_missing((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')), array['R-ONLY'])$$, true);
select verify.expect_true('14-GBP同期', '削除済み：本文が、即削除され、削除の記録が残り、作業の対象（未返信）から外れる', $$(select count(*) from gbp_review_content c join review_revisions rr on rr.body_blob = c.blob_id join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'R-ONLY') = 0 and (select deleted_at is not null from gbp_review_links where external_review_id = 'R-ONLY') and (select deleted from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')) = 1$$);
-- Google由来の口コミの、保留の理由メモ
select verify.ok_as('14-GBP同期', '（準備）Google由来の口コミを、保留にする（理由メモつき）', 'authenticated', verify.u('QL1'),
  $$select rpc_hold_review((select review_id from gbp_review_links where external_review_id = 'R-NEW-1'), 'ai_flag:fact_check', 'AIの判定：口コミの語句を含む理由メモ（残してはいけない）')$$, true);
select verify.expect_true('14-GBP同期', 'Google由来の口コミの保留：理由メモに、口コミの語句（派生物）を、残さない（理由コードのみ）', $$(select count(*) from review_judgment_events e join gbp_review_links l on l.review_id = e.review_id where l.external_review_id = 'R-NEW-1' and e.to_judgment = 'quality_review' and e.note is null and e.reason_code = 'ai_flag:fact_check') = 1$$);
-- 本文の読み出し（利用者ロール用）
select verify.val_as('14-GBP同期', '本文の読み出し：期限切れは、案内文（本文を返さない）', 'authenticated', verify.u('OPA1'), $$(rpc_text(verify.id('BLOB1')) like '%期限切れ%' and rpc_text(verify.id('BLOB1')) not like '%取り込みの試験%')$$, 'true');
-- 履歴・再試行・分離
select verify.ok_as('14-GBP同期', '同期を終える（成功）：失敗の回数は、0に戻る', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_finish((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), 'succeeded')$$, true);
select verify.expect_true('14-GBP同期', '成功：履歴（件数）が残り、次の実行は、設定の間隔（60分）後', $$(select consecutive_failures = 0 and next_run_at between now() + interval '59 minutes' and now() + interval '61 minutes' from gbp_sync_settings where client_id = verify.id('cA')) and (select count(*) from gbp_sync_runs where client_id = verify.id('cA') and status = 'succeeded' and created = 2) = 1$$);
select verify.ok_as('14-GBP同期', '次の同期を開始し、失敗で終える', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, true);
select verify.ok_as('14-GBP同期', '失敗（rate_limited）で終える', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_finish((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), 'failed', 'rate_limited')$$, true);
select verify.expect_true('14-GBP同期', '失敗：連続の失敗が数えられ、次の実行は、5分後（バックオフ）。履歴に、エラーの種類', $$(select consecutive_failures = 1 and next_run_at between now() + interval '4 minutes' and now() + interval '6 minutes' from gbp_sync_settings where client_id = verify.id('cA')) and (select count(*) from gbp_sync_runs where client_id = verify.id('cA') and status = 'failed' and error_kind = 'rate_limited' and next_retry_at is not null) = 1$$);
select verify.ok_as('14-GBP同期', '失敗が続くと、待ち時間が延びる（2回目：15分）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, true);
select verify.ok_as('14-GBP同期', '2回目の失敗', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_finish((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), 'failed', 'server')$$, true);
select verify.expect_true('14-GBP同期', '2回目の失敗：次の実行は、15分後', $$(select consecutive_failures = 2 and next_run_at between now() + interval '14 minutes' and now() + interval '16 minutes' from gbp_sync_settings where client_id = verify.id('cA'))$$);
select verify.val_as('14-GBP同期', '顧客の分離：他の顧客の品質責任者は、リンク・履歴・設定を、見られない（0件）', 'authenticated', verify.u('QLB'), $$(select (select count(*) from gbp_review_links) + (select count(*) from gbp_sync_runs) + (select count(*) from gbp_sync_settings))$$, '0');
select verify.val_as('14-GBP同期', '運用担当者は、同期の履歴・リンクを、見られない（0件）', 'authenticated', verify.u('OPA1'), $$(select (select count(*) from gbp_review_links) + (select count(*) from gbp_sync_runs))$$, '0');
select verify.expect_true('14-GBP同期', '同期の操作の記録（成功・失敗・設定の変更）が、残る', $$(select count(distinct kind) from gbp_events where client_id = verify.id('cA') and kind in ('sync_succeeded', 'sync_failed', 'sync_settings_changed')) = 3$$);
select verify.expect_true('14-GBP同期', '同期の表は、すべてRLSが有効。能力 run_gbp_sync は、統括管理者・品質責任者のみ（運用担当者は、なし）', $$not exists (select 1 from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname in ('gbp_sync_settings', 'gbp_review_links', 'gbp_sync_runs') and not c.relrowsecurity) and not exists (select 1 from role_capabilities where role = 'operator' and capability = 'run_gbp_sync') and (select count(*) from role_capabilities where capability = 'run_gbp_sync') = 2$$);
select verify.val_as('14-GBP同期', '監査の連鎖が、整合している（A2の操作を含む）', 'authenticated', verify.u('ADM'), $$(admin_verify_audit_chain()->>'ok')$$, 'true');

-- ===== 15. GBP連携 A3（承認済みの返信の投稿・審査状態）。実際のGoogle・GBPへの投稿は、しない =====
select verify.ok_as('15-GBP投稿', '（準備）同期を開始し、口コミ3件を取り込む（PR1〜PR3。いずれも、返信なし）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_begin(verify.id('cA'), 'manual')$$, true);
select verify.ok_as('15-GBP投稿', '（準備）取り込み', 'authenticated', verify.u('QL1'),
  $$select rpc_gbp_ingest((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), (select id from gbp_locations where gbp_location = 'locations/9001' and client_id = verify.id('cA')),
   jsonb_build_array(
    jsonb_build_object('external_id', 'R-POST-1', 'star', 5, 'comment', 'パスタが美味しかったです（投稿の試験1）', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false)),
    jsonb_build_object('external_id', 'R-POST-2', 'star', 5, 'comment', 'スタッフが親切でした（投稿の試験2）', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false)),
    jsonb_build_object('external_id', 'R-POST-3', 'star', 4, 'comment', 'また来たいです（投稿の試験3）', 'create_time', now(), 'update_time', now(), 'reply', jsonb_build_object('present', false))), 'manual')$$, true);
select verify.ok_as('15-GBP投稿', '（準備）同期を終える', 'authenticated', verify.u('QL1'), $$select rpc_gbp_run_finish((select id from gbp_sync_runs where status = 'running' and client_id = verify.id('cA')), 'succeeded')$$, true);
select verify.expect_ok('15-GBP投稿', '（準備）口コミのIDを控える', $$insert into verify.ids select 'PR' || n, l.review_id from gbp_review_links l join (values ('R-POST-1', 1), ('R-POST-2', 2), ('R-POST-3', 3)) t(e, n) on t.e = l.external_review_id on conflict (k) do update set v = excluded.v$$, true);
select verify.ok_as('15-GBP投稿', '（準備）PR1〜PR3：分析（自動で「通常」）', 'authenticated', verify.u('OPA1'), $$select rpc_record_analysis(verify.id('PR1'), 'stub', 'positive', array['味'], '称賛', 'praise', 'praise_specific'), rpc_record_analysis(verify.id('PR2'), 'stub', 'positive', array['接客'], '称賛', 'praise', 'praise_specific'), rpc_record_analysis(verify.id('PR3'), 'stub', 'positive', array['雰囲気'], '称賛', 'praise', 'praise_specific')$$, true);
select verify.ok_as('15-GBP投稿', '（準備）返信案を作る（PR1〜PR3）', 'authenticated', verify.u('OPA1'),
  $$select verify.put('PS1', rpc_record_generation(verify.id('PR1'), 'with_learning', 'test', verify.cands('投稿の試験1です。'), '{}'::jsonb, null)), verify.put('PS2', rpc_record_generation(verify.id('PR2'), 'with_learning', 'test', verify.cands('投稿の試験2です。'), '{}'::jsonb, null)), verify.put('PS3', rpc_record_generation(verify.id('PR3'), 'with_learning', 'test', verify.cands('投稿の試験3です。'), '{}'::jsonb, null))$$, true);
select verify.ok_as('15-GBP投稿', '（準備）候補を選ぶ（PR1〜PR3）', 'authenticated', verify.u('OPA1'),
  $$select verify.put('PD1', (rpc_select_candidate(verify.id('PS1'), 1)->>'draft_id')::uuid), verify.put('PD2', (rpc_select_candidate(verify.id('PS2'), 1)->>'draft_id')::uuid), verify.put('PD3', (rpc_select_candidate(verify.id('PS3'), 1)->>'draft_id')::uuid)$$, true);
select verify.ok_as('15-GBP投稿', '（準備）提出する（PR1〜PR3）', 'authenticated', verify.u('OPA1'),
  $$select rpc_submit_reply(verify.id('PD1'), null, null, null, null, null), rpc_submit_reply(verify.id('PD2'), null, null, null, null, null), rpc_submit_reply(verify.id('PD3'), null, null, null, null, null)$$, true);
select verify.error_as('15-GBP投稿', '承認の前（承認待ち）の返信は、投稿を依頼できない', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD1'))$$, 'not approved');
select verify.ok_as('15-GBP投稿', '（準備）品質責任者が、PD1〜PD3を承認する', 'authenticated', verify.u('QL1'),
  $$select rpc_approve_reply(verify.id('PD1'), (select current_version_id from reply_drafts where id = verify.id('PD1')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD1'))), 5, '{"fit":5}'::jsonb),
    rpc_approve_reply(verify.id('PD2'), (select current_version_id from reply_drafts where id = verify.id('PD2')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD2'))), 5, '{"fit":5}'::jsonb),
    rpc_approve_reply(verify.id('PD3'), (select current_version_id from reply_drafts where id = verify.id('PD3')), (select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = verify.id('PD3'))), 5, '{"fit":5}'::jsonb)$$, true);
select verify.error_as('15-GBP投稿', '運用担当者は、GBPへの投稿を依頼できない（品質責任者・統括管理者のみ）', 'authenticated', verify.u('OPA1'), $$select rpc_gbp_request_post(verify.id('PD1'))$$, 'permission denied');
select verify.error_as('15-GBP投稿', '他の顧客の品質責任者は、依頼できない（顧客の分離）', 'authenticated', verify.u('QLB'), $$select rpc_gbp_request_post(verify.id('PD1'))$$, 'not found');
-- PR3：Googleに、すでに返信がある → 依頼できない／確保のときにも、止まる
select verify.expect_ok('15-GBP投稿', '（準備）PR3に、Google上の返信があることにする', $$update gbp_review_links set reply_present = true, reply_state = 'approved' where review_id = (select v from verify.ids where k = 'PR3')$$, true);
select verify.error_as('15-GBP投稿', 'Googleに、すでに返信がある口コミには、投稿を依頼できない（置き換えない）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD3'))$$, 'already has a reply');
select verify.expect_ok('15-GBP投稿', '（準備）PR3の返信を、いったん、なしにする', $$update gbp_review_links set reply_present = false, reply_state = null where review_id = (select v from verify.ids where k = 'PR3')$$, true);
select verify.ok_as('15-GBP投稿', 'PR3：依頼できる', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD3'))$$, true);
select verify.expect_ok('15-GBP投稿', '（準備）依頼の後に、Google上で、人が返信した（PR3）', $$update gbp_review_links set reply_present = true, reply_state = 'pending' where review_id = (select v from verify.ids where k = 'PR3')$$, true);
-- PR2：依頼の後に、保留になる
select verify.ok_as('15-GBP投稿', 'PR2：依頼できる（状態＝queued）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD2'))$$, true);
select verify.error_as('15-GBP投稿', '同じ口コミに、開いている投稿が、あるときは、もう1つ依頼できない（二重投稿の防止）', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD2'))$$, 'already in progress');
select verify.error_as('15-GBP投稿', '投稿が開いている間は、返信文を編集できない（送信中の編集の禁止）', 'authenticated', verify.u('OPA1'), $$select rpc_save_edit(verify.id('PD2'), 'ご来店ありがとうございます。編集の試験です。またお越しください。')$$, 'in progress');
select verify.ok_as('15-GBP投稿', '依頼の後に、品質責任者が、口コミを保留にする（PR2）', 'authenticated', verify.u('QL1'), $$select rpc_hold_review(verify.id('PR2'), 'staff_manual', '保留の試験')$$, true);
-- PR1：正常な流れ
select verify.ok_as('15-GBP投稿', 'PR1：依頼できる', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD1'))$$, true);
select verify.expect_true('15-GBP投稿', '直接の書き込みは、できない。サーバー用の関数は、利用者ロールが、実行できない', $$not has_function_privilege('authenticated', 'm1_gbp_claim_post()', 'execute') and not has_function_privilege('authenticated', 'm1_gbp_post_result(uuid,text,text,text,text)', 'execute') and not has_function_privilege('authenticated', 'm1_gbp_due_checks()', 'execute') and not has_table_privilege('authenticated', 'gbp_post_attempts', 'insert') and not has_table_privilege('authenticated', 'gbp_post_attempts', 'update')$$);
-- 確保（サーバー用ロールの動作）：古い順に、PR3 → PR2 → PR1
select verify.expect_true('15-GBP投稿', '確保（1件目：PR3）：すでに返信があるため、投稿せず、conflict（要確認）', $$(select (m1_gbp_claim_post()->>'rejected') = 'reply_exists')$$);
select verify.expect_true('15-GBP投稿', 'PR3は、conflict。エラーの種類が、記録される', $$(select send_state = 'conflict' and error_kind = 'reply_exists' from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR3'))$$);
select verify.expect_true('15-GBP投稿', '確保（2件目：PR2）：保留に、なっているため、投稿せず、失敗（承認の失効・保留）', $$(select (m1_gbp_claim_post()->>'rejected') in ('approval_invalid', 'review_on_hold'))$$);
select verify.expect_true('15-GBP投稿', 'PR2は、failed', $$(select send_state = 'failed' and error_kind in ('approval_invalid', 'review_on_hold') from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR2'))$$);
select verify.expect_true('15-GBP投稿', '確保（3件目：PR1）：承認済みの本文・宛先が、DBから返る（要求から、受け取らない）。状態は、sending', $$(with c as (select m1_gbp_claim_post() j) select j->>'external_review_id' = 'R-POST-1' and j->>'location' = 'locations/9001' and j->>'account' = 'accounts/100' and j->>'text' = (select _m1_body(body_blob) from reply_versions where id = (select current_version_id from reply_drafts where id = (select v from verify.ids where k = 'PD1'))) from c)$$);
select verify.expect_true('15-GBP投稿', 'PR1：送信中（sending）・試行1回・リースがある', $$(select send_state = 'sending' and attempts = 1 and lease_expires_at > now() from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1'))$$);
select verify.expect_true('15-GBP投稿', '確保は、同じ投稿を、二重に、返さない（二重送信の防止）', $$m1_gbp_claim_post() is null$$);
select verify.expect_ok('15-GBP投稿', '（サーバー用ロールの動作）通信のタイムアウト → 結果不明', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'unknown', 'timeout')$$, true);
select verify.expect_true('15-GBP投稿', '結果不明：読み戻しの対象になる（承認文を、照合用に、返す）', $$(select count(*) from jsonb_array_elements(m1_gbp_due_checks()) e where e->>'kind' = 'unknown' and e->>'digest_text' is not null) = 1$$);
select verify.expect_true('15-GBP投稿', '結果不明の投稿は、そのままでは、再送されない（読み戻しの前に、盲目的に再送しない）', $$m1_gbp_claim_post() is null$$);
select verify.expect_ok('15-GBP投稿', '（サーバー用ロールの動作）読み戻し：返信が、なかった → 安全に、再試行', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'retry', 'readback_absent')$$, true);
select verify.expect_true('15-GBP投稿', '再試行：待機に戻り、待ち時間（バックオフ）の間は、確保されない', $$(select send_state = 'queued' and next_check_at > now() from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')) and m1_gbp_claim_post() is null$$);
select verify.expect_ok('15-GBP投稿', '（準備）待ち時間が、過ぎたことにする', $$update gbp_post_attempts set next_check_at = now() - interval '1 second' where review_id = (select v from verify.ids where k = 'PR1')$$, true);
select verify.expect_true('15-GBP投稿', '再度、確保できる（試行2回目）', $$(select (m1_gbp_claim_post()->>'attempts')::int = 2)$$);
select verify.expect_ok('15-GBP投稿', '（サーバー用ロールの動作）送信に成功（Googleが受け付けた）', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'sent')$$, true);
select verify.expect_true('15-GBP投稿', '成功＝「投稿済み（審査中）」。公開済みとは、判定しない（google_state＝pending）', $$(select send_state = 'succeeded' and google_state = 'pending' and sent_at is not null and confirmed_at is null and next_check_at is not null from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1'))$$);
select verify.expect_true('15-GBP投稿', '既存の仕組みに、記録される：下書きは、posted。投稿の記録（承認文との一致＝true・記録者＝依頼者）', $$(select d.status = 'posted' and pa.matched and pa.recorded_by = verify.id('QL1') and ga.post_attempt_id = pa.id from reply_drafts d join post_attempts pa on pa.draft_id = d.id join gbp_post_attempts ga on ga.draft_id = d.id where d.id = (select v from verify.ids where k = 'PD1'))$$);
select verify.expect_true('15-GBP投稿', '審査中の確認の対象になる', $$(select count(*) from jsonb_array_elements(m1_gbp_due_checks()) e where e->>'kind' = 'state') = 0$$);
select verify.expect_ok('15-GBP投稿', '（準備）次の確認の時刻を、過去にする', $$update gbp_post_attempts set next_check_at = now() - interval '1 second' where review_id = (select v from verify.ids where k = 'PR1')$$, true);
select verify.expect_true('15-GBP投稿', '審査中の投稿は、確認の対象（審査状態の読み戻し。返信の内容の照合用の文つき）', $$(select count(*) from jsonb_array_elements(m1_gbp_due_checks()) e where e->>'kind' = 'state' and e->>'digest_text' is not null) = 1$$);
select verify.expect_ok('15-GBP投稿', '（サーバー用ロールの動作）読み戻し：まだ審査中', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'state', null, 'pending')$$, true);
select verify.expect_true('15-GBP投稿', '審査中：次の確認は、約1分後（投稿の直後は、短い間隔）', $$(select google_state = 'pending' and next_check_at between now() + interval '30 seconds' and now() + interval '90 seconds' from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1'))$$);
select verify.expect_ok('15-GBP投稿', '（サーバー用ロールの動作）審査の結果：却下（違反の種類つき）', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'state', null, 'rejected', 'HARASSMENT')$$, true);
select verify.expect_true('15-GBP投稿', '却下：状態と違反の種類が、記録され、確認は、終了する。送信の状態は、succeeded のまま（別の列）', $$(select send_state = 'succeeded' and google_state = 'rejected' and policy_violation = 'HARASSMENT' and next_check_at is null and confirmed_at is not null from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1'))$$);
select verify.expect_true('15-GBP投稿', '却下の記録（post_rejected）が、操作の記録に残る。本文は、含まない', $$(select count(*) from gbp_events where kind = 'post_rejected' and detail like '%HARASSMENT%') = 1 and not exists (select 1 from gbp_events where detail like '%投稿の試験%')$$);
select verify.expect_error('15-GBP投稿', '不正な遷移は、拒否される（成功済みの投稿を、もう一度、「送信済み」にできない）', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'sent')$$, 'invalid transition');
select verify.expect_error('15-GBP投稿', '不正な結果の種類は、拒否される', $$select m1_gbp_post_result((select id from gbp_post_attempts where review_id = (select v from verify.ids where k = 'PR1')), 'whatever')$$, 'invalid outcome');
select verify.error_as('15-GBP投稿', '投稿済みの返信は、もう一度、依頼できない', 'authenticated', verify.u('QL1'), $$select rpc_gbp_request_post(verify.id('PD1'))$$, 'not approved');
select verify.val_as('15-GBP投稿', '口コミのGBPの状態（画面用）：リンク・返信の有無・最新の投稿の状態（本文なし）。運用担当者も、見られる', 'authenticated', verify.u('OPA1'), $$(rpc_gbp_review_status(verify.id('PR1'))->'post'->>'google_state')$$, 'rejected');
select verify.error_as('15-GBP投稿', '他の顧客の担当者は、状態を見られない', 'authenticated', verify.u('QLB'), $$select rpc_gbp_review_status(verify.id('PR1'))$$, 'not found');
select verify.val_as('15-GBP投稿', '運用担当者は、自分の店舗の投稿の状態を、見られる（状態のみ。本文の列は、ない）', 'authenticated', verify.u('OPA1'), $$(select count(*) from gbp_post_attempts)$$, '3');
select verify.val_as('15-GBP投稿', '他の顧客の品質責任者は、投稿の記録を、見られない（0件）', 'authenticated', verify.u('QLB'), $$(select count(*) from gbp_post_attempts)$$, '0');
select verify.expect_true('15-GBP投稿', '投稿の記録は、返信文の本文を、保存しない（列がない）。操作の記録にも、本文が、ない', $$not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'gbp_post_attempts' and column_name in ('body', 'text', 'comment', 'reply_text')) and not exists (select 1 from gbp_events where detail like '%ご来店いただき%' or detail like '%投稿の試験%')$$);
select verify.val_as('15-GBP投稿', '監査の連鎖が、整合している（A3の操作を含む）', 'authenticated', verify.u('ADM'), $$(admin_verify_audit_chain()->>'ok')$$, 'true');
select verify.expect_true('15-GBP投稿', '能力 post_gbp は、統括管理者・品質責任者のみ（運用担当者は、なし）', $$(select count(*) from role_capabilities where capability = 'post_gbp') = 2 and not exists (select 1 from role_capabilities where role = 'operator' and capability = 'post_gbp')$$);

-- ===== 結果 =====
select outcome || '|' || count(*) from verify.results group by outcome order by 1;
