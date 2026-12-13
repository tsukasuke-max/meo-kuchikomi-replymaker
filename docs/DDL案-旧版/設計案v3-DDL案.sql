-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v3（v2 への差分パッチ）
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 使い方：v2（設計案v2-DDL案.sql）はまだ実行されていないため、本パッチの
--   「v2から置き換え」は概念上の差分。実装時に v2 と v3 を統合した1本のDDLにする
-- 注意：ALTER TYPE ... ADD VALUE は、同一トランザクション内でその値を使えない。統合時に型を先に定義する
-- =====================================================================

-- ---------- P1. 型の追加・変更 ----------
alter type draft_status add value if not exists 'stale_review';   -- 元の口コミが変更・削除された
alter type draft_status add value if not exists 'posted';         -- 投稿済み（投稿の確認が取れた）
create type content_kind as enum (
  'review_body','reviewer_identity','redacted_body','reply_body','edit_diff','edit_reason',
  'finding_quote','dataset_text','evidence_summary','post_actual_text','incident_note');
create type incident_kind as enum (
  'critical_fact_error','posted_text_diverged','double_post_blocked','double_post_detected','post_unknown_overdue',
  'review_changed_after_post','external_reply_changed','pii_exposure','ai_service_violation','integrity_check_failed','other');

-- ---------- P2. 契約主体法人（顧客）と、横断分析の承認 ----------
-- clients ＝ 契約主体となる法人単位。別法人は、代表者が同じでも別の行（代表者名は識別に使わない）
alter table clients
  add column legal_entity_type text not null default 'corporation' check (legal_entity_type in ('corporation','sole_proprietor','other')),
  add column corporate_number text,                       -- 法人番号（13桁）。個人事業主などは null
  add column entity_note text,
  add constraint chk_corp_no check (corporate_number is null or corporate_number ~ '^[0-9]{13}$'),
  drop column cross_store_analysis, drop column cross_store_basis,
  drop column cross_store_confirmed_by, drop column cross_store_confirmed_at;
create unique index ux_clients_corp on clients(corporate_number) where corporate_number is not null;

-- 横断分析の承認（対象法人・店舗・利用目的・承認者・有効期間。いずれも必須）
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
create table cross_store_authorization_stores (
  authorization_id uuid not null, client_id uuid not null, store_id uuid not null,
  primary key (authorization_id, store_id),
  foreign key (authorization_id, client_id) references cross_store_authorizations(id, client_id),
  foreign key (store_id, client_id) references stores(id, client_id)
);
create table cross_store_authorization_revocations (
  authorization_id uuid primary key references cross_store_authorizations(id),
  revoked_by uuid not null default auth.uid() references staff(id), reason text not null, created_at timestamptz not null default now()
);
-- v2 の check_analysis_run を置き換え：複数店舗の分析は、有効な承認が全店舗・分析の目的・実行時点を覆うこと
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
alter table analysis_runs add column purpose text not null default 'rule_improvement';

-- ---------- P3. 二者承認（管理者自身の重要な操作は、別の管理権限者が承認） ----------
create table admin_requests (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('policy_change','cross_store_authorization','ai_service_approval','dataset_activation',
                                      'erasure_execution','posting_mode_api','posting_resume','rule_apply_override_none')),
  client_id uuid, payload jsonb not null, reason text not null,
  requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create table admin_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references admin_requests(id),
  status text not null check (status in ('approved','rejected','executed','cancelled')),
  actor uuid not null default auth.uid() references staff(id), note text, created_at timestamptz not null default now()
);
create or replace function check_admin_request_event() returns trigger language plpgsql security definer set search_path = public as $$
declare req admin_requests;
begin
  select * into req from admin_requests where id = new.request_id;
  if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
  if new.status = 'approved' and new.actor = req.requested_by then raise exception 'self-approval is not allowed'; end if;
  if new.status = 'executed' and not exists (select 1 from admin_request_events e where e.request_id = new.request_id and e.status = 'approved')
  then raise exception 'not approved'; end if;
  return new;
end $$;
create trigger trg_check_admin_request_event before insert on admin_request_events for each row execute function check_admin_request_event();
-- v2 の policy_settings への直接 INSERT は廃止。設定の変更は、admin_requests(kind='policy_change') の承認後に、実行関数が追記する
-- [骨格] execute_admin_request(request_id)：kind ごとに、承認の確認→対象の追記→executed イベント、を同一トランザクションで行う

