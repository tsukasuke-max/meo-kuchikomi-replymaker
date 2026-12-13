-- 陰性対照：T-01の修正（判定の行ロック・比較つき更新）を無効にした状態を作り、並行試験が、不具合を検出できる（不合格になる）ことを確認する。m1_test のみ。確認の後、m1_test は再構築する。
create or replace function _m1_lock_judgment(p_review uuid) returns judgment_kind language sql security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce((select judgment from review_judgments where review_id = p_review), 'unclassified'::judgment_kind) $$;
create or replace function _m1_set_judgment(p_review uuid, p_to judgment_kind, p_reason text, p_source text, p_note text, p_expected judgment_kind default null) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; v_from judgment_kind;
begin
  select * into r from reviews where id = p_review;
  select judgment into v_from from review_judgments where review_id = p_review;
  update review_judgments set judgment = p_to, reason_code = p_reason, source = p_source, set_by = auth.uid(), updated_at = now() where review_id = p_review;
  insert into review_judgment_events(review_id, client_id, from_judgment, to_judgment, reason_code, source, actor, note) values (p_review, r.client_id, v_from, p_to, p_reason, p_source, auth.uid(), p_note);
end $$;
