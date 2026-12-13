-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v4（v3 への差分パッチ。v2 → v3 → v4 の順に適用する想定）
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 実装時は v2・v3・v4 を統合した1本にする。「置き換え」は、同名の v2／v3 の定義を本パッチの定義に差し替える意味
-- =====================================================================

-- ---------- Q0. 型の追加 ----------
alter type draft_status add value if not exists 'awaiting_fact_check';   -- 事実確認の完了待ち（この間は生成しない）
alter type draft_status add value if not exists 'awaiting_executive';    -- 品質確認の承認済み。統括確認（管理者）の承認待ち
alter type draft_status add value if not exists 'escalated';             -- AIが判断できない等で、統括確認へ移行
alter type draft_status add value if not exists 'closed_no_reply';       -- 返信しないと決定
alter type verdict add value if not exists 'undetermined';               -- 判断不能（合格でも不合格でもない）
create type case_class as enum ('normal','sensitive');                    -- 通常返信／重大案件

-- ---------- Q1. 権限の分離（能力ベース）・人物・主管理者・管理者2名以上 ----------
-- v3 までの「役割の階層（rank）」を廃止し、役割ごとに許可する能力を明示する。管理者は品質責任者の上位ではない
create table capabilities (code text primary key, description text not null);
create table role_capabilities (
  role staff_role not null, capability text not null references capabilities(code), primary key (role, capability)
);
-- （変更履歴のトリガー trg_hist_role_caps は、log_history_nokey の定義後に、末尾 Q9 で作成する）
-- 変更は admin_requests(kind='capability_change') の二者承認後に、実行関数のみが行う（直接の書き込み権限なし）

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
-- ※ 管理者は approve_reply_quality（通常の承認）を持たない。品質責任者は approve_reply_executive・rule_apply・candidate_decide を持たない

create or replace function has_cap(p_cap text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff s join role_capabilities rc on rc.role = s.role
                  where s.id = auth.uid() and s.active and rc.capability = p_cap)
$$;
create or replace function current_actor_kind() returns text language sql stable as $$
  select case when current_setting('app.actor', true) = 'system' then 'system' else coalesce(app_role()::text, 'system') end
$$;   -- システムの処理は、関数の冒頭で set_config('app.actor','system',true) を行う（人の操作から呼ばれる場合も判別できる）

alter table staff
  add column person_ref text not null,                          -- 実在の1人を指す内部の識別子（氏名ではなく、社員番号など）。1人1アカウント
  add column is_primary_admin boolean not null default false,
  add constraint chk_primary_is_admin check (not is_primary_admin or role = 'admin');
create unique index ux_staff_person on staff(person_ref);       -- 同一人物が、品質責任者と管理者の2つのアカウントを持つことを防ぐ（権限分離の実効性）
create unique index ux_primary_admin on staff((1)) where is_primary_admin and active;   -- 主管理者は1名（初期設定：石束）

create table system_state_events (   -- 運用開始の宣言など（追記）
  id uuid primary key default gen_random_uuid(),
  event text not null check (event in ('operational_declared')), snapshot jsonb not null,
  admin_request_id uuid, created_at timestamptz not null default now()
);
-- 運用開始後は、有効な管理者が常に2名以上・主管理者が1名であることを、トランザクションの終了時に確認する
create or replace function check_admin_floor() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from system_state_events where event = 'operational_declared') then
    if (select count(*) from staff where role = 'admin' and active) < 2 then raise exception 'at least two active admins are required'; end if;
    if (select count(*) from staff where is_primary_admin and active) <> 1 then raise exception 'exactly one primary admin is required'; end if;
  end if;
  return null;
end $$;
create constraint trigger trg_admin_floor after insert or update or delete on staff
  deferrable initially deferred for each row execute function check_admin_floor();
-- 主管理者の移譲・管理者の追加／降格／無効化は、admin_requests（二者承認）経由のみ。どちらも1つのトランザクションで完了させる

-- 運用開始の宣言：条件が揃わないと宣言できない（実顧客のデータを扱う前の関門）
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

-- admin_requests の対象を拡張
alter table admin_requests drop constraint admin_requests_kind_check;
alter table admin_requests add constraint admin_requests_kind_check check (kind in (
  'policy_change','cross_store_authorization','ai_service_approval','dataset_activation','erasure_execution','posting_mode_api','posting_resume',
  'staff_role_change','staff_deactivation','primary_admin_transfer','capability_change','retention_policy_change',
  'client_production_mode','operational_declaration','ai_model_approval','backup_attestation'));
