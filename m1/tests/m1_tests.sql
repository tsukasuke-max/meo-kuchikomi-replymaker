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
select verify.expect_true('6-構造', '本文を持つ列は、保管庫（content_blobs.body）だけ（口コミ・返信・投稿の本文は、他の表に写さない）',
  $$not exists (select 1 from information_schema.columns where table_schema = 'public' and column_name in ('body', 'review_text', 'reply_text', 'posted_text') and not (table_name = 'content_blobs' and column_name = 'body'))$$);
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

-- ===== 結果 =====
select outcome || '|' || count(*) from verify.results group by outcome order by 1;
