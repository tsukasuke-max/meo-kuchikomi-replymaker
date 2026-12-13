-- =====================================================================
-- M1：店舗のキーワード（MEO対策で、返信に自然に入れたい言葉）を、分類ごとに登録（2026-12-14 利用者の指示）
-- 変更：store_profiles に keywords 列（jsonb：{"地域":[..],"商品・メニュー":[..],"利用シーン":[..],"特徴・強み":[..]}）を追加。
--   分類は、この4つに固定。各分類 10個まで・各30字以内。rpc_set_store_keywords で、全体を置き換える（能力 manage_store_info。品質責任者・統括管理者）。
-- 変更の範囲：列の追加（既定は空）とRPCの追加のみ。既存の表・RPC・権限は、変更なし。返信の生成では、サーバーが、この列を読んで使う。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

alter table store_profiles add column keywords jsonb not null default '{}'::jsonb check (jsonb_typeof(keywords) = 'object');

create function rpc_set_store_keywords(p_store uuid, p_keywords jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; cat text; k text; clean jsonb := '{}'::jsonb; arr text[]; allowed text[] := array['地域','商品・メニュー','利用シーン','特徴・強み'];
begin
  s := _m1_store(p_store); perform _m1_require('manage_store_info');
  if p_keywords is null or jsonb_typeof(p_keywords) <> 'object' then raise exception 'keywords must be an object by category' using errcode = '22023'; end if;
  for cat in select jsonb_object_keys(p_keywords) loop
    if not (cat = any(allowed)) then raise exception 'unknown keyword category: %', cat using errcode = '22023'; end if;
    if jsonb_typeof(p_keywords->cat) <> 'array' then raise exception 'keywords must be an array per category' using errcode = '22023'; end if;
    arr := '{}';
    for k in select jsonb_array_elements_text(p_keywords->cat) loop
      k := btrim(k);
      if k = '' then continue; end if;
      if length(k) > 30 then raise exception 'a keyword is too long (max 30 characters)' using errcode = '22023'; end if;
      if not (k = any(arr)) then arr := arr || k; end if;
    end loop;
    if cardinality(arr) > 10 then raise exception 'too many keywords (max 10 per category)' using errcode = '22023'; end if;
    if cardinality(arr) > 0 then clean := clean || jsonb_build_object(cat, to_jsonb(arr)); end if;
  end loop;
  update store_profiles set keywords = clean, updated_by = auth.uid(), updated_at = now() where store_id = s.id;
  if not found then raise exception 'store profile is missing: register the reply policy first' using errcode = '23514'; end if;
end $$;
grant execute on function rpc_set_store_keywords(uuid, jsonb) to authenticated;

reset role;
commit;
