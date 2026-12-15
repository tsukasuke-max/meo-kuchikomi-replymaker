-- =====================================================================
-- M1：GBP連携 A2＝口コミの取得・同期（2026-12-15 利用者の承認。設計：docs/GBP連携_A2設計（口コミの同期）.md。決定：実行者＝同期の責任者（統括管理者）の名義／自動の返信案の生成＝既定で有効（1日50件）／取り込み＝直近90日）
-- 追加：表 gbp_sync_settings・gbp_review_links・gbp_sync_runs／能力 run_gbp_sync（統括管理者・品質責任者）／関数：rpc_gbp_set_sync_settings・rpc_gbp_run_begin・rpc_gbp_ingest・rpc_gbp_open_reviews・rpc_gbp_mark_missing・rpc_gbp_run_finish・rpc_gbp_note_auto_generation・rpc_gbp_auto_generation_count／m1_gbp_due_syncs（m1_app のみ）
-- 変更：gbp_locations に account_name／gbp_events の種類に、同期の結果を追加／rpc_gbp_upsert_locations（アカウント名を保存）／rpc_hold_review（Google由来の口コミは、保留の理由メモを残さない＝理由コードのみ）
-- 保存しない：投稿者名・プロフィール画像・匿名か否か（reviewer の全項目）／Google上の返信の本文（有無・審査状態・更新時刻のみ）。口コミの本文は、A0の置き場（30日以内）のみ
-- 保存する：口コミのID（暗号化されたID）・updateTime・星・内容のダイジェスト（SHA-256。塩なし：短い口コミは、辞書で推測される可能性がある。更新の検出のため、保持）・返信の有無と審査状態・件数
-- 変更しないもの：承認・保留の判定・既存のRLS・追記専用の表
-- 【検証範囲】ローカルPostgreSQL・架空データ。実際のGoogleには、接続しない。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

alter table gbp_locations add column account_name text check (account_name is null or length(account_name) <= 200);   -- v4.9のURLに必要
alter table gbp_events drop constraint gbp_events_kind_check;
alter table gbp_events add constraint gbp_events_kind_check check (kind in ('consent_recorded', 'consent_revoked', 'connect_started', 'state_invalid', 'connected', 'connect_failed', 'secret_stored', 'refresh_failed', 'reauth_required', 'disconnected', 'revoke_failed', 'locations_synced', 'location_linked', 'location_unlinked', 'sync_succeeded', 'sync_partial', 'sync_failed', 'sync_settings_changed'));

insert into capabilities(code, description) values ('run_gbp_sync', 'GBPの口コミの手動の同期（統括管理者・品質責任者）');
insert into role_capabilities(role, capability) values ('admin', 'run_gbp_sync'), ('quality_lead', 'run_gbp_sync');

create table gbp_sync_settings (   -- 顧客ごとの同期の設定（変更は、関数のみ）
  client_id uuid primary key references clients(id),
  enabled boolean not null default false,
  interval_minutes int not null default 60 check (interval_minutes between 15 and 1440),
  lookback_days int not null default 90 check (lookback_days between 1 and 365),
  auto_generate boolean not null default true,
  daily_generate_limit int not null default 50 check (daily_generate_limit between 0 and 1000),
  responsible uuid references staff(id),      -- 同期の責任者（統括管理者）。自動同期は、この人の名義で実行する
  consecutive_failures int not null default 0,
  next_run_at timestamptz,
  updated_at timestamptz not null default now()
);
create table gbp_review_links (   -- Googleの口コミと、アプリの口コミの対応（IDと状態のみ。本文・投稿者は、保存しない）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  location_id uuid not null references gbp_locations(id),
  external_review_id text not null check (length(external_review_id) between 1 and 300),
  review_id uuid unique references reviews(id),       -- null＝返信済み（Google上）で、本文を取り込んでいない口コミ
  source text not null check (source in ('auto', 'manual')),
  star smallint check (star between 1 and 5),
  rating_only boolean not null default false,
  last_update_time timestamptz,
  content_digest text check (content_digest is null or length(content_digest) = 64),
  reply_present boolean not null default false,
  reply_state text check (reply_state is null or reply_state in ('pending', 'approved', 'rejected', 'unspecified')),
  reply_update_time timestamptz,
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  deleted_at timestamptz,
  auto_generated_at timestamptz,
  unique (location_id, external_review_id)
);
create index gbp_review_links_client on gbp_review_links(client_id, last_seen_at);
create table gbp_sync_runs (   -- 同期の履歴（本文は、含まない）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  trigger text not null check (trigger in ('manual', 'auto')),
  actor uuid not null references staff(id),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  status text not null check (status in ('running', 'succeeded', 'partial', 'failed')),
  pages int not null default 0, fetched int not null default 0, created int not null default 0, updated int not null default 0, unchanged int not null default 0,
  reply_changed int not null default 0, rehydrated int not null default 0, deleted int not null default 0, skipped int not null default 0, failed int not null default 0,
  error_kind text check (error_kind is null or length(error_kind) <= 40),
  next_retry_at timestamptz
);
create unique index gbp_sync_runs_one_running on gbp_sync_runs(client_id) where status = 'running';   -- 1顧客に、実行中は、1つ
alter table gbp_sync_settings enable row level security; alter table gbp_review_links enable row level security; alter table gbp_sync_runs enable row level security;
do $$ declare t text; begin
  foreach t in array array['gbp_sync_settings', 'gbp_review_links', 'gbp_sync_runs'] loop
    execute format('create policy p_%1$s_sel on %1$I for select to authenticated using (app_can_access(client_id) and has_cap(''view_gbp''))', t);
    execute format('create policy g_%1$s on %1$I as restrictive for all to authenticated, anon using (app_gate_status())', t);
  end loop;
