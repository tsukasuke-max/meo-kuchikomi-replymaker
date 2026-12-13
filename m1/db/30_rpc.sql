-- M1：利用者向けRPC（rpc_*）。書き込みは、すべてここを経由する。権限は能力（has_cap）で判定し、顧客・店舗は対象から導出する（引数の顧客IDを権限判定に使わない）。
\set ON_ERROR_STOP on
begin;
set local role app_owner;

-- ---------- 能力（D-9：新しい能力の追加。M1の試作の範囲で、利用者の実装指示に基づく。M2・本番の前に、正式な承認が必要） ----------
insert into capabilities(code, description) values
 ('register_review', '口コミの登録・更新'), ('analyze_review', '口コミの分析の実行'), ('hold_review', '口コミを保留（品質責任者確認）へ引き上げる'),
 ('confirm_normal_review', '未分類から「通常」を確定する（品質責任者のみ）'), ('release_hold', '保留を解除する（品質責任者のみ）'),
 ('generate_reply', '返信案の生成'), ('edit_reply', '候補の選択・編集'), ('submit_reply', '品質確認への提出'),
 ('approve_reply', '返信の承認（品質責任者のみ。管理者は承認しない）'), ('reject_reply', '返信の差し戻し'),
 ('record_post', '手動投稿の記録'), ('record_feedback', '評価（★）の記録'),
 ('propose_learning', '学習候補の提案（編集履歴の集計・手動）'), ('review_learning', '学習候補の確認・事例の確認'), ('approve_learning', '学習項目の承認・適用'), ('review_ql_learning', '品質責任者が関わった学習候補の確認（統括管理者のみ。独立した品質責任者がいない場合）'),
 ('view_quality_metrics', '品質測定の閲覧・盲検比較'), ('manage_store_info', '店舗情報・店舗の方針の管理');
insert into role_capabilities(role, capability) values
 ('operator','register_review'),('operator','analyze_review'),('operator','hold_review'),('operator','generate_reply'),('operator','edit_reply'),('operator','submit_reply'),
 ('operator','record_post'),('operator','record_feedback'),('operator','propose_learning'),
 ('quality_lead','register_review'),('quality_lead','analyze_review'),('quality_lead','hold_review'),('quality_lead','generate_reply'),('quality_lead','edit_reply'),('quality_lead','submit_reply'),
 ('quality_lead','record_post'),('quality_lead','record_feedback'),('quality_lead','propose_learning'),
 ('quality_lead','confirm_normal_review'),('quality_lead','release_hold'),('quality_lead','approve_reply'),('quality_lead','reject_reply'),
 ('quality_lead','review_learning'),('quality_lead','approve_learning'),('quality_lead','view_quality_metrics'),('quality_lead','manage_store_info'),
 ('admin','register_review'),('admin','analyze_review'),('admin','hold_review'),('admin','generate_reply'),('admin','edit_reply'),('admin','submit_reply'),
 ('admin','reject_reply'),('admin','approve_learning'),('admin','review_ql_learning'),('admin','view_quality_metrics'),('admin','manage_store_info');

create function _m1_draft(p_draft uuid) returns reply_drafts language plpgsql volatile security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; x record;
begin
  select review_id, client_id, store_id into x from reply_drafts where id = p_draft;   -- ロックなしで読み、先に、アクセスを検査する（T-09）
  if not found or not app_can_access(x.client_id, x.store_id) then raise exception 'draft not found' using errcode = 'P0002'; end if;
  perform 1 from review_judgments where review_id = x.review_id for share;              -- ロック順序：判定（共有）→ 返信案（排他）に統一する（T-02）
  select * into d from reply_drafts where id = p_draft for update;
  return d;
end $$;
create function _m1_item(p_item uuid) returns learning_items language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare i learning_items;
begin
  select * into i from learning_items where id = p_item;
  if not found or not app_can_access(i.client_id, i.store_id) then raise exception 'learning item not found' using errcode = 'P0002'; end if;
  return i;
end $$;
create function _m1_invalidate_open_drafts(p_review uuid, p_reason text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d record;
begin
  for d in select id, client_id, status from reply_drafts where review_id = p_review and status in ('awaiting_approval', 'approved', 'needs_fix') loop
    update reply_drafts set status = 'drafting' where id = d.id;
    insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'invalidated', auth.uid(), jsonb_build_object('reason', p_reason, 'from', d.status));
  end loop;
end $$;
create function _m1_role_src() returns text language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select case app_role() when 'quality_lead' then 'quality_lead' when 'admin' then 'admin' else 'staff' end $$;

-- ===== 店舗情報 =====
create function rpc_upsert_store_profile(p_store uuid, p_tone text, p_signoff text, p_ng_words text[]) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; r record;
begin
  s := _m1_store(p_store); perform _m1_require('manage_store_info');
  insert into store_profiles(store_id, client_id, tone, signoff, ng_words, updated_by) values (s.id, s.client_id, p_tone, p_signoff, coalesce(p_ng_words, '{}'), auth.uid())
  on conflict (store_id) do update set tone = excluded.tone, signoff = excluded.signoff, ng_words = excluded.ng_words, updated_by = auth.uid(), updated_at = now();
  -- 基礎情報が補われた口コミは、未分類（人の確認待ち）に戻る（保留は、品質責任者が解除する）。判定の行をロックし、ロック後の状態で再確認する
  for r in select review_id from review_judgments where store_id = s.id and judgment = 'insufficient_base_info' order by review_id loop
    if _m1_lock_judgment(r.review_id) = 'insufficient_base_info' then
      perform _m1_set_judgment(r.review_id, 'unclassified', 'base_info_added', 'system', '店舗の基礎情報が登録された', 'insufficient_base_info');
    end if;
  end loop;
end $$;
create function rpc_add_store_fact(p_store uuid, p_kind text, p_content text, p_status text default 'confirmed') returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; v uuid;
begin
  s := _m1_store(p_store); perform _m1_require('manage_store_info');
  insert into store_facts(store_id, client_id, kind, content, status, created_by) values (s.id, s.client_id, p_kind, p_content, p_status, auth.uid()) returning id into v;
  return v;
end $$;