-- check_admin_request_event（v3）の条件を、has_cap('admin_request') に置き換える（管理者以外は申請・承認できない）

-- ---------- Q2. 保持期間・バックアップ・削除要請 ----------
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
create table backup_attestations (   -- バックアップの保存期限の確認（設定値と、DBサービスの実際の設定の一致を、定期的に確認した記録）
  id uuid primary key default gen_random_uuid(),
  retention_days int not null check (retention_days between 1 and 90),    -- 初期案：30日以内。利用するDBサービスの保持期間に合わせて決める
  pitr_enabled boolean not null, pitr_window_days int,
  evidence_ref text not null,                                              -- 設定画面の確認記録（画面の写し等）の参照
  verified_by uuid not null default auth.uid() references staff(id), verified_at date not null default current_date,
  valid_until date not null,                                               -- 再確認の期限（初期案：90日）
  admin_request_id uuid
);
-- 完了の定義：返信が投稿済み（posted）、または返信しない決定・口コミの削除等で終端状態になった時点
create or replace view v_review_completion as
  select r.id as review_id, r.client_id, r.store_id,
         min(case when d.current_status in ('posted','closed_no_reply','stale_review') then
             (select max(e.created_at) from draft_status_events e where e.draft_id = d.id and e.to_status = d.current_status) end) as completed_at,
         bool_or(d.current_status not in ('posted','closed_no_reply','stale_review','rejected')) as has_open_work
  from reviews r join reply_drafts d on d.review_id = r.id group by r.id;
create or replace view v_retention_due as
  select c.review_id, c.client_id, c.completed_at,
         c.completed_at + make_interval(months => coalesce(
           (select p.months from retention_policies p where p.kind = 'personal_data' and p.client_id = c.client_id order by p.created_at desc limit 1),
           (select p.months from retention_policies p where p.kind = 'personal_data' and p.scope = 'default' order by p.created_at desc limit 1))) as due_at
  from v_review_completion c where c.completed_at is not null and not c.has_open_work;
-- 期限が来た口コミは、システムが削除要請（origin='retention'）を自動起票する。承認は管理者1名、実行はジョブ（承認者と実行者は別）

alter table erasure_requests
  alter column requested_by drop not null,
  add column origin text not null default 'customer' check (origin in ('customer','retention','internal')),
  add column due_on date;                                    -- 顧客からの要請は、受付から目標期限（初期案：14日）で対応。保存期限に関係なく実行できる
-- 顧客からの削除要請（origin='customer'）：保存期限・保持期間の設定に関係なく、二者承認のうえ実行できる。技術的な「削除の保留」の仕組みは設けない
--   （契約・法令上の保存義務との関係は、承認の前に人が判断し、判断理由を erasure_request_events に残す。不承認にする場合も理由必須）
-- 期限到来（origin='retention'）：承認＝管理者1名、実行＝ジョブ（service_role）。execute_erasure は、実行者が管理者の場合は v3 の条件、
--   ジョブの場合は origin='retention' かつ管理者の承認済みであることを確認する（[骨格] execute_retention_erasure）

-- ---------- Q3. 投稿者名・プロフィールの扱い（原則、保存しない・送らない） ----------
alter table review_revisions drop column reviewer_content_id;          -- 投稿者の氏名・画像・URLは保存しない
alter table redaction_reports add column reviewer_hint_used boolean not null default false;
  -- 取り込み時に、本文中の投稿者名を伏せ字化するための「一時的な入力」を使った場合の記録。入力値そのものは保存しない
-- 重複登録の防止（手動登録で同じ口コミを2回登録すると、二重返信の原因になる）。本文由来の値のため、保管庫と同じく削除要請の対象
create table review_dedup_keys (
  review_id uuid primary key references reviews(id), client_id uuid not null, store_id uuid not null,
  fingerprint text not null,         -- HMAC(サーバー鍵, 正規化した本文＋星＋店舗)。削除・匿名化の際に、行ごと削除する
  created_at timestamptz not null default now(),
  unique (store_id, fingerprint)
);
alter table review_dedup_keys enable row level security;
create policy p_dedup on review_dedup_keys for select to authenticated using (app_can_access(client_id, store_id));
-- 例外の許容：この表だけは、削除要請の実行関数に限り DELETE を許可する（追記専用の対象外）

