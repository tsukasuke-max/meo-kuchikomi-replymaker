-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v2
-- 状態：設計資料。【未実行・構文未検証】。DB構築の承認までは、どの環境にも適用しない
-- 想定：PostgreSQL 15+ / Supabase（auth.users, auth.uid() を使用）
-- 方針：
--   * 書き込みは原則すべて SECURITY DEFINER 関数（RPC）経由。authenticated/anon に表への直接 INSERT/UPDATE/DELETE を与えない
--   * 追記専用テーブルは、トリガーで UPDATE/DELETE/TRUNCATE を全ロールに対し拒否（service_role・管理者を含む）
--   * 顧客（client）をまたぐ参照は、複合外部キー (id, client_id) で構造的に不可能にする
--   * 関数本体のうち「-- [骨格]」としたものは、実装段階で詳細化する
-- pgcrypto の digest() は Supabase では extensions スキーマ。実装時に search_path を調整する
-- =====================================================================
create extension if not exists pgcrypto;

-- ---------- 0. 型 ----------
create type staff_role      as enum ('operator','quality_lead','admin');
create type fact_class      as enum ('confirmed','unverified','prohibited');
create type draft_status    as enum ('drafted','inspecting','needs_fix','awaiting_approval','approved','rejected','needs_human','needs_recheck');
create type version_kind    as enum ('generated','auto_fixed','manual');
create type verdict         as enum ('pass','fail');
create type severity_level  as enum ('minor','major','critical');
create type inspect_item    as enum ('review_consistency','store_info_accuracy','gratitude_empathy','keyword_use','naturalness','individuality','appropriateness','typo');
create type reason_category as enum ('expression','fact','keyword','tone','individuality','store_policy','other');
create type rule_scope      as enum ('common','industry','review_type','store');
create type rule_status     as enum ('draft','testing','test_passed','test_failed','active','retired');
create type candidate_status as enum ('proposed','under_review','adopted','adopted_modified','rejected','on_hold');
create type decision_kind   as enum ('adopt','adopt_with_changes','reject','hold');
create type detection_type  as enum ('repeated_expression','store_tendency','cross_staff_tendency','rating_specific','inspection_miss','critical_recurrence','manual');
create type case_origin     as enum ('real_approved','real_edited','real_failure','synthetic_generalized','injected_defect');

-- ---------- 1. 共通の仕掛け ----------
-- 追記専用
create or replace function forbid_mutation() returns trigger language plpgsql as $$
begin
  raise exception '% on % is not allowed (append-only)', tg_op, tg_table_name using errcode = '42501';
end $$;

-- 変更履歴（可変のマスタ用）
create table row_history (
  id bigint generated always as identity primary key,
  table_name text not null, row_id uuid, op text not null,
  old_row jsonb, changed_by uuid default auth.uid(), changed_at timestamptz not null default now()
);
create or replace function log_history() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into row_history(table_name,row_id,op,old_row) values (tg_table_name, old.id, tg_op, to_jsonb(old));
  return case when tg_op = 'DELETE' then old else new end;
end $$;

