-- =====================================================================
-- 最終設計v5.5 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → v5.3 → v5.4 → この v5.5
-- 目的：個人情報の削除漏れを防ぐ（保管庫の種別の不足、自由記述の列、facts_snapshot、削除対象の収集の網羅）
--   方針：自由記述は原則として保管庫に置き、業務テーブルには参照IDだけを保存する。
--         業務テーブルの文字列の列は、コード形式（小文字の英数字・記号のみ。日本語の文章を入れられない）に制限する。
--   ※ コード形式の制限は、個人情報の混入を完全には防げない（英字の氏名など）。保管庫への誘導と、レビュー・テストで補う。
-- 注意：新しい評価項目・機能の追加ではない。実行前に承認が必要。`列の置き換え`により、既存の関数（note・reason を直接参照するもの）は、統合時に書き換えが必要。
-- =====================================================================

-- ---------- 1. content_kind の追加（別トランザクションで実行：列挙型の値の追加） ----------
alter type content_kind add value if not exists 'fact_check_note';
alter type content_kind add value if not exists 'handover_note';
alter type content_kind add value if not exists 'management_note';
alter type content_kind add value if not exists 'review_decision_note';
alter type content_kind add value if not exists 'judgment_reason';
alter type content_kind add value if not exists 'evaluation_note';
alter type content_kind add value if not exists 'approval_note';
alter type content_kind add value if not exists 'selection_note';
alter type content_kind add value if not exists 'confirmation_note';
alter type content_kind add value if not exists 'case_note';
-- 追加する種別と、使う列は、2章の登録表を参照。既存の11種（review_body ほか）は、変更しない。

-- ---------- 2. 保管庫の参照列の登録表（削除漏れの検出の基準） ----------
create table vault_registry (   -- 追記専用。保管庫（content_blobs）を参照する、すべての列を登録する
  table_name text not null, column_name text not null,
  content_kind content_kind not null,
  scope text not null check (scope in ('review','client')),   -- review＝口コミの削除要請・保存期限で消す／client＝顧客単位の削除・保存期限で消す
  note text,
  primary key (table_name, column_name)
);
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
-- 検出（定期的な点検・回帰テストで実行）：保管庫を参照する列（*_content_id）が、登録表に無い場合の一覧を返す。空であれば合格
create or replace function vault_registry_gaps() returns table(table_name text, column_name text)
language sql stable security definer set search_path = public as $$
  select c.table_name::text, c.column_name::text from information_schema.columns c
  where c.table_schema = 'public' and c.column_name like '%\_content\_id' escape '\\' and c.table_name <> 'vault_registry'
    and not exists (select 1 from vault_registry r where r.table_name = c.table_name and r.column_name = c.column_name)
$$;

-- ---------- 3. 自由記述の列：保管庫への移行 ----------
create or replace function is_reason_code(t text) returns boolean language sql immutable as $$
  select t ~ '^[a-z][a-z0-9_ :.()-]{0,127}$'      -- 小文字の英数字と一部の記号のみ（日本語・長文は不可）。例：inspection undetermined / case withdrawn: wrong_scope
