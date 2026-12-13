-- =====================================================================
-- M1：「通常」の自動確定（2026-12-14 経営判断。案A）
-- 変更：分類確認（品質責任者による「通常」の確定）を、必須の手順から外す。規則の判定で、重大案件・事実確認に該当せず、店舗の基礎情報（返信方針）があるときだけ、
--       システム（規則）が「通常」を自動で確定する。該当するとき・基礎情報がないときは、従来どおり保留（品質責任者の確認）。
-- 変わらないこと：重大案件・事実確認は、通常の返信に進めない（保留）。承認は、投稿の前に、品質責任者が必ず行う（作成者本人は承認できない）。
-- 変更の範囲：_m1_auto_classify の追加。rpc_record_analysis・rpc_upsert_store_profile の置き換え（自動確定の呼び出しを追加）。rpc_confirm_normal は、すでに「通常」なら何もしない（手動の経路を残す）。表・権限は、変更なし。
-- 【検証範囲】ローカルPostgreSQL・架空データ。規則は語の一致で、言い換えは保留されない（既知の限界）。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create function _m1_auto_classify(p_review uuid) returns boolean language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; an review_analyses; body text;
begin
  select * into r from reviews where id = p_review;
  if not found then return false; end if;
  if _m1_judgment(r.id) <> 'unclassified' then return false; end if;
  rev := _m1_latest_revision(r.id); body := _m1_body(rev.body_blob);
  select * into an from review_analyses where revision_id = rev.id order by created_at desc limit 1;
  if not found then return false; end if;                                                   -- 最新の版の分析が、まだない
  if cardinality(an.severe_codes) > 0 or an.fact_check_needed or cardinality(_m1_severe_hits(body)) > 0 or _m1_fact_check_hit(body) then return false; end if;   -- 重大案件・事実確認：自動で通常にしない（DBが本文から独立に再算出）
  if not exists (select 1 from store_profiles where store_id = r.store_id) then return false; end if;   -- 基礎情報がない：自動で通常にしない
  perform _m1_set_judgment(r.id, 'normal_reply', 'auto_clear_by_rules', 'rule', '規則では、重大案件・事実確認に該当しないため、自動で「通常」（返信の承認は、品質責任者）', 'unclassified');
  return true;
end $$;

create or replace function rpc_record_analysis(p_review uuid, p_analyzer text, p_sentiment text, p_topics text[], p_summary text, p_intent text default null, p_policy text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; body text; hits text[]; fc boolean; sb uuid; a uuid; j judgment_kind; have_prof boolean;
begin
  r := _m1_review(p_review); perform _m1_require('analyze_review');
  perform _m1_lock_judgment(r.id);   -- ロックの後に、最新の版と判定を読む
  rev := _m1_latest_revision(r.id); body := _m1_body(rev.body_blob);
  hits := _m1_severe_hits(body); fc := _m1_fact_check_hit(body);     -- 規則の判定は、DBが保管庫の本文から独立に算出する（申告を信用しない）
  sb := _m1_blob(r.client_id, p_summary);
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

create or replace function rpc_upsert_store_profile(p_store uuid, p_tone text, p_signoff text, p_ng_words text[]) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; r record;
begin
  s := _m1_store(p_store); perform _m1_require('manage_store_info');
  insert into store_profiles(store_id, client_id, tone, signoff, ng_words, updated_by) values (s.id, s.client_id, p_tone, p_signoff, coalesce(p_ng_words, '{}'), auth.uid())
  on conflict (store_id) do update set tone = excluded.tone, signoff = excluded.signoff, ng_words = excluded.ng_words, updated_by = auth.uid(), updated_at = now();
  -- 基礎情報が補われた口コミは、未分類（人の確認待ち）に戻る（保留は、品質責任者が解除する）。判定の行をロックし、ロック後の状態で再確認する
  for r in select review_id from review_judgments where store_id = s.id and judgment = 'insufficient_base_info' order by review_id loop
    if _m1_lock_judgment(r.review_id) = 'insufficient_base_info' then
      perform _m1_set_judgment(r.review_id, 'unclassified', 'base_info_added', 'system', '店舗の基礎情報が登録された', 'insufficient_base_info');
      perform _m1_auto_classify(r.review_id);   -- 分析済みで、規則に該当しなければ、自動で「通常」
    end if;
  end loop;
end $$;

create or replace function rpc_confirm_normal(p_review uuid, p_note text, p_revision uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; an review_analyses; body text; j judgment_kind;
begin
  r := _m1_review(p_review); perform _m1_require('confirm_normal_review');
  j := _m1_lock_judgment(r.id);
  rev := _m1_latest_revision(r.id); body := _m1_body(rev.body_blob);
  -- 品質責任者が見た版と、「通常」にする版を結びつける（確認の後に口コミが更新された場合は、常に拒否）
  if p_revision is null or p_revision <> rev.id then raise exception 'the review was updated after you checked it (or no checked revision was given): check the latest revision' using errcode = '40001'; end if;
  if j = 'normal_reply' then return; end if;   -- すでに「通常」（規則による自動確定を含む）：何もしない（手動の確定の経路は、残す）
  if j <> 'unclassified' then raise exception 'only an unclassified review can be confirmed as normal (current: %)', j using errcode = '23514'; end if;
  select * into an from review_analyses where revision_id = rev.id order by created_at desc limit 1;
  if not found then raise exception 'run the analysis of the latest revision first' using errcode = '23514'; end if;
  -- 規則・分析の結果が「通常」で、重大案件の規則に該当しないときだけ確定できる（確定するのは人。AI・規則は確定できない）
  if cardinality(an.severe_codes) > 0 or an.fact_check_needed or cardinality(_m1_severe_hits(body)) > 0 or _m1_fact_check_hit(body) then
    raise exception 'cannot confirm as normal: the rule judgment found a severe-case category or a fact-check need (raise to quality review instead)' using errcode = '42501';
  end if;
  if not exists (select 1 from store_profiles where store_id = r.store_id) then raise exception 'store profile is missing' using errcode = '23514'; end if;
  perform _m1_set_judgment(r.id, 'normal_reply', 'confirmed_by_quality_lead', 'quality_lead', left(p_note, 300), 'unclassified');
end $$;

reset role;
commit;
