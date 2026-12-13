-- =====================================================================
-- 最終設計v5.4 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → v5.3 → この v5.4
-- 位置づけ：v5.3 の統合前点検で見つけた不足の解消案（既存のDDL案は直接変更せず、この追補で置き換える）
--   A. 候補選択のやり直し（選択・解除の履歴を追記専用で保存。同一セットから有効な返信版は常に1つ以下）
--   B. 個人情報（保管庫・自由記述の列）：消去・匿名化・保存期限の対象の整理（collect_blob_ids の定義）
--   C. システム実行主体の記録（system_action_log）と、既存の監査ログ（audit_log）との統合
--   D. 口コミ本文なしの確認記録（確認者・確認日時・確認根拠）
--   E. v5.3 の修正（ai_calls への集約との整合）
-- 注意：新しい評価項目の追加ではない。実行前に、品質責任者・管理者の確認と承認が必要。
-- =====================================================================

-- ---------- E. v5.3 の修正：生成の記録は ai_calls に集約（v3 で generation_runs から prompt_version・model_name を削除したのと同じ） ----------
alter table reply_candidate_sets drop column prompt_version, drop column model_name;

-- ---------- C-1. システム実行主体の記録（先に定義：A・D から使う） ----------
-- 自動処理（トリガー・定期ジョブ）と、人の操作を区別する。人の操作が原因で、システムが続けて行った処理も記録（原因の操作者を残す）。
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
-- 定期ジョブは、冒頭で set_config('app.system_job','scheduled',true) を設定する（定期ジョブの関数の責務）
-- 返信の状態履歴：実行主体の区別と、システム処理の記録への参照
alter table draft_status_events
  add column actor_kind text not null default (case when current_setting('app.actor', true) = 'system' then 'system' else 'human' end) check (actor_kind in ('human','system')),
  add column system_action_id uuid references system_action_log(id);
-- 既存のシステム処理（after_approval、on_review_revision、on_attempt_event 等）は、まだ system_action_id を持たない。
-- 一括で必須にすると既存の処理が失敗するため、制約にはせず、記録漏れを検出するビューを置く（統合時に、各処理を record_system_action に移行）
create or replace view v_system_events_without_action with (security_invoker = true) as
  select e.id as status_event_id, e.client_id, e.draft_id, e.from_status, e.to_status, e.created_at
  from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null;

-- ---------- A. 候補選択のやり直し ----------
-- v5.3 の「選択は1まとまりにつき1回（一意）」を、事象（選択・解除）の追記型に置き換える。
-- 規則：①同じ生成のまとまりでは、有効な選択は常に1つ以下（選択→解除→再選択の順にのみ追記できる）
--      ②解除・再選択の履歴は、すべて残る（上書きしない）③解除された版は、承認・投稿の対象にならない
--      ④投稿済みの版は、解除できない（修正は、新しい版として行う）
drop trigger if exists trg_version_needs_selection on reply_versions;
drop function if exists check_version_has_selection();
drop function if exists check_candidate_selection();
drop table reply_candidate_selections;        -- v5.3 の表（未実行）。事象型に置き換える
drop index if exists uq_version_per_candidate;   -- 同じ候補を解除後に選び直せるよう、1候補1版の一意を外す（1選択事象につき1版は、下の一意索引で保証）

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
create unique index uq_selected_version on reply_candidate_selection_events(version_id) where event = 'selected';   -- 1回の選択から作られる版は1つ
create unique index uq_released_version on reply_candidate_selection_events(version_id) where event = 'released';   -- 1つの版の解除は1回

create or replace function version_is_released(p_version uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from reply_candidate_selection_events e where e.version_id = p_version and e.event = 'released')
$$;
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
    if app_role() is null or not app_can_access(dr.client_id, dr.store_id) or not has_cap('edit_reply') then raise exception 'not allowed'; end if;
    if new.actor is distinct from auth.uid() then raise exception 'actor must be the caller'; end if;
  end if;
  if new.event = 'selected' then
    select * into c from reply_candidates where id = new.candidate_id;
    if prev.id is not null and prev.event <> 'released' then raise exception 'release the current selection before selecting again'; end if;   -- 有効な選択は常に1つ以下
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
create trigger trg_check_selection_event before insert on reply_candidate_selection_events for each row execute function check_selection_event();
-- 候補由来の版は、必ず「選択」の事象を伴う（コミット時に確認）
create or replace function check_version_has_selection() returns trigger language plpgsql as $$
begin
  if new.source_candidate_id is not null and not exists (
       select 1 from reply_candidate_selection_events s where s.version_id = new.id and s.event = 'selected' and s.candidate_id = new.source_candidate_id) then
    raise exception 'a version derived from a candidate requires a selection event';
  end if;
  return null;