-- ---------- P4. 個人情報の分離（コンテンツ保管庫）と、削除・匿名化 ----------
-- 業務・監査の記録（追記専用）は、本文の代わりに content_id と content_digest だけを持つ。
-- 本文・投稿者情報は content_blobs にのみ置く。削除・匿名化は、ここだけを変更する（唯一の「可変」領域）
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
create or replace function store_content(p_client uuid, p_kind content_kind, p_body text) returns uuid
language plpgsql security definer set search_path = public as $$
declare k text := encode(gen_random_bytes(32), 'hex'); id uuid;
begin
  insert into content_blobs(client_id, kind, body, hmac_key, digest)
  values (p_client, p_kind, p_body, k, encode(hmac(p_body, k, 'sha256'), 'hex')) returning content_blobs.id into id;
  return id;
end $$;
create or replace function guard_blob() returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then raise exception 'blobs are never deleted; they are emptied by erasure'; end if;
  if current_setting('app.erasing', true) is distinct from 'on' then raise exception 'blob changes only through erasure'; end if;
  if new.id <> old.id or new.client_id <> old.client_id or new.kind <> old.kind or new.digest <> old.digest or new.created_at <> old.created_at
     or new.status = 'active' then raise exception 'only erasure/anonymization is allowed'; end if;
  return new;
end $$;
create trigger trg_guard_blob before update or delete on content_blobs for each row execute function guard_blob();
create trigger trg_blob_trunc before truncate on content_blobs for each statement execute function forbid_mutation();

-- v2 のテーブルから本文列を除き、保管庫への参照に置き換える
alter table reviews
  drop column body, drop column reviewer_name, drop column star, drop column posted_at,
  add column google_review_ref text,                         -- Google 側の口コミの識別子（手動取り込みでは null）
  add column source text not null default 'manual' check (source in ('manual','api'));
-- 最新の版は、可変の列では持たない（reviews は追記専用のため）。関数 current_revision_id(review_id) で、revision_no が最大の版を求める（v5.1 の修正）
create unique index ux_reviews_gref on reviews(store_id, google_review_ref) where google_review_ref is not null;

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
create or replace function current_revision_id(p_review uuid) returns uuid language sql stable security definer set search_path = public as $$
  select id from review_revisions where review_id = p_review order by revision_no desc limit 1
$$;

alter table reply_drafts add column based_on_revision_id uuid not null references review_revisions(id),
                         add column supersedes_draft_id uuid references reply_drafts(id);
alter table reply_versions
  drop column body, add column body_content_id uuid not null, add column body_digest text not null,
  add foreign key (body_content_id, client_id) references content_blobs(id, client_id);
alter table edit_records
  drop column diff, drop column reason_text,
  add column diff_content_id uuid not null, add column reason_content_id uuid,
  add foreign key (diff_content_id, client_id) references content_blobs(id, client_id),
  add foreign key (reason_content_id, client_id) references content_blobs(id, client_id);
alter table inspection_findings
  drop column quote, add column quote_content_id uuid,
  add foreign key (quote_content_id, client_id) references content_blobs(id, client_id);
  -- reason / fix_hint は、本文を引用せず位置参照で書くよう、検査プロンプトで指示する（引用が混入した場合は個別に削除）
alter table dataset_cases
  drop column review_body, drop column reply_body,
  add column review_content_id uuid, add column reply_content_id uuid;
alter table candidate_evidence drop column summary, add column summary_content_id uuid;

-- 修正理由の必須検査（v2 の check_edit_reason を置き換え：理由本文は保管庫から確認）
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

-- 削除要請
create table erasure_requests (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  received_at timestamptz not null, channel text not null,           -- 受付経路（個人名は書かない）
  subject_hmac text not null,                                        -- 本人の識別情報を、サーバー鍵のHMACにしたもの（重複受付の検知用。元の識別情報は保存しない）
  mode text not null check (mode in ('erase','anonymize')),
  scope text not null check (scope in ('review_only','review_and_derived')),
  requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create table erasure_targets (
  request_id uuid not null references erasure_requests(id), review_id uuid not null references reviews(id),
  primary key (request_id, review_id)
);
create table erasure_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  status text not null check (status in ('approved','rejected','executed')),
  actor uuid not null default auth.uid() references staff(id), note text, created_at timestamptz not null default now()
);
create table erasure_ledger (   -- 個人情報を再現できない形の実施記録（件数と種別のみ。本人・本文・ダイジェストの対応は残さない）
  request_id uuid primary key references erasure_requests(id),
  executed_by uuid not null, executed_at timestamptz not null default now(),
  counts_by_kind jsonb not null, mode text not null,
  backup_purge_due_at date not null           -- 復元用バックアップから消える期限（保持期間の終了日）
);
create table erasure_external_tasks (   -- DBの外にある写しへの対応（人が実施し、完了を記録）
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  kind text not null check (kind in ('google_reply_removal','llm_provider_deletion_request','backup_expiry','export_files','other')),
  due_on date, status text not null default 'open' check (status in ('open','done','not_applicable')), note text
);
-- 削除の実行：管理者が実行し、承認は別の管理者（要請者・承認者・実行者のうち、承認者は実行者と別）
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
               'reply_body','edit_diff','edit_reason','finding_quote','post_actual_text']::content_kind[] end;
  perform set_config('app.erasing', 'on', true);
  -- [骨格] collect_blob_ids(review_id, kinds)：口コミ→版→返信→修正→検査→投稿→データセットケース→根拠 をたどり、対象の content_id を集める
  foreach k in array kinds loop
    select coalesce(array_agg(x), '{}') into ids from unnest(collect_blob_ids(p_request, k)) x;
    if r.mode = 'erase' then
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
    else
      -- 匿名化：匿名化した本文（人が確認済みのもの）に置き換える。原本は消える
      update content_blobs b set body = a.anonymized_body, hmac_key = null, status = 'anonymized', erased_at = now(), erasure_request_id = p_request
        from anonymized_texts a where a.content_id = b.id and b.id = any(ids) and b.status = 'active';
    end if;
    get diagnostics cnt = row_count; n := n || jsonb_build_object(k::text, cnt);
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
create table anonymized_texts (content_id uuid primary key references content_blobs(id), anonymized_body text not null,
  prepared_by uuid not null default auth.uid(), checked_by uuid not null, check (prepared_by <> checked_by));  -- 匿名化文の作成者と確認者は別人
