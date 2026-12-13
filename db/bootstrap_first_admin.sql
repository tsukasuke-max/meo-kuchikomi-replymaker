-- 最初の管理者の登録（DB所有者が、1回だけ実行する初期設定。人物・人数は、コードに固定しない）
-- 前提：Supabase Auth（管理画面またはAuth管理API）で、先にアカウントを作成済みであること（auth.users に存在）。
-- 使い方：psql -v admin_uid=<auth.users の uuid> -v display_name=<表示名> -v person_ref=<内部識別子> -f bootstrap_first_admin.sql
-- 監査記録には、actor=NULL（認証基盤を経由しない操作）、db_user=接続ロールで記録される。
\set ON_ERROR_STOP on
begin;
select set_config('app.audit_reason', 'bootstrap first admin', true);
insert into staff(id, display_name, role, person_ref) values (:'admin_uid'::uuid, :'display_name', 'admin', :'person_ref');
commit;
