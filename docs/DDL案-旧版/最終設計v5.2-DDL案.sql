-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v5.2（v5.1 への差分パッチ。適用順：v2 → v3 → v4 → v5 → v5.1 → v5.2）
-- 状態：設計資料。【未実行・構文未検証】。SQLの実行・DB構築は、別途承認を得た使い捨て検証環境でのみ行う
-- 変更：判定結果（判定区分）と公開用返信文を、別のデータとして管理する（2026-12-11の判断）／評価（★）の保存と変換の記録
-- =====================================================================

create type judgment_class as enum ('normal_reply','quality_review','insufficient_base_info');   -- 通常返信／品質責任者確認／基礎情報不足

-- ---------- U1. 判定結果（公開用の返信文の列は持たない） ----------
create table generation_judgments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, draft_id uuid not null,
  judgment judgment_class not null,
  source text not null check (source in ('rule','model','staff','quality_lead')),
  reason_codes text[] not null default '{}',                     -- fact_check_needed / staff_manual / missing_store_name / missing_intro / missing_region_keywords / missing_meo_keywords 等
  reason_content_id uuid,                                        -- 理由の補足（保管庫。本文由来の情報を含み得る）
  ai_call_id uuid references ai_calls(id),
  set_by uuid references staff(id) default auth.uid(),
  created_at timestamptz not null default now(),
  unique (id, client_id),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_model_has_call check (source <> 'model' or ai_call_id is not null),
  constraint chk_human_has_reason check (source not in ('staff','quality_lead') or (set_by is not null and reason_content_id is not null)),
  constraint chk_reason_codes check (cardinality(reason_codes) > 0 or judgment = 'normal_reply')
);
create or replace function current_judgment(p_draft uuid) returns judgment_class language sql stable security definer set search_path = public as $$
  select judgment from generation_judgments where draft_id = p_draft order by created_at desc, id desc limit 1
$$;
create or replace function check_judgment() returns trigger language plpgsql security definer set search_path = public as $$
declare cur judgment_class;
begin
  cur := current_judgment(new.draft_id);
  if new.source = 'staff' then
    -- スタッフは、「通常返信」から「品質責任者確認」への変更のみ（逆・基礎情報不足への変更はできない）
    if not has_cap('raise_quality_review') then raise exception 'not allowed'; end if;
    if new.judgment <> 'quality_review' then raise exception 'staff can only switch to quality_review'; end if;
    if not ('staff_manual' = any(new.reason_codes)) then raise exception 'reason code staff_manual required'; end if;
  elsif new.source = 'quality_lead' then
    -- 品質責任者の許可（返信作成の許可）：「通常返信」のみ。未解決の事実確認があれば許可できない
    if not has_cap('quality_review_resolve') then raise exception 'quality lead only'; end if;
    if new.judgment <> 'normal_reply' then raise exception 'quality lead releases to normal_reply only'; end if;
    if not generation_allowed(new.draft_id, true) then raise exception 'open fact-check or quality review remains'; end if;
  elsif new.source in ('rule','model') then
    -- 規則・モデルの判定は、サーバーのジョブのみ
    if current_actor_kind() <> 'system' and auth.uid() is not null then raise exception 'system only'; end if;
    -- 品質責任者確認の間は、モデル・規則が「通常返信」へ上書きできない（許可は品質責任者のみ）
    if cur = 'quality_review' and new.judgment = 'normal_reply' then raise exception 'only a quality lead can release a quality_review case'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_judgment before insert on generation_judgments for each row execute function check_judgment();

-- 判定が「品質責任者確認」になったら、品質責任者確認のケースを起票し、返信の状態を移す（システムの処理）
create or replace function after_judgment() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status;
begin
  if new.judgment = 'quality_review' then
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
      values (new.client_id, new.draft_id,
              case when 'staff_manual' = any(new.reason_codes) then 'staff_raised' else 'fact_check_needed' end,
              case new.source when 'staff' then 'staff' when 'model' then 'ai' else 'rule' end);
    select current_status into cur from reply_drafts where id = new.draft_id;
    if cur in ('drafted','inspecting','needs_fix','awaiting_approval','approved') then
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason)
        values (new.client_id, new.draft_id, cur, 'quality_review', new.set_by, 'judgment: quality_review');
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;
create trigger trg_after_judgment after insert on generation_judgments for each row execute function after_judgment();