end $$;
grant select on gbp_sync_settings, gbp_review_links, gbp_sync_runs to authenticated;

-- ---------- 内部 ----------
create function _m1_volatile_rehydrate(p_blob uuid, p_client uuid, p_store uuid, p_body text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into gbp_review_content(blob_id, client_id, store_id, kind, body, expires_at) values (p_blob, p_client, p_store, 'review_body', p_body, now() + interval '30 days') on conflict (blob_id) do update set body = excluded.body, fetched_at = now(), expires_at = excluded.expires_at where gbp_review_content.expires_at <= now();   -- 期限切れで、まだ削除されていない行も、戻せる
end $$;

-- ---------- 設定（統括管理者）----------
create function rpc_gbp_set_sync_settings(p_client uuid, p_enabled boolean, p_interval int default 60, p_lookback int default 90, p_auto_generate boolean default true, p_limit int default 50) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  insert into gbp_sync_settings(client_id, enabled, interval_minutes, lookback_days, auto_generate, daily_generate_limit, responsible, next_run_at)
  values (c.id, p_enabled, p_interval, p_lookback, p_auto_generate, p_limit, case when p_enabled then auth.uid() end, case when p_enabled then now() end)
  on conflict (client_id) do update set enabled = excluded.enabled, interval_minutes = excluded.interval_minutes, lookback_days = excluded.lookback_days, auto_generate = excluded.auto_generate, daily_generate_limit = excluded.daily_generate_limit,
    responsible = case when excluded.enabled then auth.uid() else null end, next_run_at = case when excluded.enabled then now() else null end, consecutive_failures = 0, updated_at = now();
  perform _m1_gbp_event(c.id, 'sync_settings_changed', case when p_enabled then 'enabled interval=' || p_interval || ' lookback=' || p_lookback else 'disabled' end);
end $$;

-- ---------- 同期の実行 ----------
-- 同期（口コミの取得・保存）を許す条件：連携が「接続中」で、顧客の最新の同意が「付与」かつ「口コミの取得（review_read）」を含む。取り込みの各ページで、再検査する（解除・同意の取り消しの後に、保存しない）
create function _m1_gbp_read_ok(p_client uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from gbp_connections where client_id = p_client and status = 'connected')
     and coalesce((select kind = 'granted' and 'review_read' = any(scopes) from gbp_consents where client_id = p_client order by at desc, id desc limit 1), false) $$;

create function rpc_gbp_run_begin(p_client uuid, p_trigger text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; st gbp_sync_settings; rid uuid; last_ok timestamptz;
begin
  perform _m1_require('run_gbp_sync'); c := _m1_gbp_client(p_client);
  if p_trigger not in ('manual', 'auto') then raise exception 'invalid trigger' using errcode = '22023'; end if;
  select * into st from gbp_sync_settings where client_id = c.id;
  if p_trigger = 'auto' and (st.client_id is null or not st.enabled or st.responsible is distinct from auth.uid()) then raise exception 'auto sync is not enabled for this actor' using errcode = '42501'; end if;
  if p_trigger = 'auto' and not has_cap('manage_gbp') then raise exception 'auto sync requires an administrator as the responsible person' using errcode = '42501'; end if;   -- 責任者が、統括管理者でなくなったとき、自動同期は、続けない
  if not exists (select 1 from gbp_connections where client_id = c.id and status = 'connected') then raise exception 'not connected' using errcode = '23514'; end if;
  if not _m1_gbp_read_ok(c.id) then raise exception 'the client''s consent for reading reviews is missing or revoked' using errcode = '23514'; end if;
  update gbp_sync_runs set status = 'failed', finished_at = now(), error_kind = 'stale' where client_id = c.id and status = 'running' and started_at < now() - interval '30 minutes';
  begin
    insert into gbp_sync_runs(client_id, trigger, actor, status) values (c.id, p_trigger, auth.uid(), 'running') returning id into rid;
  exception when unique_violation then raise exception 'a sync is already running' using errcode = '23514';
  end;
  select max(finished_at) into last_ok from gbp_sync_runs where client_id = c.id and status = 'succeeded';
  return jsonb_build_object('run_id', rid, 'last_success_at', last_ok, 'lookback_days', coalesce(st.lookback_days, 90), 'auto_generate', coalesce(st.auto_generate, true), 'daily_generate_limit', coalesce(st.daily_generate_limit, 50),
    'locations', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.gbp_location, 'account', l.account_name, 'title', l.title) order by l.title) from gbp_locations l where l.client_id = c.id and l.store_id is not null), '[]'::jsonb));