-- ---------- Q4. 将来のGoogle Business Profile API連携に備えた構造（初期は使わない） ----------
alter table reviews drop column google_review_ref;
drop index if exists ux_reviews_gref;
create table review_external_refs (   -- 外部の識別子との対応（追記）。手動登録の口コミを、後からAPIの口コミに結びつけられる
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_id uuid not null, system text not null check (system in ('gbp')),
  external_ref text not null,                                   -- 口コミのリソース名等。投稿者を特定する値ではないことを確認して保存
  linked_by uuid default auth.uid(), link_method text not null check (link_method in ('api_sync','manual_confirmed')),
  created_at timestamptz not null default now(),
  foreign key (review_id, client_id) references reviews(id, client_id), unique (system, external_ref)
);
create table gbp_locations (   -- 店舗とGoogle側の拠点の対応・API利用資格の状態（初期は空。API利用の確認後に使う）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  account_ref text, location_ref text,
  verification_status text not null default 'unknown' check (verification_status in ('unknown','verified','unverified')),   -- updateReply は確認済み拠点のみ
  api_access_status text not null default 'not_applied' check (api_access_status in ('not_applied','applied','approved','quota_zero','suspended')),
  checked_by uuid, checked_at timestamptz, created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
create table integration_sync_state (   -- 取得の進捗（将来の定期取得用）
  store_id uuid primary key references stores(id), last_synced_at timestamptz, cursor text, last_status text, updated_at timestamptz not null default now()
);
create table integration_ingest_log (   -- 取り込んだ通知・応答の記録（本文は持たず、ダイジェストと種別のみ）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid, source text not null check (source in ('gbp_notification','gbp_list','manual')),
  event_type text not null, payload_digest text not null, received_at timestamptz not null default now(), outcome text not null
);
-- アダプター境界：口コミの取り込み・投稿は、必ず review_revisions／post_attempts を通す。手動とAPIは、observed_via／mode だけが異なる

-- ---------- Q5・Q6. 返信の識別と、投稿記録の拡充 ----------
alter table post_attempt_events
  add column composite_review_ref text,        -- 口コミ識別子：外部の識別子があればそれ、なければ 'internal:' || review_id
  add column time_source text check (time_source in ('google','self_reported')),   -- 実行日時の出どころ（手動は自己申告）
  add column unavailable_reason_code text check (unavailable_reason_code in
    ('no_api_in_manual_mode','field_absent_in_api','api_not_authorized','observation_failed','other')),
  add column actual_normalized_digest text,
  add column diff_class text check (diff_class in ('identical','format_only','content'));
alter table post_attempts add column approved_normalized_digest text not null default '';
alter table post_attempt_events drop constraint chk_success_fields;
alter table post_attempt_events add constraint chk_success_fields check (event not in ('succeeded','confirmed_posted') or (
  executed_at is not null and time_source is not null and actual_content_id is not null and actual_digest is not null
  and actual_normalized_digest is not null and diff_class is not null and composite_review_ref is not null and ref_kind is not null
  -- composite は「口コミ識別子（composite_review_ref）＋更新日時（executed_at）＋本文ダイジェスト（actual_digest）」の3点が、上の必須列で担保される
  and (ref_kind <> 'unavailable' or (unavailable_reason_code is not null and coalesce(btrim(unavailable_reason),'') <> ''))));
-- 手動投稿の既定：ref_kind='composite'（口コミ識別子＋自己申告の更新日時＋本文ダイジェスト）。API から返信の識別子が得られる場合のみ 'api_resource'
-- 取得できない項目（例：Google側が確定した更新日時）は、理由コードつきで 'unavailable' として記録する

create or replace function normalize_reply_text(t text) returns text language sql immutable as $$
  select normalize(btrim(regexp_replace(replace(t, E'\r\n', E'\n'), '[ \t　]+', ' ', 'g')), NFKC)
$$;
-- 投稿文の相違の判定：
--   identical   ＝ 完全一致
--   format_only ＝ 空白・改行・全半角などの違いだけ（警告を表示。事案にはしない）
--   content     ＝ 内容の相違（重大事案を自動起票し、投稿完了の記録に警告を表示）
create or replace function classify_post_diff(p_approved_digest text, p_actual_digest text, p_approved_norm text, p_actual_norm text) returns text
language sql immutable as $$
  select case when p_approved_digest = p_actual_digest then 'identical' when p_approved_norm = p_actual_norm then 'format_only' else 'content' end
$$;
-- on_attempt_event（v3）の置き換え：diff_class='content' のとき open_incident('posted_text_diverged')、'format_only' のとき followup_tasks(kind='post_format_warning')

-- 投稿記録の一覧（必須項目を1か所で確認する）
create or replace view v_post_record as
  select a.id as attempt_id, a.created_at as attempt_created_at,
         a.store_id, s.name as store_name, a.review_id,
         ap.created_at as approved_at, ap.decided_by as approver, a.initiated_by as poster,
         e.event, e.executed_at, e.time_source, e.result_code, e.reply_state,
         e.composite_review_ref, e.google_reply_ref, e.ref_kind, e.unavailable_reason_code, e.diff_class, e.actual_content_id,
         (select array_agg(distinct rv.rule_set_version_id) from post_attempt_rule_versions rv where rv.attempt_id = a.id) as rule_versions
  from post_attempts a join stores s on s.id = a.store_id join approvals ap on ap.id = a.approval_id
  left join lateral (select * from post_attempt_events x where x.attempt_id = a.id order by x.recorded_at desc limit 1) e on true;

-- ---------- Q7. AI事業者：候補・採用条件・データ区分・段階的な本番化 ----------
alter table clients add column data_mode text not null default 'test' check (data_mode in ('test','production'));
  -- test＝実際の顧客データは扱わない（架空・匿名化データのみ）。production への変更は、条件を確認のうえ二者承認（client_production_mode）
create table client_ai_consents (   -- 顧客との契約・同意に基づき、AIへ実データを送ってよいことの確認記録
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id), basis text not null, confirmed_by uuid not null default auth.uid(), valid_until date not null,
  admin_request_id uuid, created_at timestamptz not null default now()
);

