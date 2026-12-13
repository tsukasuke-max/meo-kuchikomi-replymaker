-- 検証4：構造・制約・追記専用・コード形式（疑似定義による検証。postgres＝スーパーユーザーとして実行。トリガーは有効）
\pset format unaligned
\pset tuples_only on
select verify.as_user('11111111-0000-0000-0000-000000000001');
-- 追記専用（更新・削除・全消去の拒否）
select verify.expect_error('追記専用','vault_registry の更新を拒否',$$update vault_registry set note='x'$$,'append|mutat|not allowed|forbid');
select verify.expect_error('追記専用','vault_registry の行の削除を拒否',$$delete from vault_registry$$,'append|mutat|not allowed|forbid');
select verify.expect_error('追記専用','vault_registry の全消去を拒否',$$truncate vault_registry$$,'append|mutat|not allowed|forbid');
select verify.expect_error('追記専用','generation_judgments の更新を拒否',$$update generation_judgments set source='rule'$$,'append|mutat|not allowed|forbid');
select verify.expect_error('追記専用','generation_judgments の行の削除を拒否',$$delete from generation_judgments$$,'append|mutat|not allowed|forbid');
-- コード形式・参照のみ
select verify.expect_error('個人情報','承認の理由に日本語の文章を入れられない（コード形式）',$$insert into approvals(client_id,draft_id,version_id,decision,reason) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1',gen_random_uuid(),'rejected','お客様の氏名が含まれていたため')$$,'chk_approval_reason_code|check|violates');
select verify.expect_error('個人情報','状態履歴の理由に日本語の文章を入れられない',$$insert into draft_status_events(client_id,draft_id,from_status,to_status,reason) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','drafted','inspecting','山田様の件')$$,'chk_draft_status_events_reason_code|check|violates');
select verify.expect_true('個人情報','jsonb_refs_only：参照IDのみ許可（真）',$$jsonb_refs_only('{"store_facts_version":"3f2c1a00-0000-0000-0000-000000000001","v":"v1"}')$$);
select verify.expect_true('個人情報','jsonb_refs_only：文章を含む値を拒否',$$not jsonb_refs_only('{"note":"お客様の氏名は山田です"}')$$);
select verify.expect_true('個人情報','jsonb_refs_only：入れ子の文章も拒否',$$not jsonb_refs_only('{"a":{"b":["ok_code","山田太郎様"]}}')$$);
select verify.expect_true('個人情報','is_reason_code：英小文字のコードは真',$$is_reason_code('inspection undetermined')$$);
select verify.expect_true('個人情報','is_reason_code：日本語は偽',$$not is_reason_code('確認が必要')$$);
select verify.expect_true('個人情報','vault_registry_gaps：保管庫を参照する列の登録漏れが0件',$$(select count(*)=0 from vault_registry_gaps())$$);
select verify.expect_true('個人情報','vault_registry：登録 47件',$$(select count(*)=47 from vault_registry)$$);
-- 本文の状態
select verify.expect_error('本文なし','API取り込みで「本文なし」を作れない（chk_none_by_staff）',$$insert into review_revisions(client_id,review_id,revision_no,state,star,observed_via,body_state) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1',2,'active',5,'api_sync','none')$$,'chk_none_by_staff|check');
select verify.expect_error('本文なし','本文未取得は、理由なしでは作れない（chk_body_state）',$$insert into review_revisions(client_id,review_id,revision_no,state,star,observed_via,body_state) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1',2,'active',5,'api_sync','not_fetched')$$,'chk_body_state|check');
select verify.expect_ok('本文なし','APIの本文項目が空：本文未取得（api_field_absent）として保存できる',$$insert into review_revisions(client_id,review_id,revision_no,state,star,observed_via,body_state,not_fetched_reason) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1',2,'active',5,'api_sync','not_fetched','api_field_absent')$$);
select verify.expect_error('本文なし','スタッフが手動で記録しても、確認の記録がなければ、コミットできない（遅延制約）',$$insert into review_revisions(client_id,review_id,revision_no,state,star,observed_via,body_state,observed_by) values ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1',2,'active',5,'manual_import','none','11111111-0000-0000-0000-000000000005')$$,'requires a confirmation|confirmation record');
