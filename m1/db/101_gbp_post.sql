-- =====================================================================
-- M1：GBP連携 A3＝承認済みの返信の投稿・審査状態の確認（2026-12-15 利用者の承認。設計：docs/GBP連携_A3設計（返信の投稿）.md）
-- 決定：投稿できる人＝品質責任者・統括管理者（能力 post_gbp）／承認後の自動の投稿は、しない（人が押したときだけ）／Googleにすでに返信がある口コミには、投稿しない（要確認＝conflict）
-- 追加：能力 post_gbp／表 gbp_post_attempts（送信の状態と、Googleの審査状態を、別の列で持つ）／関数：rpc_gbp_request_post・rpc_gbp_cancel_post・rpc_gbp_review_status／
--       m1_gbp_claim_post・m1_gbp_post_result・m1_gbp_due_checks（サーバー用ロール m1_app のみ）／トリガー：投稿が開いている間は、返信文の新しい版を作れない
-- 守ること：投稿する文章は、DBが、承認済み・失効なし・保留なし・指紋一致の版から取得する（要求から、受け取らない）。宛先は、DBのリンクから取得する。
--           投稿APIの成功＝「Googleが受け付けた」だけ。公開済みとは、判定しない（審査状態を、別に管理）。既存の post_attempts・下書きの状態・承認の仕組みは、変更しない（成功時に、既存のゲートを通して、記録する）
-- 保存しない：Googleの返信の本文（読み戻しの照合は、ダイジェストのみ）
-- 【検証範囲】ローカルPostgreSQL・架空データ。実際のGBPへの投稿は、しない。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

insert into capabilities(code, description) values ('post_gbp', 'GBPへの返信の投稿の依頼（品質責任者・統括管理者）');
insert into role_capabilities(role, capability) values ('admin', 'post_gbp'), ('quality_lead', 'post_gbp');
alter table gbp_events drop constraint gbp_events_kind_check;
alter table gbp_events add constraint gbp_events_kind_check check (kind in ('consent_recorded', 'consent_revoked', 'connect_started', 'state_invalid', 'connected', 'connect_failed', 'secret_stored', 'refresh_failed', 'reauth_required', 'disconnected', 'revoke_failed', 'locations_synced', 'location_linked', 'location_unlinked', 'sync_succeeded', 'sync_partial', 'sync_failed', 'sync_settings_changed',
  'post_requested', 'post_sent', 'post_confirmed', 'post_rejected', 'post_failed', 'post_unknown', 'post_conflict', 'post_cancelled', 'post_stale', 'post_record_failed'));

create table gbp_post_attempts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  store_id uuid not null,
  review_id uuid not null references reviews(id),
  link_id uuid not null references gbp_review_links(id),
  draft_id uuid not null references reply_drafts(id),
  version_id uuid not null references reply_versions(id),
  text_digest text not null check (length(text_digest) = 64),   -- 承認した版の指紋
  idem_key text not null unique,
  send_state text not null check (send_state in ('queued', 'sending', 'succeeded', 'failed', 'unknown', 'conflict', 'cancelled')),
  google_state text check (google_state is null or google_state in ('pending', 'approved', 'rejected', 'unspecified', 'stale')),
  policy_violation text check (policy_violation is null or length(policy_violation) <= 60),
  attempts int not null default 0 check (attempts >= 0),
  error_kind text check (error_kind is null or length(error_kind) <= 40),
  lease_expires_at timestamptz,
  sent_at timestamptz,
  confirmed_at timestamptz,
  next_check_at timestamptz,
  requested_by uuid not null references staff(id),
  requested_at timestamptz not null default now(),
  post_attempt_id uuid references post_attempts(id),
  updated_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
create unique index gbp_post_one_open on gbp_post_attempts(link_id) where send_state in ('queued', 'sending', 'unknown');   -- 開いている投稿は、1つの口コミに1つ（二重投稿の防止）
create unique index gbp_post_one_success on gbp_post_attempts(link_id, version_id) where send_state = 'succeeded';           -- 同じ版は、1回だけ、成功できる
alter table gbp_post_attempts enable row level security;
create policy p_gbp_post_sel on gbp_post_attempts for select to authenticated using (app_can_access(client_id, store_id));   -- 状態のみ（本文なし）。担当者が、状態を見られる
create policy g_gbp_post on gbp_post_attempts as restrictive for all to authenticated, anon using (app_gate_status());
grant select on gbp_post_attempts to authenticated;