end $$;

create function rpc_gbp_ingest(p_run uuid, p_location uuid, p_reviews jsonb, p_source text default 'auto') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare run gbp_sync_runs; loc gbp_locations; st gbp_sync_settings; e jsonb; l gbp_review_links; rev review_revisions; rid uuid; ext text; v_star smallint; cmt text; body_store text; dg text; upd timestamptz; crt timestamptz; cutoff timestamptz;
  rep_present boolean; rep_state text; rep_upd timestamptz; v_rating_only boolean; blob uuid; vn int; err_state text;
  new_ids uuid[] := '{}'; upd_ids uuid[] := '{}'; n_new int := 0; n_upd int := 0; n_same int := 0; n_reply int := 0; n_reh int := 0; n_skip int := 0; n_fail int := 0;
begin
  perform _m1_require('register_review'); perform _m1_require('run_gbp_sync');
  select * into run from gbp_sync_runs where id = p_run and status = 'running';
  if not found or not app_can_access(run.client_id) then raise exception 'sync run not found' using errcode = 'P0002'; end if;
  perform 1 from gbp_connections where client_id = run.client_id for share;   -- 解除（for update）と、直列にする：解除の後に、本文を保存しない
  if not _m1_gbp_read_ok(run.client_id) then raise exception 'sync is not permitted (not connected, or consent missing)' using errcode = '23514'; end if;
  select * into loc from gbp_locations where id = p_location and client_id = run.client_id;
  if not found then raise exception 'location not found' using errcode = 'P0002'; end if;
  if p_reviews is null or jsonb_typeof(p_reviews) <> 'array' or jsonb_array_length(p_reviews) > 100 then raise exception 'reviews must be an array of at most 100' using errcode = '22023'; end if;
  select * into st from gbp_sync_settings where client_id = run.client_id;
  cutoff := now() - make_interval(days => coalesce(st.lookback_days, 90));
  for e in select * from jsonb_array_elements(p_reviews) loop
    begin
      ext := e->>'external_id'; v_star := nullif(e->>'star', '')::smallint; upd := nullif(e->>'update_time', '')::timestamptz; crt := nullif(e->>'create_time', '')::timestamptz;
      if ext is null or length(ext) > 300 or v_star is null or v_star not between 1 and 5 or coalesce(upd, crt) is null then n_fail := n_fail + 1; continue; end if;
      cmt := btrim(coalesce(e->>'comment', '')); v_rating_only := cmt = '';
      body_store := left(case when v_rating_only then '（評価のみ・コメントなし）' else cmt end, 5000);
      dg := coalesce(nullif(e->>'digest', ''), _m1_sha256(cmt));   -- サーバーが、鍵つきHMACを渡す（短い口コミの、辞書による推測を防ぐ）。渡されないときの代替は、塩なしSHA-256
      if dg !~ '^[0-9a-f]{64}$' then n_fail := n_fail + 1; continue; end if;
      rep_present := coalesce((e->'reply'->>'present')::boolean, false); rep_state := nullif(e->'reply'->>'state', ''); rep_upd := nullif(e->'reply'->>'update_time', '')::timestamptz;
      if not rep_present then rep_state := null; rep_upd := null; elsif rep_state is null or rep_state not in ('pending', 'approved', 'rejected', 'unspecified') then rep_state := 'unspecified'; end if;
      select * into l from gbp_review_links where location_id = loc.id and external_review_id = ext for update;
      if not found then
        if rep_present then   -- Google上で、返信済み：本文は、取り込まない（状態のみ）
          insert into gbp_review_links(client_id, location_id, external_review_id, review_id, source, star, rating_only, last_update_time, content_digest, reply_present, reply_state, reply_update_time)
          values (loc.client_id, loc.id, ext, null, p_source, v_star, v_rating_only, coalesce(upd, crt), dg, true, rep_state, rep_upd);
          n_skip := n_skip + 1; continue;
        end if;
        if coalesce(upd, crt) < cutoff or loc.store_id is null then   -- 取り込む期間の外・店舗に紐付いていない拠点
          insert into gbp_review_links(client_id, location_id, external_review_id, review_id, source, star, rating_only, last_update_time, content_digest, reply_present)
          values (loc.client_id, loc.id, ext, null, p_source, v_star, v_rating_only, coalesce(upd, crt), dg, false);
          n_skip := n_skip + 1; continue;
        end if;
        insert into reviews(client_id, store_id, star, posted_on, created_by) values (loc.client_id, loc.store_id, v_star, (coalesce(crt, upd) at time zone 'Asia/Tokyo')::date, auth.uid()) returning id into rid;
        blob := _m1_blob_volatile(loc.client_id, loc.store_id, body_store, 'review_body', now() + interval '30 days');
        insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (rid, loc.client_id, loc.store_id, 1, blob, auth.uid());
        insert into gbp_review_links(client_id, location_id, external_review_id, review_id, source, star, rating_only, last_update_time, content_digest, reply_present, reply_state, reply_update_time)
        values (loc.client_id, loc.id, ext, rid, p_source, v_star, v_rating_only, coalesce(upd, crt), dg, false, null, null);
        new_ids := new_ids || rid; n_new := n_new + 1;
      else
        if l.reply_present is distinct from rep_present or l.reply_state is distinct from rep_state or l.reply_update_time is distinct from rep_upd then n_reply := n_reply + 1; end if;
        if l.review_id is null then
          if not rep_present and l.reply_present and coalesce(upd, crt) >= cutoff and loc.store_id is not null then   -- Google上の返信が、なくなった：作業の対象にする
            insert into reviews(client_id, store_id, star, posted_on, created_by) values (loc.client_id, loc.store_id, v_star, (coalesce(crt, upd) at time zone 'Asia/Tokyo')::date, auth.uid()) returning id into rid;
            blob := _m1_blob_volatile(loc.client_id, loc.store_id, body_store, 'review_body', now() + interval '30 days');
            insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (rid, loc.client_id, loc.store_id, 1, blob, auth.uid());
            update gbp_review_links set review_id = rid, deleted_at = null where id = l.id;
            new_ids := new_ids || rid; n_new := n_new + 1;
          else n_same := n_same + 1; end if;
        else
          rid := l.review_id; rev := _m1_latest_revision(rid);
          if dg is distinct from l.content_digest then   -- 内容が変わった：新しい版（判定は、未分類に戻り、開いている返信案は、無効になる＝既存の仕組み）
            select coalesce(max(version_no), 0) + 1 into vn from review_revisions where review_id = rid;
            blob := _m1_blob_volatile(loc.client_id, rev.store_id, body_store, 'review_body', now() + interval '30 days');
            insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (rid, loc.client_id, rev.store_id, vn, blob, auth.uid());
            update reviews set star = v_star where id = rid and reviews.star is distinct from v_star;
            upd_ids := upd_ids || rid; n_upd := n_upd + 1;
          elsif _m1_volatile_expired(rev.body_blob) and not rep_present and l.deleted_at is null then   -- 本文が、期限で消えたが、まだ未返信：同じ入れ物に、本文を戻す（版・判定は、そのまま）
            perform _m1_volatile_rehydrate(rev.body_blob, loc.client_id, rev.store_id, body_store); n_reh := n_reh + 1;
            -- 本文が戻ったら、規則（重大案件・事実確認）を、あらためて、本文に、適用する（期限切れの間に「通常」になっていても、保留に戻す）
            if _m1_judgment(rid) = 'normal_reply' and (cardinality(_m1_severe_hits(body_store)) > 0 or _m1_fact_check_hit(body_store)) then
              perform _m1_set_judgment(rid, 'quality_review', case when cardinality(_m1_severe_hits(body_store)) > 0 then 'sensitive:' || (_m1_severe_hits(body_store))[1] else 'fact_check_needed' end, 'rule', '本文の再取得の後の規則の判定', 'normal_reply');
              perform _m1_invalidate_open_drafts(rid, 'hold');
            end if;
          else n_same := n_same + 1; end if;
        end if;
        update gbp_review_links set star = v_star, rating_only = v_rating_only, last_update_time = coalesce(upd, crt), content_digest = dg, reply_present = rep_present, reply_state = rep_state, reply_update_time = rep_upd, last_seen_at = now(), deleted_at = null where id = l.id;
      end if;
    exception when others then n_fail := n_fail + 1; get stacked diagnostics err_state = returned_sqlstate;   -- 1件の失敗で、ページ全体を止めない（最初の失敗の種類を、記録）
      update gbp_sync_runs set error_kind = coalesce(error_kind, 'ingest:' || err_state) where id = p_run;
    end;
  end loop;
  update gbp_sync_runs set pages = pages + 1, fetched = fetched + jsonb_array_length(p_reviews), created = created + n_new, updated = updated + n_upd, unchanged = unchanged + n_same, reply_changed = reply_changed + n_reply, rehydrated = rehydrated + n_reh, skipped = skipped + n_skip, failed = failed + n_fail where id = p_run;
  return jsonb_build_object('created', to_jsonb(new_ids), 'updated', to_jsonb(upd_ids), 'new', n_new, 'changed', n_upd, 'unchanged', n_same, 'reply_changed', n_reply, 'rehydrated', n_reh, 'skipped', n_skip, 'failed', n_fail);
