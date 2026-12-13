-- =====================================================================
-- M1：投稿内容の差分（承認文→Googleに実際に投稿した文）からの学習（A）と、修正の分類による文量の学習（B）（2026-12-14 経営判断）
-- A：投稿済みの返信について、Googleで直した内容（任意）を記録する（post_diffs）。AI案→提出版の差分（edit_classifications）と同じ形の差分（削除・追加した語句）を、
--    学習候補の集計の根拠に加える。確認者・承認者の分離（T-04）と、根拠3件未満の項目の確認者≠承認者の規則は、投稿後の差分にも同じく適用する。
--    承認文と投稿内容が違っても、投稿の記録（承認との一致）は変えない。差分は、学習の根拠としてのみ記録する。
-- B：修正の分類「文章量の調整（EC-6）」が、同じ方向（短く）に3件以上あれば、「文量：短め」の学習候補を作る（確認・承認の後に、生成に反映）。
-- 変更の範囲：表2つ（post_diffs・learning_item_post_evidence）、RPC1つ（rpc_record_post_diff）の追加。_m1_item_involved・_m1_t_learning_gate・rpc_propose_learning_from_edits の置き換え。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create table post_diffs (   -- 追記専用。承認文と、実際に投稿された文の差分（学習の根拠）
  id uuid primary key default gen_random_uuid(),
  draft_id uuid not null unique,
  attempt_id uuid not null references post_attempts(id),
  version_id uuid not null references reply_versions(id),
  client_id uuid not null,
  store_id uuid not null,
  review_id uuid not null references reviews(id),
  posted_blob uuid not null,
  diff_ratio numeric not null check (diff_ratio between 0 and 1),
  removed_phrases text[] not null default '{}',
  added_phrases text[] not null default '{}',
  created_by uuid not null references staff(id),
  created_at timestamptz not null default now(),
  foreign key (posted_blob, client_id) references content_blobs(id, client_id),
  check (cardinality(removed_phrases) + cardinality(added_phrases) > 0)
);
create table learning_item_post_evidence (   -- 学習項目の根拠（投稿後の差分）。追記専用
  item_id uuid not null references learning_items(id),
  post_diff_id uuid not null references post_diffs(id),
  primary key (item_id, post_diff_id)
);
create function _m1_post_diff_immutable() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin raise exception 'post diffs are append-only' using errcode = '42501'; end $$;
create trigger trg_post_diffs_imm before update or delete on post_diffs for each row execute function _m1_post_diff_immutable();
create trigger trg_lipe_imm before update or delete on learning_item_post_evidence for each row execute function _m1_post_diff_immutable();

alter table post_diffs enable row level security;
alter table learning_item_post_evidence enable row level security;
create policy p_post_diffs_sel on post_diffs for select to authenticated using (app_can_access(client_id, store_id));
create policy g_post_diffs on post_diffs as restrictive for all to authenticated, anon using (app_gate_status());
create policy p_lipe_sel on learning_item_post_evidence for select to authenticated using (exists (select 1 from learning_items i where i.id = item_id and app_can_access(i.client_id, i.store_id)));
create policy g_lipe on learning_item_post_evidence as restrictive for all to authenticated, anon using (app_gate_status());
grant select on post_diffs, learning_item_post_evidence to authenticated;

create or replace function _m1_item_involved(p_item uuid, p_user uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from learning_items i where i.id = p_item and i.proposed_by = p_user)
      or exists (select 1 from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id
                 where e.item_id = p_item and (ec.created_by = p_user
                   or exists (select 1 from reply_versions v where v.draft_id = ec.draft_id and v.created_by = p_user)
                   or exists (select 1 from reply_drafts d where d.id = ec.draft_id and d.created_by = p_user)
                   or exists (select 1 from draft_events de where de.draft_id = ec.draft_id and de.actor = p_user and de.event in ('selected', 'edited', 'submitted'))))
      -- 投稿後の差分（post_diffs）を根拠とする項目：記録した人と、その返信の作成・選択・編集・提出に関わった人も、確認者・承認者になれない（T-04と同じ）
      or exists (select 1 from learning_item_post_evidence pe join post_diffs pd on pd.id = pe.post_diff_id
                 where pe.item_id = p_item and (pd.created_by = p_user
                   or exists (select 1 from reply_versions v where v.draft_id = pd.draft_id and v.created_by = p_user)
                   or exists (select 1 from reply_drafts d where d.id = pd.draft_id and d.created_by = p_user)
                   or exists (select 1 from draft_events de where de.draft_id = pd.draft_id and de.actor = p_user and de.event in ('selected', 'edited', 'submitted')))) $$;