-- ===== 口コミ =====
create function rpc_register_review(p_store uuid, p_star int, p_posted_on date, p_body text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; v uuid; b uuid;
begin
  s := _m1_store(p_store); perform _m1_require('register_review');
  insert into reviews(client_id, store_id, star, posted_on, created_by) values (s.client_id, s.id, p_star, p_posted_on, auth.uid()) returning id into v;
  b := _m1_blob(s.client_id, p_body);
  insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (v, s.client_id, s.id, 1, b, auth.uid());
  return v;
end $$;
create function rpc_add_revision(p_review uuid, p_body text) returns uuid language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; n int; b uuid; v uuid;
begin
  r := _m1_review(p_review); perform _m1_require('register_review');
  perform _m1_lock_judgment(r.id);   -- 判定の行を先にロック（保留の解除・確定・引き上げと、版の登録を直列化する）
  select coalesce(max(version_no), 0) + 1 into n from review_revisions where review_id = r.id;
  b := _m1_blob(r.client_id, p_body);
  insert into review_revisions(review_id, client_id, store_id, version_no, body_blob, created_by) values (r.id, r.client_id, r.store_id, n, b, auth.uid()) returning id into v;
  return v;
end $$;

-- ===== 分析・判定 =====
create function rpc_record_analysis(p_review uuid, p_analyzer text, p_sentiment text, p_topics text[], p_summary text, p_intent text default null, p_policy text default null) returns jsonb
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
  return jsonb_build_object('analysis_id', a, 'severe_codes', hits, 'fact_check_needed', fc, 'judgment', _m1_judgment(r.id));
end $$;
create function rpc_hold_review(p_review uuid, p_reason_code text, p_note text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; j judgment_kind;
begin
  r := _m1_review(p_review); perform _m1_require('hold_review');
  if p_reason_code is null or p_reason_code !~ '^[a-z_:]{3,60}$' then raise exception 'reason code is required' using errcode = '22023'; end if;
  j := _m1_lock_judgment(r.id);      -- 権限の検査の後に、判定の行をロックし、ロック後の判定で検査する
  if j = 'quality_review' then raise exception 'already on hold (quality review)' using errcode = '23514'; end if;
  perform _m1_set_judgment(r.id, 'quality_review', p_reason_code, case when app_role() = 'quality_lead' then 'quality_lead' else 'staff' end, left(p_note, 300), j);
  perform _m1_invalidate_open_drafts(r.id, 'hold');
end $$;
create function rpc_confirm_normal(p_review uuid, p_note text, p_revision uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; an review_analyses; body text; j judgment_kind;
begin
  r := _m1_review(p_review); perform _m1_require('confirm_normal_review');
  j := _m1_lock_judgment(r.id);
  if j <> 'unclassified' then raise exception 'only an unclassified review can be confirmed as normal (current: %)', j using errcode = '23514'; end if;
  rev := _m1_latest_revision(r.id); body := _m1_body(rev.body_blob);
  -- 品質責任者が見た版と、「通常」にする版を結びつける（確認の後に口コミが更新された場合は、拒否）
  if p_revision is null or p_revision <> rev.id then raise exception 'the review was updated after you checked it (or no checked revision was given): check the latest revision' using errcode = '40001'; end if;
  select * into an from review_analyses where revision_id = rev.id order by created_at desc limit 1;
  if not found then raise exception 'run the analysis of the latest revision first' using errcode = '23514'; end if;
  -- 規則・分析の結果が「通常」で、重大案件の規則に該当しないときだけ確定できる（確定するのは人。AI・規則は確定できない）
  if cardinality(an.severe_codes) > 0 or an.fact_check_needed or cardinality(_m1_severe_hits(body)) > 0 or _m1_fact_check_hit(body) then
    raise exception 'cannot confirm as normal: the rule judgment found a severe-case category or a fact-check need (raise to quality review instead)' using errcode = '42501';
  end if;
  if not exists (select 1 from store_profiles where store_id = r.store_id) then raise exception 'store profile is missing' using errcode = '23514'; end if;
  perform _m1_set_judgment(r.id, 'normal_reply', 'confirmed_by_quality_lead', 'quality_lead', left(p_note, 300), 'unclassified');
end $$;
create function rpc_release_hold(p_review uuid, p_reason text, p_fact_note text, p_revision uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; fc boolean; j judgment_kind;
begin
  r := _m1_review(p_review); perform _m1_require('release_hold');
  j := _m1_lock_judgment(r.id);
  if j <> 'quality_review' then raise exception 'the review is not on hold (quality review)' using errcode = '23514'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 1 and 280 then raise exception 'a reason is required (do not include personal information)' using errcode = '22023'; end if;
  rev := _m1_latest_revision(r.id);
  if p_revision is null or p_revision <> rev.id then raise exception 'the review was updated after you checked it (or no checked revision was given): check the latest revision' using errcode = '40001'; end if;
  select fact_check_needed into fc from review_analyses where revision_id = rev.id order by created_at desc limit 1;
  if (coalesce(fc, false) or _m1_fact_check_hit(_m1_body(rev.body_blob))) and (p_fact_note is null or length(btrim(p_fact_note)) = 0) then
    raise exception 'a fact-check result is required to release this hold' using errcode = '22023';
  end if;
  perform _m1_set_judgment(r.id, 'normal_reply', 'released', 'quality_lead', left(btrim(p_reason) || coalesce(' / 事実確認：' || btrim(p_fact_note), ''), 300), 'quality_review');
end $$;
create function rpc_recheck_base_info(p_review uuid) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews;
begin
  r := _m1_review(p_review); perform _m1_require('analyze_review');
  if _m1_lock_judgment(r.id) = 'insufficient_base_info' and exists (select 1 from store_profiles where store_id = r.store_id) then
    perform _m1_set_judgment(r.id, 'unclassified', 'base_info_added', 'system', '店舗の基礎情報が登録された', 'insufficient_base_info');
  end if;
end $$;

-- ===== 生成 =====
create function rpc_generation_context(p_review uuid) returns jsonb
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
    'facts', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'content', content)) from store_facts where store_id = r.store_id and status = 'confirmed'), '[]'::jsonb),
    'learning_items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'content', content)) from learning_items where store_id = r.store_id and status = 'active'), '[]'::jsonb),   -- 参照できるのは active のみ
    'cases', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'closing', _m1_body(c.closing_blob), 'tags', c.tags)) from store_cases c where c.store_id = r.store_id and c.status = 'active'), '[]'::jsonb));
