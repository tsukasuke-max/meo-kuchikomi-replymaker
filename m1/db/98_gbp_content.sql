-- =====================================================================
-- M1：期限つきの口コミ本文の置き場（GBP連携の A0＝削除・期限切れの最小の仕組み）（2026-12-15 利用者の承認。設計：docs/GBP連携_問い合わせなしで進める場合の整理.md）
-- 目的：Googleの規約（APIで得たコンテンツは、一時的に、30暦日以内の保存）に沿うため、Googleから取得した口コミの「本文」だけを、削除できる場所に置く。
-- 追加：UNLOGGED表 gbp_review_content（WAL・PITRに入らない。クラッシュ・復元で空になる）／追記専用の削除の記録 gbp_content_purges
--       関数：_m1_blob_volatile・_m1_is_volatile・_m1_volatile_expires・_m1_volatile_expired／rpc_register_review_volatile／m1_gbp_purge_expired（定期の削除。m1_app のみ）／rpc_gbp_purge_client（連携解除。統括管理者）／rpc_gbp_content_summary
-- 変更：_m1_body（目印の本文のとき、置き場から読む。期限切れ・削除済みなら、案内文を返す。他の関数は、すべて、これを経由するため、変更不要）／rpc_record_analysis（GBPの口コミの要約文は、同じ期限の置き場へ）／rpc_generation_context（期限切れなら、拒否）
-- 変更しないもの：既存の表の構造・追記専用の表（content_blobs は、目印の本文の行が残る）・権限・RLS・監査
-- 保存しないもの：投稿者名・プロフィール画像・投稿者のID（個人情報）
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create unlogged table gbp_review_content (   -- 削除できる・バックアップ（WAL・PITR）に入らない。本文の物理削除は、gbp_purge で行う
  blob_id uuid primary key references content_blobs(id),
  client_id uuid not null,
  store_id uuid not null,
  kind text not null check (kind in ('review_body', 'analysis_summary')),
  body text not null check (length(body) between 1 and 5000),
  fetched_at timestamptz not null default now(),
  expires_at timestamptz not null,
  foreign key (store_id, client_id) references stores(id, client_id),
  check (expires_at <= fetched_at + interval '30 days')   -- 30暦日以内（規約）。DBが強制する
);
create index gbp_review_content_expires on gbp_review_content (expires_at);
alter table gbp_review_content enable row level security;   -- ポリシーなし＝利用者ロールは、直接、読めない（本文は、_m1_body 経由のみ）

create table gbp_content_purges (   -- 追記専用。削除の記録（件数・理由・実行者。本文は、含まない）
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  reason text not null check (reason in ('expired', 'disconnect', 'manual')),
  rows_deleted int not null check (rows_deleted >= 0),
  run_by uuid references staff(id),
  at timestamptz not null default now()
);
create trigger trg_gbp_content_purges_append_only before update or delete on gbp_content_purges for each row execute function _m1_forbid();
create trigger trg_gbp_content_purges_trunc before truncate on gbp_content_purges for each statement execute function _m1_forbid();
alter table gbp_content_purges enable row level security;
create policy p_gbp_purges_sel on gbp_content_purges for select to authenticated using (app_role() = 'admin');
create policy g_gbp_purges on gbp_content_purges as restrictive for all to authenticated, anon using (app_gate_status());
grant select on gbp_content_purges to authenticated;

create function _m1_blob_volatile(p_client uuid, p_store uuid, p_body text, p_kind text, p_expires timestamptz) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare v uuid;
begin
  if p_expires > now() + interval '30 days' then raise exception 'expiry must be within 30 days' using errcode = '22023'; end if;
  insert into content_blobs(client_id, body) values (p_client, '[[gbp-volatile]]') returning id into v;   -- 目印（実本文なし）。content_blobs は追記専用のため、行は、残る
  insert into gbp_review_content(blob_id, client_id, store_id, kind, body, expires_at) values (v, p_client, p_store, p_kind, p_body, p_expires);
  return v;
