-- =====================================================================
-- 最終設計v5.3 DDL案（2026-12-11。【未実行・構文未検証】。SQLを実行しない前提の設計資料）
-- 適用順：設計案v2 → v3 → v4 → v5 → 最終設計v5.1 → v5.2 → この v5.3
-- 目的：静的検査（移行仕様 20章）で見つけた不足4件の解消案
--   不足1：3案の保存構造がない            → A. 候補テーブル（正式な返信版とは別）＋選択で最初の版を作る
--   不足2：投稿版＝承認版が関数内のみ      → B. 複合外部キー（承認の版・決定・ダイジェスト）で、DB側で保証
--   不足3：修正後の承認状態の失効が未定義  → C. 承認の失効の記録（追記）＋最新版でない承認は無効＋状態を戻す
--   不足4：口コミ本文なしの区別がない      → D. 本文の状態（本文あり／本文なし／本文未取得）の3区分
-- 注意：新しい評価項目・機能の追加ではなく、既存の仕様（ver21の3パターン出力、承認、投稿）を成立させるための構造の修正案。
--       実行前に、品質責任者・管理者の確認と、承認が必要。未定義の関数（RPCの骨格）は、末尾に列挙。
-- =====================================================================

-- ---------- A. 候補（3案）の保存：正式な返信版（reply_versions）とは別のテーブル ----------
-- 原則：候補は、承認・投稿が参照できないテーブルに置く（approvals／post_attempts は reply_versions だけを参照するため、
--       候補は、構造上、承認も投稿もできない）。スタッフが1案を選んだ時点で、reply_versions に最初の版を作る。

create table reply_candidate_sets (    -- 1回の生成で得た候補のまとまり（追記専用）。ver21の「3パターン」＝再現仕様
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  judgment_id uuid not null,                                 -- この生成の根拠となった判定（通常返信）
  based_on_revision_id uuid not null references review_revisions(id),
  ai_call_id uuid not null references ai_calls(id),
  prompt_version text not null, model_name text not null,
  facts_snapshot jsonb not null, input_hash text not null,   -- 生成時の入力の写し（generation_runs と同じ内容）
  candidate_count smallint not null check (candidate_count = 3),    -- ver21：通常返信は3パターン（生成が3案でなければ、保存しない）
  generated_by uuid default auth.uid() references staff(id),        -- 生成を起動した人（自動のときは null）
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (judgment_id, client_id) references generation_judgments(id, client_id)
);
create table reply_candidate_rule_versions (   -- 候補の生成に使った規則の版（選択時に generation_rule_versions へ写す）
  set_id uuid not null references reply_candidate_sets(id),
  rule_set_version_id uuid not null references rule_set_versions(id),
  role text not null default 'generation',
  primary key (set_id, rule_set_version_id, role)
);
create table reply_candidates (        -- 候補（案1〜3）。本文は保管庫（承認・投稿の対象外）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, set_id uuid not null,
  candidate_no smallint not null check (candidate_no between 1 and 3),
  body_content_id uuid not null, body_digest text not null,
  char_count int not null check (char_count between 0 and 500), count_method_version text not null,
  created_at timestamptz not null default now(),
  unique (set_id, candidate_no), unique (id, client_id), unique (id, client_id, body_digest),
  foreign key (set_id, client_id) references reply_candidate_sets(id, client_id),
  foreign key (body_content_id, client_id) references content_blobs(id, client_id)
);
-- 候補の検査：500文字以内（返信版と同じ計測）、3案がそろっていること（コミット時に確認）
create or replace function check_candidate() returns trigger language plpgsql security definer set search_path = public as $$
declare t text; n int; j generation_judgments; d reply_drafts; rev review_revisions;
begin
  if tg_table_name = 'reply_candidates' then
    select body into t from content_blobs where id = new.body_content_id;
    n := reply_codepoint_count(t);
    if n > 500 then raise exception 'candidate exceeds 500 characters (codepoints without whitespace: %)', n; end if;
    if new.char_count > n then raise exception 'char_count exceeds codepoint count'; end if;
    return new;
  end if;
  -- reply_candidate_sets（生成の前提の確認：判定が通常返信、生成の停止中でない、口コミの本文の状態が生成可能）
  select * into j from generation_judgments where id = new.judgment_id;
  if j.draft_id is distinct from new.draft_id or j.judgment is distinct from 'normal_reply' then raise exception 'candidates require a normal_reply judgment of the same draft'; end if;
  if current_judgment(new.draft_id) is distinct from 'normal_reply' then raise exception 'latest judgment is not normal_reply'; end if;
  if not generation_allowed(new.draft_id) then raise exception 'generation is stopped: fact check / escalation / classification pending'; end if;
  select * into d from reply_drafts where id = new.draft_id;
  if new.based_on_revision_id is distinct from d.based_on_revision_id then raise exception 'candidates must be based on the draft revision'; end if;
  select * into rev from review_revisions where id = new.based_on_revision_id;
  if not (select generation_allowed from body_state_conditions(rev.body_state)) then
    raise exception 'review body is not fetched (body_state=%); confirm the review first', rev.body_state; end if;
  if rev.star is null then raise exception 'rating is required'; end if;
  return new;
