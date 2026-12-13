-- =====================================================================
-- M1：差し戻しの理由・分類を、学習に使う（A・B）（2026-12-14 経営判断）
-- A：差し戻すときに、理由に加えて、分類（修正の分類と同じ EC-1〜EC-9）を1つ以上選ぶ（reject_records）。品質責任者が見た問題の傾向が、店舗ごとに集まる。
-- B：差し戻しのあとの修正（再提出の修正の記録）を、直前の差し戻し（理由・分類）と結びつけて扱う（同じ返信で、差し戻された版より新しい版の修正の記録）。
--    ・学習候補の根拠として、差し戻しの理由・分類を表示できる。
--    ・差し戻された返信の修正は、強い根拠として扱い、同じ語句が、2返信（うち1件が差し戻し後の修正）でも、候補にする（通常は3返信）。
-- 変更の範囲：表1つ（reject_records）、RPCの追加（rpc_reject_reply の3引数版）、rpc_propose_learning_from_edits の置き換え。2引数の rpc_reject_reply は、変更しない（分類なしの差し戻しは、記録の対象外）。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create table reject_records (   -- 追記専用。差し戻し（理由・分類）
  id uuid primary key default gen_random_uuid(),
  draft_id uuid not null references reply_drafts(id),
  version_id uuid not null references reply_versions(id),
  client_id uuid not null,
  store_id uuid not null,
  review_id uuid not null references reviews(id),
  categories text[] not null check (cardinality(categories) >= 1 and categories <@ array['EC-1','EC-2','EC-3','EC-4','EC-5','EC-6','EC-7','EC-8','EC-9']),
  reason text not null check (length(btrim(reason)) between 1 and 200),
  rejected_by uuid not null references staff(id),
  created_at timestamptz not null default clock_timestamp()
);
create index ix_reject_records_draft on reject_records (draft_id, created_at);
create trigger trg_reject_records_imm before update or delete on reject_records for each row execute function _m1_post_diff_immutable();
alter table reject_records enable row level security;
create policy p_reject_records_sel on reject_records for select to authenticated using (app_can_access(client_id, store_id));
create policy g_reject_records on reject_records as restrictive for all to authenticated, anon using (app_gate_status());
grant select on reject_records to authenticated;

create function rpc_reject_reply(p_draft uuid, p_reason text, p_categories text[]) returns void
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts;
begin
  d := _m1_draft(p_draft); perform _m1_require('reject_reply');
  if p_reason is null or length(btrim(p_reason)) not between 1 and 200 then raise exception 'a reason is required' using errcode = '22023'; end if;
  if p_categories is null or cardinality(p_categories) = 0 then raise exception 'at least one reject category is required' using errcode = '22023'; end if;
  if d.status not in ('awaiting_approval', 'approved') then raise exception 'the draft cannot be rejected in status %', d.status using errcode = '23514'; end if;
  insert into reject_records(draft_id, version_id, client_id, store_id, review_id, categories, reason, rejected_by)
  values (d.id, d.current_version_id, d.client_id, d.store_id, d.review_id, p_categories, btrim(p_reason), auth.uid());   -- 分類は、表の制約が検査する
  update reply_drafts set status = 'needs_fix' where id = d.id;
  insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'rejected', auth.uid(), jsonb_build_object('reason', btrim(p_reason), 'from', d.status, 'categories', to_jsonb(p_categories)));
end $$;
grant execute on function rpc_reject_reply(uuid, text, text[]) to authenticated;

