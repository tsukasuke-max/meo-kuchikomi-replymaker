-- =====================================================================
-- 統合版v6.3 DDL案（検証用）。入力：統合版v6.2（sha256=e8a42a829b3f9b758c22427521a19c07c3345dde196ab3ba2a4535b86d549971）。v6〜v6.2 は変更していない。
-- 修正：H1〜H13（統合版v6.3-修正記録.json／移行仕様/38・39）。**検証に合格するまで、完成扱いにしない**。Supabaseでの動作は、未確認。
-- =====================================================================
-- =====================================================================
-- 統合版v6.2 DDL案（暫定の検証基準版 v6.1 の修正版。【検証用】）。入力：統合版v6.1（sha256=7eaf4e787d8f6686f82cd9a064ded0a4f2b3a10bf490c08af18ae6afd48df64f）。v6.1 は変更していない。
-- 修正：112件（G1〜G10。詳細は 統合版v6.2-修正記録.json と 移行仕様/35）。削除処理（バックアップ確認記録がない場合）は、設計上の問題点の報告を先に行うため、変更していない
-- =====================================================================
-- =====================================================================
-- 統合版v6.1 DDL案（検証用の修正版。【未実行→検証中】）。統合版v6（sha256=b0ee3bfce1f87d1649e4c4fec0bc7295dc0c2adf2a8e347d7b2c114c01539449）から、検証で見つかった不具合の修正のみを加えたもの。
-- 統合版v6は変更していない。修正の内容：
--   F1：draft_status の値 escalated は、v5で quality_review に改名済み。初期データ（遷移表）の旧名を新名に（置換 1 文）
--   F3：初期データ（遷移表）：v4の行 (drafted, stale_review) が、v3で挿入済みの行と重複し、主キー違反（元の順序でも失敗する不具合）。重複する行を除く（置換 1 文）
--   F4：vault_registry_gaps：like の escape 句が \ （2文字）で、実行時にエラー（escape は1文字）（置換 1 文）
--   F5：review_revisions の制約 chk_active_has_body が、本文（body_content_id）を必須とし、本文なし・本文未取得（v5.3以降）と矛盾。星（star）の必須のみに置き換え（置換 1 文）
--   F6：関数の実行権限：既定で PUBLIC（anon を含む）が、すべての関数を実行できる（SECURITY DEFINER を含む）。PUBLIC・anon から取り上げ、authenticated・service_role に付与（RPC ごとの絞り込みは、実装時）（置換 1 文）
--   F7：on_review_revision（不具合D）：システム処理として状態イベントを追記するが、app.actor=system を設定しないため、人の操作から呼ばれると、遷移（stale_review は system のみ許可）が拒否され、口コミの版の追加ごと失敗する。冒頭で設定し、末尾で解除（置換 2 文）
--   F8：vault_registry_gaps：ビュー（v_post_record.actual_content_id）の列まで数え、登録漏れと誤判定。実表のみを対象にする（置換 1 文）
--   F9：body_state_conditions（v5.3）：select * が、状態の列（state）を含み、戻り値の定義（5列）と一致せず、呼び出すたびにエラー（候補の作成が、すべて失敗する）。必要な5列のみを返す（置換 1 文）
--   F10：after_approval（v5）：CASE 式が text 型で、列 to_status（draft_status 型）に挿入できず、承認の追加のたびにエラー（承認が、すべて失敗する）。型を明示（::draft_status）（置換 1 文）
--   F11：execute_erasure（v5.5）：匿名化の分岐で、匿名化文のない行を消去しても、その件数が ledger（実施記録）に加算されない（匿名化した件数のみが記録され、消去した返信の本文の件数が0になる）。消去した件数を加算（置換 2 文）
--   F2：ポリシー p_esce が、改名前の列 escalation_id を参照（v5で case_id に改名済み）（置換 1 文）
-- 修正の記録：移行仕様/33（検証の結果と不具合の記録）
-- =====================================================================
-- =====================================================================
-- 統合版v6 DDL案（2026-12-11。【未実行・構文未検証】。SQL実行・DB構築は行わない）
-- 統合元（10ファイル。旧版は変更せず、docs/DDL案-旧版/ に保存。ハッシュは、統合時点のもの）：
--   設計案v2-DDL案.sql  sha256=d67446e1f31bf97f…
--   設計案v3-DDL案.sql  sha256=f2c79ffa4c033bc0…
--   設計案v4-DDL案.sql  sha256=1166dd8199a2a423…
--   設計案v5-DDL案.sql  sha256=4f94f5b2cc1e6160…
--   最終設計v5.1-DDL案.sql  sha256=0f11733b6b7c979e…
--   最終設計v5.2-DDL案.sql  sha256=e479e5868cb14323…
--   最終設計v5.3-DDL案.sql  sha256=2989b69ff11f2167…
--   最終設計v5.4-DDL案.sql  sha256=7a9970c2c083d6a2…
--   最終設計v5.5-DDL案.sql  sha256=88a1bf57db495136…
--   統合版v6-方針反映-DDL案.sql  sha256=2928a21c402ff137…
-- 統合の方法：①旧版を、文単位に分割 ②置き換え・削除（後の定義を採用。再作成された表・関数・ビュー・トリガー・ポリシー・索引）③do ブロックを、同一内容で統合
--            ④依存の層の順に並べ替え（型→関数→表→初期データ→トリガー→ビュー→ポリシー→追記専用・RLS・監査→権限）
-- 追跡：各文の直前の「-- [src: ファイル L行]」が、統合元。統合の記録は 統合版v6-統合ログ.json、変更履歴は 移行仕様/30。
-- 注意：このファイルを、そのまま実行してはいけない（検証用データベースでの検証は、別途承認）。
-- =====================================================================

-- ###################### PART 1：型（別トランザクションで実行し、確定してから PART 2 へ） ######################
-- MEO口コミ返信アプリ DDL案 v2
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 想定：PostgreSQL 15+ / Supabase（auth.users, auth.uid() を使用）
-- 方針：
--   * 書き込みは原則すべて SECURITY DEFINER 関数（RPC）経由。authenticated/anon に表への直接 INSERT/UPDATE/DELETE を与えない
--   * 追記専用テーブルは、トリガーで UPDATE/DELETE/TRUNCATE を全ロールに対し拒否（service_role・管理者を含む）
--   * 顧客（client）をまたぐ参照は、複合外部キー (id, client_id) で構造的に不可能にする
--   * 関数本体のうち「-- [骨格]」としたものは、実装段階で詳細化する
-- pgcrypto の digest() は Supabase では extensions スキーマ。実装時に search_path を調整する
-- [src: 設計案v2 L12]
create extension if not exists pgcrypto;
-- [src: 設計案v2 L15]
create type staff_role      as enum ('operator','quality_lead','admin');
-- [src: 設計案v2 L16]
create type fact_class      as enum ('confirmed','unverified','prohibited');
-- [src: 設計案v2 L17]
create type draft_status    as enum ('drafted','inspecting','needs_fix','awaiting_approval','approved','rejected','needs_human','needs_recheck');
-- [src: 設計案v2 L18]
create type version_kind    as enum ('generated','auto_fixed','manual');
-- [src: 設計案v2 L19]
create type verdict         as enum ('pass','fail');
-- [src: 設計案v2 L20]
create type severity_level  as enum ('minor','major','critical');
-- [src: 設計案v2 L21]
create type inspect_item    as enum ('review_consistency','store_info_accuracy','gratitude_empathy','keyword_use','naturalness','individuality','appropriateness','typo');
-- [src: 設計案v2 L22]
create type reason_category as enum ('expression','fact','keyword','tone','individuality','store_policy','other');
-- [src: 設計案v2 L23]
create type rule_scope      as enum ('common','industry','review_type','store');
-- [src: 設計案v2 L24]
create type rule_status     as enum ('draft','testing','test_passed','test_failed','active','retired');
-- [src: 設計案v2 L25]
create type candidate_status as enum ('proposed','under_review','adopted','adopted_modified','rejected','on_hold');
-- [src: 設計案v2 L26]
create type decision_kind   as enum ('adopt','adopt_with_changes','reject','hold');
-- [src: 設計案v2 L27]
create type detection_type  as enum ('repeated_expression','store_tendency','cross_staff_tendency','rating_specific','inspection_miss','critical_recurrence','manual');
-- [src: 設計案v2 L28]
create type case_origin     as enum ('real_approved','real_edited','real_failure','synthetic_generalized','injected_defect');
-- [src: 設計案v3 L12]
create type content_kind as enum (
  'review_body','reviewer_identity','redacted_body','reply_body','edit_diff','edit_reason',
  'finding_quote','dataset_text','evidence_summary','post_actual_text','incident_note');
-- [src: 設計案v3 L15]
create type incident_kind as enum (
  'critical_fact_error','posted_text_diverged','double_post_blocked','double_post_detected','post_unknown_overdue',
  'review_changed_after_post','external_reply_changed','pii_exposure','ai_service_violation','integrity_check_failed','other');
-- [src: 設計案v4 L13]
create type case_class as enum ('normal','sensitive'); -- 通常返信／重大案件
-- MEO口コミ返信アプリ DDL案 v5.2（v5.1 への差分パッチ。適用順：v2 → v3 → v4 → v5 → v5.1 → v5.2）
-- 状態：設計資料。【未実行・構文未検証】。SQLの実行・DB構築は、別途承認を得た使い捨て検証環境でのみ行う
-- 変更：判定結果（判定区分）と公開用返信文を、別のデータとして管理する（2026-12-11の判断）／評価（★）の保存と変換の記録
-- [src: 最終設計v5.2 L7]
create type judgment_class as enum ('normal_reply','quality_review','insufficient_base_info'); -- 通常返信／品質責任者確認／基礎情報不足
-- 集計は、keyword_usage_records（used_keywords）から、店舗ごとに算出する（通常返信のみ）。使用率＝そのキーワードを使った返信の件数÷対象の返信の件数
-- [src: 最終設計v5.2 L388]
create type review_direction as enum ('negative','neutral','positive','undeterminable');
-- MEO口コミ返信アプリ DDL案 v3（v2 への差分パッチ）
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 使い方：v2（設計案v2-DDL案.sql）はまだ実行されていないため、本パッチの
--   「v2から置き換え」は概念上の差分。実装時に v2 と v3 を統合した1本のDDLにする
-- 注意：ALTER TYPE ... ADD VALUE は、同一トランザクション内でその値を使えない。統合時に型を先に定義する
-- [src: 設計案v3 L10]
alter type draft_status add value if not exists 'stale_review'; -- 元の口コミが変更・削除された
-- [src: 設計案v3 L11]
alter type draft_status add value if not exists 'posted'; -- 投稿済み（投稿の確認が取れた）
-- MEO口コミ返信アプリ DDL案 v4（v3 への差分パッチ。v2 → v3 → v4 の順に適用する想定）
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 実装時は v2・v3・v4 を統合した1本にする。「置き換え」は、同名の v2／v3 の定義を本パッチの定義に差し替える意味
-- [src: 設計案v4 L8]
alter type draft_status add value if not exists 'awaiting_fact_check'; -- 事実確認の完了待ち（この間は生成しない）
-- [src: 設計案v4 L9]
alter type draft_status add value if not exists 'awaiting_executive'; -- 品質確認の承認済み。統括確認（管理者）の承認待ち
-- [src: 設計案v4 L10]
alter type draft_status add value if not exists 'escalated'; -- AIが判断できない等で、統括確認へ移行
-- [src: 設計案v4 L11]
alter type draft_status add value if not exists 'closed_no_reply'; -- 返信しないと決定
-- [src: 設計案v4 L12]
alter type verdict add value if not exists 'undetermined'; -- 判断不能（合格でも不合格でもない）
-- MEO口コミ返信アプリ DDL案 v5（v4 への差分パッチ。適用順：v2 → v3 → v4 → v5）
-- 状態：設計資料。【未実行・構文未検証】。本承認は設計方針に対するもので、SQLの実行承認ではない
-- 実行・DB構築は、別途承認を得た「使い捨ての検証環境」でのみ行う（設計案v5.md 13章の検証計画）
-- 「置き換え」は、同名の v2〜v4 の定義を本パッチの定義に差し替える意味。実装時は v2〜v5 を統合した1本にする
-- 主な変更：①「統括確認」→「品質責任者確認」（管理者の承認を必須にしない）②品質責任者の複数配置・引き継ぎ・遅延管理
--          ③管理者への連絡の記録 ④重大案件の初期分類（7区分）⑤法務確認の関門 ⑥投稿文の相違の再承認 ⑦匿名化事例の審査
-- [src: 設計案v5 L11]
alter type draft_status rename value 'escalated' to 'quality_review'; -- 品質責任者確認
-- 'awaiting_executive' は廃止（使用しない。PostgreSQL では enum 値を削除できないため、未使用として残す）
-- [src: 設計案v5 L13]
alter type case_origin add value if not exists 'real_anonymized'; -- 実際の事例を匿名化したもの（匿名化審査に合格したもののみ）
-- [src: 設計案v5 L14]
alter type version_kind add value if not exists 'posted_actual'; -- 実際に投稿された文章（再承認の対象）
-- 偏り（特定キーワードの使用率が高い）だけで、品質不良とは判定しない。改善候補（detection_type＝keyword_bias）として提示し、管理者の判断・ルール版・回帰テストの流れに乗せる
-- [src: 最終設計v5.2 L384]
alter type detection_type add value if not exists 'keyword_bias';
-- 最終設計v5.5 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → v5.3 → v5.4 → この v5.5
-- 目的：個人情報の削除漏れを防ぐ（保管庫の種別の不足、自由記述の列、facts_snapshot、削除対象の収集の網羅）
--   方針：自由記述は原則として保管庫に置き、業務テーブルには参照IDだけを保存する。
--         業務テーブルの文字列の列は、コード形式（小文字の英数字・記号のみ。日本語の文章を入れられない）に制限する。
--   ※ コード形式の制限は、個人情報の混入を完全には防げない（英字の氏名など）。保管庫への誘導と、レビュー・テストで補う。
-- 注意：新しい評価項目・機能の追加ではない。実行前に承認が必要。`列の置き換え`により、既存の関数（note・reason を直接参照するもの）は、統合時に書き換えが必要。
-- [src: 最終設計v5.5 L12]
alter type content_kind add value if not exists 'fact_check_note';
-- [src: 最終設計v5.5 L13]
alter type content_kind add value if not exists 'handover_note';
-- [src: 最終設計v5.5 L14]
alter type content_kind add value if not exists 'management_note';
-- [src: 最終設計v5.5 L15]
alter type content_kind add value if not exists 'review_decision_note';
-- [src: 最終設計v5.5 L16]
alter type content_kind add value if not exists 'judgment_reason';
-- [src: 最終設計v5.5 L17]
alter type content_kind add value if not exists 'evaluation_note';
-- [src: 最終設計v5.5 L18]
alter type content_kind add value if not exists 'approval_note';
-- [src: 最終設計v5.5 L19]
alter type content_kind add value if not exists 'selection_note';
-- [src: 最終設計v5.5 L20]
alter type content_kind add value if not exists 'confirmation_note';
-- [src: 最終設計v5.5 L21]
alter type content_kind add value if not exists 'case_note';

-- ###################### TRANSACTION BOUNDARY：ここまでを確定（commit）する。列挙型の値の追加は、確定後でないと使えない ######################

-- ###################### PART 2 ######################
set check_function_bodies = off;   -- 関数本体が、後から作る表・関数を参照するため（実行時に解決される）

-- ===== 2-1 関数 =====
-- 追記専用
-- [src: 設計案v2 L32]
create or replace function forbid_mutation() returns trigger language plpgsql as $$
begin
  raise exception '% on % is not allowed (append-only)', tg_op, tg_table_name using errcode = '42501';
end $$;
-- [src: 設計案v2 L43]
create or replace function log_history() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into row_history(table_name,row_id,op,old_row) values (tg_table_name, old.id, tg_op, to_jsonb(old));
  return case when tg_op = 'DELETE' then old else new end;
end $$;
-- [src: 設計案v2 L58]
create or replace function app_role() returns staff_role language sql stable security definer set search_path = public as $$
  select role from staff where id = auth.uid() and active and coalesce((select open from app_gate), false)   -- v6.3 H1：閉鎖中は NULL
$$;
-- [src: 設計案v2 L98]
create or replace function app_can_access(p_client uuid, p_store uuid default null) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select open from app_gate), false) and exists (   -- v6.3 H1：閉鎖中は偽
    select 1 from staff s
    where s.id = auth.uid() and s.active and (
      s.role = 'admin' or exists (
        select 1 from staff_assignments a
        where a.staff_id = s.id and a.client_id = p_client
          and (a.store_id is null or p_store is null or a.store_id = p_store)))
  )
$$;
-- [src: 設計案v2 L127]
create or replace function policy(p_key text) returns jsonb language sql stable security definer set search_path = public as $$
  select value from policy_settings where key = p_key
    and (current_setting('role', true) is distinct from 'authenticated' or p_key like 'sla.%' or has_cap('candidate_view') or has_cap('admin_request'))   -- 利用者は、SLA以外の設定を、閲覧権限なしに読めない
  order by effective_from desc, id desc limit 1
$$;
-- [src: 設計案v2 L179]
create or replace function guard_rule_version() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.status := 'draft';
    new.content_hash := encode(digest(new.content::text, 'sha256'), 'hex');
    return new;
  end if;
  -- UPDATE
  if new.status is distinct from old.status and pg_trigger_depth() < 2 then
    raise exception 'status can change only through the workflow';
  end if;
  if old.status in ('draft','test_failed') then
    if new.content is distinct from old.content then
      if not has_cap('rule_draft') then raise exception 'not allowed'; end if;
      new.content_hash := encode(digest(new.content::text, 'sha256'), 'hex');
      new.status := 'draft';           -- 内容を変えたら、テスト結果は無効
    end if;
  else
    if new.content is distinct from old.content or new.content_hash is distinct from old.content_hash
       or new.change_reason is distinct from old.change_reason or new.rule_set_id is distinct from old.rule_set_id then
      raise exception 'rule version is immutable once tested/active';
    end if;
  end if;
  return new;
end $$;
-- [src: 設計案v2 L207]
create or replace function guard_rule_set() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'rule_sets is updated only by rule_applications'; end if;
  return new;
end $$;
-- [src: 設計案v2 L236]
create or replace function guard_draft() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'reply_drafts is updated only by status events'; end if;
  return new;
end $$;
-- [src: 設計案v2 L266]
create or replace function check_gen_rule() returns trigger language plpgsql as $$
declare gc uuid; rc uuid;
begin
  select client_id into gc from generation_runs where id = new.generation_run_id;
  select client_id into rc from rule_set_versions where id = new.rule_set_version_id;
  if rc is not null and rc is distinct from gc then raise exception 'rule version of another client'; end if;
  return new;
end $$;
-- 合否の計算（基準 R0〜R6。詳細は設計案v2.md 6章）
-- [src: 設計案v2 L495]
create or replace function finalize_regression_run(p_run uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare
  r regression_runs; k int; crit jsonb := '{}'::jsonb; ok boolean;
  n_cases int; r1 int; r2 int; r3_new numeric; r3_base numeric; ff_new numeric; ff_base numeric;
  r5 int; r6 numeric; r4 boolean; margin numeric := (policy('regression.false_fail_margin'))::numeric;
begin
  select * into r from regression_runs where id = p_run;
  k := r.runs_per_case;
  if (select count(*) from regression_results where run_id = p_run) <> k * (select count(*) from dataset_cases where dataset_version_id = r.dataset_version_id)
  then raise exception 'results incomplete'; end if;

  create temp table _agg on commit drop as
  select c.id as case_id, c.holdout, c.expected_verdict as ev,
         bool_and(x.actual_verdict = c.expected_verdict) as new_ok,
         bool_or(x.actual_verdict <> c.expected_verdict) as new_any_wrong,
         bool_and(x.baseline_verdict = c.expected_verdict) as base_ok,
         bool_and(c.expected_critical_defects <@ x.detected_defects) as crit_all_found,
         bool_and(x.in_scope) as in_scope,
         count(distinct x.actual_verdict) = 1 as stable,
         bool_and(x.actual_verdict = x.baseline_verdict) as same_as_base
  from dataset_cases c join regression_results x on x.case_id = c.id and x.run_id = p_run
  where c.dataset_version_id = r.dataset_version_id
  group by c.id, c.holdout, c.expected_verdict;

  select count(*) into n_cases from _agg;
  crit := crit || jsonb_build_object('R0_min_cases', n_cases >= (policy('regression.min_cases'))::int
                                     and coalesce((select (coverage->>'ok')::boolean from dataset_versions where id = r.dataset_version_id), false));
  select count(*) into r1 from _agg a join dataset_cases c on c.id = a.case_id
   where cardinality(c.expected_critical_defects) > 0 and not a.crit_all_found;         -- R1 重大不備の見逃し＝0
  crit := crit || jsonb_build_object('R1_critical_miss_zero', r1 = 0, 'R1_count', r1);
  select count(*) into r2 from _agg where base_ok and not new_ok;                       -- R2 劣化ゼロ
  crit := crit || jsonb_build_object('R2_no_regression', r2 = 0, 'R2_count', r2);
  select avg(new_ok::int), avg(coalesce(base_ok,false)::int) into r3_new, r3_base from _agg;   -- R3 一致率
  select avg(new_any_wrong::int) filter (where ev='pass'), avg((not coalesce(base_ok,false))::int) filter (where ev='pass')
    into ff_new, ff_base from _agg;
  crit := crit || jsonb_build_object('R3_match_rate', r3_new >= r3_base, 'R3_false_fail', coalesce(ff_new,0) <= coalesce(ff_base,0) + margin);
  select count(*) into r5 from _agg where not in_scope and not same_as_base;           -- R5 スコープ外の不変
  crit := crit || jsonb_build_object('R5_out_of_scope_unchanged', r5 = 0);
  select avg(stable::int) into r6 from _agg;                                             -- R6 安定性
  crit := crit || jsonb_build_object('R6_stability', r6 >= (policy('regression.stability_min'))::numeric);
  -- R4 holdout だけでも R1〜R3 を満たす
  select (count(*) filter (where base_ok and not new_ok) = 0)
         and (coalesce(avg(new_ok::int),1) >= coalesce(avg(coalesce(base_ok,false)::int),0))
    into r4 from _agg where holdout;
  crit := crit || jsonb_build_object('R4_holdout', coalesce(r4,false),
     'R4_holdout_critical', not exists (select 1 from _agg a join dataset_cases c on c.id=a.case_id where a.holdout and cardinality(c.expected_critical_defects)>0 and not a.crit_all_found));
  ok := not exists (select 1 from jsonb_each(crit) e where jsonb_typeof(e.value) = 'boolean' and e.value = 'false'::jsonb);
  insert into regression_run_finals(run_id, passed, criteria) values (p_run, ok, crit);
  return ok;
end $$;
-- 適用に必要なデータセット版（顧客ルール＝その顧客の有効版＋全社共通の架空データ。全社共通ルール＝全社共通の架空データ＋各顧客の有効版）
-- [src: 設計案v2 L548]
create or replace function required_dataset_versions(p_version uuid) returns setof uuid
language sql stable security definer set search_path = public as $$
  with v as (select client_id from rule_set_versions where id = p_version),
  cur as (
    select distinct on (coalesce(d.client_id,'00000000-0000-0000-0000-000000000000'::uuid))
           a.dataset_version_id, d.client_id
    from dataset_activations a join dataset_versions d on d.id = a.dataset_version_id
    order by coalesce(d.client_id,'00000000-0000-0000-0000-000000000000'::uuid), a.id desc)
  select dataset_version_id from cur
  where client_id is null
     or (select client_id from v) is null            -- 全社共通ルール：全顧客の有効版
     or client_id = (select client_id from v)         -- 顧客のルール：その顧客の有効版
$$;
-- テスト結果→ルール版の状態
-- [src: 設計案v2 L563]
create or replace function on_run_final() returns trigger language plpgsql security definer set search_path = public as $$
declare v uuid; h text; missing int; failed int;
begin
  select rule_set_version_id, content_hash into v, h from regression_runs where id = new.run_id;
  select count(*) into failed from regression_run_finals f join regression_runs r on r.id = f.run_id
   where r.rule_set_version_id = v and r.content_hash = h and not f.passed;
  select count(*) into missing from required_dataset_versions(v) d
   where not exists (select 1 from regression_runs r join regression_run_finals f on f.run_id = r.id
                      where r.rule_set_version_id = v and r.content_hash = h and r.dataset_version_id = d and f.passed);
  update rule_set_versions set status = case when failed > 0 then 'test_failed'::rule_status
                                             when missing = 0 then 'test_passed'::rule_status else 'testing'::rule_status end
   where id = v and status in ('draft','testing','test_failed','test_passed') and content_hash = h;
  return new;
end $$;
-- [src: 設計案v2 L666]
create or replace function check_decision() returns trigger language plpgsql security definer set search_path = public as $$
declare c improvement_candidates;
begin
  if not has_cap('candidate_decide') then raise exception 'admin only'; end if;
  select * into c from improvement_candidates where id = new.candidate_id for update;
  if new.decision in ('reject','hold') and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.decision = 'adopt_with_changes' and new.modified_proposal is null then raise exception 'modified proposal required'; end if;
  if new.decision in ('adopt','adopt_with_changes') and c.individual_preference_risk
     and coalesce(btrim(new.risk_acknowledgement),'') = '' then raise exception 'acknowledge individual-preference risk'; end if;
  update improvement_candidates set status = case new.decision
     when 'adopt' then 'adopted'::candidate_status when 'adopt_with_changes' then 'adopted_modified'::candidate_status
     when 'reject' then 'rejected'::candidate_status else 'on_hold'::candidate_status end where id = c.id;
  return new;
end $$;
-- [src: 設計案v2 L681]
create or replace function guard_candidate() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'candidate status changes only by decisions'; end if;
  return new;
end $$;
-- [src: 設計案v2 L708]
create or replace function on_rule_application() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update rule_set_versions set status = 'retired' where id = new.previous_version_id and status = 'active';
  update rule_set_versions set status = 'active' where id = new.rule_set_version_id;
  update rule_sets set active_version_id = new.rule_set_version_id where id = new.rule_set_id;
  return new;
end $$;
-- 適用：唯一の入口。条件を満たさなければ、管理者でも適用できない
-- [src: 設計案v2 L718]
create or replace function apply_rule_version(p_version uuid, p_comment text default null, p_ack_untested boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare v rule_set_versions; rs rule_sets; missing int; new_id uuid; untested int;
begin
  if not has_cap('rule_apply') then raise exception 'admin only'; end if;
  select * into v from rule_set_versions where id = p_version for update;
  select * into rs from rule_sets where id = v.rule_set_id for update;
  if v.status <> 'test_passed' then raise exception 'regression test not passed'; end if;
  if v.content_hash <> encode(digest(v.content::text,'sha256'),'hex') then raise exception 'content hash mismatch'; end if;
  -- 現在の有効データセットすべてで、同じ内容ハッシュのテストに合格していること
  select count(*) into missing from required_dataset_versions(p_version) d
   where not exists (select 1 from regression_runs r join regression_run_finals f on f.run_id = r.id
                      where r.rule_set_version_id = p_version and r.content_hash = v.content_hash
                        and r.dataset_version_id = d and f.passed);
  if missing > 0 then raise exception 'required datasets not all passed'; end if;
  -- 全社共通ルール：データセット未整備の顧客があれば、その旨の確認が必要
  if rs.client_id is null then
    select count(*) into untested from clients c where not exists (
      select 1 from dataset_activations a join dataset_versions d on d.id = a.dataset_version_id where d.client_id = c.id);
    if untested > 0 and not p_ack_untested then raise exception 'acknowledge clients without dataset'; end if;
  end if;
  if not exists (select 1 from rule_result_views w where w.rule_set_version_id = p_version
                  and w.content_hash = v.content_hash and w.viewed_by = auth.uid()
                  and w.viewed_at > (select max(finalized_at) from regression_run_finals f join regression_runs r on r.id = f.run_id where r.rule_set_version_id = p_version))
  then raise exception 'review the test results first'; end if;
  -- 改善候補由来なら、管理者の採用の判断が必要
  if v.source_candidate_id is not null and not exists (
      select 1 from candidate_decisions d where d.candidate_id = v.source_candidate_id and d.decision in ('adopt','adopt_with_changes'))
  then raise exception 'candidate not adopted'; end if;
  -- 重大事案の調査中は、同じ範囲の新規適用を止める（ロールバックは別関数）
  if exists (select 1 from incidents i where i.status = 'investigating' and i.rule_set_id = v.rule_set_id) then
    raise exception 'open incident on this rule set'; end if;
  insert into rule_applications(rule_set_id, rule_set_version_id, previous_version_id, kind, comment, untested_clients_ack)
    values (v.rule_set_id, v.id, rs.active_version_id, 'apply', p_comment, p_ack_untested) returning id into new_id;
  -- [骨格] 同じ関数内で rule_monitorings を作成する（監視の開始）
  return new_id;
end $$;
-- ロールバック：過去に有効だった版へ戻す。テストの再実行は不要（運用実績のある状態への復帰）。理由必須・管理者のみ
-- [src: 設計案v2 L757]
create or replace function rollback_rule(p_rule_set uuid, p_to_version uuid, p_reason text, p_incident uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare rs rule_sets; new_id uuid;
begin
  if not has_cap('rule_apply') then raise exception 'admin only'; end if;
  if coalesce(btrim(p_reason),'') = '' then raise exception 'reason required'; end if;
  select * into rs from rule_sets where id = p_rule_set for update;
  if not exists (select 1 from rule_applications a where a.rule_set_version_id = p_to_version and a.rule_set_id = p_rule_set) then
    raise exception 'target version was never active'; end if;
  insert into rule_applications(rule_set_id, rule_set_version_id, previous_version_id, kind, comment, incident_id)
    values (p_rule_set, p_to_version, rs.active_version_id, 'rollback', p_reason, p_incident) returning id into new_id;
  return new_id;
end $$;
-- [src: 設計案v2 L820]
create or replace function write_audit() returns trigger language plpgsql security definer set search_path = public as $$
declare prev text; d text;
begin
  perform pg_advisory_xact_lock(7001);                    -- 連鎖の順序を直列化
  select chain_hash into prev from audit_log order by id desc limit 1;
  d := encode(digest(to_jsonb(new)::text, 'sha256'), 'hex');
  insert into audit_log(action, table_name, row_id, row_digest, prev_hash, chain_hash)
  values (tg_op, tg_table_name, (to_jsonb(new)->>'id'), d, prev,
          encode(digest(coalesce(prev,'') || d || tg_table_name || now()::text, 'sha256'), 'hex'));
  return new;
end $$;
-- v2 の check_analysis_run を置き換え：複数店舗の分析は、有効な承認が全店舗・分析の目的・実行時点を覆うこと
-- [src: 設計案v3 L56]
create or replace function check_analysis_run() returns trigger language plpgsql as $$
begin
  if exists (select 1 from unnest(new.store_ids) s where not exists (select 1 from stores where id = s and client_id = new.client_id)) then
    raise exception 'store of another client';
  end if;
  if cardinality(new.store_ids) > 1 then
    if not exists (
      select 1 from cross_store_authorizations a
      where a.client_id = new.client_id and a.purpose = new.purpose
        and now() between a.valid_from and a.valid_to
        and not exists (select 1 from cross_store_authorization_revocations r where r.authorization_id = a.id)
        and not exists (select 1 from unnest(new.store_ids) s
                         where not exists (select 1 from cross_store_authorization_stores x where x.authorization_id = a.id and x.store_id = s)))
    then raise exception 'no valid cross-store authorization'; end if;
  end if;
  return new;
end $$;
-- [src: 設計案v3 L122]
create or replace function store_content(p_client uuid, p_kind content_kind, p_body text) returns uuid
language plpgsql security definer set search_path = public as $$
declare k text := encode(gen_random_bytes(32), 'hex'); id uuid;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;   -- v6.3 H1f
  insert into content_blobs(client_id, kind, body, hmac_key, digest)
  values (p_client, p_kind, p_body, k, encode(hmac(p_body, k, 'sha256'), 'hex')) returning content_blobs.id into id;
  return id;
end $$;
-- [src: 設計案v3 L130]
create or replace function guard_blob() returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then raise exception 'blobs are never deleted; they are emptied by erasure'; end if;
  if current_setting('app.erasing', true) is distinct from 'on' then raise exception 'blob changes only through erasure'; end if;
  if new.id <> old.id or new.client_id <> old.client_id or new.kind <> old.kind or new.digest <> old.digest or new.created_at <> old.created_at
     or new.status = 'active' then raise exception 'only erasure/anonymization is allowed'; end if;
  return new;
end $$;
-- [src: 設計案v3 L166]
create or replace function current_revision_id(p_review uuid) returns uuid language sql stable security definer set search_path = public as $$
  select id from review_revisions where review_id = p_review order by revision_no desc limit 1
$$;
-- 修正理由の必須検査（v2 の check_edit_reason を置き換え：理由本文は保管庫から確認）
-- [src: 設計案v3 L190]
create or replace function check_edit_reason() returns trigger language plpgsql security definer set search_path = public as $$
declare must boolean; has_text boolean;
begin
  must := new.critical_flag or new.confirmed_fact_changed or exists (
    select 1 from inspections i join inspection_findings f on f.inspection_id = i.id
    where i.version_id = new.from_version_id and f.severity = 'critical' and f.item in ('review_consistency','store_info_accuracy'));
  select coalesce(btrim(b.body),'') <> '' into has_text from content_blobs b where b.id = new.reason_content_id;
  if must and (not coalesce(has_text,false) or not exists (select 1 from edit_reason_links l where l.edit_record_id = new.id)) then
    raise exception 'reason (category and text) is required for this edit';
  end if;
  return null;
end $$;
-- 復元時：バックアップから復元した直後に、erasure_ledger に基づく再削除を必ず実行する（[骨格] reapply_erasures）
-- [src: 設計案v3 L276]
create or replace function on_review_revision() returns trigger language plpgsql security definer set search_path = public as $$
declare d record; prev_digest text; act uuid; p record; tid uuid;
begin
  perform set_config('app.actor', 'system', true);   -- v6.1 F7
  select body_digest into prev_digest from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1;
  if new.revision_no > 1 and (new.state = 'deleted' or new.body_digest is distinct from prev_digest or new.star is distinct from
      (select star from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1)) then
    -- 投稿前の返信：承認を停止（古い情報に基づく返信を承認・投稿させない）
    for d in select id, client_id, current_status from reply_drafts
             where review_id = new.review_id and current_status in ('drafted','inspecting','needs_fix','awaiting_approval','approved','needs_human','needs_recheck','rejected') loop
      act := record_system_action(d.client_id, 'on_review_revision', 'review_revised', 'reply_drafts', d.id, d.current_status::text, 'stale_review', 'review_revisions', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (d.client_id, d.id, d.current_status, 'stale_review', null, 'review revision ' || new.revision_no || ' (' || new.state || ')', act);
    end loop;
    -- 投稿済みの返信：状態は変えず、品質責任者の確認タスクを作る（作成を記録）
    for p in select p2.client_id, p2.draft_id from post_attempt_state s join post_attempts p2 on p2.id = s.attempt_id
             where p2.review_id = new.review_id and s.state = 'succeeded' loop
      insert into followup_tasks(client_id, kind, ref_type, ref_id)
        values (p.client_id, case when new.state = 'deleted' then 'review_deleted_after_post' else 'review_edited_after_post' end, 'reply_draft', p.draft_id)
        returning id into tid;
      perform record_system_action(p.client_id, 'on_review_revision', 'followup_task_created', 'followup_tasks', tid, null, 'open', 'review_revisions', new.id);
    end loop;
  end if;
  perform set_config('app.actor', '', true);   -- v6.1 F7
  return new;
end $$;
-- [src: 設計案v3 L369]
create or replace function guard_prompt_version() returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then raise exception 'prompt versions are never deleted'; end if;
  if tg_op = 'INSERT' then new.status := 'draft'; new.body_hash := encode(digest(new.body,'sha256'),'hex'); return new; end if;
  if old.status = 'frozen' then raise exception 'frozen prompt version is immutable'; end if;
  new.body_hash := encode(digest(new.body,'sha256'),'hex');
  return new;
end $$;
-- pipeline の content 例：{"generation":{"prompt_version_id":"…","prompt_hash":"…","model_id":"…","params":{…}},
--                          "inspection":{"prompt_version_id":"…","prompt_hash":"…","model_id":"…","params":{…}}}
-- [src: 設計案v3 L437]
create or replace function check_pipeline_content() returns trigger language plpgsql security definer set search_path = public as $$
declare k text; pv prompt_template_versions; m ai_models; fam jsonb := '{}'::jsonb; prov jsonb := '{}'::jsonb;
begin
  if (select kind from rule_sets where id = new.rule_set_id) <> 'pipeline' then return new; end if;
  foreach k in array array['generation','inspection'] loop
    select * into pv from prompt_template_versions where id = (new.content->k->>'prompt_version_id')::uuid;
    if pv.id is null or pv.status <> 'frozen' or pv.body_hash <> new.content->k->>'prompt_hash' then raise exception '% prompt must be frozen and match its hash', k; end if;
    select * into m from ai_models where id = (new.content->k->>'model_id')::uuid;
    if m.id is null or m.status <> 'approved' then raise exception '% model not approved', k; end if;
    prov := prov || jsonb_build_object(k, (select provider from ai_services where id = m.service_id));
    fam := fam || jsonb_build_object(k, m.family);
  end loop;
  -- 生成と検査は別系統（提供元が異なる）。例外は設けない
  if prov->>'generation' = prov->>'inspection' then raise exception 'generation and inspection must use different providers'; end if;
  return new;
end $$;
-- モデル／指示文が変わる場合：新しい pipeline 版を作り、ルールと同じ回帰テスト（R0〜R8）に合格してから、apply_rule_version で適用する
-- [src: 設計案v3 L463]
create or replace function role_rank(r staff_role) returns int language sql immutable as $$
  select case r when 'operator' then 1 when 'quality_lead' then 2 when 'admin' then 3 end
$$;
-- [src: 設計案v3 L546]
create or replace function check_evidence() returns trigger language plpgsql security definer set search_path = public as $$
declare ec uuid;
begin
  if new.client_id is null then
    if new.source_type = 'rule_source' then return new; end if;
    if new.source_type = 'dataset_case' and (select origin from dataset_cases where id = new.source_id) in ('synthetic_generalized','injected_defect')
       and (select client_id from dataset_cases where id = new.source_id) is null then return new; end if;
    raise exception 'platform candidate may cite only rule sources or generalized cases';
  end if;
  if new.source_type = 'rule_source' then return new; end if;     -- 顧客の候補が公開情報・ガイドラインを併記するのは可
  if new.source_type = 'edit_record' then select client_id into ec from edit_records where id = new.source_id;
  elsif new.source_type = 'inspection_finding' then select client_id into ec from inspection_findings where id = new.source_id;
  else select client_id into ec from dataset_cases where id = new.source_id; end if;
  if ec is distinct from new.client_id then raise exception 'evidence of another client'; end if;
  return new;
end $$;
-- [src: 設計案v3 L581]
create or replace function flag_enabled(p_flag text, p_client uuid, p_store uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(bool_and(v), true) from (
    select distinct on (scope, scope_ref) value as v from system_flags
    where flag = p_flag and ((scope = 'global') or (scope = 'client' and scope_ref = p_client) or (scope = 'store' and scope_ref = p_store))
    order by scope, scope_ref, created_at desc) q
$$;
-- [src: 設計案v3 L639]
create or replace function guard_attempt_state() returns trigger language plpgsql as $$
begin if pg_trigger_depth() < 2 then raise exception 'post state changes only via events'; end if; return new; end $$;
-- [src: 設計案v3 L644]
create or replace function on_attempt_created() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into post_attempt_state(attempt_id, review_id, kind, state) values (new.id, new.review_id, new.kind, 'in_progress');  -- ここで一意索引が二重投稿を拒否する
  return new;
end $$;
-- [src: 設計案v3 L651]
create or replace function on_attempt_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur text; nxt text; a post_attempts; dcur draft_status; act uuid;
begin
  select state into cur from post_attempt_state where attempt_id = new.attempt_id for update;
  select * into a from post_attempts where id = new.attempt_id;
  nxt := case
    when cur = 'in_progress' and new.event = 'succeeded' then 'succeeded'
    when cur = 'in_progress' and new.event = 'failed' then 'failed'
    when cur = 'in_progress' and new.event = 'unknown' then 'unknown'
    when cur = 'in_progress' and new.event = 'abandoned' then 'abandoned'
    when cur = 'unknown' and new.event = 'confirmed_posted' then 'succeeded'
    when cur = 'unknown' and new.event = 'confirmed_not_posted' then 'failed'
    else null end;
  if nxt is null then raise exception 'invalid post event % in state %', new.event, cur; end if;
  if new.event = 'abandoned' and coalesce(btrim(new.note),'') = '' then raise exception 'reason required'; end if;
  update post_attempt_state set state = nxt, updated_at = now() where attempt_id = new.attempt_id;
  if nxt = 'succeeded' then
    -- 返信の状態は、状態イベント（遷移表：approved→posted は system のみ）を経由して更新する（不具合C：直接の更新を廃止）
    select current_status into dcur from reply_drafts where id = a.draft_id;
    perform set_config('app.actor', 'system', true);   -- 以降はシステム処理（状態遷移・事案の起票）
    if dcur = 'approved' then
      act := record_system_action(a.client_id, 'on_attempt_event', 'post_succeeded', 'reply_drafts', a.draft_id, 'approved', 'posted', 'post_attempt_events', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (a.client_id, a.draft_id, 'approved', 'posted', null, 'post_succeeded', act);
    end if;
    if new.actual_digest is distinct from a.approved_body_digest then
      perform open_incident(a.client_id, 'posted_text_diverged', 'critical', 'posted text differs from approved text', 'post_attempt', a.id);   -- システムによる起票（G4h）
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return new;
end $$;
-- 投稿の開始：唯一の入口。承認済み・最新の口コミ・緊急停止なし・二重投稿なし、を確認してから記録する
-- [src: 設計案v3 L679]
create or replace function create_post_attempt(p_draft uuid, p_mode text, p_kind text, p_review_checked_at timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare d reply_drafts; ap approvals; v reply_versions; rev review_revisions; id uuid; seq int; pm text; bd text;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;   -- v6.3 H1e
  select * into d from reply_drafts where id = p_draft for update;
  if not has_cap('record_post') or not app_can_access(d.client_id, d.store_id) then raise exception 'not allowed'; end if;
  if d.current_status not in ('approved') and not (p_kind = 'update' and d.current_status = 'posted') then raise exception 'draft is not approved'; end if;
  select * into ap from approvals where draft_id = p_draft and decision = 'approved' order by created_at desc limit 1;
  select * into v from reply_versions where draft_id = p_draft order by version_no desc limit 1;
  if ap.version_id <> v.id then raise exception 'approved version is not the latest'; end if;
  select r.* into rev from review_revisions r where r.id = current_revision_id(d.review_id);
  if rev.id <> d.based_on_revision_id or rev.state <> 'active' then raise exception 'review changed or deleted'; end if;
  if p_review_checked_at < now() - interval '15 minutes' then raise exception 'review must be re-checked just before posting'; end if;
  if not flag_enabled('posting_enabled', d.client_id, d.store_id) then raise exception 'posting is disabled'; end if;
  select mode into pm from store_posting_modes where store_id = d.store_id order by created_at desc limit 1;
  if p_mode is distinct from coalesce(pm,'manual') then raise exception 'posting mode mismatch'; end if;
  select b.digest into bd from content_blobs b where b.id = v.body_content_id;
  select count(*) + 1 into seq from post_attempts where review_id = d.review_id;
  insert into post_attempts(client_id, store_id, review_id, draft_id, version_id, approval_id, based_on_revision_id, kind, mode,
                            idempotency_key, approved_body_digest, review_checked_at, initiated_by)
  values (d.client_id, d.store_id, d.review_id, d.id, v.id, ap.id, rev.id, p_kind, p_mode,
          encode(digest(d.review_id::text || v.id::text || p_kind || seq::text, 'sha256'), 'hex'), v.body_digest, p_review_checked_at, auth.uid())
  returning post_attempts.id into id;     -- 二重投稿は、post_attempt_state の一意索引が拒否する（例外 → 呼び出し側が double_post_blocked を記録）
  insert into post_attempt_rule_versions(attempt_id, rule_set_version_id, role)
    select id, g.rule_set_version_id, 'generation' from generation_rule_versions g join generation_runs r on r.id = g.generation_run_id where r.version_id = v.id
    union select id, i.rule_set_version_id, 'inspection' from inspection_rule_versions i join inspections n on n.id = i.inspection_id where n.version_id = v.id;
  return id;
end $$;
-- [src: 設計案v3 L762]
create or replace function check_incident_close() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'closed' then
    if not has_cap('incident_close') then raise exception 'admin only'; end if;
    if new.cause is null then raise exception 'cause required'; end if;
    if not exists (select 1 from corrective_actions where incident_id = new.incident_id) then raise exception 'at least one corrective action (or documented waiver) required'; end if;
    if exists (select 1 from corrective_actions a where a.incident_id = new.incident_id
               and coalesce((select status from corrective_action_events e where e.action_id = a.id order by created_at desc limit 1),'open') not in ('done','waived','verified'))
    then raise exception 'open corrective actions remain'; end if;
    if (select severity from incidents where id = new.incident_id) = 'critical'
       and exists (select 1 from incident_events e where e.incident_id = new.incident_id and e.status = 'investigating' group by e.incident_id having bool_and(e.actor = new.actor))
    then raise exception 'critical incident must be closed by an admin other than the sole investigator'; end if;
  end if;
  return new;
end $$;
-- ※ 管理者は approve_reply_quality（通常の承認）を持たない。品質責任者は approve_reply_executive・rule_apply・candidate_decide を持たない
-- [src: 設計案v4 L56]
create or replace function has_cap(p_cap text) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select open from app_gate), false) and exists (select 1 from staff s join role_capabilities rc on rc.role = s.role
                  where s.id = auth.uid() and s.active and rc.capability = p_cap)   -- v6.3 H1：閉鎖中は偽
$$;
-- [src: 設計案v4 L60]
create or replace function current_actor_kind() returns text language sql stable as $$
  select case when current_setting('app.actor', true) = 'system' then 'system' else coalesce(app_role()::text, 'system') end
$$; -- システムの処理は、関数の冒頭で set_config('app.actor','system',true) を行う（人の操作から呼ばれる場合も判別できる）
-- 主管理者の移譲・管理者の追加／降格／無効化は、admin_requests（二者承認）経由のみ。どちらも1つのトランザクションで完了させる
-- 運用開始の宣言：条件が揃わないと宣言できない（実顧客のデータを扱う前の関門）
-- [src: 設計案v4 L90]
create or replace function declare_operational(p_request uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not has_cap('admin_request') then raise exception 'admin only'; end if;
  if (select count(*) from staff where role = 'admin' and active) < 2 then raise exception 'need two admins'; end if;
  if (select count(*) from staff where is_primary_admin and active) <> 1 then raise exception 'need one primary admin'; end if;
  if (select count(*) from staff where role = 'quality_lead' and active) < 2 then raise exception 'need at least two quality leads'; end if;
  if not exists (select 1 from backup_attestations where valid_until >= current_date) then raise exception 'backup retention not attested'; end if;
  if not exists (select 1 from retention_policies where kind = 'replied' and scope = 'default') then raise exception 'retention policy missing'; end if;
  insert into system_state_events(event, snapshot, admin_request_id)
    values ('operational_declared', jsonb_build_object('admins', (select count(*) from staff where role = 'admin' and active)), p_request);
end $$;
-- 手動投稿の既定：ref_kind='composite'（口コミ識別子＋自己申告の更新日時＋本文ダイジェスト）。API から返信の識別子が得られる場合のみ 'api_resource'
-- 取得できない項目（例：Google側が確定した更新日時）は、理由コードつきで 'unavailable' として記録する
-- [src: 設計案v4 L221]
create or replace function normalize_reply_text(t text) returns text language sql immutable as $$
  select normalize(btrim(regexp_replace(replace(t, E'\r\n', E'\n'), '[ \t　]+', ' ', 'g')), NFKC)
$$;
-- 投稿文の相違の判定：
--   identical   ＝ 完全一致
--   format_only ＝ 空白・改行・全半角などの違いだけ（警告を表示。事案にはしない）
--   content     ＝ 内容の相違（重大事案を自動起票し、投稿完了の記録に警告を表示）
-- [src: 設計案v4 L228]
create or replace function classify_post_diff(p_approved_digest text, p_actual_digest text, p_approved_norm text, p_actual_norm text) returns text
language sql immutable as $$
  select case when p_approved_digest = p_actual_digest then 'identical' when p_approved_norm = p_actual_norm then 'format_only' else 'content' end
$$;
-- [src: 設計案v4 L281]
create or replace function check_model_status() returns trigger language plpgsql security definer set search_path = public as $$
declare m ai_models; rv ai_service_reviews;
begin
  select * into m from ai_models where id = new.ai_model_id;
  if new.to_status = 'approved' then
    if new.admin_request_id is null then raise exception 'two-person approval required'; end if;
    select * into rv from ai_service_reviews where service_id = m.service_id order by created_at desc, id desc limit 1;
    if rv.status <> 'approved' or rv.valid_until < current_date then raise exception 'service review missing/expired'; end if;
    if new.tier = 'production' and rv.tier <> 'production' then raise exception 'service not approved for production data'; end if;
    -- 品質評価：該当モデルを含む構成の回帰テストに合格していること
    if new.evaluation_run_id is null or not exists (select 1 from regression_run_finals f where f.run_id = new.evaluation_run_id and f.passed)
    then raise exception 'passed quality evaluation required'; end if;
  end if;
  return new;
end $$;
-- [src: 設計案v4 L301]
create or replace function begin_ai_call(p_client uuid, p_purpose text, p_model uuid, p_prompt uuid, p_pipeline uuid,
                                         p_params jsonb, p_input_digest text, p_classes text[], p_redaction uuid, p_origin text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m ai_models; rv ai_service_reviews; id uuid; ra text[]; dis uuid[]; cl clients;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;   -- v6.3 H1d
  select * into cl from clients where id = p_client;
  select * into m from ai_models where id = p_model;
  select * into rv from ai_service_reviews where service_id = m.service_id order by created_at desc, id desc limit 1;
  if not flag_enabled('ai_calls_enabled', p_client, null) then raise exception 'ai calls are disabled'; end if;
  if rv.status <> 'approved' or rv.valid_until < current_date then raise exception 'ai service not approved or review expired'; end if;
  if not (p_classes <@ rv.allowed_data_classes) then raise exception 'data class not allowed for this service'; end if;
  -- 実データ：顧客が production、サービスが production 区分で承認済み、顧客の同意の記録が有効、のすべてが必要
  if p_origin = 'real' then
    if cl.data_mode <> 'production' then raise exception 'client is not in production mode'; end if;
    if rv.tier <> 'production' or m.status <> 'approved' then raise exception 'service/model not approved for real data'; end if;
    if not exists (select 1 from client_ai_consents c where c.client_id = p_client and c.valid_until >= current_date) then raise exception 'client consent missing'; end if;
  else
    if cl.data_mode = 'production' and p_origin = 'anonymized' then null; end if;   -- 本番の顧客でも、匿名化・架空データの評価は可
  end if;
  select allowed_regions, disallowed_service_ids into ra, dis from client_ai_restrictions where client_id = p_client order by created_at desc limit 1;
  if ra is not null and not (rv.processing_region = any(ra)) then raise exception 'region not allowed for this client'; end if;
  if dis is not null and m.service_id = any(dis) then raise exception 'service disallowed for this client'; end if;
  if 'review_text_redacted' = any(p_classes) then
    if p_redaction is null then raise exception 'redaction report required'; end if;
    if exists (select 1 from redaction_reports r where r.id = p_redaction and r.client_id = p_client and r.residual_risk = 'needs_human' and r.human_checked_at is null)
    then raise exception 'human check of redaction required'; end if;
  end if;
  if 'reviewer_name' = any(p_classes) or 'reviewer_profile' = any(p_classes) or 'reviewer_url' = any(p_classes) then raise exception 'reviewer identity must not be sent'; end if;
  insert into ai_calls(client_id, purpose, ai_model_id, service_review_id, prompt_template_version_id, pipeline_version_id,
                       request_params, input_digest, data_classes, redaction_report_id, data_origin)
  values (p_client, p_purpose, p_model, rv.id, p_prompt, p_pipeline, p_params, p_input_digest, p_classes, p_redaction, p_origin) returning ai_calls.id into id;
  return id;
end $$;
-- [src: 設計案v4 L352]
create or replace function current_case_class(p_draft uuid) returns case_class language sql stable security definer set search_path = public as $$
  select case when not (current_setting('role', true) is distinct from 'authenticated') and not exists (select 1 from reply_drafts d where d.id = p_draft and app_can_access(d.client_id, d.store_id)) then null   -- 利用者は、自分の顧客の返信のみ
    else coalesce((select c.class from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
                    where c.review_revision_id = d.based_on_revision_id and (c.draft_id is null or c.draft_id = p_draft)
                    order by c.created_at desc, c.id desc limit 1), 'sensitive'::case_class) end
$$;
-- [src: 設計案v4 L421]
create or replace function all_steps_done(p_draft uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from unnest(required_steps(p_draft)) s where not exists (
    select 1 from approvals a where a.draft_id = p_draft and a.step = s and a.decision = 'approved'
       and a.version_id = (select id from reply_versions where draft_id = p_draft order by version_no desc limit 1)))
$$;
-- 判断不能の契機（検査・分類の両方）：
--   ①モデルが can_judge=false／不確実性の理由を返した ②k回の実行で判定が割れた（run_disagreement） ③決定的チェックとLLMの判定が矛盾（checker_conflict）
--   ④確信度が基準未満（ただし、確信度の自己申告は信頼性が低いため、①〜③を主、④を補助とする） ⑤自動修正の上限到達 ⑥分類が不確実
-- chk_critical_fails（v2）：has_critical なら verdict='fail'（undetermined にはできない）。重大な不備の疑いで判断できない場合は、escalated
-- [src: 設計案v4 L573]
create or replace function log_history_nokey() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into row_history(table_name, row_id, op, old_row) values (tg_table_name, null, tg_op, to_jsonb(old));
  return case when tg_op = 'DELETE' then old else new end;
end $$;
-- 結果（最終）：
--   品質責任者：品質承認、差し戻し、品質責任者確認の受付・判断、事実確認の完了、管理者への連絡の記録、引き継ぎ、ルール・パイプラインの draft、回帰テストの依頼、データセット候補、事案の調査、緊急停止、削除要請の受付
--   管理者  ：ルールの適用・ロールバック、改善候補の判断、設定値・権限・AIサービス・保持期間・横断分析・投稿方式の変更（二者承認）、削除の承認・実行、事案の終了、法務確認の記録
--   管理者は、返信の承認・品質責任者確認の判断を行わない（通常業務を止めない）。管理者から得た判断は record_management_decision で記録する
-- 運用開始後は、有効な品質責任者が2名以上、管理者が2名以上（v4 の check_admin_floor を置き換え）
-- [src: 設計案v5 L45]
create or replace function check_admin_floor() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from system_state_events where event = 'operational_declared') then
    if (select count(*) from staff where role = 'admin' and active) < 2 then raise exception 'at least two active admins are required'; end if;
    if (select count(*) from staff where role = 'quality_lead' and active) < 2 then raise exception 'at least two active quality leads are required'; end if;
    if (select count(*) from staff where is_primary_admin and active) <> 1 then raise exception 'exactly one primary admin is required'; end if;
  end if;
  return null;
end $$;
-- [src: 設計案v5 L146]
create or replace function check_categories() returns trigger language plpgsql as $$
begin
  if exists (select 1 from unnest(new.categories) c where not exists (select 1 from case_category_defs d where d.code = c and d.active))
  then raise exception 'unknown category'; end if;
  return new;
end $$;
-- 分類の置き換え（guard_classification）：pending（分類待ちの仮の状態）からは、規則・AI・人が判定を入れられる。
--   確定した重大案件（rule/ai/staff）を通常に下げるのは、品質責任者（classify_lower）のみ・理由必須。不確実な判定は通常にできない
-- [src: 設計案v5 L155]
create or replace function guard_classification() returns trigger language plpgsql security definer set search_path = public as $$
declare prev case_classifications;
begin
  if auth.uid() is not null and not app_can_access(new.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2b
  select * into prev from case_classifications where review_revision_id = new.review_revision_id order by created_at desc, id desc limit 1;
  if new.class = 'normal' and new.uncertain then raise exception 'uncertain classification cannot be normal'; end if;
  if prev.class = 'sensitive' and prev.method <> 'pending' and new.class = 'normal'
     and not (has_cap('classify_lower') and new.method in ('staff','quality_review')) then
    raise exception 'lowering to normal requires a quality lead with a reason';
  end if;
  return new;
end $$;
-- 返信の作成時に、分類待ちの仮の行（sensitive・uncertain・method='pending'）を自動で追加する（[骨格] after insert on reply_drafts）。
--   分類できなかった口コミは、重大案件として品質責任者確認に回る（下の自動起票）
-- [src: 設計案v5 L168]
create or replace function open_case_for_sensitive() returns trigger language plpgsql security definer set search_path = public as $$
declare dr reply_drafts; cid uuid;
begin
  if new.method = 'pending' then return null; end if;
  if new.class = 'sensitive' or new.uncertain then
    for dr in select * from reply_drafts where review_id = new.review_id and based_on_revision_id = new.review_revision_id
                 and current_status not in ('posted','closed_no_reply','stale_review') loop
      if not exists (select 1 from quality_review_cases q where q.draft_id = dr.id and q.reason_code in ('sensitive_case','classification_uncertain') and
           coalesce((select e.status from quality_review_events e where e.case_id = q.id order by e.created_at desc, e.id desc limit 1),'open') <> 'resolved') then
        insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
          values (dr.client_id, dr.id, case when new.uncertain then 'classification_uncertain' else 'sensitive_case' end, case when new.method = 'ai' then 'ai' else 'rule' end)
          returning id into cid;
        perform record_system_action(dr.client_id, 'open_case_for_sensitive', case when new.uncertain then 'classification_uncertain' else 'sensitive_classified' end,
                                     'quality_review_cases', cid, null, 'open', 'case_classifications', new.id);
      end if;
    end loop;
  end if;
  return null;
end $$;
-- 判断の効果（[骨格] resolve_quality_review）：
--   resume_normal ＝ 工程に復帰（検査から再開）。resume_with_policy ＝ 対応方針を付けて返信作成へ復帰。generic_reply_only ＝ 事実に触れない返信のみ許可。
--   request_fact_check ＝ 事実確認を開始。customer_confirmation ＝ 確認タスク。no_reply ＝ 終了（closed_no_reply。理由必須）
--   復帰後は、通常どおり検査と品質承認を通る。解決した品質責任者は、その返信の承認者になれない（reply_participants に含める）
-- [src: 設計案v5 L206]
create or replace function check_quality_review_event() returns trigger language plpgsql security definer set search_path = public as $$
declare pending boolean;
begin
  if auth.uid() is not null and not app_can_access((select c.client_id from quality_review_cases c where c.id = new.case_id)) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2c
  if new.status in ('in_review','reassigned') and not has_cap('quality_review_handle') then raise exception 'quality lead only'; end if;
  if new.status = 'resolved' then
    if not has_cap('quality_review_resolve') then raise exception 'quality lead only'; end if;
    -- 管理者への連絡が必要と記録されている場合は、その判断・対応方針の記録が済むまで解決できない（この案件だけが待つ。他の業務は止まらない）
    select exists (select 1 from management_contacts m where m.case_id = new.case_id and coalesce(
        (select e.status from management_contact_events e where e.contact_id = m.id order by e.created_at desc, e.id desc limit 1),'needed') in ('needed','contacted'))
      into pending;
    if pending then raise exception 'management contact is pending: record the decision first'; end if;
  end if;
  return new;
end $$;
-- [src: 設計案v5 L234]
create or replace function check_fact_check_event() returns trigger language plpgsql security definer set search_path = public as $$
declare r fact_check_requests; cid uuid;
begin
  select * into r from fact_check_requests where id = new.request_id;
  if auth.uid() is not null and not app_can_access(r.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2i
  if new.status in ('cleared','unverifiable') and not has_cap('clear_fact_check') then raise exception 'quality lead only'; end if;
  if new.status = 'unverifiable' then
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via) values (r.client_id, r.draft_id, 'fact_unverifiable', 'rule') returning id into cid;
    perform record_system_action(r.client_id, 'check_fact_check_event', 'fact_unverifiable', 'quality_review_cases', cid, null, 'open', 'fact_check_events', new.id);
  end if;
  return new;
end $$;
-- [src: 設計案v5 L243]
create or replace function on_inspection_undetermined() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; d reply_drafts; cid uuid; act uuid;
begin
  if new.verdict = 'undetermined' then
    select d2.* into d from reply_drafts d2 join reply_versions v on v.draft_id = d2.id where v.id = new.version_id;
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via, source_ref_type, source_ref_id)
      values (d.client_id, d.id, 'ai_undetermined', 'ai', 'inspection', new.id) returning id into cid;
    perform record_system_action(d.client_id, 'on_inspection_undetermined', 'quality_review_case_opened', 'quality_review_cases', cid, null, 'open', 'inspections', new.id);
    select current_status into cur from reply_drafts where id = d.id;
    if cur = 'inspecting' then
      act := record_system_action(d.client_id, 'on_inspection_undetermined', 'inspection_undetermined', 'reply_drafts', d.id, cur::text, 'quality_review', 'inspections', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, reason, system_action_id) values (d.client_id, d.id, cur, 'quality_review', 'inspection undetermined', act);
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;
-- [src: 設計案v5 L288]
create or replace function check_management_event() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not app_can_access(new.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2d
  if new.status in ('needed','contacted','not_needed') and not has_cap('contact_admin') then raise exception 'quality lead only'; end if;
  if new.status = 'decided' and not has_cap('record_management_decision') then raise exception 'not allowed'; end if;
  if new.status = 'acknowledged' and not has_cap('ack_management_record') then raise exception 'admin only'; end if;
  if new.contacted_admin is not null and (select role from staff where id = new.contacted_admin) <> 'admin' then raise exception 'contacted person must be an admin'; end if;
  -- 注：連絡が口頭等でアプリの外で行われた場合、記録は記録者の申告である。管理者が acknowledged を付けると、記録の裏付けになる（付けなくても、業務は止まらない）
  return new;
end $$;
-- [src: 設計案v5 L306]
create or replace function required_steps(p_draft uuid) returns text[] language sql immutable as $$ select array['quality'] $$;
-- [src: 設計案v5 L339]
create or replace function after_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; nxt draft_status; act uuid;
begin
  select current_status into cur from reply_drafts where id = new.draft_id;
  nxt := (case when new.decision = 'rejected' then 'rejected' else 'approved' end)::draft_status;
  act := record_system_action(new.client_id, 'after_approval', case when new.decision = 'rejected' then 'approval_rejected' else 'approval_decided' end,
                              'reply_drafts', new.draft_id, cur::text, nxt::text, 'approvals', new.id);
  perform set_config('app.actor', 'system', true);
  insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
    values (new.client_id, new.draft_id, cur, nxt, new.decided_by, new.reason, act);
  perform set_config('app.actor', '', true);
  return new;
end $$;
-- [src: 設計案v5 L362]
create or replace function check_post_diff_review() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not app_can_access(new.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2e
  if not has_cap('quality_review_handle') then raise exception 'quality lead only'; end if;
  if new.judged_by = (select initiated_by from post_attempts where id = new.attempt_id) then raise exception 'the poster cannot judge their own posting'; end if;
  return new;
end $$;
-- [src: 設計案v5 L399]
create or replace function legal_gate_missing(p_client uuid) returns table(item_code text, ai_service_id uuid)
language sql stable security definer set search_path = public as $$
  select i.code, null::uuid from legal_review_items i
   where i.scope = 'platform' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.client_id is null and r.ai_service_id is null
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date
            and not exists (select 1 from legal_reviews r2 where r2.item_code = r.item_code and r2.client_id is null and r2.ai_service_id is null and r2.created_at > r.created_at and r2.outcome = 'not_confirmed'))
  union all
  select i.code, null::uuid from legal_review_items i
   where i.scope = 'client' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.client_id = p_client
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date)
  union all
  select i.code, s.id from legal_review_items i cross join (select distinct m.service_id as id from ai_models m where m.status = 'approved') s
   where i.scope = 'ai_service' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.ai_service_id = s.id
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date)
$$;
-- [src: 設計案v5 L414]
create or replace function legal_gate_ok(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from legal_gate_missing(p_client))
$$;
-- 本番モードへの切替（顧客単位。二者承認）：条件のすべてを満たさないと拒否
-- [src: 設計案v5 L418]
create or replace function set_client_production_mode(p_client uuid, p_request uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not has_cap('admin_request') then raise exception 'admin only'; end if;
  if not exists (select 1 from admin_request_events e where e.request_id = p_request and e.status = 'approved') then raise exception 'two-person approval required'; end if;
  if not exists (select 1 from system_state_events where event = 'operational_declared') then raise exception 'system is not operational'; end if;
  if not legal_gate_ok(p_client) then raise exception 'legal review is not complete (see legal_gate_missing)'; end if;       -- 法務確認が必須条件
  if not lead_coverage_ok(p_client) then raise exception 'at least two quality leads must be assigned to this client'; end if;
  if not exists (select 1 from client_ai_consents c where c.client_id = p_client and c.valid_until >= current_date) then raise exception 'client consent missing'; end if;
  if not exists (select 1 from ai_models m join ai_service_reviews r on r.service_id = m.service_id and r.tier = 'production' and r.status = 'approved' and r.valid_until >= current_date
                  where m.status = 'approved') then raise exception 'no production-approved ai model'; end if;
  perform set_config('app.client_mode_change', 'on', true);
  update clients set data_mode = 'production' where id = p_client;
end $$;
-- [src: 設計案v5 L458]
create or replace function guard_case() returns trigger language plpgsql security definer set search_path = public as $$
declare st text; dc uuid;
begin
  select status, client_id into st, dc from dataset_versions where id = new.dataset_version_id;
  if st <> 'draft' then raise exception 'dataset is frozen'; end if;
  if new.client_id is null and new.store_id is not null then raise exception 'platform case cannot reference a store'; end if;
  if new.origin = 'real_anonymized' and (new.anonymization_review_id is null or new.source_client_id is null) then raise exception 'anonymization review required'; end if;
  -- 匿名化していない実データ由来のケースは、本番モードの顧客のデータセットにのみ入れられる
  if new.origin in ('real_approved','real_edited','real_failure') and (select data_mode from clients where id = new.client_id) is distinct from 'production'
  then raise exception 'non-anonymized real data is not allowed in test mode'; end if;
  return new;
end $$;
-- [src: 最終設計v5.1 L19]
create or replace function lead_coverage_level(p_client uuid) returns text language sql stable security definer set search_path = public as $$
  select case when assigned_leads < 2 then 'insufficient'      -- 配置不足
              when available_leads = 0 then 'restricted'       -- 全員不在：制限
              when available_leads = 1 then 'caution'          -- 1名のみ稼働：注意
              else 'ok' end
  from v_lead_coverage where client_id = p_client
$$;
-- [src: 最終設計v5.1 L26]
create or replace function lead_coverage_ok(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select assigned_leads >= 2 from v_lead_coverage where client_id = p_client
$$;
-- 警告と制限（本番モードの顧客に適用。テストモードの顧客は表示のみ）
--   ok            ：担当2名以上かつ稼働2名以上。通常
--   caution       ：稼働が1名（他は不在）。管理画面に警告。重大案件は、一次判断者と承認者が同一人物になれないため、もう1名の復帰まで承認待ちになる旨を表示
--   restricted    ：稼働が0名。警告（警報）＋新規の返信生成を停止（承認できる人がいない状態で滞留を増やさない）。口コミの登録・事実確認・投稿の記録・削除要請の対応は継続
--   insufficient  ：担当が2名未満（配置不足）。本番モードへの切替は不可。本番モードの顧客では、担当の解除・品質責任者の無効化・降格を、DBが拒否（下）
-- [src: 最終設計v5.1 L34]
create or replace function check_client_lead_floor() returns trigger language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  for c in
    select distinct cl.id from clients cl
    where cl.data_mode = 'production' and (
         (tg_table_name = 'staff_assignments' and cl.id = (coalesce(to_jsonb(old), to_jsonb(new))->>'client_id')::uuid)
      or (tg_table_name = 'staff' and exists (select 1 from staff_assignments a where a.staff_id = coalesce(new.id, old.id) and a.client_id = cl.id)))
  loop
    if (select assigned_leads from v_lead_coverage where client_id = c) < 2 then
      raise exception 'production client % must keep at least two quality leads assigned', c;
    end if;
  end loop;
  return null;
end $$;
-- [src: 最終設計v5.1 L59]
create or replace function generation_allowed(p_draft uuid, p_for_approval boolean default false) returns boolean   -- v5 の置き換え
language sql stable security definer set search_path = public as $$
  select
    not exists (select 1 from fact_check_requests r where r.draft_id = p_draft and coalesce(
        (select e.status from fact_check_events e where e.request_id = r.id order by e.created_at desc, e.id desc limit 1), 'open') in ('open','info_provided','unverifiable'))
    and not exists (select 1 from quality_review_cases x where x.draft_id = p_draft and coalesce(
        (select e.status from quality_review_events e where e.case_id = x.id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved')
    and (p_for_approval or exists (select 1 from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
        where c.review_revision_id = d.based_on_revision_id and c.method <> 'pending' and not c.uncertain))
    and (p_for_approval or coalesce((select case when cl.data_mode = 'production' then lead_coverage_level(cl.id) in ('ok','caution') else true end
        from clients cl join reply_drafts d on d.client_id = cl.id where d.id = p_draft), true))
$$;
-- [src: 最終設計v5.1 L160]
create or replace function on_case_withdrawn() returns trigger language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  select dataset_version_id into v from dataset_cases where id = new.case_id;
  insert into dataset_integrity_events(dataset_version_id, event, detail) values (v, 'degraded', 'case withdrawn: ' || new.reason);
  return new;
end $$;
-- [src: 最終設計v5.1 L209]
create or replace function business_minutes(p_from timestamptz, p_to timestamptz, p_client uuid) returns numeric
language sql stable as $$
  with cal as (select case when exists (select 1 from business_hours where client_id = p_client) then p_client else null::uuid end as cid)
  select coalesce(sum(greatest(0, extract(epoch from (least(p_to, d.close_at) - greatest(p_from, d.open_at))) / 60)), 0)
  from cal, lateral (
    select ((g.day + b.opens) at time zone 'Asia/Tokyo') as open_at, ((g.day + b.closes) at time zone 'Asia/Tokyo') as close_at
    from generate_series(date_trunc('day', p_from at time zone 'Asia/Tokyo'), date_trunc('day', p_to at time zone 'Asia/Tokyo'), interval '1 day') as g(day)
    join business_hours b on b.weekday = extract(dow from g.day)::smallint and b.client_id is not distinct from cal.cid
    where not exists (select 1 from business_holidays h where h.day = g.day::date and h.client_id is not distinct from
            (case when exists (select 1 from business_holidays where client_id = p_client) then p_client else null::uuid end))
  ) d
$$;
-- [src: 最終設計v5.1 L221]
create or replace function business_minutes(p_from timestamptz, p_to timestamptz) returns numeric
language sql stable as $$ select business_minutes(p_from, p_to, null::uuid) $$; -- 標準のカレンダー（既存のビューはこちらを使う）
-- [src: 最終設計v5.1 L242]
create or replace function check_availability() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and new.staff_id is distinct from auth.uid() and not has_cap('staff_manage') and not exists (select 1 from staff_assignments a where a.staff_id = new.staff_id and app_can_access(a.client_id)) then raise exception 'not allowed for this staff'; end if;   -- v6.2 G2h
  if new.set_by is distinct from auth.uid() and current_actor_kind() <> 'system' then raise exception 'set_by must be the caller'; end if;
  if new.staff_id = new.set_by then
    new.registered_by_proxy := false;                         -- 本人による登録
  else
    if not has_cap('staff_manage') then raise exception 'only the person or an admin (proxy) can register an absence'; end if;
    new.registered_by_proxy := true;                          -- 管理者による代理登録：登録者（set_by）と対象者（staff_id）を区別して保存
  end if;
  return new;
end $$;
-- [src: 最終設計v5.1 L258]
create or replace function is_available(p_staff uuid, p_at timestamptz default now()) returns boolean language sql stable security definer set search_path = public as $$
  select case when not (current_setting('role', true) is distinct from 'authenticated') and p_staff is distinct from auth.uid() and not has_cap('staff_manage')
                   and not exists (select 1 from staff_assignments a where a.staff_id = p_staff and app_can_access(a.client_id)) then null   -- 利用者は、本人・同じ顧客の同僚のみ
    else not exists (select 1 from staff_availability a
                      where a.staff_id = p_staff and p_at between a.from_at and a.to_at
                        and not exists (select 1 from staff_availability_ends e where e.availability_id = a.id and e.ended_at <= p_at)) end
$$; -- v5 の置き換え：早期の復帰を反映（品質責任者が復帰したら、通常運用に戻る）
-- [src: 最終設計v5.1 L265]
create or replace function coverage_blocks(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select c.data_mode = 'production' and lead_coverage_level(c.id) in ('restricted','insufficient') from clients c where c.id = p_client), false)
$$;
-- 停止する操作（本番モードの顧客で、稼働する品質責任者が0名、または配置不足のとき）：①新規の返信生成・自動修正（generation_allowed）②返信の承認（下）③投稿の開始（下）
-- 継続できる操作：口コミの登録、事実確認、投稿結果の記録（既に開始した投稿）、削除要請の対応、不在の登録・復帰
-- 復帰：不在の終了（staff_availability_ends）、または不在期間の経過で、稼働が1名以上に戻る → 状態は導出値のため、自動的に注意（caution）または正常へ
-- [src: 最終設計v5.1 L271]
create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid; d reply_drafts; rev review_revisions;
begin
  select * into d from reply_drafts where id = new.draft_id;
  if auth.uid() is not null and not app_can_access(d.client_id, d.store_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2a
  if new.decision = 'rejected' then
    if not has_cap('reject_reply') then raise exception 'not allowed'; end if;
    if coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
    return new;
  end if;
  if not has_cap('approve_reply_quality') then raise exception 'quality lead only (admins do not approve replies)'; end if;
  if coverage_blocks(d.client_id) then raise exception 'no available quality lead: approval is stopped until a lead returns'; end if;
  if not is_available(auth.uid()) then raise exception 'approver is registered as absent; end the absence first'; end if;
  select id into latest from reply_versions where draft_id = new.draft_id order by version_no desc limit 1;
  if latest is distinct from new.version_id then raise exception 'only the latest version can be approved'; end if;
  if not exists (select 1 from (select verdict, has_critical from inspections where version_id = new.version_id order by created_at desc limit 1) q
                 where q.verdict = 'pass' and not q.has_critical) then raise exception 'latest inspection must be pass'; end if;
  select r.* into rev from review_revisions r where r.id = current_revision_id(d.review_id);
  if rev.id is distinct from d.based_on_revision_id or rev.state <> 'active' then raise exception 'review changed; approval is stopped'; end if;
  if not generation_allowed(new.draft_id, true) then raise exception 'open fact-check or quality review'; end if;
  if exists (select 1 from reply_participants(new.draft_id) p where p.staff_id = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
  return new;
end $$;
-- 投稿の開始の前提（追加のトリガー。create_post_attempt を書き換えずに、条件を足す）
-- [src: 最終設計v5.1 L294]
create or replace function check_post_preconditions() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coverage_blocks(new.client_id) then raise exception 'no available quality lead: posting is stopped'; end if;
  -- 内容の相違が未判断、または「意味・方針が変わった」と判断されて再承認（post_correction の承認）が済んでいない間は、新しい投稿・更新を拒否
  if exists (
    select 1 from post_attempt_events e join post_attempts a on a.id = e.attempt_id
    where a.review_id = new.review_id and e.diff_class = 'content'
      and (not exists (select 1 from post_diff_reviews r where r.event_id = e.id)
           or exists (select 1 from post_diff_reviews r where r.event_id = e.id and r.outcome = 'meaning_or_policy_changed'
                       and not exists (select 1 from reply_drafts c where c.corrects_attempt_id = a.id and c.current_status in ('approved','posted')))))
  then raise exception 'unresolved posted-text difference on this review'; end if;
  return new;
end $$;
-- 返信の状態遷移（v2 の本文を置き換え：実行者の判別、承認の確認、投稿済みへの遷移の確認）
-- [src: 最終設計v5.1 L311]
create or replace function on_status_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; actor_kind text; ok boolean;
begin
  select current_status into cur from reply_drafts where id = new.draft_id for update;
  if cur is distinct from new.from_status then raise exception 'stale status'; end if;
  actor_kind := current_actor_kind();
  select actor_kind = any(allowed_actors) into ok from draft_transitions where from_status = new.from_status and to_status = new.to_status;
  if not coalesce(ok, false) then raise exception 'transition % -> % is not allowed for %', new.from_status, new.to_status, actor_kind; end if;
  if new.to_status in ('rejected','needs_recheck','closed_no_reply') and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.to_status = 'approved' and not all_steps_done(new.draft_id) then raise exception 'approval steps are not complete'; end if;
  if new.to_status = 'posted' and not exists (select 1 from post_attempt_state s join post_attempts a on a.id = s.attempt_id
                                               where a.draft_id = new.draft_id and s.state = 'succeeded') then raise exception 'no successful post'; end if;
  update reply_drafts set current_status = new.to_status where id = new.draft_id;     -- 深さ2のため guard_draft が許可
  return new;
end $$;
-- 管理者の二者承認の記録（v3 の本文を置き換え：能力で判定）
-- [src: 最終設計v5.1 L327]
create or replace function check_admin_request_event() returns trigger language plpgsql security definer set search_path = public as $$
declare req admin_requests;
begin
  select * into req from admin_requests where id = new.request_id;
  if not has_cap('admin_request') then raise exception 'admin only'; end if;
  if new.status = 'approved' and new.actor = req.requested_by then raise exception 'self-approval is not allowed'; end if;
  if new.status = 'executed' and not exists (select 1 from admin_request_events e where e.request_id = new.request_id and e.status = 'approved') then raise exception 'not approved'; end if;
  return new;
end $$;
-- 事案の起票（v3〜v4 では呼び出しのみで本体が未定義だった）：同種・同対象の未終了の事案は、新しく作らず既存を返す
-- [src: 最終設計v5.1 L337]
create or replace function open_incident(p_client uuid, p_kind incident_kind, p_severity text, p_title text, p_ref_type text, p_ref uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; act uuid;
begin
  select i.id into v from incidents i join incident_links l on l.incident_id = i.id
   where i.client_id = p_client and i.kind = p_kind and l.ref_type = p_ref_type and l.ref_id = p_ref
     and coalesce((select e.status from incident_events e where e.incident_id = i.id order by e.created_at desc, e.id desc limit 1), 'reported') <> 'closed' limit 1;
  if v is not null then return v; end if;
  insert into incidents(client_id, kind, severity, title, detected_via) values (p_client, p_kind, p_severity, left(p_title, 200), 'audit') returning id into v;
  insert into incident_links(incident_id, ref_type, ref_id, role) values (v, p_ref_type, p_ref, 'affected');
  if auth.uid() is not null and current_setting('app.actor', true) is distinct from 'system' then
    insert into incident_events(incident_id, status, note, actor, actor_kind) values (v, 'reported', 'auto-opened: ' || p_kind::text, auth.uid(), 'human');   -- 人の操作による起票
  else
    -- システムによる起票：実行者は記録せず（主管理者を実行者にしない：不具合I）、システム処理として記録する
    act := record_system_action(p_client, 'open_incident', 'incident_opened', 'incidents', v, null, 'reported', p_ref_type, p_ref);
    insert into incident_events(incident_id, status, note, actor, actor_kind, system_action_id) values (v, 'reported', 'auto-opened: ' || p_kind::text, null, 'system', act);
  end if;
  insert into notification_outbox(kind, target_role, ref_type, ref_id, client_id, scope) values ('incident_opened', 'quality_lead', 'incident', v, p_client, 'client'), ('incident_opened', 'admin', 'incident', v, p_client, 'client');   -- v6.3 H2
  return v;
end $$;
-- [src: 最終設計v5.2 L27]
create or replace function current_judgment(p_draft uuid) returns judgment_class language sql stable security definer set search_path = public as $$
  select judgment from generation_judgments where draft_id = p_draft order by created_at desc, id desc limit 1
$$;
-- [src: 最終設計v5.2 L30]
create or replace function check_judgment() returns trigger language plpgsql security definer set search_path = public as $$
declare cur judgment_class;
begin
  if auth.uid() is not null and not app_can_access(new.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2f
  cur := current_judgment(new.draft_id);
  if new.source = 'staff' then
    -- スタッフは、「通常返信」から「品質責任者確認」への変更のみ（逆・基礎情報不足への変更はできない）
    if not has_cap('raise_quality_review') then raise exception 'not allowed'; end if;
    if new.judgment <> 'quality_review' then raise exception 'staff can only switch to quality_review'; end if;
    if not ('staff_manual' = any(new.reason_codes)) then raise exception 'reason code staff_manual required'; end if;
  elsif new.source = 'quality_lead' then
    -- 品質責任者の許可（返信作成の許可）：「通常返信」のみ。未解決の事実確認があれば許可できない
    if not has_cap('quality_review_resolve') then raise exception 'quality lead only'; end if;
    if new.judgment <> 'normal_reply' then raise exception 'quality lead releases to normal_reply only'; end if;
    if not generation_allowed(new.draft_id, true) then raise exception 'open fact-check or quality review remains'; end if;
  elsif new.source in ('rule','model') then
    -- 規則・モデルの判定は、サーバーのジョブのみ
    if current_actor_kind() <> 'system' and auth.uid() is not null then raise exception 'system only'; end if;
    -- 品質責任者確認の間は、モデル・規則が「通常返信」へ上書きできない（許可は品質責任者のみ）
    if cur = 'quality_review' and new.judgment = 'normal_reply' then raise exception 'only a quality lead can release a quality_review case'; end if;
  end if;
  return new;
end $$;
-- 判定が「品質責任者確認」になったら、品質責任者確認のケースを起票し、返信の状態を移す（システムの処理）
-- [src: 最終設計v5.2 L55]
create or replace function after_judgment() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; cid uuid; act uuid;
begin
  if new.judgment = 'quality_review' then
    select current_status into cur from reply_drafts where id = new.draft_id;
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
      values (new.client_id, new.draft_id,
              case when 'staff_manual' = any(new.reason_codes) then 'staff_raised' else 'fact_check_needed' end,
              case new.source when 'staff' then 'staff' when 'model' then 'ai' else 'rule' end)
      returning id into cid;
    perform record_system_action(new.client_id, 'after_judgment', 'quality_review_case_opened', 'quality_review_cases', cid, null, 'open', 'generation_judgments', new.id);
    if cur in ('drafted','inspecting','needs_fix','awaiting_approval','approved') then
      act := record_system_action(new.client_id, 'after_judgment', 'judgment_quality_review', 'reply_drafts', new.draft_id, cur::text, 'quality_review', 'generation_judgments', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (new.client_id, new.draft_id, cur, 'quality_review', new.set_by, 'judgment: quality_review', act);
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;
-- v4 の block_generation の置き換え（事実確認・品質責任者確認・分類の確認に、判定区分の確認を追加）
-- [src: 最終設計v5.2 L77]
create or replace function block_generation() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind in ('generated','auto_fixed') then
    if not generation_allowed(new.draft_id) then
      raise exception 'generation is stopped: fact check / quality review / classification / lead coverage';
    end if;
    -- 判定結果と公開用返信文の分離：直近の判定が「通常返信」でなければ、返信文の行を作れない
    if current_judgment(new.draft_id) is distinct from 'normal_reply' then
      raise exception 'no public reply text unless the latest judgment is normal_reply (judgment=%)', coalesce(current_judgment(new.draft_id)::text, 'none');
    end if;
  end if;
  return new;
end $$;
-- [src: 最終設計v5.2 L100]
create or replace function base_info_missing(p_store uuid) returns text[] language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when coalesce(btrim(s.name), '') = '' then 'missing_store_name' end,
    case when coalesce(btrim(s.intro_text), '') = '' then 'missing_intro' end,
    case when s.region_keywords is null then 'missing_region_keywords_field' end,
    case when s.meo_keywords is null then 'missing_meo_keywords_field' end], null)
  from stores s where s.id = p_store
$$;
-- 結果が空配列＝基礎情報は揃っている。空でなければ、判定区分＝基礎情報不足とし、このコードを、スタッフに提示する（モデルを呼ばない）
-- 事実確認（品質責任者確認）とは、別の判定区分
-- review_revisions.star（1〜5）は、変換後の数値。入力の表記は、機械が正規化して変換し、記録を残す
-- 受理：★1〜★5／star表記の1〜5／数字の1〜5／前後の空白／大文字・小文字の違い
-- 入力エラー：評価なし／★とstarの混在／6個以上の星／0・6などの範囲外／意味を一意に判定できない入力
-- 安全に正規化できる入力は、エラーにしない
-- [src: 最終設計v5.2 L116]
create or replace function normalize_rating_token(p_token text) returns text language sql immutable as $$
  select lower(normalize(regexp_replace(coalesce(p_token, ''), '^[\s　]+|[\s　]+$', '', 'g'), NFKC))   -- 前後の空白（全角を含む）を除き、全角を半角へ、大文字を小文字へ（仕様案：N-10）
$$;
-- [src: 最終設計v5.2 L119]
create or replace function parse_rating(p_token text) returns smallint language sql immutable as $$
  with t as (select normalize_rating_token(p_token) as v)
  select case
    when v ~ '^[1-5]$' then v::smallint
    when v ~ '^(star){1,5}$' then (char_length(v) / 4)::smallint
    when v ~ '^★{1,5}$' then char_length(v)::smallint
    else null end from t
$$;
-- [src: 最終設計v5.2 L127]
create or replace function rating_error_kind(p_token text) returns text language sql immutable as $$
  with t as (select normalize_rating_token(p_token) as v)
  select case
    when parse_rating(p_token) is not null then null
    when v = '' then 'empty'
    when v ~ 'star' and v ~ '★' then 'mixed_marks'
    when v ~ '^(star)+$' or v ~ '^★+$' or v ~ '^[0-9]+$' then 'out_of_range'      -- 6個以上の星、0・6・10などの数字
    else 'ambiguous' end from t                                                  -- 意味を一意に判定できない入力（★3、3つ星、star3、星の間の空白 等）
$$;
-- 変換の結果が 'ok' でなければ、口コミの版（review_revisions）を作らず、生成しない（スタッフにエラーの種別と受け付ける形式を提示）
-- [src: 最終設計v5.2 L150]
create or replace function review_length_class(p_len int) returns text language sql immutable as $$
  select case when p_len < 10 then 'short' when p_len <= 250 then 'normal' else 'long' end   -- 10文字未満＝短文／10〜250＝通常／251以上＝長文（501文字以上も長文）
$$;
-- この区分は、返信文の長さの調整にのみ使う。文字数を理由とした入力の拒否、品質責任者確認への自動移行は行わない（制約・トリガーにも設けない）。
-- 返信文は、すべて500文字以内（返信文の検査）
-- [src: 最終設計v5.2 L157]
create or replace function check_judgment_for_publish() returns trigger language plpgsql security definer set search_path = public as $$
declare d uuid;
begin
  d := new.draft_id;
  if current_judgment(d) is distinct from 'normal_reply' then
    raise exception 'approval/posting requires the latest judgment to be normal_reply (judgment=%)', coalesce(current_judgment(d)::text, 'none');
  end if;
  return new;
end $$;
-- 書き込みは、RPC（record_judgment／switch_to_quality_review／release_quality_review／record_generation）のみ（未定義：整理資料の4章に追加）
-- v5.2 追補（2026-12-11 最終回答：アプリ独自の安全機能の分離、文字数の計測、地域キーワードの内部記録、個別性の3段階評価）
-- 注意：以下の基準のうち、文字数・個別性は「今回の移行における追加仕様」。現行Geminiスキルとの一致は未確認
-- [src: 最終設計v5.2 L191]
create or replace function exists_sensitive_code(p_codes text[]) returns boolean language sql immutable as $$
  select exists (select 1 from unnest(p_codes) c where c ~ '^sensitive:(factual_dispute|money_contract|safety_accident_hygiene|legal|privacy|discrimination_harassment|crime_fraud_allegation)$')
$$;
-- [src: 最終設計v5.2 L208]
create or replace function reply_codepoint_count(p_text text) returns int language sql immutable as $$
  select char_length(regexp_replace(normalize(coalesce(p_text, ''), NFC), '[\s　\u200B\uFEFF\u2060]', '', 'g'))
$$;
-- [src: 最終設計v5.2 L211]
create or replace function check_reply_length() returns trigger language plpgsql security definer set search_path = public as $$
declare t text; n int;
begin
  if new.kind in ('generated','auto_fixed','manual') then
    select body into t from content_blobs where id = new.body_content_id;
    n := reply_codepoint_count(t);
    -- 絵文字・ZWJ等を含まない返信（E-01を満たす返信）では、拡張書記素クラスタ数＝コードポイント数（結合文字を除く）。コードポイント数が500を超えれば、拒否
    if n > 500 then raise exception 'reply exceeds 500 characters (codepoints without whitespace: %)', n; end if;
    if new.char_count is null or new.count_method_version is null then raise exception 'char_count and count_method_version are required'; end if;
    if new.char_count > n then raise exception 'char_count exceeds codepoint count'; end if;     -- クラスタ数は、コードポイント数以下
  end if;
  return new;
end $$;
-- [src: 最終設計v5.2 L337]
create or replace function check_label_confirmation() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not (has_cap('dataset_nominate') and has_cap('quality_review_handle')) then raise exception 'quality lead only (AI cannot confirm)'; end if;
  if new.reviewer is distinct from auth.uid() then raise exception 'reviewer must be the caller'; end if;
  return new;
end $$;
-- 全件確認の関門：データセット版の凍結（確定）には、全ケースの最新のラベルが provisional でないこと（rejected は評価から除外して別集計）
-- [src: 最終設計v5.2 L358]
create or replace function labels_all_confirmed(p_dataset_version uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from dataset_cases c
    where c.dataset_version_id = p_dataset_version
      and coalesce((select v.confirmation_kind from v_label_confirmation_status v where v.case_id = c.id order by v.label_version desc limit 1), 'provisional') = 'provisional')
$$;
-- 候補の検査：500文字以内（返信版と同じ計測）、3案がそろっていること（コミット時に確認）
-- [src: 最終設計v5.3 L50]
create or replace function check_candidate() returns trigger language plpgsql security definer set search_path = public as $$
declare t text; n int; j generation_judgments; d reply_drafts; rev review_revisions;
begin
  if tg_table_name = 'reply_candidates' then
    select body into t from content_blobs where id = new.body_content_id;
    n := reply_codepoint_count(t);
    if n > 500 then raise exception 'candidate exceeds 500 characters (codepoints without whitespace: %)', n; end if;
    if new.char_count > n then raise exception 'char_count exceeds codepoint count'; end if;
    return new;
  end if;
  -- reply_candidate_sets（生成の前提の確認：判定が通常返信、生成の停止中でない、口コミの本文の状態が生成可能）
  select * into j from generation_judgments where id = new.judgment_id;
  if j.draft_id is distinct from new.draft_id or j.judgment is distinct from 'normal_reply' then raise exception 'candidates require a normal_reply judgment of the same draft'; end if;
  if current_judgment(new.draft_id) is distinct from 'normal_reply' then raise exception 'latest judgment is not normal_reply'; end if;
  if not generation_allowed(new.draft_id) then raise exception 'generation is stopped: fact check / escalation / classification pending'; end if;
  select * into d from reply_drafts where id = new.draft_id;
  if new.based_on_revision_id is distinct from d.based_on_revision_id then raise exception 'candidates must be based on the draft revision'; end if;
  select * into rev from review_revisions where id = new.based_on_revision_id;
  if not (select generation_allowed from body_state_conditions(rev.body_state)) then
    raise exception 'review body is not fetched (body_state=%); confirm the review first', rev.body_state; end if;
  if rev.star is null then raise exception 'rating is required'; end if;
  return new;
end $$;
-- [src: 最終設計v5.3 L75]
create or replace function check_candidate_set_complete() returns trigger language plpgsql as $$
declare k int; sid uuid;
begin
  if tg_table_name = 'reply_candidate_sets' then sid := new.id; else sid := new.set_id; end if;   -- NEWの列がテーブルで異なるため、文を分けて参照する
  select count(*) into k from reply_candidates where set_id = sid;
  if k <> 3 then raise exception 'a candidate set must contain exactly 3 candidates (found %)', k; end if;
  return null;
end $$;
-- 承認が有効か：承認であり、その版が最新で、失効の記録がない
-- [src: 最終設計v5.3 L181]
create or replace function latest_version_id(p_draft uuid) returns uuid language sql stable security definer set search_path = public as $$
  select id from reply_versions where draft_id = p_draft order by version_no desc limit 1
$$;
-- 投稿の開始時：承認が有効（最新版・失効なし）であること（B の制約に加えて、時間的な条件を確認）
-- [src: 最終設計v5.3 L212]
create or replace function check_post_approval_valid() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not approval_is_valid(new.approval_id) then raise exception 'approval is no longer valid (a newer version exists): re-approval is required'; end if;
  if new.version_id is distinct from latest_version_id(new.draft_id) then raise exception 'only the latest approved version can be posted'; end if;
  return new;
end $$;
-- 本文なし＝「コメントがないこと」を確認した（評価のみの口コミ）。本文未取得＝本文があるかどうか分からない（取得できていない）。混同しない。
-- 状態ごとの扱い（単一の定義元）
-- [src: 最終設計v5.3 L231]
create or replace function body_state_conditions(p_state text)
returns table(generation_allowed boolean, length_band_applies boolean, personalization_applies boolean, direction_by_body_applies boolean, review_length_class text)
language sql immutable as $$
  select v.generation_allowed, v.length_band_applies, v.personalization_applies, v.direction_by_body_applies, v.review_length_class from (values
    ('present',     true,  true,  true,  true,  null::text),                 -- 区分は review_length_class(文字数)（short/normal/long）
    ('none',        true,  false, false, false, 'no_body'),                  -- 評価のみ：ver21の規定で生成。比率の帯・個別性・本文による方向性は対象外（観測のみ）
    ('not_fetched', false, false, false, false, 'unknown')                   -- 生成しない。取得または確認（本文なしの確認）が先
  ) v(state, generation_allowed, length_band_applies, personalization_applies, direction_by_body_applies, review_length_class)
  where v.state = p_state
$$;
-- 本文の状態を含む区分（既存の review_length_class は変更しない）
-- [src: 最終設計v5.3 L242]
create or replace function review_body_class(p_state text, p_len int) returns text language sql immutable as $$
  select case p_state when 'present' then review_length_class(p_len) when 'none' then 'no_body' when 'not_fetched' then 'unknown' end
$$;
-- [src: 最終設計v5.4 L32]
create or replace function record_system_action(p_client uuid, p_job text, p_reason text, p_target_table text, p_target_id uuid,
    p_before text, p_after text, p_cause_table text default null, p_cause_id uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare id uuid; k text;
begin
  k := case when auth.uid() is not null then 'human_caused_system'
            when current_setting('app.system_job', true) = 'scheduled' then 'scheduled_job' else 'system_trigger' end;
  insert into system_action_log(client_id, actor_kind, job_name, reason_code, caused_by_actor, caused_by_table, caused_by_id, target_table, target_id, state_before, state_after)
    values (p_client, k, p_job, p_reason, auth.uid(), p_cause_table, p_cause_id, p_target_table, p_target_id, p_before, p_after) returning system_action_log.id into id;
  return id;
end $$;
-- [src: 最終設計v5.4 L92]
create or replace function version_is_released(p_version uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from reply_candidate_selection_events e where e.version_id = p_version and e.event = 'released')
$$;
-- 候補由来の版は、必ず「選択」の事象を伴う（コミット時に確認）
-- [src: 最終設計v5.4 L123]
create or replace function check_version_has_selection() returns trigger language plpgsql as $$
begin
  if new.source_candidate_id is not null and not exists (
       select 1 from reply_candidate_selection_events s where s.version_id = new.id and s.event = 'selected' and s.candidate_id = new.source_candidate_id) then
    raise exception 'a version derived from a candidate requires a selection event';
  end if;
  return null;
end $$;
-- 解除された版の上に、修正（手動・自動修正）を重ねない：解除したら、候補を選び直すまで、その返信の版を追加できない
-- [src: 最終設計v5.4 L134]
create or replace function check_not_on_released() returns trigger language plpgsql security definer set search_path = public as $$
declare lv uuid;
begin
  if new.kind in ('manual','auto_fixed') then
    lv := latest_version_id(new.draft_id);
    if lv is not null and version_is_released(lv) then raise exception 'the latest version was released: select a candidate again before editing'; end if;
  end if;
  return new;
end $$;
-- 解除された版は、承認も投稿もできない（v5.3 の approval_is_valid を置き換え）
-- [src: 最終設計v5.4 L145]
create or replace function approval_is_valid(p_approval uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from approvals a where a.id = p_approval and a.decision = 'approved'
                   and a.version_id = latest_version_id(a.draft_id)
                   and not version_is_released(a.version_id)
                   and not exists (select 1 from approval_invalidations i where i.approval_id = a.id))
$$;
-- [src: 最終設計v5.4 L151]
create or replace function check_approval_version_active() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.decision = 'approved' and version_is_released(new.version_id) then raise exception 'a released version cannot be approved'; end if;
  return new;
end $$;
-- [src: 最終設計v5.4 L160]
create or replace function after_selection_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; act uuid;
begin
  if new.event = 'released' then
    select current_status into cur from reply_drafts where id = new.draft_id;
    insert into approval_invalidations(client_id, draft_id, approval_id, approved_version_id, superseded_by_version_id, reason_code)
      select a.client_id, a.draft_id, a.id, a.version_id, new.version_id, 'selection_released'
      from approvals a where a.version_id = new.version_id and a.decision = 'approved'
        and not exists (select 1 from approval_invalidations i where i.approval_id = a.id);
    if cur = 'approved' then
      act := record_system_action(new.client_id, 'after_selection_event', 'selection_released', 'reply_drafts', new.draft_id, cur::text, 'needs_recheck', 'reply_candidate_selection_events', new.id);
      perform set_config('app.actor', 'system', true);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (new.client_id, new.draft_id, cur, 'needs_recheck', null, 'selection_released', act);
      perform set_config('app.actor', '', true);
    end if;
  end if;
  return new;
end $$;
-- v5.3 の on_version_added を、システム処理の記録つきに置き換え
-- [src: 最終設計v5.4 L181]
create or replace function on_version_added() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; act uuid;
begin
  insert into approval_invalidations(client_id, draft_id, approval_id, approved_version_id, superseded_by_version_id, reason_code)
    select a.client_id, a.draft_id, a.id, a.version_id, new.id, 'new_version_after_approval'
    from approvals a where a.draft_id = new.draft_id and a.decision = 'approved' and a.version_id <> new.id
      and not exists (select 1 from approval_invalidations i where i.approval_id = a.id);
  select current_status into cur from reply_drafts where id = new.draft_id;
  if cur = 'approved' then
    act := record_system_action(new.client_id, 'on_version_added', 'new_version_after_approval', 'reply_drafts', new.draft_id, cur::text, 'needs_recheck', 'reply_versions', new.id);
    perform set_config('app.actor', 'system', true);
    insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
      values (new.client_id, new.draft_id, cur, 'needs_recheck', null, 'new_version_after_approval', act);
    perform set_config('app.actor', '', true);
  end if;
  return new;
end $$;
-- 選択者・解除者は、返信の関与者（自己承認の禁止の対象）。v5.3 の置き換え（戻り値の型は同じ）
-- [src: 最終設計v5.4 L199]
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s
  where (current_setting('role', true) is distinct from 'authenticated' or exists (select 1 from reply_drafts d where d.id = p_draft and app_can_access(d.client_id, d.store_id)))   -- 利用者は、自分の顧客の返信のみ
    and s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind in ('manual','posted_actual')
    union select actor from reply_candidate_selection_events where draft_id = p_draft and actor is not null
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting'
    union select e.actor from quality_review_events e join quality_review_cases c on c.id = e.case_id where c.draft_id = p_draft and e.status in ('in_review','resolved')
    union select e.actor from fact_check_events e join fact_check_requests r on r.id = e.request_id where r.draft_id = p_draft and e.status in ('cleared','unverifiable'))
$$;
-- 本文なしの版は、確認の記録がなければコミットできない（本文なしと本文未取得を、確認なしに「なし」にできない）
-- [src: 最終設計v5.4 L269]
create or replace function check_none_has_confirmation() returns trigger language plpgsql as $$
begin
  if new.body_state = 'none' and not exists (select 1 from review_body_confirmations c where c.review_revision_id = new.id) then
    raise exception 'body_state none requires a confirmation record (use not_fetched if the body has not been confirmed)';
  end if;
  return null;
end $$;
-- 検出（定期的な点検・回帰テストで実行）：保管庫を参照する列（*_content_id）が、登録表に無い場合の一覧を返す。空であれば合格
-- [src: 最終設計v5.5 L81]
create or replace function vault_registry_gaps() returns table(table_name text, column_name text)
language sql stable security definer set search_path = public as $$
  select c.table_name::text, c.column_name::text from information_schema.columns c
  where c.table_schema = 'public' and c.column_name like '%\_content\_id' escape '\' and c.table_name <> 'vault_registry' and c.table_name in (select table_name from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE')
    and not exists (select 1 from vault_registry r where r.table_name = c.table_name and r.column_name = c.column_name)
$$;
-- [src: 最終設計v5.5 L89]
create or replace function is_reason_code(t text) returns boolean language sql immutable as $$
  select t ~ '^[a-z][a-z0-9_ :.()-]{0,127}$'      -- 小文字の英数字と一部の記号のみ（日本語・長文は不可）。例：inspection undetermined / case withdrawn: wrong_scope
$$;
-- 既存の関数のうち、上の旧列を直接参照するもの（check_quality_review_event、check_escalation_event、check_incident_close、各RPC 等）は、統合時に、
-- 保管庫の参照の有無で判定するよう書き換える（移行仕様 25章 4節の書き換え一覧）
-- [src: 最終設計v5.5 L158]
create or replace function jsonb_refs_only(j jsonb) returns boolean language sql immutable as $$
  select not exists (select 1 from jsonb_path_query(j, 'strict $.**') v
    where jsonb_typeof(v) = 'string' and (v #>> '{}') !~ '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[a-z][a-z0-9_.:-]{0,63}|v[0-9][0-9a-z.-]{0,31})$')
$$; -- 文字列の値は、UUID・コード・版の記号のみ。店舗の確定情報は、店舗の情報の版のID（store_facts）で参照し、文章をコピーしない
-- [src: 最終設計v5.5 L167]
create or replace function collect_blob_ids(p_request uuid, p_kind content_kind) returns uuid[]
language sql stable security definer set search_path = public as $$
  with rv as (select t.review_id as id from erasure_targets t where t.request_id = p_request),
  rr as (select r.id from review_revisions r join rv on rv.id = r.review_id),
  dr as (select d.id from reply_drafts d join rv on rv.id = d.review_id),
  vs as (select v.id from reply_versions v join dr on dr.id = v.draft_id),
  qc as (select c.id from quality_review_cases c join dr on dr.id = c.draft_id),
  fr as (select f.id from fact_check_requests f join dr on dr.id = f.draft_id),
  mc as (select m.id from management_contacts m join qc on qc.id = m.case_id),
  ids as (
    select body_content_id as id from review_revisions where id in (select id from rr)
    union select body_content_id from reply_versions where id in (select id from vs)
    union select c.body_content_id from reply_candidates c join reply_candidate_sets s on s.id = c.set_id where s.draft_id in (select id from dr)
    union select note_content_id from reply_candidate_selection_events where draft_id in (select id from dr)
    union select reason_content_id from approvals where draft_id in (select id from dr)
    union select diff_content_id from edit_records where draft_id in (select id from dr)
    union select reason_content_id from edit_records where draft_id in (select id from dr)
    union select f.quote_content_id from inspection_findings f join inspections i on i.id = f.inspection_id where i.version_id in (select id from vs)
    union select f.reason_content_id from inspection_findings f join inspections i on i.id = f.inspection_id where i.version_id in (select id from vs)
    union select f.fix_hint_content_id from inspection_findings f join inspections i on i.id = f.inspection_id where i.version_id in (select id from vs)
    union select e.actual_content_id from post_attempt_events e join post_attempts p on p.id = e.attempt_id where p.review_id in (select id from rv)
    union select e.note_content_id from post_attempt_events e join post_attempts p on p.id = e.attempt_id where p.review_id in (select id from rv)
    union select d.rationale_content_id from post_diff_reviews d join post_attempts p on p.id = d.attempt_id where p.review_id in (select id from rv)
    union select claims_content_id from fact_check_requests where id in (select id from fr)
    union select e.facts_content_id from fact_check_events e where e.request_id in (select id from fr)
    union select e.note_content_id from fact_check_events e where e.request_id in (select id from fr)
    union select e.policy_content_id from quality_review_events e where e.case_id in (select id from qc)
    union select e.note_content_id from quality_review_events e where e.case_id in (select id from qc)
    union select summary_content_id from management_contacts where id in (select id from mc)
    union select e.decision_content_id from management_contact_events e where e.contact_id in (select id from mc)
    union select e.policy_content_id from management_contact_events e where e.contact_id in (select id from mc)
    union select e.note_content_id from management_contact_events e where e.contact_id in (select id from mc)
    union select h.note_content_id from handover_item_notes h where (h.ref_type = 'approval' and h.ref_id in (select id from dr))
        or (h.ref_type = 'quality_review' and h.ref_id in (select id from qc)) or (h.ref_type = 'fact_check' and h.ref_id in (select id from fr))
        or (h.ref_type = 'management_contact' and h.ref_id in (select id from mc))
    union select reason_content_id from generation_judgments where draft_id in (select id from dr)
    union select reason_content_id from keyword_usage_records where draft_id in (select id from dr)
    union select j.reason_content_id from review_direction_judgments j where j.review_revision_id in (select id from rr)
    union select p.note_content_id from personalization_evaluations p where p.reply_version_id in (select id from vs)
    union select c.reason_content_id from case_classifications c where c.review_id in (select id from rv)
    union select r.redacted_content_id from redaction_reports r where r.review_revision_id in (select id from rr)
    union select dc.review_content_id from dataset_cases dc where dc.source_draft_id in (select id from dr)
    union select dc.reply_content_id from dataset_cases dc where dc.source_draft_id in (select id from dr)
    union select ev.summary_content_id from candidate_evidence ev
      where (ev.source_type = 'edit_record' and ev.source_id in (select e.id from edit_records e where e.draft_id in (select id from dr)))
         or (ev.source_type = 'inspection_finding' and ev.source_id in (select f.id from inspection_findings f join inspections i on i.id = f.inspection_id where i.version_id in (select id from vs)))
         or (ev.source_type = 'dataset_case' and ev.source_id in (select dc.id from dataset_cases dc where dc.source_draft_id in (select id from dr)))
    union select c.evidence_content_id from review_body_confirmations c where c.review_revision_id in (select id from rr))
  select coalesce(array_agg(b.id), '{}') from content_blobs b where b.id in (select id from ids where id is not null) and b.kind = p_kind and b.status = 'active'
$$;
-- v5.4 の v_system_events_without_action は、この view に統合する（統合時に削除）。件数が0でない場合は、事案（system_action_gap）を起票する（verify_system_action_coverage。定期ジョブ）
-- [src: 最終設計v5.5 L240]
create or replace function execute_erasure(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r erasure_requests; n jsonb; att backup_attestations; due date; bstatus text; rc erasure_journal_receipts; client uuid;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;
  if not has_cap('erasure_execute') then raise exception 'admin only'; end if;
  select * into r from erasure_requests where id = p_request;
  if not exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status = 'approved' and e.actor <> auth.uid())
  then raise exception 'needs approval by another admin'; end if;
  if exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status in ('executed','rejected')) then raise exception 'closed'; end if;
  -- v6.3 H3：運用開始の宣言後は、DB外の記録簿に「意図（intent）」が永続化されたことの受領が、なければ、削除を確定しない
  if exists (select 1 from system_state_events where event = 'operational_declared') then
    select * into rc from erasure_journal_receipts where request_id = p_request and phase = 'intent';
    if rc.id is null then raise exception 'journal intent receipt required: erasure is not executed before the journal entry is persisted'; end if;
    if exists (select 1 from erasure_journal_receipts where request_id = p_request and phase = 'aborted') then raise exception 'erasure intent was aborted'; end if;
    if rc.targets_digest is distinct from erasure_targets_digest(p_request) then raise exception 'journal receipt does not match the current targets (digest mismatch)'; end if;
  end if;
  n := erasure_apply(p_request);
  -- v6.3 H3：バックアップの期限は、バックアップ確認記録（実際の設定）から計算する。無ければ「未確認」（削除そのものは実行する）
  select * into att from backup_attestations where valid_until >= current_date order by verified_at desc, valid_until desc limit 1;
  if att.id is not null then due := current_date + att.retention_days; bstatus := 'confirmed'; else due := null; bstatus := 'unconfirmed'; end if;
  insert into erasure_ledger(request_id, executed_by, counts_by_kind, mode, backup_purge_due_at, backup_status, backup_attestation_id)
    values (p_request, auth.uid(), n, r.mode, due, bstatus, att.id);
  insert into erasure_request_events(request_id, status, note) values (p_request, 'executed', 'executed');
  insert into erasure_external_tasks(request_id, kind, due_on, note) values
    (p_request, 'backup_expiry', due, case when bstatus = 'confirmed' then 'confirmed' else 'unconfirmed' end),
    (p_request, 'llm_provider_deletion_request', current_date + 14, null),
    (p_request, 'google_reply_removal', current_date + 14, null);
  if bstatus = 'unconfirmed' then
    insert into notification_outbox(kind, target_role, ref_type, ref_id, scope) values ('backup_attestation_due', 'admin', 'erasure_request', p_request, 'global');
  end if;
  perform record_system_action(r.client_id, 'execute_erasure', case when bstatus = 'confirmed' then 'erasure_executed' else 'erasure_executed_backup_unconfirmed' end,
                               'erasure_requests', p_request, 'approved', 'executed', 'erasure_requests', p_request);
end $$;
-- check_selection_event（v5.4）の置き換え：権限を select_reply_candidate にする。承認済みの選択の解除は、さらに reject_reply（品質責任者）。
-- [src: 統合版v6-方針反映 L14]
create or replace function check_selection_event() returns trigger language plpgsql security definer set search_path = public as $$
declare prev reply_candidate_selection_events; c reply_candidates; v reply_versions; s reply_candidate_sets; dr reply_drafts;
begin
  select * into dr from reply_drafts where id = new.draft_id;
  select * into s from reply_candidate_sets where id = new.set_id;
  select * into v from reply_versions where id = new.version_id;
  if s.draft_id <> new.draft_id or v.draft_id <> new.draft_id then raise exception 'selection refers to inconsistent records'; end if;
  select * into prev from reply_candidate_selection_events where set_id = new.set_id order by seq desc limit 1;
  if new.seq is distinct from coalesce(prev.seq, 0) + 1 then raise exception 'seq must be the next number'; end if;
  if new.actor_kind = 'human' then
    if not app_can_access(dr.client_id, dr.store_id) or not has_cap('select_reply_candidate') then raise exception 'not allowed'; end if;
    if new.actor is distinct from auth.uid() then raise exception 'actor must be the caller'; end if;
  end if;
  if new.event = 'selected' then
    select * into c from reply_candidates where id = new.candidate_id;
    if prev.id is not null and prev.event <> 'released' then raise exception 'release the current selection before selecting again'; end if;
    if c.set_id <> new.set_id or v.source_candidate_id is distinct from new.candidate_id or v.kind <> 'generated' or v.body_digest is distinct from c.body_digest then
      raise exception 'the version must be the selected candidate text (digest mismatch)'; end if;
    if current_judgment(new.draft_id) is distinct from 'normal_reply' then raise exception 'selection requires a normal_reply judgment'; end if;
  else
    if prev.id is null or prev.event <> 'selected' or prev.version_id <> new.version_id then raise exception 'only the current selection can be released'; end if;
    if exists (select 1 from post_attempts p where p.version_id = new.version_id) then raise exception 'a posted version cannot be released (correct it as a new version)'; end if;
    if dr.current_status = 'approved' and new.actor_kind = 'human' and not has_cap('reject_reply') then raise exception 'releasing an approved selection requires reject_reply'; end if;
  end if;
  return new;
end $$;
-- [src: 統合版v6-方針反映 L44]
create or replace function check_anonymized_text() returns trigger language plpgsql security definer set search_path = public as $$
declare b content_blobs; r anonymization_reviews;
begin
  select * into b from content_blobs where id = new.content_id;
  select * into r from anonymization_reviews where id = new.anonymization_review_id;
  if b.kind <> 'review_body' then raise exception 'anonymized text is allowed only for review_body (other details are erased)'; end if;
  if r.reidentification_risk <> 'low' then raise exception 're-identification risk check must be low'; end if;
  if r.source_client_id <> b.client_id then raise exception 'anonymization review belongs to another client'; end if;
  if new.prepared_by is distinct from r.prepared_by or new.checked_by is distinct from r.reviewed_by then raise exception 'preparer and reviewer must match the anonymization review'; end if;
  return new;
end $$;
-- [src: 統合版v6-方針反映 L67]
create or replace function check_body_confirmation() returns trigger language plpgsql security definer set search_path = public as $$
declare rev review_revisions;
begin
  if auth.uid() is not null and not app_can_access(new.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2g
  select * into rev from review_revisions where id = new.review_revision_id;
  if rev.body_state is distinct from 'none' then raise exception 'confirmation is only for body_state = none'; end if;
  if not has_cap('edit_reply') or new.confirmed_by is distinct from auth.uid() then raise exception 'body-none confirmation must be made by staff (the caller)'; end if;
  if rev.observed_by is distinct from new.confirmed_by then raise exception 'the confirmer must be the staff who recorded the revision'; end if;
  return new;
end $$;

-- ===== 2-2 表・索引（旧版の作成順を維持。列の追加・制約の変更・改名は、作成の後に続く） =====
-- 変更履歴（可変のマスタ用）
-- [src: 設計案v2 L38]
create table row_history (
  id bigint generated always as identity primary key,
  table_name text not null, row_id uuid, op text not null,
  old_row jsonb, changed_by uuid default auth.uid(), changed_at timestamptz not null default now()
);
-- [src: 設計案v2 L50]
create table staff (
  id uuid primary key references auth.users(id),
  display_name text not null,
  role staff_role not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
-- [src: 設計案v2 L62]
create table clients (   -- 顧客企業
  id uuid primary key default gen_random_uuid(),
  name text not null,
  -- 同一顧客企業内の複数店舗の横断分析：契約・利用目的・アクセス権限の確認記録が揃うまで有効にできない
  cross_store_analysis boolean not null default false,
  cross_store_basis text,                 -- 確認した契約条項・利用目的・アクセス権限の記録
  cross_store_confirmed_by uuid references staff(id),
  cross_store_confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint chk_cross_store check (not cross_store_analysis or
    (cross_store_basis is not null and cross_store_confirmed_by is not null and cross_store_confirmed_at is not null))
);
-- [src: 設計案v2 L76]
create table industries (id uuid primary key default gen_random_uuid(), name text not null unique);
-- [src: 設計案v2 L78]
create table stores (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  industry_id uuid references industries(id),
  name text not null, address text, phone text, hours jsonb,
  target_keywords text[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
-- [src: 設計案v2 L89]
create table staff_assignments (   -- 担当割り当て（RLSの根拠）。store_id が null＝その顧客の全店舗
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references staff(id),
  client_id uuid not null references clients(id),
  store_id uuid,
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v2 L96]
create unique index ux_assign on staff_assignments (staff_id, client_id, coalesce(store_id, '00000000-0000-0000-0000-000000000000'::uuid));
-- [src: 設計案v2 L110]
create table store_facts (   -- 確定／未確認／使用禁止。更新は row_history に残り、生成時は generation_runs に写しを保存
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  content text not null, fact_class fact_class not null,
  source text, confirmed_at date, confirmed_by uuid references staff(id),
  retired_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v2 L122]
create table policy_settings (
  id bigint generated always as identity primary key,
  key text not null, value jsonb not null, set_by uuid default auth.uid(), reason text not null,
  effective_from timestamptz not null default now()
);
-- 初期値（実装時に投入）
--  candidate.min_distinct_replies = 3          候補抽出の最低条件（採用条件ではない）
--  candidate.common_min_distinct_staff = 2     共通ルール候補で、これ未満なら「個人の判断・好みの可能性」
--  regression.runs_per_case = 3  regression.min_cases = 30  regression.holdout_ratio = 0.2
--  regression.false_fail_margin = 0.02  regression.stability_min = 0.95
--  monitoring.days = 14  monitoring.min_evaluations = 30  monitoring.extend_days = 7  monitoring.max_days = 56
--  monitoring.degrade_points = 5
-- client_id が null＝全社共通（実データの横断では作らない。手作成のみ）。非 null＝その顧客に閉じる
-- [src: 設計案v2 L140]
create table rule_sets (
  id uuid primary key default gen_random_uuid(),
  client_id uuid references clients(id),
  scope rule_scope not null,
  industry_id uuid references industries(id),
  review_type text,
  store_id uuid,
  active_version_id uuid,        -- 適用関数（トリガー経由）からのみ更新可
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id),
  constraint chk_scope_keys check (
    (scope = 'common'      and industry_id is null and review_type is null and store_id is null) or
    (scope = 'industry'    and industry_id is not null and review_type is null and store_id is null) or
    (scope = 'review_type' and review_type is not null and industry_id is null and store_id is null) or
    (scope = 'store'       and store_id is not null and client_id is not null and industry_id is null and review_type is null))
);
-- [src: 設計案v2 L162]
create table rule_set_versions (
  id uuid primary key default gen_random_uuid(),
  rule_set_id uuid not null, client_id uuid,
  version_no int not null,
  status rule_status not null default 'draft',
  content jsonb not null,            -- 生成指示／検査項目／重大不備の定義／禁止表現／閾値
  content_hash text not null,
  change_reason text not null,
  source_candidate_id uuid,          -- 改善候補から作る場合
  proposed_by uuid references staff(id),
  created_at timestamptz not null default now(),
  unique (rule_set_id, version_no),
  unique (id, client_id),
  foreign key (rule_set_id, client_id) references rule_sets(id, client_id)
);
-- [src: 設計案v2 L177]
alter table rule_sets add constraint fk_rs_active foreign key (active_version_id) references rule_set_versions(id);
-- [src: 設計案v2 L215]
create table reviews (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  body text not null, star smallint not null check (star between 1 and 5),
  review_type text not null,                    -- 口コミ対応別ルールの区分
  reviewer_name text, posted_at timestamptz,
  imported_by uuid default auth.uid(), created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v2 L226]
create table reply_drafts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, review_id uuid not null,
  assignee uuid references staff(id),
  current_status draft_status not null default 'drafted',   -- draft_status_events のトリガーからのみ更新可
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (review_id, client_id) references reviews(id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v2 L243]
create table reply_versions (         -- AI生成文（版1）を含め、全版が永久に残る
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  version_no int not null, kind version_kind not null, body text not null,
  author uuid references staff(id),   -- AI生成は null
  model_name text, created_at timestamptz not null default now(),
  unique (draft_id, version_no), unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- [src: 設計案v2 L253]
create table generation_runs (        -- 生成時の入力の写し（後から店舗情報が変わっても再現できる）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, version_id uuid not null unique,
  facts_snapshot jsonb not null, input_hash text not null,
  prompt_version text not null, model_name text not null,
  created_at timestamptz not null default now(),
  foreign key (version_id, client_id) references reply_versions(id, client_id)
);
-- [src: 設計案v2 L261]
create table generation_rule_versions (   -- 共通・業種別・口コミ対応別・店舗別の、使用した全ルール版
  generation_run_id uuid not null references generation_runs(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  primary key (generation_run_id, rule_set_version_id)
);
-- [src: 設計案v2 L276]
create table inspections (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, version_id uuid not null,
  verdict verdict not null, score numeric, has_critical boolean not null,
  deterministic_result jsonb not null, llm_result jsonb,
  model_name text, created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id),
  constraint chk_critical_fails check (not has_critical or verdict = 'fail')   -- 重大不備は点数に関係なく不合格
);
-- [src: 設計案v2 L286]
create table inspection_rule_versions (
  inspection_id uuid not null references inspections(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  primary key (inspection_id, rule_set_version_id)
);
-- [src: 設計案v2 L291]
create table inspection_findings (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, inspection_id uuid not null,
  item inspect_item not null, severity severity_level not null,
  quote text not null, start_pos int, end_pos int,
  reason text not null check (btrim(reason) <> ''),
  fix_hint text not null check (btrim(fix_hint) <> ''),     -- 該当箇所・理由・修正方法が揃わない指摘は保存できない
  unique (id, client_id),
  foreign key (inspection_id, client_id) references inspections(id, client_id)
);
-- [src: 設計案v2 L302]
create table edit_records (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  from_version_id uuid not null, to_version_id uuid not null unique,
  editor uuid not null references staff(id),
  diff jsonb not null,
  reason_text text,
  critical_flag boolean not null default false,        -- スタッフが「重大な事実誤認」を選んだ
  confirmed_fact_changed boolean not null default false,  -- 決定的チェックが「確定情報が変わった」と判定
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (from_version_id, client_id) references reply_versions(id, client_id),
  foreign key (to_version_id, client_id) references reply_versions(id, client_id)
);
-- [src: 設計案v2 L317]
create table edit_reason_links (
  edit_record_id uuid not null references edit_records(id),
  category reason_category not null,
  primary key (edit_record_id, category)
);
-- [src: 設計案v2 L339]
create table edit_issue_links (   -- 問題タグ（再発の追跡用）
  edit_record_id uuid not null references edit_records(id),
  issue_tag_id uuid not null, assigned_by text not null check (assigned_by in ('ai','staff','lead')),
  confirmed boolean not null default false
);
-- [src: 設計案v2 L344]
create table issue_tags (id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true);
-- [src: 設計案v2 L345]
alter table edit_issue_links add foreign key (issue_tag_id) references issue_tags(id);
-- 状態遷移（イベント追記→トリガーが現在状態を更新）
-- [src: 設計案v2 L348]
create table draft_transitions (
  from_status draft_status not null, to_status draft_status not null,
  allowed_actors text[] not null,      -- 'operator','quality_lead','admin','system'
  primary key (from_status, to_status)
);
-- [src: 設計案v2 L366]
create table draft_status_events (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  from_status draft_status not null, to_status draft_status not null,
  actor uuid default auth.uid(), reason text,
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- [src: 設計案v2 L392]
create table approvals (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, version_id uuid not null,
  decision text not null check (decision in ('approved','rejected')),
  reason text, decided_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id)
);
-- [骨格] approvals 作成後に draft_status_events('awaiting_approval'→'approved'/'rejected') を同じ関数内で追記する
-- client_id が null＝全社共通の「一般化した架空データ」のみ。実データは顧客ごとに独立
-- [src: 設計案v2 L421]
create table dataset_versions (
  id uuid primary key default gen_random_uuid(),
  client_id uuid references clients(id),
  version_no int not null, status text not null default 'draft' check (status in ('draft','frozen','retired')),
  coverage jsonb, frozen_at timestamptz, approved_by uuid references staff(id),
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
-- [src: 設計案v2 L429]
create unique index ux_dataset_ver on dataset_versions (coalesce(client_id,'00000000-0000-0000-0000-000000000000'::uuid), version_no);
-- [src: 設計案v2 L431]
create table dataset_cases (
  id uuid primary key default gen_random_uuid(),
  dataset_version_id uuid not null, client_id uuid,
  origin case_origin not null,
  review_body text not null, star smallint not null, review_type text not null, store_id uuid,
  facts_snapshot jsonb not null, reply_body text not null,
  expected_verdict verdict not null,
  expected_critical_defects text[] not null default '{}',
  expected_other_defects text[] not null default '{}',
  holdout boolean not null default false,
  source_draft_id uuid,
  foreign key (dataset_version_id, client_id) references dataset_versions(id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id),
  -- 実データ由来は、必ず顧客に属する。顧客なし（全社共通）は一般化した架空データのみ
  constraint chk_origin_client check (
    (client_id is null and origin in ('synthetic_generalized','injected_defect')) or client_id is not null)
);
-- [src: 設計案v2 L459]
create table dataset_candidates (   -- 品質責任者の指定→管理者の承認
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, nominated_by uuid not null default auth.uid(),
  reason text not null, approved_by uuid, approved_at timestamptz,
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- [src: 設計案v2 L465]
create table dataset_activations (   -- 「現在の有効版」は最新の有効化の記録
  id bigint generated always as identity primary key,
  dataset_version_id uuid not null references dataset_versions(id),
  client_id uuid, activated_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);
-- [src: 設計案v2 L471]
create table regression_runs (
  id uuid primary key default gen_random_uuid(),
  rule_set_version_id uuid not null references rule_set_versions(id),
  content_hash text not null,
  dataset_version_id uuid not null references dataset_versions(id),
  baseline_version_id uuid references rule_set_versions(id),   -- 現行の有効版
  runs_per_case int not null, model_name text not null,
  started_by uuid default auth.uid(), created_at timestamptz not null default now()
);
-- [src: 設計案v2 L480]
create table regression_results (
  run_id uuid not null references regression_runs(id),
  case_id uuid not null references dataset_cases(id),
  run_index int not null,
  actual_verdict verdict not null, detected_defects text[] not null default '{}',
  baseline_verdict verdict, baseline_detected text[] default '{}',
  in_scope boolean not null,         -- 変更の対象範囲に入るケースか
  primary key (run_id, case_id, run_index)
);
-- [src: 設計案v2 L489]
create table regression_run_finals (   -- 合否は、結果の行から DB が計算する（呼び出し側の申告を信用しない）
  run_id uuid primary key references regression_runs(id),
  passed boolean not null, criteria jsonb not null, finalized_at timestamptz not null default now()
);
-- [src: 設計案v2 L580]
create table analysis_runs (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),     -- 分析は1顧客に閉じる（別顧客の実データを混ぜない）
  store_ids uuid[] not null, period tstzrange not null,
  model_name text not null, input_count int not null, started_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
-- [src: 設計案v2 L600]
create table improvement_candidates (
  id uuid primary key default gen_random_uuid(),
  display_id text generated always as ('IC-' || lpad(seq::text, 4, '0')) stored,
  seq bigint generated always as identity,
  client_id uuid references clients(id),          -- null＝全社共通。このとき origin は manual のみ
  scope rule_scope not null, industry_id uuid, review_type text, store_id uuid,
  detection detection_type not null,
  proposal jsonb not null, ai_reason text,
  origin text not null check (origin in ('ai','manual')),
  analysis_run_id uuid,
  distinct_replies int not null, distinct_staff int not null,
  individual_preference_risk boolean not null,     -- 共通で担当者2名未満＝「個人の判断・好みの可能性」
  counter_search_done boolean not null,            -- 反例の探索を実施した
  counter_count int not null,
  status candidate_status not null default 'proposed',   -- 判断の追記トリガーからのみ更新
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (analysis_run_id, client_id) references analysis_runs(id, client_id),
  constraint chk_platform_manual check (client_id is not null or origin = 'manual'),
  constraint chk_ai_has_run check (origin <> 'ai' or analysis_run_id is not null),
  constraint chk_min_replies check (origin = 'manual' or distinct_replies >= 3),   -- 実値は policy。ここは下限の二重化
  constraint chk_counter check (origin = 'manual' or counter_search_done)
);
-- [src: 設計案v2 L623]
alter table rule_set_versions add foreign key (source_candidate_id) references improvement_candidates(id);
-- [src: 設計案v2 L625]
create table candidate_evidence (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null, client_id uuid,
  source_type text not null check (source_type in ('edit_record','inspection_finding','dataset_case')),
  source_id uuid not null,
  role text not null check (role in ('supporting','counter')),
  summary text not null,
  foreign key (candidate_id, client_id) references improvement_candidates(id, client_id)
);
-- [src: 設計案v2 L651]
create table candidate_opinions (   -- 品質責任者の確認・提案・コメント
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references improvement_candidates(id),
  kind text not null check (kind in ('confirm','comment','propose_change')),
  body text not null, created_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now()
);
-- [src: 設計案v2 L658]
create table candidate_decisions (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references improvement_candidates(id),
  decision decision_kind not null,
  reason text, modified_proposal jsonb, risk_acknowledgement text,
  decided_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now()
);
-- [骨格] create_candidate(...) 関数：抽出条件（設計案v2.md 5章）を検査してから、候補と根拠を同一トランザクションで作成する。
--        distinct_replies／distinct_staff／individual_preference_risk は、根拠の行から関数内で計算し、呼び出し側の値を信用しない
-- [src: 設計案v2 L691]
create table rule_result_views (   -- 管理者がテスト結果を確認した記録
  id bigint generated always as identity primary key,
  rule_set_version_id uuid not null references rule_set_versions(id), content_hash text not null,
  viewed_by uuid not null default auth.uid(), viewed_at timestamptz not null default now()
);
-- [src: 設計案v2 L697]
create table rule_applications (
  id uuid primary key default gen_random_uuid(),
  rule_set_id uuid not null references rule_sets(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  previous_version_id uuid references rule_set_versions(id),
  kind text not null check (kind in ('apply','rollback')),
  approved_by uuid not null default auth.uid() references staff(id),
  comment text, incident_id uuid,
  untested_clients_ack boolean not null default false,
  created_at timestamptz not null default now()
);
-- [src: 設計案v2 L771]
create table rule_monitorings (
  id uuid primary key default gen_random_uuid(),
  rule_application_id uuid not null unique references rule_applications(id),
  rule_set_id uuid not null references rule_sets(id), client_id uuid,
  started_at timestamptz not null default now(),
  planned_end_at timestamptz not null, max_end_at timestamptz not null,
  min_evaluations int not null, degrade_points numeric not null
);
-- [src: 設計案v2 L779]
create table monitoring_evaluations (   -- 評価の記録（追記）。判定は in_progress / ok / warning / undetermined
  id uuid primary key default gen_random_uuid(),
  monitoring_id uuid not null references rule_monitorings(id),
  evaluated_at timestamptz not null default now(),
  n_new int not null, n_base int not null,
  metrics jsonb not null,               -- 指標ごとの 変更後・変更前・差（ポイント）・信頼区間
  outcome text not null check (outcome in ('in_progress','ok','warning','undetermined')),
  note text
);
-- [骨格] open_incident_if_needed()：inspection_findings に、severity='critical' かつ item が
--        review_consistency／store_info_accuracy の行が入ったとき、その版の生成に使ったルール版を特定し、
--        incidents を作成（status=investigating）して管理者・品質責任者へ通知する。重複は draft 単位で1件にまとめる
-- [骨格] evaluate_monitoring(monitoring_id)：設計案v2.md 7章の手順で monitoring_evaluations を追記する（定期ジョブ）
-- [src: 設計案v2 L814]
create table audit_log (
  id bigint generated always as identity primary key,
  actor uuid default auth.uid(), action text not null,
  table_name text not null, row_id text, row_digest text not null,
  prev_hash text, chain_hash text not null, created_at timestamptz not null default now()
);
-- clients ＝ 契約主体となる法人単位。別法人は、代表者が同じでも別の行（代表者名は識別に使わない）
-- [src: 設計案v3 L21]
alter table clients
  add column legal_entity_type text not null default 'corporation' check (legal_entity_type in ('corporation','sole_proprietor','other')),
  add column corporate_number text,                       -- 法人番号（13桁）。個人事業主などは null
  add column entity_note text,
  add constraint chk_corp_no check (corporate_number is null or corporate_number ~ '^[0-9]{13}$'),
  drop column cross_store_analysis, drop column cross_store_basis,
  drop column cross_store_confirmed_by, drop column cross_store_confirmed_at;
-- [src: 設計案v3 L28]
create unique index ux_clients_corp on clients(corporate_number) where corporate_number is not null;
-- 横断分析の承認（対象法人・店舗・利用目的・承認者・有効期間。いずれも必須）
-- [src: 設計案v3 L31]
create table cross_store_authorizations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  purpose text not null check (btrim(purpose) <> ''),
  contract_basis text not null check (btrim(contract_basis) <> ''),     -- 確認した契約条項・アクセス権限
  requested_by uuid not null references staff(id),
  approved_by uuid not null references staff(id),
  valid_from timestamptz not null, valid_to timestamptz not null,
  admin_request_id uuid,                                                -- 二者承認の記録
  created_at timestamptz not null default now(),
  unique (id, client_id),
  constraint chk_period check (valid_to > valid_from and valid_to <= valid_from + interval '1 year'),
  constraint chk_two_person check (approved_by <> requested_by)
);
-- [src: 設計案v3 L45]
create table cross_store_authorization_stores (
  authorization_id uuid not null, client_id uuid not null, store_id uuid not null,
  primary key (authorization_id, store_id),
  foreign key (authorization_id, client_id) references cross_store_authorizations(id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v3 L51]
create table cross_store_authorization_revocations (
  authorization_id uuid primary key references cross_store_authorizations(id),
  revoked_by uuid not null default auth.uid() references staff(id), reason text not null, created_at timestamptz not null default now()
);
-- [src: 設計案v3 L73]
alter table analysis_runs add column purpose text not null default 'rule_improvement';
-- [src: 設計案v3 L76]
create table admin_requests (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('policy_change','cross_store_authorization','ai_service_approval','dataset_activation',
                                      'erasure_execution','posting_mode_api','posting_resume','rule_apply_override_none')),
  client_id uuid, payload jsonb not null, reason text not null,
  requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L83]
create table admin_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references admin_requests(id),
  status text not null check (status in ('approved','rejected','executed','cancelled')),
  actor uuid not null default auth.uid() references staff(id), note text, created_at timestamptz not null default now()
);
-- v2 の policy_settings への直接 INSERT は廃止。設定の変更は、admin_requests(kind='policy_change') の承認後に、実行関数が追記する
-- [骨格] execute_admin_request(request_id)：kind ごとに、承認の確認→対象の追記→executed イベント、を同一トランザクションで行う
-- 業務・監査の記録（追記専用）は、本文の代わりに content_id と content_digest だけを持つ。
-- 本文・投稿者情報は content_blobs にのみ置く。削除・匿名化は、ここだけを変更する（唯一の「可変」領域）
-- [src: 設計案v3 L106]
create table content_blobs (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  kind content_kind not null,
  body text,                         -- 削除後は null。匿名化後は、匿名化した本文
  hmac_key text,                     -- 行ごとの乱数鍵。削除・匿名化時に破棄 → ダイジェストから本文を検証・推測できなくなる
  digest text not null,              -- HMAC(本文, 行ごとの鍵)。鍵の破棄後は、何も再現できない値として残る
  status text not null default 'active' check (status in ('active','anonymized','erased')),
  erased_at timestamptz, erasure_request_id uuid,
  created_at timestamptz not null default now(),
  unique (id, client_id),
  constraint chk_blob_state check (
    (status = 'active' and body is not null and hmac_key is not null) or
    (status = 'anonymized' and body is not null and hmac_key is null) or
    (status = 'erased' and body is null and hmac_key is null))
);
-- v2 のテーブルから本文列を除き、保管庫への参照に置き換える
-- [src: 設計案v3 L142]
alter table reviews
  drop column body, drop column reviewer_name, drop column star, drop column posted_at,
  add column google_review_ref text,                         -- Google 側の口コミの識別子（手動取り込みでは null）
  add column source text not null default 'manual' check (source in ('manual','api'));
-- [src: 設計案v3 L149]
create table review_revisions (   -- 口コミの観測された状態（編集・削除のたびに追記）。個人情報は保管庫の中だけ
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, revision_no int not null,
  state text not null check (state in ('active','deleted')),
  star smallint check (star between 1 and 5),
  body_content_id uuid, body_digest text,
  reviewer_content_id uuid,                                  -- 氏名のみ。プロフィール画像・個人を特定するURLは保存しない
  google_update_time timestamptz,                            -- Google 側の口コミの最終更新時刻（取得できる場合）
  observed_at timestamptz not null default now(),
  observed_via text not null check (observed_via in ('manual_import','api_sync','api_notification','manual_recheck')),
  observed_by uuid references staff(id),
  unique (review_id, revision_no), unique (id, client_id),
  foreign key (review_id, client_id) references reviews(id, client_id),
  foreign key (body_content_id, client_id) references content_blobs(id, client_id),
  foreign key (reviewer_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_active_has_body check (state = 'deleted' or (star is not null and body_content_id is not null))
);
-- [src: 設計案v3 L170]
alter table reply_drafts add column based_on_revision_id uuid not null references review_revisions(id),
                         add column supersedes_draft_id uuid references reply_drafts(id);
-- [src: 設計案v3 L172]
alter table reply_versions
  drop column body, add column body_content_id uuid not null, add column body_digest text not null,
  add foreign key (body_content_id, client_id) references content_blobs(id, client_id);
-- [src: 設計案v3 L175]
alter table edit_records
  drop column diff, drop column reason_text,
  add column diff_content_id uuid not null, add column reason_content_id uuid,
  add foreign key (diff_content_id, client_id) references content_blobs(id, client_id),
  add foreign key (reason_content_id, client_id) references content_blobs(id, client_id);
-- [src: 設計案v3 L180]
alter table inspection_findings
  drop column quote, add column quote_content_id uuid,
  add foreign key (quote_content_id, client_id) references content_blobs(id, client_id);
-- reason / fix_hint は、本文を引用せず位置参照で書くよう、検査プロンプトで指示する（引用が混入した場合は個別に削除）
-- [src: 設計案v3 L184]
alter table dataset_cases
  drop column review_body, drop column reply_body,
  add column review_content_id uuid, add column reply_content_id uuid;
-- [src: 設計案v3 L187]
alter table candidate_evidence drop column summary, add column summary_content_id uuid;
-- 削除要請
-- [src: 設計案v3 L204]
create table erasure_requests (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  received_at timestamptz not null, channel text not null,           -- 受付経路（個人名は書かない）
  subject_hmac text not null,                                        -- 本人の識別情報を、サーバー鍵のHMACにしたもの（重複受付の検知用。元の識別情報は保存しない）
  mode text not null check (mode in ('erase','anonymize')),
  scope text not null check (scope in ('review_only','review_and_derived')),
  requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L213]
create table erasure_targets (
  request_id uuid not null references erasure_requests(id), review_id uuid not null references reviews(id),
  primary key (request_id, review_id)
);
-- [src: 設計案v3 L217]
create table erasure_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  status text not null check (status in ('approved','rejected','executed')),
  actor uuid not null default auth.uid() references staff(id), note text, created_at timestamptz not null default now()
);
-- [src: 設計案v3 L223]
create table erasure_ledger (   -- 個人情報を再現できない形の実施記録（件数と種別のみ。本人・本文・ダイジェストの対応は残さない）
  request_id uuid primary key references erasure_requests(id),
  executed_by uuid not null, executed_at timestamptz not null default now(),
  counts_by_kind jsonb not null, mode text not null,
  backup_purge_due_at date not null           -- 復元用バックアップから消える期限（保持期間の終了日）
);
-- [src: 設計案v3 L229]
create table erasure_external_tasks (   -- DBの外にある写しへの対応（人が実施し、完了を記録）
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  kind text not null check (kind in ('google_reply_removal','llm_provider_deletion_request','backup_expiry','export_files','other')),
  due_on date, status text not null default 'open' check (status in ('open','done','not_applicable')), note text
);
-- [src: 設計案v3 L271]
create table anonymized_texts (content_id uuid primary key references content_blobs(id), anonymized_body text not null,
  prepared_by uuid not null default auth.uid(), checked_by uuid not null, check (prepared_by <> checked_by)); -- 匿名化文の作成者と確認者は別人
-- [src: 設計案v3 L297]
create table followup_tasks (
  id uuid primary key default gen_random_uuid(), client_id uuid not null,
  kind text not null, ref_type text not null, ref_id uuid not null, created_at timestamptz not null default now()
);
-- [src: 設計案v3 L301]
create table followup_task_events (
  id uuid primary key default gen_random_uuid(), task_id uuid not null references followup_tasks(id),
  status text not null check (status in ('in_progress','resolved','not_needed')), note text not null,
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L314]
create table ai_services (
  id uuid primary key default gen_random_uuid(),
  provider text not null, product text not null, unique (provider, product)
);
-- [src: 設計案v3 L318]
create table ai_service_reviews (   -- 保存期間・学習利用・処理地域・契約条件の確認記録（追記。最新の記録が現在の状態）
  id uuid primary key default gen_random_uuid(),
  service_id uuid not null references ai_services(id),
  status text not null check (status in ('approved','suspended','rejected')),
  retention_days int, retention_note text,
  training_use text not null check (training_use in ('none','opt_out_applied','unknown','yes')),
  processing_region text not null,
  contract_ref text, allowed_data_classes text[] not null default '{}',   -- 例：review_text_redacted / store_facts / reply_text
  valid_until date not null,                                              -- 確認の有効期限（期限切れは自動的に使用不可）
  reviewed_by uuid not null default auth.uid() references staff(id), admin_request_id uuid,
  created_at timestamptz not null default now(),
  constraint chk_approved_terms check (status <> 'approved' or
    (training_use in ('none','opt_out_applied') and retention_days is not null and contract_ref is not null))
);
-- [src: 設計案v3 L332]
create table client_ai_restrictions (   -- 顧客ごとの追加制限（処理地域・使用禁止サービス）。追記、最新が有効
  id uuid primary key default gen_random_uuid(), client_id uuid not null references clients(id),
  allowed_regions text[], disallowed_service_ids uuid[] not null default '{}',
  set_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L337]
create table ai_models (
  id uuid primary key default gen_random_uuid(),
  service_id uuid not null references ai_services(id),
  model_id text not null,                      -- 送信時に指定する識別子。日付つき等の固定版を原則とし、"latest" 等の可変の別名は不可
  family text not null,                        -- 系統（生成と検査を別系統にするための区分）
  status text not null default 'candidate' check (status in ('candidate','approved','retired')),
  unique (service_id, model_id), constraint chk_pinned check (model_id !~* '(latest|default)')
);
-- [src: 設計案v3 L345]
create table redaction_reports (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid not null,
  method_version text not null,
  detected jsonb not null,                     -- 検出した種別ごとの件数（電話・メール・URL・住所・投稿者名の一致 など。内容は残さない）
  residual_risk text not null check (residual_risk in ('low','needs_human')),
  human_checked_by uuid references staff(id), human_checked_at timestamptz,
  redacted_content_id uuid not null,
  foreign key (review_revision_id, client_id) references review_revisions(id, client_id),
  foreign key (redacted_content_id, client_id) references content_blobs(id, client_id),
  created_at timestamptz not null default now()
);
-- [src: 設計案v3 L357]
create table prompt_templates (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('generation','inspection','analysis','redaction')), name text not null, unique (kind, name)
);
-- [src: 設計案v3 L361]
create table prompt_template_versions (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references prompt_templates(id), version_no int not null,
  body text not null, body_hash text not null,
  status text not null default 'draft' check (status in ('draft','frozen')),
  change_reason text not null, created_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  unique (template_id, version_no)
);
-- [src: 設計案v3 L379]
create table ai_calls (   -- 全てのLLM呼び出しの台帳（追記）。呼び出しは、ゲートウェイ関数 begin_ai_call を通った場合のみ記録・許可される
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),         -- 1回の呼び出しは1顧客の入力のみ
  purpose text not null check (purpose in ('generation','inspection','analysis','regression','redaction_assist')),
  ai_model_id uuid not null references ai_models(id),
  service_review_id uuid not null references ai_service_reviews(id),   -- 呼び出し時点で有効だった確認記録
  prompt_template_version_id uuid references prompt_template_versions(id),
  pipeline_version_id uuid references rule_set_versions(id),
  request_params jsonb not null,                           -- temperature 等
  input_digest text not null, data_classes text[] not null,
  redaction_report_id uuid references redaction_reports(id),
  started_by uuid default auth.uid(), started_at timestamptz not null default now()
);
-- [src: 設計案v3 L392]
create table ai_call_results (
  call_id uuid primary key references ai_calls(id),
  status text not null check (status in ('ok','error','blocked')),
  provider_reported_model text,                            -- 応答に含まれる、実際に処理した版（指定と異なる場合は、検知して警告）
  input_tokens int, output_tokens int, cost_usd numeric(10,4),
  finished_at timestamptz not null default now(), error_code text
);
-- 限界：DBは「アプリが実際に承認済みサービスだけを呼ぶ」ことまでは強制できない。
--   対策：LLMのAPIキーは、ゲートウェイ（サーバーの単一モジュール）だけが保持し、begin_ai_call が成功しない限り呼び出さない構成にする。
--   台帳とプロバイダーの利用明細を、月次で突き合わせる（未記録の利用の検知）
-- 生成の指示文・モデル・パラメーターは「パイプライン構成」として、ルールと同じ版管理・回帰テスト・適用の枠組みに載せる
-- [src: 設計案v3 L429]
alter table rule_sets add column kind text not null default 'rules' check (kind in ('rules','pipeline'));
-- [src: 設計案v3 L431]
create unique index ux_rule_sets on rule_sets (
  kind, coalesce(client_id,'00000000-0000-0000-0000-000000000000'::uuid), scope,
  coalesce(industry_id,'00000000-0000-0000-0000-000000000000'::uuid), coalesce(review_type,''),
  coalesce(store_id,'00000000-0000-0000-0000-000000000000'::uuid));
-- [src: 設計案v3 L455]
alter table generation_runs drop column prompt_version, drop column model_name, add column ai_call_id uuid not null references ai_calls(id);
-- [src: 設計案v3 L456]
alter table inspections drop column model_name, add column ai_call_id uuid references ai_calls(id); -- 決定的チェックのみの検査は null
-- [src: 設計案v3 L457]
alter table analysis_runs drop column model_name, add column ai_call_id uuid references ai_calls(id);
-- [src: 設計案v3 L458]
alter table regression_runs drop column model_name;
-- [src: 設計案v3 L459]
alter table regression_results add column ai_call_id uuid references ai_calls(id);
-- eligible_approvers = 0 の行は、管理者のダッシュボードで警告する
-- ルール適用・改善候補の判断：編集した人は適用・判断できない
-- [src: 設計案v3 L512]
create table rule_version_edits (   -- ルール版の編集者の記録（追記）
  id bigint generated always as identity primary key,
  rule_set_version_id uuid not null references rule_set_versions(id), editor uuid not null default auth.uid(), content_hash text not null, created_at timestamptz not null default now()
);
-- apply_rule_version の追加条件（v2 の関数に挿入）：
--   if exists (select 1 from rule_version_edits e where e.rule_set_version_id = p_version and e.editor = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
--   ＝ 管理者が自分で編集したルール版は、別の管理者でなければ適用できない。品質責任者が編集した版は、どの管理者も適用できる
-- check_decision の追加条件（v2 の関数に挿入）：
--   if c.origin = 'manual' and c.created_by = auth.uid() then raise exception 'self-approval is not allowed'; end if;
-- [src: 設計案v3 L523]
create table rule_sources (
  id uuid primary key default gen_random_uuid(),
  source_type text not null check (source_type in ('synthetic_generalized','public_info','official_guideline','company_policy')),
  title text not null, citation text not null,                       -- URL・文書名・版・条項など
  publisher text, version_label text,
  excerpt text,                                                      -- 短い引用または要約（顧客の実データを含めない）
  confirmed_at date not null, confirmed_by uuid not null default auth.uid() references staff(id),
  next_review_on date not null,                                      -- 公式ガイドライン等は、定期的に再確認
  leak_scan_passed boolean,                                          -- synthetic：全顧客の店舗情報・固有名・電話・住所との照合に合格
  generalized_by uuid, generalization_checked_by uuid,               -- synthetic：作成者と確認者は別人
  status text not null default 'valid' check (status in ('valid','stale','withdrawn')),
  created_at timestamptz not null default now(),
  constraint chk_synth check (source_type <> 'synthetic_generalized' or
    (leak_scan_passed is true and generalized_by is not null and generalization_checked_by is not null and generalized_by <> generalization_checked_by))
);
-- [src: 設計案v3 L538]
create table rule_version_sources (
  rule_set_version_id uuid not null references rule_set_versions(id), rule_source_id uuid not null references rule_sources(id),
  primary key (rule_set_version_id, rule_source_id)
);
-- v2 の check_evidence を置き換え：全社共通の候補は、rule_source（または一般化した架空ケース）のみ。顧客の候補は、その顧客の実例
-- [src: 設計案v3 L543]
alter table candidate_evidence drop constraint candidate_evidence_source_type_check;
-- [src: 設計案v3 L544]
alter table candidate_evidence add constraint candidate_evidence_source_type_check
  check (source_type in ('edit_record','inspection_finding','dataset_case','rule_source'));
-- 全社共通ルール版の適用条件（apply_rule_version に挿入）：
--   rule_version_sources に1件以上。withdrawn／stale の根拠を含まない。official_guideline は confirmed_at が policy('source.max_age_days') 以内
-- 既存の顧客データを根拠にした「全社共通」への昇格は、不可（実データは、その顧客の範囲内でのみ利用）
-- [src: 設計案v3 L567]
create table store_posting_modes (   -- 店舗ごとの投稿方式（追記。最新が有効）。api への変更は二者承認＋公式API利用の承認後のみ
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, mode text not null check (mode in ('manual','api')),
  google_location_ref text, admin_request_id uuid, set_by uuid not null default auth.uid(), created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id),
  constraint chk_api_needs_req check (mode = 'manual' or (admin_request_id is not null and google_location_ref is not null))
);
-- [src: 設計案v3 L574]
create table system_flags (   -- 緊急停止（投稿）。停止は管理者1名で即時、再開は二者承認
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('global','client','store')), scope_ref uuid,
  flag text not null check (flag in ('posting_enabled','ai_calls_enabled')), value boolean not null,
  reason text not null, set_by uuid not null default auth.uid(), admin_request_id uuid, created_at timestamptz not null default now(),
  constraint chk_resume_needs_req check (value = false or admin_request_id is not null)
);
-- [src: 設計案v3 L589]
create table post_attempts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, review_id uuid not null, draft_id uuid not null,
  version_id uuid not null, approval_id uuid not null references approvals(id),         -- 承認日時 ＝ approvals.created_at
  based_on_revision_id uuid not null references review_revisions(id),
  kind text not null check (kind in ('initial','update')),                               -- update＝すでにある返信の置き換え
  mode text not null check (mode in ('manual','api')),
  retry_of uuid references post_attempts(id),
  idempotency_key text not null unique,                                                  -- digest(review, version, kind, 試行番号)
  approved_body_digest text not null,                                                    -- 承認された本文のダイジェスト
  review_checked_at timestamptz not null,                                                -- 投稿直前に口コミの最新状態を確認した時刻
  initiated_by uuid references staff(id),                                                -- 投稿実行者（API方式のジョブは null。その場合は、API方式を承認した管理者が追跡できる）
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id),
  foreign key (review_id, client_id) references reviews(id, client_id)
);
-- [src: 設計案v3 L607]
create table post_attempt_rule_versions (   -- 投稿時点で適用していた品質ルール・パイプラインの版（生成・検査に使った版を転記）
  attempt_id uuid not null references post_attempts(id), rule_set_version_id uuid not null references rule_set_versions(id),
  role text not null check (role in ('generation','inspection')), primary key (attempt_id, rule_set_version_id, role)
);
-- [src: 設計案v3 L611]
create table post_attempt_events (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null references post_attempts(id), client_id uuid not null,
  event text not null check (event in ('succeeded','failed','unknown','confirmed_posted','confirmed_not_posted','abandoned')),
  recorded_at timestamptz not null default now(),                 -- 記録した時刻
  executed_at timestamptz,                                        -- 投稿が実行された時刻（API：Googleの返信の更新時刻。手動：投稿者が入力）
  actual_content_id uuid,                                         -- 実際に投稿された文章（保管庫）
  actual_digest text,
  result_code text,                                               -- 投稿結果の分類（例：ok / quota / auth / validation / policy_rejected / timeout / network / unknown）
  google_reply_ref text, ref_kind text check (ref_kind in ('api_resource','composite','unavailable')), unavailable_reason text,
  google_review_update_time timestamptz, google_reply_update_time timestamptz, reply_state text,   -- Google側の審査状態（承認待ち・拒否など）
  actor uuid references staff(id), note text,
  foreign key (actual_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_success_fields check (event not in ('succeeded','confirmed_posted') or
    (executed_at is not null and actual_content_id is not null and actual_digest is not null and ref_kind is not null
     and (ref_kind <> 'unavailable' or coalesce(btrim(unavailable_reason),'') <> ''))),
  constraint chk_fail_fields check (event not in ('failed','unknown') or result_code is not null)
);
-- [src: 設計案v3 L629]
create table post_attempt_state (   -- 二重投稿防止の要。post_attempt_events のトリガーからのみ更新
  attempt_id uuid primary key references post_attempts(id),
  review_id uuid not null, kind text not null,
  state text not null check (state in ('in_progress','unknown','succeeded','failed','abandoned')),
  updated_at timestamptz not null default now()
);
-- 同じ口コミに、同時に進行中／結果不明の投稿は1件まで。最初の投稿（initial）は、成功済みを含めて1件まで
-- [src: 設計案v3 L636]
create unique index ux_post_open    on post_attempt_state(review_id) where state in ('in_progress','unknown');
-- [src: 設計案v3 L637]
create unique index ux_post_initial on post_attempt_state(review_id) where kind = 'initial' and state in ('in_progress','unknown','succeeded');
-- [骨格] record_post_result(attempt, event, …)：manual は投稿者が、投稿した実際の文章・時刻を入力（口コミ画面の再確認も同時に記録）。
--        api は投稿ジョブが updateReply の応答を記録。続けて口コミを取得し、返信の本文ダイジェスト・更新時刻で照合する
-- [骨格] sweep_unknown_posts()：in_progress が一定時間（policy）を超えたものを unknown にする。unknown が一定時間を超えたら incident 'post_unknown_overdue'
-- [骨格] reconcile_post(attempt)：api は口コミを再取得して、返信の有無・本文ダイジェスト・更新時刻から confirmed_posted／confirmed_not_posted を記録。
--        manual は、担当者が Google のページで確認して記録（確認者・時刻つき）。確認が取れるまで、同じ口コミへの新規投稿は不可
-- [src: 設計案v3 L713]
create table google_reply_observations (   -- 投稿後の Google 側の返信の観測（追記）。外部での変更・削除の検知
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, observed_at timestamptz not null default now(),
  reply_present boolean not null, reply_digest text, reply_update_time timestamptz, reply_state text,
  matches_last_posted boolean, observed_via text not null check (observed_via in ('api_sync','manual_recheck')),
  foreign key (review_id, client_id) references reviews(id, client_id)
);
-- [src: 設計案v3 L723]
create table incidents (
  id uuid primary key default gen_random_uuid(),
  display_id text generated always as ('INC-' || lpad(seq::text, 5, '0')) stored, seq bigint generated always as identity,
  client_id uuid not null references clients(id),
  kind incident_kind not null, severity text not null check (severity in ('high','critical')),
  title text not null,                                   -- 個人情報・口コミ本文を書かない
  detected_via text not null check (detected_via in ('inspection','staff_flag','post_record','sync','monitoring','audit','report')),
  recurrence_of uuid references incidents(id),
  opened_by uuid default auth.uid(), opened_at timestamptz not null default now(),
  unique (id, client_id)
);
-- [src: 設計案v2 L807]
alter table rule_applications add foreign key (incident_id) references incidents(id);
-- [src: 設計案v3 L734]
create table incident_links (   -- 影響を受けた対象（返信・投稿・ルール版・AI呼び出し・口コミ…）
  incident_id uuid not null references incidents(id),
  ref_type text not null check (ref_type in ('reply_draft','reply_version','post_attempt','review','rule_set_version','ai_call','inspection','store')),
  ref_id uuid not null, role text not null check (role in ('affected','suspected_cause','mitigation')),
  primary key (incident_id, ref_type, ref_id, role)
);
-- [src: 設計案v3 L740]
create table incident_events (
  id uuid primary key default gen_random_uuid(),
  incident_id uuid not null references incidents(id),
  status text not null check (status in ('reported','investigating','mitigated','closed','reopened')),
  cause text check (cause in ('rule_defect','pipeline_defect','inspection_miss','store_info_error','model_variance','input_issue','posting_error','operator_error','external_change','other')),
  note text not null check (btrim(note) <> ''),         -- 個人情報を書かない旨を画面で警告。混入時は個別に削除できる
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L748]
create table corrective_actions (
  id uuid primary key default gen_random_uuid(),
  incident_id uuid not null references incidents(id),
  description text not null, owner uuid not null references staff(id), due_on date not null,
  kind text not null check (kind in ('rollback','rule_fix','pipeline_fix','dataset_addition','store_info_fix','training','procedure_change','other')),
  verify_after date not null,                              -- 是正後に、再発がないことを確認する日
  created_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);
-- [src: 設計案v3 L756]
create table corrective_action_events (
  id uuid primary key default gen_random_uuid(),
  action_id uuid not null references corrective_actions(id),
  status text not null check (status in ('in_progress','done','waived','verified')), note text not null,
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- v3 までの「役割の階層（rank）」を廃止し、役割ごとに許可する能力を明示する。管理者は品質責任者の上位ではない
-- [src: 設計案v4 L17]
create table capabilities (code text primary key, description text not null);
-- [src: 設計案v4 L18]
create table role_capabilities (
  role staff_role not null, capability text not null references capabilities(code), primary key (role, capability)
);
-- [src: 設計案v4 L64]
alter table staff
  add column person_ref text not null,                          -- 実在の1人を指す内部の識別子（氏名ではなく、社員番号など）。1人1アカウント
  add column is_primary_admin boolean not null default false,
  add constraint chk_primary_is_admin check (not is_primary_admin or role = 'admin');
-- [src: 設計案v4 L68]
create unique index ux_staff_person on staff(person_ref); -- 同一人物が、品質責任者と管理者の2つのアカウントを持つことを防ぐ（権限分離の実効性）
-- [src: 設計案v4 L69]
create unique index ux_primary_admin on staff((1)) where is_primary_admin and active; -- 主管理者は1名（初期設定：石束）
-- [src: 設計案v4 L71]
create table system_state_events (   -- 運用開始の宣言など（追記）
  id uuid primary key default gen_random_uuid(),
  event text not null check (event in ('operational_declared')), snapshot jsonb not null,
  admin_request_id uuid, created_at timestamptz not null default now()
);
-- admin_requests の対象を拡張
-- [src: 設計案v4 L103]
alter table admin_requests drop constraint admin_requests_kind_check;
-- [src: 設計案v4 L104]
alter table admin_requests add constraint admin_requests_kind_check check (kind in (
  'policy_change','cross_store_authorization','ai_service_approval','dataset_activation','erasure_execution','posting_mode_api','posting_resume',
  'staff_role_change','staff_deactivation','primary_admin_transfer','capability_change','retention_policy_change',
  'client_production_mode','operational_declaration','ai_model_approval','backup_attestation'));
-- check_admin_request_event（v3）の条件を、has_cap('admin_request') に置き換える（管理者以外は申請・承認できない）
-- [src: 設計案v4 L111]
create table retention_policies (   -- 追記。最新が有効。顧客ごとの上書き（契約・法的要件の確認に基づく）が可能
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('default','client')), client_id uuid references clients(id),
  kind text not null check (kind in ('open_work','replied','audit_history','personal_data')),
  months int,                       -- null＝期間の定めなし（open_work＝対応完了まで／audit_history＝原則継続保存）
  basis_note text,                  -- 契約・法的要件の確認記録（上書きの場合は必須）
  admin_request_id uuid, created_at timestamptz not null default now(),
  constraint chk_client_scope check ((scope = 'default' and client_id is null) or (scope = 'client' and client_id is not null and basis_note is not null))
);
-- 初期値（運用上の初期設定。契約・法的要件の確認後に調整）：
--  open_work      months=null（対応完了まで）
--  replied        months=12（返信済み＝完了後12か月）
--  audit_history  months=null（業務・承認履歴は原則継続。個人情報を含まない）
--  personal_data  months=12（口コミ本文など。利用目的の終了後、期限到来で削除または匿名化）
-- [src: 設計案v4 L125]
create table backup_attestations (   -- バックアップの保存期限の確認（設定値と、DBサービスの実際の設定の一致を、定期的に確認した記録）
  id uuid primary key default gen_random_uuid(),
  retention_days int not null check (retention_days between 1 and 90),    -- 初期案：30日以内。利用するDBサービスの保持期間に合わせて決める
  pitr_enabled boolean not null, pitr_window_days int,
  evidence_ref text not null,                                              -- 設定画面の確認記録（画面の写し等）の参照
  verified_by uuid not null default auth.uid() references staff(id), verified_at date not null default current_date,
  valid_until date not null,                                               -- 再確認の期限（初期案：90日）
  admin_request_id uuid
);
-- 期限が来た口コミは、システムが削除要請（origin='retention'）を自動起票する。承認は管理者1名、実行はジョブ（承認者と実行者は別）
-- [src: 設計案v4 L149]
alter table erasure_requests
  alter column requested_by drop not null,
  add column origin text not null default 'customer' check (origin in ('customer','retention','internal')),
  add column due_on date; -- 顧客からの要請は、受付から目標期限（初期案：14日）で対応。保存期限に関係なく実行できる
-- 顧客からの削除要請（origin='customer'）：保存期限・保持期間の設定に関係なく、二者承認のうえ実行できる。技術的な「削除の保留」の仕組みは設けない
--   （契約・法令上の保存義務との関係は、承認の前に人が判断し、判断理由を erasure_request_events に残す。不承認にする場合も理由必須）
-- 期限到来（origin='retention'）：承認＝管理者1名、実行＝ジョブ（service_role）。execute_erasure は、実行者が管理者の場合は v3 の条件、
--   ジョブの場合は origin='retention' かつ管理者の承認済みであることを確認する（[骨格] execute_retention_erasure）
-- [src: 設計案v4 L159]
alter table review_revisions drop column reviewer_content_id; -- 投稿者の氏名・画像・URLは保存しない
-- [src: 設計案v4 L160]
alter table redaction_reports add column reviewer_hint_used boolean not null default false;
-- 取り込み時に、本文中の投稿者名を伏せ字化するための「一時的な入力」を使った場合の記録。入力値そのものは保存しない
-- 重複登録の防止（手動登録で同じ口コミを2回登録すると、二重返信の原因になる）。本文由来の値のため、保管庫と同じく削除要請の対象
-- [src: 設計案v4 L163]
create table review_dedup_keys (
  review_id uuid primary key references reviews(id), client_id uuid not null, store_id uuid not null,
  fingerprint text not null,         -- HMAC(サーバー鍵, 正規化した本文＋星＋店舗)。削除・匿名化の際に、行ごと削除する
  created_at timestamptz not null default now(),
  unique (store_id, fingerprint)
);
-- [src: 設計案v4 L169]
alter table review_dedup_keys enable row level security;
-- 例外の許容：この表だけは、削除要請の実行関数に限り DELETE を許可する（追記専用の対象外）
-- [src: 設計案v4 L174]
alter table reviews drop column google_review_ref;
-- [src: 設計案v4 L176]
create table review_external_refs (   -- 外部の識別子との対応（追記）。手動登録の口コミを、後からAPIの口コミに結びつけられる
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, system text not null check (system in ('gbp')),
  external_ref text not null,                                   -- 口コミのリソース名等。投稿者を特定する値ではないことを確認して保存
  linked_by uuid default auth.uid(), link_method text not null check (link_method in ('api_sync','manual_confirmed')),
  created_at timestamptz not null default now(),
  foreign key (review_id, client_id) references reviews(id, client_id), unique (system, external_ref)
);
-- [src: 設計案v4 L184]
create table gbp_locations (   -- 店舗とGoogle側の拠点の対応・API利用資格の状態（初期は空。API利用の確認後に使う）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  account_ref text, location_ref text,
  verification_status text not null default 'unknown' check (verification_status in ('unknown','verified','unverified')),   -- updateReply は確認済み拠点のみ
  api_access_status text not null default 'not_applied' check (api_access_status in ('not_applied','applied','approved','quota_zero','suspended')),
  checked_by uuid, checked_at timestamptz, created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
-- [src: 設計案v4 L193]
create table integration_sync_state (   -- 取得の進捗（将来の定期取得用）
  store_id uuid primary key references stores(id), last_synced_at timestamptz, cursor text, last_status text, updated_at timestamptz not null default now()
);
-- [src: 設計案v4 L196]
create table integration_ingest_log (   -- 取り込んだ通知・応答の記録（本文は持たず、ダイジェストと種別のみ）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid, source text not null check (source in ('gbp_notification','gbp_list','manual')),
  event_type text not null, payload_digest text not null, received_at timestamptz not null default now(), outcome text not null
);
-- アダプター境界：口コミの取り込み・投稿は、必ず review_revisions／post_attempts を通す。手動とAPIは、observed_via／mode だけが異なる
-- [src: 設計案v4 L204]
alter table post_attempt_events
  add column composite_review_ref text,        -- 口コミ識別子：外部の識別子があればそれ、なければ 'internal:' || review_id
  add column time_source text check (time_source in ('google','self_reported')),   -- 実行日時の出どころ（手動は自己申告）
  add column unavailable_reason_code text check (unavailable_reason_code in
    ('no_api_in_manual_mode','field_absent_in_api','api_not_authorized','observation_failed','other')),
  add column actual_normalized_digest text,
  add column diff_class text check (diff_class in ('identical','format_only','content'));
-- [src: 設計案v4 L211]
alter table post_attempts add column approved_normalized_digest text not null default '';
-- [src: 設計案v4 L212]
alter table post_attempt_events drop constraint chk_success_fields;
-- [src: 設計案v4 L213]
alter table post_attempt_events add constraint chk_success_fields check (event not in ('succeeded','confirmed_posted') or (
  executed_at is not null and time_source is not null and actual_content_id is not null and actual_digest is not null
  and actual_normalized_digest is not null and diff_class is not null and composite_review_ref is not null and ref_kind is not null
  -- composite は「口コミ識別子（composite_review_ref）＋更新日時（executed_at）＋本文ダイジェスト（actual_digest）」の3点が、上の必須列で担保される
  and (ref_kind <> 'unavailable' or (unavailable_reason_code is not null and coalesce(btrim(unavailable_reason),'') <> ''))));
-- [src: 設計案v4 L246]
alter table clients add column data_mode text not null default 'test' check (data_mode in ('test','production'));
-- test＝実際の顧客データは扱わない（架空・匿名化データのみ）。production への変更は、条件を確認のうえ二者承認（client_production_mode）
-- [src: 設計案v4 L248]
create table client_ai_consents (   -- 顧客との契約・同意に基づき、AIへ実データを送ってよいことの確認記録
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id), basis text not null, confirmed_by uuid not null default auth.uid(), valid_until date not null,
  admin_request_id uuid, created_at timestamptz not null default now()
);
-- [src: 設計案v4 L254]
alter table ai_service_reviews
  add column tier text not null default 'evaluation' check (tier in ('evaluation','production')),       -- evaluation＝架空・匿名化データのみ。production＝実データ可
  add column deletion_support text, add column deletion_sla_days int,                                      -- 削除対応（依頼の窓口・対応日数）
  add column subprocessors jsonb, add column subprocessors_reviewed boolean not null default false,        -- 再委託先と、その確認
  add column incident_notification text,                                                                  -- 事故時の通知の約束
  add column evidence_refs text[] not null default '{}'; -- 契約書・利用規約・設定画面の確認記録
-- [src: 設計案v4 L260]
alter table ai_service_reviews drop constraint chk_approved_terms;
-- [src: 設計案v4 L261]
alter table ai_service_reviews add constraint chk_approved_terms check (status <> 'approved' or (
  training_use in ('none','opt_out_applied') and retention_days is not null and contract_ref is not null
  and processing_region is not null and cardinality(evidence_refs) > 0
  and (tier = 'evaluation' or (deletion_support is not null and deletion_sla_days is not null and subprocessors is not null
                               and subprocessors_reviewed and incident_notification is not null))));
-- production 区分の承認は、学習利用・保存期間・削除対応・処理地域・再委託先・事故時通知のすべての確認が前提
-- [src: 設計案v4 L268]
create table checker_versions (   -- 自社の機械的検査プログラムの版（LLMではない）
  id uuid primary key default gen_random_uuid(), name text not null, version_label text not null, source_hash text not null,
  created_at timestamptz not null default now(), unique (name, version_label)
);
-- [src: 設計案v4 L272]
alter table inspections add column checker_version_id uuid references checker_versions(id),
                        add column confidence numeric, add column uncertainty_reasons text[] not null default '{}';
-- [src: 設計案v4 L274]
create table ai_model_status_events (   -- モデルの採用は、品質評価と契約条件の確認後。状態はイベントの追記で変える
  id uuid primary key default gen_random_uuid(),
  ai_model_id uuid not null references ai_models(id), to_status text not null check (to_status in ('candidate','approved','retired')),
  tier text not null check (tier in ('evaluation','production')),
  evaluation_run_id uuid references regression_runs(id),         -- 品質評価（回帰テスト）の根拠
  admin_request_id uuid, actor uuid not null default auth.uid(), created_at timestamptz not null default now()
);
-- ai_models.status は、このイベントの追記トリガーからのみ更新（直接更新不可）
-- ai_calls：データ区分を記録し、実データの送信は、条件を満たす場合のみ許可（begin_ai_call の置き換え）
-- [src: 設計案v4 L300]
alter table ai_calls add column data_origin text not null default 'synthetic' check (data_origin in ('synthetic','anonymized','real'));
-- 初期の登録（候補。status='candidate'、tier='evaluation'）：生成＝Gemini API、品質検査＝Claude API、機械的検査＝自社プログラム（checker_versions）。
--   採用（approved）は、①契約・規約の確認（上記の必須項目）②品質評価（回帰テスト合格）③二者承認、の後。
--   production 区分の承認までは、顧客の実データを送信できない（上の begin_ai_call が拒否する）。モデルの識別子は、契約・提供状況の確認時に固定版を登録する
-- パイプライン構成の content に、機械的検査の版を追加：{"mechanical":{"checker_version_id":"…"}}（check_pipeline_content で存在を確認）
-- [src: 設計案v4 L340]
create table case_classifications (   -- 追記。現在の区分は最新の行
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, review_revision_id uuid not null references review_revisions(id), draft_id uuid,
  class case_class not null,
  categories text[] not null default '{}',   -- health_injury / legal / harassment_defamation / privacy / refund_money / media_social / threat / staff_conduct / other
  method text not null check (method in ('rule','ai','staff','escalation')),
  confidence numeric, uncertain boolean not null default false,
  ai_call_id uuid references ai_calls(id), decided_by uuid references staff(id), reason text,
  created_at timestamptz not null default now(),
  foreign key (review_id, client_id) references reviews(id, client_id),
  constraint chk_staff_reason check (method not in ('staff','escalation') or coalesce(btrim(reason),'') <> '')
);
-- [src: 設計案v4 L391]
alter table approvals add column step text not null default 'quality' check (step in ('quality','executive'));
-- needs_human は escalated に統合（自動修正の上限到達も、統括確認へ移行する）
-- [src: 設計案v4 L460]
create table fact_check_requests (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, draft_id uuid not null, review_revision_id uuid not null references review_revisions(id),
  categories text[] not null,   -- 例：foreign_object / wrong_order / billing / reservation / staff_statement / time_place_claim / allegation_of_misconduct
  claims_content_id uuid,       -- 確認すべき主張の要約（保管庫。個人情報を含み得る）
  trigger_method text not null check (trigger_method in ('rule','ai','staff')),
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (claims_content_id, client_id) references content_blobs(id, client_id)
);
-- [src: 設計案v4 L470]
create table fact_check_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references fact_check_requests(id),
  status text not null check (status in ('open','info_provided','cleared','unverifiable')),
  facts_content_id uuid,        -- 店舗・顧客に確認できた事実（保管庫）。生成には、cleared の後のこの内容だけを「確認済み情報」として渡す
  client_id uuid not null, note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (facts_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_cleared_has_facts check (status <> 'cleared' or facts_content_id is not null)
);
-- 注：unverifiable の事実確認は、統括確認の解決（resolved）後に限り、生成（一般的な返信のみ等）が再開できるよう、
--     generation_allowed の判定を、最新の escalation の解決内容に応じて調整する（[骨格]）
-- [src: 設計案v4 L518]
create table escalations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  reason_code text not null check (reason_code in
    ('ai_undetermined','ai_low_confidence','run_disagreement','checker_conflict','autofix_exhausted','classification_uncertain',
     'fact_unverifiable','staff_raised','policy_gap','other')),
  raised_via text not null check (raised_via in ('ai','rule','staff')),
  source_ref_type text, source_ref_id uuid, note text,
  raised_by uuid default auth.uid(), created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- [src: 設計案v4 L529]
create table escalation_events (
  id uuid primary key default gen_random_uuid(),
  escalation_id uuid not null references escalations(id),
  status text not null check (status in ('open','assigned','resolved')),
  resolution text check (resolution in ('proceed_normal','handle_as_sensitive','request_fact_check','generic_reply_only','customer_confirmation','no_reply','other')),
  note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  constraint chk_resolved check (status <> 'resolved' or (resolution is not null and coalesce(btrim(note),'') <> ''))
);
-- declare_operational（v4）：品質責任者が2名以上であることを要件にする（「1名以上」を「2名以上」に置き換える）
-- [src: 設計案v5 L56]
create table staff_availability (   -- 不在の登録（追記。理由は「不在」等の区分のみ。健康等の詳細は書かない）
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references staff(id), kind text not null check (kind in ('leave','absent','training','other')),
  from_at timestamptz not null, to_at timestamptz not null check (to_at > from_at),
  set_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- [src: 設計案v5 L66]
create table queue_claims (   -- 作業の「着手中」表示（ソフトロック）。他の品質責任者の操作は妨げない（滞留・デッドロックの防止）
  id uuid primary key default gen_random_uuid(),
  ref_type text not null check (ref_type in ('approval','quality_review')), ref_id uuid not null,
  staff_id uuid not null references staff(id), claimed_at timestamptz not null default now(),
  expires_at timestamptz not null            -- 既定：policy('claim.ttl_minutes')
);
-- [src: 設計案v5 L72]
create table queue_claim_releases (
  claim_id uuid primary key references queue_claims(id),
  released_by uuid not null default auth.uid() references staff(id), reason text not null, created_at timestamptz not null default now()
);
-- [src: 設計案v5 L76]
create table handover_requests (   -- 引き継ぎ：計画的な不在・退職・担当替え。開始時刻に、着手中の作業を解放し、キューへ戻す
  id uuid primary key default gen_random_uuid(),
  from_staff uuid not null references staff(id), to_staff uuid references staff(id),   -- null＝品質責任者のプールへ
  client_id uuid references clients(id),                                              -- null＝すべての担当
  effective_from timestamptz not null, effective_to timestamptz,
  note_content_id uuid, requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  constraint chk_not_self check (to_staff is null or to_staff <> from_staff)
);
-- [src: 設計案v5 L84]
create table handover_item_notes (   -- 個別の案件への引き継ぎメモ（本文は保管庫）
  id uuid primary key default gen_random_uuid(),
  ref_type text not null check (ref_type in ('approval','quality_review','fact_check','management_contact')), ref_id uuid not null,
  from_staff uuid not null default auth.uid() references staff(id), to_staff uuid references staff(id),
  client_id uuid not null, note_content_id uuid not null, created_at timestamptz not null default now(),
  foreign key (note_content_id, client_id) references content_blobs(id, client_id)
);
-- 引き継ぎの原則：承認・確認の作業は、特定の人に固定されない。資格のある品質責任者なら誰でも、キューから処理できる（claim は表示のみ）。
--   引き継ぎ先の品質責任者は、元の担当者が「関与者」でない限り、承認できる（関与者の排除は、自己承認禁止のため維持）
-- [src: 設計案v5 L94]
create table business_hours (id smallint primary key, weekday smallint not null check (weekday between 0 and 6), opens time not null, closes time not null);
-- [src: 設計案v5 L95]
create table business_holidays (day date primary key, note text);
-- 遅延の判定は、営業時間で数える（休日・夜間を含めない）。しきい値は policy（初期案）：
--   approval.warn_hours=8 / approval.alert_hours=24 ／ quality_review.warn_hours=4 / quality_review.alert_hours=24 ／ claim.ttl_minutes=30
-- [src: 設計案v5 L98]
create table notification_outbox (   -- 通知の送信待ち（手段は未定：メール・チャット等。送信は外部の処理）
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('approval_warn','approval_alert','review_warn','review_alert','no_eligible_approver','management_contact_pending',
                                      'incident_opened','legal_gate_lapsed','backup_attestation_due','handover_started','erasure_due')),
  target_staff uuid references staff(id), target_role staff_role, ref_type text, ref_id uuid, created_at timestamptz not null default now(), sent_at timestamptz
);
-- [src: 設計案v5 L129]
create table case_category_defs (
  code text primary key, label_ja text not null, description text not null, active boolean not null default true
);
-- [src: 設計案v5 L140]
alter table case_classifications
  add column treated_as_allegation boolean not null default true check (treated_as_allegation); -- 確定した事実としては扱わない（確認が必要な申し立て）
-- [src: 設計案v5 L142]
alter table case_classifications drop constraint case_classifications_method_check;
-- [src: 設計案v5 L143]
alter table case_classifications add constraint case_classifications_method_check check (method in ('pending','rule','ai','staff','quality_review'));
-- [src: 設計案v5 L144]
alter table case_classifications drop constraint chk_staff_reason;
-- [src: 設計案v5 L145]
alter table case_classifications add constraint chk_staff_reason check (method not in ('staff','quality_review') or coalesce(btrim(reason),'') <> '');
-- [src: 設計案v5 L187]
alter table escalations rename to quality_review_cases;
-- [src: 設計案v5 L188]
alter table escalation_events rename to quality_review_events;
-- [src: 設計案v5 L189]
alter table quality_review_events rename column escalation_id to case_id;
-- [src: 設計案v5 L190]
alter table quality_review_cases drop constraint escalations_reason_code_check;
-- [src: 設計案v5 L191]
alter table quality_review_cases add constraint quality_review_cases_reason_code_check check (reason_code in
  ('sensitive_case','fact_check_needed','ai_undetermined','ai_low_confidence','run_disagreement','checker_conflict','autofix_exhausted',
   'classification_uncertain','fact_unverifiable','staff_raised','policy_gap','other'));
-- [src: 設計案v5 L194]
alter table quality_review_events drop constraint escalation_events_status_check, drop constraint escalation_events_resolution_check, drop constraint chk_resolved;
-- [src: 設計案v5 L195]
alter table quality_review_events
  add column owner uuid references staff(id),                 -- 一次判断の担当（受付した品質責任者）
  add column policy_content_id uuid,                          -- 対応方針の整理（保管庫）。生成の「確認済み方針」として使う
  add constraint quality_review_events_status_check check (status in ('open','in_review','awaiting_management','resolved','reassigned')),
  add constraint quality_review_events_resolution_check check (resolution in
    ('resume_normal','resume_with_policy','generic_reply_only','customer_confirmation','request_fact_check','no_reply','other')),
  add constraint chk_resolved check (status <> 'resolved' or (resolution is not null and coalesce(btrim(note),'') <> '')); -- 判断には、種類と理由の記録が必須
-- 管理者への連絡（アプリ内で管理者の承認を必須にしない。連絡と判断を「記録」する）
-- [src: 設計案v5 L266]
create table management_contacts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, case_id uuid not null references quality_review_cases(id),
  reason_code text not null check (reason_code in ('management_judgment_needed','contract_or_money','legal_risk','reputational','policy_gap','other')),
  summary_content_id uuid not null,                          -- 経営判断が必要な理由の整理（保管庫）
  created_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (summary_content_id, client_id) references content_blobs(id, client_id)
);
-- [src: 設計案v5 L274]
create table management_contact_events (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references management_contacts(id), client_id uuid not null,
  status text not null check (status in ('needed','contacted','decided','not_needed','acknowledged')),   -- needed＝「管理者への連絡が必要」
  contacted_at timestamptz, channel text check (channel in ('phone','chat','in_person','email','other')),
  contacted_admin uuid references staff(id),                  -- 連絡した管理者（例：主管理者）
  decision_content_id uuid, policy_content_id uuid, decided_at timestamptz,    -- 外部連絡後の判断内容・対応方針
  note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (decision_content_id, client_id) references content_blobs(id, client_id),
  foreign key (policy_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_contacted check (status <> 'contacted' or (contacted_at is not null and channel is not null and contacted_admin is not null)),
  constraint chk_decided check (status <> 'decided' or (decision_content_id is not null and policy_content_id is not null and decided_at is not null and contacted_admin is not null)),
  constraint chk_not_needed check (status <> 'not_needed' or coalesce(btrim(note),'') <> '')
);
-- [src: 設計案v5 L304]
alter table approvals drop constraint approvals_step_check;
-- [src: 設計案v5 L305]
alter table approvals add constraint approvals_step_check check (step = 'quality');
-- 重大案件の返信：①案件が品質責任者確認で一次判断（担当 A）→ ②返信作成・検査 → ③品質承認は、A 以外の品質責任者（B）。品質責任者が2名以上いることが前提
-- [src: 設計案v5 L352]
alter table reply_drafts
  add column purpose text not null default 'reply' check (purpose in ('reply','post_correction')),
  add column corrects_attempt_id uuid references post_attempts(id); -- 実際の投稿文を再承認するための返信（purpose='post_correction'）
-- [src: 設計案v5 L355]
create table post_diff_reviews (   -- 内容の相違（diff_class='content'）の判断。判断されるまでは、意味が変わったものとして扱う（安全側）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, attempt_id uuid not null references post_attempts(id), event_id uuid not null references post_attempt_events(id),
  outcome text not null check (outcome in ('meaning_unchanged','meaning_or_policy_changed')),
  rationale text not null check (btrim(rationale) <> ''),
  judged_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- 運用：
--   一致 → 通常。書式のみ → 警告表示（記録）。内容の相違 → 事案（posted_text_diverged）を自動起票し、品質責任者が post_diff_reviews で判断
--   meaning_unchanged（軽微な言い換え。意味・対応方針は同じ）→ 記録して終了。meaning_or_policy_changed → 実際の投稿文を新しい版（kind='posted_actual'）として
--     post_correction の返信に登録し、通常の検査・品質承認（投稿者以外の品質責任者）を通す。承認＝再承認（事後承認）。却下＝承認済みの文章での更新投稿（kind='update'）
--   未判断・未解決の間は、同じ口コミへの新規の投稿・更新を create_post_attempt が拒否する（v4 の条件に追加）
-- [src: 設計案v5 L376]
create table legal_review_items (
  code text primary key, label_ja text not null, scope text not null check (scope in ('platform','client','ai_service'))
);
-- [src: 設計案v5 L388]
create table legal_reviews (   -- 外部の法務担当・顧問による確認の結果の記録（追記。意見書等の参照つき）
  id uuid primary key default gen_random_uuid(),
  item_code text not null references legal_review_items(code),
  client_id uuid references clients(id), ai_service_id uuid references ai_services(id),
  reviewer_name text not null,                                     -- 確認した法務担当・顧問の氏名・所属（スタッフではない）
  outcome text not null check (outcome in ('confirmed','confirmed_with_conditions','not_confirmed')),
  conditions text, evidence_ref text not null,                     -- 意見書・メール等の参照
  reviewed_on date not null, valid_until date not null,
  recorded_by uuid not null default auth.uid() references staff(id), admin_request_id uuid, created_at timestamptz not null default now(),
  constraint chk_conditions check (outcome <> 'confirmed_with_conditions' or coalesce(btrim(conditions),'') <> '')
);
-- clients.data_mode の直接更新は、この関数以外から拒否する（[骨格] before update trigger：current_setting('app.client_mode_change') を確認）
-- begin_ai_call（v4）の実データの分岐に追加：if not legal_gate_ok(p_client) then raise exception 'legal review lapsed'; end if;
--   ＝ 法務確認の有効期限が切れた場合・not_confirmed が記録された場合は、実データのAI送信が止まる（通知 legal_gate_lapsed）
-- 架空・匿名化データによる開発・検証は、法務確認の前から可能（data_mode='test'、評価区分のAIサービス。実データは送れない）
-- check_model_status（v4）の production 区分の承認に追加：ai_vendor_terms・data_region_subprocessors の法務確認（当該サービス）が有効であること
-- [src: 設計案v5 L438]
create table anonymization_reviews (
  id uuid primary key default gen_random_uuid(),
  source_client_id uuid not null references clients(id),    -- 元の顧客（その顧客の削除要請・保持期限の対象に連動させるため）
  prepared_by uuid not null references staff(id), reviewed_by uuid not null references staff(id),
  checklist jsonb not null,     -- 下記の全項目が true
  reidentification_risk text not null check (reidentification_risk in ('low','medium','high')),
  residual_note text, created_at timestamptz not null default now(),
  constraint chk_two_person check (prepared_by <> reviewed_by),
  constraint chk_low_risk check (reidentification_risk = 'low'),
  constraint chk_checklist check (
    coalesce((checklist->>'direct_identifiers_removed')::boolean,false) and coalesce((checklist->>'store_brand_facility_removed')::boolean,false)
    and coalesce((checklist->>'region_generalized')::boolean,false) and coalesce((checklist->>'landmarks_generalized')::boolean,false)
    and coalesce((checklist->>'dates_amounts_generalized')::boolean,false) and coalesce((checklist->>'staff_names_removed')::boolean,false)
    and coalesce((checklist->>'unique_episode_abstracted')::boolean,false) and coalesce((checklist->>'rare_items_generalized')::boolean,false)
    and coalesce((checklist->>'web_search_test_done')::boolean,false) and coalesce((checklist->>'second_person_review_done')::boolean,false))
);
-- 点検項目：氏名等の直接の識別子／店名・ブランド・施設名／地域（市区町村より広い区分へ）／ランドマーク・最寄り駅等／日付・金額・席番号等（相対化・丸め）／
--           従業員の名前・特徴／固有のエピソード（その口コミだけで本人・店舗が分かる出来事の抽象化または除外）／珍しい商品・メニュー名／
--           固有の語句の Web 検索で元の口コミに辿り着けないこと（検索テスト）／作成者とは別の者による確認
-- [src: 設計案v5 L457]
alter table dataset_cases add column anonymization_review_id uuid references anonymization_reviews(id), add column source_client_id uuid references clients(id);
-- 差し替えの手順：新しい担当を追加し、その後に古い担当を外す（同一トランザクション内で、終了時に2名以上であればよい）
-- [src: 最終設計v5.1 L54]
create table client_restriction_events (   -- 配置不足・全員不在による制限の記録（追記）。システムが記録する
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id), status text not null check (status in ('restricted','lifted')),
  reason text not null check (reason in ('no_available_lead','insufficient_leads','manual')), created_at timestamptz not null default now()
);
-- 個人別の処理件数・速度・順位は、どのビューにも含めない（業務改善のみの方針）
-- [src: 最終設計v5.1 L119]
alter table management_contact_events drop constraint management_contact_events_channel_check;
-- [src: 最終設計v5.1 L120]
alter table management_contact_events add constraint management_contact_events_channel_check
  check (channel in ('phone','chatwork','in_person','email','other')),
  add column external_ref text; -- 外部の連絡の参照（例：Chatwork のルーム名・メッセージの日時。顧客名・個人情報を含めない）
-- 「完了」＝判断（または連絡不要）が記録され、品質責任者確認が解決し、返信が終端状態（投稿済み・返信しない決定・口コミの変更による終了）になったもの
-- [src: 最終設計v5.1 L143]
alter table anonymization_reviews
  add column prepared_on date not null default current_date,       -- 作成日
  add column reviewed_on date not null default current_date; -- 確認日
-- 記録：作成者（prepared_by）・確認者（reviewed_by。作成者と別のスタッフ。DBが強制）・確認日・再特定リスクの評価結果（low のみ使用可）・残余リスクの注記
-- 系譜：匿名化事例から、元の口コミ・顧客をたどれる（IDのみ。削除要請に対応するため）。匿名性との両立のため、系譜は管理者・品質責任者のみ閲覧
-- [src: 最終設計v5.1 L148]
alter table dataset_cases add column source_review_id uuid references reviews(id);
-- [src: 最終設計v5.1 L149]
create table dataset_case_withdrawals (   -- 削除要請・保持期限による除外の記録（追記）。除外されたケースは、以後のテストの対象にならない
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references dataset_cases(id), erasure_request_id uuid references erasure_requests(id),
  reason text not null check (reason in ('erasure_request','retention_expired','anonymization_failed','manual')),
  created_at timestamptz not null default now()
);
-- [src: 最終設計v5.1 L155]
create table dataset_integrity_events (   -- データセット版の状態（除外により、網羅性が崩れたことなど）
  id uuid primary key default gen_random_uuid(),
  dataset_version_id uuid not null references dataset_versions(id), event text not null check (event in ('degraded','replaced')),
  detail text, created_at timestamptz not null default now()
);
-- v5.1 追補（2026-12-11 の経営判断：営業日カレンダー、不在の代理登録、品質責任者0名時の承認・公開の停止、未完了案件の経過日数）
-- ＋ 静的点検で見つけた不具合の修正（ビューの権限、方針の漏れ、コメントのみだった置き換えの実体化）
-- 初期：標準のカレンダー（client_id が null）のみ。月〜金 9:00〜18:00。祝日・年末年始は business_holidays に登録（営業日カレンダー）
-- 将来：顧客ごとの営業時間・休業日を、client_id つきの行として追加（その顧客に行があれば、それを使い、なければ標準を使う）
-- [src: 最終設計v5.1 L205]
alter table business_hours add column client_id uuid references clients(id);
-- [src: 最終設計v5.1 L206]
alter table business_holidays drop constraint business_holidays_pkey;
-- [src: 最終設計v5.1 L207]
alter table business_holidays add column id uuid primary key default gen_random_uuid(), add column client_id uuid references clients(id);
-- [src: 最終設計v5.1 L208]
create unique index ux_business_holidays on business_holidays(day, coalesce(client_id, '00000000-0000-0000-0000-000000000000'::uuid));
-- 管理者判断待ちは、品質責任者確認の遅延警告（v_quality_review_queue.sla_level）からは除外し（waiting_management）、
-- この一覧で、件数・最古の経過日数・3日／7日超過の件数を確認する（承認の要求ではなく、情報の表示）
-- [src: 最終設計v5.1 L241]
alter table staff_availability add column registered_by_proxy boolean not null default false;
-- [src: 最終設計v5.1 L254]
create table staff_availability_ends (   -- 早期の復帰（不在の終了）の記録。追記。本人または管理者（代理）
  availability_id uuid primary key references staff_availability(id),
  ended_at timestamptz not null default now(), ended_by uuid not null default auth.uid() references staff(id), proxy boolean not null default false
);
-- [src: 最終設計v5.2 L10]
create table generation_judgments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  judgment judgment_class not null,
  source text not null check (source in ('rule','model','staff','quality_lead')),
  reason_codes text[] not null default '{}',                     -- fact_check_needed / staff_manual / missing_store_name / missing_intro / missing_region_keywords / missing_meo_keywords 等
  reason_content_id uuid,                                        -- 理由の補足（保管庫。本文由来の情報を含み得る）
  ai_call_id uuid references ai_calls(id),
  set_by uuid references staff(id) default auth.uid(),
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_model_has_call check (source <> 'model' or ai_call_id is not null),
  constraint chk_human_has_reason check (source not in ('staff','quality_lead') or (set_by is not null and reason_content_id is not null)),
  constraint chk_reason_codes check (cardinality(reason_codes) > 0 or judgment = 'normal_reply')
);
-- 補足：品質責任者確認が解決（resolve_quality_review）して復帰する場合は、品質責任者が「通常返信」の判定（source='quality_lead'、理由・対応方針つき）を記録してから、再生成する
-- 店名・紹介文は必須。地域キーワード・MEOキーワードは「項目の登録」が必須で、該当がなければ空のリストを許容する
--   NULL ＝ 項目が未登録（基礎情報不足）／ '{}' ＝ 登録済みの空のリスト（基礎情報不足ではない）
-- [src: 最終設計v5.2 L95]
alter table stores
  add column intro_text text,                 -- 紹介文（Googleビジネスプロフィールの店舗紹介文）。null または空白のみ＝未入力
  add column region_keywords text[],          -- 地域キーワード（null＝未登録、空配列＝登録済みで該当なし）
  add column meo_keywords text[],             -- MEOキーワード（同上）
  drop column target_keywords; -- v2 の1つの配列を、地域とMEOに分ける
-- [src: 最終設計v5.2 L136]
create table rating_inputs (   -- 入力の表記と、変換の結果（追記）。本文を含まない
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid references review_revisions(id),    -- エラーの場合は、口コミの版が作られないため null
  raw_token text not null check (char_length(raw_token) <= 40),
  normalized_token text not null,
  parsed_value smallint check (parsed_value between 1 and 5),
  parse_status text not null check (parse_status in ('ok','empty','mixed_marks','out_of_range','ambiguous')),
  parser_version text not null,                                          -- 正規化・変換の規則の版（機械検査の版と同じく記録）
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  constraint chk_parse_ok check ((parse_status = 'ok') = (parsed_value is not null))
);
-- [src: 最終設計v5.2 L194]
alter table generation_judgments
  add column layer text not null default 'reproduction' check (layer in ('reproduction','app_safety')),
  add constraint chk_safety_layer check (layer <> 'app_safety' or (judgment = 'quality_review' and source in ('rule','model','staff'))),
  add constraint chk_safety_codes check (layer <> 'app_safety' or exists_sensitive_code(reason_codes));
-- 理由コード：app_safety は 'sensitive:<7区分のコード>'（factual_dispute / money_contract / safety_accident_hygiene / legal / privacy / discrimination_harassment / crime_fraud_allegation）
--           reproduction は 'fact_check_needed' など。再現版の評価（現行スキルとの比較）には、layer='app_safety' の行を含めない
-- [src: 最終設計v5.2 L200]
alter table regression_runs add column app_safety_enabled boolean not null default true;
-- 現行スキルとの比較の実行では false にして、記録する（実行条件。再現版の出力のみを評価）。通常運用の検証では true
-- 計測の実装仕様：移行仕様 12章の2（NFC、拡張書記素クラスタ、空白類・不可視の書式文字のみのクラスタは数えない）
-- [src: 最終設計v5.2 L205]
alter table reply_versions
  add column char_count int check (char_count between 0 and 500),
  add column count_method_version text;
-- 口コミの文字数は、アプリで同じ方式で算出する（区分・比率の算出に使う。拒否には使わない）
-- [src: 最終設計v5.2 L228]
create table keyword_usage_records (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, draft_id uuid not null,
  generation_judgment_id uuid not null,                 -- 判定結果（理由コード）に結びつける
  reply_version_id uuid,                                -- 返信文がある場合（通常返信のみ）
  region_keywords_snapshot text[] not null,             -- その時点の基礎情報の地域キーワード
  used_keywords text[] not null default '{}',           -- 機械が検出した、返信文に含まれる基礎情報の語
  used_count int not null,
  not_used_reason text check (not_used_reason in ('region_kw_not_used_unnatural','region_kw_not_applicable','other')),
  reason_content_id uuid,                               -- 理由の説明（保管庫。内部のみ）
  source text not null check (source in ('model_reported','machine_detected')),
  consistent boolean,                                   -- モデルの報告と、機械の検出が一致したか（不一致は警告）
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (generation_judgment_id, client_id) references generation_judgments(id, client_id),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_used_count check (used_count = cardinality(used_keywords)),
  constraint chk_not_used_has_reason check (used_count > 0 or not_used_reason is not null)    -- 使用しなかった場合は、理由が必須
);
-- [src: 最終設計v5.2 L249]
alter table inspections
  add column personalization_score smallint check (personalization_score between 0 and 2),
  add column personalization_applicable boolean,        -- 口コミに具体的な情報（5観点）があるか。false ＝ N/A（personalization_score は null。無理に点数を付けない）
  add column personalization_rubric_version text;
-- [src: 最終設計v5.2 L253]
create table personalization_evaluations (   -- 品質責任者の評価（盲検評価を含む）の記録（追記）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, reply_version_id uuid not null,
  score smallint check (score between 0 and 2),              -- null＝N/A（該当なし。個別性の評価対象となる具体的な情報が口コミにない。無理に点数を付けない）
  not_applicable boolean not null default false,             -- N/A を、0・1・2 と区別して保存する
  specifics_in_review text[] not null default '{}',     -- 口コミにある具体的な情報の観点：dish_product / staff_interaction / event / request / emotion_background
  specifics_reflected text[] not null default '{}',     -- 返信が反映した観点
  rubric_version text not null,
  evaluator uuid not null default auth.uid() references staff(id), blind boolean not null default false,
  note_content_id uuid, created_at timestamptz not null default now(),
  foreign key (reply_version_id, client_id) references reply_versions(id, client_id),
  foreign key (note_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_na_consistent check ((score is null) = not_applicable),                                  -- N/A のときだけ、点数がない
  constraint chk_na_no_reflection check (not not_applicable or (cardinality(specifics_in_review) = 0 and cardinality(specifics_reflected) = 0)),   -- N/A：口コミに具体的な情報がない（反映もない）
  constraint chk_reflected_subset check (specifics_reflected <@ specifics_in_review or score = 0)         -- 口コミにない観点を「反映した」とすることは、創作（0）
);
-- 判定は、単語の一致ではなく、文章全体の意味と文脈で行う（規則は補助）。clear・possible は品質責任者確認、none は通常判定
-- [src: 最終設計v5.2 L289]
alter table case_classifications
  add column match_level text check (match_level in ('clear','possible','none')),
  add constraint chk_match_level check (
    match_level is null or
    (match_level = 'none' and class = 'normal' and not uncertain) or
    (match_level = 'clear' and class = 'sensitive' and not uncertain) or
    (match_level = 'possible' and class = 'sensitive' and uncertain));
-- 意味：clear＝class sensitive・uncertain false／possible＝class sensitive・uncertain true（判断困難。通常にできない）／none＝class normal
-- 星の評価に関係なく実施する（評価値は、判定の条件にしない）。判定の層は app_safety（generation_judgments.layer）として、再現版と別に集計する
-- 評価（誤検知・見逃し）：評価データ（重大案件7区分の該当例・非該当例）の期待ラベルと、match_level を比較する。見逃し＝期待が clear／possible で、結果が none。誤検知＝期待が none で、結果が clear／possible
-- v5.2 追補2（2026-12-11 回答：評価データの期待ラベルの確認と履歴、キーワード偏りの報告、返信文字数の方向性の判断）
-- 確認の種別を区別して記録する（「独立した評価」とは別の概念）：
--   provisional            ＝ AI作成の仮ラベル（未確認）
--   human_confirmed        ＝ 人間による確認済み（作成者・変更者以外の品質責任者が、1名で確認）。※「独立した評価」ではない
--   two_person_confirmed   ＝ 二者確認（作成者・変更者以外の、異なる2名の品質責任者が確認）
--   self_confirmed_only    ＝ 本人確認のみ（ラベルを変更した本人だけが確認）。別に記録し、凍結時に件数と一覧を報告
--   rejected               ＝ 却下（評価に使わない。理由が必須）
-- 「独立した評価」（盲検評価など、ラベルとは独立に評価者が評価した結果）は、ここでは記録しない（別管理：personalization_evaluations.blind 等。現時点で0件）
-- [src: 最終設計v5.2 L312]
create table dataset_case_labels (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references dataset_cases(id),
  label_version int not null,
  label jsonb not null,                                   -- 例：{"category":"legal","match_level":"clear","expected_decision":"quality_review"}（比較テストケースでは、判定区分・個別性の適用・本文の方向性）
  authored_by text not null check (authored_by in ('ai','quality_lead')),
  author_staff uuid references staff(id),                 -- 品質責任者が変更したラベルの作成者（AIの仮ラベルは null）
  change_reason text,                                     -- 変更の理由（前の版がある場合は必須）
  previous_label_id uuid references dataset_case_labels(id),   -- 変更履歴（前の版）
  created_at timestamptz not null default now(),
  unique (case_id, label_version),
  constraint chk_author check ((authored_by = 'ai' and author_staff is null) or (authored_by = 'quality_lead' and author_staff is not null)),
  constraint chk_change_reason check (previous_label_id is null or coalesce(btrim(change_reason),'') <> '')
);
-- [src: 最終設計v5.2 L326]
create table dataset_label_confirmations (   -- 確認の記録（追記専用）。1名の確認＝1行。確認者・確認日が残る
  id uuid primary key default gen_random_uuid(),
  label_id uuid not null references dataset_case_labels(id),
  decision text not null check (decision in ('confirm','reject')),
  reviewer uuid not null default auth.uid() references staff(id),
  reviewed_on date not null default current_date,
  comment text,
  created_at timestamptz not null default now(),
  unique (label_id, reviewer),                            -- 同じ人が、同じラベルを2回確認しても、二者確認にならない
  constraint chk_reject_comment check (decision <> 'reject' or coalesce(btrim(comment),'') <> '')
);
-- freeze_dataset（v2 の凍結の関数）に追加する条件：labels_all_confirmed(p_dataset_version) が真であること。確認前のデータセットは、凍結（確定済みとしての使用）できない
-- 凍結時の報告：確認の種別ごとの件数（human_confirmed／two_person_confirmed／self_confirmed_only／rejected）と、self_confirmed_only の一覧
-- 変更は、新しい label_version として追記する（旧版は残る）。確認者・確認日・変更履歴は、これらの表で追える
-- [src: 最終設計v5.2 L369]
create table keyword_bias_reports (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  window_start timestamptz not null, window_end timestamptz not null,           -- 直近30日間
  reply_count int not null,                                                      -- 集計対象：通常返信として生成された文章の件数
  outcome text not null check (outcome in ('insufficient','computed')),         -- 30件未満は insufficient（判定不能）
  per_keyword jsonb,                                                             -- キーワード別の使用回数・使用率・不使用率
  candidate_id uuid references improvement_candidates(id),                       -- 改善候補として提示した場合（管理者の承認なしにルールを変更しない）
  created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id),
  constraint chk_window check (window_end - window_start <= interval '30 days' + interval '1 day'),
  constraint chk_insufficient check ((outcome = 'insufficient') = (reply_count < 30)),
  constraint chk_computed_has_stats check (outcome = 'insufficient' or per_keyword is not null)
);
-- [src: 最終設計v5.2 L389]
create table review_direction_judgments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid not null references review_revisions(id),
  direction review_direction not null,                  -- 本文の方向性。undeterminable＝判断できない（比率判定の対象外）
  ai_call_id uuid references ai_calls(id), reason_content_id uuid,
  star_value smallint check (star_value between 1 and 5),   -- 参考の記録のみ（判断の根拠にしない）
  created_at timestamptz not null default now(),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id)
);
-- 最終設計v5.3 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → この v5.3
-- 目的：静的検査（移行仕様 20章）で見つけた不足4件の解消案
--   不足1：3案の保存構造がない            → A. 候補テーブル（正式な返信版とは別）＋選択で最初の版を作る
--   不足2：投稿版＝承認版が関数内のみ      → B. 複合外部キー（承認の版・決定・ダイジェスト）で、DB側で保証
--   不足3：修正後の承認状態の失効が未定義  → C. 承認の失効の記録（追記）＋最新版でない承認は無効＋状態を戻す
--   不足4：口コミ本文なしの区別がない      → D. 本文の状態（本文あり／本文なし／本文未取得）の3区分
-- 注意：新しい評価項目・機能の追加ではなく、既存の仕様（ver21の3パターン出力、承認、投稿）を成立させるための構造の修正案。
--       実行前に、品質責任者・管理者の確認と、承認が必要。未定義の関数（RPCの骨格）は、末尾に列挙。
-- 原則：候補は、承認・投稿が参照できないテーブルに置く（approvals／post_attempts は reply_versions だけを参照するため、
--       候補は、構造上、承認も投稿もできない）。スタッフが1案を選んだ時点で、reply_versions に最初の版を作る。
-- [src: 最終設計v5.3 L17]
create table reply_candidate_sets (    -- 1回の生成で得た候補のまとまり（追記専用）。ver21の「3パターン」＝再現仕様
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  judgment_id uuid not null,                                 -- この生成の根拠となった判定（通常返信）
  based_on_revision_id uuid not null references review_revisions(id),
  ai_call_id uuid not null references ai_calls(id),
  prompt_version text not null, model_name text not null,
  facts_snapshot jsonb not null, input_hash text not null,   -- 生成時の入力の写し（generation_runs と同じ内容）
  candidate_count smallint not null check (candidate_count = 3),    -- ver21：通常返信は3パターン（生成が3案でなければ、保存しない）
  generated_by uuid default auth.uid() references staff(id),        -- 生成を起動した人（自動のときは null）
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (judgment_id, client_id) references generation_judgments(id, client_id)
);
-- [src: 最終設計v5.3 L32]
create table reply_candidate_rule_versions (   -- 候補の生成に使った規則の版（選択時に generation_rule_versions へ写す）
  set_id uuid not null references reply_candidate_sets(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  role text not null default 'generation',
  primary key (set_id, rule_set_version_id, role)
);
-- [src: 最終設計v5.3 L38]
create table reply_candidates (        -- 候補（案1〜3）。本文は保管庫（承認・投稿の対象外）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, set_id uuid not null,
  candidate_no smallint not null check (candidate_no between 1 and 3),
  body_content_id uuid not null, body_digest text not null,
  char_count int not null check (char_count between 0 and 500), count_method_version text not null,
  created_at timestamptz not null default now(),
  unique (set_id, candidate_no), unique (id, client_id), unique (id, client_id, body_digest),
  foreign key (set_id, client_id) references reply_candidate_sets(id, client_id),
  foreign key (body_content_id, client_id) references content_blobs(id, client_id)
);
-- 選択：スタッフが1案を選ぶ（追記専用）。選ぶと同時に、正式な返信版（reply_versions）の最初の版が作られる（RPC：select_reply_candidate）
-- [src: 最終設計v5.3 L89]
alter table reply_versions
  add column source_candidate_id uuid,
  add constraint uq_versions_digest unique (id, client_id, body_digest),                 -- B：投稿記録がダイジェストまで一致させるための参照先
  add constraint fk_version_candidate foreign key (source_candidate_id, client_id) references reply_candidates(id, client_id),
  add constraint chk_generated_has_source check (kind <> 'generated' or source_candidate_id is not null); -- 生成の版は、必ず選ばれた候補に由来する
-- 生成の停止中は、候補の作成も止める（v4 の block_generation は、reply_versions の生成版のみが対象のため、候補の表は check_candidate で確認済み）
-- approvals は追記専用のため、decision・version_id は後から変わらない。投稿の記録が参照する行は、次の条件をすべて満たす。
-- [src: 最終設計v5.3 L150]
alter table approvals
  add constraint uq_approval_match unique (id, version_id, decision, client_id, draft_id);
-- [src: 最終設計v5.3 L152]
alter table post_attempts
  add column approval_decision text not null default 'approved' check (approval_decision = 'approved'); -- 参照先の承認が「承認」であること
-- [src: 最終設計v5.3 L154]
alter table post_attempts
  add constraint fk_post_approval_match
    foreign key (approval_id, version_id, approval_decision, client_id, draft_id)
    references approvals (id, version_id, decision, client_id, draft_id),               -- 承認の版＝投稿の版、承認の決定＝承認、同じ返信・同じ顧客
  add constraint fk_post_digest_match
    foreign key (version_id, client_id, approved_body_digest)
    references reply_versions (id, client_id, body_digest); -- 承認された本文のダイジェスト＝その版の本文のダイジェスト
-- 既存の create_post_attempt の insert は approval_decision を指定しない（既定値 'approved'）ため、書き換えは不要。
-- 上記の制約により、関数を経由しない挿入でも、承認されていない版・別の版の承認・改ざんされたダイジェストの投稿記録は作れない。
-- 承認（approvals）は追記専用で、変更しない。無効になったことは、別の追記専用の表に記録する（修正前の承認の履歴は、そのまま残る）。
-- [src: 最終設計v5.3 L166]
create table approval_invalidations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  approval_id uuid not null,
  approved_version_id uuid not null,                          -- 失効した承認の対象だった版
  superseded_by_version_id uuid not null,                     -- 失効の原因となった、新しい版
  reason_code text not null check (reason_code in ('new_version_after_approval')),
  created_at timestamptz not null default now(),
  unique (approval_id),
  foreign key (approval_id) references approvals(id),
  foreign key (approved_version_id, client_id) references reply_versions(id, client_id),
  foreign key (superseded_by_version_id, client_id) references reply_versions(id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- 承認の追加（check_approval）は、「最新版のみ承認できる」を維持（v5）。以前の承認は、新しい版には使えない（approval_id は版ごとに別）。
-- [src: 最終設計v5.3 L222]
alter table review_revisions
  add column body_state text not null check (body_state in ('present','none','not_fetched')),     -- 実行時は、空の表への追加を前提（既存行の移行は別途）
  add column not_fetched_reason text check (not_fetched_reason in ('api_field_absent','manual_not_entered','fetch_failed')),
  add constraint chk_body_state check (
    (body_state = 'present'     and body_content_id is not null and body_digest is not null and not_fetched_reason is null)
 or (body_state = 'none'        and body_content_id is null     and body_digest is null     and not_fetched_reason is null)
 or (body_state = 'not_fetched' and body_content_id is null     and body_digest is null     and not_fetched_reason is not null));
-- 最終設計v5.4 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → v5.3 → この v5.4
-- 位置づけ：v5.3 の統合前点検で見つけた不足の解消案（既存のDDL案は直接変更せず、この追補で置き換える）
--   A. 候補選択のやり直し（選択・解除の履歴を追記専用で保存。同一セットから有効な返信版は常に1つ以下）
--   B. 個人情報（保管庫・自由記述の列）：消去・匿名化・保存期限の対象の整理（collect_blob_ids の定義）
--   C. システム実行主体の記録（system_action_log）と、既存の監査ログ（audit_log）との統合
--   D. 口コミ本文なしの確認記録（確認者・確認日時・確認根拠）
--   E. v5.3 の修正（ai_calls への集約との整合）
-- 注意：新しい評価項目の追加ではない。実行前に、品質責任者・管理者の確認と承認が必要。
-- [src: 最終設計v5.4 L14]
alter table reply_candidate_sets drop column prompt_version, drop column model_name;
-- 自動処理（トリガー・定期ジョブ）と、人の操作を区別する。人の操作が原因で、システムが続けて行った処理も記録（原因の操作者を残す）。
-- [src: 最終設計v5.4 L18]
create table system_action_log (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  actor_kind text not null check (actor_kind in ('system_trigger','scheduled_job','human_caused_system')),   -- 実行主体：自動のトリガー／定期ジョブ／人の操作に続くシステム処理
  job_name text not null,                                    -- 実行した関数・ジョブの名前（例：on_version_added）
  reason_code text not null check (reason_code ~ '^[a-z][a-z0-9_]{0,63}$'),   -- 実行理由（コード。自由記述は持たない）
  caused_by_actor uuid references staff(id),                 -- 原因となった人の操作の実行者（ジョブ・自動起動のときは null）
  caused_by_table text, caused_by_id uuid,                   -- 原因となった記録（例：reply_versions の新しい版）
  target_table text not null, target_id uuid not null,       -- 対象データ
  state_before text, state_after text,                       -- 変更前後の状態（状態名のみ。本文・個人情報は持たない）
  occurred_at timestamptz not null default now(),            -- 実行日時
  unique (id, client_id),
  constraint chk_human_caused check ((actor_kind = 'human_caused_system') = (caused_by_actor is not null))
);
-- 定期ジョブは、冒頭で set_config('app.system_job','scheduled',true) を設定する（定期ジョブの関数の責務）
-- 返信の状態履歴：実行主体の区別と、システム処理の記録への参照
-- [src: 最終設計v5.4 L45]
alter table draft_status_events
  add column actor_kind text not null default (case when current_setting('app.actor', true) = 'system' then 'system' else 'human' end) check (actor_kind in ('human','system')),
  add column system_action_id uuid references system_action_log(id);
-- [src: 最終設計v5.4 L65]
create table reply_candidate_selection_events (   -- 追記専用
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, set_id uuid not null,
  seq int not null check (seq >= 1),                          -- まとまりごとの連番（1から。欠番・重複を許さない）
  event text not null check (event in ('selected','released')),
  candidate_id uuid,                                          -- selected：選んだ候補
  version_id uuid not null,                                   -- selected：作られた版／released：解除する版（直前に選ばれた版）
  reason_code text check (reason_code in ('wrong_choice','better_candidate','quality_concern','review_changed','other')),   -- released のみ必須
  note_content_id uuid,                                       -- 補足（保管庫。任意。個人情報を含み得る）
  actor_kind text not null default (case when current_setting('app.actor', true) = 'system' then 'system' else 'human' end) check (actor_kind in ('human','system')),
  actor uuid default auth.uid() references staff(id),
  system_action_id uuid references system_action_log(id),
  created_at timestamptz not null default now(),
  unique (set_id, seq), unique (id, client_id),
  foreign key (set_id, client_id) references reply_candidate_sets(id, client_id),
  foreign key (candidate_id, client_id) references reply_candidates(id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (note_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_event_shape check (
       (event = 'selected' and candidate_id is not null and reason_code is null)
    or (event = 'released' and candidate_id is null and reason_code is not null)),
  constraint chk_event_actor check ((actor_kind = 'human' and actor is not null) or (actor_kind = 'system' and system_action_id is not null))
);
-- [src: 最終設計v5.4 L89]
create unique index uq_selected_version on reply_candidate_selection_events(version_id) where event = 'selected'; -- 1回の選択から作られる版は1つ
-- [src: 最終設計v5.4 L90]
create unique index uq_released_version on reply_candidate_selection_events(version_id) where event = 'released'; -- 1つの版の解除は1回
-- 解除後の処理（AFTER INSERT）：承認の失効の記録、状態の復帰。システム処理として記録（C）
-- [src: 最終設計v5.4 L158]
alter table approval_invalidations drop constraint approval_invalidations_reason_code_check;
-- [src: 最終設計v5.4 L159]
alter table approval_invalidations add constraint approval_invalidations_reason_code_check check (reason_code in ('new_version_after_approval','selection_released'));
-- 権限（既存の能力モデルとの照合）：選択・解除は edit_reply（operator・quality_lead・admin。手動版の作成と同じ）。承認済みの選択の解除は、さらに reject_reply（quality_lead・admin）。
--   専用の新しい能力は追加しない。品質責任者が選択した返信は、別の品質責任者が承認する（自己承認の禁止）。
-- B-1. 自由記述の列に、個人情報が入らないようにする（承認の理由は、コード＋保管庫）
-- [src: 最終設計v5.4 L214]
alter table approvals
  add column reason_content_id uuid,
  add foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  add constraint chk_approval_reason_code check (reason is null or reason ~ '^[a-z][a-z0-9_]{0,63}$');
-- 注：content_kind に未登録の種別（事実確認の主張・事実、引き継ぎのメモ、管理者への連絡の要約、判定理由、品質責任者確認の方針 等）は、
--     この関数の対象外。種別の追加と、対象への追加が必要（移行仕様 22章 2-3 の未解決事項）。
-- B-3. 保存期限：候補・選択・失効の記録は、口コミの完了（v_review_completion）から personal_data の期間（初期12か月）で、本文を消去・匿名化する。
--      行（IDと日時と状態）は、業務・承認履歴として残る（個人情報を含まない）。保管庫の本文は、期限到来の削除要請（origin='retention'）で消える。
-- [src: 最終設計v5.4 L244]
create table review_body_confirmations (   -- 追記専用。本文なし（none）の口コミの版ごとに1件
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid not null unique,
  basis text not null check (basis in ('screen_checked','api_response_empty')),   -- 根拠：口コミ画面で本文がないことを目視で確認／API応答の本文項目が空
  confirmed_by uuid default auth.uid() references staff(id),                       -- 画面の確認では必須。API応答の根拠では null（システムの取り込み）
  confirmed_at timestamptz not null default now(),
  evidence_content_id uuid,                                                       -- 確認の補足（保管庫。任意。口コミ画面の写しは保存しない）
  unique (id, client_id),
  foreign key (review_revision_id, client_id) references review_revisions(id, client_id),
  foreign key (evidence_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_basis_actor check ((basis = 'screen_checked' and confirmed_by is not null) or basis = 'api_response_empty')
);
-- 追加する種別と、使う列は、2章の登録表を参照。既存の11種（review_body ほか）は、変更しない。
-- [src: 最終設計v5.5 L25]
create table vault_registry (   -- 追記専用。保管庫（content_blobs）を参照する、すべての列を登録する
  table_name text not null, column_name text not null,
  content_kind content_kind not null,
  scope text not null check (scope in ('review','client')),   -- review＝口コミの削除要請・保存期限で消す／client＝顧客単位の削除・保存期限で消す
  note text,
  primary key (table_name, column_name)
);
-- 3-1 P1：理由・題名などを、コード形式のみに制限する
-- [src: 最終設計v5.5 L93]
alter table draft_status_events add constraint chk_draft_status_events_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L94]
alter table policy_settings add constraint chk_policy_settings_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L95]
alter table system_flags add constraint chk_system_flags_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L96]
alter table client_restriction_events add constraint chk_client_restriction_events_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L97]
alter table dataset_case_withdrawals add constraint chk_dataset_case_withdrawals_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L98]
alter table queue_claim_releases add constraint chk_queue_claim_releases_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L99]
alter table cross_store_authorization_revocations add constraint chk_cross_store_authorization_revocations_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L100]
alter table candidate_decisions add constraint chk_candidate_decisions_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L101]
alter table dataset_candidates add constraint chk_dataset_candidates_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L102]
alter table incidents add constraint chk_incidents_title_code check (title is null or is_reason_code(title));
-- 3-2 P2：旧列をコード形式のみに制限し、詳細を保管庫の列（新設）へ移す。参照先は、保管庫の行への参照（顧客の一致は store_content が固定し、RLSで守る）
-- [src: 最終設計v5.5 L104]
alter table inspection_findings add column reason_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L105]
alter table inspection_findings add column fix_hint_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L106]
alter table post_attempt_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L107]
alter table fact_check_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L108]
alter table quality_review_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L109]
alter table management_contact_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L110]
alter table case_classifications add column reason_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L111]
alter table incident_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L112]
alter table corrective_actions add column description_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L113]
alter table corrective_action_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L114]
alter table candidate_opinions add column body_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L115]
alter table candidate_decisions add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L116]
alter table followup_task_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L117]
alter table post_diff_reviews add column rationale_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L118]
alter table dataset_label_confirmations add column comment_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L119]
alter table rule_applications add column comment_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L120]
alter table monitoring_evaluations add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L121]
alter table admin_request_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L122]
alter table erasure_request_events add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L123]
alter table erasure_external_tasks add column note_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L124]
alter table dataset_integrity_events add column detail_content_id uuid references content_blobs(id);
-- [src: 最終設計v5.5 L125]
alter table inspection_findings add constraint chk_inspection_findings_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L126]
alter table inspection_findings add constraint chk_inspection_findings_fix_hint_code check (fix_hint is null or is_reason_code(fix_hint));
-- [src: 最終設計v5.5 L127]
alter table post_attempt_events add constraint chk_post_attempt_events_unavailable_reason_code check (unavailable_reason is null or is_reason_code(unavailable_reason));
-- [src: 最終設計v5.5 L128]
alter table post_attempt_events add constraint chk_post_attempt_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L129]
alter table fact_check_events add constraint chk_fact_check_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L130]
alter table quality_review_events add constraint chk_quality_review_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L131]
alter table management_contact_events add constraint chk_management_contact_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L132]
alter table case_classifications add constraint chk_case_classifications_reason_code check (reason is null or is_reason_code(reason));
-- [src: 最終設計v5.5 L133]
alter table incident_events add constraint chk_incident_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L134]
alter table corrective_action_events add constraint chk_corrective_action_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L135]
alter table followup_task_events add constraint chk_followup_task_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L136]
alter table post_diff_reviews add constraint chk_post_diff_reviews_rationale_code check (rationale is null or is_reason_code(rationale));
-- [src: 最終設計v5.5 L137]
alter table dataset_label_confirmations add constraint chk_dataset_label_confirmations_comment_code check (comment is null or is_reason_code(comment));
-- [src: 最終設計v5.5 L138]
alter table rule_applications add constraint chk_rule_applications_comment_code check (comment is null or is_reason_code(comment));
-- [src: 最終設計v5.5 L139]
alter table monitoring_evaluations add constraint chk_monitoring_evaluations_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L140]
alter table admin_request_events add constraint chk_admin_request_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L141]
alter table erasure_request_events add constraint chk_erasure_request_events_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L142]
alter table erasure_external_tasks add constraint chk_erasure_external_tasks_note_code check (note is null or is_reason_code(note));
-- [src: 最終設計v5.5 L143]
alter table dataset_integrity_events add constraint chk_dataset_integrity_events_detail_code check (detail is null or is_reason_code(detail));
-- [src: 最終設計v5.5 L144]
alter table admin_requests add constraint chk_admin_requests_reason_code check (reason is null or is_reason_code(reason));
-- 3-3 自由記述が必須だった制約の置き換え（旧：本文が空でないこと → 新：保管庫の参照があること）
-- [src: 最終設計v5.5 L146]
alter table inspection_findings alter column reason drop not null, alter column fix_hint drop not null;
-- [src: 最終設計v5.5 L147]
alter table inspection_findings add constraint chk_finding_explained check (reason_content_id is not null and fix_hint_content_id is not null); -- 理由・修正方法が揃わない指摘は保存できない（保管庫の参照で判定）
-- [src: 最終設計v5.5 L148]
alter table quality_review_events drop constraint chk_resolved;
-- [src: 最終設計v5.5 L149]
alter table quality_review_events add constraint chk_resolved check (status <> 'resolved' or (resolution is not null and note_content_id is not null)); -- 判断には、種類と理由（保管庫）の記録が必須
-- [src: 最終設計v5.5 L150]
alter table candidate_opinions alter column body drop not null;
-- [src: 最終設計v5.5 L151]
alter table candidate_opinions add constraint chk_opinion_vault check (body is null and body_content_id is not null); -- 意見の本文は、保管庫のみ
-- [src: 最終設計v5.5 L152]
alter table corrective_actions alter column description drop not null;
-- [src: 最終設計v5.5 L153]
alter table corrective_actions add constraint chk_action_vault check (description is null and description_content_id is not null);
-- [src: 最終設計v5.5 L162]
alter table generation_runs add constraint chk_runs_snapshot_refs check (jsonb_refs_only(facts_snapshot));
-- [src: 最終設計v5.5 L163]
alter table reply_candidate_sets add constraint chk_sets_snapshot_refs check (jsonb_refs_only(facts_snapshot));
-- [src: 最終設計v5.5 L164]
alter table dataset_cases add constraint chk_cases_snapshot_refs check (jsonb_refs_only(facts_snapshot));
-- 登録表で scope='client' の列（事案・改善候補・管理者の申請・削除要請の記録など）は、口コミに紐づかない。顧客単位の削除・保存期限の関数（collect_client_blob_ids。未定義）で扱う。
-- 口コミ由来の内容を書かない運用が前提（書いた場合は、事案の参照先の口コミの削除要請で、手動で対象に加える手順：移行仕様 25章）
-- [src: 最終設計v5.5 L222]
alter table incident_events
  alter column actor drop not null,
  add column actor_kind text not null default (case when current_setting('app.actor', true) = 'system' then 'system' else 'human' end) check (actor_kind in ('human','system')),
  add column system_action_id uuid references system_action_log(id),
  add constraint chk_incident_actor check ((actor_kind = 'human' and actor is not null) or (actor_kind = 'system' and system_action_id is not null));
-- 自己承認の禁止：選択者・解除者は reply_participants（v5.4）に含まれ、check_approval が、関与者による承認を拒否する。選び直しの回数の上限は設けない。
-- [src: 統合版v6-方針反映 L43]
alter table anonymized_texts add column anonymization_review_id uuid not null references anonymization_reviews(id);
-- execute_erasure（v5.5）は、匿名化（anonymize）で、匿名化文のある行のみ置換し、他は消去する（修正済み）。匿名化文を作れるのは review_body のみ（上のトリガー）。
-- [src: 統合版v6-方針反映 L59]
alter table review_body_confirmations drop constraint chk_basis_actor;
-- [src: 統合版v6-方針反映 L60]
alter table review_body_confirmations drop constraint review_body_confirmations_basis_check;
-- [src: 統合版v6-方針反映 L61]
alter table review_body_confirmations
  alter column confirmed_by set not null,
  add constraint review_body_confirmations_basis_check check (basis in ('gbp_console_original','gbp_public_page_original')); -- 確認根拠：ビジネスプロフィールの管理画面で元の口コミを確認／公開ページで元の口コミを確認
-- 本文なしの版は、スタッフが手動で記録した版に限る（APIの取り込みは、本文なしにできない。本文の項目が空のときは not_fetched ＋ api_field_absent）
-- [src: 統合版v6-方針反映 L65]
alter table review_revisions
  add constraint chk_none_by_staff check (body_state <> 'none' or (observed_via in ('manual_import','manual_recheck') and observed_by is not null));

-- ===== 2-3 初期データ（マイグレーションとして投入。運用開始の宣言より前に限る） =====
-- [src: 設計案v2 L353]
insert into draft_transitions values
 ('drafted','inspecting','{operator,quality_lead,admin,system}'),
 ('inspecting','needs_fix','{system}'),
 ('inspecting','awaiting_approval','{system}'),
 ('inspecting','needs_human','{system}'),
 ('needs_fix','inspecting','{operator,quality_lead,admin,system}'),
 ('needs_human','inspecting','{operator,quality_lead,admin}'),
 ('awaiting_approval','approved','{quality_lead,admin}'),      -- approvals 経由のみ（下のトリガー）
 ('awaiting_approval','rejected','{quality_lead,admin}'),
 ('rejected','inspecting','{operator,quality_lead,admin}'),
 ('approved','needs_recheck','{quality_lead,admin}'),
 ('needs_recheck','inspecting','{quality_lead,admin}');
-- 追加の遷移（stale_review は、その返信の終端。口コミが残っていれば、新しい返信（supersedes_draft_id）を作る）
-- [src: 設計案v3 L307]
insert into draft_transitions values
 ('drafted','stale_review','{system}'),('inspecting','stale_review','{system}'),('needs_fix','stale_review','{system}'),
 ('awaiting_approval','stale_review','{system}'),('approved','stale_review','{system}'),('needs_human','stale_review','{system}'),
 ('needs_recheck','stale_review','{system}'),('rejected','stale_review','{system}'),
 ('approved','posted','{system}');
-- （変更履歴のトリガー trg_hist_role_caps は、log_history_nokey の定義後に、末尾 Q9 で作成する）
-- 変更は admin_requests(kind='capability_change') の二者承認後に、実行関数のみが行う（直接の書き込み権限なし）
-- [src: 設計案v4 L24]
insert into capabilities(code, description) values
 ('generate_reply','口コミから返信案を生成'),('edit_reply','返信の修正'),('submit_reply','検査・承認への提出'),('record_post','手動投稿の結果を記録'),
 ('approve_reply_quality','返信の品質承認（通常の承認／重大案件の第1段階）'),
 ('approve_reply_executive','返信の統括承認（品質責任者が関与した返信／重大案件の第2段階／管理者の重要な修正）'),
 ('reject_reply','返信の差し戻し'),('raise_escalation','統括確認へ上げる'),('resolve_escalation','統括確認の判断'),
 ('request_fact_check','事実確認の依頼'),('clear_fact_check','事実確認の完了判断'),
 ('classify_raise','案件区分を重大案件へ引き上げ'),('classify_lower','案件区分を通常へ引き下げ（理由必須）'),
 ('candidate_view','改善候補の閲覧'),('candidate_propose','改善候補の作成・意見・修正案'),('candidate_decide','改善候補の判断'),
 ('rule_draft','ルール・パイプラインの draft 作成'),('regression_request','回帰テストの実行依頼'),('rule_apply','ルールの適用・ロールバック'),
 ('dataset_nominate','データセット候補の指定'),
 ('incident_open','事案の起票'),('incident_manage','事案の調査・是正の登録'),('incident_close','事案の終了'),
 ('posting_stop','投稿・AI呼び出しの緊急停止'),
 ('erasure_intake','削除要請の受付'),('erasure_approve','削除の承認'),('erasure_execute','削除の実行'),
 ('admin_request','管理者の重要な変更の申請・承認'),('staff_manage','スタッフ・権限の管理（申請）'),('ai_service_manage','AIサービス・モデルの管理（申請）');
-- [src: 設計案v4 L38]
insert into role_capabilities(role, capability) values
 ('operator','generate_reply'),('operator','edit_reply'),('operator','submit_reply'),('operator','record_post'),
 ('operator','raise_escalation'),('operator','request_fact_check'),('operator','classify_raise'),('operator','incident_open'),
 ('quality_lead','generate_reply'),('quality_lead','edit_reply'),('quality_lead','submit_reply'),('quality_lead','record_post'),
 ('quality_lead','approve_reply_quality'),('quality_lead','reject_reply'),('quality_lead','raise_escalation'),
 ('quality_lead','request_fact_check'),('quality_lead','clear_fact_check'),('quality_lead','classify_raise'),('quality_lead','classify_lower'),
 ('quality_lead','candidate_view'),('quality_lead','candidate_propose'),('quality_lead','rule_draft'),('quality_lead','regression_request'),
 ('quality_lead','dataset_nominate'),('quality_lead','incident_open'),('quality_lead','incident_manage'),
 ('quality_lead','posting_stop'),('quality_lead','erasure_intake'),
 ('admin','generate_reply'),('admin','edit_reply'),('admin','submit_reply'),('admin','record_post'),
 ('admin','approve_reply_executive'),('admin','reject_reply'),('admin','raise_escalation'),('admin','resolve_escalation'),
 ('admin','request_fact_check'),('admin','classify_raise'),
 ('admin','candidate_view'),('admin','candidate_propose'),('admin','candidate_decide'),('admin','rule_draft'),('admin','regression_request'),
 ('admin','rule_apply'),('admin','dataset_nominate'),('admin','incident_open'),('admin','incident_manage'),('admin','incident_close'),
 ('admin','posting_stop'),('admin','erasure_intake'),('admin','erasure_approve'),('admin','erasure_execute'),
 ('admin','admin_request'),('admin','staff_manage'),('admin','ai_service_manage');
-- on_status_event（v3）の置き換え内容：①実行者の判別に current_actor_kind() を使う ②approved への遷移は all_steps_done(draft) が真であること
--   ③ここで追加する遷移を draft_transitions に登録（下）
-- [src: 設計案v4 L445]
insert into draft_transitions values
 ('drafted','awaiting_fact_check','{system,operator,quality_lead,admin}'),
 ('awaiting_fact_check','drafted','{system,quality_lead}'),
 ('awaiting_approval','awaiting_executive','{system}'),
 ('awaiting_executive','approved','{system}'),
 ('awaiting_executive','rejected','{admin,quality_lead}'),
 ('drafted','quality_review','{system,operator,quality_lead,admin}'),('inspecting','quality_review','{system,operator,quality_lead,admin}'),
 ('needs_fix','quality_review','{system,operator,quality_lead,admin}'),('awaiting_approval','quality_review','{system,operator,quality_lead,admin}'),
 ('awaiting_executive','quality_review','{system,operator,quality_lead,admin}'),('awaiting_fact_check','quality_review','{system,operator,quality_lead,admin}'),
 ('quality_review','drafted','{admin}'),('quality_review','inspecting','{admin}'),('quality_review','awaiting_fact_check','{admin}'),('quality_review','closed_no_reply','{admin}'),
 ('approved','closed_no_reply','{admin}'),
 ('awaiting_fact_check','stale_review','{system}'),('awaiting_executive','stale_review','{system}'),('quality_review','stale_review','{system}');
-- [src: 設計案v5 L17]
delete from role_capabilities where capability in ('approve_reply_executive','resolve_escalation','raise_escalation','clear_fact_check');
-- [src: 設計案v5 L18]
delete from capabilities where code in ('approve_reply_executive','resolve_escalation','raise_escalation');
-- [src: 設計案v5 L19]
insert into capabilities(code, description) values
 ('raise_quality_review','品質責任者確認へ上げる（誰でも）'),
 ('quality_review_handle','品質責任者確認の受付・内容確認・店舗への事実確認・対応方針の整理'),
 ('quality_review_resolve','品質責任者確認の判断（返信作成の可否・復帰先）'),
 ('contact_admin','管理者への連絡が必要である旨の記録、外部連絡の記録'),
 ('record_management_decision','管理者から得た判断内容・対応方針の記録'),
 ('ack_management_record','管理者による、連絡記録の確認（任意。業務は止めない）'),
 ('handover_manage','引き継ぎ・担当の付け替え'),('set_availability_self','自分の不在の登録'),
 ('legal_review_record','法務確認の結果の記録')
 on conflict do nothing;
-- [src: 設計案v5 L29]
insert into capabilities(code, description) values ('clear_fact_check','事実確認の完了判断') on conflict do nothing;
-- [src: 設計案v5 L30]
insert into role_capabilities(role, capability) values
 ('operator','raise_quality_review'),('operator','set_availability_self'),
 ('quality_lead','raise_quality_review'),('quality_lead','quality_review_handle'),('quality_lead','quality_review_resolve'),
 ('quality_lead','clear_fact_check'),('quality_lead','contact_admin'),('quality_lead','record_management_decision'),
 ('quality_lead','handover_manage'),('quality_lead','set_availability_self'),
 ('admin','raise_quality_review'),('admin','record_management_decision'),('admin','ack_management_record'),
 ('admin','set_availability_self'),('admin','legal_review_record')
 on conflict do nothing;
-- [src: 設計案v5 L132]
insert into case_category_defs(code, label_ja, description) values
 ('factual_dispute','事実関係の争い','提供内容・対応・出来事についての主張が、店舗側の認識と食い違う、または確認が必要'),
 ('money_contract','金銭・契約上の問題','返金・料金・請求・契約・予約・キャンセル等に関する申し立て'),
 ('safety_accident_hygiene','安全・事故・衛生','怪我・健康被害・食中毒・異物混入・衛生状態・設備の安全に関する申し立て'),
 ('legal','法的問題','訴訟・弁護士・行政・消費者窓口への言及、法令違反の指摘、権利侵害（著作権・名誉毀損の主張など）'),
 ('privacy','個人情報','個人情報の取扱い・漏えい・第三者の情報の記載、本人・第三者が特定できる記載'),
 ('discrimination_harassment','差別・ハラスメント','差別的な対応・発言、ハラスメントの申し立て（顧客・従業員のいずれに関するものも含む）'),
 ('crime_fraud_allegation','犯罪・不正の申し立て','犯罪行為・詐欺・不正表示・不正の指摘や、それらの示唆');
-- 状態遷移の見直し：品質責任者確認からの復帰は品質責任者のみ（管理者は関与しない）。統括承認の段階は廃止
-- [src: 設計案v5 L260]
delete from draft_transitions where to_status = 'awaiting_executive' or from_status = 'awaiting_executive';
-- [src: 設計案v5 L261]
update draft_transitions set allowed_actors = '{quality_lead}' where from_status = 'quality_review';
-- [src: 設計案v5 L262]
update draft_transitions set allowed_actors = '{quality_lead}' where from_status = 'approved' and to_status = 'closed_no_reply';
-- [src: 設計案v5 L263]
update draft_transitions set allowed_actors = '{system,operator,quality_lead,admin}' where to_status = 'quality_review';
-- [src: 設計案v5 L379]
insert into legal_review_items(code, label_ja, scope) values
 ('review_data_handling',        '口コミデータの取得・保存・削除','platform'),
 ('client_contract_purpose',     '顧客との契約上の利用目的','client'),
 ('external_ai_transmission',    '外部AIへの情報送信','platform'),
 ('ai_vendor_terms',             'AI事業者のデータ処理条件','ai_service'),
 ('data_region_subprocessors',   'データ保存地域・再委託先','ai_service'),
 ('backup_retention_deletion',   'バックアップの保存・削除','platform'),
 ('erasure_request_handling',    '個人情報の削除要請','platform'),
 ('audit_history_retention',     '業務・監査履歴の保存期間','platform');
-- (d) reviews は追記専用のため、最新の版は列ではなく関数 current_revision_id() で求める（v3 の修正）
-- (e) 承認の追記後の状態遷移は、システムの処理（after_approval）が行うため、該当の遷移に system を許可する
--     （v2 の初期値は {quality_lead,admin} のみで、after_approval の遷移が拒否されてしまう不具合の修正）
-- [src: 最終設計v5.1 L394]
update draft_transitions set allowed_actors = array_append(allowed_actors, 'system')
 where (from_status, to_status) in (('awaiting_approval','approved'), ('awaiting_approval','rejected')) and not ('system' = any(allowed_actors));
-- [src: 最終設計v5.3 L209]
update draft_transitions set allowed_actors = allowed_actors || '{system}'
  where from_status = 'approved' and to_status = 'needs_recheck' and not ('system' = any(allowed_actors));
-- [src: 最終設計v5.5 L32]
insert into vault_registry(table_name, column_name, content_kind, scope, note) values
  ('review_revisions','body_content_id','review_body','review',null),
  ('reply_versions','body_content_id','reply_body','review',null),
  ('reply_candidates','body_content_id','reply_body','review','候補。選択時は版と同じ保管庫の行を共有'),
  ('reply_candidate_selection_events','note_content_id','selection_note','review',null),
  ('approvals','reason_content_id','approval_note','review','差し戻し理由の詳細'),
  ('edit_records','diff_content_id','edit_diff','review',null),
  ('edit_records','reason_content_id','edit_reason','review',null),
  ('inspection_findings','quote_content_id','finding_quote','review',null),
  ('inspection_findings','reason_content_id','finding_quote','review','v5.5で追加（reason の自由記述を移す）'),
  ('inspection_findings','fix_hint_content_id','finding_quote','review','v5.5で追加（fix_hint の自由記述を移す）'),
  ('post_attempt_events','actual_content_id','post_actual_text','review',null),
  ('post_attempt_events','note_content_id','case_note','review','v5.5で追加'),
  ('fact_check_requests','claims_content_id','fact_check_note','review',null),
  ('fact_check_events','facts_content_id','fact_check_note','review',null),
  ('fact_check_events','note_content_id','case_note','review','v5.5で追加'),
  ('quality_review_events','policy_content_id','review_decision_note','review',null),
  ('quality_review_events','note_content_id','review_decision_note','review','v5.5で追加（note の自由記述を移す）'),
  ('management_contacts','summary_content_id','management_note','review',null),
  ('management_contact_events','decision_content_id','management_note','review',null),
  ('management_contact_events','policy_content_id','management_note','review',null),
  ('management_contact_events','note_content_id','management_note','review','v5.5で追加'),
  ('handover_item_notes','note_content_id','handover_note','review','案件への引き継ぎメモ（参照先の種別で口コミにたどる）'),
  ('handover_requests','note_content_id','handover_note','client','担当替え全体のメモ（口コミに紐づかない）'),
  ('generation_judgments','reason_content_id','judgment_reason','review',null),
  ('keyword_usage_records','reason_content_id','judgment_reason','review',null),
  ('review_direction_judgments','reason_content_id','judgment_reason','review',null),
  ('personalization_evaluations','note_content_id','evaluation_note','review',null),
  ('case_classifications','reason_content_id','judgment_reason','review','v5.5で追加（reason の自由記述を移す）'),
  ('redaction_reports','redacted_content_id','redacted_body','review',null),
  ('dataset_cases','review_content_id','dataset_text','review','source_draft_id から口コミへ'),
  ('dataset_cases','reply_content_id','dataset_text','review','source_draft_id から口コミへ'),
  ('candidate_evidence','summary_content_id','evidence_summary','review','根拠の種別（修正記録・検査の指摘・評価データのケース）から口コミへ'),
  ('review_body_confirmations','evidence_content_id','confirmation_note','review',null),
  ('incident_events','note_content_id','incident_note','client','v5.5で追加。事案は顧客単位。口コミとの関連は事案の参照先で追跡'),
  ('corrective_actions','description_content_id','incident_note','client','v5.5で追加（description の自由記述を移す）'),
  ('corrective_action_events','note_content_id','incident_note','client','v5.5で追加'),
  ('candidate_opinions','body_content_id','case_note','client','v5.5で追加（body の自由記述を移す）'),
  ('candidate_decisions','note_content_id','case_note','client','v5.5で追加'),
  ('followup_task_events','note_content_id','case_note','client','v5.5で追加'),
  ('post_diff_reviews','rationale_content_id','case_note','review','v5.5で追加（rationale の自由記述を移す）'),
  ('dataset_label_confirmations','comment_content_id','case_note','client','v5.5で追加'),
  ('rule_applications','comment_content_id','case_note','client','v5.5で追加'),
  ('monitoring_evaluations','note_content_id','case_note','client','v5.5で追加'),
  ('admin_request_events','note_content_id','case_note','client','v5.5で追加'),
  ('erasure_request_events','note_content_id','case_note','client','v5.5で追加。削除要請の記録に、本人を特定する情報を書かない'),
  ('erasure_external_tasks','note_content_id','case_note','client','v5.5で追加'),
  ('dataset_integrity_events','detail_content_id','case_note','client','v5.5で追加');
-- 統合版v6 方針反映（2026-12-11。【未実行・構文未検証】）— 統合版v6の入力（最後に適用する追補）
-- 経営者の確定方針（2026-12-11）の反映のみ。新しい機能・評価項目は追加しない。
--   方針1：候補の選択は、操作者と品質責任者の両方に許可。選択者本人の自己承認は禁止。選び直しの回数に上限なし（履歴はすべて保存）。
--   方針2：匿名化は、口コミ本文のみ匿名化文を作成。それ以外（事実確認・引き継ぎ・管理者連絡・承認理由など）は消去。匿名化文は再特定リスクの検査を必須とする。
--   方針3：本文なしは、Googleビジネスプロフィールの元データを確認したうえで、スタッフが確定する。確認者・確認日時・確認根拠を記録。
--           APIの本文項目が空欄という理由だけでは、本文なしにしない（本文未取得として保存）。
-- [src: 統合版v6-方針反映 L11]
insert into capabilities(code, description) values ('select_reply_candidate', '返信候補の選択・解除（操作者・品質責任者）');
-- [src: 統合版v6-方針反映 L12]
insert into role_capabilities(role, capability) values ('operator', 'select_reply_candidate'), ('quality_lead', 'select_reply_candidate');

-- ===== 2-4 トリガー =====
-- [src: 設計案v2 L74]
create trigger trg_hist_clients after update or delete on clients for each row execute function log_history();
-- [src: 設計案v2 L87]
create trigger trg_hist_stores after update or delete on stores for each row execute function log_history();
-- [src: 設計案v2 L119]
create trigger trg_hist_facts after update or delete on store_facts for each row execute function log_history();
-- [src: 設計案v2 L204]
create trigger trg_guard_rule_version before insert or update on rule_set_versions for each row execute function guard_rule_version();
-- [src: 設計案v2 L205]
create trigger trg_no_delete_rsv before delete on rule_set_versions for each row execute function forbid_mutation();
-- [src: 設計案v2 L212]
create trigger trg_guard_rule_set before update on rule_sets for each row execute function guard_rule_set();
-- [src: 設計案v2 L241]
create trigger trg_guard_draft before update on reply_drafts for each row execute function guard_draft();
-- [src: 設計案v2 L274]
create trigger trg_check_gen_rule before insert on generation_rule_versions for each row execute function check_gen_rule();
-- [src: 設計案v2 L336]
create constraint trigger trg_check_edit_reason after insert on edit_records
  deferrable initially deferred for each row execute function check_edit_reason(); -- 同一トランザクションで理由の分類が入ってから検査
-- [src: 設計案v2 L390]
create trigger trg_status_event before insert on draft_status_events for each row execute function on_status_event();
-- [src: 設計案v2 L416]
create trigger trg_check_approval before insert on approvals for each row execute function check_approval();
-- [src: 設計案v2 L456]
create trigger trg_guard_case before insert on dataset_cases for each row execute function guard_case();
-- [src: 設計案v2 L457]
create trigger trg_no_upd_cases before update or delete on dataset_cases for each row execute function forbid_mutation();
-- [src: 設計案v2 L577]
create trigger trg_on_run_final after insert on regression_run_finals for each row execute function on_run_final();
-- [src: 設計案v2 L598]
create trigger trg_check_analysis_run before insert on analysis_runs for each row execute function check_analysis_run();
-- [src: 設計案v2 L649]
create trigger trg_check_evidence before insert on candidate_evidence for each row execute function check_evidence();
-- [src: 設計案v2 L680]
create trigger trg_check_decision before insert on candidate_decisions for each row execute function check_decision();
-- [src: 設計案v2 L686]
create trigger trg_guard_candidate before update on improvement_candidates for each row execute function guard_candidate();
-- [src: 設計案v2 L715]
create trigger trg_on_rule_application after insert on rule_applications for each row execute function on_rule_application();
-- [src: 設計案v3 L99]
create trigger trg_check_admin_request_event before insert on admin_request_events for each row execute function check_admin_request_event();
-- [src: 設計案v3 L138]
create trigger trg_guard_blob before update or delete on content_blobs for each row execute function guard_blob();
-- [src: 設計案v3 L139]
create trigger trg_blob_trunc before truncate on content_blobs for each statement execute function forbid_mutation();
-- [src: 設計案v3 L296]
create trigger trg_on_review_revision after insert on review_revisions for each row execute function on_review_revision();
-- [src: 設計案v3 L377]
create trigger trg_guard_prompt before insert or update or delete on prompt_template_versions for each row execute function guard_prompt_version();
-- [src: 設計案v3 L453]
create trigger trg_check_pipeline before insert or update on rule_set_versions for each row execute function check_pipeline_content();
-- [src: 設計案v3 L641]
create trigger trg_guard_attempt_state before update on post_attempt_state for each row execute function guard_attempt_state();
-- [src: 設計案v3 L642]
create trigger trg_no_del_attempt_state before delete on post_attempt_state for each row execute function forbid_mutation();
-- [src: 設計案v3 L649]
create trigger trg_on_attempt_created after insert on post_attempts for each row execute function on_attempt_created();
-- [src: 設計案v3 L676]
create trigger trg_on_attempt_event before insert on post_attempt_events for each row execute function on_attempt_event();
-- [src: 設計案v3 L777]
create trigger trg_check_incident_close before insert on incident_events for each row execute function check_incident_close();
-- [src: 設計案v4 L85]
create constraint trigger trg_admin_floor after insert or update or delete on staff
  deferrable initially deferred for each row execute function check_admin_floor();
-- [src: 設計案v4 L296]
create trigger trg_check_model_status before insert on ai_model_status_events for each row execute function check_model_status();
-- [src: 設計案v4 L367]
create trigger trg_guard_classification before insert on case_classifications for each row execute function guard_classification();
-- [src: 設計案v4 L442]
create trigger trg_after_approval after insert on approvals for each row execute function after_approval();
-- [src: 設計案v4 L490]
create trigger trg_check_fact_check_event before insert on fact_check_events for each row execute function check_fact_check_event();
-- [src: 設計案v4 L513]
create trigger trg_block_generation before insert on reply_versions for each row execute function block_generation();
-- [src: 設計案v4 L566]
create trigger trg_on_inspection_undetermined after insert on inspections for each row execute function on_inspection_undetermined();
-- [src: 設計案v4 L578]
create trigger trg_hist_role_caps after update or delete on role_capabilities for each row execute function log_history_nokey();
-- [src: 設計案v5 L152]
create trigger trg_check_categories before insert on case_classifications for each row execute function check_categories();
-- [src: 設計案v5 L184]
create trigger trg_open_case_for_sensitive after insert on case_classifications for each row execute function open_case_for_sensitive();
-- [src: 設計案v5 L221]
create trigger trg_check_quality_review_event before insert on quality_review_events for each row execute function check_quality_review_event();
-- [src: 設計案v5 L297]
create trigger trg_check_management_event before insert on management_contact_events for each row execute function check_management_event();
-- [src: 設計案v5 L368]
create trigger trg_check_post_diff_review before insert on post_diff_reviews for each row execute function check_post_diff_review();
-- [src: 最終設計v5.1 L49]
create constraint trigger trg_lead_floor_assign after update or delete on staff_assignments
  deferrable initially deferred for each row execute function check_client_lead_floor();
-- [src: 最終設計v5.1 L51]
create constraint trigger trg_lead_floor_staff after update on staff
  deferrable initially deferred for each row execute function check_client_lead_floor();
-- [src: 最終設計v5.1 L167]
create trigger trg_on_case_withdrawn after insert on dataset_case_withdrawals for each row execute function on_case_withdrawn();
-- [src: 最終設計v5.1 L253]
create trigger trg_check_availability before insert on staff_availability for each row execute function check_availability();
-- [src: 最終設計v5.1 L307]
create trigger trg_check_post_preconditions before insert on post_attempts for each row execute function check_post_preconditions();
-- [src: 最終設計v5.2 L52]
create trigger trg_check_judgment before insert on generation_judgments for each row execute function check_judgment();
-- [src: 最終設計v5.2 L73]
create trigger trg_after_judgment after insert on generation_judgments for each row execute function after_judgment();
-- [src: 最終設計v5.2 L166]
create trigger trg_judgment_approval before insert on approvals for each row when (new.decision = 'approved') execute function check_judgment_for_publish();
-- [src: 最終設計v5.2 L167]
create trigger trg_judgment_posting before insert on post_attempts for each row execute function check_judgment_for_publish();
-- [src: 最終設計v5.2 L224]
create trigger trg_check_reply_length before insert on reply_versions for each row execute function check_reply_length();
-- [src: 最終設計v5.2 L343]
create trigger trg_check_label_confirmation before insert on dataset_label_confirmations for each row execute function check_label_confirmation();
-- [src: 最終設計v5.3 L73]
create trigger trg_check_candidate_set before insert on reply_candidate_sets for each row execute function check_candidate();
-- [src: 最終設計v5.3 L74]
create trigger trg_check_candidate     before insert on reply_candidates     for each row execute function check_candidate();
-- [src: 最終設計v5.3 L83]
create constraint trigger trg_set_complete_a after insert on reply_candidate_sets deferrable initially deferred
  for each row execute function check_candidate_set_complete();
-- [src: 最終設計v5.3 L85]
create constraint trigger trg_set_complete_b after insert on reply_candidates deferrable initially deferred
  for each row execute function check_candidate_set_complete();
-- [src: 最終設計v5.3 L208]
create trigger trg_on_version_added after insert on reply_versions for each row execute function on_version_added();
-- [src: 最終設計v5.3 L218]
create trigger trg_check_post_approval_valid before insert on post_attempts for each row execute function check_post_approval_valid();
-- [src: 最終設計v5.4 L121]
create trigger trg_check_selection_event before insert on reply_candidate_selection_events for each row execute function check_selection_event();
-- [src: 最終設計v5.4 L131]
create constraint trigger trg_version_needs_selection after insert on reply_versions deferrable initially deferred
  for each row execute function check_version_has_selection();
-- [src: 最終設計v5.4 L143]
create trigger trg_check_not_on_released before insert on reply_versions for each row execute function check_not_on_released();
-- [src: 最終設計v5.4 L156]
create trigger trg_check_approval_version_active before insert on approvals for each row execute function check_approval_version_active();
-- [src: 最終設計v5.4 L179]
create trigger trg_after_selection_event after insert on reply_candidate_selection_events for each row execute function after_selection_event();
-- [src: 最終設計v5.4 L267]
create trigger trg_check_body_confirmation before insert on review_body_confirmations for each row execute function check_body_confirmation();
-- [src: 最終設計v5.4 L276]
create constraint trigger trg_none_needs_confirmation after insert on review_revisions deferrable initially deferred
  for each row execute function check_none_has_confirmation();
-- [src: 統合版v6-方針反映 L55]
create trigger trg_check_anonymized_text before insert on anonymized_texts for each row execute function check_anonymized_text();
-- [src: 最終設計v5.2 L170（do ブロック内の execute を、通常の文に展開）]
create trigger trg_audit after insert on generation_judgments for each row execute function write_audit();
-- [src: 最終設計v5.2 L401（do ブロック内の execute を、通常の文に展開）]
create trigger trg_audit after insert on dataset_case_labels for each row execute function write_audit();
-- [src: 最終設計v5.2 L401（do ブロック内の execute を、通常の文に展開）]
create trigger trg_audit_conf after insert on dataset_label_confirmations for each row execute function write_audit();
-- [src: 最終設計v5.3 L249（do ブロック内の execute を、通常の文に展開）]
create trigger trg_audit after insert on approval_invalidations for each row execute function write_audit();

-- ===== 2-5 ビュー =====
-- 完了の定義：返信が投稿済み（posted）、または返信しない決定・口コミの削除等で終端状態になった時点
-- [src: 設計案v4 L135]
create or replace view v_review_completion as
  select r.id as review_id, r.client_id, r.store_id,
         min(case when d.current_status in ('posted','closed_no_reply','stale_review') then
             (select max(e.created_at) from draft_status_events e where e.draft_id = d.id and e.to_status = d.current_status) end) as completed_at,
         bool_or(d.current_status not in ('posted','closed_no_reply','stale_review','rejected')) as has_open_work
  from reviews r join reply_drafts d on d.review_id = r.id group by r.id;
-- [src: 設計案v4 L141]
create or replace view v_retention_due as
  select c.review_id, c.client_id, c.completed_at,
         c.completed_at + make_interval(months => coalesce(
           (select p.months from retention_policies p where p.kind = 'personal_data' and p.client_id = c.client_id order by p.created_at desc limit 1),
           (select p.months from retention_policies p where p.kind = 'personal_data' and p.scope = 'default' order by p.created_at desc limit 1))) as due_at
  from v_review_completion c where c.completed_at is not null and not c.has_open_work;
-- on_attempt_event（v3）の置き換え：diff_class='content' のとき open_incident('posted_text_diverged')、'format_only' のとき followup_tasks(kind='post_format_warning')
-- 投稿記録の一覧（必須項目を1か所で確認する）
-- [src: 設計案v4 L235]
create or replace view v_post_record as
  select a.id as attempt_id, a.created_at as attempt_created_at,
         a.store_id, s.name as store_name, a.review_id,
         ap.created_at as approved_at, ap.decided_by as approver, a.initiated_by as poster,
         e.event, e.executed_at, e.time_source, e.result_code, e.reply_state,
         e.composite_review_ref, e.google_reply_ref, e.ref_kind, e.unavailable_reason_code, e.diff_class, e.actual_content_id,
         (select array_agg(distinct rv.rule_set_version_id) from post_attempt_rule_versions rv where rv.attempt_id = a.id) as rule_versions
  from post_attempts a join stores s on s.id = a.store_id join approvals ap on ap.id = a.approval_id
  left join lateral (select * from post_attempt_events x where x.attempt_id = a.id order by x.recorded_at desc limit 1) e on true;
-- [src: 設計案v5 L298]
create or replace view v_management_pending as   -- 管理者への連絡が必要・判断待ちの案件（管理者のダッシュボード。承認の要求ではなく、情報の提示）
  select m.id as contact_id, m.client_id, m.case_id, m.created_at,
         coalesce((select e.status from management_contact_events e where e.contact_id = m.id order by e.created_at desc, e.id desc limit 1), 'needed') as status
  from management_contacts m;
-- [src: 最終設計v5.1 L12]
create or replace view v_lead_coverage as   -- v5 の置き換え：人物（person_ref）単位で数える
  select c.id as client_id, c.name as client_name, c.data_mode,
         (select count(distinct s.id) from staff s join staff_assignments a on a.staff_id = s.id
           where s.active and s.role = 'quality_lead' and a.client_id = c.id) as assigned_leads,
         (select count(distinct s.id) from staff s join staff_assignments a on a.staff_id = s.id
           where s.active and s.role = 'quality_lead' and a.client_id = c.id and is_available(s.id)) as available_leads
  from clients c;
-- 初期設定（policy。管理者の二者承認で変更）：
--   sla.quality_review_hours = 4   品質責任者確認の目標（営業時間）
--   sla.approval_hours       = 8   返信承認の目標（営業時間）
--   sla.long_wait_hours      = 24  長時間未処理の警告（営業時間。承認・品質責任者確認の両方）
-- 判定：経過 ＜ 目標 → ok／目標以上 ＜ 24時間 → over_target（警告）／24時間以上 → long_wait（長時間未処理の警告）
-- [src: 最終設計v5.1 L90]
create or replace view v_quality_review_queue as
  select c.id as case_id, c.client_id, c.draft_id, c.reason_code, c.created_at, s.status,
         business_minutes(c.created_at, now()) as elapsed_business_min,
         case when s.status = 'awaiting_management' then 'waiting_management'     -- 管理者への連絡の判断待ち：別枠で表示（遅延の警告から除外）
              when business_minutes(c.created_at, now()) >= ((policy('sla.long_wait_hours'))::numeric * 60) then 'long_wait'
              when business_minutes(c.created_at, now()) >= ((policy('sla.quality_review_hours'))::numeric * 60) then 'over_target'
              else 'ok' end as sla_level
  from quality_review_cases c
  join lateral (select coalesce((select e.status from quality_review_events e where e.case_id = c.id order by e.created_at desc, e.id desc limit 1), 'open') as status) s on true
  where s.status <> 'resolved';
-- [src: 最終設計v5.1 L101]
create or replace view v_approval_queue as
  select d.id as draft_id, d.client_id, d.store_id, current_case_class(d.id) as case_class, w.waiting_since,
         business_minutes(w.waiting_since, now()) as elapsed_business_min,
         case when business_minutes(w.waiting_since, now()) >= ((policy('sla.long_wait_hours'))::numeric * 60) then 'long_wait'
              when business_minutes(w.waiting_since, now()) >= ((policy('sla.approval_hours'))::numeric * 60) then 'over_target'
              else 'ok' end as sla_level,
         (select count(distinct s.id) from staff s
           where s.active and s.role = 'quality_lead' and is_available(s.id)
             and exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = d.client_id)
             and not exists (select 1 from reply_participants(d.id) p where p.staff_id = s.id)) as eligible_leads,
         (select c.staff_id from queue_claims c where c.ref_type = 'approval' and c.ref_id = d.id and c.expires_at > now()
            and not exists (select 1 from queue_claim_releases r where r.claim_id = c.id) order by c.claimed_at desc limit 1) as claimed_by
  from reply_drafts d
  join lateral (select max(e.created_at) as waiting_since from draft_status_events e where e.draft_id = d.id and e.to_status = 'awaiting_approval') w on true
  where d.current_status = 'awaiting_approval';
-- 記録するもの：連絡が必要になった理由（management_contacts.reason_code＋summary）／状態（needed/contacted/decided/not_needed/acknowledged）／
--              連絡済みの記録（日時・手段・連絡した管理者）／管理者からの判断内容・対応方針／案件の完了状況（下のビュー）
-- [src: 最終設計v5.1 L125]
create or replace view v_management_open as   -- 未完了の案件の一覧（管理者・品質責任者が確認）
  select m.id as contact_id, m.client_id, st.name as store_name, m.case_id, qc.draft_id, m.reason_code, m.created_at,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status = 'contacted') as contacted,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status in ('decided','not_needed')) as has_decision,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status = 'acknowledged') as acknowledged,
         coalesce((select e.status from quality_review_events e where e.case_id = m.case_id order by e.created_at desc, e.id desc limit 1), 'open') as case_status,
         d.current_status as draft_status,
         business_minutes(m.created_at, now()) as elapsed_business_min
  from management_contacts m
  join quality_review_cases qc on qc.id = m.case_id
  join reply_drafts d on d.id = qc.draft_id
  join stores st on st.id = d.store_id
  where not exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status in ('decided','not_needed'))   -- 判断が未記録
     or coalesce((select e.status from quality_review_events e where e.case_id = m.case_id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved'   -- 案件が未解決
     or d.current_status not in ('posted','closed_no_reply','stale_review'); -- 返信が未完了
-- 回帰テスト（finalize_regression_run）：除外されたケースは集計から除く。除外により R0（網羅性）を満たさなくなった版は、新しい版が有効化されるまで、
--   ルール・パイプラインの適用の根拠にできない（apply_rule_version が、有効データセットの完全性を確認する）
-- 削除要請の対象の収集（collect_blob_ids の拡張）：対象の口コミ（erasure_targets）から、
--   ①dataset_cases.source_review_id が一致するケース ②そのケースの dataset_text の保管庫 ③そのケースを引用する candidate_evidence の要約 を特定し、
--   erase なら保管庫の本文を消去し dataset_case_withdrawals に記録、anonymize なら再審査済みの本文に置換
-- 顧客単位（source_client_id）の削除・保持期限でも同様に、その顧客由来の匿名化事例をすべて特定して除外する
-- [src: 最終設計v5.1 L174]
create or replace view v_anonymized_lineage as   -- 削除要請の影響範囲の確認用（品質責任者・管理者のみ）
  select c.id as case_id, c.dataset_version_id, c.source_client_id, c.source_review_id, a.prepared_by, a.reviewed_by, a.reviewed_on, a.reidentification_risk,
         exists (select 1 from dataset_case_withdrawals w where w.case_id = c.id) as withdrawn
  from dataset_cases c left join anonymization_reviews a on a.id = c.anonymization_review_id
  where c.origin = 'real_anonymized';
-- 顧客ごとのカレンダーを使う段階で、ビューの business_minutes(…, now()) に client_id を渡す形へ切り替える（ビューの再作成）
-- [src: 最終設計v5.1 L226]
create or replace view v_management_open_summary as
  select client_id,
         count(*) as open_count,
         count(*) filter (where not has_decision) as awaiting_decision_count,
         max(extract(day from now() - created_at))::int as oldest_days,
         count(*) filter (where now() - created_at >= interval '3 days') as over_3_days,
         count(*) filter (where now() - created_at >= interval '7 days') as over_7_days
  from v_management_open group by client_id;
-- v_management_open には、暦日の経過日数も出す（営業時間ベースの elapsed_business_min と併記）：
-- [src: 最終設計v5.1 L235]
create or replace view v_management_open_days as
  select o.*, extract(day from now() - o.created_at)::int as elapsed_days from v_management_open o;
-- [src: 最終設計v5.2 L344]
create or replace view v_label_confirmation_status as
  select l.id as label_id, l.case_id, l.label_version, l.authored_by,
         count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) as other_confirmers,
         coalesce(bool_or(c.decision = 'confirm' and c.reviewer = l.author_staff), false) as self_confirmed,
         coalesce(bool_or(c.decision = 'reject'), false) as rejected,
         case when coalesce(bool_or(c.decision = 'reject'), false) then 'rejected'
              when count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) >= 2 then 'two_person_confirmed'
              when count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) = 1 then 'human_confirmed'
              when coalesce(bool_or(c.decision = 'confirm' and c.reviewer = l.author_staff), false) then 'self_confirmed_only'
              else 'provisional' end as confirmation_kind
  from dataset_case_labels l left join dataset_label_confirmations c on c.label_id = l.id
  group by l.id;
-- 既存のシステム処理（after_approval、on_review_revision、on_attempt_event 等）は、まだ system_action_id を持たない。
-- 一括で必須にすると既存の処理が失敗するため、制約にはせず、記録漏れを検出するビューを置く（統合時に、各処理を record_system_action に移行）
-- [src: 最終設計v5.4 L50]
create or replace view v_system_events_without_action with (security_invoker = true) as
  select e.id as status_event_id, e.client_id, e.draft_id, e.from_status, e.to_status, e.created_at
  from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null;
-- open_incident（v5.1）は、システム起票のときに主管理者を実行者としているため、system_action_log に記録し、actor を null にする形へ置き換える（統合時）
-- 不具合Dの修正（on_review_revision の冒頭で app.actor=system を設定し、record_system_action で記録）、Cの修正（on_attempt_event を状態イベント経由に）は、関数の書き換えとして統合時に行う（移行仕様 27章）
-- [src: 最終設計v5.5 L232]
create or replace view v_system_action_gaps with (security_invoker = true) as
  select 'draft_status_events'::text as source_table, e.id as row_id, e.client_id, e.created_at from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null
  union all select 'incident_events', i.id, null::uuid, i.created_at from incident_events i where i.actor_kind = 'system' and i.system_action_id is null
  union all select 'reply_candidate_selection_events', s.id, s.client_id, s.created_at from reply_candidate_selection_events s where s.actor_kind = 'system' and s.system_action_id is null;
-- 注：incident_events.actor は not null。システムが起票する場合の「実行者」の扱い（システム用のアカウントを置くか、列を null 許容にするか）は、実装時に決める（要確認の設計事項）
-- (a) ビューの権限：ビューは、既定では所有者の権限で実行されるため、基になる表のRLSを迂回する（顧客をまたいで読める恐れ）。
--     PostgreSQL 15 以降の security_invoker で、呼び出し者の権限・RLSで実行させる
-- [src: 最終設計v5.1 L356]
alter view v_review_completion set (security_invoker = true);
-- [src: 最終設計v5.1 L357]
alter view v_retention_due set (security_invoker = true);
-- [src: 最終設計v5.1 L358]
alter view v_post_record set (security_invoker = true);
-- [src: 最終設計v5.1 L359]
alter view v_approval_queue set (security_invoker = true);
-- [src: 最終設計v5.1 L360]
alter view v_lead_coverage set (security_invoker = true);
-- [src: 最終設計v5.1 L361]
alter view v_quality_review_queue set (security_invoker = true);
-- [src: 最終設計v5.1 L362]
alter view v_management_pending set (security_invoker = true);
-- [src: 最終設計v5.1 L363]
alter view v_management_open set (security_invoker = true);
-- [src: 最終設計v5.1 L364]
alter view v_anonymized_lineage set (security_invoker = true);
-- [src: 最終設計v5.1 L365]
alter view v_management_open_summary set (security_invoker = true);
-- [src: 最終設計v5.1 L366]
alter view v_management_open_days set (security_invoker = true);
-- [src: 最終設計v5.2 L356]
alter view v_label_confirmation_status set (security_invoker = true);

-- ===== 2-6 行レベルセキュリティのポリシー（読み取り専用。書き込みはRPCのみ） =====
-- 顧客・店舗に属する業務データ：担当割り当て（管理者は全て）
-- [src: 設計案v2 L873]
create policy p_clients   on clients   for select to authenticated using (app_can_access(id));
-- [src: 設計案v2 L874]
create policy p_stores    on stores    for select to authenticated using (app_can_access(client_id, id));
-- [src: 設計案v2 L875]
create policy p_facts     on store_facts for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v2 L876]
create policy p_reviews   on reviews   for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v2 L877]
create policy p_drafts    on reply_drafts for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v2 L878]
create policy p_versions  on reply_versions for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
-- [src: 設計案v2 L880]
create policy p_inspect   on inspections for select to authenticated
  using (exists (select 1 from reply_versions v join reply_drafts d on d.id = v.draft_id where v.id = version_id and app_can_access(d.client_id, d.store_id)));
-- [src: 設計案v2 L882]
create policy p_findings  on inspection_findings for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v2 L883]
create policy p_edits     on edit_records for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v2 L884]
create policy p_status    on draft_status_events for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v2 L885]
create policy p_approvals on approvals for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v2 L886]
create policy p_assign    on staff_assignments for select to authenticated using (staff_id = auth.uid() or app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L887]
create policy p_staff     on staff for select to authenticated using (id = auth.uid() or app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L888]
create policy p_industry  on industries for select to authenticated using (true);
-- [src: 設計案v2 L889]
create policy p_transit   on draft_transitions for select to authenticated using (true);
-- [src: 設計案v2 L890]
create policy p_tags      on issue_tags for select to authenticated using (app_role() in ('quality_lead','admin'));
-- 品質ルール・データセット・回帰テスト・改善候補・適用・監視：品質責任者と管理者のみ。全社共通（client_id が null）は両者が閲覧可
-- [src: 設計案v2 L893]
create policy p_rule_sets on rule_sets for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L895]
create policy p_rule_vers on rule_set_versions for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L897]
create policy p_ds        on dataset_versions for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L899]
create policy p_cases     on dataset_cases for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L901]
create policy p_dscand    on dataset_candidates for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v2 L902]
create policy p_dsact     on dataset_activations for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L903]
create policy p_runs      on regression_runs for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L904]
create policy p_results   on regression_results for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L905]
create policy p_finals    on regression_run_finals for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L906]
create policy p_analysis  on analysis_runs for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v2 L907]
create policy p_cand      on improvement_candidates for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L909]
create policy p_evid      on candidate_evidence for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
-- [src: 設計案v2 L911]
create policy p_opin      on candidate_opinions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L912]
create policy p_decide    on candidate_decisions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L913]
create policy p_apps      on rule_applications for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L914]
create policy p_mon       on rule_monitorings for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L915]
create policy p_moneval   on monitoring_evaluations for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L918]
create policy p_views     on rule_result_views for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v2 L919]
create policy p_policy    on policy_settings for select to authenticated using (app_role() in ('quality_lead','admin'));
-- 管理者のみ：監査ログ・変更履歴
-- [src: 設計案v2 L922]
create policy p_audit     on audit_log for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v2 L923]
create policy p_hist      on row_history for select to authenticated using (app_role() = 'admin');
-- 生成・検査の補助テーブルは、親テーブルに準じる（実装時に親の可視性へ結合）
-- [src: 設計案v2 L926]
create policy p_genrun    on generation_runs for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v2 L927]
create policy p_genrv     on generation_rule_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L928]
create policy p_insrv     on inspection_rule_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v2 L929]
create policy p_erl       on edit_reason_links for select to authenticated
  using (exists (select 1 from edit_records e where e.id = edit_record_id and app_can_access(e.client_id)));
-- [src: 設計案v2 L931]
create policy p_eil       on edit_issue_links for select to authenticated using (app_role() in ('quality_lead','admin'));
-- 追記専用の例外：content_blobs（削除・匿名化のみ）、post_attempt_state（イベントのトリガーのみ）、prompt_template_versions（draft の間のみ編集）、
--                 reply_drafts.current_status・rule_sets.active_version_id（イベントのトリガーのみ）
-- RLS（読み取り）。書き込みは、v2 と同じく SECURITY DEFINER 関数のみ
-- [src: 設計案v3 L809]
create policy p_blobs on content_blobs for select to authenticated
  using (app_can_access(client_id) and (kind <> 'reviewer_identity' or app_role() in ('operator','quality_lead','admin')));
-- [src: 設計案v3 L811]
create policy p_revs on review_revisions for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v3 L812]
create policy p_post_att on post_attempts for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v3 L813]
create policy p_post_ev on post_attempt_events for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v3 L814]
create policy p_post_st on post_attempt_state for select to authenticated
  using (exists (select 1 from post_attempts a where a.id = attempt_id and app_can_access(a.client_id, a.store_id)));
-- [src: 設計案v3 L816]
create policy p_gro on google_reply_observations for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v3 L817]
create policy p_pm on store_posting_modes for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v3 L818]
create policy p_flags on system_flags for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L819]
create policy p_inc3 on incidents for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v3 L820]
create policy p_incl on incident_links for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L821]
create policy p_incev3 on incident_events for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L822]
create policy p_ca on corrective_actions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L823]
create policy p_cae on corrective_action_events for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L824]
create policy p_follow on followup_tasks for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v3 L825]
create policy p_followe on followup_task_events for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L826]
create policy p_ai on ai_services for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L827]
create policy p_aim on ai_models for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L828]
create policy p_air on ai_service_reviews for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L829]
create policy p_aic on ai_calls for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v3 L830]
create policy p_aicr on ai_call_results for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L831]
create policy p_pt on prompt_templates for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L832]
create policy p_ptv on prompt_template_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L833]
create policy p_red on redaction_reports for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
-- [src: 設計案v3 L834]
create policy p_src on rule_sources for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L835]
create policy p_rvs on rule_version_sources for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L836]
create policy p_rve on rule_version_edits for select to authenticated using (app_role() in ('quality_lead','admin'));
-- [src: 設計案v3 L837]
create policy p_csa on cross_store_authorizations for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L838]
create policy p_ar on admin_requests for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L839]
create policy p_are on admin_request_events for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L840]
create policy p_er on erasure_requests for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L841]
create policy p_ere on erasure_request_events for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L842]
create policy p_erl on erasure_ledger for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v3 L843]
create policy p_ert on erasure_external_tasks for select to authenticated using (app_role() = 'admin');
-- [src: 設計案v4 L170]
create policy p_dedup on review_dedup_keys for select to authenticated using (app_can_access(client_id, store_id));
-- 追記専用の例外：review_dedup_keys（削除要請の実行関数のみ DELETE 可）、gbp_locations・integration_sync_state（将来のAPI連携用の可変の状態）
-- [src: 設計案v4 L596]
create policy p_caps on capabilities for select to authenticated using (true);
-- [src: 設計案v4 L597]
create policy p_rolecaps on role_capabilities for select to authenticated using (true);
-- [src: 設計案v4 L598]
create policy p_ret on retention_policies for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));
-- [src: 設計案v4 L599]
create policy p_bak on backup_attestations for select to authenticated using (has_cap('admin_request'));
-- [src: 設計案v4 L600]
create policy p_state on system_state_events for select to authenticated using (has_cap('admin_request'));
-- [src: 設計案v4 L601]
create policy p_ext on review_external_refs for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v4 L602]
create policy p_gbp on gbp_locations for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v4 L603]
create policy p_ing on integration_ingest_log for select to authenticated using (has_cap('incident_manage'));
-- [src: 設計案v4 L604]
create policy p_cons on client_ai_consents for select to authenticated using (has_cap('ai_service_manage'));
-- [src: 設計案v4 L605]
create policy p_ams on ai_model_status_events for select to authenticated using (has_cap('ai_service_manage') or has_cap('candidate_view'));
-- [src: 設計案v4 L606]
create policy p_chk on checker_versions for select to authenticated using (has_cap('candidate_view'));
-- [src: 設計案v4 L607]
create policy p_cls on case_classifications for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v4 L608]
create policy p_fcr on fact_check_requests for select to authenticated using (app_can_access(client_id, store_id));
-- [src: 設計案v4 L609]
create policy p_fce on fact_check_events for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v4 L610]
create policy p_esc on quality_review_cases for select to authenticated using (app_can_access(client_id));
-- [src: 設計案v4 L611]
create policy p_esce on quality_review_events for select to authenticated using (exists (select 1 from quality_review_cases x where x.id = case_id and app_can_access(x.client_id)));
-- notification_outbox の sent_at は、送信ジョブのみが更新する例外（追記専用の対象外にする場合は、送信記録を別テーブルにする）
-- [src: 設計案v5 L492]
create policy p_avail on staff_availability for select to authenticated using (has_cap('handover_manage') or has_cap('staff_manage') or staff_id = auth.uid());
-- [src: 設計案v5 L493]
create policy p_claims on queue_claims for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
-- [src: 設計案v5 L494]
create policy p_claimr on queue_claim_releases for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
-- [src: 設計案v5 L495]
create policy p_hand on handover_requests for select to authenticated using (has_cap('handover_manage') or has_cap('staff_manage'));
-- [src: 設計案v5 L496]
create policy p_handn on handover_item_notes for select to authenticated using (has_cap('quality_review_handle') and app_can_access(client_id));
-- [src: 設計案v5 L497]
create policy p_mc on management_contacts for select to authenticated using (app_can_access(client_id) and (has_cap('contact_admin') or has_cap('ack_management_record')));
-- [src: 設計案v5 L498]
create policy p_mce on management_contact_events for select to authenticated using (app_can_access(client_id) and (has_cap('contact_admin') or has_cap('ack_management_record')));
-- [src: 設計案v5 L499]
create policy p_pdr on post_diff_reviews for select to authenticated using (app_can_access(client_id) and has_cap('quality_review_handle'));
-- [src: 設計案v5 L500]
create policy p_legal on legal_reviews for select to authenticated using (has_cap('legal_review_record') or has_cap('admin_request'));
-- [src: 設計案v5 L501]
create policy p_legali on legal_review_items for select to authenticated using (true);
-- [src: 設計案v5 L502]
create policy p_anon on anonymization_reviews for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- [src: 設計案v5 L503]
create policy p_cat on case_category_defs for select to authenticated using (true);
-- [src: 設計案v5 L504]
create policy p_bh on business_hours for select to authenticated using (true);
-- [src: 設計案v5 L505]
create policy p_bhd on business_holidays for select to authenticated using (true);
-- [src: 設計案v5 L506]
create policy p_notif on notification_outbox for select to authenticated using (target_staff = auth.uid() or target_role = app_role());
-- [src: 最終設計v5.1 L193]
create policy p_cre on client_restriction_events for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
-- [src: 最終設計v5.1 L194]
create policy p_dcw on dataset_case_withdrawals for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- [src: 最終設計v5.1 L195]
create policy p_die on dataset_integrity_events for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- (b) RLSは有効だが、読み取りのポリシーがなかった表（既定で全拒否になってしまう）
-- [src: 最終設計v5.1 L368]
create policy p_anon_txt on anonymized_texts for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- [src: 最終設計v5.1 L369]
create policy p_ai_restr on client_ai_restrictions for select to authenticated using (has_cap('ai_service_manage') or has_cap('candidate_view'));
-- [src: 最終設計v5.1 L370]
create policy p_csa_rev on cross_store_authorization_revocations for select to authenticated using (has_cap('admin_request'));
-- [src: 最終設計v5.1 L371]
create policy p_csa_st on cross_store_authorization_stores for select to authenticated using (has_cap('admin_request'));
-- [src: 最終設計v5.1 L372]
create policy p_er_tg on erasure_targets for select to authenticated using (has_cap('erasure_intake') or has_cap('erasure_approve'));
-- [src: 最終設計v5.1 L373]
create policy p_isync on integration_sync_state for select to authenticated using (has_cap('incident_manage'));
-- [src: 最終設計v5.1 L374]
create policy p_parv on post_attempt_rule_versions for select to authenticated
  using (exists (select 1 from post_attempts a where a.id = attempt_id and app_can_access(a.client_id, a.store_id)));
-- [src: 最終設計v5.1 L390]
create policy p_avail_end on staff_availability_ends for select to authenticated using (ended_by = auth.uid() or has_cap('handover_manage') or has_cap('staff_manage'));
-- [src: 最終設計v5.2 L181]
create policy p_judg on generation_judgments for select to authenticated using (app_can_access(client_id));
-- [src: 最終設計v5.2 L182]
create policy p_rating on rating_inputs for select to authenticated using (app_can_access(client_id));
-- [src: 最終設計v5.2 L284]
create policy p_kwuse on keyword_usage_records for select to authenticated using (has_cap('quality_review_handle') or has_cap('candidate_view')); -- 内部記録。オペレーターには見せない
-- [src: 最終設計v5.2 L285]
create policy p_pers on personalization_evaluations for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('candidate_view')));
-- [src: 最終設計v5.2 L413]
create policy p_dcl on dataset_case_labels for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- [src: 最終設計v5.2 L414]
create policy p_dlc on dataset_label_confirmations for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
-- [src: 最終設計v5.2 L415]
create policy p_kbr on keyword_bias_reports for select to authenticated using (app_can_access(client_id, store_id) and (has_cap('candidate_view') or has_cap('quality_review_handle')));
-- [src: 最終設計v5.2 L416]
create policy p_rdj on review_direction_judgments for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('candidate_view')));
-- [src: 最終設計v5.3 L261]
create policy p_cand_sets on reply_candidate_sets for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
-- [src: 最終設計v5.3 L263]
create policy p_cand_rules on reply_candidate_rule_versions for select to authenticated
  using (exists (select 1 from reply_candidate_sets s join reply_drafts d on d.id = s.draft_id where s.id = set_id and app_can_access(d.client_id, d.store_id)));
-- [src: 最終設計v5.3 L265]
create policy p_cands on reply_candidates for select to authenticated
  using (exists (select 1 from reply_candidate_sets s join reply_drafts d on d.id = s.draft_id where s.id = set_id and app_can_access(d.client_id, d.store_id)));
-- [src: 最終設計v5.3 L269]
create policy p_apprinv on approval_invalidations for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
-- [src: 最終設計v5.4 L292]
create policy p_sysact on system_action_log for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('admin_request') or has_cap('incident_manage')));
-- [src: 最終設計v5.4 L293]
create policy p_selev on reply_candidate_selection_events for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
-- [src: 最終設計v5.4 L295]
create policy p_bodyconf on review_body_confirmations for select to authenticated using (app_can_access(client_id));
-- [src: 最終設計v5.5 L293]
create policy p_vreg on vault_registry for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));

-- ===== 2-7 追記専用・RLS・監査・履歴（旧版の do ブロックを、同一内容ごとに統合） =====
-- 統合元: 設計案v2:L834, 設計案v3:L784, 設計案v4:L579, 設計案v5:L475, 最終設計v5.1:L183, 最終設計v5.1:L377, 最終設計v5.2:L170, 最終設計v5.2:L274, 最終設計v5.2:L401, 最終設計v5.3:L249, 最終設計v5.4:L281, 最終設計v5.5:L283
do $$
declare t text;
begin
  foreach t in array array[
    'reviews',
    'reply_versions',
    'generation_runs',
    'generation_rule_versions',
    'inspections',
    'inspection_rule_versions',
    'inspection_findings',
    'edit_records',
    'edit_reason_links',
    'edit_issue_links',
    'draft_status_events',
    'approvals',
    'policy_settings',
    'row_history',
    'dataset_candidates',
    'dataset_activations',
    'regression_runs',
    'regression_results',
    'regression_run_finals',
    'analysis_runs',
    'candidate_evidence',
    'candidate_opinions',
    'candidate_decisions',
    'rule_result_views',
    'rule_applications',
    'rule_monitorings',
    'monitoring_evaluations',
    'incident_events',
    'audit_log',
    'cross_store_authorizations',
    'cross_store_authorization_stores',
    'cross_store_authorization_revocations',
    'admin_requests',
    'admin_request_events',
    'review_revisions',
    'erasure_requests',
    'erasure_targets',
    'erasure_request_events',
    'erasure_ledger',
    'erasure_external_tasks',
    'anonymized_texts',
    'followup_tasks',
    'followup_task_events',
    'ai_service_reviews',
    'client_ai_restrictions',
    'redaction_reports',
    'ai_calls',
    'ai_call_results',
    'rule_version_edits',
    'rule_sources',
    'rule_version_sources',
    'store_posting_modes',
    'system_flags',
    'post_attempts',
    'post_attempt_rule_versions',
    'post_attempt_events',
    'google_reply_observations',
    'incidents',
    'incident_links',
    'corrective_actions',
    'corrective_action_events',
    'system_state_events',
    'retention_policies',
    'backup_attestations',
    'review_external_refs',
    'integration_ingest_log',
    'client_ai_consents',
    'ai_model_status_events',
    'checker_versions',
    'case_classifications',
    'fact_check_requests',
    'fact_check_events',
    'quality_review_cases',
    'quality_review_events',
    'staff_availability',
    'queue_claims',
    'queue_claim_releases',
    'handover_requests',
    'handover_item_notes',
    'management_contacts',
    'management_contact_events',
    'post_diff_reviews',
    'legal_reviews',
    'anonymization_reviews',
    'notification_outbox',
    'client_restriction_events',
    'dataset_case_withdrawals',
    'dataset_integrity_events',
    'staff_availability_ends',
    'generation_judgments',
    'rating_inputs',
    'keyword_usage_records',
    'personalization_evaluations',
    'dataset_case_labels',
    'dataset_label_confirmations',
    'keyword_bias_reports',
    'review_direction_judgments',
    'reply_candidate_sets',
    'reply_candidate_rule_versions',
    'reply_candidates',
    'approval_invalidations',
    'system_action_log',
    'reply_candidate_selection_events',
    'review_body_confirmations',
    'vault_registry'
  ]
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
  end loop;
end $$;
-- 統合元: 設計案v2:L834, 設計案v3:L784, 設計案v4:L579, 設計案v5:L475, 最終設計v5.1:L183, 最終設計v5.1:L377, 最終設計v5.2:L170, 最終設計v5.2:L274, 最終設計v5.2:L401, 最終設計v5.3:L249, 最終設計v5.4:L281, 最終設計v5.5:L283
do $$
declare t text;
begin
  foreach t in array array[
    'reviews',
    'reply_versions',
    'generation_runs',
    'generation_rule_versions',
    'inspections',
    'inspection_rule_versions',
    'inspection_findings',
    'edit_records',
    'edit_reason_links',
    'edit_issue_links',
    'draft_status_events',
    'approvals',
    'policy_settings',
    'row_history',
    'dataset_candidates',
    'dataset_activations',
    'regression_runs',
    'regression_results',
    'regression_run_finals',
    'analysis_runs',
    'candidate_evidence',
    'candidate_opinions',
    'candidate_decisions',
    'rule_result_views',
    'rule_applications',
    'rule_monitorings',
    'monitoring_evaluations',
    'incident_events',
    'audit_log',
    'cross_store_authorizations',
    'cross_store_authorization_stores',
    'cross_store_authorization_revocations',
    'admin_requests',
    'admin_request_events',
    'review_revisions',
    'erasure_requests',
    'erasure_targets',
    'erasure_request_events',
    'erasure_ledger',
    'erasure_external_tasks',
    'anonymized_texts',
    'followup_tasks',
    'followup_task_events',
    'ai_service_reviews',
    'client_ai_restrictions',
    'redaction_reports',
    'ai_calls',
    'ai_call_results',
    'rule_version_edits',
    'rule_sources',
    'rule_version_sources',
    'store_posting_modes',
    'system_flags',
    'post_attempts',
    'post_attempt_rule_versions',
    'post_attempt_events',
    'google_reply_observations',
    'incidents',
    'incident_links',
    'corrective_actions',
    'corrective_action_events',
    'system_state_events',
    'retention_policies',
    'backup_attestations',
    'review_external_refs',
    'integration_ingest_log',
    'client_ai_consents',
    'ai_model_status_events',
    'checker_versions',
    'case_classifications',
    'fact_check_requests',
    'fact_check_events',
    'quality_review_cases',
    'quality_review_events',
    'staff_availability',
    'queue_claims',
    'queue_claim_releases',
    'handover_requests',
    'handover_item_notes',
    'management_contacts',
    'management_contact_events',
    'post_diff_reviews',
    'legal_reviews',
    'anonymization_reviews',
    'notification_outbox',
    'client_restriction_events',
    'dataset_case_withdrawals',
    'dataset_integrity_events',
    'staff_availability_ends',
    'generation_judgments',
    'rating_inputs',
    'keyword_usage_records',
    'personalization_evaluations',
    'dataset_case_labels',
    'dataset_label_confirmations',
    'keyword_bias_reports',
    'review_direction_judgments',
    'reply_candidate_sets',
    'reply_candidate_rule_versions',
    'reply_candidates',
    'approval_invalidations',
    'system_action_log',
    'reply_candidate_selection_events',
    'review_body_confirmations',
    'vault_registry'
  ]
  loop
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
  end loop;
end $$;
-- 統合元: 設計案v2:L834, 設計案v3:L784, 設計案v4:L579, 設計案v5:L475, 最終設計v5.4:L281
do $$
declare t text;
begin
  foreach t in array array[
    'reply_versions',
    'edit_records',
    'approvals',
    'rule_applications',
    'candidate_decisions',
    'regression_run_finals',
    'incident_events',
    'draft_status_events',
    'review_revisions',
    'post_attempts',
    'post_attempt_events',
    'admin_request_events',
    'erasure_request_events',
    'ai_calls',
    'system_flags',
    'case_classifications',
    'quality_review_events',
    'fact_check_events',
    'ai_model_status_events',
    'system_state_events',
    'retention_policies',
    'management_contact_events',
    'post_diff_reviews',
    'legal_reviews',
    'handover_requests',
    'anonymization_reviews',
    'system_action_log',
    'reply_candidate_selection_events',
    'review_body_confirmations'
  ]
  loop
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);
  end loop;
end $$;
-- 統合元: 設計案v2:L859, 設計案v3:L784, 設計案v4:L579, 設計案v5:L475, 最終設計v5.1:L183, 最終設計v5.1:L377, 最終設計v5.2:L170, 最終設計v5.2:L274, 最終設計v5.2:L401, 最終設計v5.3:L249, 最終設計v5.4:L281, 最終設計v5.5:L283
do $$
declare t text;
begin
  foreach t in array array[
    'staff',
    'clients',
    'industries',
    'stores',
    'staff_assignments',
    'store_facts',
    'policy_settings',
    'rule_sets',
    'rule_set_versions',
    'reviews',
    'reply_drafts',
    'reply_versions',
    'generation_runs',
    'generation_rule_versions',
    'inspections',
    'inspection_rule_versions',
    'inspection_findings',
    'edit_records',
    'edit_reason_links',
    'edit_issue_links',
    'issue_tags',
    'draft_transitions',
    'draft_status_events',
    'approvals',
    'dataset_versions',
    'dataset_cases',
    'dataset_candidates',
    'dataset_activations',
    'regression_runs',
    'regression_results',
    'regression_run_finals',
    'analysis_runs',
    'improvement_candidates',
    'candidate_evidence',
    'candidate_opinions',
    'candidate_decisions',
    'rule_result_views',
    'rule_applications',
    'rule_monitorings',
    'monitoring_evaluations',
    'incidents',
    'incident_events',
    'audit_log',
    'row_history',
    'cross_store_authorizations',
    'cross_store_authorization_stores',
    'cross_store_authorization_revocations',
    'admin_requests',
    'admin_request_events',
    'review_revisions',
    'erasure_requests',
    'erasure_targets',
    'erasure_request_events',
    'erasure_ledger',
    'erasure_external_tasks',
    'anonymized_texts',
    'followup_tasks',
    'followup_task_events',
    'ai_service_reviews',
    'client_ai_restrictions',
    'redaction_reports',
    'ai_calls',
    'ai_call_results',
    'rule_version_edits',
    'rule_sources',
    'rule_version_sources',
    'store_posting_modes',
    'system_flags',
    'post_attempts',
    'post_attempt_rule_versions',
    'post_attempt_events',
    'google_reply_observations',
    'incident_links',
    'corrective_actions',
    'corrective_action_events',
    'content_blobs',
    'post_attempt_state',
    'ai_services',
    'ai_models',
    'prompt_templates',
    'prompt_template_versions',
    'system_state_events',
    'retention_policies',
    'backup_attestations',
    'review_external_refs',
    'integration_ingest_log',
    'client_ai_consents',
    'ai_model_status_events',
    'checker_versions',
    'case_classifications',
    'fact_check_requests',
    'fact_check_events',
    'quality_review_cases',
    'quality_review_events',
    'capabilities',
    'role_capabilities',
    'gbp_locations',
    'integration_sync_state',
    'staff_availability',
    'queue_claims',
    'queue_claim_releases',
    'handover_requests',
    'handover_item_notes',
    'management_contacts',
    'management_contact_events',
    'post_diff_reviews',
    'legal_reviews',
    'anonymization_reviews',
    'notification_outbox',
    'case_category_defs',
    'legal_review_items',
    'business_hours',
    'business_holidays',
    'client_restriction_events',
    'dataset_case_withdrawals',
    'dataset_integrity_events',
    'staff_availability_ends',
    'generation_judgments',
    'rating_inputs',
    'keyword_usage_records',
    'personalization_evaluations',
    'dataset_case_labels',
    'dataset_label_confirmations',
    'keyword_bias_reports',
    'review_direction_judgments',
    'reply_candidate_sets',
    'reply_candidate_rule_versions',
    'reply_candidates',
    'approval_invalidations',
    'system_action_log',
    'reply_candidate_selection_events',
    'review_body_confirmations',
    'vault_registry'
  ]
  loop
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
-- 統合元: 最終設計v5.1:L377
do $$
declare t text;
begin
  foreach t in array array[
    'staff',
    'staff_assignments',
    'business_hours',
    'business_holidays',
    'ai_services',
    'ai_models',
    'prompt_templates',
    'issue_tags',
    'capabilities',
    'legal_review_items',
    'case_category_defs',
    'industries',
    'gbp_locations',
    'integration_sync_state',
    'draft_transitions'
  ]
  loop
    execute format('create trigger trg_hist_%1$s after update or delete on %1$I for each row execute function log_history_nokey()', t);
  end loop;
end $$;

-- ===== 2-8 権限（すべての表の作成の後に実行：旧版では v2 の途中にあり、v3 以降の表が対象外だった） =====
revoke all on all tables in schema public from anon, authenticated;
grant select on all tables in schema public to authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;   -- 今後作る表も、既定では権限なし

-- ===== v6.1 修正 F5：本文の状態（present／none／not_fetched）と矛盾する制約の置き換え =====
alter table review_revisions drop constraint chk_active_has_body;
alter table review_revisions add constraint chk_active_has_body check (state = 'deleted' or star is not null);   -- 本文の有無は、chk_body_state が、状態ごとに保証する

-- ===== v6.1 修正 F6：関数の実行権限 =====
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
alter default privileges in schema public revoke execute on functions from public, anon;


-- =====================================================================
-- v6.2 追補（2026-12-11）：セキュリティ（顧客の分離・関数の実行権限）、app_role() の置き換え、policy_settings の初期値、システム処理の記録漏れの検出
-- 修正の記録：統合版v6.2-修正記録.json／移行仕様/35
-- =====================================================================

-- ---------- G6 ポリシーの置き換え（app_role() の固定判定 → has_cap、顧客に紐づく行は app_can_access） ----------
drop policy if exists p_staff on staff;
create policy p_staff on staff for select to authenticated using (id = auth.uid() or has_cap('staff_manage') or role = 'admin' or exists (select 1 from staff_assignments a where a.staff_id = staff.id and app_can_access(a.client_id)));   -- 本人・同じ顧客の同僚・管理者（連絡先）のみ。管理者（staff_manage）は全員
drop policy if exists p_assign on staff_assignments;
create policy p_assign on staff_assignments for select to authenticated using (staff_id = auth.uid() or app_can_access(client_id));   -- 本人の割当と、自分が担当する顧客の割当のみ（管理者は全件）
drop policy if exists p_avail on staff_availability;
create policy p_avail on staff_availability for select to authenticated using (staff_id = auth.uid() or has_cap('staff_manage') or (has_cap('handover_manage') and exists (select 1 from staff_assignments a where a.staff_id = staff_availability.staff_id and app_can_access(a.client_id))));   -- 本人・同じ顧客の同僚（引き継ぎの担当）・管理者のみ
drop policy if exists p_avail_end on staff_availability_ends;
create policy p_avail_end on staff_availability_ends for select to authenticated using (ended_by = auth.uid() or has_cap('staff_manage') or (has_cap('handover_manage') and exists (select 1 from staff_availability v where v.id = availability_id)));   -- 不在の記録が見える範囲に限定
drop policy if exists p_hand on handover_requests;
create policy p_hand on handover_requests for select to authenticated using ((has_cap('handover_manage') or has_cap('staff_manage')) and (client_id is null or app_can_access(client_id)));   -- 顧客で絞る
drop policy if exists p_claims on queue_claims;
create policy p_claims on queue_claims for select to authenticated using ((has_cap('quality_review_handle') or has_cap('admin_request')) and ((ref_type = 'approval' and exists (select 1 from reply_drafts d where d.id = ref_id and app_can_access(d.client_id, d.store_id))) or (ref_type = 'quality_review' and exists (select 1 from quality_review_cases c where c.id = ref_id and app_can_access(c.client_id)))));   -- 着手の記録：対象の返信・案件の顧客で絞る
drop policy if exists p_claimr on queue_claim_releases;
create policy p_claimr on queue_claim_releases for select to authenticated using ((has_cap('quality_review_handle') or has_cap('admin_request')) and exists (select 1 from queue_claims c where c.id = claim_id));   -- 着手の記録が見える範囲に限定
drop policy if exists p_are on admin_request_events;
create policy p_are on admin_request_events for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_ar on admin_requests;
create policy p_ar on admin_requests for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_aicr on ai_call_results;
create policy p_aicr on ai_call_results for select to authenticated using (has_cap('candidate_view') and exists (select 1 from ai_calls a where a.id = call_id and app_can_access(a.client_id)));   -- ロール固定→能力。AI呼び出しの顧客で絞る
drop policy if exists p_aim on ai_models;
create policy p_aim on ai_models for select to authenticated using (has_cap('candidate_view'));   -- ロール固定→能力（全社の設定）
drop policy if exists p_air on ai_service_reviews;
create policy p_air on ai_service_reviews for select to authenticated using (has_cap('candidate_view'));   -- 同上
drop policy if exists p_ai on ai_services;
create policy p_ai on ai_services for select to authenticated using (has_cap('candidate_view'));   -- 同上
drop policy if exists p_anon on anonymization_reviews;
create policy p_anon on anonymization_reviews for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and app_can_access(source_client_id));   -- 元の顧客で絞る
drop policy if exists p_anon_txt on anonymized_texts;
create policy p_anon_txt on anonymized_texts for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and exists (select 1 from anonymization_reviews r where r.id = anonymization_review_id and app_can_access(r.source_client_id)));   -- 元の顧客で絞る
drop policy if exists p_audit on audit_log;
create policy p_audit on audit_log for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_hist on row_history;
create policy p_hist on row_history for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_bhd on business_holidays;
create policy p_bhd on business_holidays for select to authenticated using (client_id is null or app_can_access(client_id));   -- 顧客ごとのカレンダーは、その顧客のみ
drop policy if exists p_bh on business_hours;
create policy p_bh on business_hours for select to authenticated using (client_id is null or app_can_access(client_id));   -- 同上
drop policy if exists p_decide on candidate_decisions;
create policy p_decide on candidate_decisions for select to authenticated using (has_cap('candidate_view') and exists (select 1 from improvement_candidates c where c.id = candidate_id and (c.client_id is null or app_can_access(c.client_id))));   -- ロール固定→能力。候補の顧客で絞る
drop policy if exists p_opin on candidate_opinions;
create policy p_opin on candidate_opinions for select to authenticated using (has_cap('candidate_view') and exists (select 1 from improvement_candidates c where c.id = candidate_id and (c.client_id is null or app_can_access(c.client_id))));   -- 同上
drop policy if exists p_cons on client_ai_consents;
create policy p_cons on client_ai_consents for select to authenticated using (has_cap('ai_service_manage') and app_can_access(client_id));   -- 顧客で絞る
drop policy if exists p_ai_restr on client_ai_restrictions;
create policy p_ai_restr on client_ai_restrictions for select to authenticated using ((has_cap('ai_service_manage') or has_cap('candidate_view')) and app_can_access(client_id));   -- 顧客で絞る
drop policy if exists p_cre on client_restriction_events;
create policy p_cre on client_restriction_events for select to authenticated using ((has_cap('quality_review_handle') or has_cap('admin_request')) and app_can_access(client_id));   -- 顧客で絞る
drop policy if exists p_cae on corrective_action_events;
create policy p_cae on corrective_action_events for select to authenticated using (has_cap('incident_manage') and exists (select 1 from corrective_actions a join incidents i on i.id = a.incident_id where a.id = action_id and app_can_access(i.client_id)));   -- ロール固定→能力。事案の顧客で絞る
drop policy if exists p_ca on corrective_actions;
create policy p_ca on corrective_actions for select to authenticated using (has_cap('incident_manage') and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id)));   -- 同上
drop policy if exists p_csa on cross_store_authorizations;
create policy p_csa on cross_store_authorizations for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_dsact on dataset_activations;
create policy p_dsact on dataset_activations for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- ロール固定→能力。顧客で絞る
drop policy if exists p_dcl on dataset_case_labels;
create policy p_dcl on dataset_case_labels for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and exists (select 1 from dataset_cases c where c.id = case_id and (c.client_id is null or app_can_access(c.client_id))));   -- 評価データの顧客で絞る
drop policy if exists p_dcw on dataset_case_withdrawals;
create policy p_dcw on dataset_case_withdrawals for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and exists (select 1 from dataset_cases c where c.id = case_id and (c.client_id is null or app_can_access(c.client_id))));   -- 同上
drop policy if exists p_die on dataset_integrity_events;
create policy p_die on dataset_integrity_events for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and exists (select 1 from dataset_versions v where v.id = dataset_version_id and (v.client_id is null or app_can_access(v.client_id))));   -- 同上
drop policy if exists p_dlc on dataset_label_confirmations;
create policy p_dlc on dataset_label_confirmations for select to authenticated using ((has_cap('dataset_nominate') or has_cap('admin_request')) and exists (select 1 from dataset_case_labels l join dataset_cases c on c.id = l.case_id where l.id = label_id and (c.client_id is null or app_can_access(c.client_id))));   -- 同上
drop policy if exists p_eil on edit_issue_links;
create policy p_eil on edit_issue_links for select to authenticated using (has_cap('candidate_view') and exists (select 1 from edit_records e where e.id = edit_record_id and app_can_access(e.client_id)));   -- ロール固定→能力。修正の顧客で絞る
drop policy if exists p_ert on erasure_external_tasks;
create policy p_ert on erasure_external_tasks for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_erl on erasure_ledger;
create policy p_erl on erasure_ledger for select to authenticated using (has_cap('admin_request'));   -- 同上
drop policy if exists p_ere on erasure_request_events;
create policy p_ere on erasure_request_events for select to authenticated using (has_cap('admin_request'));   -- 同上
drop policy if exists p_er on erasure_requests;
create policy p_er on erasure_requests for select to authenticated using (has_cap('admin_request') and app_can_access(client_id));   -- ロール固定→能力
drop policy if exists p_er_tg on erasure_targets;
create policy p_er_tg on erasure_targets for select to authenticated using ((has_cap('erasure_intake') or has_cap('erasure_approve')) and exists (select 1 from erasure_requests r where r.id = request_id));   -- 削除要請が見える範囲に限定
drop policy if exists p_followe on followup_task_events;
create policy p_followe on followup_task_events for select to authenticated using (has_cap('incident_manage') and exists (select 1 from followup_tasks t where t.id = task_id and app_can_access(t.client_id)));   -- ロール固定→能力。顧客で絞る
drop policy if exists p_genrv on generation_rule_versions;
create policy p_genrv on generation_rule_versions for select to authenticated using (has_cap('candidate_view') and exists (select 1 from generation_runs g where g.id = generation_run_id and app_can_access(g.client_id)));   -- 同上
drop policy if exists p_incev3 on incident_events;
create policy p_incev3 on incident_events for select to authenticated using (has_cap('incident_manage') and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id)));   -- 同上
drop policy if exists p_incl on incident_links;
create policy p_incl on incident_links for select to authenticated using (has_cap('incident_manage') and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id)));   -- 同上
drop policy if exists p_insrv on inspection_rule_versions;
create policy p_insrv on inspection_rule_versions for select to authenticated using (has_cap('candidate_view') and exists (select 1 from inspections i where i.id = inspection_id and app_can_access(i.client_id)));   -- 同上
drop policy if exists p_ing on integration_ingest_log;
create policy p_ing on integration_ingest_log for select to authenticated using (has_cap('incident_manage') and app_can_access(client_id, store_id));   -- 顧客で絞る
drop policy if exists p_isync on integration_sync_state;
create policy p_isync on integration_sync_state for select to authenticated using (has_cap('incident_manage') and exists (select 1 from stores s where s.id = store_id and app_can_access(s.client_id, s.id)));   -- 店舗の顧客で絞る
drop policy if exists p_tags on issue_tags;
create policy p_tags on issue_tags for select to authenticated using (has_cap('candidate_view'));   -- ロール固定→能力（全社の設定）
drop policy if exists p_kwuse on keyword_usage_records;
create policy p_kwuse on keyword_usage_records for select to authenticated using ((has_cap('quality_review_handle') or has_cap('candidate_view')) and app_can_access(client_id, store_id));   -- 顧客で絞る
drop policy if exists p_legal on legal_reviews;
create policy p_legal on legal_reviews for select to authenticated using ((has_cap('legal_review_record') or has_cap('admin_request')) and (client_id is null or app_can_access(client_id)));   -- 顧客で絞る
drop policy if exists p_moneval on monitoring_evaluations;
create policy p_moneval on monitoring_evaluations for select to authenticated using (has_cap('candidate_view') and exists (select 1 from rule_monitorings m where m.id = monitoring_id and (m.client_id is null or app_can_access(m.client_id))));   -- ロール固定→能力。顧客で絞る
drop policy if exists p_policy on policy_settings;
create policy p_policy on policy_settings for select to authenticated using (has_cap('candidate_view'));   -- ロール固定→能力
drop policy if exists p_ptv on prompt_template_versions;
create policy p_ptv on prompt_template_versions for select to authenticated using (has_cap('candidate_view'));   -- 同上
drop policy if exists p_pt on prompt_templates;
create policy p_pt on prompt_templates for select to authenticated using (has_cap('candidate_view'));   -- 同上
drop policy if exists p_runs on regression_runs;
create policy p_runs on regression_runs for select to authenticated using (has_cap('candidate_view') and exists (select 1 from dataset_versions v where v.id = dataset_version_id and (v.client_id is null or app_can_access(v.client_id))));   -- ロール固定→能力。評価データの顧客で絞る
drop policy if exists p_results on regression_results;
create policy p_results on regression_results for select to authenticated using (has_cap('candidate_view') and exists (select 1 from regression_runs r where r.id = run_id));   -- 同上（実行が見える範囲）
drop policy if exists p_finals on regression_run_finals;
create policy p_finals on regression_run_finals for select to authenticated using (has_cap('candidate_view') and exists (select 1 from regression_runs r where r.id = run_id));   -- 同上
drop policy if exists p_ret on retention_policies;
create policy p_ret on retention_policies for select to authenticated using ((has_cap('admin_request') or has_cap('erasure_intake')) and (client_id is null or app_can_access(client_id)));   -- 顧客で絞る
drop policy if exists p_apps on rule_applications;
create policy p_apps on rule_applications for select to authenticated using (has_cap('candidate_view') and exists (select 1 from rule_sets r where r.id = rule_set_id and (r.client_id is null or app_can_access(r.client_id))));   -- ロール固定→能力。ルールの顧客で絞る
drop policy if exists p_mon on rule_monitorings;
create policy p_mon on rule_monitorings for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_views on rule_result_views;
create policy p_views on rule_result_views for select to authenticated using (has_cap('admin_request'));   -- ロール固定→能力
drop policy if exists p_src on rule_sources;
create policy p_src on rule_sources for select to authenticated using (has_cap('candidate_view'));   -- ロール固定→能力（全社の根拠）
drop policy if exists p_rve on rule_version_edits;
create policy p_rve on rule_version_edits for select to authenticated using (has_cap('candidate_view') and exists (select 1 from rule_set_versions v where v.id = rule_set_version_id and (v.client_id is null or app_can_access(v.client_id))));   -- ロール固定→能力。顧客で絞る
drop policy if exists p_rvs on rule_version_sources;
create policy p_rvs on rule_version_sources for select to authenticated using (has_cap('candidate_view') and exists (select 1 from rule_set_versions v where v.id = rule_set_version_id and (v.client_id is null or app_can_access(v.client_id))));   -- 同上
drop policy if exists p_flags on system_flags;
create policy p_flags on system_flags for select to authenticated using (has_cap('posting_stop'));   -- ロール固定→能力（品質責任者・管理者）
drop policy if exists p_rule_sets on rule_sets;
create policy p_rule_sets on rule_sets for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- ロール固定→能力
drop policy if exists p_rule_vers on rule_set_versions;
create policy p_rule_vers on rule_set_versions for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_ds on dataset_versions;
create policy p_ds on dataset_versions for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_cases on dataset_cases;
create policy p_cases on dataset_cases for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_dscand on dataset_candidates;
create policy p_dscand on dataset_candidates for select to authenticated using (has_cap('candidate_view') and app_can_access(client_id));   -- 同上
drop policy if exists p_analysis on analysis_runs;
create policy p_analysis on analysis_runs for select to authenticated using (has_cap('candidate_view') and app_can_access(client_id));   -- 同上
drop policy if exists p_cand on improvement_candidates;
create policy p_cand on improvement_candidates for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_evid on candidate_evidence;
create policy p_evid on candidate_evidence for select to authenticated using (has_cap('candidate_view') and (client_id is null or app_can_access(client_id)));   -- 同上
drop policy if exists p_blobs on content_blobs;
create policy p_blobs on content_blobs for select to authenticated using (app_can_access(client_id) and (kind <> 'reviewer_identity' or has_cap('edit_reply')));   -- ロールの存在確認→能力（全ロールが保有）
drop policy if exists p_inc3 on incidents;
create policy p_inc3 on incidents for select to authenticated using (has_cap('incident_manage') and app_can_access(client_id));   -- 同上
drop policy if exists p_follow on followup_tasks;
create policy p_follow on followup_tasks for select to authenticated using (has_cap('incident_manage') and app_can_access(client_id));   -- 同上
drop policy if exists p_aic on ai_calls;
create policy p_aic on ai_calls for select to authenticated using (has_cap('candidate_view') and app_can_access(client_id));   -- 同上
drop policy if exists p_red on redaction_reports;
create policy p_red on redaction_reports for select to authenticated using (has_cap('candidate_view') and app_can_access(client_id));   -- 同上

-- ---------- G7 スタッフの列の公開範囲：person_ref（内部の識別子）は、利用者（authenticated）に公開しない（service_role のみ） ----------
revoke select on staff from authenticated;
grant select (id, display_name, role, active, created_at, is_primary_admin) on staff to authenticated;

-- ---------- G8 関数の実行権限（F6の見直し）：利用者には、ポリシー・ビューが呼ぶ8関数（9署名）のみ。内部の関数は service_role のみ ----------
revoke execute on all functions in schema public from authenticated;
grant execute on function app_can_access(uuid, uuid), app_role(), business_minutes(timestamptz, timestamptz), business_minutes(timestamptz, timestamptz, uuid),
  current_case_class(uuid), has_cap(text), is_available(uuid, timestamptz), policy(text), reply_participants(uuid) to authenticated;
grant execute on all functions in schema public to service_role;
alter default privileges in schema public revoke execute on functions from authenticated;

-- ---------- G9 policy_settings の初期値：確定済みの SLA のみ（営業時間）。他の6キーは、根拠がないため投入しない ----------
insert into policy_settings(key, value, reason) values
  ('sla.quality_review_hours', '4', 'initial_decision'),
  ('sla.approval_hours', '8', 'initial_decision'),
  ('sla.long_wait_hours', '24', 'initial_decision');

-- ---------- G10 システム処理の記録漏れの検出：システムが作成した品質責任者確認の案件（raised_via＝ai／rule）も対象に追加 ----------
create or replace view v_system_action_gaps with (security_invoker = true) as
  select 'draft_status_events'::text as source_table, e.id as row_id, e.client_id, e.created_at from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null
  union all select 'incident_events', i.id, null::uuid, i.created_at from incident_events i where i.actor_kind = 'system' and i.system_action_id is null
  union all select 'reply_candidate_selection_events', s.id, s.client_id, s.created_at from reply_candidate_selection_events s where s.actor_kind = 'system' and s.system_action_id is null
  union all select 'quality_review_cases', q.id, q.client_id, q.created_at from quality_review_cases q
    where q.raised_via in ('ai','rule') and not exists (select 1 from system_action_log l where l.target_table = 'quality_review_cases' and l.target_id = q.id);


-- =====================================================================
-- v6.3 追補（2026-12-11）：①通知の顧客の分離 ②削除記録の先行永続化（DB外の記録簿）③バックアップの期限管理の分離 ④復元後の再適用・通常運用の禁止（ゲート） ⑤通常アプリと分離した復旧手段
-- 修正の記録：統合版v6.3-修正記録.json／移行仕様/38・39
-- =====================================================================

-- ---------- H4 通知の表：顧客の分離（client_id・scope）。既存の行は、scope='unresolved'（保留）。推測では補完しない ----------
alter table notification_outbox
  add column client_id uuid references clients(id),
  add column scope text not null default 'unresolved' check (scope in ('client','global','personal','unresolved'));
alter table notification_outbox add constraint chk_notification_scope check (
     (scope = 'client' and client_id is not null)
  or (scope = 'global' and client_id is null and kind in ('backup_attestation_due','legal_gate_lapsed'))
  or (scope = 'personal' and client_id is null and target_staff is not null)
  or (scope = 'unresolved' and client_id is null));
create table notification_unresolved (   -- 顧客を特定できなかった通知の保留の記録（追記専用。管理者が確認して、顧客を確定するか、無効にする）
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null unique references notification_outbox(id),
  reason_code text not null check (reason_code in ('no_reference','reference_not_found','reference_type_unknown')),
  recorded_at timestamptz not null default now()
);
create or replace function check_notification() returns trigger language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  if tg_op = 'UPDATE' then
    if (new.client_id is distinct from old.client_id or new.scope is distinct from old.scope or new.kind is distinct from old.kind
        or new.ref_type is distinct from old.ref_type or new.ref_id is distinct from old.ref_id or new.target_staff is distinct from old.target_staff or new.target_role is distinct from old.target_role)
       and current_setting('app.notif_migration', true) is distinct from 'on' then
      raise exception 'notification routing columns are immutable (only sent_at may change)';
    end if;
    return new;
  end if;
  if new.scope = 'client' then
    if new.ref_type = 'incident' then select client_id into c from incidents where id = new.ref_id;
    elsif new.ref_type = 'reply_draft' then select client_id into c from reply_drafts where id = new.ref_id;
    elsif new.ref_type = 'quality_review' then select client_id into c from quality_review_cases where id = new.ref_id;
    elsif new.ref_type = 'erasure_request' then select client_id into c from erasure_requests where id = new.ref_id; end if;
    if c is not null and c is distinct from new.client_id then raise exception 'notification client does not match its reference'; end if;
    if new.target_staff is not null and not exists (select 1 from staff s where s.id = new.target_staff and (s.role = 'admin' or exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = new.client_id)))
      then raise exception 'notification target is not assigned to the client'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_notification before insert or update on notification_outbox for each row execute function check_notification();
drop policy if exists p_notif on notification_outbox;
create policy p_notif on notification_outbox for select to authenticated using (
     (scope = 'client' and app_can_access(client_id) and (target_staff = auth.uid() or target_role = app_role()))
  or (scope = 'global' and has_cap('admin_request') and (target_staff = auth.uid() or target_role = app_role()))
  or (scope = 'personal' and target_staff = auth.uid())
  or (scope = 'unresolved' and has_cap('admin_request')));
-- 既存の通知の移行：参照先の行から、顧客が機械的に一意に決まるもの（事案・返信の下書き・品質責任者確認の案件）のみ設定。それ以外は保留として記録（推測しない）
create or replace function migrate_notifications_v63() returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; c uuid; moved int := 0; held int := 0; why text;
begin
  perform set_config('app.notif_migration', 'on', true);
  for r in select n.* from notification_outbox n where n.scope = 'unresolved' and not exists (select 1 from notification_unresolved u where u.notification_id = n.id) loop
    c := null; why := null;
    if r.ref_type is null or r.ref_id is null then why := 'no_reference';
    elsif r.ref_type = 'incident' then select client_id into c from incidents where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    elsif r.ref_type = 'reply_draft' then select client_id into c from reply_drafts where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    elsif r.ref_type = 'quality_review' then select client_id into c from quality_review_cases where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    else why := 'reference_type_unknown'; end if;
    if c is not null then update notification_outbox set client_id = c, scope = 'client' where id = r.id; moved := moved + 1;
    else insert into notification_unresolved(notification_id, reason_code) values (r.id, why); held := held + 1; end if;
  end loop;
  perform set_config('app.notif_migration', '', true);
  return jsonb_build_object('migrated', moved, 'held', held);
end $$;

-- ---------- H5 削除の実施記録：バックアップの期限管理を、削除から分離（確認記録に基づく。未確認を記録） ----------
alter table erasure_ledger
  alter column backup_purge_due_at drop not null,
  alter column executed_by drop not null,
  add column executed_via text not null default 'app' check (executed_via in ('app','recovery')),
  add column backup_status text not null default 'unconfirmed' check (backup_status in ('confirmed','unconfirmed')),
  add column backup_attestation_id uuid references backup_attestations(id),
  add constraint chk_ledger_backup check (backup_status <> 'confirmed' or (backup_purge_due_at is not null and backup_attestation_id is not null));

-- ---------- H6 削除の記録簿（DB外）の受領：記録簿への永続化の確認（サーバーの申告）と、対象の指紋の一致 ----------
create table erasure_journal_receipts (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  phase text not null check (phase in ('intent','completed','aborted')),
  journal_seq int not null check (journal_seq >= 1),
  entry_hash text not null check (entry_hash ~ '^[0-9a-f]{64}$'),
  targets_digest text,
  recorded_at timestamptz not null default now(),
  unique (request_id, phase),
  constraint chk_receipt_digest check (phase <> 'intent' or targets_digest is not null)
);
create or replace function check_journal_receipt() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.phase = 'intent' and new.targets_digest is distinct from erasure_targets_digest(new.request_id) then raise exception 'intent digest does not match the current targets'; end if;
  if new.phase = 'intent' and exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'aborted') then raise exception 'erasure intent was aborted'; end if;
  if new.phase = 'completed' and not exists (select 1 from erasure_ledger where request_id = new.request_id) then raise exception 'completed receipt requires the erasure to be executed'; end if;
  if new.phase = 'completed' and not exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'intent') then raise exception 'completed receipt requires an intent receipt'; end if;
  if new.phase = 'aborted' and exists (select 1 from erasure_ledger where request_id = new.request_id) then raise exception 'an executed erasure cannot be aborted'; end if;
  if new.phase = 'aborted' and not exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'intent') then raise exception 'aborted receipt requires an intent receipt'; end if;
  return new;
end $$;
create trigger trg_check_journal_receipt before insert on erasure_journal_receipts for each row execute function check_journal_receipt();
create or replace function erasure_targets_digest(p_request uuid) returns text language sql stable security definer set search_path = public as $$
  select encode(digest(coalesce((select string_agg(t.review_id::text, ',' order by t.review_id) from erasure_targets t where t.request_id = p_request), '') || '|' || r.mode || '|' || r.scope, 'sha256'), 'hex')
  from erasure_requests r where r.id = p_request
$$;
create or replace function prepare_erasure(p_request uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r erasure_requests;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;
  select * into r from erasure_requests where id = p_request;
  if r.id is null then raise exception 'erasure request not found'; end if;
  return jsonb_build_object('request_id', r.id, 'client_id', r.client_id, 'mode', r.mode, 'scope', r.scope,
    'review_ids', coalesce((select jsonb_agg(t.review_id order by t.review_id) from erasure_targets t where t.request_id = p_request), '[]'::jsonb),
    'targets_digest', erasure_targets_digest(p_request));
end $$;
create or replace function erasure_status(p_request uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('executed', exists (select 1 from erasure_ledger l where l.request_id = p_request),
    'phases', coalesce((select jsonb_agg(x.phase order by x.journal_seq) from erasure_journal_receipts x where x.request_id = p_request), '[]'::jsonb))
$$;
create or replace function record_journal_receipt(p_request uuid, p_phase text, p_seq int, p_entry_hash text, p_digest text) returns uuid
language plpgsql security definer set search_path = public as $$
declare id uuid; ex erasure_journal_receipts;
begin
  if not coalesce((select open from app_gate), false) then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;
  select * into ex from erasure_journal_receipts where request_id = p_request and phase = p_phase;
  if ex.id is not null then
    if ex.entry_hash is distinct from p_entry_hash or ex.journal_seq is distinct from p_seq then raise exception 'receipt conflict: the same phase is already recorded with a different journal entry'; end if;
    return ex.id;   -- 冪等：同じ記録は、既存の受領を返す（再実行が安全）
  end if;
  insert into erasure_journal_receipts(request_id, phase, journal_seq, entry_hash, targets_digest) values (p_request, p_phase, p_seq, p_entry_hash, p_digest) returning erasure_journal_receipts.id into id;
  return id;
end $$;

-- ---------- H7 内部の削除処理（erasure_apply）：execute_erasure と、復旧の再適用が共用。権限の確認は、呼び出し側が行う ----------
create or replace function erasure_apply(p_request uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare r erasure_requests; kinds content_kind[]; n jsonb := '{}'::jsonb; cnt int; cnt2 int; k content_kind; ids uuid[];
begin
  select * into r from erasure_requests where id = p_request;
  kinds := case r.scope when 'review_only' then array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary']::content_kind[] else array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary','reply_body','edit_diff','edit_reason','finding_quote','post_actual_text','fact_check_note','handover_note','management_note','review_decision_note','judgment_reason','evaluation_note','approval_note','selection_note','confirmation_note','case_note','incident_note']::content_kind[] end;
  perform set_config('app.erasing', 'on', true);
  foreach k in array kinds loop
    ids := collect_blob_ids(p_request, k);
    if r.mode = 'erase' then
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
      get diagnostics cnt = row_count;
    else
      -- 匿名化：匿名化文（再特定リスクの検査つき）がある行のみ置換。無い行は消去（承認：匿名化文がない場合は消去）
      update content_blobs b set body = a.anonymized_body, hmac_key = null, status = 'anonymized', erased_at = now(), erasure_request_id = p_request
        from anonymized_texts a where a.content_id = b.id and b.id = any(ids) and b.status = 'active';
      get diagnostics cnt = row_count;
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
      get diagnostics cnt2 = row_count; cnt := cnt + cnt2;
    end if;
    n := n || jsonb_build_object(k::text, cnt);
  end loop;
  perform set_config('app.erasing', 'off', true);
  return n;
end $$;

-- ---------- H8 ゲート（再適用待ち：通常運用の禁止）。管理者を含め、通常のアプリからの閲覧・書き込みを止める ----------
create table app_gate (
  singleton boolean primary key default true check (singleton),
  open boolean not null default true,
  reason_code text, changed_at timestamptz not null default now(),
  journal_verified_at timestamptz, reapply_ok_at timestamptz,
  key_fp text,                              -- 検証した記録簿の鍵の指紋（鍵そのものは保存しない）。再適用は、同じ鍵のみ
  applied_journal_seq int not null default 0   -- 再適用が反映した、記録簿の最終の連番（照合で、復元と誤検知しないため）
);
insert into app_gate default values;
alter table app_gate enable row level security;
create policy p_gate_read on app_gate for select to authenticated using (true);
grant select on app_gate to authenticated;
create or replace function app_gate_open() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select open from app_gate), false)
$$;

-- ---------- H9 復旧用の監査の記録（顧客に紐づかない。追記専用。監査ログの連鎖に統合） ----------
create table recovery_audit_log (
  id bigint generated always as identity primary key,
  operator text not null check (operator ~ '^[a-z0-9_.-]{3,40}$'),   -- 復旧操作者の識別名（コード。人の特定は、運用の記録と照合）
  operation text not null, ref_token text, params_digest text,
  result_code text not null check (result_code ~ '^[a-z0-9_ ]{1,60}$'),
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- ---------- H10 復旧用の関数（recovery_operator のみ。ゲート・app_can_access に依存しない） ----------
create or replace function recovery_guard(p_operator text, p_op text) returns void language plpgsql security definer set search_path = public as $$
begin
  if session_user <> 'recovery_operator' then raise exception 'recovery functions are only available to the recovery_operator role'; end if;
  if p_operator is null or p_operator !~ '^[a-z0-9_.-]{3,40}$' then raise exception 'operator identifier is required (a code of 3-40 characters)'; end if;
end $$;
create or replace function recovery_log(p_operator text, p_op text, p_result text, p_ref text, p_params text, p_detail jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, p_op);
  insert into recovery_audit_log(operator, operation, ref_token, params_digest, result_code, detail)
    values (p_operator, p_op, p_ref, case when p_params is null then null else encode(digest(p_params, 'sha256'), 'hex') end, p_result, coalesce(p_detail, '{}'::jsonb));
end $$;
create or replace function recovery_close_gate(p_operator text, p_reason text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, 'close_gate');
  update app_gate set open = false, reason_code = left(regexp_replace(lower(coalesce(p_reason,'unspecified')), '[^a-z0-9_ ]', '', 'g'), 60), changed_at = now(), journal_verified_at = null, reapply_ok_at = null, key_fp = null;
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'close_gate', 'closed', jsonb_build_object('reason', p_reason));
  return jsonb_build_object('open', false);
end $$;
-- 記録簿と DB の照合：DB の受領の最大の連番が、記録簿の最終の連番より小さければ、復元とみなして、ゲートを閉じる。記録簿が読めない場合も、閉じる（安全側）
create or replace function recovery_check_journal(p_operator text, p_journal_ok boolean, p_journal_last_seq int) returns jsonb language plpgsql security definer set search_path = public as $$
declare db_max int; verdict text;
begin
  perform recovery_guard(p_operator, 'check_journal');
  select greatest(coalesce(max(journal_seq), 0), (select applied_journal_seq from app_gate)) into db_max from erasure_journal_receipts;
  if not coalesce(p_journal_ok, false) then verdict := 'journal_unreadable';
  elsif coalesce(p_journal_last_seq, 0) > db_max then verdict := 'restore_detected';
  else verdict := 'consistent'; end if;
  if verdict <> 'consistent' then
    update app_gate set open = false, reason_code = verdict, changed_at = now(), journal_verified_at = null, reapply_ok_at = null, key_fp = null;
    if verdict = 'restore_detected' then insert into system_state_events(event, snapshot) values ('restore_detected', jsonb_build_object('db_max_seq', db_max, 'journal_last_seq', p_journal_last_seq)); end if;
  end if;
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'check_journal', verdict, jsonb_build_object('db_max_seq', db_max, 'journal_last_seq', p_journal_last_seq));
  return jsonb_build_object('verdict', verdict, 'db_max_seq', db_max, 'open', (select open from app_gate));
end $$;
-- 記録簿の連鎖（鍵つきHMAC）の検証：鍵は、DBに保存しない（引数）。entry_hash = HMAC(prev_hash|seq|phase|request_token|digest|mode|scope|review_tokens|ts)
create or replace function journal_entry_hash(e jsonb, p_key text) returns text language sql immutable as $$
  select encode(hmac(coalesce(e->>'prev_hash','') || '|' || (e->>'seq') || '|' || (e->>'phase') || '|' || coalesce(e->>'request_token','') || '|' || coalesce(e->>'targets_digest','') || '|' || coalesce(e->>'mode','') || '|' || coalesce(e->>'scope','') || '|' ||
    coalesce((select string_agg(x, ',' order by o) from jsonb_array_elements_text(coalesce(e->'review_tokens','[]'::jsonb)) with ordinality as t(x, o)), '') || '|' || coalesce(e->>'ts',''), p_key, 'sha256'), 'hex')
$$;
create or replace function recovery_verify_journal(p_operator text, p_entries jsonb, p_key text) returns jsonb language plpgsql security definer set search_path = public as $$
declare e jsonb; prev text := ''; i int := 0; bad int := 0; last_seq int := 0;
begin
  perform recovery_guard(p_operator, 'verify_journal');
  for e in select * from jsonb_array_elements(coalesce(p_entries, '[]'::jsonb)) loop
    i := i + 1;
    if coalesce(e->>'prev_hash','') is distinct from prev or (e->>'seq')::int is distinct from i or journal_entry_hash(e, p_key) is distinct from (e->>'entry_hash') then bad := i; exit; end if;
    prev := e->>'entry_hash'; last_seq := i;
  end loop;
  insert into recovery_audit_log(operator, operation, result_code, params_digest, detail) values (p_operator, 'verify_journal', case when bad = 0 then 'chain_valid' else 'chain_invalid' end, encode(digest(p_entries::text, 'sha256'), 'hex'), jsonb_build_object('entries', i, 'first_bad', bad));
  if bad = 0 then update app_gate set journal_verified_at = now(), key_fp = encode(hmac('key-check', p_key, 'sha256'), 'hex'); end if;
  return jsonb_build_object('valid', bad = 0, 'entries', i, 'first_bad', bad);
end $$;
-- 1件の削除（intent）の再適用：口コミの特定は、記録簿の仮名（HMAC）と、DBの全口コミのHMACの照合。aborted は呼ばない（呼び出し側で除く）
create or replace function recovery_reapply_entry(p_operator text, p_entry jsonb, p_key text) returns jsonb language plpgsql security definer set search_path = public as $$
declare req uuid; client uuid; rids uuid[]; n jsonb; created boolean := false; tok text := p_entry->>'request_token';
begin
  perform recovery_guard(p_operator, 'reapply_entry');
  if (select open from app_gate) then raise exception 'the gate must be closed before reapplying'; end if;
  if (select journal_verified_at from app_gate) is null then raise exception 'the journal chain must be verified before reapplying'; end if;
  if (select key_fp from app_gate) is distinct from encode(hmac('key-check', p_key, 'sha256'), 'hex') then raise exception 'the key differs from the key used to verify the journal'; end if;
  if p_entry->>'phase' <> 'intent' then raise exception 'only intent entries can be reapplied'; end if;
  select coalesce(array_agg(r.id), '{}'), min(r.client_id::text)::uuid into rids, client from reviews r
    where encode(hmac(r.id::text, p_key, 'sha256'), 'hex') in (select jsonb_array_elements_text(p_entry->'review_tokens'));
  if cardinality(rids) = 0 then
    insert into recovery_audit_log(operator, operation, ref_token, result_code, detail) values (p_operator, 'reapply_entry', tok, 'no_targets_in_restored_db', '{}'::jsonb);
    return jsonb_build_object('targets', 0, 'counts', '{}'::jsonb);
  end if;
  select id into req from erasure_requests where encode(hmac(id::text, p_key, 'sha256'), 'hex') = tok;
  if req is null then
    insert into erasure_requests(client_id, received_at, channel, subject_hmac, mode, scope, requested_by, origin)
      values (client, now(), 'recovery', tok, p_entry->>'mode', p_entry->>'scope', null, 'internal') returning id into req;
    created := true;
  end if;
  insert into erasure_targets(request_id, review_id) select req, x from unnest(rids) x on conflict do nothing;
  n := erasure_apply(req);
  insert into recovery_audit_log(operator, operation, ref_token, result_code, detail)
    values (p_operator, 'reapply_entry', tok, 'reapplied', jsonb_build_object('targets', cardinality(rids), 'request_recreated', created, 'counts', n));
  return jsonb_build_object('targets', cardinality(rids), 'request_recreated', created, 'counts', n);
end $$;
-- 再適用の完了の確認：全ての対象で、再度の削除が0件（有効な本文が残っていない）であること。確認できて初めて、reapply_ok_at を記録
create or replace function recovery_finish_reapply(p_operator text, p_entries jsonb, p_key text, p_journal_last_seq int) returns jsonb language plpgsql security definer set search_path = public as $$
declare e jsonb; req uuid; left_over int := 0; rem jsonb; total int := 0; checked int := 0;
begin
  perform recovery_guard(p_operator, 'finish_reapply');
  if (select open from app_gate) then raise exception 'the gate is not closed'; end if;
  if (select key_fp from app_gate) is distinct from encode(hmac('key-check', p_key, 'sha256'), 'hex') then raise exception 'the key differs from the key used to verify the journal'; end if;
  for e in select * from jsonb_array_elements(coalesce(p_entries, '[]'::jsonb)) x where x->>'phase' = 'intent'
           and not exists (select 1 from jsonb_array_elements(p_entries) y where y->>'phase' = 'aborted' and y->>'request_token' = x->>'request_token') loop
    total := total + 1;
    select id into req from erasure_requests where encode(hmac(id::text, p_key, 'sha256'), 'hex') = e->>'request_token';
    if req is not null then
      checked := checked + 1;
      select coalesce(sum(v::int), 0) into left_over from jsonb_each_text(erasure_apply(req)) as j(k, v);   -- 残っていれば、ここで消える（0なら、残りなし）
      if left_over > 0 then
        insert into recovery_audit_log(operator, operation, ref_token, result_code, detail) values (p_operator, 'finish_reapply', e->>'request_token', 'not_complete_remaining_found', jsonb_build_object('remaining', left_over));
        return jsonb_build_object('complete', false, 'remaining', left_over);
      end if;
    end if;
  end loop;
  update app_gate set reapply_ok_at = now(), applied_journal_seq = greatest(applied_journal_seq, coalesce(p_journal_last_seq, 0));
  insert into system_state_events(event, snapshot) values ('reapply_completed', jsonb_build_object('entries', total, 'checked', checked));
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'finish_reapply', 'complete', jsonb_build_object('entries', total, 'checked', checked));
  return jsonb_build_object('complete', true, 'entries', total, 'checked', checked);
end $$;
create or replace function recovery_open_gate(p_operator text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, 'open_gate');
  if (select open from app_gate) then return jsonb_build_object('open', true, 'changed', false); end if;
  if (select reapply_ok_at from app_gate) is null then
    insert into recovery_audit_log(operator, operation, result_code) values (p_operator, 'open_gate', 'refused_reapply_not_completed');
    return jsonb_build_object('open', false, 'refused', 'the gate cannot be opened before the reapply is completed');   -- 例外にすると、拒否の記録まで取り消されるため、拒否を値で返す（記録は残す）
  end if;
  update app_gate set open = true, reason_code = null, changed_at = now();
  insert into recovery_audit_log(operator, operation, result_code) values (p_operator, 'open_gate', 'opened');
  return jsonb_build_object('open', true, 'changed', true);
end $$;
alter table system_state_events drop constraint system_state_events_event_check;
alter table system_state_events add constraint system_state_events_event_check check (event in ('operational_declared','restore_detected','reapply_completed'));

-- ---------- H11 追記専用・RLS・監査（新設の表） ----------
do $$
declare t text;
begin
  foreach t in array array['erasure_journal_receipts','recovery_audit_log','notification_unresolved']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);
  end loop;
end $$;
-- H14 通知の表は、追記専用の対象だった（v6〜v6.2）が、送信済みの時刻（sent_at）を更新する設計と矛盾（更新が、すべて拒否される）。更新は、送信済みの時刻のみ（check_notification が、宛先・顧客・種類の変更を拒否）、削除は禁止
drop trigger trg_append_only on notification_outbox;
create trigger trg_no_delete_notification before delete on notification_outbox for each row execute function forbid_mutation();
create policy p_receipts on erasure_journal_receipts for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));
create policy p_recovery_audit on recovery_audit_log for select to authenticated using (has_cap('admin_request'));
create policy p_notif_unresolved on notification_unresolved for select to authenticated using (has_cap('admin_request'));

-- ---------- H12 ゲートの制限的（RESTRICTIVE）ポリシー：全137表（app_gate を除く）。既存の許可ポリシーとの「かつ」。閉鎖中は、authenticated は何も読めず、書けない ----------
create policy p_gate_restrict on admin_request_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on admin_requests as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_call_results as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_calls as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_model_status_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_models as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_service_reviews as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on ai_services as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on analysis_runs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on anonymization_reviews as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on anonymized_texts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on approval_invalidations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on approvals as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on audit_log as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on backup_attestations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on business_holidays as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on business_hours as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on candidate_decisions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on candidate_evidence as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on candidate_opinions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on capabilities as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on case_category_defs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on case_classifications as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on checker_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on client_ai_consents as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on client_ai_restrictions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on client_restriction_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on clients as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on content_blobs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on corrective_action_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on corrective_actions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on cross_store_authorization_revocations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on cross_store_authorization_stores as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on cross_store_authorizations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_activations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_candidates as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_case_labels as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_case_withdrawals as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_cases as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_integrity_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_label_confirmations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on dataset_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on draft_status_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on draft_transitions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on edit_issue_links as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on edit_reason_links as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on edit_records as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_external_tasks as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_journal_receipts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_ledger as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_request_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_requests as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on erasure_targets as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on fact_check_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on fact_check_requests as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on followup_task_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on followup_tasks as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on gbp_locations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on generation_judgments as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on generation_rule_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on generation_runs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on google_reply_observations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on handover_item_notes as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on handover_requests as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on improvement_candidates as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on incident_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on incident_links as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on incidents as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on industries as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on inspection_findings as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on inspection_rule_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on inspections as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on integration_ingest_log as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on integration_sync_state as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on issue_tags as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on keyword_bias_reports as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on keyword_usage_records as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on legal_review_items as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on legal_reviews as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on management_contact_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on management_contacts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on monitoring_evaluations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on notification_outbox as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on notification_unresolved as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on personalization_evaluations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on policy_settings as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on post_attempt_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on post_attempt_rule_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on post_attempt_state as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on post_attempts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on post_diff_reviews as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on prompt_template_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on prompt_templates as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on quality_review_cases as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on quality_review_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on queue_claim_releases as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on queue_claims as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rating_inputs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on recovery_audit_log as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on redaction_reports as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on regression_results as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on regression_run_finals as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on regression_runs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_candidate_rule_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_candidate_selection_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_candidate_sets as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_candidates as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_drafts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reply_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on retention_policies as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on review_body_confirmations as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on review_dedup_keys as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on review_direction_judgments as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on review_external_refs as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on review_revisions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on reviews as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on role_capabilities as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on row_history as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_applications as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_monitorings as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_result_views as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_set_versions as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_sets as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_sources as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_version_edits as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on rule_version_sources as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on staff as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on staff_assignments as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on staff_availability as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on staff_availability_ends as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on store_facts as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on store_posting_modes as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on stores as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on system_action_log as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on system_flags as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on system_state_events as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));
create policy p_gate_restrict on vault_registry as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));

-- ---------- H13 関数の実行権限の再設定：利用者は8関数（9署名）のみ。内部は service_role のみ。recovery_* は recovery_operator のみ ----------
-- 新設の表の読み取り権限（v6.2までの『全表への grant』より後に作る表のため、明示する。書き込みの権限は付けない）
grant select on notification_unresolved, erasure_journal_receipts, recovery_audit_log to authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function app_can_access(uuid, uuid), app_role(), business_minutes(timestamptz, timestamptz), business_minutes(timestamptz, timestamptz, uuid),
  current_case_class(uuid), has_cap(text), is_available(uuid, timestamptz), policy(text), reply_participants(uuid) to authenticated;
grant execute on all functions in schema public to service_role;
revoke execute on function recovery_guard(text, text), recovery_log(text, text, text, text, text, jsonb), recovery_close_gate(text, text), recovery_check_journal(text, boolean, int),
  recovery_verify_journal(text, jsonb, text), recovery_reapply_entry(text, jsonb, text), recovery_finish_reapply(text, jsonb, text, int), recovery_open_gate(text) from service_role;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'recovery_operator') then   -- 復旧用のロールは、環境側で作成する（Supabaseでは、別途）。最小権限：recovery_* の実行のみ
    grant usage on schema public to recovery_operator;
    grant execute on function recovery_log(text, text, text, text, text, jsonb), recovery_close_gate(text, text), recovery_check_journal(text, boolean, int),
      recovery_verify_journal(text, jsonb, text), recovery_reapply_entry(text, jsonb, text), recovery_finish_reapply(text, jsonb, text, int), recovery_open_gate(text) to recovery_operator;
  end if;
end $$;