create or replace function _m1_t_learning_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare ok boolean := false;
begin
  if tg_op = 'INSERT' then
    if new.status <> 'recorded' then raise exception 'learning items start in recorded' using errcode = '23514'; end if;
    if not _m1_learning_safe(new.store_id, new.kind, new.content) then raise exception 'this learning item would loosen a safety rule and cannot be registered' using errcode = '42501'; end if;
    return new;
  end if;
  new.updated_at := now();
  if (old.reviewed_by is not null and new.reviewed_by is distinct from old.reviewed_by) or (old.approved_by is not null and new.approved_by is distinct from old.approved_by) then
    raise exception 'reviewer / approver records cannot be overwritten' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    ok := (old.status, new.status) in (('recorded','pending_analysis'), ('pending_analysis','candidate'), ('candidate','reviewed'), ('candidate','rejected'),
                                       ('reviewed','active'), ('reviewed','rejected'), ('active','retired'));
    if not ok then raise exception 'learning status transition % -> % is not allowed (no automatic promotion to active)', old.status, new.status using errcode = '42501'; end if;
    if new.status = 'reviewed' then
      if new.reviewed_by is null then raise exception 'reviewed requires a reviewer' using errcode = '42501'; end if;
      -- 確認者は、提案者でも、根拠となる修正の編集者でもない（機械の提案も、集計を起動した人ではなく、編集した人で判定する）
      if _m1_item_involved(new.id, new.reviewed_by) then
        raise exception 'the reviewer must not be the proposer or an editor of the evidence' using errcode = '42501';
      end if;
      if (select role from staff where id = new.reviewed_by) = 'admin' and not _m1_item_involves_role(new.id, 'quality_lead') then
        raise exception 'admins may review only items that a quality lead proposed or edited (no independent quality lead is available)' using errcode = '42501';
      end if;
    end if;
    if new.status = 'active' then
      if new.reviewed_by is null or new.approved_by is null then raise exception 'active requires review and approval by staff' using errcode = '42501'; end if;
      if new.approved_by is distinct from auth.uid() then raise exception 'approver must be the acting user' using errcode = '42501'; end if;
      if not has_cap('approve_learning') then raise exception 'permission denied: approve_learning' using errcode = '42501'; end if;
      -- 承認者は、提案者でも、根拠となる修正の編集者でもない。品質責任者が提案した項目は、統括管理者が承認する（D-5）。統括管理者は、それ以外の項目を承認しない
      if _m1_item_involved(new.id, new.approved_by) then
        raise exception 'the approver must not be the proposer or an editor of the evidence' using errcode = '42501';
      end if;
      if new.proposer_role = 'quality_lead' then
        if (select role from staff where id = new.approved_by) <> 'admin' then raise exception 'items proposed by a quality lead must be approved by an admin (D-5)' using errcode = '42501'; end if;
      elsif (select role from staff where id = new.approved_by) = 'admin' then
        -- 統括管理者が承認できるのは、品質責任者が関わった項目（独立した品質責任者がいない）か、品質責任者が確認した項目（2名による承認）
        if not (_m1_item_involves_role(new.id, 'quality_lead') or (select role from staff where id = new.reviewed_by) = 'quality_lead') then
          raise exception 'admins may approve only items that a quality lead proposed, edited or reviewed' using errcode = '42501';
        end if;
      end if;
      -- 1件の修正だけを根拠とする項目（重大な事実誤認の経路）は、確認者と承認者が別人でなければ、有効にならない（学習項目の採用精度を優先する）
      if (select count(distinct x.d) from (select ec.draft_id as d from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id where e.item_id = new.id union select pd.draft_id from learning_item_post_evidence pe join post_diffs pd on pd.id = pe.post_diff_id where pe.item_id = new.id) x) < 3 and new.reviewed_by is not distinct from new.approved_by then
        raise exception 'an item based on fewer than 3 edits requires different people for review and approval' using errcode = '42501';
      end if;
      if not _m1_learning_safe(new.store_id, new.kind, new.content) then raise exception 'this learning item would loosen a safety rule' using errcode = '42501'; end if;
    end if;
  elsif (new.content, new.kind, new.store_id) is distinct from (old.content, old.kind, old.store_id) then
    raise exception 'learning item content is immutable (create a new item)' using errcode = '42501';
  end if;
  return new;
