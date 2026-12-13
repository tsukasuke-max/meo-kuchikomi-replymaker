-- 検証5：候補3案・選択・解除・承認・失効・投稿版の一致（疑似定義による検証。架空データのみ。postgres として実行。トリガー・制約は有効）
\pset format unaligned
\pset tuples_only on
-- 準備：口コミの区分（機械の判定・通常）。生成の許可の前提
insert into case_classifications(client_id,review_id,review_revision_id,class,method) values
 ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000d1','normal','rule');
-- 候補の本文（架空）を保管庫へ（reply_body）
select store_content('aaaaaaaa-0000-0000-0000-000000000001','reply_body','架空の返信案1：ご来店ありがとうございます。') as b1 \gset
select store_content('aaaaaaaa-0000-0000-0000-000000000001','reply_body','架空の返信案2：温かいお言葉をありがとうございます。') as b2 \gset
select store_content('aaaaaaaa-0000-0000-0000-000000000001','reply_body','架空の返信案3：またのお越しをお待ちしております。') as b3 \gset
select store_content('aaaaaaaa-0000-0000-0000-000000000001','reply_body','架空の修正後の返信：ご来店、誠にありがとうございました。') as b4 \gset
select store_content('aaaaaaaa-0000-0000-0000-000000000001','reply_body',repeat('あ',501)) as b501 \gset