end $$;
create trigger trg_check_candidate_set before insert on reply_candidate_sets for each row execute function check_candidate();
create trigger trg_check_candidate     before insert on reply_candidates     for each row execute function check_candidate();
create or replace function check_candidate_set_complete() returns trigger language plpgsql as $$
declare k int; sid uuid;
begin
  if tg_table_name = 'reply_candidate_sets' then sid := new.id; else sid := new.set_id; end if;   -- NEWの列がテーブルで異なるため、文を分けて参照する
  select count(*) into k from reply_candidates where set_id = sid;
  if k <> 3 then raise exception 'a candidate set must contain exactly 3 candidates (found %)', k; end if;
  return null;
end $$;
create constraint trigger trg_set_complete_a after insert on reply_candidate_sets deferrable initially deferred
  for each row execute function check_candidate_set_complete();
create constraint trigger trg_set_complete_b after insert on reply_candidates deferrable initially deferred
  for each row execute function check_candidate_set_complete();

-- 選択：スタッフが1案を選ぶ（追記専用）。選ぶと同時に、正式な返信版（reply_versions）の最初の版が作られる（RPC：select_reply_candidate）
alter table reply_versions
  add column source_candidate_id uuid,
  add constraint uq_versions_digest unique (id, client_id, body_digest),                 -- B：投稿記録がダイジェストまで一致させるための参照先
  add constraint fk_version_candidate foreign key (source_candidate_id, client_id) references reply_candidates(id, client_id),
  add constraint chk_generated_has_source check (kind <> 'generated' or source_candidate_id is not null);   -- 生成の版は、必ず選ばれた候補に由来する
create unique index uq_version_per_candidate on reply_versions(source_candidate_id) where source_candidate_id is not null;   -- 1候補は、1回しか版にならない