-- ---------- U2. 公開用返信文は、直近の判定が「通常返信」のときだけ作成できる ----------
-- v4 の block_generation の置き換え（事実確認・品質責任者確認・分類の確認に、判定区分の確認を追加）
create or replace function block_generation() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind in ('generated','auto_fixed') then
    if not generation_allowed(new.draft_id) then
      raise exception 'generation is stopped: fact check / quality review / classification / lead coverage';
    end if;
    -- 判定結果と公開用返信文の分離：直近の判定が「通常返信」でなければ、返信文の行を作れない
    if current_judgment(new.draft_id) is distinct from 'normal_reply' then
      raise exception 'no public reply text unless the latest judgment is normal_reply (judgment=%)', coalesce(current_judgment(new.draft_id)::text, 'none');
    end if;
  end if;
  return new;
end $$;
-- 補足：品質責任者確認が解決（resolve_quality_review）して復帰する場合は、品質責任者が「通常返信」の判定（source='quality_lead'、理由・対応方針つき）を記録してから、再生成する

-- ---------- U0. 基礎情報（店名・紹介文・地域キーワード・MEOキーワード）と、基礎情報不足の判定 ----------
-- 店名・紹介文は必須。地域キーワード・MEOキーワードは「項目の登録」が必須で、該当がなければ空のリストを許容する
--   NULL ＝ 項目が未登録（基礎情報不足）／ '{}' ＝ 登録済みの空のリスト（基礎情報不足ではない）
alter table stores
  add column intro_text text,                 -- 紹介文（Googleビジネスプロフィールの店舗紹介文）。null または空白のみ＝未入力
  add column region_keywords text[],          -- 地域キーワード（null＝未登録、空配列＝登録済みで該当なし）
  add column meo_keywords text[],             -- MEOキーワード（同上）
  drop column target_keywords;                -- v2 の1つの配列を、地域とMEOに分ける
create or replace function base_info_missing(p_store uuid) returns text[] language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when coalesce(btrim(s.name), '') = '' then 'missing_store_name' end,
    case when coalesce(btrim(s.intro_text), '') = '' then 'missing_intro' end,
    case when s.region_keywords is null then 'missing_region_keywords_field' end,
    case when s.meo_keywords is null then 'missing_meo_keywords_field' end], null)
  from stores s where s.id = p_store
$$;
-- 結果が空配列＝基礎情報は揃っている。空でなければ、判定区分＝基礎情報不足とし、このコードを、スタッフに提示する（モデルを呼ばない）
-- 事実確認（品質責任者確認）とは、別の判定区分

-- ---------- U3. 評価（★）の入力の正規化と変換の記録 ----------
-- review_revisions.star（1〜5）は、変換後の数値。入力の表記は、機械が正規化して変換し、記録を残す
-- 受理：★1〜★5／star表記の1〜5／数字の1〜5／前後の空白／大文字・小文字の違い
-- 入力エラー：評価なし／★とstarの混在／6個以上の星／0・6などの範囲外／意味を一意に判定できない入力
-- 安全に正規化できる入力は、エラーにしない
create or replace function normalize_rating_token(p_token text) returns text language sql immutable as $$
  select lower(normalize(regexp_replace(coalesce(p_token, ''), '^[\s　]+|[\s　]+$', '', 'g'), NFKC))   -- 前後の空白（全角を含む）を除き、全角を半角へ、大文字を小文字へ（仕様案：N-10）
$$;
create or replace function parse_rating(p_token text) returns smallint language sql immutable as $$
  with t as (select normalize_rating_token(p_token) as v)
  select case
    when v ~ '^[1-5]$' then v::smallint
    when v ~ '^(star){1,5}$' then (char_length(v) / 4)::smallint
    when v ~ '^★{1,5}$' then char_length(v)::smallint
    else null end from t