-- 復元時：バックアップから復元した直後に、erasure_ledger に基づく再削除を必ず実行する（[骨格] reapply_erasures）

-- ---------- P5. 口コミの更新・削除への対応 ----------
create or replace function on_review_revision() returns trigger language plpgsql security definer set search_path = public as $$
declare d record; prev_digest text;
begin
  select body_digest into prev_digest from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1;
  if new.revision_no > 1 and (new.state = 'deleted' or new.body_digest is distinct from prev_digest or new.star is distinct from
      (select star from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1)) then
    -- 投稿前の返信：承認を停止（古い情報に基づく返信を承認・投稿させない）
    for d in select id, client_id, current_status from reply_drafts
             where review_id = new.review_id and current_status in ('drafted','inspecting','needs_fix','awaiting_approval','approved','needs_human','needs_recheck','rejected') loop
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason)
        values (d.client_id, d.id, d.current_status, 'stale_review', null, 'review revision ' || new.revision_no || ' (' || new.state || ')');
    end loop;
    -- 投稿済みの返信：状態は変えず、品質責任者の確認タスクを作る
    insert into followup_tasks(client_id, kind, ref_type, ref_id)
      select p.client_id, case when new.state = 'deleted' then 'review_deleted_after_post' else 'review_edited_after_post' end, 'reply_draft', p.draft_id
      from post_attempt_state s join post_attempts p on p.id = s.attempt_id
      where p.review_id = new.review_id and s.state = 'succeeded';
  end if;
  return new;
end $$;
create trigger trg_on_review_revision after insert on review_revisions for each row execute function on_review_revision();
create table followup_tasks (
  id uuid primary key default gen_random_uuid(), client_id uuid not null,
  kind text not null, ref_type text not null, ref_id uuid not null, created_at timestamptz not null default now()
);
create table followup_task_events (
  id uuid primary key default gen_random_uuid(), task_id uuid not null references followup_tasks(id),
  status text not null check (status in ('in_progress','resolved','not_needed')), note text not null,
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
-- 追加の遷移（stale_review は、その返信の終端。口コミが残っていれば、新しい返信（supersedes_draft_id）を作る）
insert into draft_transitions values
 ('drafted','stale_review','{system}'),('inspecting','stale_review','{system}'),('needs_fix','stale_review','{system}'),
 ('awaiting_approval','stale_review','{system}'),('approved','stale_review','{system}'),('needs_human','stale_review','{system}'),
 ('needs_recheck','stale_review','{system}'),('rejected','stale_review','{system}'),
 ('approved','posted','{system}');

-- ---------- P6. 外部LLM：サービスの管理、送信の記録、個人情報の除去 ----------
create table ai_services (
  id uuid primary key default gen_random_uuid(),
  provider text not null, product text not null, unique (provider, product)
);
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
create table client_ai_restrictions (   -- 顧客ごとの追加制限（処理地域・使用禁止サービス）。追記、最新が有効
  id uuid primary key default gen_random_uuid(), client_id uuid not null references clients(id),
  allowed_regions text[], disallowed_service_ids uuid[] not null default '{}',
  set_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);
create table ai_models (
  id uuid primary key default gen_random_uuid(),
  service_id uuid not null references ai_services(id),
  model_id text not null,                      -- 送信時に指定する識別子。日付つき等の固定版を原則とし、"latest" 等の可変の別名は不可
  family text not null,                        -- 系統（生成と検査を別系統にするための区分）
  status text not null default 'candidate' check (status in ('candidate','approved','retired')),
  unique (service_id, model_id), constraint chk_pinned check (model_id !~* '(latest|default)')
);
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
create table prompt_templates (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('generation','inspection','analysis','redaction')), name text not null, unique (kind, name)
);
create table prompt_template_versions (
  id uuid primary key default gen_random_uuid(),
  template_id uuid not null references prompt_templates(id), version_no int not null,
  body text not null, body_hash text not null,
  status text not null default 'draft' check (status in ('draft','frozen')),
  change_reason text not null, created_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  unique (template_id, version_no)
);
create or replace function guard_prompt_version() returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then raise exception 'prompt versions are never deleted'; end if;
  if tg_op = 'INSERT' then new.status := 'draft'; new.body_hash := encode(digest(new.body,'sha256'),'hex'); return new; end if;
  if old.status = 'frozen' then raise exception 'frozen prompt version is immutable'; end if;
  new.body_hash := encode(digest(new.body,'sha256'),'hex');
  return new;