-- A. 候補3案の保存
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_error('候補3案','候補が2案では、コミットできない（遅延制約）',format($f$
 insert into reply_candidate_sets(id,client_id,draft_id,judgment_id,based_on_revision_id,ai_call_id,facts_snapshot,input_hash,candidate_count)
  values ('aaaaaaaa-0000-0000-0000-000000000501','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-0000000000f1','aaaaaaaa-0000-0000-0000-0000000000d1','ffffffff-0000-0000-0000-000000000001','{}','h1',3);
 insert into reply_candidates(id,client_id,set_id,candidate_no,body_content_id,body_digest,char_count,count_method_version) values
  ('aaaaaaaa-0000-0000-0000-000000000511','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',1,%L,'dg1',20,'v1'),
  ('aaaaaaaa-0000-0000-0000-000000000512','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',2,%L,'dg2',20,'v1')
$f$,:'b1',:'b2'),'exactly 3 candidates');
select verify.expect_error('候補3案','candidate_count が3以外（2）は保存できない',$$insert into reply_candidate_sets(client_id,draft_id,judgment_id,based_on_revision_id,ai_call_id,facts_snapshot,input_hash,candidate_count) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-0000000000f1','aaaaaaaa-0000-0000-0000-0000000000d1','ffffffff-0000-0000-0000-000000000001','{}','h',2)$$,'check|violates');
select verify.expect_error('候補3案','facts_snapshot に文章を入れられない（参照のみ）',$$insert into reply_candidate_sets(client_id,draft_id,judgment_id,based_on_revision_id,ai_call_id,facts_snapshot,input_hash,candidate_count) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-0000000000f1','aaaaaaaa-0000-0000-0000-0000000000d1','ffffffff-0000-0000-0000-000000000001','{"note":"山田様は常連です"}','h',3)$$,'chk_sets_snapshot_refs|check');
select verify.expect_ok('候補3案','候補3案を、1つのまとまりとして保存できる',format($f$
 insert into reply_candidate_sets(id,client_id,draft_id,judgment_id,based_on_revision_id,ai_call_id,facts_snapshot,input_hash,candidate_count)
  values ('aaaaaaaa-0000-0000-0000-000000000501','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-0000000000f1','aaaaaaaa-0000-0000-0000-0000000000d1','ffffffff-0000-0000-0000-000000000001','{}','h1',3);
 insert into reply_candidates(id,client_id,set_id,candidate_no,body_content_id,body_digest,char_count,count_method_version) values
  ('aaaaaaaa-0000-0000-0000-000000000511','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',1,%L,'dg1',20,'v1'),
  ('aaaaaaaa-0000-0000-0000-000000000512','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',2,%L,'dg2',20,'v1'),
  ('aaaaaaaa-0000-0000-0000-000000000513','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',3,%L,'dg3',20,'v1')
$f$,:'b1',:'b2',:'b3'),true);
select verify.expect_error('候補3案','候補が500文字を超える場合は保存できない',format($f$insert into reply_candidates(client_id,set_id,candidate_no,body_content_id,body_digest,char_count,count_method_version) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',2,%L,'dgx',500,'v1')$f$,:'b501'),'exceeds 500|duplicate|unique');
select verify.expect_error('候補3案','候補の番号（案番号）の重複を拒否',format($f$insert into reply_candidates(client_id,set_id,candidate_no,body_content_id,body_digest,char_count,count_method_version) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000501',1,%L,'dgy',20,'v1')$f$,:'b1'),'duplicate|unique');
select verify.expect_error('追記専用','候補の更新を拒否',$$update reply_candidates set char_count=1$$,'append|mutat|not allowed|forbid');

-- B. 選択
select verify.expect_error('候補の選択','候補由来の版は、選択の事象がなければ、コミットできない（遅延制約）',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000521','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',1,'generated',%L,'dg1',20,'v1','aaaaaaaa-0000-0000-0000-000000000511')
$f$,:'b1'),'requires a selection event');
select verify.as_user('11111111-0000-0000-0000-000000000001');
select verify.expect_error('候補の選択','管理者は、候補を選択できない（select_reply_candidate は、操作者・品質責任者のみ）',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000521','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',1,'generated',%L,'dg1',20,'v1','aaaaaaaa-0000-0000-0000-000000000511');
 insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,candidate_id,version_id) values
  ('aaaaaaaa-0000-0000-0000-000000000531','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',1,'selected','aaaaaaaa-0000-0000-0000-000000000511','aaaaaaaa-0000-0000-0000-000000000521')
$f$,:'b1'),'not allowed');
select verify.as_user('11111111-0000-0000-0000-000000000006');
select verify.expect_error('候補の選択','他の顧客の操作者は、候補を選択できない',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000521','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',1,'generated',%L,'dg1',20,'v1','aaaaaaaa-0000-0000-0000-000000000511');
 insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,candidate_id,version_id) values
  ('aaaaaaaa-0000-0000-0000-000000000531','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',1,'selected','aaaaaaaa-0000-0000-0000-000000000511','aaaaaaaa-0000-0000-0000-000000000521')
$f$,:'b1'),'not allowed');
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_ok('候補の選択','操作者Aが、候補1を選択できる（最初の版と、選択の事象）',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000521','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',1,'generated',%L,'dg1',20,'v1','aaaaaaaa-0000-0000-0000-000000000511');
 insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,candidate_id,version_id) values
  ('aaaaaaaa-0000-0000-0000-000000000531','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',1,'selected','aaaaaaaa-0000-0000-0000-000000000511','aaaaaaaa-0000-0000-0000-000000000521')
$f$,:'b1'),true);
select verify.expect_error('候補の選択','選択中に、別の候補を選択できない（先に解除が必要）',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000522','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',2,'generated',%L,'dg2',20,'v1','aaaaaaaa-0000-0000-0000-000000000512');
 insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,candidate_id,version_id) values
  ('aaaaaaaa-0000-0000-0000-000000000532','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',2,'selected','aaaaaaaa-0000-0000-0000-000000000512','aaaaaaaa-0000-0000-0000-000000000522')
