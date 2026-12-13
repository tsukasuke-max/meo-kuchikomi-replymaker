-- =====================================================================
-- M1：店舗情報（カテゴリ・店舗紹介文）の修正・削除（2026-12-14 利用者の指示：店舗情報は、あとから変わる）
-- 方式：履歴を残す。修正＝新しい行を追加し、元の行を「置き換えた」と記録する（supersedes）。削除＝使用禁止（forbidden）の行を追加して、元の行を置き換える。
--   元の行は、書き換えない・消さない（過去の返信が、どの店舗情報を参照したかの記録を、保つため）。
-- 変更：store_facts に supersedes 列（と、1つの行に後継は1つまでの一意制約）／RPC：rpc_update_store_fact・rpc_remove_store_fact（能力 manage_store_info。店舗の範囲はDBが強制）
--       rpc_generation_context を、置き換え済みの行を除く形に差し替え（それ以外は、元のまま）。
-- 変更しないもの：権限・RLS・監査・追記専用の表。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

alter table store_facts add column supersedes uuid references store_facts(id);
create unique index store_facts_one_successor on store_facts(supersedes) where supersedes is not null;

create function rpc_update_store_fact(p_fact uuid, p_kind text, p_content text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare f store_facts; s stores; v uuid;
begin
  select * into f from store_facts where id = p_fact;
  if not found then raise exception 'store fact not found' using errcode = 'P0002'; end if;
  s := _m1_store(f.store_id); perform _m1_require('manage_store_info');
  if f.supersedes is not null and f.status = 'forbidden' then raise exception 'store fact was removed' using errcode = '23514'; end if;
  if exists (select 1 from store_facts where supersedes = f.id) then raise exception 'store fact was already changed: reload and retry' using errcode = '40001'; end if;
  begin
    insert into store_facts(store_id, client_id, kind, content, status, created_by, supersedes)
    values (f.store_id, f.client_id, p_kind, p_content, case when f.status = 'forbidden' then 'confirmed' else f.status end, auth.uid(), f.id) returning id into v;
  exception when unique_violation then raise exception 'store fact was already changed: reload and retry' using errcode = '40001';
  end;
  return v;
end $$;

create function rpc_remove_store_fact(p_fact uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare f store_facts; s stores; v uuid;
begin
  select * into f from store_facts where id = p_fact;
  if not found then raise exception 'store fact not found' using errcode = 'P0002'; end if;
  s := _m1_store(f.store_id); perform _m1_require('manage_store_info');
  if f.supersedes is not null and f.status = 'forbidden' then raise exception 'store fact was removed' using errcode = '23514'; end if;
  if exists (select 1 from store_facts where supersedes = f.id) then raise exception 'store fact was already changed: reload and retry' using errcode = '40001'; end if;
  begin
    insert into store_facts(store_id, client_id, kind, content, status, created_by, supersedes)
    values (f.store_id, f.client_id, f.kind, f.content, 'forbidden', auth.uid(), f.id) returning id into v;
  exception when unique_violation then raise exception 'store fact was already changed: reload and retry' using errcode = '40001';
  end;
  return v;
end $$;
grant execute on function rpc_update_store_fact(uuid, text, text) to authenticated;
grant execute on function rpc_remove_store_fact(uuid) to authenticated;

-- 生成の入力：置き換え済みの店舗情報は、使わない
create or replace function rpc_generation_context(p_review uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; an review_analyses; prof store_profiles;
begin
  r := _m1_review(p_review); perform _m1_require('generate_reply');
  if _m1_judgment(r.id) <> 'normal_reply' then raise exception 'generation is blocked: the review is not classified as normal_reply' using errcode = '42501'; end if;
  rev := _m1_latest_revision(r.id);
  select * into an from review_analyses where revision_id = rev.id order by created_at desc limit 1;
  select * into prof from store_profiles where store_id = r.store_id;
  return jsonb_build_object(
    'review', jsonb_build_object('id', r.id, 'star', r.star, 'revision_id', rev.id, 'body', _m1_body(rev.body_blob)),
    'analysis', case when an.id is null then null else jsonb_build_object('sentiment', an.sentiment, 'topics', an.topics) end,
    'store', (select jsonb_build_object('id', s.id, 'name', s.name) from stores s where s.id = r.store_id),
    'profile', case when prof.store_id is null then null else jsonb_build_object('tone', prof.tone, 'signoff', prof.signoff, 'ng_words', prof.ng_words) end,
    'facts', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'content', f.content)) from store_facts f where f.store_id = r.store_id and f.status = 'confirmed'
                        and not exists (select 1 from store_facts n where n.supersedes = f.id)), '[]'::jsonb),
    'learning_items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'content', content)) from learning_items where store_id = r.store_id and status = 'active'), '[]'::jsonb),   -- 参照できるのは active のみ
    'cases', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'closing', _m1_body(c.closing_blob), 'tags', c.tags)) from store_cases c where c.store_id = r.store_id and c.status = 'active'), '[]'::jsonb));
end $$;

reset role;
commit;