end $$;
create constraint trigger trg_version_needs_selection after insert on reply_versions deferrable initially deferred
  for each row execute function check_version_has_selection();
-- 解除された版の上に、修正（手動・自動修正）を重ねない：解除したら、候補を選び直すまで、その返信の版を追加できない
create or replace function check_not_on_released() returns trigger language plpgsql security definer set search_path = public as $$
declare lv uuid;
begin
  if new.kind in ('manual','auto_fixed') then
    lv := latest_version_id(new.draft_id);
    if lv is not null and version_is_released(lv) then raise exception 'the latest version was released: select a candidate again before editing'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_not_on_released before insert on reply_versions for each row execute function check_not_on_released();
-- 解除された版は、承認も投稿もできない（v5.3 の approval_is_valid を置き換え）
create or replace function approval_is_valid(p_approval uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from approvals a where a.id = p_approval and a.decision = 'approved'
                   and a.version_id = latest_version_id(a.draft_id)
                   and not version_is_released(a.version_id)
                   and not exists (select 1 from approval_invalidations i where i.approval_id = a.id))
$$;
create or replace function check_approval_version_active() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.decision = 'approved' and version_is_released(new.version_id) then raise exception 'a released version cannot be approved'; end if;
  return new;
end $$;
create trigger trg_check_approval_version_active before insert on approvals for each row execute function check_approval_version_active();
-- 解除後の処理（AFTER INSERT）：承認の失効の記録、状態の復帰。システム処理として記録（C）
alter table approval_invalidations drop constraint approval_invalidations_reason_code_check;
alter table approval_invalidations add constraint approval_invalidations_reason_code_check check (reason_code in ('new_version_after_approval','selection_released'));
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
create trigger trg_after_selection_event after insert on reply_candidate_selection_events for each row execute function after_selection_event();
-- v5.3 の on_version_added を、システム処理の記録つきに置き換え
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
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s where s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind in ('manual','posted_actual')
    union select actor from reply_candidate_selection_events where draft_id = p_draft and actor is not null
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting'
    union select e.actor from quality_review_events e join quality_review_cases c on c.id = e.case_id where c.draft_id = p_draft and e.status in ('in_review','resolved')
    union select e.actor from fact_check_events e join fact_check_requests r on r.id = e.request_id where r.draft_id = p_draft and e.status in ('cleared','unverifiable'))
$$;
-- 権限（既存の能力モデルとの照合）：選択・解除は edit_reply（operator・quality_lead・admin。手動版の作成と同じ）。承認済みの選択の解除は、さらに reject_reply（quality_lead・admin）。
--   専用の新しい能力は追加しない。品質責任者が選択した返信は、別の品質責任者が承認する（自己承認の禁止）。

-- ---------- B. 個人情報：削除・匿名化・保存期限 ----------
-- B-1. 自由記述の列に、個人情報が入らないようにする（承認の理由は、コード＋保管庫）
alter table approvals
  add column reason_content_id uuid,
  add foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  add constraint chk_approval_reason_code check (reason is null or reason ~ '^[a-z][a-z0-9_]{0,63}$');