-- 投稿が開いている間（待機・送信中・不明）は、その下書きの新しい版（編集・選び直し）を、作れない
create function _m1_t_gbp_post_edit_block() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if exists (select 1 from gbp_post_attempts where draft_id = new.draft_id and send_state in ('queued', 'sending', 'unknown')) then
    raise exception 'a GBP post is in progress for this draft: cancel it first' using errcode = '23514';
  end if;
  return new;
end $$;
create trigger trg_gbp_post_edit_block before insert on reply_versions for each row execute function _m1_t_gbp_post_edit_block();

create function _m1_gbp_event_sys(p_client uuid, p_kind text, p_detail text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into gbp_events(client_id, kind, actor, detail) values (p_client, p_kind, auth.uid(), left(p_detail, 200));
  perform audit_write('gbp_' || p_kind, 'gbp_post_attempts', coalesce(p_client::text, '-'), jsonb_build_object('detail', left(coalesce(p_detail, ''), 100)));
end $$;
create function _m1_gbp_consent_ok(p_client uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce((select kind = 'granted' and 'reply_post' = any(scopes) from gbp_consents where client_id = p_client order by at desc, id desc limit 1), false) $$;

-- 連携の解除のとき：開いている投稿を閉じる。待機中＝失敗（not_connected）。送信中・結果不明＝要確認（Googleに届いたか、確認できない）。閉じないと、編集・新しい依頼が、永久にできない
create function _m1_gbp_close_open_posts(p_client uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  update gbp_post_attempts set send_state = 'failed', error_kind = 'not_connected', lease_expires_at = null, next_check_at = null, updated_at = now() where client_id = p_client and send_state = 'queued';
  update gbp_post_attempts set send_state = 'conflict', error_kind = 'disconnected_unconfirmed', lease_expires_at = null, next_check_at = null, updated_at = now() where client_id = p_client and send_state in ('sending', 'unknown');
  update gbp_post_attempts set next_check_at = null, updated_at = now() where client_id = p_client and send_state = 'succeeded' and google_state = 'pending';   -- 審査状態の確認は、止める（解除済み）
end $$;

-- ---------- 依頼（前提条件は、すべて、DBが検査する）----------
create function rpc_gbp_request_post(p_draft uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; l gbp_review_links; v_id uuid; txt text;
begin
  d := _m1_draft(p_draft); perform _m1_require('post_gbp');
  select * into v from reply_versions where id = d.current_version_id;
  if d.status <> 'approved' then raise exception 'the draft is not approved (status=%)', d.status using errcode = '23514'; end if;
  if not exists (select 1 from approvals ap where ap.version_id = v.id and ap.fingerprint = v.fingerprint) then raise exception 'no valid approval for the current version' using errcode = '42501'; end if;
  if _m1_judgment_share(d.review_id) <> 'normal_reply' then raise exception 'posting is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  select * into l from gbp_review_links where review_id = d.review_id and deleted_at is null;
  if not found then raise exception 'this review is not linked to Google (or was deleted there)' using errcode = '23514'; end if;
  if not exists (select 1 from gbp_connections where client_id = d.client_id and status = 'connected') then raise exception 'the Google connection is not active' using errcode = '23514'; end if;
  if not _m1_gbp_consent_ok(d.client_id) then raise exception 'the client''s consent for posting replies is missing or revoked' using errcode = '23514'; end if;
  if l.reply_present then raise exception 'Google already has a reply for this review: confirm it first' using errcode = '23514'; end if;
  txt := _m1_body(v.body_blob);
  if txt is null or btrim(txt) = '' or octet_length(txt) > 4096 then raise exception 'the reply text must be 1..4096 bytes' using errcode = '22023'; end if;
  begin
    insert into gbp_post_attempts(client_id, store_id, review_id, link_id, draft_id, version_id, text_digest, idem_key, send_state, requested_by, next_check_at)
    values (d.client_id, d.store_id, d.review_id, l.id, d.id, v.id, v.fingerprint, 'post:' || l.id || ':' || v.id || ':' || gen_random_uuid(), 'queued', auth.uid(), now()) returning id into v_id;
  exception when unique_violation then raise exception 'a post for this review is already in progress or was already sent' using errcode = '23514';
  end;
  perform _m1_gbp_event(d.client_id, 'post_requested', 'attempt ' || v_id);
  return v_id;
end $$;

create function rpc_gbp_cancel_post(p_attempt uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a gbp_post_attempts;
begin
  perform _m1_require('post_gbp');
  select * into a from gbp_post_attempts where id = p_attempt for update;
  if not found or not app_can_access(a.client_id, a.store_id) then raise exception 'attempt not found' using errcode = 'P0002'; end if;
  if a.send_state <> 'queued' then raise exception 'only a queued post can be cancelled (state=%)', a.send_state using errcode = '23514'; end if;
  update gbp_post_attempts set send_state = 'cancelled', updated_at = now() where id = a.id;
  perform _m1_gbp_event(a.client_id, 'post_cancelled', 'attempt ' || a.id);
end $$;

-- 口コミの、GBPの状態（画面用。本文なし）：リンク・Googleの返信の有無と審査状態・最新の投稿の状態
create function rpc_gbp_review_status(p_review uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; l gbp_review_links; a gbp_post_attempts;
begin
  r := _m1_review(p_review);
  select * into l from gbp_review_links where review_id = r.id;
  if not found then return jsonb_build_object('linked', false); end if;
  select * into a from gbp_post_attempts where review_id = r.id order by requested_at desc limit 1;
  return jsonb_build_object('linked', true, 'deleted', l.deleted_at is not null, 'reply_present', l.reply_present, 'reply_state', l.reply_state,
    'post', case when a.id is null then null else jsonb_build_object('id', a.id, 'send_state', a.send_state, 'google_state', a.google_state, 'policy_violation', a.policy_violation, 'error_kind', a.error_kind, 'requested_at', a.requested_at, 'sent_at', a.sent_at, 'confirmed_at', a.confirmed_at) end);
end $$;

-- ---------- サーバー用ロール（m1_app）のみ ----------
-- 確保：1件を、送信中にして、承認済みの本文・宛先を、DBから、返す（再検査つき）。期限切れのリースは、結果不明にする
create function m1_gbp_claim_post() returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a gbp_post_attempts; d reply_drafts; v reply_versions; l gbp_review_links; loc gbp_locations; reason text; txt text;
begin
  update gbp_post_attempts set send_state = 'unknown', lease_expires_at = null, next_check_at = now(), error_kind = 'lease_expired', updated_at = now() where send_state = 'sending' and lease_expires_at < now();
  -- 長く確認できない投稿を閉じる（トークンを取れない等で、確認が進まないとき、編集・新しい依頼が、永久にできなくなるのを防ぐ）：結果不明が72時間を超えた＝要確認／審査中が72時間を超えた＝確認できず（stale）
  update gbp_post_attempts set send_state = 'conflict', error_kind = 'unconfirmed_timeout', next_check_at = null, updated_at = now() where send_state = 'unknown' and updated_at < now() - interval '72 hours';
  update gbp_post_attempts set google_state = 'stale', next_check_at = null, updated_at = now() where send_state = 'succeeded' and google_state = 'pending' and sent_at < now() - interval '72 hours';
  select * into a from gbp_post_attempts where send_state = 'queued' and coalesce(next_check_at, now()) <= now() order by requested_at for update skip locked limit 1;
  if not found then return null; end if;
  select * into d from reply_drafts where id = a.draft_id; select * into v from reply_versions where id = a.version_id;
  select * into l from gbp_review_links where id = a.link_id; select * into loc from gbp_locations where id = l.location_id;
  reason := case
    when d.status <> 'approved' or d.current_version_id is distinct from a.version_id then 'approval_invalid'
    when not exists (select 1 from approvals ap where ap.version_id = a.version_id and ap.fingerprint = v.fingerprint) then 'approval_invalid'
    when _m1_judgment_share(a.review_id) <> 'normal_reply' then 'review_on_hold'
    when l.deleted_at is not null then 'review_deleted'
    when not exists (select 1 from gbp_connections where client_id = a.client_id and status = 'connected') then 'not_connected'
    when not _m1_gbp_consent_ok(a.client_id) then 'consent_missing'
    when l.reply_present then 'reply_exists'
    else null end;
  if reason is null then
    txt := _m1_body(v.body_blob);
    if txt is null or _m1_sha256(txt) <> v.fingerprint or a.text_digest <> v.fingerprint then reason := 'integrity'; end if;
  end if;
  if reason is not null then
    update gbp_post_attempts set send_state = case when reason = 'reply_exists' then 'conflict' else 'failed' end, error_kind = reason, updated_at = now() where id = a.id;
    perform _m1_gbp_event_sys(a.client_id, case when reason = 'reply_exists' then 'post_conflict' else 'post_failed' end, reason);
    return jsonb_build_object('attempt_id', a.id, 'rejected', reason);
  end if;
  update gbp_post_attempts set send_state = 'sending', lease_expires_at = now() + interval '5 minutes', attempts = attempts + 1, updated_at = now() where id = a.id;
  return jsonb_build_object('attempt_id', a.id, 'client_id', a.client_id, 'account', loc.account_name, 'location', loc.gbp_location, 'external_review_id', l.external_review_id, 'text', txt, 'attempts', a.attempts + 1);
end $$;

-- 結果の記録（状態の遷移は、DBが検査する）
create function m1_gbp_post_result(p_attempt uuid, p_outcome text, p_error_kind text default null, p_google_state text default null, p_violation text default null) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a gbp_post_attempts; d reply_drafts; v reply_versions; txt text; pb uuid; pa uuid; age interval; nxt interval; gs text;
begin
  select * into a from gbp_post_attempts where id = p_attempt for update;
  if not found then raise exception 'attempt not found' using errcode = 'P0002'; end if;
  if p_google_state is not null and p_google_state not in ('pending', 'approved', 'rejected', 'unspecified') then raise exception 'invalid google state' using errcode = '22023'; end if;
  if p_outcome in ('sent', 'confirmed') then
    -- 解除・72時間で、要確認として閉じられた後に、実際には、送られていたことが分かった場合も、記録する（送られた事実を、残す）
    if a.send_state = 'conflict' and a.error_kind in ('disconnected_unconfirmed', 'unconfirmed_timeout') then null;
    elsif (p_outcome = 'sent' and a.send_state <> 'sending') or (p_outcome = 'confirmed' and a.send_state not in ('unknown', 'sending')) then raise exception 'invalid transition % -> %', a.send_state, p_outcome using errcode = '23514'; end if;
    update gbp_post_attempts set send_state = 'succeeded', google_state = coalesce(p_google_state, 'pending'), policy_violation = left(p_violation, 60), sent_at = coalesce(sent_at, now()), lease_expires_at = null, error_kind = null,
      next_check_at = case when coalesce(p_google_state, 'pending') in ('approved', 'rejected') then null else now() + interval '1 minute' end, confirmed_at = case when p_outcome = 'confirmed' or p_google_state in ('approved', 'rejected') then now() end, updated_at = now() where id = a.id;
    perform _m1_gbp_event_sys(a.client_id, case when p_outcome = 'confirmed' then 'post_confirmed' else 'post_sent' end, 'attempt ' || a.id || ' ' || coalesce(p_google_state, 'pending'));
    -- 既存の「手動投稿の記録」と同じ記録（承認済みの現在の版のみ・保留中は不可＝既存のゲートが、DBで、検査）。失敗しても、Googleには送られているため、要確認として残す
    begin
      select * into d from reply_drafts where id = a.draft_id; select * into v from reply_versions where id = a.version_id; txt := _m1_body(v.body_blob);
      pb := _m1_blob(a.client_id, txt);
      insert into post_attempts(draft_id, version_id, client_id, store_id, posted_blob, posted_digest, matched, recorded_by) values (d.id, v.id, a.client_id, a.store_id, pb, _m1_sha256(btrim(txt)), true, a.requested_by) returning id into pa;
      update reply_drafts set status = 'posted' where id = d.id and status = 'approved';
      insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, a.client_id, 'posted', a.requested_by, jsonb_build_object('attempt_id', pa, 'via', 'gbp'));
      update gbp_post_attempts set post_attempt_id = pa where id = a.id;
    exception when others then
      update gbp_post_attempts set error_kind = 'record_failed' where id = a.id;
      perform _m1_gbp_event_sys(a.client_id, 'post_record_failed', 'attempt ' || a.id || ' ' || sqlstate);
    end;
  elsif p_outcome = 'retry' then
    if a.send_state not in ('sending', 'unknown') then raise exception 'invalid transition % -> retry', a.send_state using errcode = '23514'; end if;
    if a.attempts >= 3 then
      update gbp_post_attempts set send_state = 'failed', error_kind = 'retries_exhausted', lease_expires_at = null, next_check_at = null, updated_at = now() where id = a.id;
      perform _m1_gbp_event_sys(a.client_id, 'post_failed', 'retries_exhausted');
    else
      update gbp_post_attempts set send_state = 'queued', error_kind = left(p_error_kind, 40), lease_expires_at = null, next_check_at = now() + make_interval(secs => 30 * (2 ^ a.attempts)::int), updated_at = now() where id = a.id;
    end if;
  elsif p_outcome = 'failed' then
    if a.send_state not in ('sending', 'unknown', 'queued') then raise exception 'invalid transition % -> failed', a.send_state using errcode = '23514'; end if;
    update gbp_post_attempts set send_state = 'failed', error_kind = left(coalesce(p_error_kind, 'error'), 40), lease_expires_at = null, next_check_at = null, updated_at = now() where id = a.id;
    perform _m1_gbp_event_sys(a.client_id, 'post_failed', coalesce(p_error_kind, 'error'));
  elsif p_outcome = 'unknown' then
    if a.send_state <> 'sending' then raise exception 'invalid transition % -> unknown', a.send_state using errcode = '23514'; end if;
    update gbp_post_attempts set send_state = 'unknown', error_kind = left(coalesce(p_error_kind, 'unknown'), 40), lease_expires_at = null, next_check_at = now(), updated_at = now() where id = a.id;   -- 結果不明は、すぐに、読み戻す（盲目的に、再送しない）
    perform _m1_gbp_event_sys(a.client_id, 'post_unknown', coalesce(p_error_kind, 'unknown'));
  elsif p_outcome = 'conflict' then
    if a.send_state not in ('sending', 'unknown', 'queued') then raise exception 'invalid transition % -> conflict', a.send_state using errcode = '23514'; end if;
    update gbp_post_attempts set send_state = 'conflict', error_kind = left(coalesce(p_error_kind, 'reply_exists'), 40), lease_expires_at = null, next_check_at = null, updated_at = now() where id = a.id;
    perform _m1_gbp_event_sys(a.client_id, 'post_conflict', coalesce(p_error_kind, 'reply_exists'));
  elsif p_outcome = 'state' then   -- 審査状態の読み戻し
    if a.send_state <> 'succeeded' then raise exception 'invalid transition % -> state', a.send_state using errcode = '23514'; end if;
    gs := coalesce(p_google_state, 'pending'); age := now() - a.sent_at;
    nxt := case when age < interval '10 minutes' then interval '1 minute' when age < interval '1 hour' then interval '5 minutes' when age < interval '6 hours' then interval '30 minutes' when age < interval '24 hours' then interval '2 hours' else interval '6 hours' end;
    if gs in ('approved', 'rejected') then
      update gbp_post_attempts set google_state = gs, policy_violation = left(p_violation, 60), confirmed_at = now(), next_check_at = null, updated_at = now() where id = a.id;
      perform _m1_gbp_event_sys(a.client_id, case when gs = 'approved' then 'post_confirmed' else 'post_rejected' end, 'attempt ' || a.id || ' ' || gs || coalesce(' ' || left(p_violation, 60), ''));
    elsif age > interval '72 hours' then
      update gbp_post_attempts set google_state = 'stale', next_check_at = null, updated_at = now() where id = a.id;
      perform _m1_gbp_event_sys(a.client_id, 'post_stale', 'attempt ' || a.id);
    else
      update gbp_post_attempts set google_state = gs, next_check_at = now() + nxt, updated_at = now() where id = a.id;
    end if;
  else raise exception 'invalid outcome' using errcode = '22023';
  end if;
end $$;

-- 実行待ちの確認：結果不明の投稿（読み戻し）・審査中の投稿（審査状態の読み戻し）
create function m1_gbp_due_checks() returns jsonb language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('attempt_id', a.id, 'kind', case when a.send_state = 'unknown' then 'unknown' else 'state' end, 'client_id', a.client_id, 'account', loc.account_name, 'location', loc.gbp_location, 'external_review_id', l.external_review_id,
      'digest_text', _m1_body(v.body_blob), 'attempts', a.attempts) order by a.updated_at), '[]'::jsonb)
  from gbp_post_attempts a join gbp_review_links l on l.id = a.link_id join gbp_locations loc on loc.id = l.location_id join reply_versions v on v.id = a.version_id
  where (a.send_state = 'unknown' and coalesce(a.next_check_at, now()) <= now()) or (a.send_state = 'succeeded' and a.google_state = 'pending' and coalesce(a.next_check_at, now()) <= now()) $$;

grant execute on function rpc_gbp_request_post(uuid), rpc_gbp_cancel_post(uuid), rpc_gbp_review_status(uuid) to authenticated;

reset role;
commit;