alter table ai_service_reviews
  add column tier text not null default 'evaluation' check (tier in ('evaluation','production')),       -- evaluation＝架空・匿名化データのみ。production＝実データ可
  add column deletion_support text, add column deletion_sla_days int,                                      -- 削除対応（依頼の窓口・対応日数）
  add column subprocessors jsonb, add column subprocessors_reviewed boolean not null default false,        -- 再委託先と、その確認
  add column incident_notification text,                                                                  -- 事故時の通知の約束
  add column evidence_refs text[] not null default '{}';                                                  -- 契約書・利用規約・設定画面の確認記録
alter table ai_service_reviews drop constraint chk_approved_terms;
alter table ai_service_reviews add constraint chk_approved_terms check (status <> 'approved' or (
  training_use in ('none','opt_out_applied') and retention_days is not null and contract_ref is not null
  and processing_region is not null and cardinality(evidence_refs) > 0
  and (tier = 'evaluation' or (deletion_support is not null and deletion_sla_days is not null and subprocessors is not null
                               and subprocessors_reviewed and incident_notification is not null))));
-- production 区分の承認は、学習利用・保存期間・削除対応・処理地域・再委託先・事故時通知のすべての確認が前提

create table checker_versions (   -- 自社の機械的検査プログラムの版（LLMではない）
  id uuid primary key default gen_random_uuid(), name text not null, version_label text not null, source_hash text not null,
  created_at timestamptz not null default now(), unique (name, version_label)
);
alter table inspections add column checker_version_id uuid references checker_versions(id),
                        add column confidence numeric, add column uncertainty_reasons text[] not null default '{}';
create table ai_model_status_events (   -- モデルの採用は、品質評価と契約条件の確認後。状態はイベントの追記で変える
  id uuid primary key default gen_random_uuid(),
  ai_model_id uuid not null references ai_models(id), to_status text not null check (to_status in ('candidate','approved','retired')),
  tier text not null check (tier in ('evaluation','production')),
  evaluation_run_id uuid references regression_runs(id),         -- 品質評価（回帰テスト）の根拠
  admin_request_id uuid, actor uuid not null default auth.uid(), created_at timestamptz not null default now()
);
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
create trigger trg_check_model_status before insert on ai_model_status_events for each row execute function check_model_status();
-- ai_models.status は、このイベントの追記トリガーからのみ更新（直接更新不可）

