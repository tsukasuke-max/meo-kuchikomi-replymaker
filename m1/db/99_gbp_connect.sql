-- =====================================================================
-- M1：GBP連携 A1＝同意の記録・顧客ごとのOAuth連携・暗号化トークンの保管・連携解除・拠点の紐付け（2026-12-15 利用者の承認。設計：docs/GBP連携_A1設計（同意・OAuth・トークン）.md）
-- 追加：表 gbp_consents（追記専用）／gbp_connections／gbp_secrets（利用者ロールは、権限なし）／gbp_oauth_states／gbp_locations／gbp_events（追記専用）
--       能力：manage_gbp（統括管理者）・view_gbp（統括管理者・品質責任者）
--       関数：rpc_gbp_record_consent・rpc_gbp_begin・rpc_gbp_consume_state・rpc_gbp_mark_connected・rpc_gbp_note_failure・rpc_gbp_disconnect・rpc_gbp_upsert_locations・rpc_gbp_link_location・rpc_gbp_unlink_location
--             m1_gbp_secret_put・m1_gbp_secret_get・m1_gbp_secret_delete・m1_gbp_touch（サーバー用ロール m1_app のみ。トークンの暗号文の読み書き・更新の結果の記録）
-- 保存しない：Googleアカウントのメール・名前・プロフィール・パスワード・認可コード・平文のトークン（暗号文のみ。鍵は、DBの外）
-- 変更しないもの：既存の表・RPC・承認・保留・RLS・監査（監査の連鎖には、操作を記録する）
-- 実際のGoogle・実アカウントには、接続しない（試験は、モックのみ）。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

insert into capabilities(code, description) values
 ('manage_gbp', 'GBP連携の管理（同意の記録・連携・解除・拠点の紐付け。統括管理者のみ）'),
 ('view_gbp', 'GBP連携の状態の閲覧（統括管理者・品質責任者）');
insert into role_capabilities(role, capability) values ('admin', 'manage_gbp'), ('admin', 'view_gbp'), ('quality_lead', 'view_gbp');