$$;
create or replace function rating_error_kind(p_token text) returns text language sql immutable as $$
  with t as (select normalize_rating_token(p_token) as v)
  select case
    when parse_rating(p_token) is not null then null
    when v = '' then 'empty'
    when v ~ 'star' and v ~ '★' then 'mixed_marks'
    when v ~ '^(star)+$' or v ~ '^★+$' or v ~ '^[0-9]+$' then 'out_of_range'      -- 6個以上の星、0・6・10などの数字
    else 'ambiguous' end from t                                                  -- 意味を一意に判定できない入力（★3、3つ星、star3、星の間の空白 等）
$$;
create table rating_inputs (   -- 入力の表記と、変換の結果（追記）。本文を含まない
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid references review_revisions(id),    -- エラーの場合は、口コミの版が作られないため null
  raw_token text not null check (char_length(raw_token) <= 40),
  normalized_token text not null,
  parsed_value smallint check (parsed_value between 1 and 5),
  parse_status text not null check (parse_status in ('ok','empty','mixed_marks','out_of_range','ambiguous')),
  parser_version text not null,                                          -- 正規化・変換の規則の版（機械検査の版と同じく記録）
  created_by uuid default auth.uid(), created_at timestamptz not null default now(),
  constraint chk_parse_ok check ((parse_status = 'ok') = (parsed_value is not null))
);
-- 変換の結果が 'ok' でなければ、口コミの版（review_revisions）を作らず、生成しない（スタッフにエラーの種別と受け付ける形式を提示）

-- ---------- U3b. 口コミの文字数の区分（返信文の長さの目安。拒否・確認回しには使わない） ----------
create or replace function review_length_class(p_len int) returns text language sql immutable as $$
  select case when p_len < 10 then 'short' when p_len <= 250 then 'normal' else 'long' end   -- 10文字未満＝短文／10〜250＝通常／251以上＝長文（501文字以上も長文）
$$;
-- この区分は、返信文の長さの調整にのみ使う。文字数を理由とした入力の拒否、品質責任者確認への自動移行は行わない（制約・トリガーにも設けない）。
-- 返信文は、すべて500文字以内（返信文の検査）

-- ---------- U3c. 判定が「通常返信」でない返信は、承認も投稿の開始もできない ----------
create or replace function check_judgment_for_publish() returns trigger language plpgsql security definer set search_path = public as $$
declare d uuid;
begin
  d := new.draft_id;
  if current_judgment(d) is distinct from 'normal_reply' then
    raise exception 'approval/posting requires the latest judgment to be normal_reply (judgment=%)', coalesce(current_judgment(d)::text, 'none');
  end if;
  return new;
end $$;
create trigger trg_judgment_approval before insert on approvals for each row when (new.decision = 'approved') execute function check_judgment_for_publish();
create trigger trg_judgment_posting before insert on post_attempts for each row execute function check_judgment_for_publish();

-- ---------- U4. 追記専用・RLS ----------
do $$
declare t text;
begin
  foreach t in array array['generation_judgments','rating_inputs']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  execute 'create trigger trg_audit after insert on generation_judgments for each row execute function write_audit()';
end $$;
create policy p_judg on generation_judgments for select to authenticated using (app_can_access(client_id));
create policy p_rating on rating_inputs for select to authenticated using (app_can_access(client_id));
-- 書き込みは、RPC（record_judgment／switch_to_quality_review／release_quality_review／record_generation）のみ（未定義：整理資料の4章に追加）

-- =====================================================================
-- v5.2 追補（2026-12-11 最終回答：アプリ独自の安全機能の分離、文字数の計測、地域キーワードの内部記録、個別性の3段階評価）
-- 注意：以下の基準のうち、文字数・個別性は「今回の移行における追加仕様」。現行Geminiスキルとの一致は未確認
-- =====================================================================

-- ---------- U5. 判定の層（再現版／アプリ独自の安全機能）の分離 ----------
create or replace function exists_sensitive_code(p_codes text[]) returns boolean language sql immutable as $$
  select exists (select 1 from unnest(p_codes) c where c ~ '^sensitive:(factual_dispute|money_contract|safety_accident_hygiene|legal|privacy|discrimination_harassment|crime_fraud_allegation)$')