-- ai_calls：データ区分を記録し、実データの送信は、条件を満たす場合のみ許可（begin_ai_call の置き換え）
alter table ai_calls add column data_origin text not null default 'synthetic' check (data_origin in ('synthetic','anonymized','real'));
create or replace function begin_ai_call(p_client uuid, p_purpose text, p_model uuid, p_prompt uuid, p_pipeline uuid,
                                         p_params jsonb, p_input_digest text, p_classes text[], p_redaction uuid, p_origin text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m ai_models; rv ai_service_reviews; id uuid; ra text[]; dis uuid[]; cl clients;
begin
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
-- 初期の登録（候補。status='candidate'、tier='evaluation'）：生成＝Gemini API、品質検査＝Claude API、機械的検査＝自社プログラム（checker_versions）。
--   採用（approved）は、①契約・規約の確認（上記の必須項目）②品質評価（回帰テスト合格）③二者承認、の後。
--   production 区分の承認までは、顧客の実データを送信できない（上の begin_ai_call が拒否する）。モデルの識別子は、契約・提供状況の確認時に固定版を登録する
-- パイプライン構成の content に、機械的検査の版を追加：{"mechanical":{"checker_version_id":"…"}}（check_pipeline_content で存在を確認）

-- ---------- Q8-a. 案件区分（通常返信／重大案件）と、段階承認 ----------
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
create or replace function current_case_class(p_draft uuid) returns case_class language sql stable security definer set search_path = public as $$
  select coalesce((select c.class from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
                    where c.review_revision_id = d.based_on_revision_id and (c.draft_id is null or c.draft_id = p_draft)
                    order by c.created_at desc, c.id desc limit 1), 'sensitive'::case_class)   -- 未分類は、重大案件として扱う（安全側）
$$;
create or replace function guard_classification() returns trigger language plpgsql security definer set search_path = public as $$
declare prev case_class;
begin
  select class into prev from case_classifications where review_revision_id = new.review_revision_id order by created_at desc, id desc limit 1;
  if prev = 'sensitive' and new.class = 'normal' and not (has_cap('classify_lower') and new.method = 'staff') then
    raise exception 'lowering to normal requires a quality lead with a reason';
  end if;
  if new.class = 'normal' and new.uncertain then raise exception 'uncertain classification cannot be normal'; end if;
  return new;
end $$;
create trigger trg_guard_classification before insert on case_classifications for each row execute function guard_classification();

-- 返信への関与者（役割つき）：担当者、手動版の作成者、人が実行した検査依頼の実行者（v3 の関数を置き換え）
drop view if exists v_approval_queue;   -- v3 のビューが reply_participants に依存しているため、先に削除（v5.1 で再作成）
drop function if exists reply_participants(uuid);   -- 戻り値の型（rank → role）が変わるため、置き換えではなく削除して再作成
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s where s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind = 'manual'
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting')
$$;
-- 必要な承認の段階：quality＝品質承認（品質責任者）、executive＝統括承認（管理者）
--   重大案件：quality → executive の2段階（別々の人）
--   通常：品質責任者が関与した、または管理者の重要な修正がある → executive のみ（管理者。管理者自身の重要な修正は、別の管理者）
--         それ以外 → quality のみ（品質責任者。管理者の重要でない修正は、品質責任者が承認）
create or replace function required_steps(p_draft uuid) returns text[] language sql stable security definer set search_path = public as $$
  select case
    when current_case_class(p_draft) = 'sensitive' then array['quality','executive']
    when exists (select 1 from reply_participants(p_draft) where role = 'quality_lead')
      or (exists (select 1 from reply_participants(p_draft) where role = 'admin')
          and exists (select 1 from edit_records e where e.draft_id = p_draft and (e.critical_flag or e.confirmed_fact_changed))) then array['executive']
    else array['quality'] end
$$;
alter table approvals add column step text not null default 'quality' check (step in ('quality','executive'));

create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid; d reply_drafts; rev review_revisions; steps text[];
begin
  if new.decision = 'rejected' then
    if not has_cap('reject_reply') then raise exception 'not allowed'; end if;
    if coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
    return new;
  end if;
  select * into d from reply_drafts where id = new.draft_id;
  steps := required_steps(new.draft_id);
  if not (new.step = any(steps)) then raise exception 'step % is not required for this reply', new.step; end if;
  if new.step = 'quality'   and not has_cap('approve_reply_quality')   then raise exception 'not allowed'; end if;
  if new.step = 'executive' and not has_cap('approve_reply_executive') then raise exception 'not allowed'; end if;
  select id into latest from reply_versions where draft_id = new.draft_id order by version_no desc limit 1;
  if latest is distinct from new.version_id then raise exception 'only the latest version can be approved'; end if;
  if not exists (select 1 from (select verdict, has_critical from inspections where version_id = new.version_id order by created_at desc limit 1) q
                 where q.verdict = 'pass' and not q.has_critical) then raise exception 'latest inspection must be pass (undetermined/fail cannot be approved)'; end if;
  select r.* into rev from review_revisions r where r.id = current_revision_id(d.review_id);
  if rev.id is distinct from d.based_on_revision_id or rev.state <> 'active' then raise exception 'review changed; approval is stopped'; end if;
  if not generation_allowed(new.draft_id, true) then raise exception 'open fact-check or escalation'; end if;
  if exists (select 1 from reply_participants(new.draft_id) p where p.staff_id = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
  if exists (select 1 from approvals a where a.draft_id = new.draft_id and a.version_id = new.version_id and a.decision = 'approved'
             and (a.step = new.step or a.decided_by = auth.uid())) then raise exception 'step already approved, or same person already approved another step'; end if;
  if new.step = 'executive' and 'quality' = any(steps) and not exists (
      select 1 from approvals a where a.draft_id = new.draft_id and a.version_id = new.version_id and a.decision = 'approved' and a.step = 'quality')
  then raise exception 'quality step must be approved first'; end if;
  return new;
end $$;
create or replace function all_steps_done(p_draft uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from unnest(required_steps(p_draft)) s where not exists (
    select 1 from approvals a where a.draft_id = p_draft and a.step = s and a.decision = 'approved'
       and a.version_id = (select id from reply_versions where draft_id = p_draft order by version_no desc limit 1)))
$$;
-- 承認の追記後（AFTER INSERT。システムの処理として実行）：全段階が揃えば approved、残りがあれば awaiting_executive、rejected は差し戻し
create or replace function after_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status;
begin
  perform set_config('app.actor', 'system', true);
  select current_status into cur from reply_drafts where id = new.draft_id;
  if new.decision = 'rejected' then
    insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason) values (new.client_id, new.draft_id, cur, 'rejected', new.decided_by, new.reason);
  elsif all_steps_done(new.draft_id) then
    insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason) values (new.client_id, new.draft_id, cur, 'approved', new.decided_by, null);
  elsif cur = 'awaiting_approval' then
    insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason) values (new.client_id, new.draft_id, cur, 'awaiting_executive', new.decided_by, null);
  end if;
  perform set_config('app.actor', '', true);
  return new;