end $$;

-- 削除の確認の対象（今回の同期で、見えなかった・未返信・直近の口コミ）
create function rpc_gbp_open_reviews(p_run uuid, p_location uuid, p_limit int default 20) returns text[]
language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare run gbp_sync_runs; st gbp_sync_settings;
begin
  perform _m1_require('run_gbp_sync');
  select * into run from gbp_sync_runs where id = p_run and status = 'running';
  if not found or not app_can_access(run.client_id) then raise exception 'sync run not found' using errcode = 'P0002'; end if;
  select * into st from gbp_sync_settings where client_id = run.client_id;
  return coalesce((select array_agg(external_review_id) from (select external_review_id from gbp_review_links
    where location_id = p_location and client_id = run.client_id and review_id is not null and reply_present = false and deleted_at is null and last_seen_at < run.started_at
      and first_seen_at >= now() - make_interval(days => coalesce(st.lookback_days, 90)) order by last_seen_at limit least(coalesce(p_limit, 20), 50)) x), '{}');
end $$;
-- Google上で、削除されていた口コミ：本文を、即削除し、作業の対象から外す
create function rpc_gbp_mark_missing(p_run uuid, p_location uuid, p_external_ids text[]) returns int
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare run gbp_sync_runs; x text; l gbp_review_links; n int := 0; k int;
begin
  perform _m1_require('run_gbp_sync');
  select * into run from gbp_sync_runs where id = p_run and status = 'running';
  if not found or not app_can_access(run.client_id) then raise exception 'sync run not found' using errcode = 'P0002'; end if;
  foreach x in array coalesce(p_external_ids, '{}') loop
    select * into l from gbp_review_links where location_id = p_location and client_id = run.client_id and external_review_id = x and deleted_at is null for update;
    if not found then continue; end if;
    update gbp_review_links set deleted_at = now() where id = l.id;
    if l.review_id is not null then
      with d as (delete from gbp_review_content where blob_id in (select body_blob from review_revisions where review_id = l.review_id) or blob_id in (select summary_blob from review_analyses where review_id = l.review_id) returning 1) select count(*) into k from d;
      insert into gbp_content_purges(client_id, reason, rows_deleted, run_by) values (run.client_id, 'manual', k, auth.uid());
    end if;
    n := n + 1;
  end loop;
  update gbp_sync_runs set deleted = deleted + n where id = p_run;
  return n;
