-- =====================================================================
-- M1：通常利用（ログイン不要）のための、店舗専用URLと担当者コード（追加のみ。工程A・既存のRPC・表は変更しない）
-- 方針：URL＝店舗の識別と範囲の限定のみ。担当者コード＝個人の識別（staff に1対1）。両方が有効なときだけ、サーバーが、その担当者（staff.id）として
--       既存のRPCを呼ぶ。承認・学習の確認／承認・管理は、従来どおりログイン必須（コードは、運用担当者のみ）。
--       DBには、URLの文字列・コードの平文を保存しない（ハッシュ／HMACのみ）。
-- 【検証範囲】ローカルPostgreSQL。Supabase実機での認証方式は、未確定・未検証。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create table store_access_urls (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null,
  store_id uuid not null,
  foreign key (store_id, client_id) references stores(id, client_id),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  label text not null default '' check (length(label) <= 100),
  expires_at timestamptz not null,
  revoked_at timestamptz, revoked_by uuid references staff(id),
  created_by uuid not null references staff(id),
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  check (expires_at > created_at),
  check ((revoked_at is null) = (revoked_by is null))
);
create table staff_codes (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references staff(id),
  code_hmac text not null unique check (code_hmac ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  issued_by uuid not null references staff(id),
  issued_at timestamptz not null default now(),
  revoked_at timestamptz, revoked_by uuid references staff(id),
  check (expires_at > issued_at),
  check ((revoked_at is null) = (revoked_by is null))
);
create unique index ux_staff_code_active on staff_codes (staff_id) where revoked_at is null;   -- 1人につき、有効なコードは1つ
create table access_events (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  url_id uuid references store_access_urls(id),
  staff_id uuid references staff(id),
  event text not null check (event in ('url_ok', 'url_rejected', 'code_ok', 'code_fail', 'scope_rejected', 'session_revoked', 'logout'))
);
create index ix_access_events_at on access_events (at desc);

-- コードを持てるのは、運用担当者のみ（品質責任者・統括管理者は不可。承認・管理は、ログインのみ）
create function _m1_code_operator_only() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r staff_role; a boolean;
begin
  select role, active into r, a from staff where id = new.staff_id;
  if r is distinct from 'operator' or not a then raise exception 'access codes can only be issued to active operators' using errcode = '23514'; end if;
  return new;
end $$;
create trigger trg_code_operator_only before insert on staff_codes for each row execute function _m1_code_operator_only();

-- 履歴は消さない。書き換えは、失効の記録（と、URLの最終使用日時）のみ
create function _m1_access_immutable() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if tg_op = 'DELETE' then raise exception 'access records cannot be deleted' using errcode = '42501'; end if;
  if tg_table_name = 'access_events' then raise exception 'access events are append-only' using errcode = '42501'; end if;
  if tg_table_name = 'store_access_urls' then
    if (new.token_hash, new.client_id, new.store_id, new.expires_at, new.created_by) is distinct from (old.token_hash, old.client_id, old.store_id, old.expires_at, old.created_by) then
      raise exception 'only revocation and last_used_at can change' using errcode = '42501'; end if;
  elsif tg_table_name = 'staff_codes' then
    if (new.code_hmac, new.staff_id, new.expires_at, new.issued_by) is distinct from (old.code_hmac, old.staff_id, old.expires_at, old.issued_by) then
      raise exception 'only revocation can change' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
create trigger trg_url_imm before update or delete on store_access_urls for each row execute function _m1_access_immutable();
create trigger trg_code_imm before update or delete on staff_codes for each row execute function _m1_access_immutable();
create trigger trg_event_imm before update or delete on access_events for each row execute function _m1_access_immutable();

alter table store_access_urls enable row level security;   -- ポリシーなし＝利用者ロールは全拒否（m1_login と同じ。関数経由のみ）
alter table staff_codes enable row level security;
alter table access_events enable row level security;

-- ---------- 管理RPC（統括管理者のみ。理由必須・監査に記録。URLの文字列・コードは、サーバーが生成し、ハッシュだけを渡す） ----------
create function rpc_issue_store_url(p_store uuid, p_token_hash text, p_days int, p_label text, p_reason text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; v uuid;
begin
  perform _admin_check(); perform _set_reason(p_reason);
  if p_days is null or p_days not between 1 and 365 then raise exception 'days must be between 1 and 365' using errcode = '22023'; end if;
  select * into s from stores where id = p_store; if not found then raise exception 'store not found' using errcode = 'P0002'; end if;
  insert into store_access_urls(client_id, store_id, token_hash, label, expires_at, created_by)
  values (s.client_id, s.id, p_token_hash, coalesce(left(btrim(p_label), 100), ''), now() + make_interval(days => p_days), auth.uid()) returning id into v;
  perform audit_write('issue_store_url', 'store_access_urls', v::text, jsonb_build_object('store_id', s.id, 'days', p_days, 'reason', current_setting('app.audit_reason', true)));
  return v;
end $$;
create function rpc_revoke_store_url(p_url uuid, p_reason text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _admin_check(); perform _set_reason(p_reason);
  update store_access_urls set revoked_at = now(), revoked_by = auth.uid() where id = p_url and revoked_at is null;
  if not found then raise exception 'url not found or already revoked' using errcode = 'P0002'; end if;
  perform audit_write('revoke_store_url', 'store_access_urls', p_url::text, jsonb_build_object('reason', current_setting('app.audit_reason', true)));
end $$;
create function rpc_issue_staff_code(p_staff uuid, p_code_hmac text, p_days int, p_reason text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare v uuid;
begin
  perform _admin_check(p_staff); perform _set_reason(p_reason);
  if p_days is null or p_days not between 1 and 365 then raise exception 'days must be between 1 and 365' using errcode = '22023'; end if;
  update staff_codes set revoked_at = now(), revoked_by = auth.uid() where staff_id = p_staff and revoked_at is null;   -- 再発行：旧コードを失効
  insert into staff_codes(staff_id, code_hmac, expires_at, issued_by) values (p_staff, p_code_hmac, now() + make_interval(days => p_days), auth.uid()) returning id into v;
  perform audit_write('issue_staff_code', 'staff_codes', v::text, jsonb_build_object('staff_id', p_staff, 'days', p_days, 'reason', current_setting('app.audit_reason', true)));
  return v;
end $$;
create function rpc_revoke_staff_code(p_staff uuid, p_reason text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _admin_check(p_staff); perform _set_reason(p_reason);
  update staff_codes set revoked_at = now(), revoked_by = auth.uid() where staff_id = p_staff and revoked_at is null;
  if not found then raise exception 'no active code' using errcode = 'P0002'; end if;
  perform audit_write('revoke_staff_code', 'staff_codes', p_staff::text, jsonb_build_object('reason', current_setting('app.audit_reason', true)));
end $$;
create function rpc_list_access() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _admin_check();
  return jsonb_build_object(
    'urls', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'store_id', u.store_id, 'store_name', s.name, 'client_name', c.name, 'label', u.label, 'created_at', u.created_at,
        'expires_at', u.expires_at, 'revoked_at', u.revoked_at, 'last_used_at', u.last_used_at,
        'status', case when u.revoked_at is not null then 'revoked' when u.expires_at <= now() then 'expired' else 'active' end) order by u.created_at desc), '[]'::jsonb)
      from store_access_urls u join stores s on s.id = u.store_id join clients c on c.id = u.client_id),
    'operators', (select coalesce(jsonb_agg(jsonb_build_object('staff_id', st.id, 'display_name', st.display_name, 'active', st.active,
        'clients', (select coalesce(jsonb_agg(c.name order by c.name), '[]'::jsonb) from staff_assignments a join clients c on c.id = a.client_id where a.staff_id = st.id),
        'code_status', case when k.id is null then 'none' when k.expires_at <= now() then 'expired' else 'active' end,
        'code_issued_at', k.issued_at, 'code_expires_at', k.expires_at) order by st.display_name), '[]'::jsonb)
      from staff st left join staff_codes k on k.staff_id = st.id and k.revoked_at is null where st.role = 'operator'));
end $$;
create function rpc_access_events(p_limit int default 100) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform _admin_check();
  return (select coalesce(jsonb_agg(x order by (x->>'id')::bigint desc), '[]'::jsonb) from (
    select jsonb_build_object('id', e.id, 'at', e.at, 'event', e.event, 'store_name', s.name, 'label', u.label, 'staff', st.display_name) as x
    from access_events e left join store_access_urls u on u.id = e.url_id left join stores s on s.id = u.store_id left join staff st on st.id = e.staff_id
    order by e.id desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) t);
end $$;
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('rpc_issue_store_url', 'rpc_revoke_store_url', 'rpc_issue_staff_code', 'rpc_revoke_staff_code', 'rpc_list_access', 'rpc_access_events') loop
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;

-- ---------- サーバー専用（接続ロール m1_app にだけ付与。利用者ロールには付与しない） ----------
create function m1_resolve_url(p_hash text) returns table (url_id uuid, client_id uuid, store_id uuid, store_name text)
language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select u.id, u.client_id, u.store_id, s.name from store_access_urls u join stores s on s.id = u.store_id
  where u.token_hash = p_hash and u.revoked_at is null and u.expires_at > now() and app_gate_status() $$;
create function m1_resolve_code(p_hmac text) returns table (code_id uuid, staff_id uuid, display_name text)
language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select k.id, s.id, s.display_name from staff_codes k join staff s on s.id = k.staff_id
  where k.code_hmac = p_hmac and k.revoked_at is null and k.expires_at > now() and s.active and s.role = 'operator' and app_gate_status() $$;
create function m1_staff_in_client(p_staff uuid, p_client uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from staff_assignments a where a.staff_id = p_staff and a.client_id = p_client) $$;
-- セッションの途中でも、失効・期限切れ・無効化・担当の解除が、すぐ効く（毎回の要求で検査）
create function m1_session_valid(p_url uuid, p_code uuid, p_staff uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select app_gate_status()
    and exists (select 1 from store_access_urls u where u.id = p_url and u.revoked_at is null and u.expires_at > now())
    and exists (select 1 from staff_codes k join staff s on s.id = k.staff_id
                where k.id = p_code and k.staff_id = p_staff and k.revoked_at is null and k.expires_at > now() and s.active and s.role = 'operator')
    and exists (select 1 from store_access_urls u join staff_assignments a on a.client_id = u.client_id where u.id = p_url and a.staff_id = p_staff) $$;
create function m1_record_access(p_url uuid, p_staff uuid, p_event text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into access_events(url_id, staff_id, event) values (p_url, p_staff, p_event);
  if p_event = 'url_ok' and p_url is not null then update store_access_urls set last_used_at = now() where id = p_url; end if;
end $$;

reset role;
commit;
