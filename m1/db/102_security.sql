-- =====================================================================
-- M1：ネット公開に向けたセキュリティ（2026-12-16。設計：docs/ネット公開_設計案.md）
-- 追加：m1_sessions（ログイン・担当者コードのセッション。トークンは、ハッシュのみ保存。再起動・複数プロセスで、維持）と、m1_session_*（m1_app のみ）／m1_login_by_staff（現在のパスワードの確認用。m1_app のみ）／m1_set_password（パスワードの変更。サーバー用ロール m1_app のみ。監査ログに記録。パスワード・ハッシュは、記録しない）
-- 変更しないもの：既存の表・権限・RLS。利用者ロール（authenticated・anon）には、権限を付与しない
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create function m1_set_password(p_staff uuid, p_salt text, p_hash text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if p_salt is null or p_salt !~ '^[0-9a-f]{32}$' or p_hash is null or p_hash !~ '^[0-9a-f]{64}$' then raise exception 'invalid credential format' using errcode = '22023'; end if;
  update m1_login set salt = p_salt, hash = p_hash where staff_id = p_staff;
  if not found then raise exception 'no login for this staff' using errcode = 'P0002'; end if;
  perform audit_write('password_changed', 'm1_login', p_staff::text, jsonb_build_object('staff', p_staff));
end $$;

create function m1_login_by_staff(p_staff uuid) returns table (login_name text, salt text, hash text)
language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select l.login_name, l.salt, l.hash from m1_login l join staff s on s.id = l.staff_id where l.staff_id = p_staff and s.active $$;

-- ---------- セッション（DB保存）。利用者ロール（authenticated・anon）には、権限なし。トークンの平文は、保存しない（SHA-256のみ） ----------
create table m1_sessions (
  token_hash text primary key check (token_hash ~ '^[0-9a-f]{64}$'),
  staff_id uuid not null references staff(id),
  kind text not null default 'login' check (kind in ('login', 'code')),
  code_id uuid,
  scope jsonb,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index m1_sessions_staff on m1_sessions(staff_id);
create index m1_sessions_exp on m1_sessions(expires_at);
revoke all on m1_sessions from public;
alter table m1_sessions enable row level security;   -- ポリシーなし＝利用者ロールは、何も読めない（m1_app は、関数経由）

create function m1_session_create(p_hash text, p_staff uuid, p_kind text, p_code uuid, p_scope jsonb, p_seconds int) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if p_seconds is null or p_seconds < 60 or p_seconds > 7 * 86400 then raise exception 'invalid session lifetime' using errcode = '22023'; end if;
  insert into m1_sessions(token_hash, staff_id, kind, code_id, scope, expires_at) values (p_hash, p_staff, p_kind, p_code, p_scope, now() + make_interval(secs => p_seconds));
end $$;
create function m1_session_get(p_hash text) returns table (staff_id uuid, kind text, code_id uuid, scope jsonb, expires_at timestamptz)
language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  update m1_sessions set last_seen_at = now() where token_hash = p_hash and expires_at > now() returning staff_id, kind, code_id, scope, expires_at $$;
create function m1_session_delete(p_hash text) returns void language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  delete from m1_sessions where token_hash = p_hash $$;
create function m1_session_delete_staff(p_staff uuid, p_except text) returns int
language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  with d as (delete from m1_sessions where staff_id = p_staff and token_hash is distinct from p_except returning 1) select count(*)::int from d $$;
create function m1_session_purge() returns int language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  with d as (delete from m1_sessions where expires_at < now() returning 1) select count(*)::int from d $$;

reset role;
commit;
