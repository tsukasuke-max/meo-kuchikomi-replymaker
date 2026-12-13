-- =====================================================================
-- 統合版v6 方針反映（2026-12-11。【未実行・構文未検証】）— 統合版v6の入力（最後に適用する追補）
-- 経営者の確定方針（2026-12-11）の反映のみ。新しい機能・評価項目は追加しない。
--   方針1：候補の選択は、操作者と品質責任者の両方に許可。選択者本人の自己承認は禁止。選び直しの回数に上限なし（履歴はすべて保存）。
--   方針2：匿名化は、口コミ本文のみ匿名化文を作成。それ以外（事実確認・引き継ぎ・管理者連絡・承認理由など）は消去。匿名化文は再特定リスクの検査を必須とする。
--   方針3：本文なしは、Googleビジネスプロフィールの元データを確認したうえで、スタッフが確定する。確認者・確認日時・確認根拠を記録。
--           APIの本文項目が空欄という理由だけでは、本文なしにしない（本文未取得として保存）。
-- =====================================================================

-- ---------- 方針1：候補の選択の権限（操作者・品質責任者のみ。管理者は選択しない） ----------
insert into capabilities(code, description) values ('select_reply_candidate', '返信候補の選択・解除（操作者・品質責任者）');
insert into role_capabilities(role, capability) values ('operator', 'select_reply_candidate'), ('quality_lead', 'select_reply_candidate');
-- check_selection_event（v5.4）の置き換え：権限を select_reply_candidate にする。承認済みの選択の解除は、さらに reject_reply（品質責任者）。
create or replace function check_selection_event() returns trigger language plpgsql security definer set search_path = public as $$
declare prev reply_candidate_selection_events; c reply_candidates; v reply_versions; s reply_candidate_sets; dr reply_drafts;
begin
  select * into dr from reply_drafts where id = new.draft_id;
  select * into s from reply_candidate_sets where id = new.set_id;
  select * into v from reply_versions where id = new.version_id;
  if s.draft_id <> new.draft_id or v.draft_id <> new.draft_id then raise exception 'selection refers to inconsistent records'; end if;
  select * into prev from reply_candidate_selection_events where set_id = new.set_id order by seq desc limit 1;
  if new.seq is distinct from coalesce(prev.seq, 0) + 1 then raise exception 'seq must be the next number'; end if;
  if new.actor_kind = 'human' then
    if app_role() is null or not app_can_access(dr.client_id, dr.store_id) or not has_cap('select_reply_candidate') then raise exception 'not allowed'; end if;
    if new.actor is distinct from auth.uid() then raise exception 'actor must be the caller'; end if;
  end if;
  if new.event = 'selected' then
    select * into c from reply_candidates where id = new.candidate_id;
    if prev.id is not null and prev.event <> 'released' then raise exception 'release the current selection before selecting again'; end if;
    if c.set_id <> new.set_id or v.source_candidate_id is distinct from new.candidate_id or v.kind <> 'generated' or v.body_digest is distinct from c.body_digest then
      raise exception 'the version must be the selected candidate text (digest mismatch)'; end if;
    if current_judgment(new.draft_id) is distinct from 'normal_reply' then raise exception 'selection requires a normal_reply judgment'; end if;
  else
    if prev.id is null or prev.event <> 'selected' or prev.version_id <> new.version_id then raise exception 'only the current selection can be released'; end if;
    if exists (select 1 from post_attempts p where p.version_id = new.version_id) then raise exception 'a posted version cannot be released (correct it as a new version)'; end if;
    if dr.current_status = 'approved' and new.actor_kind = 'human' and not has_cap('reject_reply') then raise exception 'releasing an approved selection requires reject_reply'; end if;
  end if;
  return new;
end $$;
-- 自己承認の禁止：選択者・解除者は reply_participants（v5.4）に含まれ、check_approval が、関与者による承認を拒否する。選び直しの回数の上限は設けない。

-- ---------- 方針2：匿名化は口コミ本文のみ。匿名化文は再特定リスクの検査（anonymization_reviews：二者確認・リスク low）を必須とする ----------
alter table anonymized_texts add column anonymization_review_id uuid not null references anonymization_reviews(id);
create or replace function check_anonymized_text() returns trigger language plpgsql security definer set search_path = public as $$
declare b content_blobs; r anonymization_reviews;
begin
  select * into b from content_blobs where id = new.content_id;
  select * into r from anonymization_reviews where id = new.anonymization_review_id;
  if b.kind <> 'review_body' then raise exception 'anonymized text is allowed only for review_body (other details are erased)'; end if;
  if r.reidentification_risk <> 'low' then raise exception 're-identification risk check must be low'; end if;
  if r.source_client_id <> b.client_id then raise exception 'anonymization review belongs to another client'; end if;
  if new.prepared_by is distinct from r.prepared_by or new.checked_by is distinct from r.reviewed_by then raise exception 'preparer and reviewer must match the anonymization review'; end if;
  return new;
end $$;
create trigger trg_check_anonymized_text before insert on anonymized_texts for each row execute function check_anonymized_text();
-- execute_erasure（v5.5）は、匿名化（anonymize）で、匿名化文のある行のみ置換し、他は消去する（修正済み）。匿名化文を作れるのは review_body のみ（上のトリガー）。

-- ---------- 方針3：本文なしの確定は、スタッフが元データを確認して行う（API の空欄だけでは、本文なしにしない） ----------
alter table review_body_confirmations drop constraint chk_basis_actor;
alter table review_body_confirmations drop constraint review_body_confirmations_basis_check;
alter table review_body_confirmations
  alter column confirmed_by set not null,
  add constraint review_body_confirmations_basis_check check (basis in ('gbp_console_original','gbp_public_page_original'));   -- 確認根拠：ビジネスプロフィールの管理画面で元の口コミを確認／公開ページで元の口コミを確認
-- 本文なしの版は、スタッフが手動で記録した版に限る（APIの取り込みは、本文なしにできない。本文の項目が空のときは not_fetched ＋ api_field_absent）
alter table review_revisions
  add constraint chk_none_by_staff check (body_state <> 'none' or (observed_via in ('manual_import','manual_recheck') and observed_by is not null));
create or replace function check_body_confirmation() returns trigger language plpgsql security definer set search_path = public as $$
declare rev review_revisions;
begin
  select * into rev from review_revisions where id = new.review_revision_id;
  if rev.body_state is distinct from 'none' then raise exception 'confirmation is only for body_state = none'; end if;
  if app_role() is null or not has_cap('edit_reply') or new.confirmed_by is distinct from auth.uid() then raise exception 'body-none confirmation must be made by staff (the caller)'; end if;
  if rev.observed_by is distinct from new.confirmed_by then raise exception 'the confirmer must be the staff who recorded the revision'; end if;
  return new;
end $$;