create table reply_candidate_selections (   -- 選択の記録（追記専用）：選択者・選択日時・選ばれた候補・作られた版
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null, set_id uuid not null,
  candidate_id uuid not null unique, version_id uuid not null unique,
  selected_by uuid not null default auth.uid() references staff(id),
  selected_at timestamptz not null default now(),
  unique (set_id),                                                   -- 1つのまとまりから、選べるのは1案（別案にしたい場合は、手動の版として修正する）
  foreign key (set_id, client_id) references reply_candidate_sets(id, client_id),
  foreign key (candidate_id, client_id) references reply_candidates(id, client_id),
  foreign key (version_id, client_id) references reply_versions(id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
create or replace function check_candidate_selection() returns trigger language plpgsql security definer set search_path = public as $$
declare c reply_candidates; v reply_versions; s reply_candidate_sets; dr reply_drafts;
begin
  select * into c from reply_candidates where id = new.candidate_id;
  select * into s from reply_candidate_sets where id = new.set_id;
  select * into v from reply_versions where id = new.version_id;
  select * into dr from reply_drafts where id = new.draft_id;
  if c.set_id <> new.set_id or s.draft_id <> new.draft_id or v.draft_id <> new.draft_id then raise exception 'selection refers to inconsistent records'; end if;
  if v.source_candidate_id is distinct from new.candidate_id or v.kind <> 'generated' or v.body_digest is distinct from c.body_digest
     then raise exception 'the version must be the selected candidate text (digest mismatch)'; end if;
  if current_judgment(new.draft_id) is distinct from 'normal_reply' then raise exception 'selection requires a normal_reply judgment'; end if;
  if app_role() is null or not app_can_access(dr.client_id, dr.store_id) then raise exception 'not allowed'; end if;
  if new.selected_by is distinct from auth.uid() then raise exception 'selected_by must be the caller'; end if;
  return new;
end $$;
create trigger trg_check_selection before insert on reply_candidate_selections for each row execute function check_candidate_selection();
-- 候補に由来する版は、必ず選択の記録を伴う（選択の記録なしに、候補由来の版が残らない。コミット時に確認）
create or replace function check_version_has_selection() returns trigger language plpgsql as $
begin
  if new.source_candidate_id is not null and not exists (select 1 from reply_candidate_selections s where s.version_id = new.id and s.candidate_id = new.source_candidate_id) then
    raise exception 'a version derived from a candidate requires a selection record';
  end if;
  return null;
end $;
create constraint trigger trg_version_needs_selection after insert on reply_versions deferrable initially deferred
  for each row execute function check_version_has_selection();
-- 選択者は、返信の関与者になる（自己承認の禁止の対象。品質責任者が選択した場合は、別の品質責任者が承認する）
-- reply_participants の置き換え（v5 の本文＋選択者。戻り値の型は同じため、削除せずに置き換える）
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s where s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind in ('manual','posted_actual')
    union select selected_by from reply_candidate_selections where draft_id = p_draft
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting'
    union select e.actor from quality_review_events e join quality_review_cases c on c.id = e.case_id where c.draft_id = p_draft and e.status in ('in_review','resolved')
    union select e.actor from fact_check_events e join fact_check_requests r on r.id = e.request_id where r.draft_id = p_draft and e.status in ('cleared','unverifiable'))
$$;
-- 生成の停止中は、候補の作成も止める（v4 の block_generation は、reply_versions の生成版のみが対象のため、候補の表は check_candidate で確認済み）

-- ---------- B. 投稿版＝承認版：DBの制約（複合外部キー）で保証 ----------
-- approvals は追記専用のため、decision・version_id は後から変わらない。投稿の記録が参照する行は、次の条件をすべて満たす。
alter table approvals
  add constraint uq_approval_match unique (id, version_id, decision, client_id, draft_id);
alter table post_attempts
  add column approval_decision text not null default 'approved' check (approval_decision = 'approved');   -- 参照先の承認が「承認」であること
alter table post_attempts
  add constraint fk_post_approval_match
    foreign key (approval_id, version_id, approval_decision, client_id, draft_id)
    references approvals (id, version_id, decision, client_id, draft_id),               -- 承認の版＝投稿の版、承認の決定＝承認、同じ返信・同じ顧客
  add constraint fk_post_digest_match
    foreign key (version_id, client_id, approved_body_digest)
    references reply_versions (id, client_id, body_digest);                              -- 承認された本文のダイジェスト＝その版の本文のダイジェスト
-- 既存の create_post_attempt の insert は approval_decision を指定しない（既定値 'approved'）ため、書き換えは不要。
-- 上記の制約により、関数を経由しない挿入でも、承認されていない版・別の版の承認・改ざんされたダイジェストの投稿記録は作れない。

-- ---------- C. 修正後の承認の失効：履歴を残し、新しい版には新しい承認が必要 ----------
-- 承認（approvals）は追記専用で、変更しない。無効になったことは、別の追記専用の表に記録する（修正前の承認の履歴は、そのまま残る）。
create table approval_invalidations (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  approval_id uuid not null,
  approved_version_id uuid not null,                          -- 失効した承認の対象だった版
  superseded_by_version_id uuid not null,                     -- 失効の原因となった、新しい版
  reason_code text not null check (reason_code in ('new_version_after_approval')),
  created_at timestamptz not null default now(),
  unique (approval_id),
  foreign key (approval_id) references approvals(id),
  foreign key (approved_version_id, client_id) references reply_versions(id, client_id),
  foreign key (superseded_by_version_id, client_id) references reply_versions(id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id)
);
-- 承認が有効か：承認であり、その版が最新で、失効の記録がない
create or replace function latest_version_id(p_draft uuid) returns uuid language sql stable security definer set search_path = public as $$
  select id from reply_versions where draft_id = p_draft order by version_no desc limit 1
$$;
create or replace function approval_is_valid(p_approval uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from approvals a where a.id = p_approval and a.decision = 'approved'
                   and a.version_id = latest_version_id(a.draft_id)
                   and not exists (select 1 from approval_invalidations i where i.approval_id = a.id))
$$;
-- 新しい版が追加されたら、その返信の、他の版への承認を、すべて失効として記録（AFTER INSERT。システムの処理）
create or replace function on_version_added() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status;
begin
  insert into approval_invalidations(client_id, draft_id, approval_id, approved_version_id, superseded_by_version_id, reason_code)
    select a.client_id, a.draft_id, a.id, a.version_id, new.id, 'new_version_after_approval'
    from approvals a
    where a.draft_id = new.draft_id and a.decision = 'approved' and a.version_id <> new.id
      and not exists (select 1 from approval_invalidations i where i.approval_id = a.id);
  -- 返信の状態が「承認済み」のまま残らないように、再確認待ちへ戻す（遷移の実行者は system。v5.3で登録）
  select current_status into cur from reply_drafts where id = new.draft_id;
  if cur = 'approved' then
    perform set_config('app.actor', 'system', true);
    insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason)
      values (new.client_id, new.draft_id, cur, 'needs_recheck', null, 'a new version was added after approval: re-approval is required');
    perform set_config('app.actor', '', true);
  end if;
  return new;
