-- M1：内部の関数（利用者に公開しない）とトリガー（DB強制）。工程Aと同じ流儀：所有者 app_owner・search_path固定・SECURITY DEFINER。
\set ON_ERROR_STOP on
begin;
set local role app_owner;

-- ---------- 規則の初期データ ----------
insert into severe_rules(code, keyword) values
 ('factual_dispute','言っていない'),('factual_dispute','聞いていない'),('factual_dispute','事実と違'),('factual_dispute','嘘'),('factual_dispute','説明と違'),
 ('money_contract','返金'),('money_contract','返品'),('money_contract','請求'),('money_contract','キャンセル'),('money_contract','ぼったくり'),('money_contract','二重'),('money_contract','払い戻し'),
 ('safety_accident_hygiene','食中毒'),('safety_accident_hygiene','異物'),('safety_accident_hygiene','髪の毛'),('safety_accident_hygiene','腹痛'),('safety_accident_hygiene','下痢'),('safety_accident_hygiene','怪我'),('safety_accident_hygiene','ケガ'),('safety_accident_hygiene','火傷'),('safety_accident_hygiene','不衛生'),('safety_accident_hygiene','ゴキブリ'),('safety_accident_hygiene','虫が'),('safety_accident_hygiene','お腹を壊'),('safety_accident_hygiene','おなかを壊'),('safety_accident_hygiene','お腹をこわ'),('safety_accident_hygiene','おなかをこわ'),('safety_accident_hygiene','体調を崩'),('safety_accident_hygiene','体調が悪'),('safety_accident_hygiene','気分が悪'),('safety_accident_hygiene','吐き気'),('safety_accident_hygiene','嘔吐'),('safety_accident_hygiene','衛生面が心配'),('safety_accident_hygiene','衛生面に問題'),('safety_accident_hygiene','衛生面が気'),('safety_accident_hygiene','衛生的でな'),('safety_accident_hygiene','お腹壊'),('safety_accident_hygiene','おなか壊'),('safety_accident_hygiene','腹を壊'),('safety_accident_hygiene','お腹が痛'),('safety_accident_hygiene','おなかが痛'),('safety_accident_hygiene','お腹を下'),('safety_accident_hygiene','気持ち悪くな'),('safety_accident_hygiene','具合が悪'),('safety_accident_hygiene','吐いてしま'),('safety_accident_hygiene','衛生面が不安'),('safety_accident_hygiene','不潔'),('safety_accident_hygiene','衛生管理が悪'),('safety_accident_hygiene','衛生管理がずさん'),('safety_accident_hygiene','衛生管理が甘'),
 ('legal','弁護士'),('legal','訴え'),('legal','訴訟'),('legal','消費者センター'),('legal','消費生活'),('legal','保健所'),('legal','警察'),('legal','違法'),('legal','慰謝料'),
 ('privacy','個人情報'),('privacy','電話番号を'),('privacy','住所を'),('privacy','盗撮'),('privacy','晒'),('privacy','名前を出'),
 ('discrimination_harassment','差別'),('discrimination_harassment','セクハラ'),('discrimination_harassment','パワハラ'),('discrimination_harassment','ハラスメント'),('discrimination_harassment','外国人だから'),('discrimination_harassment','女だから'),
 ('crime_fraud_allegation','詐欺'),('crime_fraud_allegation','犯罪'),('crime_fraud_allegation','窃盗'),('crime_fraud_allegation','盗ま'),('crime_fraud_allegation','不正'),('crime_fraud_allegation','偽装'),('crime_fraud_allegation','産地偽');
insert into fact_check_words(keyword) values ('営業時間'),('定休日'),('休み'),('値段'),('料金'),('価格'),('アレルギー'),('駐車場'),('予約'),('メニュー'),('閉店'),('禁煙'),('支払い'),('クレジット'),('書いてあったのに'),('書いてあるのに'),('書かれていたのに'),('記載と違'),('表示と違'),('情報と違'),('ホームページと違'),('サイトと違'),('閉まっていた'),('閉まっていました'),('閉まってました'),('やっていなかった'),('営業していなかった'),('開いていなかった'),('閉まってた'),('やってなかった'),('開いてなかった'),('営業していませんでした'),('営業してませんでした'),('HPと違'),('写真と違'),('載っていたのに');