$$;
alter table generation_judgments
  add column layer text not null default 'reproduction' check (layer in ('reproduction','app_safety')),
  add constraint chk_safety_layer check (layer <> 'app_safety' or (judgment = 'quality_review' and source in ('rule','model','staff'))),
  add constraint chk_safety_codes check (layer <> 'app_safety' or exists_sensitive_code(reason_codes));
-- 理由コード：app_safety は 'sensitive:<7区分のコード>'（factual_dispute / money_contract / safety_accident_hygiene / legal / privacy / discrimination_harassment / crime_fraud_allegation）
--           reproduction は 'fact_check_needed' など。再現版の評価（現行スキルとの比較）には、layer='app_safety' の行を含めない
alter table regression_runs add column app_safety_enabled boolean not null default true;
  -- 現行スキルとの比較の実行では false にして、記録する（実行条件。再現版の出力のみを評価）。通常運用の検証では true

-- ---------- U6. 文字数の計測（返信文）：アプリが算出した文字数の保存と、DBの安全網 ----------
-- 計測の実装仕様：移行仕様 12章の2（NFC、拡張書記素クラスタ、空白類・不可視の書式文字のみのクラスタは数えない）
alter table reply_versions
  add column char_count int check (char_count between 0 and 500),
  add column count_method_version text;
create or replace function reply_codepoint_count(p_text text) returns int language sql immutable as $$
  select char_length(regexp_replace(normalize(coalesce(p_text, ''), NFC), '[\s　\u200B\uFEFF\u2060]', '', 'g'))
$$;
create or replace function check_reply_length() returns trigger language plpgsql security definer set search_path = public as $$
declare t text; n int;
begin
  if new.kind in ('generated','auto_fixed','manual') then
    select body into t from content_blobs where id = new.body_content_id;
    n := reply_codepoint_count(t);
    -- 絵文字・ZWJ等を含まない返信（E-01を満たす返信）では、拡張書記素クラスタ数＝コードポイント数（結合文字を除く）。コードポイント数が500を超えれば、拒否
    if n > 500 then raise exception 'reply exceeds 500 characters (codepoints without whitespace: %)', n; end if;
    if new.char_count is null or new.count_method_version is null then raise exception 'char_count and count_method_version are required'; end if;
    if new.char_count > n then raise exception 'char_count exceeds codepoint count'; end if;     -- クラスタ数は、コードポイント数以下
  end if;
  return new;
end $$;
create trigger trg_check_reply_length before insert on reply_versions for each row execute function check_reply_length();
-- 口コミの文字数は、アプリで同じ方式で算出する（区分・比率の算出に使う。拒否には使わない）

-- ---------- U7. 地域キーワードの使用の内部記録（E-30。公開用ではない） ----------
create table keyword_usage_records (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null, draft_id uuid not null,
  generation_judgment_id uuid not null,                 -- 判定結果（理由コード）に結びつける
  reply_version_id uuid,                                -- 返信文がある場合（通常返信のみ）
  region_keywords_snapshot text[] not null,             -- その時点の基礎情報の地域キーワード
  used_keywords text[] not null default '{}',           -- 機械が検出した、返信文に含まれる基礎情報の語
  used_count int not null,
  not_used_reason text check (not_used_reason in ('region_kw_not_used_unnatural','region_kw_not_applicable','other')),
  reason_content_id uuid,                               -- 理由の説明（保管庫。内部のみ）
  source text not null check (source in ('model_reported','machine_detected')),
  consistent boolean,                                   -- モデルの報告と、機械の検出が一致したか（不一致は警告）
  created_at timestamptz not null default now(),
  foreign key (draft_id, client_id) references reply_drafts(id, client_id),
  foreign key (generation_judgment_id, client_id) references generation_judgments(id, client_id),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_used_count check (used_count = cardinality(used_keywords)),
  constraint chk_not_used_has_reason check (used_count > 0 or not_used_reason is not null)    -- 使用しなかった場合は、理由が必須
);