-- ---------- 2. スタッフ・顧客・店舗 ----------
create table staff (
  id uuid primary key references auth.users(id),
  display_name text not null,
  role staff_role not null,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function app_role() returns staff_role language sql stable security definer set search_path = public as $$
  select role from staff where id = auth.uid() and active
$$;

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
create trigger trg_hist_clients after update or delete on clients for each row execute function log_history();

create table industries (id uuid primary key default gen_random_uuid(), name text not null unique);

create table stores (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  industry_id uuid references industries(id),
  name text not null, address text, phone text, hours jsonb,
  target_keywords text[] not null default '{}',
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
create trigger trg_hist_stores after update or delete on stores for each row execute function log_history();

create table staff_assignments (   -- 担当割り当て（RLSの根拠）。store_id が null＝その顧客の全店舗
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references staff(id),
  client_id uuid not null references clients(id),
  store_id uuid,
  foreign key (store_id, client_id) references stores(id, client_id)
);
create unique index ux_assign on staff_assignments (staff_id, client_id, coalesce(store_id, '00000000-0000-0000-0000-000000000000'::uuid));

create or replace function app_can_access(p_client uuid, p_store uuid default null) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from staff s
    where s.id = auth.uid() and s.active and (
      s.role = 'admin' or exists (
        select 1 from staff_assignments a
        where a.staff_id = s.id and a.client_id = p_client
          and (a.store_id is null or p_store is null or a.store_id = p_store)))
  )
$$;

create table store_facts (   -- 確定／未確認／使用禁止。更新は row_history に残り、生成時は generation_runs に写しを保存
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  content text not null, fact_class fact_class not null,
  source text, confirmed_at date, confirmed_by uuid references staff(id),
  retired_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
create trigger trg_hist_facts after update or delete on store_facts for each row execute function log_history();

-- ---------- 3. 設定値（版管理。追記のみ） ----------
create table policy_settings (
  id bigint generated always as identity primary key,
  key text not null, value jsonb not null, set_by uuid default auth.uid(), reason text not null,
  effective_from timestamptz not null default now()
);
create or replace function policy(p_key text) returns jsonb language sql stable security definer set search_path = public as $$
  select value from policy_settings where key = p_key order by effective_from desc, id desc limit 1
$$;
-- 初期値（実装時に投入）
--  candidate.min_distinct_replies = 3          候補抽出の最低条件（採用条件ではない）
--  candidate.common_min_distinct_staff = 2     共通ルール候補で、これ未満なら「個人の判断・好みの可能性」
--  regression.runs_per_case = 3  regression.min_cases = 30  regression.holdout_ratio = 0.2
--  regression.false_fail_margin = 0.02  regression.stability_min = 0.95
--  monitoring.days = 14  monitoring.min_evaluations = 30  monitoring.extend_days = 7  monitoring.max_days = 56
--  monitoring.degrade_points = 5

-- ---------- 4. 品質ルール（版管理） ----------
-- client_id が null＝全社共通（実データの横断では作らない。手作成のみ）。非 null＝その顧客に閉じる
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
create unique index ux_rule_sets on rule_sets (
  coalesce(client_id,'00000000-0000-0000-0000-000000000000'::uuid), scope,
  coalesce(industry_id,'00000000-0000-0000-0000-000000000000'::uuid), coalesce(review_type,''),
  coalesce(store_id,'00000000-0000-0000-0000-000000000000'::uuid));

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
alter table rule_sets add constraint fk_rs_active foreign key (active_version_id) references rule_set_versions(id);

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
      if app_role() not in ('quality_lead','admin') then raise exception 'not allowed'; end if;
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
create trigger trg_guard_rule_version before insert or update on rule_set_versions for each row execute function guard_rule_version();
create trigger trg_no_delete_rsv before delete on rule_set_versions for each row execute function forbid_mutation();

create or replace function guard_rule_set() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'rule_sets is updated only by rule_applications'; end if;
  return new;
end $$;
create trigger trg_guard_rule_set before update on rule_sets for each row execute function guard_rule_set();

-- ---------- 5. 口コミ・返信・修正・検査・承認 ----------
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
create or replace function guard_draft() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'reply_drafts is updated only by status events'; end if;
  return new;
end $$;
create trigger trg_guard_draft before update on reply_drafts for each row execute function guard_draft();

create table reply_versions (         -- AI生成文（版1）を含め、全版が永久に残る
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  version_no int not null, kind version_kind not null, body text not null,
  author uuid references staff(id),   -- AI生成は null
  model_name text, created_at timestamptz not null default now(),
  unique (draft_id, version_no), unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);

create table generation_runs (        -- 生成時の入力の写し（後から店舗情報が変わっても再現できる）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, version_id uuid not null unique,
  facts_snapshot jsonb not null, input_hash text not null,
  prompt_version text not null, model_name text not null,
  created_at timestamptz not null default now(),
  foreign key (version_id, client_id) references reply_versions(id, client_id)
);
create table generation_rule_versions (   -- 共通・業種別・口コミ対応別・店舗別の、使用した全ルール版
  generation_run_id uuid not null references generation_runs(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  primary key (generation_run_id, rule_set_version_id)
);
create or replace function check_gen_rule() returns trigger language plpgsql as $$
declare gc uuid; rc uuid;
begin
  select client_id into gc from generation_runs where id = new.generation_run_id;
  select client_id into rc from rule_set_versions where id = new.rule_set_version_id;
  if rc is not null and rc is distinct from gc then raise exception 'rule version of another client'; end if;
  return new;
end $$;
create trigger trg_check_gen_rule before insert on generation_rule_versions for each row execute function check_gen_rule();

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
create table inspection_rule_versions (
  inspection_id uuid not null references inspections(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  primary key (inspection_id, rule_set_version_id)
);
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
create table edit_reason_links (
  edit_record_id uuid not null references edit_records(id),
  category reason_category not null,
  primary key (edit_record_id, category)
);
-- 理由が必須の条件：重大な事実系の指摘が元の版にある／スタッフが重大を選んだ／確定情報が変わった
create or replace function check_edit_reason() returns trigger language plpgsql as $$
declare must boolean;
begin
  must := new.critical_flag or new.confirmed_fact_changed or exists (
    select 1 from inspections i join inspection_findings f on f.inspection_id = i.id
    where i.version_id = new.from_version_id and f.severity = 'critical'
      and f.item in ('review_consistency','store_info_accuracy'));
  if must and (coalesce(btrim(new.reason_text),'') = ''
               or not exists (select 1 from edit_reason_links l where l.edit_record_id = new.id)) then
    raise exception 'reason (category and text) is required for this edit';
  end if;
  return null;
end $$;
create constraint trigger trg_check_edit_reason after insert on edit_records
  deferrable initially deferred for each row execute function check_edit_reason();   -- 同一トランザクションで理由の分類が入ってから検査

create table edit_issue_links (   -- 問題タグ（再発の追跡用）
  edit_record_id uuid not null references edit_records(id),
  issue_tag_id uuid not null, assigned_by text not null check (assigned_by in ('ai','staff','lead')),
  confirmed boolean not null default false
);
create table issue_tags (id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true);
alter table edit_issue_links add foreign key (issue_tag_id) references issue_tags(id);

-- 状態遷移（イベント追記→トリガーが現在状態を更新）
create table draft_transitions (
  from_status draft_status not null, to_status draft_status not null,
  allowed_actors text[] not null,      -- 'operator','quality_lead','admin','system'
  primary key (from_status, to_status)
);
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

create table draft_status_events (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  from_status draft_status not null, to_status draft_status not null,
  actor uuid default auth.uid(), reason text,
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
create or replace function on_status_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; actor_kind text; ok boolean;
begin
  select current_status into cur from reply_drafts where id = new.draft_id for update;
  if cur is distinct from new.from_status then raise exception 'stale status'; end if;
  actor_kind := coalesce(app_role()::text, 'system');   -- 認証なし（サーバーのジョブ）＝system
  select actor_kind = any(allowed_actors) into ok from draft_transitions
   where from_status = new.from_status and to_status = new.to_status;
  if not coalesce(ok,false) then raise exception 'transition not allowed for %', actor_kind; end if;
  if new.to_status in ('rejected','needs_recheck') and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.to_status = 'approved' and not exists (   -- 承認は approvals の作成と同時のみ
      select 1 from approvals a where a.draft_id = new.draft_id and a.created_at >= now() - interval '1 second' and a.decision = 'approved')
  then raise exception 'approval record required'; end if;
  update reply_drafts set current_status = new.to_status where id = new.draft_id;
  return new;
end $$;
create trigger trg_status_event before insert on draft_status_events for each row execute function on_status_event();

create table approvals (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, version_id uuid not null,
  decision text not null check (decision in ('approved','rejected')),
  reason text, decided_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id)
);
create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid;
begin
  if app_role() not in ('quality_lead','admin') then raise exception 'not allowed'; end if;
  if new.decision = 'rejected' and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.decision = 'approved' then
    select id into latest from reply_versions where draft_id = new.draft_id order by version_no desc limit 1;
    if latest is distinct from new.version_id then raise exception 'only the latest version can be approved'; end if;
    -- 最新版の最新の検査が合格かつ重大不備なし
    if not exists (select 1 from (select verdict, has_critical from inspections where version_id = new.version_id
                                   order by created_at desc limit 1) q where q.verdict = 'pass' and not q.has_critical)
    then raise exception 'latest inspection must pass without critical findings'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_approval before insert on approvals for each row execute function check_approval();
-- [骨格] approvals 作成後に draft_status_events('awaiting_approval'→'approved'/'rejected') を同じ関数内で追記する

-- ---------- 6. 評価用データセット・回帰テスト ----------
-- client_id が null＝全社共通の「一般化した架空データ」のみ。実データは顧客ごとに独立
create table dataset_versions (
  id uuid primary key default gen_random_uuid(),
  client_id uuid references clients(id),
  version_no int not null, status text not null default 'draft' check (status in ('draft','frozen','retired')),
  coverage jsonb, frozen_at timestamptz, approved_by uuid references staff(id),
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
create unique index ux_dataset_ver on dataset_versions (coalesce(client_id,'00000000-0000-0000-0000-000000000000'::uuid), version_no);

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
create or replace function guard_case() returns trigger language plpgsql as $$
declare st text;
begin
  select status into st from dataset_versions where id = new.dataset_version_id;
  if st <> 'draft' then raise exception 'dataset is frozen'; end if;
  if new.client_id is null and new.store_id is not null then raise exception 'platform case cannot reference a store'; end if;
  return new;
end $$;
create trigger trg_guard_case before insert on dataset_cases for each row execute function guard_case();
create trigger trg_no_upd_cases before update or delete on dataset_cases for each row execute function forbid_mutation();

create table dataset_candidates (   -- 品質責任者の指定→管理者の承認
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, nominated_by uuid not null default auth.uid(),
  reason text not null, approved_by uuid, approved_at timestamptz,
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
create table dataset_activations (   -- 「現在の有効版」は最新の有効化の記録
  id bigint generated always as identity primary key,
  dataset_version_id uuid not null references dataset_versions(id),
  client_id uuid, activated_by uuid not null default auth.uid(), created_at timestamptz not null default now()
);

create table regression_runs (
  id uuid primary key default gen_random_uuid(),
  rule_set_version_id uuid not null references rule_set_versions(id),
  content_hash text not null,
  dataset_version_id uuid not null references dataset_versions(id),
  baseline_version_id uuid references rule_set_versions(id),   -- 現行の有効版
  runs_per_case int not null, model_name text not null,
  started_by uuid default auth.uid(), created_at timestamptz not null default now()
);
create table regression_results (
  run_id uuid not null references regression_runs(id),
  case_id uuid not null references dataset_cases(id),
  run_index int not null,
  actual_verdict verdict not null, detected_defects text[] not null default '{}',
  baseline_verdict verdict, baseline_detected text[] default '{}',
  in_scope boolean not null,         -- 変更の対象範囲に入るケースか
  primary key (run_id, case_id, run_index)
);
create table regression_run_finals (   -- 合否は、結果の行から DB が計算する（呼び出し側の申告を信用しない）
  run_id uuid primary key references regression_runs(id),
  passed boolean not null, criteria jsonb not null, finalized_at timestamptz not null default now()
);

-- 合否の計算（基準 R0〜R6。詳細は設計案v2.md 6章）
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
create trigger trg_on_run_final after insert on regression_run_finals for each row execute function on_run_final();

-- ---------- 7. 改善候補 ----------
create table analysis_runs (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),     -- 分析は1顧客に閉じる（別顧客の実データを混ぜない）
  store_ids uuid[] not null, period tstzrange not null,
  model_name text not null, input_count int not null, started_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique (id, client_id)
);
create or replace function check_analysis_run() returns trigger language plpgsql as $$
begin
  if cardinality(new.store_ids) > 1 and not (select cross_store_analysis from clients where id = new.client_id) then
    raise exception 'cross-store analysis is not enabled for this client';
  end if;
  if exists (select 1 from unnest(new.store_ids) s where not exists (select 1 from stores where id = s and client_id = new.client_id)) then
    raise exception 'store of another client';
  end if;
  return new;
end $$;
create trigger trg_check_analysis_run before insert on analysis_runs for each row execute function check_analysis_run();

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
alter table rule_set_versions add foreign key (source_candidate_id) references improvement_candidates(id);

create table candidate_evidence (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null, client_id uuid,
  source_type text not null check (source_type in ('edit_record','inspection_finding','dataset_case')),
  source_id uuid not null,
  role text not null check (role in ('supporting','counter')),
  summary text not null,
  foreign key (candidate_id, client_id) references improvement_candidates(id, client_id)
);
-- 根拠の整合：顧客の候補には同じ顧客の実例のみ。全社共通の候補には「一般化した架空データ」のみ（実データは不可）
create or replace function check_evidence() returns trigger language plpgsql security definer set search_path = public as $$
declare ec uuid;
begin
  if new.source_type = 'edit_record' then select client_id into ec from edit_records where id = new.source_id;
  elsif new.source_type = 'inspection_finding' then select client_id into ec from inspection_findings where id = new.source_id;
  else
    select c.client_id into ec from dataset_cases c where c.id = new.source_id;
    if new.client_id is null and (select origin from dataset_cases where id = new.source_id) not in ('synthetic_generalized','injected_defect')
    then raise exception 'platform candidate may cite only generalized synthetic cases'; end if;
  end if;
  if new.client_id is not null and ec is distinct from new.client_id then raise exception 'evidence of another client'; end if;
  if new.client_id is null and new.source_type <> 'dataset_case' then raise exception 'platform candidate cannot cite real data'; end if;
  return new;
end $$;
create trigger trg_check_evidence before insert on candidate_evidence for each row execute function check_evidence();

create table candidate_opinions (   -- 品質責任者の確認・提案・コメント
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references improvement_candidates(id),
  kind text not null check (kind in ('confirm','comment','propose_change')),
  body text not null, created_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now()
);
create table candidate_decisions (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid not null references improvement_candidates(id),
  decision decision_kind not null,
  reason text, modified_proposal jsonb, risk_acknowledgement text,
  decided_by uuid not null default auth.uid() references staff(id),
  created_at timestamptz not null default now()
);
create or replace function check_decision() returns trigger language plpgsql security definer set search_path = public as $$
declare c improvement_candidates;
begin
  if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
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
create trigger trg_check_decision before insert on candidate_decisions for each row execute function check_decision();
create or replace function guard_candidate() returns trigger language plpgsql as $$
begin
  if pg_trigger_depth() < 2 then raise exception 'candidate status changes only by decisions'; end if;
  return new;
end $$;
create trigger trg_guard_candidate before update on improvement_candidates for each row execute function guard_candidate();
-- [骨格] create_candidate(...) 関数：抽出条件（設計案v2.md 5章）を検査してから、候補と根拠を同一トランザクションで作成する。
--        distinct_replies／distinct_staff／individual_preference_risk は、根拠の行から関数内で計算し、呼び出し側の値を信用しない

-- ---------- 8. 適用・承認・監視・ロールバック ----------
create table rule_result_views (   -- 管理者がテスト結果を確認した記録
  id bigint generated always as identity primary key,
  rule_set_version_id uuid not null references rule_set_versions(id), content_hash text not null,
  viewed_by uuid not null default auth.uid(), viewed_at timestamptz not null default now()
);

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
create or replace function on_rule_application() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update rule_set_versions set status = 'retired' where id = new.previous_version_id and status = 'active';
  update rule_set_versions set status = 'active' where id = new.rule_set_version_id;
  update rule_sets set active_version_id = new.rule_set_version_id where id = new.rule_set_id;
  return new;
end $$;
create trigger trg_on_rule_application after insert on rule_applications for each row execute function on_rule_application();

-- 適用：唯一の入口。条件を満たさなければ、管理者でも適用できない
create or replace function apply_rule_version(p_version uuid, p_comment text default null, p_ack_untested boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare v rule_set_versions; rs rule_sets; missing int; new_id uuid; untested int;
begin
  if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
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
create or replace function rollback_rule(p_rule_set uuid, p_to_version uuid, p_reason text, p_incident uuid default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare rs rule_sets; new_id uuid;
begin
  if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;
  if coalesce(btrim(p_reason),'') = '' then raise exception 'reason required'; end if;
  select * into rs from rule_sets where id = p_rule_set for update;
  if not exists (select 1 from rule_applications a where a.rule_set_version_id = p_to_version and a.rule_set_id = p_rule_set) then
    raise exception 'target version was never active'; end if;
  insert into rule_applications(rule_set_id, rule_set_version_id, previous_version_id, kind, comment, incident_id)
    values (p_rule_set, p_to_version, rs.active_version_id, 'rollback', p_reason, p_incident) returning id into new_id;
  return new_id;
end $$;

create table rule_monitorings (
  id uuid primary key default gen_random_uuid(),
  rule_application_id uuid not null unique references rule_applications(id),
  rule_set_id uuid not null references rule_sets(id), client_id uuid,
  started_at timestamptz not null default now(),
  planned_end_at timestamptz not null, max_end_at timestamptz not null,
  min_evaluations int not null, degrade_points numeric not null
);
create table monitoring_evaluations (   -- 評価の記録（追記）。判定は in_progress / ok / warning / undetermined
  id uuid primary key default gen_random_uuid(),
  monitoring_id uuid not null references rule_monitorings(id),
  evaluated_at timestamptz not null default now(),
  n_new int not null, n_base int not null,
  metrics jsonb not null,               -- 指標ごとの 変更後・変更前・差（ポイント）・信頼区間
  outcome text not null check (outcome in ('in_progress','ok','warning','undetermined')),
  note text
);
create table incidents (                -- 重大な事実誤認（検査の検出・スタッフの指摘・公開後の報告）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid, draft_id uuid, version_id uuid,
  rule_set_id uuid references rule_sets(id), rule_set_version_id uuid references rule_set_versions(id),
  detected_via text not null check (detected_via in ('inspection','staff_flag','post_report')),
  status text not null default 'investigating' check (status in ('investigating','closed')),  -- status は incident_events のトリガーから更新
  created_at timestamptz not null default now()
);
create table incident_events (
  id uuid primary key default gen_random_uuid(),
  incident_id uuid not null references incidents(id),
  status text not null check (status in ('investigating','closed')),
  cause text check (cause in ('rule_defect','inspection_miss','store_info_error','model_variance','input_issue','other')),
  action text check (action in ('none','rollback','rule_fix','dataset_fix','recheck_replies','other')),
  note text not null check (btrim(note) <> ''),
  rollback_application_id uuid references rule_applications(id),
  actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  constraint chk_close_needs_cause check (status <> 'closed' or (cause is not null and action is not null))
);
alter table rule_applications add foreign key (incident_id) references incidents(id);
-- [骨格] open_incident_if_needed()：inspection_findings に、severity='critical' かつ item が
--        review_consistency／store_info_accuracy の行が入ったとき、その版の生成に使ったルール版を特定し、
--        incidents を作成（status=investigating）して管理者・品質責任者へ通知する。重複は draft 単位で1件にまとめる
-- [骨格] evaluate_monitoring(monitoring_id)：設計案v2.md 7章の手順で monitoring_evaluations を追記する（定期ジョブ）

-- ---------- 9. 監査ログ（改ざん検知のための連鎖ハッシュ） ----------
create table audit_log (
  id bigint generated always as identity primary key,
  actor uuid default auth.uid(), action text not null,
  table_name text not null, row_id text, row_digest text not null,
  prev_hash text, chain_hash text not null, created_at timestamptz not null default now()
);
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
-- [骨格] verify_audit_chain()：連鎖の再計算と、各追記専用テーブルの行ダイジェストの再計算を比較し、不一致を返す（日次ジョブ）

-- ---------- 10. 追記専用の一括設定 ----------
do $$
declare t text;
begin
  foreach t in array array[
    'reviews','reply_versions','generation_runs','generation_rule_versions','inspections','inspection_rule_versions',
    'inspection_findings','edit_records','edit_reason_links','edit_issue_links','draft_status_events','approvals',
    'policy_settings','row_history','dataset_candidates','dataset_activations','regression_runs','regression_results',
    'regression_run_finals','analysis_runs','candidate_evidence','candidate_opinions','candidate_decisions',
    'rule_result_views','rule_applications','rule_monitorings','monitoring_evaluations','incident_events','audit_log']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
  end loop;
  -- 監査ログへの記録（重要な追記専用テーブル）
  foreach t in array array['reply_versions','edit_records','approvals','rule_applications','candidate_decisions','regression_run_finals','incident_events','draft_status_events']
  loop
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);
  end loop;
end $$;

-- ---------- 11. 権限（RLS） ----------
-- 方針：表への直接書き込みを全面的に取り上げ、読み取りだけ RLS で許可する。書き込みは SECURITY DEFINER 関数（RPC）経由
revoke all on all tables in schema public from anon, authenticated;
grant select on all tables in schema public to authenticated;

do $$
declare t text;
begin
  foreach t in array array[
    'staff','clients','industries','stores','staff_assignments','store_facts','policy_settings','rule_sets','rule_set_versions',
    'reviews','reply_drafts','reply_versions','generation_runs','generation_rule_versions','inspections','inspection_rule_versions',
    'inspection_findings','edit_records','edit_reason_links','edit_issue_links','issue_tags','draft_transitions','draft_status_events','approvals',
    'dataset_versions','dataset_cases','dataset_candidates','dataset_activations','regression_runs','regression_results','regression_run_finals',
    'analysis_runs','improvement_candidates','candidate_evidence','candidate_opinions','candidate_decisions','rule_result_views',
    'rule_applications','rule_monitorings','monitoring_evaluations','incidents','incident_events','audit_log','row_history']
  loop execute format('alter table %I enable row level security', t); end loop;
end $$;

-- 顧客・店舗に属する業務データ：担当割り当て（管理者は全て）
create policy p_clients   on clients   for select to authenticated using (app_can_access(id));
create policy p_stores    on stores    for select to authenticated using (app_can_access(client_id, id));
create policy p_facts     on store_facts for select to authenticated using (app_can_access(client_id, store_id));
create policy p_reviews   on reviews   for select to authenticated using (app_can_access(client_id, store_id));
create policy p_drafts    on reply_drafts for select to authenticated using (app_can_access(client_id, store_id));
create policy p_versions  on reply_versions for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
create policy p_inspect   on inspections for select to authenticated
  using (exists (select 1 from reply_versions v join reply_drafts d on d.id = v.draft_id where v.id = version_id and app_can_access(d.client_id, d.store_id)));
create policy p_findings  on inspection_findings for select to authenticated using (app_can_access(client_id));
create policy p_edits     on edit_records for select to authenticated using (app_can_access(client_id));
create policy p_status    on draft_status_events for select to authenticated using (app_can_access(client_id));
create policy p_approvals on approvals for select to authenticated using (app_can_access(client_id));
create policy p_assign    on staff_assignments for select to authenticated using (staff_id = auth.uid() or app_role() in ('quality_lead','admin'));
create policy p_staff     on staff for select to authenticated using (id = auth.uid() or app_role() in ('quality_lead','admin'));
create policy p_industry  on industries for select to authenticated using (true);
create policy p_transit   on draft_transitions for select to authenticated using (true);
create policy p_tags      on issue_tags for select to authenticated using (app_role() in ('quality_lead','admin'));

-- 品質ルール・データセット・回帰テスト・改善候補・適用・監視：品質責任者と管理者のみ。全社共通（client_id が null）は両者が閲覧可
create policy p_rule_sets on rule_sets for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_rule_vers on rule_set_versions for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_ds        on dataset_versions for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_cases     on dataset_cases for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_dscand    on dataset_candidates for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_dsact     on dataset_activations for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_runs      on regression_runs for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_results   on regression_results for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_finals    on regression_run_finals for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_analysis  on analysis_runs for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_cand      on improvement_candidates for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_evid      on candidate_evidence for select to authenticated
  using (app_role() in ('quality_lead','admin') and (client_id is null or app_can_access(client_id)));
create policy p_opin      on candidate_opinions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_decide    on candidate_decisions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_apps      on rule_applications for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_mon       on rule_monitorings for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_moneval   on monitoring_evaluations for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_inc       on incidents for select to authenticated using (app_role() in ('quality_lead','admin') and app_can_access(client_id));
create policy p_incev     on incident_events for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_views     on rule_result_views for select to authenticated using (app_role() = 'admin');
create policy p_policy    on policy_settings for select to authenticated using (app_role() in ('quality_lead','admin'));

-- 管理者のみ：監査ログ・変更履歴
create policy p_audit     on audit_log for select to authenticated using (app_role() = 'admin');
create policy p_hist      on row_history for select to authenticated using (app_role() = 'admin');

-- 生成・検査の補助テーブルは、親テーブルに準じる（実装時に親の可視性へ結合）
create policy p_genrun    on generation_runs for select to authenticated using (app_can_access(client_id));
create policy p_genrv     on generation_rule_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_insrv     on inspection_rule_versions for select to authenticated using (app_role() in ('quality_lead','admin'));
create policy p_erl       on edit_reason_links for select to authenticated
  using (exists (select 1 from edit_records e where e.id = edit_record_id and app_can_access(e.client_id)));
create policy p_eil       on edit_issue_links for select to authenticated using (app_role() in ('quality_lead','admin'));

-- 注意：service_role（サーバーの生成・分析ジョブ専用）は RLS を迂回する。
--   このためデータ整合は、RLS ではなく上記の複合外部キー・トリガー・関数で守る。
--   service_role のキーは、サーバー側の環境変数に限定し、ブラウザ・ログ・リポジトリに出さない。
--   ジョブは 1 回の処理で 1 顧客の入力だけを扱う（外部LLMへの 1 リクエストにも、複数顧客を含めない）。