end $$;

create function rpc_gbp_run_finish(p_run uuid, p_status text, p_error_kind text default null) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare run gbp_sync_runs; st gbp_sync_settings; wait_min int;
begin
  perform _m1_require('run_gbp_sync');
  if p_status not in ('succeeded', 'partial', 'failed') then raise exception 'invalid status' using errcode = '22023'; end if;
  select * into run from gbp_sync_runs where id = p_run and status = 'running' for update;
  if not found or not app_can_access(run.client_id) then raise exception 'sync run not found' using errcode = 'P0002'; end if;
  select * into st from gbp_sync_settings where client_id = run.client_id;
  if p_status = 'succeeded' then
    update gbp_sync_settings set consecutive_failures = 0, next_run_at = case when enabled then now() + make_interval(mins => interval_minutes) end where client_id = run.client_id;
    update gbp_sync_runs set status = 'succeeded', finished_at = now(), error_kind = null where id = p_run;
  else
    wait_min := least(360, 5 * (3 ^ least(coalesce(st.consecutive_failures, 0), 4))::int);   -- 5分→15分→45分→135分→360分
    update gbp_sync_settings set consecutive_failures = consecutive_failures + 1, next_run_at = case when enabled then now() + make_interval(mins => wait_min) end where client_id = run.client_id;
    update gbp_sync_runs set status = p_status, finished_at = now(), error_kind = left(p_error_kind, 40), next_retry_at = case when st.enabled then now() + make_interval(mins => wait_min) end where id = p_run;
  end if;
  perform _m1_gbp_event(run.client_id, case p_status when 'succeeded' then 'sync_succeeded' when 'partial' then 'sync_partial' else 'sync_failed' end, left(coalesce(p_error_kind, run.trigger), 100));