$$;
-- 3-1 P1：理由・題名などを、コード形式のみに制限する
alter table draft_status_events add constraint chk_draft_status_events_reason_code check (reason is null or is_reason_code(reason));
alter table policy_settings add constraint chk_policy_settings_reason_code check (reason is null or is_reason_code(reason));
alter table system_flags add constraint chk_system_flags_reason_code check (reason is null or is_reason_code(reason));
alter table client_restriction_events add constraint chk_client_restriction_events_reason_code check (reason is null or is_reason_code(reason));
alter table dataset_case_withdrawals add constraint chk_dataset_case_withdrawals_reason_code check (reason is null or is_reason_code(reason));
alter table queue_claim_releases add constraint chk_queue_claim_releases_reason_code check (reason is null or is_reason_code(reason));
alter table cross_store_authorization_revocations add constraint chk_cross_store_authorization_revocations_reason_code check (reason is null or is_reason_code(reason));
alter table candidate_decisions add constraint chk_candidate_decisions_reason_code check (reason is null or is_reason_code(reason));
alter table dataset_candidates add constraint chk_dataset_candidates_reason_code check (reason is null or is_reason_code(reason));
alter table incidents add constraint chk_incidents_title_code check (title is null or is_reason_code(title));
-- 3-2 P2：旧列をコード形式のみに制限し、詳細を保管庫の列（新設）へ移す。参照先は、保管庫の行への参照（顧客の一致は store_content が固定し、RLSで守る）
alter table inspection_findings add column reason_content_id uuid references content_blobs(id);
alter table inspection_findings add column fix_hint_content_id uuid references content_blobs(id);
alter table post_attempt_events add column note_content_id uuid references content_blobs(id);
alter table fact_check_events add column note_content_id uuid references content_blobs(id);
alter table quality_review_events add column note_content_id uuid references content_blobs(id);
alter table management_contact_events add column note_content_id uuid references content_blobs(id);
alter table case_classifications add column reason_content_id uuid references content_blobs(id);
alter table incident_events add column note_content_id uuid references content_blobs(id);
alter table corrective_actions add column description_content_id uuid references content_blobs(id);
alter table corrective_action_events add column note_content_id uuid references content_blobs(id);
alter table candidate_opinions add column body_content_id uuid references content_blobs(id);
alter table candidate_decisions add column note_content_id uuid references content_blobs(id);
alter table followup_task_events add column note_content_id uuid references content_blobs(id);
alter table post_diff_reviews add column rationale_content_id uuid references content_blobs(id);
alter table dataset_label_confirmations add column comment_content_id uuid references content_blobs(id);
alter table rule_applications add column comment_content_id uuid references content_blobs(id);
alter table monitoring_evaluations add column note_content_id uuid references content_blobs(id);
alter table admin_request_events add column note_content_id uuid references content_blobs(id);
alter table erasure_request_events add column note_content_id uuid references content_blobs(id);
alter table erasure_external_tasks add column note_content_id uuid references content_blobs(id);
alter table dataset_integrity_events add column detail_content_id uuid references content_blobs(id);
alter table inspection_findings add constraint chk_inspection_findings_reason_code check (reason is null or is_reason_code(reason));
alter table inspection_findings add constraint chk_inspection_findings_fix_hint_code check (fix_hint is null or is_reason_code(fix_hint));
alter table post_attempt_events add constraint chk_post_attempt_events_unavailable_reason_code check (unavailable_reason is null or is_reason_code(unavailable_reason));
alter table post_attempt_events add constraint chk_post_attempt_events_note_code check (note is null or is_reason_code(note));
alter table fact_check_events add constraint chk_fact_check_events_note_code check (note is null or is_reason_code(note));
alter table quality_review_events add constraint chk_quality_review_events_note_code check (note is null or is_reason_code(note));
alter table management_contact_events add constraint chk_management_contact_events_note_code check (note is null or is_reason_code(note));
alter table case_classifications add constraint chk_case_classifications_reason_code check (reason is null or is_reason_code(reason));
alter table incident_events add constraint chk_incident_events_note_code check (note is null or is_reason_code(note));
alter table corrective_action_events add constraint chk_corrective_action_events_note_code check (note is null or is_reason_code(note));
alter table followup_task_events add constraint chk_followup_task_events_note_code check (note is null or is_reason_code(note));
alter table post_diff_reviews add constraint chk_post_diff_reviews_rationale_code check (rationale is null or is_reason_code(rationale));
alter table dataset_label_confirmations add constraint chk_dataset_label_confirmations_comment_code check (comment is null or is_reason_code(comment));
alter table rule_applications add constraint chk_rule_applications_comment_code check (comment is null or is_reason_code(comment));
alter table monitoring_evaluations add constraint chk_monitoring_evaluations_note_code check (note is null or is_reason_code(note));
alter table admin_request_events add constraint chk_admin_request_events_note_code check (note is null or is_reason_code(note));
alter table erasure_request_events add constraint chk_erasure_request_events_note_code check (note is null or is_reason_code(note));
alter table erasure_external_tasks add constraint chk_erasure_external_tasks_note_code check (note is null or is_reason_code(note));
alter table dataset_integrity_events add constraint chk_dataset_integrity_events_detail_code check (detail is null or is_reason_code(detail));
alter table admin_requests add constraint chk_admin_requests_reason_code check (reason is null or is_reason_code(reason));
-- 3-3 自由記述が必須だった制約の置き換え（旧：本文が空でないこと → 新：保管庫の参照があること）
alter table inspection_findings alter column reason drop not null, alter column fix_hint drop not null;
alter table inspection_findings add constraint chk_finding_explained check (reason_content_id is not null and fix_hint_content_id is not null);   -- 理由・修正方法が揃わない指摘は保存できない（保管庫の参照で判定）
alter table quality_review_events drop constraint chk_resolved;
alter table quality_review_events add constraint chk_resolved check (status <> 'resolved' or (resolution is not null and note_content_id is not null));   -- 判断には、種類と理由（保管庫）の記録が必須
alter table candidate_opinions alter column body drop not null;
alter table candidate_opinions add constraint chk_opinion_vault check (body is null and body_content_id is not null);   -- 意見の本文は、保管庫のみ
alter table corrective_actions alter column description drop not null;
alter table corrective_actions add constraint chk_action_vault check (description is null and description_content_id is not null);
-- 既存の関数のうち、上の旧列を直接参照するもの（check_quality_review_event、check_escalation_event、check_incident_close、各RPC 等）は、統合時に、
-- 保管庫の参照の有無で判定するよう書き換える（移行仕様 25章 4節の書き換え一覧）