create or replace function rpc_propose_learning_from_edits(p_store uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; r record; v uuid; made int := 0; skipped int := 0; nshort int; nlong int; ids uuid[];
begin
  s := _m1_store(p_store); perform _m1_require('propose_learning');
  -- (1) 語句：AI案→提出版（edit_classifications）と、承認文→投稿内容（post_diffs）の、両方の差分から集計。
  --     同じ語句が、異なる返信で3回以上、削除／追加された場合に、候補にする（重大な事実誤認の修正は、1件で候補。許可リスト方式：避ける語句・使う語句のみ）
  for r in
    select x.kind, x.phrase,
           array_agg(distinct x.ev) filter (where x.src = 'e') as edits, array_agg(distinct x.pv) filter (where x.src = 'p') as posts,
           array_agg(distinct x.review_id) as reviews, count(distinct x.draft_id) as n,
           count(distinct x.draft_id) filter (where x.src = 'e') as n_e, count(distinct x.draft_id) filter (where x.src = 'p') as n_p, bool_or(x.severe) as severe,
           count(distinct x.draft_id) filter (where x.after_reject) as n_rej
      from (
        select 'avoid_phrase'::text as kind, ph as phrase, 'e'::text as src, ec.id as ev, null::uuid as pv, ec.review_id, ec.draft_id, (ec.severity = 'major' and 'EC-2' = any(ec.categories)) as severe,
               exists (select 1 from reject_records rr join reply_versions rv on rv.id = rr.version_id join reply_versions ev on ev.id = ec.version_id where rr.draft_id = ec.draft_id and ev.version_no > rv.version_no) as after_reject
          from edit_classifications ec, unnest(ec.removed_phrases) ph where ec.store_id = s.id and length(ph) >= 4
        union all
        select 'use_phrase', ph, 'e', ec.id, null::uuid, ec.review_id, ec.draft_id, false, exists (select 1 from reject_records rr join reply_versions rv on rv.id = rr.version_id join reply_versions ev on ev.id = ec.version_id where rr.draft_id = ec.draft_id and ev.version_no > rv.version_no) from edit_classifications ec, unnest(ec.added_phrases) ph where ec.store_id = s.id and length(ph) >= 4
        union all
        select 'avoid_phrase', ph, 'p', null::uuid, pd.id, pd.review_id, pd.draft_id, false, false from post_diffs pd, unnest(pd.removed_phrases) ph where pd.store_id = s.id and length(ph) >= 4
        union all
        select 'use_phrase', ph, 'p', null::uuid, pd.id, pd.review_id, pd.draft_id, false, false from post_diffs pd, unnest(pd.added_phrases) ph where pd.store_id = s.id and length(ph) >= 4
      ) x group by x.kind, x.phrase
  loop
    if r.n >= 3 or (r.n >= 2 and r.n_rej >= 1) or (r.severe and r.kind = 'avoid_phrase') then   -- 品質責任者が差し戻した返信の修正を含む場合は、2返信で候補にする
      begin
        insert into learning_items(client_id, store_id, kind, content, status, origin, proposed_by, note)
        values (s.client_id, s.id, r.kind, r.phrase, 'recorded', 'edit_pattern', null, format('修正の記録 %s 件（AI案との差分 %s 件・投稿後の差分 %s 件・うち差し戻し後の修正 %s 件）に基づく機械の集計（人の確認前）', r.n, r.n_e, r.n_p, r.n_rej)) returning id into v;
        if r.edits is not null then insert into learning_item_evidence(item_id, edit_id) select v, unnest(r.edits); end if;
        if r.posts is not null then insert into learning_item_post_evidence(item_id, post_diff_id) select v, unnest(r.posts); end if;
        insert into learning_exposures(item_id, review_id) select v, unnest(r.reviews);
        perform _m1_advance(v, 'pending_analysis', 'rule', '機械の集計');
        perform _m1_advance(v, 'candidate', 'rule', '機械の集計');
        made := made + 1;
      exception when unique_violation or insufficient_privilege then skipped := skipped + 1;   -- 既存の候補／安全を緩める内容は、登録しない
      end;
    end if;
  end loop;
  -- (2) 文量：修正の分類に「文章量の調整（EC-6）」を含む修正のうち、最終版が、AI案より短い（85％未満）ものが、異なる返信で3件以上あり、長くしたものの2倍以上であれば、「文量：短め」の候補にする
  select count(distinct ec.draft_id) filter (where length(_m1_body(fv.body_blob)) < length(_m1_body(bv.body_blob)) * 0.85),
         count(distinct ec.draft_id) filter (where length(_m1_body(fv.body_blob)) > length(_m1_body(bv.body_blob)) * 1.15),
         array_agg(ec.id) filter (where length(_m1_body(fv.body_blob)) < length(_m1_body(bv.body_blob)) * 0.85)
    into nshort, nlong, ids
    from edit_classifications ec join reply_versions fv on fv.id = ec.version_id join reply_versions bv on bv.id = ec.base_version_id
   where ec.store_id = s.id and 'EC-6' = any(ec.categories);
  if coalesce(nshort, 0) >= 3 and nshort >= 2 * coalesce(nlong, 0) then
    begin
      insert into learning_items(client_id, store_id, kind, content, status, origin, proposed_by, note)
      values (s.client_id, s.id, 'length', '短め', 'recorded', 'edit_pattern', null, format('「文章量の調整」の修正 %s 件が、AI案より短くする方向（長くした修正は %s 件）の機械の集計（人の確認前）', nshort, coalesce(nlong, 0))) returning id into v;
      insert into learning_item_evidence(item_id, edit_id) select v, unnest(ids);
      insert into learning_exposures(item_id, review_id) select v, ec.review_id from edit_classifications ec where ec.id = any(ids);
      perform _m1_advance(v, 'pending_analysis', 'rule', '機械の集計');
      perform _m1_advance(v, 'candidate', 'rule', '機械の集計');
      made := made + 1;
    exception when unique_violation or insufficient_privilege then skipped := skipped + 1;
    end;
  end if;
  return jsonb_build_object('created', made, 'skipped', skipped);
end $$;

reset role;
commit;