-- ---------- U8. 個別性の3段階評価（0＝不足／1＝適切／2＝優良。通常返信の合格基準は原則1以上） ----------
alter table inspections
  add column personalization_score smallint check (personalization_score between 0 and 2),
  add column personalization_applicable boolean,        -- 口コミに具体的な情報（5観点）があるか。false ＝ N/A（personalization_score は null。無理に点数を付けない）
  add column personalization_rubric_version text;
create table personalization_evaluations (   -- 品質責任者の評価（盲検評価を含む）の記録（追記）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, reply_version_id uuid not null,
  score smallint check (score between 0 and 2),              -- null＝N/A（該当なし。個別性の評価対象となる具体的な情報が口コミにない。無理に点数を付けない）
  not_applicable boolean not null default false,             -- N/A を、0・1・2 と区別して保存する
  specifics_in_review text[] not null default '{}',     -- 口コミにある具体的な情報の観点：dish_product / staff_interaction / event / request / emotion_background
  specifics_reflected text[] not null default '{}',     -- 返信が反映した観点
  rubric_version text not null,
  evaluator uuid not null default auth.uid() references staff(id), blind boolean not null default false,
  note_content_id uuid, created_at timestamptz not null default now(),
  foreign key (reply_version_id, client_id) references reply_versions(id, client_id),
  foreign key (note_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_na_consistent check ((score is null) = not_applicable),                                  -- N/A のときだけ、点数がない
  constraint chk_na_no_reflection check (not not_applicable or (cardinality(specifics_in_review) = 0 and cardinality(specifics_reflected) = 0)),   -- N/A：口コミに具体的な情報がない（反映もない）
  constraint chk_reflected_subset check (specifics_reflected <@ specifics_in_review or score = 0)         -- 口コミにない観点を「反映した」とすることは、創作（0）
);
-- 検査の合否への反映（アプリ）：personalization_applicable が true で score が 0 の場合は、不合格（修正の対象）。N/A（applicable が false）は、個別性の合否に含めない。例外（原則1以上の例外）は、品質責任者が理由を記録する
-- 事実誤認・推測の有無は、個別性とは別の必須検査（E-31）。inspection_findings（口コミ整合・店舗情報の正確性・推測）で記録し、個別性の点数とは独立に合否を判定する
-- 推測・創作による個別性の演出（E-29）は、score 0 とし、重大不備の候補（定義は品質責任者が確定）

-- ---------- U9. 追記専用・RLS ----------
do $$
declare t text;
begin
  foreach t in array array['keyword_usage_records','personalization_evaluations']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
create policy p_kwuse on keyword_usage_records for select to authenticated using (has_cap('quality_review_handle') or has_cap('candidate_view'));   -- 内部記録。オペレーターには見せない
create policy p_pers on personalization_evaluations for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('candidate_view')));

-- ---------- U10. 重大案件7区分の判定の段階（明確な該当／判断困難／非該当）と、誤検知・見逃しの評価のための記録 ----------
-- 判定は、単語の一致ではなく、文章全体の意味と文脈で行う（規則は補助）。clear・possible は品質責任者確認、none は通常判定
alter table case_classifications
  add column match_level text check (match_level in ('clear','possible','none')),
  add constraint chk_match_level check (
    match_level is null or
    (match_level = 'none' and class = 'normal' and not uncertain) or
    (match_level = 'clear' and class = 'sensitive' and not uncertain) or
    (match_level = 'possible' and class = 'sensitive' and uncertain));
-- 意味：clear＝class sensitive・uncertain false／possible＝class sensitive・uncertain true（判断困難。通常にできない）／none＝class normal
-- 星の評価に関係なく実施する（評価値は、判定の条件にしない）。判定の層は app_safety（generation_judgments.layer）として、再現版と別に集計する
-- 評価（誤検知・見逃し）：評価データ（重大案件7区分の該当例・非該当例）の期待ラベルと、match_level を比較する。見逃し＝期待が clear／possible で、結果が none。誤検知＝期待が none で、結果が clear／possible

-- =====================================================================
-- v5.2 追補2（2026-12-11 回答：評価データの期待ラベルの確認と履歴、キーワード偏りの報告、返信文字数の方向性の判断）
-- =====================================================================