-- ---------- 4. facts_snapshot：参照IDのみ（本文・氏名を含めない） ----------
create or replace function jsonb_refs_only(j jsonb) returns boolean language sql immutable as $$
  select not exists (select 1 from jsonb_path_query(j, 'strict $.**') v
    where jsonb_typeof(v) = 'string' and (v #>> '{}') !~ '^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[a-z][a-z0-9_.:-]{0,63}|v[0-9][0-9a-z.-]{0,31})$')
$$;   -- 文字列の値は、UUID・コード・版の記号のみ。店舗の確定情報は、店舗の情報の版のID（store_facts）で参照し、文章をコピーしない
alter table generation_runs add constraint chk_runs_snapshot_refs check (jsonb_refs_only(facts_snapshot));
alter table reply_candidate_sets add constraint chk_sets_snapshot_refs check (jsonb_refs_only(facts_snapshot));
alter table dataset_cases add constraint chk_cases_snapshot_refs check (jsonb_refs_only(facts_snapshot));

-- ---------- 5. 削除対象の収集（v5.4 の collect_blob_ids を置き換え：登録表のすべての「口コミ」範囲の列を網羅） ----------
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
-- 登録表で scope='client' の列（事案・改善候補・管理者の申請・削除要請の記録など）は、口コミに紐づかない。顧客単位の削除・保存期限の関数（collect_client_blob_ids。未定義）で扱う。
-- 口コミ由来の内容を書かない運用が前提（書いた場合は、事案の参照先の口コミの削除要請で、手動で対象に加える手順：移行仕様 25章）


-- ---------- 5b. 不具合I：事案の実行者（システム起票）：実行者を null 可にし、システム処理の記録へ接続 ----------
alter table incident_events
  alter column actor drop not null,
  add column actor_kind text not null default (case when current_setting('app.actor', true) = 'system' then 'system' else 'human' end) check (actor_kind in ('human','system')),
  add column system_action_id uuid references system_action_log(id),
  add constraint chk_incident_actor check ((actor_kind = 'human' and actor is not null) or (actor_kind = 'system' and system_action_id is not null));
-- open_incident（v5.1）は、システム起票のときに主管理者を実行者としているため、system_action_log に記録し、actor を null にする形へ置き換える（統合時）
-- 不具合Dの修正（on_review_revision の冒頭で app.actor=system を設定し、record_system_action で記録）、Cの修正（on_attempt_event を状態イベント経由に）は、関数の書き換えとして統合時に行う（移行仕様 27章）


-- ---------- 5c. システム処理の記録漏れの検出（日次の点検・回帰テストで、件数が0であることを確認） ----------
create or replace view v_system_action_gaps with (security_invoker = true) as
  select 'draft_status_events'::text as source_table, e.id as row_id, e.client_id, e.created_at from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null
  union all select 'incident_events', i.id, null::uuid, i.created_at from incident_events i where i.actor_kind = 'system' and i.system_action_id is null
  union all select 'reply_candidate_selection_events', s.id, s.client_id, s.created_at from reply_candidate_selection_events s where s.actor_kind = 'system' and s.system_action_id is null;
-- v5.4 の v_system_events_without_action は、この view に統合する（統合時に削除）。件数が0でない場合は、事案（system_action_gap）を起票する（verify_system_action_coverage。定期ジョブ）


-- ---------- 5d. execute_erasure の置き換え：①新しい種別を対象に追加 ②匿名化で、匿名化した本文が無い行が「何もされず残る」不具合の修正（残りは消去） ----------
create or replace function execute_erasure(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r erasure_requests; kinds content_kind[]; n jsonb := '{}'::jsonb; cnt int; k content_kind; ids uuid[];
begin
  if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
  select * into r from erasure_requests where id = p_request;
  if not exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status = 'approved' and e.actor <> auth.uid())
  then raise exception 'needs approval by another admin'; end if;
  if exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status in ('executed','rejected')) then raise exception 'closed'; end if;
  kinds := case r.scope
    when 'review_only' then array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary']::content_kind[]
    else array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary',
               'reply_body','edit_diff','edit_reason','finding_quote','post_actual_text',
               'fact_check_note','handover_note','management_note','review_decision_note','judgment_reason','evaluation_note',
               'approval_note','selection_note','confirmation_note','case_note','incident_note']::content_kind[] end;
  perform set_config('app.erasing', 'on', true);
  foreach k in array kinds loop
    ids := collect_blob_ids(p_request, k);
    if r.mode = 'erase' then
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
      get diagnostics cnt = row_count;
    else
      -- 匿名化：人が確認した匿名化文（anonymized_texts）がある行は、置き換える
      update content_blobs b set body = a.anonymized_body, hmac_key = null, status = 'anonymized', erased_at = now(), erasure_request_id = p_request
        from anonymized_texts a where a.content_id = b.id and b.id = any(ids) and b.status = 'active';
      get diagnostics cnt = row_count;
      -- 匿名化文が無い行（メモ・理由など、匿名化しても価値がない種別を含む）は、消去する（修正：従来は、何もされずに本文が残っていた）
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
    end if;
    n := n || jsonb_build_object(k::text, cnt);
  end loop;
  perform set_config('app.erasing', 'off', true);
  insert into erasure_ledger(request_id, executed_by, counts_by_kind, mode, backup_purge_due_at)
    values (p_request, auth.uid(), n, r.mode, current_date + ((policy('backup.retention_days'))::int));
  insert into erasure_request_events(request_id, status, note) values (p_request, 'executed', 'executed');
  insert into erasure_external_tasks(request_id, kind, due_on) values
    (p_request, 'backup_expiry', current_date + ((policy('backup.retention_days'))::int)),
    (p_request, 'llm_provider_deletion_request', current_date + 14),
    (p_request, 'google_reply_removal', current_date + 14);
end $$;
-- 匿名化（anonymize）の運用：本文（口コミ・返信・評価データ）は、二者で確認した匿名化文に置き換える。理由・メモなどの種別は、匿名化文を作らず消去する。

-- ---------- 6. 追記専用・RLS ----------
do $
declare t text;
begin
  foreach t in array array['vault_registry']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
end $;
create policy p_vreg on vault_registry for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));
