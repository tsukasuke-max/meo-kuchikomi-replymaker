-- =====================================================================
-- 検証用：Supabase固有の部分の疑似定義（【検証専用。統合版v6には含めない】）
-- 目的：通常のPostgreSQLで、統合版v6を適用・検証するために、Supabaseのロール・auth.uid() などを最小限で再現する。
-- 限界：これは疑似定義であり、Supabaseの実際の挙動（PostgREST、JWTの検証、Supabase が持つ既定の権限・拡張の置き場所など）を保証しない。
--       このファイルでの合格は「Supabaseで動作を確認した」ことを意味しない。
-- 架空データのみ。本番・Supabaseへは接続しない。
-- =====================================================================
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;
create schema if not exists auth;
-- auth.uid()：Supabase（PostgREST）が設定する request.jwt.claim.sub を、擬似的に、セッション変数から取得する
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create or replace function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;
grant usage on schema public to anon, authenticated, service_role;
grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid(), auth.role() to anon, authenticated, service_role;
-- Supabase の既定：public スキーマの新しい表・関数・シーケンスに、anon・authenticated・service_role への全権限が、既定で付与される（これを再現）。
-- 統合版v6の「権限の取り上げ（revoke）と既定の権限の取り上げ」が、この状態に対して効くかを検証するため。
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

-- auth.users：Supabase の認証ユーザーの表。統合版v6 の staff（スタッフ）が、この表の id を参照する。
-- 疑似定義では、id のみの最小の表とする（実際の Supabase では、メール・パスワード等を持つ。ここでは架空の id のみ）。
create table if not exists auth.users (id uuid primary key);