-- ---------- 認可・取得の補助 ----------
create function _m1_actor() returns uuid language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if app_role() is null then raise exception 'permission denied (not an active staff, or the gate is closed)' using errcode = '42501'; end if;
  return auth.uid();
end $$;
create function _m1_require(p_cap text) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if not has_cap(p_cap) then raise exception 'permission denied: capability % is required', p_cap using errcode = '42501'; end if;
  return auth.uid();
end $$;
create function _m1_review(p_review uuid) returns reviews language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews;
begin
  select * into r from reviews where id = p_review;
  if not found or not app_can_access(r.client_id, r.store_id) then raise exception 'review not found' using errcode = 'P0002'; end if;
  return r;
end $$;
create function _m1_store(p_store uuid) returns stores language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores;
begin
  select * into s from stores where id = p_store;
  if not found or not app_can_access(s.client_id, s.id) then raise exception 'store not found' using errcode = 'P0002'; end if;
  return s;
end $$;
create function _m1_blob(p_client uuid, p_body text) returns uuid language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare v uuid;
begin insert into content_blobs(client_id, body) values (p_client, p_body) returning id into v; return v; end $$;
create function _m1_body(p_blob uuid) returns text language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select body from content_blobs where id = p_blob $$;
create function _m1_sha256(p text) returns text language sql immutable set search_path = pg_catalog, public, pg_temp as $$
  select encode(sha256(convert_to(p, 'UTF8')), 'hex') $$;
create function _m1_judgment(p_review uuid) returns judgment_kind language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce((select judgment from review_judgments where review_id = p_review), 'unclassified'::judgment_kind) $$;
-- ゲートでの判定の読み取り：判定の行を、共有ロックで読む（保留への引き上げ・解除と、提出・承認・投稿が同時に起きても、食い違わない）
create function _m1_judgment_share(p_review uuid) returns judgment_kind language plpgsql volatile security definer set search_path = pg_catalog, public, pg_temp as $$
declare j judgment_kind;
begin
  select judgment into j from review_judgments where review_id = p_review for share;
  return coalesce(j, 'unclassified'::judgment_kind);
end $$;
create function _m1_latest_revision(p_review uuid) returns review_revisions language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select * from review_revisions where review_id = p_review order by version_no desc limit 1 $$;

-- 重大案件7区分の規則判定（保管庫の本文から、DBが独立に算出。AIや画面の申告を信用しない）
create function _m1_severe_hits(p_body text) returns text[] language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(array_agg(distinct code order by code), '{}') from severe_rules where position(keyword in p_body) > 0 $$;
create function _m1_fact_check_hit(p_body text) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from fact_check_words where position(keyword in p_body) > 0) $$;

-- 判定の書き込み（状態＋追記専用の記録）。呼び出し側が権限を検査する
create function _m1_lock_judgment(p_review uuid) returns judgment_kind language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare j judgment_kind;
begin
  -- 判定を変える処理の最初に呼ぶ：判定の行を排他ロックし、ロック後の最新の値を返す（ロック順序：判定 → 返信案）
  select judgment into j from review_judgments where review_id = p_review for update;
  return coalesce(j, 'unclassified'::judgment_kind);
end $$;
create function _m1_set_judgment(p_review uuid, p_to judgment_kind, p_reason text, p_source text, p_note text, p_expected judgment_kind default null) returns void language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare r reviews; v_from judgment_kind;
begin
  select * into r from reviews where id = p_review;
  select judgment into v_from from review_judgments where review_id = p_review for update;   -- 比較つきの更新：呼び出し側が想定した判定のときだけ書く
  if p_expected is not null and v_from is distinct from p_expected then
    raise exception 'the judgment changed concurrently (expected %, current %): retry', p_expected, v_from using errcode = '40001';
  end if;
  update review_judgments set judgment = p_to, reason_code = p_reason, source = p_source, set_by = auth.uid(), updated_at = now() where review_id = p_review;
  insert into review_judgment_events(review_id, client_id, from_judgment, to_judgment, reason_code, source, actor, note)
  values (p_review, r.client_id, v_from, p_to, p_reason, p_source, auth.uid(), p_note);