end $$;
create function rpc_record_generation(p_review uuid, p_mode text, p_generator text, p_candidates jsonb, p_refs jsonb, p_regen_reason text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; v uuid; c jsonb; i int := 0; x text; n int;
begin
  r := _m1_review(p_review); perform _m1_require('generate_reply');
  rev := _m1_latest_revision(r.id);
  if jsonb_array_length(p_candidates) <> 3 then raise exception 'exactly 3 candidates are required' using errcode = '22023'; end if;
  select count(*) into n from reply_candidate_sets where review_id = r.id and mode = 'with_learning' and revision_id = rev.id;
  if p_mode = 'with_learning' and n >= 5 then raise exception 'regeneration limit reached (5 per review revision)' using errcode = '54000'; end if;
  insert into reply_candidate_sets(review_id, revision_id, client_id, store_id, mode, generator_version, regen_reason, requested_by)
  values (r.id, rev.id, r.client_id, r.store_id, p_mode, p_generator, left(p_regen_reason, 200), auth.uid()) returning id into v;   -- 保留中・未分類は、トリガーが拒否する
  for c in select * from jsonb_array_elements(p_candidates) loop
    i := i + 1;
    insert into reply_candidates(set_id, client_id, idx, style, body_blob) values (v, r.client_id, i, c->>'style', _m1_blob(r.client_id, c->>'body'));
  end loop;
  for x in select jsonb_array_elements_text(coalesce(p_refs->'learning_items', '[]'::jsonb)) loop
    insert into generation_references(set_id, client_id, store_id, learning_item_id) values (v, r.client_id, r.store_id, x::uuid);
  end loop;
  for x in select jsonb_array_elements_text(coalesce(p_refs->'cases', '[]'::jsonb)) loop
    insert into generation_references(set_id, client_id, store_id, store_case_id) values (v, r.client_id, r.store_id, x::uuid);
  end loop;
  for x in select jsonb_array_elements_text(coalesce(p_refs->'facts', '[]'::jsonb)) loop
    insert into generation_references(set_id, client_id, store_id, store_fact_id) values (v, r.client_id, r.store_id, x::uuid);
  end loop;
  if coalesce((p_refs->>'profile')::boolean, false) and exists (select 1 from store_profiles where store_id = r.store_id) then
    insert into generation_references(set_id, client_id, store_id, profile_store_id) values (v, r.client_id, r.store_id, r.store_id);
  end if;
  return v;
end $$;

create function rpc_record_candidate_checks(p_set uuid, p_checks jsonb) returns integer
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s reply_candidate_sets; c jsonb; cid uuid; n int := 0; nrec int;
begin
  select * into s from reply_candidate_sets where id = p_set;
  if not found or not app_can_access(s.client_id, s.store_id) then raise exception 'candidate set not found' using errcode = 'P0002'; end if;
  perform _m1_require('generate_reply');
  select count(*) into nrec from jsonb_array_elements(p_checks) e where (e->>'recommended')::boolean;
  if nrec > 1 then raise exception 'at most one candidate can be recommended' using errcode = '22023'; end if;
  for c in select * from jsonb_array_elements(p_checks) loop
    select id into cid from reply_candidates where set_id = p_set and idx = (c->>'idx')::int;
    if cid is null then raise exception 'candidate not found' using errcode = 'P0002'; end if;
    if (c->>'recommended')::boolean and not (c->>'gate_pass')::boolean then raise exception 'a candidate that failed the fact/safety gate cannot be recommended' using errcode = '22023'; end if;
    insert into candidate_checks(candidate_id, set_id, client_id, store_id, checker_version, gate_pass, total, scores, issues, recommended, max_similarity, created_by)
    values (cid, p_set, s.client_id, s.store_id, c->>'checker_version', (c->>'gate_pass')::boolean, (c->>'total')::numeric, c->'scores', coalesce(c->'issues', '[]'::jsonb), coalesce((c->>'recommended')::boolean, false), nullif(c->>'max_similarity', '')::numeric, auth.uid());
    n := n + 1;
  end loop;
  return n;
end $$;

-- ===== 候補の選択・編集・提出 =====
create function rpc_select_candidate(p_set uuid, p_idx int) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s reply_candidate_sets; c reply_candidates; d reply_drafts; v uuid; n int; body text; blobid uuid;
begin
  select * into s from reply_candidate_sets where id = p_set;
  if not found or not app_can_access(s.client_id, s.store_id) then raise exception 'candidate set not found' using errcode = 'P0002'; end if;
  perform _m1_require('edit_reply');
  perform 1 from review_judgments where review_id = s.review_id for share;   -- ロック順序：判定 → 返信案
  if s.mode <> 'with_learning' then raise exception 'this set is not selectable (baseline sets are for evaluation only)' using errcode = '42501'; end if;
  if _m1_judgment(s.review_id) <> 'normal_reply' then raise exception 'selection is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  select * into c from reply_candidates where set_id = p_set and idx = p_idx;
  if not found then raise exception 'candidate not found' using errcode = 'P0002'; end if;
  select * into d from reply_drafts where review_id = s.review_id and status <> 'posted' for update;
  if not found then
    insert into reply_drafts(review_id, client_id, store_id, revision_id, set_id, created_by) values (s.review_id, s.client_id, s.store_id, s.revision_id, s.id, auth.uid()) returning * into d;
  else
    if d.revision_id <> s.revision_id then update reply_drafts set revision_id = s.revision_id, set_id = s.id where id = d.id; end if;
    if d.status in ('awaiting_approval', 'approved') then update reply_drafts set status = 'drafting' where id = d.id; insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'invalidated', auth.uid(), jsonb_build_object('reason', 'reselected', 'from', d.status)); end if;
    if d.status = 'needs_check' then raise exception 'a posted reply needs a check before reselection' using errcode = '23514'; end if;
  end if;
  select coalesce(max(version_no), 0) + 1 into n from reply_versions where draft_id = d.id;
  body := _m1_body(c.body_blob);
  insert into reply_versions(draft_id, review_id, client_id, store_id, version_no, origin, candidate_id, parent_version_id, body_blob, fingerprint, created_by)
  values (d.id, d.review_id, d.client_id, d.store_id, n, 'candidate', c.id, d.current_version_id, c.body_blob, _m1_sha256(body), auth.uid()) returning id into v;
  update reply_drafts set current_version_id = v, status = 'drafting' where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'selected', auth.uid(), jsonb_build_object('set_id', p_set, 'idx', p_idx));
  return jsonb_build_object('draft_id', d.id, 'version_id', v);