end $$;
create trigger trg_after_approval after insert on approvals for each row execute function after_approval();
-- on_status_event（v3）の置き換え内容：①実行者の判別に current_actor_kind() を使う ②approved への遷移は all_steps_done(draft) が真であること
--   ③ここで追加する遷移を draft_transitions に登録（下）
insert into draft_transitions values
 ('drafted','awaiting_fact_check','{system,operator,quality_lead,admin}'),
 ('awaiting_fact_check','drafted','{system,quality_lead}'),
 ('awaiting_approval','awaiting_executive','{system}'),
 ('awaiting_executive','approved','{system}'),
 ('awaiting_executive','rejected','{admin,quality_lead}'),
 ('drafted','escalated','{system,operator,quality_lead,admin}'),('inspecting','escalated','{system,operator,quality_lead,admin}'),
 ('needs_fix','escalated','{system,operator,quality_lead,admin}'),('awaiting_approval','escalated','{system,operator,quality_lead,admin}'),
 ('awaiting_executive','escalated','{system,operator,quality_lead,admin}'),('awaiting_fact_check','escalated','{system,operator,quality_lead,admin}'),
 ('escalated','drafted','{admin}'),('escalated','inspecting','{admin}'),('escalated','awaiting_fact_check','{admin}'),('escalated','closed_no_reply','{admin}'),
 ('approved','closed_no_reply','{admin}'),
 ('drafted','stale_review','{system}'),('awaiting_fact_check','stale_review','{system}'),('awaiting_executive','stale_review','{system}'),('escalated','stale_review','{system}');
-- needs_human は escalated に統合（自動修正の上限到達も、統括確認へ移行する）