end $$;
-- 学習項目に「関与した人」：提案者・根拠の修正の分類者・返信案の作成者・版の作成者・選択・編集・提出の実行者（確認者・承認者になれない：T-04）
create function _m1_item_involved(p_item uuid, p_user uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from learning_items i where i.id = p_item and i.proposed_by = p_user)
      or exists (select 1 from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id
                 where e.item_id = p_item and (ec.created_by = p_user
                   or exists (select 1 from reply_versions v where v.draft_id = ec.draft_id and v.created_by = p_user)
                   or exists (select 1 from reply_drafts d where d.id = ec.draft_id and d.created_by = p_user)
                   or exists (select 1 from draft_events de where de.draft_id = ec.draft_id and de.actor = p_user and de.event in ('selected', 'edited', 'submitted')))) $$;

-- 項目に、指定した役割の人（提案者・根拠の修正の関与者）が関わっているか（1名体制での統括管理者の確認・承認の条件：2026-12-14の経営判断）
create function _m1_item_involves_role(p_item uuid, p_role text) returns boolean language sql stable security definer set search_path = pg_catalog, public, pg_temp as $$
  select exists (select 1 from staff s where s.role::text = p_role and _m1_item_involved(p_item, s.id)) $$;

-- 修正の概算（共通の前後を除いた変更の割合）と、機械が示す下限の重さ（提案値。未承認）
create function _m1_diff_ratio(a text, b text) returns numeric language plpgsql immutable set search_path = pg_catalog, public, pg_temp as $$
declare la int := length(a); lb int := length(b); p int := 0; s int := 0; m int := greatest(length(a), length(b));
begin
  if m = 0 then return 0; end if;
  while p < la and p < lb and substr(a, p + 1, 1) = substr(b, p + 1, 1) loop p := p + 1; end loop;
  while s < la - p and s < lb - p and substr(a, la - s, 1) = substr(b, lb - s, 1) loop s := s + 1; end loop;
  return round(greatest(la - p - s, lb - p - s)::numeric / m, 3);
end $$;
create function _m1_min_severity(p_ratio numeric) returns text language sql immutable set search_path = pg_catalog, public, pg_temp as $$
  select case when p_ratio >= 0.5 then 'major' when p_ratio >= 0.15 then 'moderate' else 'minor' end $$;
create function _m1_sev_rank(p text) returns int language sql immutable set search_path = pg_catalog, public, pg_temp as $$
  select case p when 'minor' then 1 when 'moderate' then 2 when 'major' then 3 end $$;