end $$;

create function rpc_gbp_note_auto_generation(p_review uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews;
begin
  r := _m1_review(p_review); perform _m1_require('generate_reply'); perform _m1_require('run_gbp_sync');
  update gbp_review_links set auto_generated_at = now() where review_id = r.id;
end $$;
create function rpc_gbp_auto_generation_count(p_client uuid) returns int language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _m1_require('run_gbp_sync'); perform _m1_gbp_client(p_client);
  return (select count(*)::int from gbp_review_links where client_id = p_client and auto_generated_at >= date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo');
end $$;

-- 実行待ちの自動同期（サーバーの定期処理。m1_app のみ）
create function m1_gbp_due_syncs() returns table(client_id uuid, responsible uuid) language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select s.client_id, s.responsible from gbp_sync_settings s join gbp_connections c on c.client_id = s.client_id and c.status = 'connected'
  where s.enabled and s.responsible is not null and _m1_gbp_read_ok(s.client_id)
    and exists (select 1 from staff u where u.id = s.responsible and u.active and u.role = 'admin') and coalesce(s.next_run_at, now()) <= now() and not exists (select 1 from gbp_sync_runs r where r.client_id = s.client_id and r.status = 'running' and r.started_at > now() - interval '30 minutes') $$;

-- 自動同期の状態（画面用・読み取り専用）：有効か、責任者が、現在も、有効な統括管理者か（品質責任者は、他の職員の行を、読めないため、関数で返す。個人の情報は、返さない）
create function rpc_gbp_sync_state(p_client uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare s gbp_sync_settings;
begin
  perform _m1_require('view_gbp'); perform _m1_gbp_client(p_client);
  select * into s from gbp_sync_settings where client_id = p_client;
  if not found then return jsonb_build_object('enabled', false, 'responsible_ok', true); end if;
  return jsonb_build_object('enabled', s.enabled, 'responsible_ok', not s.enabled or exists (select 1 from staff u where u.id = s.responsible and u.active and u.role = 'admin'));
end $$;
grant execute on function rpc_gbp_sync_state(uuid) to authenticated;

-- 本文の読み出し（利用者ロール用）：目印の本文は、期限内のみ本文を返し、期限切れ・削除済みは、案内文を返す。保管庫の本文を、直接、選ばない
create function rpc_text(p_blob uuid) returns text language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select _m1_body(c.id) from content_blobs c where c.id = p_blob and app_can_access(c.client_id) $$;
grant execute on function rpc_text(uuid) to authenticated;

grant execute on function rpc_gbp_set_sync_settings(uuid, boolean, int, int, boolean, int), rpc_gbp_run_begin(uuid, text), rpc_gbp_ingest(uuid, uuid, jsonb, text), rpc_gbp_open_reviews(uuid, uuid, int),
  rpc_gbp_mark_missing(uuid, uuid, text[]), rpc_gbp_run_finish(uuid, text, text), rpc_gbp_note_auto_generation(uuid), rpc_gbp_auto_generation_count(uuid) to authenticated;

-- 判定の変更の入口：期限切れ（本文が消えている）口コミは、「通常」にできない（案内文を、規則にかけた結果で、保留をすり抜けない）
create or replace function _m1_set_judgment(p_review uuid, p_to judgment_kind, p_reason text, p_source text, p_note text, p_expected judgment_kind default null) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; v_from judgment_kind;
begin
  select * into r from reviews where id = p_review;
  if p_to = 'normal_reply' and exists (select 1 from review_revisions rr where rr.review_id = p_review) and _m1_volatile_expired((_m1_latest_revision(p_review)).body_blob) then
    raise exception 'review content expired: it cannot be classified as normal until the content is fetched again' using errcode = '22023';
  end if;
  select judgment into v_from from review_judgments where review_id = p_review for update;
  if p_expected is not null and v_from is distinct from p_expected then
    raise exception 'the judgment changed concurrently (expected %, current %): retry', p_expected, v_from using errcode = '40001';
  end if;
  update review_judgments set judgment = p_to, reason_code = p_reason, source = p_source, set_by = auth.uid(), updated_at = now() where review_id = p_review;
  insert into review_judgment_events(review_id, client_id, from_judgment, to_judgment, reason_code, source, actor, note)
  values (p_review, r.client_id, v_from, p_to, p_reason, p_source, auth.uid(), p_note);
end $$;

create or replace function rpc_gbp_upsert_locations(p_client uuid, p_locations jsonb) returns int
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; e jsonb; n int := 0;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  if not exists (select 1 from gbp_connections where client_id = c.id and status = 'connected') then raise exception 'not connected' using errcode = '23514'; end if;
  if p_locations is null or jsonb_typeof(p_locations) <> 'array' or jsonb_array_length(p_locations) > 200 then raise exception 'locations must be an array of at most 200' using errcode = '22023'; end if;
  for e in select * from jsonb_array_elements(p_locations) loop
    insert into gbp_locations(client_id, gbp_location, title, verified, account_name) values (c.id, e->>'name', left(e->>'title', 200), (e->>'verified')::boolean, left(e->>'account', 200))
      on conflict (client_id, gbp_location) do update set title = excluded.title, verified = excluded.verified, account_name = coalesce(excluded.account_name, gbp_locations.account_name), updated_at = now();
    n := n + 1;
  end loop;
  perform _m1_gbp_event(c.id, 'locations_synced', n || ' locations');
  return n;
end $$;

create or replace function rpc_hold_review(p_review uuid, p_reason_code text, p_note text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; j judgment_kind; rv review_revisions;
begin
  r := _m1_review(p_review); perform _m1_require('hold_review');
  if p_reason_code is null or p_reason_code !~ '^[a-z_:]{3,60}$' then raise exception 'reason code is required' using errcode = '22023'; end if;
  rv := _m1_latest_revision(r.id);
  if _m1_is_volatile(rv.body_blob) then p_note := null; end if;   -- Google由来の口コミ：保留の理由メモに、口コミの語句（派生物）を、残さない（理由コードのみ）
  j := _m1_lock_judgment(r.id);      -- 権限の検査の後に、判定の行をロックし、ロック後の判定で検査する
  if j = 'quality_review' then raise exception 'already on hold (quality review)' using errcode = '23514'; end if;
  perform _m1_set_judgment(r.id, 'quality_review', p_reason_code, case when app_role() = 'quality_lead' then 'quality_lead' else 'staff' end, left(p_note, 300), j);
  perform _m1_invalidate_open_drafts(r.id, 'hold');
end $$;

reset role;
commit;
