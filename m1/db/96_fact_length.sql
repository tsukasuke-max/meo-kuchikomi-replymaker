-- =====================================================================
-- M1：店舗紹介文（store_facts.content）の上限を、300字から750字へ（2026-12-14 利用者の指示）
-- 変更：content の長さの制約のみ（既存の行は、そのまま有効。権限・RLS・RPCは、変更なし）。新規構築でも、冪等に実行できる。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;
alter table store_facts drop constraint store_facts_content_check;
alter table store_facts add constraint store_facts_content_check check (length(btrim(content)) between 1 and 750);
reset role;
commit;