end $$;
create function rpc_save_edit(p_draft uuid, p_body text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; cur reply_versions; n int; v uuid; b uuid;
begin
  d := _m1_draft(p_draft); perform _m1_require('edit_reply');
  -- 保留中でも、既存の返信版の編集は続けられる（提出・承認・投稿は、トリガーが拒否する）
  if d.status in ('posted', 'needs_check') then raise exception 'a posted draft cannot be edited' using errcode = '23514'; end if;
  select * into cur from reply_versions where id = d.current_version_id;
  if _m1_body(cur.body_blob) = p_body then raise exception 'no change' using errcode = '22023'; end if;
  select coalesce(max(version_no), 0) + 1 into n from reply_versions where draft_id = d.id;
  b := _m1_blob(d.client_id, p_body);
  insert into reply_versions(draft_id, review_id, client_id, store_id, version_no, origin, parent_version_id, body_blob, fingerprint, created_by)
  values (d.id, d.review_id, d.client_id, d.store_id, n, 'edit', cur.id, b, _m1_sha256(p_body), auth.uid()) returning id into v;
  update reply_drafts set current_version_id = v, status = 'drafting' where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'edited', auth.uid(), jsonb_build_object('version_no', n));
  if d.status in ('awaiting_approval', 'approved') then
    insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'invalidated', auth.uid(), jsonb_build_object('reason', 'edited', 'from', d.status));
  end if;
  return v;
end $$;
create function rpc_submit_reply(p_draft uuid, p_categories text[], p_severity text, p_reason text, p_removed text[], p_added text[]) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; base reply_versions; ratio numeric; minsev text; ph text; f jsonb; blockers int; res text; cur_body text; base_body text; rev uuid;
begin
  d := _m1_draft(p_draft); perform _m1_require('submit_reply');
  if _m1_judgment(d.review_id) <> 'normal_reply' then raise exception 'submission is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  if d.status not in ('drafting', 'needs_fix') then raise exception 'the draft cannot be submitted in status %', d.status using errcode = '23514'; end if;
  rev := (select id from _m1_latest_revision(d.review_id));
  if d.revision_id <> rev then raise exception 'the review was updated: regenerate the reply' using errcode = '23514'; end if;
  select * into v from reply_versions where id = d.current_version_id;
  if v.origin = 'edit' then
    -- 修正の記録（人が選んだ分類・重さ・理由。重さに既定値はない）
    select * into base from reply_versions where draft_id = d.id and origin = 'candidate' order by version_no desc limit 1;
    if p_categories is null or cardinality(p_categories) = 0 or p_severity is null or p_reason is null or length(btrim(p_reason)) = 0 then
      raise exception 'an edit classification (categories, severity, reason) is required for an edited reply' using errcode = '22023';
    end if;
    base_body := _m1_body(base.body_blob); cur_body := _m1_body(v.body_blob);
    foreach ph in array coalesce(p_removed, '{}') loop
      if position(ph in base_body) = 0 or position(ph in cur_body) > 0 then raise exception 'removed phrase is not in the base text (or it still remains in the final text)' using errcode = '22023'; end if;
    end loop;
    foreach ph in array coalesce(p_added, '{}') loop
      if position(ph in cur_body) = 0 or position(ph in base_body) > 0 then raise exception 'added phrase is not in the final text (or it already existed in the base text)' using errcode = '22023'; end if;
    end loop;
    ratio := _m1_diff_ratio(base_body, cur_body); minsev := _m1_min_severity(ratio);
    insert into edit_classifications(draft_id, version_id, base_version_id, client_id, store_id, review_id, categories, severity, reason, diff_ratio, machine_min_severity, below_machine_min, removed_phrases, added_phrases, created_by)
    values (d.id, v.id, base.id, d.client_id, d.store_id, d.review_id, p_categories, p_severity, p_reason, ratio, minsev, _m1_sev_rank(p_severity) < _m1_sev_rank(minsev), coalesce(p_removed, '{}'), coalesce(p_added, '{}'), auth.uid())
    on conflict (version_id) do nothing;
  end if;
  f := _m1_inspect(v.id);
  select count(*) into blockers from jsonb_array_elements(f) e where e->>'level' = 'blocker';
  res := case when blockers = 0 then 'pass' else 'needs_fix' end;
  insert into inspections(version_id, client_id, checker_version, result, findings) values (v.id, d.client_id, 'm1-rules-0.1', res, f);
  update reply_drafts set status = case when res = 'pass' then 'awaiting_approval'::draft_status else 'needs_fix'::draft_status end where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'submitted', auth.uid(), jsonb_build_object('version_id', v.id, 'result', res));
  if res = 'needs_fix' then insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'needs_fix', auth.uid(), jsonb_build_object('findings', f)); end if;
  return jsonb_build_object('result', res, 'findings', f, 'version_id', v.id, 'classified', v.origin = 'edit');
end $$;
create function rpc_rate_candidate(p_version uuid, p_stars int, p_aspects jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare v reply_versions;
begin
  select * into v from reply_versions where id = p_version;
  if not found or not app_can_access(v.client_id, v.store_id) then raise exception 'version not found' using errcode = 'P0002'; end if;
  perform _m1_require('record_feedback');
  insert into user_ratings(version_id, client_id, target, stars, aspects, rated_by) values (v.id, v.client_id, case when v.origin = 'candidate' then 'ai_candidate' else 'final' end, p_stars, coalesce(p_aspects, '{}'), auth.uid());
end $$;

-- ===== 承認・差し戻し =====
create function rpc_approve_reply(p_draft uuid, p_version uuid, p_fingerprint text, p_stars int, p_aspects jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; body text; closing text; cl uuid;
begin
  d := _m1_draft(p_draft); perform _m1_require('approve_reply');
  select * into v from reply_versions where id = p_version and draft_id = d.id;
  if not found then raise exception 'version not found' using errcode = 'P0002'; end if;
  insert into approvals(draft_id, version_id, client_id, fingerprint, approved_by) values (d.id, v.id, d.client_id, p_fingerprint, auth.uid());   -- 検査はトリガー（自己承認・版と指紋・検査・保留）
  update reply_drafts set status = 'approved' where id = d.id and status = 'awaiting_approval' and current_version_id = v.id;
  if not found then raise exception 'the draft changed while approving (it is not awaiting approval of this version)' using errcode = '40001'; end if;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'approved', auth.uid(), jsonb_build_object('version_id', v.id));
  insert into reply_outcomes(draft_id, version_id, client_id, store_id, review_id, outcome)
  values (d.id, v.id, d.client_id, d.store_id, d.review_id, case when v.origin = 'candidate' then 'adopted_as_is' else 'adopted_edited' end);
  if p_stars is not null then
    insert into user_ratings(version_id, client_id, target, stars, aspects, rated_by) values (v.id, d.client_id, 'final', p_stars, coalesce(p_aspects, '{}'), auth.uid());
    if p_stars >= 4 then   -- 事例の候補（評価者＝承認者は、作成・編集者ではない。承認は品質責任者が別に行う）
      body := _m1_body(v.body_blob);
      closing := (regexp_match(body, '([^。]+。)\s*$'))[1];
      if closing is not null then
        cl := _m1_blob(d.client_id, closing);
        insert into store_cases(client_id, store_id, version_id, closing_blob, tags) values (d.client_id, d.store_id, v.id, cl,
          coalesce((select topics from review_analyses where review_id = d.review_id order by created_at desc limit 1), '{}')) on conflict (version_id) do nothing;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'approved');