end $$;
create function _m1_is_volatile(p_blob uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from content_blobs where id = p_blob and body = '[[gbp-volatile]]') $$;
create function _m1_volatile_expires(p_blob uuid) returns timestamptz language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select expires_at from gbp_review_content where blob_id = p_blob $$;
create function _m1_volatile_expired(p_blob uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select _m1_is_volatile(p_blob) and not exists (select 1 from gbp_review_content where blob_id = p_blob and expires_at > now()) $$;

-- 本文を読む関数：目印のときは、期限内の本文のみ。期限切れ・削除済みは、案内文（期限を過ぎた本文は、削除の実行前でも、返さない）
create or replace function _m1_body(p_blob uuid) returns text language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select case when b.body = '[[gbp-volatile]]'
              then coalesce((select v.body from gbp_review_content v where v.blob_id = b.id and v.expires_at > now()), '（期限切れ：Googleの規約により、この口コミの本文は、削除されました）')
              else b.body end
  from content_blobs b where b.id = p_blob $$;

create function rpc_register_review_volatile(p_store uuid, p_star int, p_posted_on date, p_body text, p_ttl_days int default 30) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; v uuid; b uuid;
begin
  s := _m1_store(p_store); perform _m1_require('register_review');
  if p_ttl_days is null or p_ttl_days < 1 or p_ttl_days > 30 then raise exception 'ttl must be 1..30 days' using errcode = '22023'; end if;
  insert into reviews(client_id, store_id, star, posted_on, created_by) values (s.client_id, s.id, p_star, p_posted_on, auth.uid()) returning id into v;
  b := _m1_blob_volatile(s.client_id, s.id, p_body, 'review_body', now() + make_interval(days => p_ttl_days));
  insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (v, s.client_id, s.id, 1, b, auth.uid());
  return v;
end $$;

-- 定期の削除（サーバーの定期処理。m1_app のみ実行できる）
create function m1_gbp_purge_expired() returns int language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare n int;
begin
  with d as (delete from gbp_review_content where expires_at <= now() returning 1) select count(*) into n from d;
  if n > 0 then insert into gbp_content_purges(client_id, reason, rows_deleted) values (null, 'expired', n); end if;
  return n;
end $$;
-- 連携の解除：その顧客の本文を、直ちに削除（統括管理者）
create function rpc_gbp_purge_client(p_client uuid, p_reason text default 'disconnect') returns int language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare n int;
begin
  if app_role() is distinct from 'admin' then raise exception 'permission denied: admin only' using errcode = '42501'; end if;
  if p_reason not in ('disconnect', 'manual') then raise exception 'invalid reason' using errcode = '22023'; end if;
  if not exists (select 1 from clients where id = p_client) then raise exception 'client not found' using errcode = 'P0002'; end if;
  with d as (delete from gbp_review_content where client_id = p_client returning 1) select count(*) into n from d;
  insert into gbp_content_purges(client_id, reason, rows_deleted, run_by) values (p_client, p_reason, n, auth.uid());
  return n;
end $$;
-- 状況（統括管理者・品質責任者）：保存中の件数・期限切れで、未削除の件数・次の期限
create function rpc_gbp_content_summary() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if app_role() not in ('admin', 'quality_lead') then raise exception 'permission denied' using errcode = '42501'; end if;
  return (select jsonb_build_object('rows', count(*), 'expired_pending', count(*) filter (where expires_at <= now()), 'next_expiry', min(expires_at) filter (where expires_at > now()))
          from gbp_review_content c where app_can_access(c.client_id, c.store_id));
end $$;
grant execute on function rpc_register_review_volatile(uuid, int, date, text, int), rpc_gbp_purge_client(uuid, text), rpc_gbp_content_summary() to authenticated;

create or replace function rpc_record_analysis(p_review uuid, p_analyzer text, p_sentiment text, p_topics text[], p_summary text, p_intent text default null, p_policy text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; body text; hits text[]; fc boolean; sb uuid; a uuid; j judgment_kind; have_prof boolean;
begin
  r := _m1_review(p_review); perform _m1_require('analyze_review');
  perform _m1_lock_judgment(r.id);   -- ロックの後に、最新の版と判定を読む
  rev := _m1_latest_revision(r.id); body := _m1_body(rev.body_blob);
  hits := _m1_severe_hits(body); fc := _m1_fact_check_hit(body);     -- 規則の判定は、DBが保管庫の本文から独立に算出する（申告を信用しない）
  sb := case when _m1_is_volatile(rev.body_blob) then _m1_blob_volatile(r.client_id, r.store_id, p_summary, 'analysis_summary', coalesce(_m1_volatile_expires(rev.body_blob), now()))   -- GBPの口コミの派生物（要約文）は、同じ期限で、削除できる場所へ
            else _m1_blob(r.client_id, p_summary) end;
  insert into review_analyses(review_id, revision_id, client_id, store_id, analyzer_version, sentiment, topics, severe_codes, fact_check_needed, intent, policy, summary_blob, created_by)
  values (r.id, rev.id, r.client_id, r.store_id, p_analyzer, p_sentiment, coalesce(p_topics, '{}'), hits, fc, p_intent, p_policy, sb, auth.uid()) returning id into a;
  j := _m1_judgment(r.id);
  select exists (select 1 from store_profiles where store_id = r.store_id) into have_prof;
  if j <> 'quality_review' then
    if cardinality(hits) > 0 then
      perform _m1_set_judgment(r.id, 'quality_review', 'sensitive:' || hits[1], 'rule', '重大案件7区分の規則に該当：' || array_to_string(hits, ','));
      perform _m1_invalidate_open_drafts(r.id, 'hold');
    elsif fc then
      perform _m1_set_judgment(r.id, 'quality_review', 'fact_check_needed', 'rule', '事実確認が必要な語を含む');
      perform _m1_invalidate_open_drafts(r.id, 'hold');
    elsif j = 'unclassified' and not have_prof then
      perform _m1_set_judgment(r.id, 'insufficient_base_info', 'missing_store_profile', 'rule', '店舗の基礎情報（返信方針）が未登録');
    end if;
  end if;
  if _m1_judgment(r.id) = 'unclassified' then perform _m1_auto_classify(r.id); end if;   -- 規則で、重大案件・事実確認に該当せず、店舗の基礎情報もあれば、自動で「通常」にする（2026-12-14 経営判断）
  return jsonb_build_object('analysis_id', a, 'severe_codes', hits, 'fact_check_needed', fc, 'judgment', _m1_judgment(r.id));
end $$;

create or replace function rpc_generation_context(p_review uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; an review_analyses; prof store_profiles;
begin
  r := _m1_review(p_review); perform _m1_require('generate_reply');
  if _m1_judgment(r.id) <> 'normal_reply' then raise exception 'generation is blocked: the review is not classified as normal_reply' using errcode = '42501'; end if;
  rev := _m1_latest_revision(r.id);
  if _m1_volatile_expired(rev.body_blob) then raise exception 'review content expired (Google policy: stored for at most 30 days)' using errcode = '22023'; end if;   -- 期限切れの口コミ本文では、返信案を作らない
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