end $$;
create trigger trg_on_version_added after insert on reply_versions for each row execute function on_version_added();
update draft_transitions set allowed_actors = allowed_actors || '{system}'
  where from_status = 'approved' and to_status = 'needs_recheck' and not ('system' = any(allowed_actors));
-- 投稿の開始時：承認が有効（最新版・失効なし）であること（B の制約に加えて、時間的な条件を確認）
create or replace function check_post_approval_valid() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not approval_is_valid(new.approval_id) then raise exception 'approval is no longer valid (a newer version exists): re-approval is required'; end if;
  if new.version_id is distinct from latest_version_id(new.draft_id) then raise exception 'only the latest approved version can be posted'; end if;
  return new;
end $$;
create trigger trg_check_post_approval_valid before insert on post_attempts for each row execute function check_post_approval_valid();
-- 承認の追加（check_approval）は、「最新版のみ承認できる」を維持（v5）。以前の承認は、新しい版には使えない（approval_id は版ごとに別）。

-- ---------- D. 口コミ本文の状態：本文あり／本文なし／本文未取得 ----------
alter table review_revisions
  add column body_state text not null check (body_state in ('present','none','not_fetched')),     -- 実行時は、空の表への追加を前提（既存行の移行は別途）
  add column not_fetched_reason text check (not_fetched_reason in ('api_field_absent','manual_not_entered','fetch_failed')),
  add constraint chk_body_state check (
    (body_state = 'present'     and body_content_id is not null and body_digest is not null and not_fetched_reason is null)
 or (body_state = 'none'        and body_content_id is null     and body_digest is null     and not_fetched_reason is null)
 or (body_state = 'not_fetched' and body_content_id is null     and body_digest is null     and not_fetched_reason is not null));