end $$;
create function rpc_reject_reply(p_draft uuid, p_reason text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts;
begin
  d := _m1_draft(p_draft); perform _m1_require('reject_reply');
  if p_reason is null or length(btrim(p_reason)) not between 1 and 200 then raise exception 'a reason is required' using errcode = '22023'; end if;
  if d.status not in ('awaiting_approval', 'approved') then raise exception 'the draft cannot be rejected in status %', d.status using errcode = '23514'; end if;
  update reply_drafts set status = 'needs_fix' where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'rejected', auth.uid(), jsonb_build_object('reason', btrim(p_reason), 'from', d.status));
end $$;

-- ===== 手動投稿の記録・別担当者の照合 =====
create function rpc_record_post(p_draft uuid, p_posted_text text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; dg text; ok boolean; pb uuid; a uuid;
begin
  d := _m1_draft(p_draft); perform _m1_require('record_post');
  select * into v from reply_versions where id = d.current_version_id;
  dg := _m1_sha256(btrim(p_posted_text)); ok := dg = _m1_sha256(btrim(_m1_body(v.body_blob)));
  pb := _m1_blob(d.client_id, p_posted_text);
  insert into post_attempts(draft_id, version_id, client_id, store_id, posted_blob, posted_digest, matched, recorded_by) values (d.id, v.id, d.client_id, d.store_id, pb, dg, ok, auth.uid()) returning id into a;
  update reply_drafts set status = case when ok then 'posted'::draft_status else 'needs_check'::draft_status end where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, case when ok then 'posted' else 'needs_check' end, auth.uid(), jsonb_build_object('attempt_id', a));
  return jsonb_build_object('attempt_id', a, 'matched', ok);