end $$;
create trigger trg_guard_prompt before insert or update or delete on prompt_template_versions for each row execute function guard_prompt_version();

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
create table ai_call_results (
  call_id uuid primary key references ai_calls(id),
  status text not null check (status in ('ok','error','blocked')),
  provider_reported_model text,                            -- 応答に含まれる、実際に処理した版（指定と異なる場合は、検知して警告）
  input_tokens int, output_tokens int, cost_usd numeric(10,4),
  finished_at timestamptz not null default now(), error_code text
);
create or replace function begin_ai_call(p_client uuid, p_purpose text, p_model uuid, p_prompt uuid, p_pipeline uuid,
                                         p_params jsonb, p_input_digest text, p_classes text[], p_redaction uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare m ai_models; rv ai_service_reviews; res jsonb; id uuid; ra text[]; dis uuid[];
begin
  select * into m from ai_models where id = p_model;
  if m.status <> 'approved' then raise exception 'model not approved'; end if;
  select * into rv from ai_service_reviews where service_id = m.service_id order by created_at desc, id desc limit 1;
  if rv.status <> 'approved' or rv.valid_until < current_date then raise exception 'ai service not approved or review expired'; end if;
  if not (p_classes <@ rv.allowed_data_classes) then raise exception 'data class not allowed for this service'; end if;
  select allowed_regions, disallowed_service_ids into ra, dis from client_ai_restrictions where client_id = p_client order by created_at desc limit 1;
  if ra is not null and not (rv.processing_region = any(ra)) then raise exception 'region not allowed for this client'; end if;
  if dis is not null and m.service_id = any(dis) then raise exception 'service disallowed for this client'; end if;
  -- 口コミ本文を送る用途は、除去の記録が必須（要人手確認のものは、人が確認するまで送れない）
  if 'review_text_redacted' = any(p_classes) then
    if p_redaction is null then raise exception 'redaction report required'; end if;
    if exists (select 1 from redaction_reports r where r.id = p_redaction and r.client_id = p_client and r.residual_risk = 'needs_human' and r.human_checked_at is null)
    then raise exception 'human check of redaction required'; end if;
  end if;
  if 'reviewer_name' = any(p_classes) or 'reviewer_profile' = any(p_classes) then raise exception 'reviewer identity must not be sent'; end if;
  insert into ai_calls(client_id, purpose, ai_model_id, service_review_id, prompt_template_version_id, pipeline_version_id,
                       request_params, input_digest, data_classes, redaction_report_id)
  values (p_client, p_purpose, p_model, rv.id, p_prompt, p_pipeline, p_params, p_input_digest, p_classes, p_redaction) returning ai_calls.id into id;
  return id;
end $$;
-- 限界：DBは「アプリが実際に承認済みサービスだけを呼ぶ」ことまでは強制できない。
--   対策：LLMのAPIキーは、ゲートウェイ（サーバーの単一モジュール）だけが保持し、begin_ai_call が成功しない限り呼び出さない構成にする。
--   台帳とプロバイダーの利用明細を、月次で突き合わせる（未記録の利用の検知）

-- 生成の指示文・モデル・パラメーターは「パイプライン構成」として、ルールと同じ版管理・回帰テスト・適用の枠組みに載せる
alter table rule_sets add column kind text not null default 'rules' check (kind in ('rules','pipeline'));
drop index if exists ux_rule_sets;
create unique index ux_rule_sets on rule_sets (
  kind, coalesce(client_id,'00000000-0000-0000-0000-000000000000'::uuid), scope,
  coalesce(industry_id,'00000000-0000-0000-0000-000000000000'::uuid), coalesce(review_type,''),
  coalesce(store_id,'00000000-0000-0000-0000-000000000000'::uuid));
-- pipeline の content 例：{"generation":{"prompt_version_id":"…","prompt_hash":"…","model_id":"…","params":{…}},
--                          "inspection":{"prompt_version_id":"…","prompt_hash":"…","model_id":"…","params":{…}}}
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
create trigger trg_check_pipeline before insert or update on rule_set_versions for each row execute function check_pipeline_content();

alter table generation_runs drop column prompt_version, drop column model_name, add column ai_call_id uuid not null references ai_calls(id);
alter table inspections drop column model_name, add column ai_call_id uuid references ai_calls(id);   -- 決定的チェックのみの検査は null
alter table analysis_runs drop column model_name, add column ai_call_id uuid references ai_calls(id);
alter table regression_runs drop column model_name;
alter table regression_results add column ai_call_id uuid references ai_calls(id);
-- モデル／指示文が変わる場合：新しい pipeline 版を作り、ルールと同じ回帰テスト（R0〜R8）に合格してから、apply_rule_version で適用する

-- ---------- P7. 自己承認の禁止 ----------
create or replace function role_rank(r staff_role) returns int language sql immutable as $$
  select case r when 'operator' then 1 when 'quality_lead' then 2 when 'admin' then 3 end
$$;
-- 返信に関与した人（担当者、手動版の作成者、人が実行した状態の変更の実行者）
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, rank int)
language sql stable security definer set search_path = public as $$
  select distinct s.id, role_rank(s.role) from staff s where s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind = 'manual'
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status in ('inspecting')
  )