-- ---------- Q8-b. 事実確認が必要な口コミの自動生成停止 ----------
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
create table fact_check_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references fact_check_requests(id),
  status text not null check (status in ('open','info_provided','cleared','unverifiable')),
  facts_content_id uuid,        -- 店舗・顧客に確認できた事実（保管庫）。生成には、cleared の後のこの内容だけを「確認済み情報」として渡す
  client_id uuid not null, note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (facts_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_cleared_has_facts check (status <> 'cleared' or facts_content_id is not null)
);
create or replace function check_fact_check_event() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'cleared' and not has_cap('clear_fact_check') then raise exception 'quality lead only'; end if;
  if new.status = 'unverifiable' then
    if not has_cap('clear_fact_check') then raise exception 'quality lead only'; end if;
    -- 確認できない場合は、統括確認へ（一般的な返信のみ・返信しない・顧客確認 等を、管理者が決める）
    insert into escalations(client_id, draft_id, reason_code, raised_via)
      select r.client_id, r.draft_id, 'fact_unverifiable', 'rule' from fact_check_requests r where r.id = new.request_id;
  end if;
  return new;
end $$;
create trigger trg_check_fact_check_event before insert on fact_check_events for each row execute function check_fact_check_event();

-- 生成（および自動修正）の許可：DBの制約として強制する（RPCの検査だけに依存しない）
create or replace function generation_allowed(p_draft uuid, p_for_approval boolean default false) returns boolean
language sql stable security definer set search_path = public as $$
  select
    not exists (  -- 未完了の事実確認
      select 1 from fact_check_requests r where r.draft_id = p_draft and coalesce(
        (select e.status from fact_check_events e where e.request_id = r.id order by e.created_at desc, e.id desc limit 1), 'open') in ('open','info_provided','unverifiable'))
    and not exists (  -- 未解決の統括確認
      select 1 from escalations x where x.draft_id = p_draft and coalesce(
        (select e.status from escalation_events e where e.escalation_id = x.id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved')
    and (p_for_approval or exists (  -- 生成には、案件区分の判定済み（未分類・判定不確実は不可）
      select 1 from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
       where c.review_revision_id = d.based_on_revision_id and not c.uncertain))
$$;
create or replace function block_generation() returns trigger language plpgsql as $$
begin
  if new.kind in ('generated','auto_fixed') and not generation_allowed(new.draft_id) then
    raise exception 'generation is stopped: fact check / escalation / classification pending';
  end if;
  return new;
end $$;
create trigger trg_block_generation before insert on reply_versions for each row execute function block_generation();
-- 注：unverifiable の事実確認は、統括確認の解決（resolved）後に限り、生成（一般的な返信のみ等）が再開できるよう、
--     generation_allowed の判定を、最新の escalation の解決内容に応じて調整する（[骨格]）

-- ---------- Q8-c. AIが判断できない場合の統括確認への移行 ----------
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
create table escalation_events (
  id uuid primary key default gen_random_uuid(),
  escalation_id uuid not null references escalations(id),
  status text not null check (status in ('open','assigned','resolved')),
  resolution text check (resolution in ('proceed_normal','handle_as_sensitive','request_fact_check','generic_reply_only','customer_confirmation','no_reply','other')),
  note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  constraint chk_resolved check (status <> 'resolved' or (resolution is not null and coalesce(btrim(note),'') <> ''))
);
create or replace function check_escalation_event() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'resolved' and not has_cap('resolve_escalation') then raise exception 'executive review (admin) only'; end if;
  return new;
end $$;
create trigger trg_check_escalation_event before insert on escalation_events for each row execute function check_escalation_event();
-- 解決の効果（[骨格] resolve_escalation）：
--   proceed_normal → 状態を戻す（inspecting等）。handle_as_sensitive → 重大案件へ引き上げ（case_classifications に追記）し、承認をやり直す
--   request_fact_check → fact_check_requests を作成。generic_reply_only → 事実に触れない一般的な返信の生成を許可。no_reply → closed_no_reply
--   customer_confirmation → followup_tasks を作成
-- 解決は承認ではない。解決後も、通常どおり検査と承認（必要な段階）を通る

-- 検査が「判断不能」の場合：承認不可（check_approval が pass のみ許可）。自動で統括確認へ移行する
create or replace function on_inspection_undetermined() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; d reply_drafts;
begin
  if new.verdict = 'undetermined' then
    select d2.* into d from reply_drafts d2 join reply_versions v on v.draft_id = d2.id where v.id = new.version_id;
    perform set_config('app.actor', 'system', true);
    insert into escalations(client_id, draft_id, reason_code, raised_via, source_ref_type, source_ref_id)
      values (d.client_id, d.id, 'ai_undetermined', 'ai', 'inspection', new.id);
    select current_status into cur from reply_drafts where id = d.id;
    if cur in ('inspecting') then
      insert into draft_status_events(client_id, draft_id, from_status, to_status, reason) values (d.client_id, d.id, cur, 'escalated', 'inspection undetermined');
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;
create trigger trg_on_inspection_undetermined after insert on inspections for each row execute function on_inspection_undetermined();
-- 判断不能の契機（検査・分類の両方）：
--   ①モデルが can_judge=false／不確実性の理由を返した ②k回の実行で判定が割れた（run_disagreement） ③決定的チェックとLLMの判定が矛盾（checker_conflict）
--   ④確信度が基準未満（ただし、確信度の自己申告は信頼性が低いため、①〜③を主、④を補助とする） ⑤自動修正の上限到達 ⑥分類が不確実
-- chk_critical_fails（v2）：has_critical なら verdict='fail'（undetermined にはできない）。重大な不備の疑いで判断できない場合は、escalated

-- ---------- Q9. 追記専用・RLS・監査の追加 ----------
create or replace function log_history_nokey() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into row_history(table_name, row_id, op, old_row) values (tg_table_name, null, tg_op, to_jsonb(old));
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger trg_hist_role_caps after update or delete on role_capabilities for each row execute function log_history_nokey();
do $$
declare t text;
begin
  foreach t in array array['system_state_events','retention_policies','backup_attestations','review_external_refs','integration_ingest_log',
    'client_ai_consents','ai_model_status_events','checker_versions','case_classifications','fact_check_requests','fact_check_events','escalations','escalation_events']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  foreach t in array array['case_classifications','escalation_events','fact_check_events','approvals','ai_model_status_events','system_state_events','retention_policies']
  loop execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t); end loop;
  foreach t in array array['capabilities','role_capabilities','gbp_locations','integration_sync_state']
  loop execute format('alter table %I enable row level security', t); end loop;
end $$;
-- 追記専用の例外：review_dedup_keys（削除要請の実行関数のみ DELETE 可）、gbp_locations・integration_sync_state（将来のAPI連携用の可変の状態）

create policy p_caps on capabilities for select to authenticated using (true);
create policy p_rolecaps on role_capabilities for select to authenticated using (true);
create policy p_ret on retention_policies for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));
create policy p_bak on backup_attestations for select to authenticated using (has_cap('admin_request'));
create policy p_state on system_state_events for select to authenticated using (has_cap('admin_request'));
create policy p_ext on review_external_refs for select to authenticated using (app_can_access(client_id));
create policy p_gbp on gbp_locations for select to authenticated using (app_can_access(client_id, store_id));
create policy p_ing on integration_ingest_log for select to authenticated using (has_cap('incident_manage'));
create policy p_cons on client_ai_consents for select to authenticated using (has_cap('ai_service_manage'));
create policy p_ams on ai_model_status_events for select to authenticated using (has_cap('ai_service_manage') or has_cap('candidate_view'));
create policy p_chk on checker_versions for select to authenticated using (has_cap('candidate_view'));
create policy p_cls on case_classifications for select to authenticated using (app_can_access(client_id));
create policy p_fcr on fact_check_requests for select to authenticated using (app_can_access(client_id, store_id));
create policy p_fce on fact_check_events for select to authenticated using (app_can_access(client_id));
create policy p_esc on escalations for select to authenticated using (app_can_access(client_id));
create policy p_esce on escalation_events for select to authenticated using (exists (select 1 from escalations x where x.id = escalation_id and app_can_access(x.client_id)));
-- v3 までの app_role() in ('quality_lead','admin') を使った RLS は、対応する能力（has_cap）に置き換える。
--   例：改善候補＝has_cap('candidate_view')、ルール＝has_cap('rule_draft') or has_cap('rule_apply')、事案＝has_cap('incident_manage')、
--       削除要請・二者承認の記録・横断分析の承認＝has_cap('admin_request') or has_cap('erasure_intake')