-- 本文なし＝「コメントがないこと」を確認した（評価のみの口コミ）。本文未取得＝本文があるかどうか分からない（取得できていない）。混同しない。
-- 状態ごとの扱い（単一の定義元）
create or replace function body_state_conditions(p_state text)
returns table(generation_allowed boolean, length_band_applies boolean, personalization_applies boolean, direction_by_body_applies boolean, review_length_class text)
language sql immutable as $$
  select * from (values
    ('present',     true,  true,  true,  true,  null::text),                 -- 区分は review_length_class(文字数)（short/normal/long）
    ('none',        true,  false, false, false, 'no_body'),                  -- 評価のみ：ver21の規定で生成。比率の帯・個別性・本文による方向性は対象外（観測のみ）
    ('not_fetched', false, false, false, false, 'unknown')                   -- 生成しない。取得または確認（本文なしの確認）が先
  ) v(state, generation_allowed, length_band_applies, personalization_applies, direction_by_body_applies, review_length_class)
  where v.state = p_state
$$;
-- 本文の状態を含む区分（既存の review_length_class は変更しない）
create or replace function review_body_class(p_state text, p_len int) returns text language sql immutable as $$
  select case p_state when 'present' then review_length_class(p_len) when 'none' then 'no_body' when 'not_fetched' then 'unknown' end
$$;
-- 生成の前提：not_fetched の口コミでは、候補の生成（reply_candidate_sets の挿入）が拒否される（check_candidate）
-- 個別性の評価：本文なしは N/A（not_applicable）、本文未取得は評価の対象外（返信が存在しない）

-- ---------- E. 追記専用・RLS・監査 ----------
do $$
declare t text;
begin
  foreach t in array array['reply_candidate_sets','reply_candidate_rule_versions','reply_candidates','reply_candidate_selections','approval_invalidations']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  execute 'create trigger trg_audit after insert on reply_candidate_selections for each row execute function write_audit()';
  execute 'create trigger trg_audit after insert on approval_invalidations for each row execute function write_audit()';
end $$;
create policy p_cand_sets on reply_candidate_sets for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
create policy p_cand_rules on reply_candidate_rule_versions for select to authenticated
  using (exists (select 1 from reply_candidate_sets s join reply_drafts d on d.id = s.draft_id where s.id = set_id and app_can_access(d.client_id, d.store_id)));
create policy p_cands on reply_candidates for select to authenticated
  using (exists (select 1 from reply_candidate_sets s join reply_drafts d on d.id = s.draft_id where s.id = set_id and app_can_access(d.client_id, d.store_id)));
create policy p_cand_sel on reply_candidate_selections for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
create policy p_apprinv on approval_invalidations for select to authenticated
  using (exists (select 1 from reply_drafts d where d.id = draft_id and app_can_access(d.client_id, d.store_id)));
-- 書き込みは、RPCのみ（authenticated にはテーブルの権限がない：v2 の revoke all）。承認・投稿のテーブルは、候補の表を参照しない。

-- ---------- 未定義の関数・RPC（骨格のみ。実行前に別途設計） ----------
-- record_candidate_set(p_draft, p_judgment, p_ai_call, p_candidates text[3], ...)  : 候補3案を、1つのトランザクションで保存（本文は保管庫へ、500文字・3案を確認）
-- select_reply_candidate(p_candidate)    : 選択の記録＋reply_versions の最初の版（kind='generated'、source_candidate_id）＋ generation_runs・generation_rule_versions の写し
--                                         （generation_runs.version_id は一意のため、選ばれた版にだけ作る。post_attempt_rule_versions の既存の取得経路を維持）
-- 保管庫の消去・匿名化（collect_blob_ids）：reply_candidates.body_content_id を対象に追加（未定義のまま。要設計）
-- 保存期間（retention）：候補・選択・失効の記録の保存期間を、方針に追加（要確認）