$$;
-- v2 の check_approval を置き換え
create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid; my int; need int; maxp int; important boolean; d reply_drafts; rev review_revisions;
begin
  my := role_rank(app_role());
  if my is null or my < 2 then raise exception 'not allowed'; end if;
  if new.decision = 'rejected' and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.decision = 'approved' then
    select * into d from reply_drafts where id = new.draft_id;
    select id into latest from reply_versions where draft_id = new.draft_id order by version_no desc limit 1;
    if latest is distinct from new.version_id then raise exception 'only the latest version can be approved'; end if;
    if not exists (select 1 from (select verdict, has_critical from inspections where version_id = new.version_id order by created_at desc limit 1) q
                   where q.verdict = 'pass' and not q.has_critical) then raise exception 'latest inspection must pass without critical findings'; end if;
    -- 元の口コミが最新で、削除されていないこと
    select r.* into rev from review_revisions r where r.id = current_revision_id(d.review_id);
    if rev.id is distinct from d.based_on_revision_id or rev.state <> 'active' then raise exception 'review changed; approval is stopped'; end if;
    -- 自己承認の禁止：関与者は承認できない。必要な役割は、関与者の最上位より上（管理者の重要な修正は、別の管理者）
    if exists (select 1 from reply_participants(new.draft_id) p where p.staff_id = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
    select max(rank) into maxp from reply_participants(new.draft_id);
    important := exists (select 1 from edit_records e where e.draft_id = new.draft_id and (e.critical_flag or e.confirmed_fact_changed));
    need := case coalesce(maxp,1) when 1 then 2 when 2 then 3 else case when important then 3 else 2 end end;
    if my < need then raise exception 'approver role is insufficient (need rank %)', need; end if;
  end if;
  return new;
end $$;
-- 承認待ち：承認できる人がいない場合も、状態は「承認待ち」のまま。自動で承認されない
create or replace view v_approval_queue as
  select d.id as draft_id, d.client_id, d.store_id, max(e.created_at) as waiting_since,
         (select count(*) from staff s where s.active and role_rank(s.role) >= (
            select case coalesce(max(p.rank),1) when 1 then 2 else 3 end from reply_participants(d.id) p)
            and not exists (select 1 from reply_participants(d.id) p2 where p2.staff_id = s.id)
            and (s.role = 'admin' or exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = d.client_id))) as eligible_approvers
  from reply_drafts d join draft_status_events e on e.draft_id = d.id and e.to_status = 'awaiting_approval'
  where d.current_status = 'awaiting_approval' group by d.id;
-- eligible_approvers = 0 の行は、管理者のダッシュボードで警告する