-- ---------- U11. 評価データの期待ラベル：AI作成の仮ラベルと、人間による確認の種別（E-32） ----------
-- 確認の種別を区別して記録する（「独立した評価」とは別の概念）：
--   provisional            ＝ AI作成の仮ラベル（未確認）
--   human_confirmed        ＝ 人間による確認済み（作成者・変更者以外の品質責任者が、1名で確認）。※「独立した評価」ではない
--   two_person_confirmed   ＝ 二者確認（作成者・変更者以外の、異なる2名の品質責任者が確認）
--   self_confirmed_only    ＝ 本人確認のみ（ラベルを変更した本人だけが確認）。別に記録し、凍結時に件数と一覧を報告
--   rejected               ＝ 却下（評価に使わない。理由が必須）
-- 「独立した評価」（盲検評価など、ラベルとは独立に評価者が評価した結果）は、ここでは記録しない（別管理：personalization_evaluations.blind 等。現時点で0件）
create table dataset_case_labels (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references dataset_cases(id),
  label_version int not null,
  label jsonb not null,                                   -- 例：{"category":"legal","match_level":"clear","expected_decision":"quality_review"}（比較テストケースでは、判定区分・個別性の適用・本文の方向性）
  authored_by text not null check (authored_by in ('ai','quality_lead')),
  author_staff uuid references staff(id),                 -- 品質責任者が変更したラベルの作成者（AIの仮ラベルは null）
  change_reason text,                                     -- 変更の理由（前の版がある場合は必須）
  previous_label_id uuid references dataset_case_labels(id),   -- 変更履歴（前の版）
  created_at timestamptz not null default now(),
  unique (case_id, label_version),
  constraint chk_author check ((authored_by = 'ai' and author_staff is null) or (authored_by = 'quality_lead' and author_staff is not null)),
  constraint chk_change_reason check (previous_label_id is null or coalesce(btrim(change_reason),'') <> '')
);
create table dataset_label_confirmations (   -- 確認の記録（追記専用）。1名の確認＝1行。確認者・確認日が残る
  id uuid primary key default gen_random_uuid(),
  label_id uuid not null references dataset_case_labels(id),
  decision text not null check (decision in ('confirm','reject')),
  reviewer uuid not null default auth.uid() references staff(id),
  reviewed_on date not null default current_date,
  comment text,
  created_at timestamptz not null default now(),
  unique (label_id, reviewer),                            -- 同じ人が、同じラベルを2回確認しても、二者確認にならない
  constraint chk_reject_comment check (decision <> 'reject' or coalesce(btrim(comment),'') <> '')
);
create or replace function check_label_confirmation() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if app_role() is distinct from 'quality_lead' or not has_cap('dataset_nominate') then raise exception 'quality lead only (AI cannot confirm)'; end if;
  if new.reviewer is distinct from auth.uid() then raise exception 'reviewer must be the caller'; end if;
  return new;
end $$;
create trigger trg_check_label_confirmation before insert on dataset_label_confirmations for each row execute function check_label_confirmation();
create or replace view v_label_confirmation_status as
  select l.id as label_id, l.case_id, l.label_version, l.authored_by,
         count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) as other_confirmers,
         coalesce(bool_or(c.decision = 'confirm' and c.reviewer = l.author_staff), false) as self_confirmed,
         coalesce(bool_or(c.decision = 'reject'), false) as rejected,
         case when coalesce(bool_or(c.decision = 'reject'), false) then 'rejected'
              when count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) >= 2 then 'two_person_confirmed'
              when count(distinct c.reviewer) filter (where c.decision = 'confirm' and c.reviewer is distinct from l.author_staff) = 1 then 'human_confirmed'
              when coalesce(bool_or(c.decision = 'confirm' and c.reviewer = l.author_staff), false) then 'self_confirmed_only'
              else 'provisional' end as confirmation_kind
  from dataset_case_labels l left join dataset_label_confirmations c on c.label_id = l.id
  group by l.id;