end $$;
create function rpc_verify_post(p_attempt uuid, p_observed text, p_note text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a post_attempts; v reply_versions; dg text; res text;
begin
  select * into a from post_attempts where id = p_attempt;
  if not found or not app_can_access(a.client_id, a.store_id) then raise exception 'attempt not found' using errcode = 'P0002'; end if;
  perform _m1_require('verify_post');
  if p_observed is null or length(btrim(p_observed)) = 0 then raise exception 'enter the text you see on the posting page' using errcode = '22023'; end if;
  select * into v from reply_versions where id = a.version_id;
  dg := _m1_sha256(btrim(p_observed));
  res := case when dg = _m1_sha256(btrim(_m1_body(v.body_blob))) then 'confirmed_ok' else 'confirmed_mismatch' end;   -- 照合者の入力を、DBが承認文と照合する（照合者の選択を信用しない）
  insert into post_verifications(attempt_id, client_id, result, observed_digest, verified_by, note) values (a.id, a.client_id, res, dg, auth.uid(), left(p_note, 300));
  return jsonb_build_object('result', res);
end $$;
create function rpc_resolve_post_diff(p_attempt uuid, p_note text, p_corrected_text text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a post_attempts; d reply_drafts; v reply_versions; pb uuid; na uuid;
begin
  select * into a from post_attempts where id = p_attempt;
  if not found or not app_can_access(a.client_id, a.store_id) then raise exception 'attempt not found' using errcode = 'P0002'; end if;
  perform _m1_require('approve_reply');
  d := _m1_draft(a.draft_id);
  if a.matched or d.status <> 'needs_check' then raise exception 'nothing to resolve' using errcode = '23514'; end if;
  if p_note is null or length(btrim(p_note)) = 0 then raise exception 'a note is required' using errcode = '22023'; end if;
  select * into v from reply_versions where id = d.current_version_id;
  -- 是正後の実際の文章が、承認文と一致していることを、新しい投稿の試行として記録する（別担当者の照合は、この試行に対して、改めて必要）
  if _m1_sha256(btrim(coalesce(p_corrected_text, ''))) <> _m1_sha256(btrim(_m1_body(v.body_blob))) then raise exception 'the corrected text does not match the approved text' using errcode = '23514'; end if;
  pb := _m1_blob(d.client_id, p_corrected_text);
  insert into post_attempts(draft_id, version_id, client_id, store_id, posted_blob, posted_digest, matched, recorded_by) values (d.id, v.id, d.client_id, d.store_id, pb, _m1_sha256(btrim(p_corrected_text)), true, auth.uid()) returning id into na;
  update reply_drafts set status = 'posted' where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'post_resolved', auth.uid(), jsonb_build_object('attempt_id', a.id, 'new_attempt_id', na, 'note', left(p_note, 300)));
  return na;
end $$;

-- ===== 学習（店舗固有） =====
create function _m1_advance(p_item uuid, p_to learning_status, p_src text, p_note text) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  perform set_config('m1.src', p_src, true); perform set_config('m1.note', coalesce(p_note, ''), true);
  update learning_items set status = p_to where id = p_item;
  perform set_config('m1.src', '', true); perform set_config('m1.note', '', true);
end $$;
create function rpc_propose_learning_from_edits(p_store uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; r record; v uuid; made int := 0; skipped int := 0; k text;
begin
  s := _m1_store(p_store); perform _m1_require('propose_learning');
  -- 同じ語句が、異なる返信で3回以上削除／追加された場合に、候補にする（重大な事実誤認の修正は、1件で候補。許可リスト方式：避ける語句・使う語句のみ）
  for r in
    select 'avoid_phrase'::text as kind, ph as phrase, array_agg(distinct ec.id) as edits, array_agg(distinct ec.review_id) as reviews, count(distinct ec.draft_id) as n,
           bool_or(ec.severity = 'major' and 'EC-2' = any(ec.categories)) as severe
      from edit_classifications ec, unnest(ec.removed_phrases) ph where ec.store_id = s.id and length(ph) >= 4 group by ph
    union all
    select 'use_phrase', ph, array_agg(distinct ec.id), array_agg(distinct ec.review_id), count(distinct ec.draft_id), false
      from edit_classifications ec, unnest(ec.added_phrases) ph where ec.store_id = s.id and length(ph) >= 4 group by ph
  loop
    if r.n >= 3 or (r.severe and r.kind = 'avoid_phrase') then
      begin
        insert into learning_items(client_id, store_id, kind, content, status, origin, proposed_by, note)
        values (s.client_id, s.id, r.kind, r.phrase, 'recorded', 'edit_pattern', null, format('修正の記録 %s 件に基づく機械の集計（人の確認前）', r.n)) returning id into v;
        insert into learning_item_evidence(item_id, edit_id) select v, unnest(r.edits);
        insert into learning_exposures(item_id, review_id) select v, unnest(r.reviews);
        perform _m1_advance(v, 'pending_analysis', 'rule', '機械の集計');
        perform _m1_advance(v, 'candidate', 'rule', '機械の集計');
        made := made + 1;
      exception when unique_violation or insufficient_privilege then skipped := skipped + 1;   -- 既存の候補／安全を緩める内容は、登録しない
      end;
    end if;
  end loop;
  return jsonb_build_object('created', made, 'skipped', skipped);
end $$;
create function rpc_propose_learning(p_store uuid, p_kind text, p_content text, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; v uuid;
begin
  s := _m1_store(p_store); perform _m1_require('propose_learning');
  insert into learning_items(client_id, store_id, kind, content, status, origin, proposed_by, proposer_role, note) values (s.client_id, s.id, p_kind, btrim(p_content), 'recorded', 'manual', auth.uid(), app_role()::text, left(p_note, 300)) returning id into v;
  perform _m1_advance(v, 'pending_analysis', _m1_role_src(), '手動の提案');
  perform _m1_advance(v, 'candidate', _m1_role_src(), '手動の提案');
  return v;
end $$;
create function rpc_review_learning(p_item uuid, p_decision text, p_note text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare i learning_items;
begin
  i := _m1_item(p_item);
  if not (has_cap('review_learning') or has_cap('review_ql_learning')) then raise exception 'permission denied: capability review_learning is required' using errcode = '42501'; end if;
  if not has_cap('review_learning') and not _m1_item_involves_role(i.id, 'quality_lead') then raise exception 'permission denied: admins may handle only items that a quality lead proposed or edited' using errcode = '42501'; end if;
  if p_decision = 'accept' then
    update learning_items set reviewed_by = auth.uid() where id = i.id;
    perform _m1_advance(i.id, 'reviewed', _m1_role_src(), p_note);
  elsif p_decision = 'reject' then
    perform _m1_advance(i.id, 'rejected', _m1_role_src(), p_note);
  else raise exception 'decision must be accept or reject' using errcode = '22023'; end if;
end $$;
create function rpc_approve_learning(p_item uuid, p_note text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare i learning_items;
begin
  i := _m1_item(p_item); perform _m1_require('approve_learning');
  update learning_items set approved_by = auth.uid() where id = i.id;   -- 状態の遷移（active）は、トリガーが検査する
  perform _m1_advance(i.id, 'active', _m1_role_src(), p_note);
end $$;
create function rpc_retire_learning(p_item uuid, p_note text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare i learning_items;
begin
  i := _m1_item(p_item); perform _m1_require('review_learning');
  perform _m1_advance(i.id, 'retired', _m1_role_src(), p_note);
end $$;
create function rpc_set_case_status(p_case uuid, p_status text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare c store_cases;
begin
  select * into c from store_cases where id = p_case;
  if not found or not app_can_access(c.client_id, c.store_id) then raise exception 'case not found' using errcode = 'P0002'; end if;
  perform _m1_require('review_learning');
  if p_status = 'active' then update store_cases set status = 'active', approved_by = auth.uid() where id = c.id;
  elsif p_status = 'retired' then update store_cases set status = 'retired' where id = c.id;
  else raise exception 'invalid status' using errcode = '22023'; end if;
end $$;

-- ===== 品質測定・盲検比較 =====
create function _m1_rate(p_num bigint, p_den bigint) returns jsonb language sql immutable set search_path = pg_catalog, public, pg_temp as $$
  select jsonb_build_object('n', p_den, 'count', p_num, 'rate', case when p_den > 0 then round(p_num::numeric / p_den, 3) end, 'note', case when p_den = 0 then '算出不能（件数0）' end) $$;
create function rpc_quality_metrics(p_store uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; ap bigint; asis bigint; edited bigint; revs bigint; regen bigint; sev bigint; avg_ratio numeric; conf jsonb := '{}'::jsonb; m text;
        num bigint; den bigint; c record; ok boolean; it record; bl_l bigint; bl_b bigint; bl_t bigint; bl_n bigint; bl_ex bigint; msg text; below bigint;
begin
  s := _m1_store(p_store); perform _m1_require('view_quality_metrics');
  select count(*) into ap from reply_outcomes where store_id = s.id;
  select count(*) filter (where outcome = 'adopted_as_is'), count(*) filter (where outcome = 'adopted_edited') into asis, edited from reply_outcomes where store_id = s.id;
  select count(distinct review_id) into revs from reply_candidate_sets where store_id = s.id and mode = 'with_learning';
  select count(*) into regen from (select review_id from reply_candidate_sets where store_id = s.id and mode = 'with_learning' group by review_id, revision_id having count(*) > 1) q;
  select count(*) into sev from edit_classifications where store_id = s.id and severity = 'major' and 'EC-2' = any(categories);
  select avg(diff_ratio) into avg_ratio from edit_classifications where store_id = s.id;
  select count(*) into below from edit_classifications where store_id = s.id and below_machine_min;
  -- ルール適合率：生成された候補が、現在のactiveな学習項目を満たす割合（学習あり／なしを、同じ基準で比べる）
  foreach m in array array['with_learning', 'baseline'] loop
    num := 0; den := 0;
    for c in select rc.id, _m1_body(rc.body_blob) as body from reply_candidates rc join reply_candidate_sets st on st.id = rc.set_id where st.store_id = s.id and st.mode = m loop
      ok := true;
      for it in select kind, content from learning_items where store_id = s.id and status = 'active' loop
        if it.kind = 'avoid_phrase' and position(it.content in c.body) > 0 then ok := false; end if;
        if it.kind = 'use_phrase' and position(it.content in c.body) = 0 then ok := false; end if;
      end loop;
      den := den + 1; if ok then num := num + 1; end if;
    end loop;
    conf := conf || jsonb_build_object(m, _m1_rate(num, den));
  end loop;
  -- 盲検比較（学習に使った口コミ〔根拠〕を含む比較は、効果の証明から除外する）
  select count(*) filter (where preference is not null) into bl_t from blind_comparisons where store_id = s.id;
  select count(*) filter (where preference is not null and exists (select 1 from learning_exposures e join learning_items li on li.id = e.item_id where e.review_id = b.review_id and li.store_id = s.id)) into bl_ex from blind_comparisons b where b.store_id = s.id;
  select count(*) filter (where preference is not null and not exists (select 1 from learning_exposures e join learning_items li on li.id = e.item_id where e.review_id = b.review_id and li.store_id = s.id)
           and ((preference = 'A' and a_is_learning) or (preference = 'B' and not a_is_learning))),
         count(*) filter (where preference is not null and not exists (select 1 from learning_exposures e join learning_items li on li.id = e.item_id where e.review_id = b.review_id and li.store_id = s.id)
           and ((preference = 'B' and a_is_learning) or (preference = 'A' and not a_is_learning))),
         count(*) filter (where preference is not null and not exists (select 1 from learning_exposures e join learning_items li on li.id = e.item_id where e.review_id = b.review_id and li.store_id = s.id) and preference = 'tie')
    into bl_l, bl_b, bl_n from blind_comparisons b where b.store_id = s.id;
  msg := case when coalesce(bl_l,0) + coalesce(bl_b,0) + coalesce(bl_n,0) < 10
              then '判定不能（証明に使える評価が10件未満）。改善したとは言えません' else '集計のみ（検定は行っていません）。改善の断言はしません' end;
  return jsonb_build_object(
    'store', s.name, 'approved_replies', ap,
    'first_adoption_rate', _m1_rate(asis, ap),           -- 初回採用率（無修正で承認）
    'edit_rate', _m1_rate(edited, ap),                  -- 修正率
    'avg_edit_amount', case when avg_ratio is null then null else round(avg_ratio, 3) end,   -- 修正量（概算の平均）
    'regeneration_rate', _m1_rate(regen, revs),         -- 再生成率
    'severe_error_rate', _m1_rate(sev, ap),             -- 重大な誤りの発生率（事実関係の誤りで大幅な修正）
    'below_machine_min_severity', below,                -- 機械の下限より軽い重さを選んだ件数（過小申告の監視）
    'rule_conformance', conf,                           -- ルール適合率（学習あり／なし）
    'blind', jsonb_build_object('learning_better', coalesce(bl_l,0), 'baseline_better', coalesce(bl_b,0), 'tie', coalesce(bl_n,0), 'excluded_in_sample', coalesce(bl_ex,0), 'rated_total', coalesce(bl_t,0), 'verdict', msg),
    'caution', '学習の効果は未検証です。この画面の数値は、架空データによる仕組みの確認であり、改善を示すものではありません。');
end $$;
create function rpc_create_blind_comparison(p_review uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; rev review_revisions; l uuid; b uuid; v uuid;
begin
  r := _m1_review(p_review); perform _m1_require('view_quality_metrics');
  rev := _m1_latest_revision(r.id);
  select id into l from reply_candidate_sets where review_id = r.id and revision_id = rev.id and mode = 'with_learning' order by created_at desc limit 1;
  select id into b from reply_candidate_sets where review_id = r.id and revision_id = rev.id and mode = 'baseline' order by created_at desc limit 1;
  if l is null or b is null then raise exception 'both a learning set and a baseline set are required' using errcode = '23514'; end if;
  insert into blind_comparisons(review_id, client_id, store_id, learning_set_id, baseline_set_id, a_is_learning, created_by) values (r.id, r.client_id, r.store_id, l, b, random() < 0.5, auth.uid())
  on conflict (review_id, learning_set_id, baseline_set_id) do update set review_id = excluded.review_id returning id into v;
  return v;
end $$;
create function rpc_blind_view(p_cmp uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare b blind_comparisons; la uuid; lb uuid; r reviews;
begin
  select * into b from blind_comparisons where id = p_cmp;
  if not found or not app_can_access(b.client_id, b.store_id) then raise exception 'comparison not found' using errcode = 'P0002'; end if;
  perform _m1_require('view_quality_metrics');
  la := case when b.a_is_learning then b.learning_set_id else b.baseline_set_id end; lb := case when b.a_is_learning then b.baseline_set_id else b.learning_set_id end;
  return jsonb_build_object('id', b.id, 'review_body', (select _m1_body(rr.body_blob) from _m1_latest_revision(b.review_id) rr),
    'A', (select jsonb_agg(_m1_body(body_blob) order by idx) from reply_candidates where set_id = la),
    'B', (select jsonb_agg(_m1_body(body_blob) order by idx) from reply_candidates where set_id = lb),
    'preference', b.preference,
    'revealed', case when b.preference is null then null else jsonb_build_object('A_is_learning', b.a_is_learning) end);   -- 評価の記録前は、新旧を伏せる
end $$;
create function rpc_blind_rate(p_cmp uuid, p_pref text) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare b blind_comparisons; n int;
begin
  select * into b from blind_comparisons where id = p_cmp;
  if not found or not app_can_access(b.client_id, b.store_id) then raise exception 'comparison not found' using errcode = 'P0002'; end if;
  perform _m1_require('view_quality_metrics');
  if p_pref not in ('A', 'B', 'tie') then raise exception 'invalid preference' using errcode = '22023'; end if;
  if b.preference is not null then raise exception 'already rated' using errcode = '23514'; end if;
  -- 盲検：その口コミの返信を作成・選択・編集した本人は、評価できない
  select count(*) into n from reply_versions where review_id = b.review_id and created_by = auth.uid();
  if n > 0 then raise exception 'the rater must not be the author of the reply for this review' using errcode = '42501'; end if;
  update blind_comparisons set preference = p_pref, rated_by = auth.uid(), rated_at = now() where id = b.id;
end $$;
-- blind_comparisons の評価の記録は、この関数でのみ更新できる（直接のUPDATEは、権限がない）

-- ===== 自分が関与した学習項目（画面で、確認・承認の操作を出さないための情報。DBの拒否条件と同じ関数で判定） =====
create function rpc_items_involved_me(p_items uuid[]) returns uuid[] language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(array_agg(i.id), '{}') from learning_items i where i.id = any(p_items) and app_can_access(i.client_id, i.store_id) and _m1_item_involved(i.id, auth.uid()) $$;

-- 品質責任者が関わった項目／確認者の役割（統括管理者の確認・承認の条件。DBの拒否条件と同じ関数で判定。画面で、操作を出し分けるための情報）
create function rpc_items_ql_info(p_items uuid[]) returns jsonb language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(jsonb_object_agg(i.id, jsonb_build_object('involves_ql', _m1_item_involves_role(i.id, 'quality_lead'), 'reviewer_role', (select role from staff where id = i.reviewed_by))), '{}'::jsonb)
  from learning_items i where i.id = any(p_items) and app_can_access(i.client_id, i.store_id) $$;

-- ===== 自分の情報（役割・能力・担当の店舗） =====
create function rpc_my_context() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare s staff;
begin
  perform _m1_actor();
  select * into s from staff where id = auth.uid();
  return jsonb_build_object('id', s.id, 'name', s.display_name, 'role', s.role,
    'caps', (select coalesce(jsonb_agg(capability order by capability), '[]'::jsonb) from role_capabilities where role = s.role),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('id', st.id, 'name', st.name, 'client_id', st.client_id, 'client_name', c.name) order by c.name, st.name), '[]'::jsonb)
                     from stores st join clients c on c.id = st.client_id where app_can_access(st.client_id, st.id)));
end $$;

-- ===== ログイン（ローカル検証用） =====
create function m1_login_lookup(p_login text) returns table (staff_id uuid, salt text, hash text, role text, active boolean, display_name text)
language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select l.staff_id, l.salt, l.hash, s.role::text, s.active, s.display_name from m1_login l join staff s on s.id = l.staff_id where l.login_name = p_login $$;

-- ---------- RLS（読み取り：顧客・店舗の範囲。ゲート閉鎖中は、すべて拒否） ----------
do $$ declare t text; begin
  foreach t in array array['content_blobs','store_profiles','store_facts','reviews','review_revisions','review_judgments','review_judgment_events','review_analyses','learning_items',
    'learning_item_events','store_cases','reply_candidate_sets','reply_candidates','generation_references','reply_drafts','reply_versions','edit_classifications','inspections','approvals',
    'draft_events','reply_outcomes','user_ratings','post_attempts','post_verifications','blind_comparisons','learning_item_evidence','learning_exposures','m1_login','candidate_checks'] loop
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
-- client_id と store_id を持つ表
do $$ declare t text; begin
  foreach t in array array['store_profiles','store_facts','reviews','review_revisions','review_judgments','review_analyses','learning_items','store_cases','reply_candidate_sets','generation_references',
    'reply_drafts','reply_versions','edit_classifications','reply_outcomes','post_attempts','blind_comparisons','candidate_checks'] loop
    execute format('create policy p_%1$s_sel on %1$I for select to authenticated using (app_can_access(client_id, store_id))', t);
    execute format('create policy g_%1$s on %1$I as restrictive for all to authenticated, anon using (app_gate_status())', t);
  end loop;
  -- client_id だけを持つ表
  foreach t in array array['content_blobs','review_judgment_events','reply_candidates','inspections','approvals','draft_events','user_ratings','post_verifications'] loop
    execute format('create policy p_%1$s_sel on %1$I for select to authenticated using (app_can_access(client_id))', t);
    execute format('create policy g_%1$s on %1$I as restrictive for all to authenticated, anon using (app_gate_status())', t);
  end loop;
end $$;
create policy p_levents_sel on learning_item_events for select to authenticated using (exists (select 1 from learning_items i where i.id = item_id and app_can_access(i.client_id, i.store_id)));
create policy g_levents on learning_item_events as restrictive for all to authenticated, anon using (app_gate_status());
create policy p_levidence_sel on learning_item_evidence for select to authenticated using (exists (select 1 from learning_items i where i.id = item_id and app_can_access(i.client_id, i.store_id)));
create policy g_levidence on learning_item_evidence as restrictive for all to authenticated, anon using (app_gate_status());
create policy p_lexposures_sel on learning_exposures for select to authenticated using (exists (select 1 from learning_items i where i.id = item_id and app_can_access(i.client_id, i.store_id)));
create policy g_lexposures on learning_exposures as restrictive for all to authenticated, anon using (app_gate_status());
-- m1_login は、利用者ロールに権限を与えない（ポリシーなし＝全拒否）
alter table severe_rules enable row level security; alter table fact_check_words enable row level security;
create policy p_severe_sel on severe_rules for select to authenticated using (app_role() is not null);
create policy p_factwords_sel on fact_check_words for select to authenticated using (app_role() is not null);

-- ---------- 権限（読み取りだけ。書き込みは、rpc_* のみ） ----------
grant select on content_blobs, store_profiles, store_facts, reviews, review_revisions, review_judgments, review_judgment_events, review_analyses, learning_items, learning_item_events,
  learning_item_evidence, learning_exposures, store_cases, reply_candidate_sets, reply_candidates, generation_references, reply_drafts, reply_versions, edit_classifications, inspections,
  approvals, draft_events, reply_outcomes, user_ratings, post_attempts, post_verifications, blind_comparisons, candidate_checks, severe_rules, fact_check_words to authenticated;
revoke select on blind_comparisons from authenticated;
grant select (id, review_id, client_id, store_id, learning_set_id, baseline_set_id, preference, rated_by, rated_at, created_by, created_at) on blind_comparisons to authenticated;   -- a_is_learning（A/Bの割り当て）は、読めない
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'rpc\_%' loop
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
-- m1_login_lookup は、ログイン用の接続ロール（m1_app）にだけ付与する（setup で付与）。_m1_* は、所有者のみ。

reset role;
commit;