create table gbp_consents (   -- 追記専用。顧客の同意の記録（自動返信・権限付与）。撤回は、新しい行
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  consent_version text not null check (length(btrim(consent_version)) between 1 and 40),
  scopes text[] not null check (cardinality(scopes) >= 1 and scopes <@ array['review_read', 'reply_post']),
  evidence text not null check (length(btrim(evidence)) between 1 and 300),   -- 根拠（契約書の番号など）。個人情報は、書かない
  kind text not null check (kind in ('granted', 'revoked')),
  confirmed_by uuid not null references staff(id),
  confirmed_on date not null,
  at timestamptz not null default clock_timestamp()   -- 同じトランザクションの中でも、記録の順序が、決まるように（最新の同意の判定）
);
create table gbp_connections (   -- 顧客ごとの連携の状態（変更は、定義者の関数のみ）
  client_id uuid primary key references clients(id),
  status text not null check (status in ('not_connected', 'pending', 'connected', 'reauth_required', 'revoke_pending', 'disconnected')),
  account_name text check (account_name is null or length(account_name) <= 200),   -- GBPのアカウントのリソース名（IDの文字列。メール・名前ではない）
  scopes text[] not null default '{}',
  connected_at timestamptz,
  last_refresh_at timestamptz,
  last_error_kind text check (last_error_kind is null or length(last_error_kind) <= 40),
  consent_id uuid references gbp_consents(id),
  updated_at timestamptz not null default now()
);
create table gbp_secrets (   -- リフレッシュトークンの暗号文（AES-256-GCM。鍵は、DBの外）。利用者ロールは、権限なし
  client_id uuid primary key references clients(id),
  ciphertext text not null check (length(ciphertext) between 1 and 4000),
  nonce text not null check (length(nonce) between 1 and 100),
  key_id text not null check (length(key_id) between 1 and 40),
  updated_at timestamptz not null default now()
);
create table gbp_oauth_states (   -- OAuthの state（ハッシュのみ）。10分の期限・1回限り・開始した統括管理者と顧客に結合
  state_hash text primary key check (length(state_hash) = 64),
  client_id uuid not null references clients(id),
  started_by uuid not null references staff(id),
  expires_at timestamptz not null,
  used_at timestamptz
);
create table gbp_locations (   -- GBPの拠点と、アプリの店舗の紐付け
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id),
  gbp_location text not null check (length(gbp_location) between 1 and 200),   -- 拠点のリソース名
  title text check (title is null or length(title) <= 200),
  verified boolean,                                                             -- 認証済みか（APIで確認できない場合は、null＝不明）
  store_id uuid,
  linked_by uuid references staff(id),
  linked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (client_id, gbp_location),
  foreign key (store_id, client_id) references stores(id, client_id)   -- 紐付け先の店舗は、同じ顧客に限る（DBが強制）
);
create unique index gbp_locations_one_store on gbp_locations(store_id) where store_id is not null;   -- 1つの店舗に、拠点は1つ
create table gbp_events (   -- 追記専用。操作・失敗の記録（トークン・認可コード・本文は、含まない）
  id bigserial primary key,
  client_id uuid references clients(id),
  kind text not null check (kind in ('consent_recorded', 'consent_revoked', 'connect_started', 'state_invalid', 'connected', 'connect_failed', 'secret_stored', 'refresh_failed', 'reauth_required', 'disconnected', 'revoke_failed', 'locations_synced', 'location_linked', 'location_unlinked')),
  actor uuid references staff(id),
  detail text check (detail is null or length(detail) <= 200),
  at timestamptz not null default now()
);
create index gbp_events_client_at on gbp_events(client_id, at);
do $$ declare t text; begin
  foreach t in array array['gbp_consents', 'gbp_events'] loop
    execute format('create trigger trg_%s_append_only before update or delete on %I for each row execute function _m1_forbid()', t, t);
    execute format('create trigger trg_%s_trunc before truncate on %I for each statement execute function _m1_forbid()', t, t);
  end loop;
  foreach t in array array['gbp_consents', 'gbp_connections', 'gbp_secrets', 'gbp_oauth_states', 'gbp_locations', 'gbp_events'] loop
    execute format('alter table %I enable row level security', t);
  end loop;
  foreach t in array array['gbp_consents', 'gbp_connections', 'gbp_locations'] loop
    execute format('create policy p_%1$s_sel on %1$I for select to authenticated using (app_can_access(client_id) and has_cap(''view_gbp''))', t);
    execute format('create policy g_%1$s on %1$I as restrictive for all to authenticated, anon using (app_gate_status())', t);
  end loop;
end $$;
create policy p_gbp_events_sel on gbp_events for select to authenticated using (client_id is not null and app_can_access(client_id) and has_cap('view_gbp'));
create policy g_gbp_events on gbp_events as restrictive for all to authenticated, anon using (app_gate_status());
grant select on gbp_consents, gbp_connections, gbp_locations, gbp_events to authenticated;   -- gbp_secrets・gbp_oauth_states は、権限なし