-- ルール適用・改善候補の判断：編集した人は適用・判断できない
create table rule_version_edits (   -- ルール版の編集者の記録（追記）
  id bigint generated always as identity primary key,
  rule_set_version_id uuid not null references rule_set_versions(id), editor uuid not null default auth.uid(), content_hash text not null, created_at timestamptz not null default now()
);
-- apply_rule_version の追加条件（v2 の関数に挿入）：
--   if exists (select 1 from rule_version_edits e where e.rule_set_version_id = p_version and e.editor = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
--   ＝ 管理者が自分で編集したルール版は、別の管理者でなければ適用できない。品質責任者が編集した版は、どの管理者も適用できる
-- check_decision の追加条件（v2 の関数に挿入）：
--   if c.origin = 'manual' and c.created_by = auth.uid() then raise exception 'self-approval is not allowed'; end if;

-- ---------- P8. 全社共通ルールの根拠（実データ以外の根拠） ----------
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
create table rule_version_sources (
  rule_set_version_id uuid not null references rule_set_versions(id), rule_source_id uuid not null references rule_sources(id),
  primary key (rule_set_version_id, rule_source_id)
);
-- v2 の check_evidence を置き換え：全社共通の候補は、rule_source（または一般化した架空ケース）のみ。顧客の候補は、その顧客の実例
alter table candidate_evidence drop constraint candidate_evidence_source_type_check;
alter table candidate_evidence add constraint candidate_evidence_source_type_check
  check (source_type in ('edit_record','inspection_finding','dataset_case','rule_source'));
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
-- 全社共通ルール版の適用条件（apply_rule_version に挿入）：
--   rule_version_sources に1件以上。withdrawn／stale の根拠を含まない。official_guideline は confirmed_at が policy('source.max_age_days') 以内
-- 既存の顧客データを根拠にした「全社共通」への昇格は、不可（実データは、その顧客の範囲内でのみ利用）

-- ---------- P9. Google 投稿の記録・二重投稿の防止・結果不明の再確認 ----------
create table store_posting_modes (   -- 店舗ごとの投稿方式（追記。最新が有効）。api への変更は二者承認＋公式API利用の承認後のみ
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, mode text not null check (mode in ('manual','api')),
  google_location_ref text, admin_request_id uuid, set_by uuid not null default auth.uid(), created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id),
  constraint chk_api_needs_req check (mode = 'manual' or (admin_request_id is not null and google_location_ref is not null))
);
create table system_flags (   -- 緊急停止（投稿）。停止は管理者1名で即時、再開は二者承認
  id uuid primary key default gen_random_uuid(),
  scope text not null check (scope in ('global','client','store')), scope_ref uuid,
  flag text not null check (flag in ('posting_enabled','ai_calls_enabled')), value boolean not null,
  reason text not null, set_by uuid not null default auth.uid(), admin_request_id uuid, created_at timestamptz not null default now(),
  constraint chk_resume_needs_req check (value = false or admin_request_id is not null)
);
create or replace function flag_enabled(p_flag text, p_client uuid, p_store uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(bool_and(v), true) from (
    select distinct on (scope, scope_ref) value as v from system_flags
    where flag = p_flag and ((scope = 'global') or (scope = 'client' and scope_ref = p_client) or (scope = 'store' and scope_ref = p_store))
    order by scope, scope_ref, created_at desc) q
$$;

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
create table post_attempt_rule_versions (   -- 投稿時点で適用していた品質ルール・パイプラインの版（生成・検査に使った版を転記）
  attempt_id uuid not null references post_attempts(id), rule_set_version_id uuid not null references rule_set_versions(id),
  role text not null check (role in ('generation','inspection')), primary key (attempt_id, rule_set_version_id, role)
);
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
create table post_attempt_state (   -- 二重投稿防止の要。post_attempt_events のトリガーからのみ更新
  attempt_id uuid primary key references post_attempts(id),
  review_id uuid not null, kind text not null,
  state text not null check (state in ('in_progress','unknown','succeeded','failed','abandoned')),
  updated_at timestamptz not null default now()
);
-- 同じ口コミに、同時に進行中／結果不明の投稿は1件まで。最初の投稿（initial）は、成功済みを含めて1件まで
create unique index ux_post_open    on post_attempt_state(review_id) where state in ('in_progress','unknown');
create unique index ux_post_initial on post_attempt_state(review_id) where kind = 'initial' and state in ('in_progress','unknown','succeeded');

create or replace function guard_attempt_state() returns trigger language plpgsql as $$
begin if pg_trigger_depth() < 2 then raise exception 'post state changes only via events'; end if; return new; end $$;
create trigger trg_guard_attempt_state before update on post_attempt_state for each row execute function guard_attempt_state();
create trigger trg_no_del_attempt_state before delete on post_attempt_state for each row execute function forbid_mutation();

create or replace function on_attempt_created() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into post_attempt_state(attempt_id, review_id, kind, state) values (new.id, new.review_id, new.kind, 'in_progress');  -- ここで一意索引が二重投稿を拒否する
  return new;
end $$;
create trigger trg_on_attempt_created after insert on post_attempts for each row execute function on_attempt_created();

create or replace function on_attempt_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur text; nxt text; a post_attempts;
begin
  select state into cur from post_attempt_state where attempt_id = new.attempt_id for update;
  select * into a from post_attempts where id = new.attempt_id;
  nxt := case
    when cur = 'in_progress' and new.event = 'succeeded' then 'succeeded'
    when cur = 'in_progress' and new.event = 'failed' then 'failed'
    when cur = 'in_progress' and new.event = 'unknown' then 'unknown'
    when cur = 'in_progress' and new.event = 'abandoned' then 'abandoned'        -- 理由必須・投稿されていないことの確認後のみ（下）
    when cur = 'unknown' and new.event = 'confirmed_posted' then 'succeeded'
    when cur = 'unknown' and new.event = 'confirmed_not_posted' then 'failed'
    else null end;
  if nxt is null then raise exception 'invalid post event % in state %', new.event, cur; end if;
  if new.event = 'abandoned' and coalesce(btrim(new.note),'') = '' then raise exception 'reason required'; end if;
  update post_attempt_state set state = nxt, updated_at = now() where attempt_id = new.attempt_id;
  if nxt = 'succeeded' then
    update reply_drafts set current_status = 'posted' where id = a.draft_id and current_status = 'approved';  -- 状態遷移関数経由に統合（[骨格]）
    if new.actual_digest is distinct from a.approved_body_digest then
      -- 承認された文章と、実際に投稿された文章が異なる：重大事案として自動起票（[骨格] open_incident('posted_text_diverged')）
      perform open_incident(a.client_id, 'posted_text_diverged', 'critical', 'posted text differs from approved text', 'post_attempt', a.id);
    end if;
  end if;
  return new;
end $$;
create trigger trg_on_attempt_event before insert on post_attempt_events for each row execute function on_attempt_event();

-- 投稿の開始：唯一の入口。承認済み・最新の口コミ・緊急停止なし・二重投稿なし、を確認してから記録する
create or replace function create_post_attempt(p_draft uuid, p_mode text, p_kind text, p_review_checked_at timestamptz)
returns uuid language plpgsql security definer set search_path = public as $$
declare d reply_drafts; ap approvals; v reply_versions; rev review_revisions; id uuid; seq int; pm text; bd text;
begin
  select * into d from reply_drafts where id = p_draft for update;
  if app_role() is null or not app_can_access(d.client_id, d.store_id) then raise exception 'not allowed'; end if;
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
-- [骨格] record_post_result(attempt, event, …)：manual は投稿者が、投稿した実際の文章・時刻を入力（口コミ画面の再確認も同時に記録）。
--        api は投稿ジョブが updateReply の応答を記録。続けて口コミを取得し、返信の本文ダイジェスト・更新時刻で照合する
-- [骨格] sweep_unknown_posts()：in_progress が一定時間（policy）を超えたものを unknown にする。unknown が一定時間を超えたら incident 'post_unknown_overdue'
-- [骨格] reconcile_post(attempt)：api は口コミを再取得して、返信の有無・本文ダイジェスト・更新時刻から confirmed_posted／confirmed_not_posted を記録。
--        manual は、担当者が Google のページで確認して記録（確認者・時刻つき）。確認が取れるまで、同じ口コミへの新規投稿は不可

create table google_reply_observations (   -- 投稿後の Google 側の返信の観測（追記）。外部での変更・削除の検知
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, observed_at timestamptz not null default now(),
  reply_present boolean not null, reply_digest text, reply_update_time timestamptz, reply_state text,
  matches_last_posted boolean, observed_via text not null check (observed_via in ('api_sync','manual_recheck')),
  foreign key (review_id, client_id) references reviews(id, client_id)
);

-- ---------- P10. 重大事案の追跡（v2 の incidents を置き換え） ----------
drop table if exists incident_events; drop table if exists incidents;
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
create table incident_links (   -- 影響を受けた対象（返信・投稿・ルール版・AI呼び出し・口コミ…）
  incident_id uuid not null references incidents(id),
  ref_type text not null check (ref_type in ('reply_draft','reply_version','post_attempt','review','rule_set_version','ai_call','inspection','store')),
  ref_id uuid not null, role text not null check (role in ('affected','suspected_cause','mitigation')),
  primary key (incident_id, ref_type, ref_id, role)
);
create table incident_events (
  id uuid primary key default gen_random_uuid(),
  incident_id uuid not null references incidents(id),
  status text not null check (status in ('reported','investigating','mitigated','closed','reopened')),
  cause text check (cause in ('rule_defect','pipeline_defect','inspection_miss','store_info_error','model_variance','input_issue','posting_error','operator_error','external_change','other')),
  note text not null check (btrim(note) <> ''),         -- 個人情報を書かない旨を画面で警告。混入時は個別に削除できる
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create table corrective_actions (
  id uuid primary key default gen_random_uuid(),
  incident_id uuid not null references incidents(id),
  description text not null, owner uuid not null references staff(id), due_on date not null,
  kind text not null check (kind in ('rollback','rule_fix','pipeline_fix','dataset_addition','store_info_fix','training','procedure_change','other')),
  verify_after date not null,                              -- 是正後に、再発がないことを確認する日
  created_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);
create table corrective_action_events (
  id uuid primary key default gen_random_uuid(),
  action_id uuid not null references corrective_actions(id),
  status text not null check (status in ('in_progress','done','waived','verified')), note text not null,
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create or replace function check_incident_close() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'closed' then
    if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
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
create trigger trg_check_incident_close before insert on incident_events for each row execute function check_incident_close();
-- [骨格] open_incident(client, kind, severity, title, ref_type, ref_id)：重複（同種・同対象）を1件にまとめ、管理者・品質責任者へ通知する
-- 自動起票の契機：重大な事実系の指摘／投稿文の相違／二重投稿のブロック・検知／結果不明の長期化／口コミの変更（投稿済み）／
--                 投稿済み返信が外部で変更・削除／AIサービスの未承認呼び出しの試行／監査連鎖の不整合
-- 再発の判定：verify_after までの間に、同種（kind）・同原因（cause）の事案が起きたら recurrence_of を付けて起票し、是正の有効性を「未達」として表示

-- ---------- P11. 追記専用・監査・RLS の追加 ----------
do $$
declare t text;
begin
  foreach t in array array[
    'cross_store_authorizations','cross_store_authorization_stores','cross_store_authorization_revocations','admin_requests','admin_request_events',
    'review_revisions','erasure_requests','erasure_targets','erasure_request_events','erasure_ledger','erasure_external_tasks','anonymized_texts',
    'followup_tasks','followup_task_events','ai_service_reviews','client_ai_restrictions','redaction_reports','ai_calls','ai_call_results',
    'rule_version_edits','rule_sources','rule_version_sources','store_posting_modes','system_flags','post_attempts','post_attempt_rule_versions',
    'post_attempt_events','google_reply_observations','incidents','incident_links','incident_events','corrective_actions','corrective_action_events']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  foreach t in array array['review_revisions','post_attempts','post_attempt_events','admin_request_events','erasure_request_events','incident_events','ai_calls','system_flags','rule_applications']
  loop
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);
  end loop;
  foreach t in array array['content_blobs','post_attempt_state','ai_services','ai_models','prompt_templates','prompt_template_versions']
  loop execute format('alter table %I enable row level security', t); end loop;
end $$;
-- 追記専用の例外：content_blobs（削除・匿名化のみ）、post_attempt_state（イベントのトリガーのみ）、prompt_template_versions（draft の間のみ編集）、
--                 reply_drafts.current_status・rule_sets.active_version_id（イベントのトリガーのみ）

-- RLS（読み取り）。書き込みは、v2 と同じく SECURITY DEFINER 関数のみ
create policy p_blobs on content_blobs for select to authenticated
  using (app_can_access(client_id) and (kind <> 'reviewer_identity' or app_role() in ('operator','quality_lead','admin')));
create policy p_revs on review_revisions for select to authenticated using (app_can_access(client_id));
create policy p_post_att on post_attempts for select to authenticated using (app_can_access(client_id, store_id));
create policy p_post_ev on post_attempt_events for select to authenticated using (app_can_access(client_id));
create policy p_post_st on post_attempt_state for select to authenticated
  using (exists (select 1 from post_attempts a where a.id = attempt_id and app_can_access(a.client_id, a.store_id)));
create policy p_gro on google_reply_observations for select to authenticated using (app_can_access(client_id));
create policy p_pm on store_posting_modes for select to authenticated using (app_can_access(client_id, store_id));
create policy p_flags on system_flags for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_inc3 on incidents for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_incl on incident_links for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_incev3 on incident_events for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_ca on corrective_actions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_cae on corrective_action_events for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_follow on followup_tasks for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_followe on followup_task_events for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_ai on ai_services for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_aim on ai_models for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_air on ai_service_reviews for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_aic on ai_calls for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_aicr on ai_call_results for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_pt on prompt_templates for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_ptv on prompt_template_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_red on redaction_reports for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_src on rule_sources for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_rvs on rule_version_sources for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_rve on rule_version_edits for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_csa on cross_store_authorizations for select to authenticated using (app_role() = 'admin');
create policy p_ar on admin_requests for select to authenticated using (app_role() = 'admin');
create policy p_are on admin_request_events for select to authenticated using (app_role() = 'admin');
create policy p_er on erasure_requests for select to authenticated using (app_role() = 'admin');
create policy p_ere on erasure_request_events for select to authenticated using (app_role() = 'admin');
create policy p_erl on erasure_ledger for select to authenticated using (app_role() = 'admin');
create policy p_ert on erasure_external_tasks for select to authenticated using (app_role() = 'admin');
-- 削除要請の受付は、品質責任者も可能にする案（受付のみ。承認・実行は管理者）：RPC create_erasure_request の権限で制御する