-- 差し戻し理由の詳細は、reason_content_id（保管庫）へ。reason はコードのみ（check_approval の「理由必須」はコードで満たす）
-- B-2. 削除要請の対象の収集（execute_erasure から呼ばれる。未定義だった collect_blob_ids の本体）
--   対象：口コミの版の本文／返信の版・候補（reply_body）／修正の差分・理由／検査の指摘の引用／実際の投稿文。
--   候補と返信の版は、同じ保管庫の行を共有し得る（選択時に複製しない）ため、行の重複は集合で除く。
create or replace function collect_blob_ids(p_request uuid, p_kind content_kind) returns uuid[]
language sql stable security definer set search_path = public as $$
  with rv as (select t.review_id from erasure_targets t where t.request_id = p_request),
  dr as (select d.id as draft_id from reply_drafts d join rv on rv.review_id = d.review_id),
  ids as (
    select r.body_content_id as id from review_revisions r join rv on rv.review_id = r.review_id where r.body_content_id is not null
    union select v.body_content_id from reply_versions v join dr on dr.draft_id = v.draft_id
    union select c.body_content_id from reply_candidates c join reply_candidate_sets s on s.id = c.set_id join dr on dr.draft_id = s.draft_id
    union select e.diff_content_id from edit_records e join dr on dr.draft_id = e.draft_id
    union select e.reason_content_id from edit_records e join dr on dr.draft_id = e.draft_id where e.reason_content_id is not null
    union select f.quote_content_id from inspection_findings f join inspections i on i.id = f.inspection_id join reply_versions v on v.id = i.version_id join dr on dr.draft_id = v.draft_id where f.quote_content_id is not null
    union select ev.actual_content_id from post_attempt_events ev join post_attempts p on p.id = ev.attempt_id join rv on rv.review_id = p.review_id where ev.actual_content_id is not null
    union select a.reason_content_id from approvals a join dr on dr.draft_id = a.draft_id where a.reason_content_id is not null
    union select s.note_content_id from reply_candidate_selection_events s join dr on dr.draft_id = s.draft_id where s.note_content_id is not null)
  select coalesce(array_agg(b.id), '{}') from content_blobs b where b.id in (select id from ids) and b.kind = p_kind and b.status = 'active'
$$;
-- 注：content_kind に未登録の種別（事実確認の主張・事実、引き継ぎのメモ、管理者への連絡の要約、判定理由、品質責任者確認の方針 等）は、
--     この関数の対象外。種別の追加と、対象への追加が必要（移行仕様 22章 2-3 の未解決事項）。
-- B-3. 保存期限：候補・選択・失効の記録は、口コミの完了（v_review_completion）から personal_data の期間（初期12か月）で、本文を消去・匿名化する。
--      行（IDと日時と状態）は、業務・承認履歴として残る（個人情報を含まない）。保管庫の本文は、期限到来の削除要請（origin='retention'）で消える。

-- ---------- D. 口コミ本文なしの確認記録（確認者・確認日時・確認根拠） ----------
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
create or replace function check_body_confirmation() returns trigger language plpgsql security definer set search_path = public as $$
declare rev review_revisions;
begin
  if tg_table_name = 'review_body_confirmations' then
    select * into rev from review_revisions where id = new.review_revision_id;
    if rev.body_state is distinct from 'none' then raise exception 'confirmation is only for body_state = none'; end if;
    if new.basis = 'api_response_empty' and rev.observed_via not in ('api_sync','api_notification') then raise exception 'api basis requires an api observation'; end if;
    if new.basis = 'screen_checked' and (app_role() is null or new.confirmed_by is distinct from auth.uid()) then raise exception 'screen confirmation must be by the caller'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_body_confirmation before insert on review_body_confirmations for each row execute function check_body_confirmation();
-- 本文なしの版は、確認の記録がなければコミットできない（本文なしと本文未取得を、確認なしに「なし」にできない）
create or replace function check_none_has_confirmation() returns trigger language plpgsql as $$
begin
  if new.body_state = 'none' and not exists (select 1 from review_body_confirmations c where c.review_revision_id = new.id) then
    raise exception 'body_state none requires a confirmation record (use not_fetched if the body has not been confirmed)';
  end if;
  return null;
end $$;
create constraint trigger trg_none_needs_confirmation after insert on review_revisions deferrable initially deferred
  for each row execute function check_none_has_confirmation();
-- 本文未取得 → 本文なし／本文あり への変更は、既存の版を更新せず、新しい口コミの版（revision_no+1）として追記する（口コミの版は追記専用）。

-- ---------- F. 追記専用・RLS・監査 ----------
do $$
declare t text;
begin
  foreach t in array array['system_action_log','reply_candidate_selection_events','review_body_confirmations']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);   -- 既存の監査ログ（連鎖ハッシュ）に統合
  end loop;
end $$;
create policy p_sysact on system_action_log for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('admin_request') or has_cap('incident_manage')));
create policy p_selev on reply_candidate_selection_events for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
create policy p_bodyconf on review_body_confirmations for select to authenticated using (app_can_access(client_id));
-- v5.3 の audit トリガー（reply_candidate_selections）は、表の削除とともに消える。

-- ---------- 未定義の関数・RPC：移行仕様 23章に、用途・呼び出し元・権限・入出力・状態変更・監査・依存関係を整理 ----------