$f$,:'b2'),'release the current selection');
select verify.expect_error('候補の選択','事象の連番は、次の番号のみ（欠番を拒否）',$$insert into reply_candidate_selection_events(client_id,draft_id,set_id,seq,event,version_id,reason_code) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',5,'released','aaaaaaaa-0000-0000-0000-000000000521','wrong_choice')$$,'seq must be the next');
select verify.expect_ok('候補の選択','選択を解除できる（理由コードつき。履歴に残る）',$$insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,version_id,reason_code) values ('aaaaaaaa-0000-0000-0000-000000000532','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',2,'released','aaaaaaaa-0000-0000-0000-000000000521','better_candidate')$$,true);
select verify.expect_error('候補の選択','解除済みの版の上に、手動の修正を重ねられない（選び直しが先）',format($f$insert into reply_versions(client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,author) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',2,'manual',%L,'dgm',20,'v1','11111111-0000-0000-0000-000000000005')$f$,:'b4'),'released');
select verify.expect_error('候補の選択','解除した版に、同じ事象を二重に解除できない',$$insert into reply_candidate_selection_events(client_id,draft_id,set_id,seq,event,version_id,reason_code) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',3,'released','aaaaaaaa-0000-0000-0000-000000000521','other')$$,'only the current selection|duplicate|unique');
select verify.as_user('11111111-0000-0000-0000-000000000003');
select verify.expect_ok('候補の選択','品質責任者A1が、別の候補（候補3）を選び直せる（選び直しの回数の上限なし）',format($f$
 insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,source_candidate_id)
  values ('aaaaaaaa-0000-0000-0000-000000000523','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',2,'generated',%L,'dg3',20,'v1','aaaaaaaa-0000-0000-0000-000000000513');
 insert into reply_candidate_selection_events(id,client_id,draft_id,set_id,seq,event,candidate_id,version_id) values
  ('aaaaaaaa-0000-0000-0000-000000000533','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000501',3,'selected','aaaaaaaa-0000-0000-0000-000000000513','aaaaaaaa-0000-0000-0000-000000000523')
$f$,:'b3'),true);
select verify.expect_true('候補の選択','選択・解除の履歴が、すべて残っている（3件：選択→解除→選択）',$$(select count(*)=3 from reply_candidate_selection_events where set_id='aaaaaaaa-0000-0000-0000-000000000501')$$);
select verify.expect_true('候補の選択','未選択の候補（候補2）は、返信版（承認・投稿の対象）になっていない',$$not exists (select 1 from reply_versions where source_candidate_id='aaaaaaaa-0000-0000-0000-000000000512')$$);

-- C. 検査・承認（自己承認の禁止、関与者）
insert into inspections(id,client_id,version_id,verdict,has_critical,deterministic_result) values ('aaaaaaaa-0000-0000-0000-000000000541','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000523','pass',false,'{}');
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_ok('状態遷移','操作者が、検査へ提出できる（drafted → inspecting）',$$insert into draft_status_events(client_id,draft_id,from_status,to_status) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','drafted','inspecting')$$,true);
select verify.expect_error('状態遷移','操作者が、検査合格への遷移（inspecting → awaiting_approval）を、直接はできない（システムのみ）',$$insert into draft_status_events(client_id,draft_id,from_status,to_status) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','inspecting','awaiting_approval')$$,'not allowed for');
select verify.expect_ok('状態遷移','システム処理として、検査合格後に awaiting_approval へ遷移できる',$$select set_config('app.actor','system',true); insert into draft_status_events(client_id,draft_id,from_status,to_status) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','inspecting','awaiting_approval')$$,true);
select verify.as_user('11111111-0000-0000-0000-000000000003');
select verify.expect_error('承認','選択した品質責任者本人は、承認できない（自己承認の禁止）',$$insert into approvals(client_id,draft_id,version_id,decision) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','approved')$$,'self-approval');
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_error('承認','操作者は、承認できない（品質責任者のみ）',$$insert into approvals(client_id,draft_id,version_id,decision) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','approved')$$,'quality lead only');
select verify.as_user('11111111-0000-0000-0000-000000000001');
select verify.expect_error('承認','管理者は、承認できない（管理者は返信を承認しない）',$$insert into approvals(client_id,draft_id,version_id,decision) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','approved')$$,'quality lead only|not allowed');
select verify.as_user('11111111-0000-0000-0000-000000000004');
select verify.expect_error('承認','解除済みの版（版1）は、承認できない（最新版でもない）',$$insert into approvals(client_id,draft_id,version_id,decision) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000521','approved')$$,'released|latest');
select verify.expect_error('承認','承認の理由に、日本語の文章を入れられない（差し戻し）',$$insert into approvals(client_id,draft_id,version_id,decision,reason) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','rejected','氏名が含まれている')$$,'chk_approval_reason_code|check');
select verify.expect_ok('承認','別の品質責任者A2は、承認できる（最新版・検査合格・関与者でない）',$$insert into approvals(id,client_id,draft_id,version_id,decision) values ('aaaaaaaa-0000-0000-0000-000000000551','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','approved')$$,true);
select verify.expect_true('承認','承認により、返信の状態が approved になる（システム処理）',$$(select current_status='approved' from reply_drafts where id='aaaaaaaa-0000-0000-0000-0000000000e1')$$);
select verify.expect_error('追記専用','承認の更新を拒否',$$update approvals set decision='rejected'$$,'append|mutat|not allowed|forbid');

-- D. 投稿の記録と、承認版との一致（複合外部キー）
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_error('投稿版＝承認版','承認と異なる版（版1）での投稿の記録を、DBの外部キーが拒否（トリガーを無効化しても拒否される）',$$alter table post_attempts disable trigger user; insert into post_attempts(client_id,store_id,review_id,draft_id,version_id,approval_id,based_on_revision_id,kind,mode,idempotency_key,approved_body_digest,review_checked_at) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000521','aaaaaaaa-0000-0000-0000-000000000551','aaaaaaaa-0000-0000-0000-0000000000d1','initial','manual','k1','dg1',now())$$,'fk_post_approval_match|foreign key');
select verify.expect_error('投稿版＝承認版','承認された版でも、ダイジェストが異なる投稿の記録を、DBの外部キーが拒否（トリガーを無効化しても拒否される）',$$alter table post_attempts disable trigger user; insert into post_attempts(client_id,store_id,review_id,draft_id,version_id,approval_id,based_on_revision_id,kind,mode,idempotency_key,approved_body_digest,review_checked_at) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','aaaaaaaa-0000-0000-0000-000000000551','aaaaaaaa-0000-0000-0000-0000000000d1','initial','manual','k2','dg-wrong',now())$$,'fk_post_digest_match|foreign key');
select verify.expect_ok('投稿版＝承認版','承認された版・正しいダイジェストでの投稿の記録は作れる',$$insert into post_attempts(id,client_id,store_id,review_id,draft_id,version_id,approval_id,based_on_revision_id,kind,mode,idempotency_key,approved_body_digest,review_checked_at) values ('aaaaaaaa-0000-0000-0000-000000000561','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','aaaaaaaa-0000-0000-0000-000000000551','aaaaaaaa-0000-0000-0000-0000000000d1','initial','manual','k3','dg3',now())$$);

-- E. 修正（新しい版）で、以前の承認が失効する
select verify.as_user('11111111-0000-0000-0000-000000000005');
select verify.expect_ok('承認の失効','承認後に、手動の修正（新しい版）を追加できる',format($f$insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,author) values ('aaaaaaaa-0000-0000-0000-000000000524','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',3,'manual',%L,'dgm',20,'v1','11111111-0000-0000-0000-000000000005')$f$,:'b4'),true);
select verify.expect_true('承認の失効','以前の承認が、失効として記録される（承認の履歴は残る）',$$(select count(*)=1 from approval_invalidations where approval_id='aaaaaaaa-0000-0000-0000-000000000551') and (select count(*)=1 from approvals where id='aaaaaaaa-0000-0000-0000-000000000551')$$);
select verify.expect_true('承認の失効','返信の状態が、再確認待ち（needs_recheck）に戻る（システム処理）',$$(select current_status='needs_recheck' from reply_drafts where id='aaaaaaaa-0000-0000-0000-0000000000e1')$$);
select verify.expect_true('承認の失効','approval_is_valid：以前の承認は無効',$$not approval_is_valid('aaaaaaaa-0000-0000-0000-000000000551')$$);
select verify.expect_error('承認の失効','失効した承認では、新しい投稿の記録を作れない',$$insert into post_attempts(client_id,store_id,review_id,draft_id,version_id,approval_id,based_on_revision_id,kind,mode,idempotency_key,approved_body_digest,review_checked_at) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000523','aaaaaaaa-0000-0000-0000-000000000551','aaaaaaaa-0000-0000-0000-0000000000d1','update','manual','k4','dg3',now())$$,'no longer valid|latest');
select verify.expect_true('承認の失効','システム処理が、system_action_log に記録される',$$(select count(*)>=1 from system_action_log where reason_code='new_version_after_approval')$$);
select verify.expect_true('承認の失効','システム処理による状態履歴に、実行主体（system）と記録への参照がある',$$(select count(*)>=1 from draft_status_events where actor_kind='system' and system_action_id is not null and to_status='needs_recheck')$$);
select verify.expect_true('承認の失効','記録漏れの検出ビュー v_system_action_gaps が 0件（既知：移行前のシステム処理が残るため、0件にならない。28章）',$$(select count(*)=0 from v_system_action_gaps)$$);