-- ---------- 内部：記録 ----------
create function _m1_gbp_event(p_client uuid, p_kind text, p_detail text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into gbp_events(client_id, kind, actor, detail) values (p_client, p_kind, auth.uid(), left(p_detail, 200));
  perform audit_write('gbp_' || p_kind, 'gbp_connections', coalesce(p_client::text, '-'), jsonb_build_object('detail', left(coalesce(p_detail, ''), 100)));
end $$;
create function _m1_gbp_client(p_client uuid) returns clients language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients;
begin
  select * into c from clients where id = p_client;
  if not found or not app_can_access(c.id) then raise exception 'client not found' using errcode = 'P0002'; end if;
  return c;
end $$;

-- ---------- 同意 ----------
create function rpc_gbp_record_consent(p_client uuid, p_version text, p_scopes text[], p_evidence text, p_kind text default 'granted', p_on date default current_date) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; v uuid; n_del int;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  perform 1 from gbp_connections where client_id = c.id for update;   -- 同期の取り込み（for share）・解除と、直列にする：取り消しの後に、取り込みが、本文を保存しない
  insert into gbp_consents(client_id, consent_version, scopes, evidence, kind, confirmed_by, confirmed_on) values (c.id, p_version, p_scopes, p_evidence, p_kind, auth.uid(), p_on) returning id into v;
  if p_kind = 'revoked' and 'review_read' = any(p_scopes) then   -- 口コミの取得の同意の取り消し：実行中の同期は、止める（取り込みは、ページごとに、同意も、再検査する）
    update gbp_sync_runs set status = 'failed', finished_at = now(), error_kind = 'consent_revoked' where client_id = c.id and status = 'running';
    with d as (delete from gbp_review_content where client_id = c.id returning 1) select count(*) into n_del from d;   -- 取得の同意の取り消し：保存している期限つきの本文を、削除する（解除と同じ扱い）。返信案の生成も、本文がないため、できなくなる
    insert into gbp_content_purges(client_id, reason, rows_deleted, run_by) values (c.id, 'manual', n_del, auth.uid());
  end if;
  perform _m1_gbp_event(c.id, case when p_kind = 'granted' then 'consent_recorded' else 'consent_revoked' end, p_version || ' / ' || array_to_string(p_scopes, ','));
  return v;
end $$;

-- ---------- 連携の開始（同意がないと、開始できない）----------
create function rpc_gbp_begin(p_client uuid, p_state_hash text, p_ttl_seconds int default 600) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; k gbp_consents; st text;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  perform pg_advisory_xact_lock(hashtextextended('gbp-connect:' || c.id::text, 0));   -- 顧客ごとに、直列にする（接続の行が、まだ、ないときも、並行の開始を、防ぐ）
  if p_ttl_seconds is null or p_ttl_seconds < 60 or p_ttl_seconds > 900 then raise exception 'ttl must be 60..900 seconds' using errcode = '22023'; end if;
  select * into k from gbp_consents where client_id = c.id order by at desc, id desc limit 1;
  if not found or k.kind <> 'granted' then raise exception 'consent required: record the client''s consent first' using errcode = '23514'; end if;
  select status into st from gbp_connections where client_id = c.id for update;
  if st = 'connected' then raise exception 'already connected: disconnect first' using errcode = '23514'; end if;   -- 再認証（reauth_required）からは、開始できる（トークンを、置き換える）
  if exists (select 1 from gbp_oauth_states where client_id = c.id and used_at is null and expires_at > now()) then raise exception 'a connection attempt is already in progress: complete it or wait for it to expire' using errcode = '23514'; end if;   -- 二重のクリック・並行の開始を、防ぐ（トークンと、接続の状態が、食い違うのを防ぐ）
  insert into gbp_connections(client_id, status, consent_id) values (c.id, 'pending', k.id)
    on conflict (client_id) do update set status = 'pending', consent_id = k.id, last_error_kind = null, updated_at = now();
  delete from gbp_oauth_states where expires_at < now() - interval '1 day';
  insert into gbp_oauth_states(state_hash, client_id, started_by, expires_at) values (p_state_hash, c.id, auth.uid(), now() + make_interval(secs => p_ttl_seconds));
  perform _m1_gbp_event(c.id, 'connect_started', null);
end $$;

-- state の検証（1回限り・期限・開始した統括管理者のみ）。戻り値＝顧客
create function rpc_gbp_consume_state(p_state_hash text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s gbp_oauth_states;
begin
  perform _m1_require('manage_gbp');
  select * into s from gbp_oauth_states where state_hash = p_state_hash for update;
  if not found or s.used_at is not null or s.expires_at < now() or s.started_by is distinct from auth.uid() then raise exception 'invalid or expired state' using errcode = '22023'; end if;
  update gbp_oauth_states set used_at = now() where state_hash = p_state_hash;
  return s.client_id;
end $$;

create function rpc_gbp_note_failure(p_client uuid, p_kind text, p_detail text default null) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _m1_require('manage_gbp');
  if p_kind not in ('state_invalid', 'connect_failed') then raise exception 'invalid kind' using errcode = '22023'; end if;
  if p_client is not null then
    perform _m1_gbp_client(p_client);
    update gbp_connections set status = case when status = 'pending' then 'not_connected' else status end, last_error_kind = left(p_kind, 40), updated_at = now() where client_id = p_client;
  end if;
  perform _m1_gbp_event(p_client, p_kind, p_detail);
end $$;

create function rpc_gbp_mark_connected(p_client uuid, p_account_name text, p_scopes text[]) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; st text;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  select status into st from gbp_connections where client_id = c.id for update;
  if st is distinct from 'pending' then raise exception 'connection is not pending' using errcode = '23514'; end if;
  if not exists (select 1 from gbp_secrets where client_id = c.id) then raise exception 'token is not stored' using errcode = '23514'; end if;
  update gbp_connections set status = 'connected', account_name = left(p_account_name, 200), scopes = coalesce(p_scopes, '{}'), connected_at = now(), last_refresh_at = now(), last_error_kind = null, updated_at = now() where client_id = c.id;
  perform _m1_gbp_event(c.id, 'connected', p_account_name);
end $$;

-- ---------- トークンの暗号文（サーバー用ロール m1_app のみ）----------
create function m1_gbp_secret_put(p_client uuid, p_ciphertext text, p_nonce text, p_key_id text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if not exists (select 1 from gbp_connections where client_id = p_client and status = 'pending') then raise exception 'no connection in progress' using errcode = '23514'; end if;
  insert into gbp_secrets(client_id, ciphertext, nonce, key_id) values (p_client, p_ciphertext, p_nonce, p_key_id)
    on conflict (client_id) do update set ciphertext = excluded.ciphertext, nonce = excluded.nonce, key_id = excluded.key_id, updated_at = now();
  insert into gbp_events(client_id, kind, actor, detail) values (p_client, 'secret_stored', null, 'key ' || p_key_id);
end $$;
create function m1_gbp_secret_get(p_client uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select jsonb_build_object('ciphertext', ciphertext, 'nonce', nonce, 'key_id', key_id) from gbp_secrets where client_id = p_client $$;
create function m1_gbp_secret_delete(p_client uuid) returns void language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  delete from gbp_secrets where client_id = p_client and not exists (select 1 from gbp_connections where client_id = p_client and status = 'connected') $$;   -- 接続中の顧客のトークンは、この関数では、消さない（解除は、rpc_gbp_disconnect）
-- 更新の結果の記録（成功＝最終更新・エラーの消去／invalid_grant＝再認証が必要／その他＝エラーの種類）
create function m1_gbp_touch(p_client uuid, p_ok boolean, p_error_kind text default null) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare st text;
begin
  select status into st from gbp_connections where client_id = p_client for update;
  if st is null then return; end if;
  if p_ok then
    update gbp_connections set last_refresh_at = now(), last_error_kind = null, updated_at = now() where client_id = p_client and status = 'connected';
  elsif p_error_kind = 'invalid_grant' and st = 'connected' then
    update gbp_connections set status = 'reauth_required', last_error_kind = 'invalid_grant', updated_at = now() where client_id = p_client;
    insert into gbp_events(client_id, kind, actor, detail) values (p_client, 'reauth_required', null, 'invalid_grant');
  else
    update gbp_connections set last_error_kind = left(coalesce(p_error_kind, 'error'), 40), updated_at = now() where client_id = p_client;
    insert into gbp_events(client_id, kind, actor, detail) values (p_client, 'refresh_failed', null, left(coalesce(p_error_kind, 'error'), 100));
  end if;
end $$;

-- ---------- 連携の解除（Googleの失効の結果を、受け取る）----------
create function rpc_gbp_disconnect(p_client uuid, p_revoke_ok boolean) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; st text; n int;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  select status into st from gbp_connections where client_id = c.id for update;
  if st is null or st in ('not_connected', 'disconnected') then raise exception 'not connected' using errcode = '23514'; end if;
  delete from gbp_secrets where client_id = c.id;                                      -- ローカルのトークンは、常に削除する
  update gbp_locations set store_id = null, linked_by = null, linked_at = null, updated_at = now() where client_id = c.id and store_id is not null;
  with d as (delete from gbp_review_content where client_id = c.id returning 1) select count(*) into n from d;   -- A0：期限つきの本文も、即削除
  insert into gbp_content_purges(client_id, reason, rows_deleted, run_by) values (c.id, 'disconnect', n, auth.uid());
  update gbp_sync_runs set status = 'failed', finished_at = now(), error_kind = 'disconnected' where client_id = c.id and status = 'running';   -- 実行中の同期は、止める（取り込みは、ページごとに、接続も再検査する）
  perform _m1_gbp_close_open_posts(c.id);                                               -- 開いている投稿（待機・送信中・結果不明）：解除の後は、送れず・読み戻せないため、閉じる
  update gbp_connections set status = case when p_revoke_ok then 'disconnected' else 'revoke_pending' end, last_error_kind = case when p_revoke_ok then null else 'revoke_failed' end, updated_at = now() where client_id = c.id;
  perform _m1_gbp_event(c.id, case when p_revoke_ok then 'disconnected' else 'revoke_failed' end, 'purged ' || n);
end $$;

-- ---------- 拠点 ----------
create function rpc_gbp_upsert_locations(p_client uuid, p_locations jsonb) returns int
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c clients; e jsonb; n int := 0;
begin
  perform _m1_require('manage_gbp'); c := _m1_gbp_client(p_client);
  if not exists (select 1 from gbp_connections where client_id = c.id and status = 'connected') then raise exception 'not connected' using errcode = '23514'; end if;
  if p_locations is null or jsonb_typeof(p_locations) <> 'array' or jsonb_array_length(p_locations) > 200 then raise exception 'locations must be an array of at most 200' using errcode = '22023'; end if;
  for e in select * from jsonb_array_elements(p_locations) loop
    insert into gbp_locations(client_id, gbp_location, title, verified) values (c.id, e->>'name', left(e->>'title', 200), (e->>'verified')::boolean)
      on conflict (client_id, gbp_location) do update set title = excluded.title, verified = excluded.verified, updated_at = now();
    n := n + 1;
  end loop;
  perform _m1_gbp_event(c.id, 'locations_synced', n || ' locations');
  return n;
end $$;
create function rpc_gbp_link_location(p_location uuid, p_store uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare l gbp_locations; s stores;
begin
  perform _m1_require('manage_gbp');
  select * into l from gbp_locations where id = p_location;
  if not found or not app_can_access(l.client_id) then raise exception 'location not found' using errcode = 'P0002'; end if;
  select * into s from stores where id = p_store;
  if not found then raise exception 'store not found' using errcode = 'P0002'; end if;
  if s.client_id <> l.client_id then raise exception 'store belongs to another client' using errcode = '23514'; end if;
  if not exists (select 1 from gbp_connections where client_id = l.client_id and status = 'connected') then raise exception 'not connected' using errcode = '23514'; end if;
  begin
    update gbp_locations set store_id = s.id, linked_by = auth.uid(), linked_at = now(), updated_at = now() where id = l.id;
  exception when unique_violation then raise exception 'store is already linked to another location' using errcode = '23514';
  end;
  perform _m1_gbp_event(l.client_id, 'location_linked', l.gbp_location);
end $$;
create function rpc_gbp_unlink_location(p_location uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare l gbp_locations;
begin
  perform _m1_require('manage_gbp');
  select * into l from gbp_locations where id = p_location;
  if not found or not app_can_access(l.client_id) then raise exception 'location not found' using errcode = 'P0002'; end if;
  update gbp_locations set store_id = null, linked_by = null, linked_at = null, updated_at = now() where id = l.id;
  perform _m1_gbp_event(l.client_id, 'location_unlinked', l.gbp_location);
end $$;

grant execute on function rpc_gbp_record_consent(uuid, text, text[], text, text, date), rpc_gbp_begin(uuid, text, int), rpc_gbp_consume_state(text), rpc_gbp_note_failure(uuid, text, text),
  rpc_gbp_mark_connected(uuid, text, text[]), rpc_gbp_disconnect(uuid, boolean), rpc_gbp_upsert_locations(uuid, jsonb), rpc_gbp_link_location(uuid, uuid), rpc_gbp_unlink_location(uuid) to authenticated;

reset role;
commit;
