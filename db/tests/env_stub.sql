-- 検証用：Supabase固有の部分の疑似定義（【検証専用】。DDL本体には含めない）
-- 限界：Supabase の実際の挙動（PostgREST・JWT検証・既定の権限・ロールの作成可否）を保証しない。ここでの合格は「Supabaseで確認した」ことを意味しない。
\set ON_ERROR_STOP on
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
  if not exists (select 1 from pg_roles where rolname='app_owner') then create role app_owner nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls; end if;
end $$;
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table if not exists auth.users (id uuid primary key);
grant usage on schema public to anon, authenticated, service_role;
grant usage on schema auth to anon, authenticated, service_role, app_owner;
grant execute on function auth.uid() to anon, authenticated, service_role, app_owner;
grant references, select on auth.users to app_owner;
-- 最悪ケースの再現：Supabase は、新しい表・関数・シーケンスに、anon・authenticated・service_role への全権限を、既定で付与する（所有者 postgres の場合）。
-- 本DDLの所有者は app_owner だが、同様の既定が app_owner にも効く場合に備え、同じ既定を、app_owner にも設定して検証する。
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
alter default privileges for role app_owner in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges for role app_owner in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges for role app_owner in schema public grant execute on functions to anon, authenticated, service_role;