alter view v_label_confirmation_status set (security_invoker = true);
-- 全件確認の関門：データセット版の凍結（確定）には、全ケースの最新のラベルが provisional でないこと（rejected は評価から除外して別集計）
create or replace function labels_all_confirmed(p_dataset_version uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (
    select 1 from dataset_cases c
    where c.dataset_version_id = p_dataset_version
      and coalesce((select v.confirmation_kind from v_label_confirmation_status v where v.case_id = c.id order by v.label_version desc limit 1), 'provisional') = 'provisional')
$$;
-- freeze_dataset（v2 の凍結の関数）に追加する条件：labels_all_confirmed(p_dataset_version) が真であること。確認前のデータセットは、凍結（確定済みとしての使用）できない
-- 凍結時の報告：確認の種別ごとの件数（human_confirmed／two_person_confirmed／self_confirmed_only／rejected）と、self_confirmed_only の一覧
-- 変更は、新しい label_version として追記する（旧版は残る）。確認者・確認日・変更履歴は、これらの表で追える

-- ---------- U12. キーワードの偏りの報告（E-25。比較期間30日・最低30件・通常返信のみ） ----------
create table keyword_bias_reports (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, store_id uuid not null,
  window_start timestamptz not null, window_end timestamptz not null,           -- 直近30日間
  reply_count int not null,                                                      -- 集計対象：通常返信として生成された文章の件数
  outcome text not null check (outcome in ('insufficient','computed')),         -- 30件未満は insufficient（判定不能）
  per_keyword jsonb,                                                             -- キーワード別の使用回数・使用率・不使用率
  candidate_id uuid references improvement_candidates(id),                       -- 改善候補として提示した場合（管理者の承認なしにルールを変更しない）
  created_at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id),
  constraint chk_window check (window_end - window_start <= interval '30 days' + interval '1 day'),
  constraint chk_insufficient check ((outcome = 'insufficient') = (reply_count < 30)),
  constraint chk_computed_has_stats check (outcome = 'insufficient' or per_keyword is not null)
);
-- 偏り（特定キーワードの使用率が高い）だけで、品質不良とは判定しない。改善候補（detection_type＝keyword_bias）として提示し、管理者の判断・ルール版・回帰テストの流れに乗せる
alter type detection_type add value if not exists 'keyword_bias';
-- 集計は、keyword_usage_records（used_keywords）から、店舗ごとに算出する（通常返信のみ）。使用率＝そのキーワードを使った返信の件数÷対象の返信の件数

-- ---------- U13. 返信文字数の方向性の判断（星評価ではなく、口コミ本文の内容。E-03） ----------
create type review_direction as enum ('negative','neutral','positive','undeterminable');
create table review_direction_judgments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, review_revision_id uuid not null references review_revisions(id),
  direction review_direction not null,                  -- 本文の方向性。undeterminable＝判断できない（比率判定の対象外）
  ai_call_id uuid references ai_calls(id), reason_content_id uuid,
  star_value smallint check (star_value between 1 and 5),   -- 参考の記録のみ（判断の根拠にしない）
  created_at timestamptz not null default now(),
  foreign key (reason_content_id, client_id) references content_blobs(id, client_id)
);
-- 比率の帯：negative・neutral＝0.8〜1.2倍／positive＝1.5〜2倍／undeterminable＝対象外。口コミが10〜500文字のときのみ判定。判定の順序：事実確認・重大案件の判定が先（該当すれば、文字数判定をしない）

-- ---------- U14. 追記専用・RLS ----------
do $$
declare t text;
begin
  foreach t in array array['dataset_case_labels','dataset_label_confirmations','keyword_bias_reports','review_direction_judgments']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  execute 'create trigger trg_audit after insert on dataset_case_labels for each row execute function write_audit()';
  execute 'create trigger trg_audit_conf after insert on dataset_label_confirmations for each row execute function write_audit()';
end $$;
create policy p_dcl on dataset_case_labels for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
create policy p_dlc on dataset_label_confirmations for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
create policy p_kbr on keyword_bias_reports for select to authenticated using (app_can_access(client_id, store_id) and (has_cap('candidate_view') or has_cap('quality_review_handle')));
create policy p_rdj on review_direction_judgments for select to authenticated using (app_can_access(client_id) and (has_cap('quality_review_handle') or has_cap('candidate_view')));