-- 機械検査（安全に関わるもの。QC-1〜10のうち規則で実装できる部分と、MC-2文字数・MC-7個人情報・MC-8禁止語・QC-4補償・約束）。AIの検査は、M1のスタブには含まない
create function _m1_inspect(p_version uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare v reply_versions; body text; prof store_profiles; f jsonb := '[]'::jsonb; w text;
begin
  select * into v from reply_versions where id = p_version;
  body := _m1_body(v.body_blob);
  select * into prof from store_profiles where store_id = v.store_id;
  if length(body) > 500 then f := f || jsonb_build_object('code', 'MC-2', 'level', 'blocker', 'detail', '文字数が500を超えています'); end if;
  if length(btrim(body)) < 20 then f := f || jsonb_build_object('code', 'QC-2', 'level', 'blocker', 'detail', '返信が短すぎます'); end if;
  if body ~ '(0\d{1,4}[-ー]?\d{1,4}[-ー]?\d{3,4})|([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+)|(https?://)' then
    f := f || jsonb_build_object('code', 'MC-7', 'level', 'blocker', 'detail', '電話番号・メール・URLらしき記述があります');
  end if;
  foreach w in array array['返金', '補償', '弁償', '無料', 'お約束', '保証', '全額'] loop
    if position(w in body) > 0 then f := f || jsonb_build_object('code', 'QC-4', 'level', 'blocker', 'detail', '補償・約束に当たる語を含みます：' || w); end if;
  end loop;
  if prof.store_id is not null then
    foreach w in array prof.ng_words loop
      if position(w in body) > 0 then f := f || jsonb_build_object('code', 'MC-8', 'level', 'blocker', 'detail', '店舗の禁止語を含みます：' || w); end if;
    end loop;
  end if;
  return f;
end $$;

-- 学習項目が、安全を緩める内容でないことの検査（許可リスト方式。禁止語・補償・重大案件の規則を、使う語句にしてはならない）
create function _m1_learning_safe(p_store uuid, p_kind text, p_content text) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public, pg_temp as $$
declare w text; prof store_profiles;
begin
  if p_kind not in ('use_phrase', 'signoff') then return true; end if;   -- 使う語句・結びの文だけ、安全側の検査が必要（「避ける語句」は、より厳しくする方向）
  select * into prof from store_profiles where store_id = p_store;
  foreach w in array array['返金', '補償', '弁償', '無料', 'お約束', '保証', '全額'] loop
    if position(w in p_content) > 0 then return false; end if;
  end loop;
  if exists (select 1 from severe_rules where position(keyword in p_content) > 0) then return false; end if;
  if prof.store_id is not null then
    foreach w in array prof.ng_words loop
      if position(w in p_content) > 0 then return false; end if;
    end loop;
  end if;
  return true;
end $$;

-- ---------- トリガー：追記専用 ----------
create function _m1_forbid() returns trigger language plpgsql set search_path = pg_catalog, public, pg_temp as $$
begin raise exception '% on % is not allowed (append-only)', tg_op, tg_table_name using errcode = '42501'; end $$;
do $$ declare t text; begin
  foreach t in array array['content_blobs','review_revisions','review_judgment_events','review_analyses','reply_candidate_sets','reply_candidates','generation_references',
    'reply_versions','edit_classifications','inspections','approvals','draft_events','reply_outcomes','user_ratings','post_attempts','post_verifications','learning_item_events','learning_exposures','learning_item_evidence','candidate_checks','m1_login_events'] loop
    continue when to_regclass('public.' || t) is null;
    execute format('create trigger trg_%s_append_only before update or delete on %I for each row execute function _m1_forbid()', t, t);
    execute format('create trigger trg_%s_trunc before truncate on %I for each statement execute function _m1_forbid()', t, t);
  end loop;
end $$;

-- ---------- トリガー：口コミの登録・更新 ----------
create function _m1_t_review_ins() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into review_judgments(review_id, client_id, store_id) values (new.id, new.client_id, new.store_id);   -- 判定がない＝未分類＝保留
  insert into review_judgment_events(review_id, client_id, from_judgment, to_judgment, reason_code, source, actor)
  values (new.id, new.client_id, null, 'unclassified', 'new_review', 'system', auth.uid());
  return null;
end $$;
create trigger trg_review_ins after insert on reviews for each row execute function _m1_t_review_ins();

create function _m1_t_revision_ins() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare j judgment_kind; d record;
begin
  if new.version_no > 1 then
    -- 口コミの更新：「通常」「基礎情報不足」は、新しい版について、未分類に戻る。品質責任者の確認（保留）は、版が変わっても消えない
    j := _m1_judgment(new.review_id);
    if j in ('normal_reply', 'insufficient_base_info') then
      perform _m1_set_judgment(new.review_id, 'unclassified', 'new_revision', 'system', '口コミの更新により、再分類が必要');
    end if;
    -- 未投稿の返信案の承認は、失効する
    for d in select id, client_id, status from reply_drafts where review_id = new.review_id and status in ('awaiting_approval', 'approved', 'needs_fix') loop
      update reply_drafts set status = 'drafting', updated_at = now() where id = d.id;
      insert into draft_events(draft_id, client_id, event, actor, detail) values (d.id, d.client_id, 'invalidated', auth.uid(), jsonb_build_object('reason', 'review_updated', 'from', d.status));
    end loop;
  end if;
  return null;
end $$;
create trigger trg_revision_ins after insert on review_revisions for each row execute function _m1_t_revision_ins();

-- ---------- トリガー：生成のゲート（保留中・未分類では、生成できない。RPCの迂回を許さない） ----------
create function _m1_t_gen_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  if _m1_judgment_share(new.review_id) <> 'normal_reply' then
    raise exception 'generation is blocked: the review is not classified as normal_reply (hold or unclassified)' using errcode = '42501';
  end if;
  if new.revision_id <> (select id from _m1_latest_revision(new.review_id)) then
    raise exception 'generation must use the latest review revision' using errcode = '23514';
  end if;
  return new;
end $$;
create trigger trg_gen_gate before insert on reply_candidate_sets for each row execute function _m1_t_gen_gate();

-- 参照できるのは、active の学習項目・事例と、確定した店舗情報だけ。学習なし（baseline）は、学習項目・事例を参照できない
create function _m1_t_ref_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare m text; st learning_status; cs text; fs text;
begin
  select mode into m from reply_candidate_sets where id = new.set_id;
  if new.learning_item_id is not null then
    if m <> 'with_learning' then raise exception 'baseline sets cannot reference learning items' using errcode = '42501'; end if;
    select status into st from learning_items where id = new.learning_item_id;
    if st is distinct from 'active' then raise exception 'only active learning items can be referenced (status=%)', st using errcode = '42501'; end if;
  end if;
  if new.store_case_id is not null then
    if m <> 'with_learning' then raise exception 'baseline sets cannot reference store cases' using errcode = '42501'; end if;
    select status into cs from store_cases where id = new.store_case_id and store_id = new.store_id and client_id = new.client_id;
    if cs is distinct from 'active' then raise exception 'only active store cases (of the same store) can be referenced' using errcode = '42501'; end if;
  end if;
  if new.store_fact_id is not null then
    select status into fs from store_facts where id = new.store_fact_id;
    if fs is distinct from 'confirmed' then raise exception 'only confirmed store facts can be referenced' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
create trigger trg_ref_gate before insert on generation_references for each row execute function _m1_t_ref_gate();

-- ---------- トリガー：返信案の状態遷移のゲート ----------
create function _m1_t_draft_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  new.updated_at := now();
  if new.status is distinct from old.status and new.status in ('awaiting_approval', 'approved', 'posted') then
    if _m1_judgment_share(new.review_id) <> 'normal_reply' then
      raise exception 'transition to % is blocked: the review is on hold or unclassified', new.status using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
create trigger trg_draft_gate before update on reply_drafts for each row execute function _m1_t_draft_gate();

-- ---------- トリガー：承認（自己承認の禁止・版と指紋・検査・口コミの版） ----------
create function _m1_t_approval_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; insp text; n int;
begin
  select * into d from reply_drafts where id = new.draft_id;
  select * into v from reply_versions where id = new.version_id;
  if new.approved_by is distinct from auth.uid() then raise exception 'approver must be the acting user' using errcode = '42501'; end if;
  if (select role from staff where id = new.approved_by) <> 'quality_lead' then raise exception 'only a quality lead can approve (admins may only reject)' using errcode = '42501'; end if;
  if _m1_judgment_share(d.review_id) <> 'normal_reply' then raise exception 'approval is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  if d.status <> 'awaiting_approval' then raise exception 'draft is not awaiting approval (status=%)', d.status using errcode = '23514'; end if;
  if d.current_version_id is distinct from new.version_id then raise exception 'the approved version is not the current version' using errcode = '23514'; end if;
  if new.fingerprint <> v.fingerprint then raise exception 'fingerprint mismatch: the displayed version differs from the stored version' using errcode = '23514'; end if;
  if d.revision_id <> (select id from _m1_latest_revision(d.review_id)) then raise exception 'the review was updated after this draft was created' using errcode = '23514'; end if;
  select result into insp from inspections where version_id = new.version_id order by created_at desc limit 1;
  if insp is distinct from 'pass' then raise exception 'approval requires a passing inspection of this exact version' using errcode = '23514'; end if;
  -- 自己承認の禁止：作成者・選択者・編集者は、承認できない
  select count(*) into n from (
    select d.created_by as u union select created_by from reply_versions where draft_id = d.id
    union select actor from draft_events where draft_id = d.id and event in ('selected', 'edited', 'submitted') and actor is not null) x where u = new.approved_by;
  if n > 0 then raise exception 'self-approval is not allowed (the approver created, selected, edited or submitted this draft)' using errcode = '42501'; end if;
  return new;
end $$;
create trigger trg_approval_gate before insert on approvals for each row execute function _m1_t_approval_gate();

-- ---------- トリガー：手動投稿の記録（承認済みの版だけ。保留中は不可） ----------
create function _m1_t_post_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts;
begin
  select * into d from reply_drafts where id = new.draft_id;
  if d.status not in ('approved', 'needs_check') or d.current_version_id is distinct from new.version_id then raise exception 'only the approved, current version can be recorded as posted' using errcode = '23514'; end if;
  if not exists (select 1 from approvals where version_id = new.version_id) then raise exception 'no approval for this version' using errcode = '42501'; end if;
  if _m1_judgment_share(d.review_id) <> 'normal_reply' then raise exception 'posting is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  return new;
end $$;
create trigger trg_post_gate before insert on post_attempts for each row execute function _m1_t_post_gate();
create function _m1_t_verify_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare a post_attempts;
begin
  select * into a from post_attempts where id = new.attempt_id;
  if new.verified_by = a.recorded_by then raise exception 'the verifier must be a different person from the recorder' using errcode = '42501'; end if;
  return new;
end $$;
create trigger trg_verify_gate before insert on post_verifications for each row execute function _m1_t_verify_gate();

-- ---------- トリガー：学習項目（7状態の遷移・安全を緩めない・activeへの昇格の条件） ----------
create function _m1_t_learning_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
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
      if (select count(distinct ec.draft_id) from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id where e.item_id = new.id) < 3 and new.reviewed_by is not distinct from new.approved_by then
        raise exception 'an item based on fewer than 3 edits requires different people for review and approval' using errcode = '42501';
      end if;
      if not _m1_learning_safe(new.store_id, new.kind, new.content) then raise exception 'this learning item would loosen a safety rule' using errcode = '42501'; end if;
    end if;
  elsif (new.content, new.kind, new.store_id) is distinct from (old.content, old.kind, old.store_id) then
    raise exception 'learning item content is immutable (create a new item)' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trg_learning_gate before insert or update on learning_items for each row execute function _m1_t_learning_gate();
create function _m1_t_learning_event() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
begin
  insert into learning_item_events(item_id, from_status, to_status, actor, source, note)
  values (new.id, case when tg_op = 'UPDATE' then old.status end, new.status, auth.uid(),
          coalesce(nullif(current_setting('m1.src', true), ''), 'system'), nullif(current_setting('m1.note', true), ''));
  return null;
end $$;
create trigger trg_learning_event after insert or update of status on learning_items for each row execute function _m1_t_learning_event();
create function _m1_t_case_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare editor uuid;
begin
  if tg_op = 'UPDATE' and old.approved_by is not null and new.approved_by is distinct from old.approved_by then raise exception 'approver records cannot be overwritten' using errcode = '42501'; end if;
  if tg_op = 'UPDATE' and new.status = 'active' and old.status <> 'active' then
    if new.approved_by is null or new.approved_by is distinct from auth.uid() then raise exception 'case approval requires the acting user as approver' using errcode = '42501'; end if;
    select created_by into editor from reply_versions where id = new.version_id;
    if editor = new.approved_by then raise exception 'a case cannot be approved by the person who wrote it' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
create trigger trg_case_gate before update on store_cases for each row execute function _m1_t_case_gate();

-- ---------- トリガー：監査（店舗情報・判定・学習の変更は、監査記録に残す。本文は記録しない） ----------
create function _m1_t_audit() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare j jsonb := to_jsonb(new); d jsonb;
begin
  d := case tg_table_name
    when 'store_profiles' then jsonb_build_object('store_id', j->>'store_id', 'tone', j->>'tone')
    when 'review_judgments' then jsonb_build_object('judgment', j->>'judgment', 'reason', j->>'reason_code', 'source', j->>'source')
    when 'learning_items' then jsonb_build_object('status', j->>'status', 'kind', j->>'kind', 'store_id', j->>'store_id')
    when 'store_cases' then jsonb_build_object('status', j->>'status')
    else '{}'::jsonb end;
  perform audit_write(tg_op, tg_table_name, coalesce(j->>'id', j->>'store_id', j->>'review_id'), d);
  return null;
end $$;
create trigger trg_audit_profile after insert or update on store_profiles for each row execute function _m1_t_audit();
create trigger trg_audit_judg after update on review_judgments for each row execute function _m1_t_audit();
create trigger trg_audit_learning after insert or update of status on learning_items for each row execute function _m1_t_audit();
create trigger trg_audit_case after update on store_cases for each row execute function _m1_t_audit();

reset role;
commit;