end $$;

create function rpc_record_post_diff(p_draft uuid, p_posted_text text, p_removed text[], p_added text[]) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; a post_attempts; approved text; ph text; pb uuid; pid uuid; ratio numeric;
begin
  d := _m1_draft(p_draft); perform _m1_require('record_post');
  if d.status <> 'posted' then raise exception 'the post diff can be recorded only for a posted reply' using errcode = '23514'; end if;
  select * into v from reply_versions where id = d.current_version_id;
  select * into a from post_attempts where draft_id = d.id and version_id = v.id and matched order by at desc limit 1;
  if not found then raise exception 'no post record that matches the approved text' using errcode = '23514'; end if;
  if p_posted_text is null or length(btrim(p_posted_text)) = 0 then raise exception 'enter the text that was actually posted' using errcode = '22023'; end if;
  approved := _m1_body(v.body_blob);
  if btrim(p_posted_text) = btrim(approved) then raise exception 'no change from the approved text' using errcode = '22023'; end if;
  if cardinality(coalesce(p_removed, '{}')) + cardinality(coalesce(p_added, '{}')) = 0 then raise exception 'no removed or added phrase' using errcode = '22023'; end if;
  foreach ph in array coalesce(p_removed, '{}') loop
    if position(ph in approved) = 0 or position(ph in p_posted_text) > 0 then raise exception 'removed phrase is not in the approved text (or it still remains in the posted text)' using errcode = '22023'; end if;
  end loop;
  foreach ph in array coalesce(p_added, '{}') loop
    if position(ph in p_posted_text) = 0 or position(ph in approved) > 0 then raise exception 'added phrase is not in the posted text (or it already existed in the approved text)' using errcode = '22023'; end if;
  end loop;
  pb := _m1_blob(d.client_id, p_posted_text); ratio := _m1_diff_ratio(approved, p_posted_text);
  insert into post_diffs(draft_id, attempt_id, version_id, client_id, store_id, review_id, posted_blob, diff_ratio, removed_phrases, added_phrases, created_by)
  values (d.id, a.id, v.id, d.client_id, d.store_id, d.review_id, pb, ratio, coalesce(p_removed, '{}'), coalesce(p_added, '{}'), auth.uid()) returning id into pid;
  return jsonb_build_object('post_diff_id', pid, 'diff_ratio', ratio);
end $$;
grant execute on function rpc_record_post_diff(uuid, text, text[], text[]) to authenticated;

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
           count(distinct x.draft_id) filter (where x.src = 'e') as n_e, count(distinct x.draft_id) filter (where x.src = 'p') as n_p, bool_or(x.severe) as severe
      from (
        select 'avoid_phrase'::text as kind, ph as phrase, 'e'::text as src, ec.id as ev, null::uuid as pv, ec.review_id, ec.draft_id, (ec.severity = 'major' and 'EC-2' = any(ec.categories)) as severe
          from edit_classifications ec, unnest(ec.removed_phrases) ph where ec.store_id = s.id and length(ph) >= 4
        union all
        select 'use_phrase', ph, 'e', ec.id, null::uuid, ec.review_id, ec.draft_id, false from edit_classifications ec, unnest(ec.added_phrases) ph where ec.store_id = s.id and length(ph) >= 4
        union all
        select 'avoid_phrase', ph, 'p', null::uuid, pd.id, pd.review_id, pd.draft_id, false from post_diffs pd, unnest(pd.removed_phrases) ph where pd.store_id = s.id and length(ph) >= 4
        union all
        select 'use_phrase', ph, 'p', null::uuid, pd.id, pd.review_id, pd.draft_id, false from post_diffs pd, unnest(pd.added_phrases) ph where pd.store_id = s.id and length(ph) >= 4
      ) x group by x.kind, x.phrase
  loop
    if r.n >= 3 or (r.severe and r.kind = 'avoid_phrase') then
      begin
        insert into learning_items(client_id, store_id, kind, content, status, origin, proposed_by, note)
        values (s.client_id, s.id, r.kind, r.phrase, 'recorded', 'edit_pattern', null, format('修正の記録 %s 件（AI案との差分 %s 件・投稿後の差分 %s 件）に基づく機械の集計（人の確認前）', r.n, r.n_e, r.n_p)) returning id into v;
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
