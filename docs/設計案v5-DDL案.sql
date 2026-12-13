-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v5（v4 への差分パッチ。適用順：v2 → v3 → v4 → v5）
-- 状態：設計資料。【未実行・構文未検証】。本承認は設計方針に対するもので、SQLの実行承認ではない
-- 実行・DB構築は、別途承認を得た「使い捨ての検証環境」でのみ行う（設計案v5.md 13章の検証計画）
-- 「置き換え」は、同名の v2〜v4 の定義を本パッチの定義に差し替える意味。実装時は v2〜v5 を統合した1本にする
-- 主な変更：①「統括確認」→「品質責任者確認」（管理者の承認を必須にしない）②品質責任者の複数配置・引き継ぎ・遅延管理
--          ③管理者への連絡の記録 ④重大案件の初期分類（7区分）⑤法務確認の関門 ⑥投稿文の相違の再承認 ⑦匿名化事例の審査
-- =====================================================================

-- ---------- S0. 型の変更 ----------
alter type draft_status rename value 'escalated' to 'quality_review';       -- 品質責任者確認
-- 'awaiting_executive' は廃止（使用しない。PostgreSQL では enum 値を削除できないため、未使用として残す）
alter type case_origin add value if not exists 'real_anonymized';           -- 実際の事例を匿名化したもの（匿名化審査に合格したもののみ）
alter type version_kind add value if not exists 'posted_actual';            -- 実際に投稿された文章（再承認の対象）

-- ---------- S1. 能力の再定義（管理者は返信の承認・案件の判断に関与しない） ----------
delete from role_capabilities where capability in ('approve_reply_executive','resolve_escalation','raise_escalation','clear_fact_check');
delete from capabilities where code in ('approve_reply_executive','resolve_escalation','raise_escalation');
insert into capabilities(code, description) values
 ('raise_quality_review','品質責任者確認へ上げる（誰でも）'),
 ('quality_review_handle','品質責任者確認の受付・内容確認・店舗への事実確認・対応方針の整理'),
 ('quality_review_resolve','品質責任者確認の判断（返信作成の可否・復帰先）'),
 ('contact_admin','管理者への連絡が必要である旨の記録、外部連絡の記録'),
 ('record_management_decision','管理者から得た判断内容・対応方針の記録'),
 ('ack_management_record','管理者による、連絡記録の確認（任意。業務は止めない）'),
 ('handover_manage','引き継ぎ・担当の付け替え'),('set_availability_self','自分の不在の登録'),
 ('legal_review_record','法務確認の結果の記録')
 on conflict do nothing;
insert into capabilities(code, description) values ('clear_fact_check','事実確認の完了判断') on conflict do nothing;
insert into role_capabilities(role, capability) values
 ('operator','raise_quality_review'),('operator','set_availability_self'),
 ('quality_lead','raise_quality_review'),('quality_lead','quality_review_handle'),('quality_lead','quality_review_resolve'),
 ('quality_lead','clear_fact_check'),('quality_lead','contact_admin'),('quality_lead','record_management_decision'),
 ('quality_lead','handover_manage'),('quality_lead','set_availability_self'),
 ('admin','raise_quality_review'),('admin','record_management_decision'),('admin','ack_management_record'),
 ('admin','set_availability_self'),('admin','legal_review_record')
 on conflict do nothing;
-- 結果（最終）：
--   品質責任者：品質承認、差し戻し、品質責任者確認の受付・判断、事実確認の完了、管理者への連絡の記録、引き継ぎ、ルール・パイプラインの draft、回帰テストの依頼、データセット候補、事案の調査、緊急停止、削除要請の受付
--   管理者  ：ルールの適用・ロールバック、改善候補の判断、設定値・権限・AIサービス・保持期間・横断分析・投稿方式の変更（二者承認）、削除の承認・実行、事案の終了、法務確認の記録
--   管理者は、返信の承認・品質責任者確認の判断を行わない（通常業務を止めない）。管理者から得た判断は record_management_decision で記録する

-- ---------- S2. 品質責任者の複数配置・不在・引き継ぎ・遅延 ----------
-- 運用開始後は、有効な品質責任者が2名以上、管理者が2名以上（v4 の check_admin_floor を置き換え）
create or replace function check_admin_floor() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from system_state_events where event = 'operational_declared') then
    if (select count(*) from staff where role = 'admin' and active) < 2 then raise exception 'at least two active admins are required'; end if;
    if (select count(*) from staff where role = 'quality_lead' and active) < 2 then raise exception 'at least two active quality leads are required'; end if;
    if (select count(*) from staff where is_primary_admin and active) <> 1 then raise exception 'exactly one primary admin is required'; end if;
  end if;
  return null;
end $$;
-- declare_operational（v4）：品質責任者が2名以上であることを要件にする（「1名以上」を「2名以上」に置き換える）

create table staff_availability (   -- 不在の登録（追記。理由は「不在」等の区分のみ。健康等の詳細は書かない）
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references staff(id), kind text not null check (kind in ('leave','absent','training','other')),
  from_at timestamptz not null, to_at timestamptz not null check (to_at > from_at),
  set_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create or replace function is_available(p_staff uuid, p_at timestamptz default now()) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from staff_availability a where a.staff_id = p_staff and p_at between a.from_at and a.to_at)
$$;

create table queue_claims (   -- 作業の「着手中」表示（ソフトロック）。他の品質責任者の操作は妨げない（滞留・デッドロックの防止）
  id uuid primary key default gen_random_uuid(),
  ref_type text not null check (ref_type in ('approval','quality_review')), ref_id uuid not null,
  staff_id uuid not null references staff(id), claimed_at timestamptz not null default now(),
  expires_at timestamptz not null            -- 既定：policy('claim.ttl_minutes')
);
create table queue_claim_releases (
  claim_id uuid primary key references queue_claims(id),
  released_by uuid not null default auth.uid() references staff(id), reason text not null, created_at timestamptz not null default now()
);
create table handover_requests (   -- 引き継ぎ：計画的な不在・退職・担当替え。開始時刻に、着手中の作業を解放し、キューへ戻す
  id uuid primary key default gen_random_uuid(),
  from_staff uuid not null references staff(id), to_staff uuid references staff(id),   -- null＝品質責任者のプールへ
  client_id uuid references clients(id),                                              -- null＝すべての担当
  effective_from timestamptz not null, effective_to timestamptz,
  note_content_id uuid, requested_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  constraint chk_not_self check (to_staff is null or to_staff <> from_staff)
);
create table handover_item_notes (   -- 個別の案件への引き継ぎメモ（本文は保管庫）
  id uuid primary key default gen_random_uuid(),
  ref_type text not null check (ref_type in ('approval','quality_review','fact_check','management_contact')), ref_id uuid not null,
  from_staff uuid not null default auth.uid() references staff(id), to_staff uuid references staff(id),
  client_id uuid not null, note_content_id uuid not null, created_at timestamptz not null default now(),
  foreign key (note_content_id, client_id) references content_blobs(id, client_id)
);
-- 引き継ぎの原則：承認・確認の作業は、特定の人に固定されない。資格のある品質責任者なら誰でも、キューから処理できる（claim は表示のみ）。
--   引き継ぎ先の品質責任者は、元の担当者が「関与者」でない限り、承認できる（関与者の排除は、自己承認禁止のため維持）

create table business_hours (id smallint primary key, weekday smallint not null check (weekday between 0 and 6), opens time not null, closes time not null);
create table business_holidays (day date primary key, note text);
-- 遅延の判定は、営業時間で数える（休日・夜間を含めない）。しきい値は policy（初期案）：
--   approval.warn_hours=8 / approval.alert_hours=24 ／ quality_review.warn_hours=4 / quality_review.alert_hours=24 ／ claim.ttl_minutes=30
create table notification_outbox (   -- 通知の送信待ち（手段は未定：メール・チャット等。送信は外部の処理）
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('approval_warn','approval_alert','review_warn','review_alert','no_eligible_approver','management_contact_pending',
                                      'incident_opened','legal_gate_lapsed','backup_attestation_due','handover_started','erasure_due')),
  target_staff uuid references staff(id), target_role staff_role, ref_type text, ref_id uuid, created_at timestamptz not null default now(), sent_at timestamptz
);

-- 承認待ちキュー（置き換え）：件数・待ち時間・承認できる人数・着手中の担当を表示。個人別の処理実績・順位は提供しない
drop view if exists v_approval_queue;   -- 列が変わるため、置き換えではなく再作成（v5.1 でさらに再作成）
create or replace view v_approval_queue as
  select d.id as draft_id, d.client_id, d.store_id, current_case_class(d.id) as case_class, w.waiting_since,
         (select count(*) from staff s where s.active and s.role = 'quality_lead' and is_available(s.id)
            and exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = d.client_id)
            and not exists (select 1 from reply_participants(d.id) p where p.staff_id = s.id)) as eligible_leads,
         (select c.staff_id from queue_claims c where c.ref_type = 'approval' and c.ref_id = d.id and c.expires_at > now()
            and not exists (select 1 from queue_claim_releases r where r.claim_id = c.id) order by c.claimed_at desc limit 1) as claimed_by
  from reply_drafts d
  join lateral (select max(e.created_at) as waiting_since from draft_status_events e where e.draft_id = d.id and e.to_status = 'awaiting_approval') w on true
  where d.current_status = 'awaiting_approval';
-- eligible_leads = 0 の行：品質責任者が全員不在、または全員が関与者。通知（no_eligible_approver）を出し、管理者のダッシュボードに表示（自動承認はしない）
create or replace view v_lead_coverage as
  select c.id as client_id,
         (select count(*) from staff s where s.active and s.role = 'quality_lead' and exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = c.id)) as assigned_leads,
         (select count(*) from staff s where s.active and s.role = 'quality_lead' and is_available(s.id)
            and exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = c.id)) as available_leads
  from clients c;
create or replace function lead_coverage_ok(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select assigned_leads >= 2 from v_lead_coverage where client_id = p_client
$$;

-- ---------- S3. 重大案件の初期分類（7区分）。申し立てとして扱う ----------
create table case_category_defs (
  code text primary key, label_ja text not null, description text not null, active boolean not null default true
);
insert into case_category_defs(code, label_ja, description) values
 ('factual_dispute','事実関係の争い','提供内容・対応・出来事についての主張が、店舗側の認識と食い違う、または確認が必要'),
 ('money_contract','金銭・契約上の問題','返金・料金・請求・契約・予約・キャンセル等に関する申し立て'),
 ('safety_accident_hygiene','安全・事故・衛生','怪我・健康被害・食中毒・異物混入・衛生状態・設備の安全に関する申し立て'),
 ('legal','法的問題','訴訟・弁護士・行政・消費者窓口への言及、法令違反の指摘、権利侵害（著作権・名誉毀損の主張など）'),
 ('privacy','個人情報','個人情報の取扱い・漏えい・第三者の情報の記載、本人・第三者が特定できる記載'),
 ('discrimination_harassment','差別・ハラスメント','差別的な対応・発言、ハラスメントの申し立て（顧客・従業員のいずれに関するものも含む）'),
 ('crime_fraud_allegation','犯罪・不正の申し立て','犯罪行為・詐欺・不正表示・不正の指摘や、それらの示唆');
alter table case_classifications
  add column treated_as_allegation boolean not null default true check (treated_as_allegation);   -- 確定した事実としては扱わない（確認が必要な申し立て）
alter table case_classifications drop constraint case_classifications_method_check;
alter table case_classifications add constraint case_classifications_method_check check (method in ('pending','rule','ai','staff','quality_review'));
alter table case_classifications drop constraint chk_staff_reason;
alter table case_classifications add constraint chk_staff_reason check (method not in ('staff','quality_review') or coalesce(btrim(reason),'') <> '');
create or replace function check_categories() returns trigger language plpgsql as $$
begin
  if exists (select 1 from unnest(new.categories) c where not exists (select 1 from case_category_defs d where d.code = c and d.active))
  then raise exception 'unknown category'; end if;
  return new;
end $$;
create trigger trg_check_categories before insert on case_classifications for each row execute function check_categories();
-- 分類の置き換え（guard_classification）：pending（分類待ちの仮の状態）からは、規則・AI・人が判定を入れられる。
--   確定した重大案件（rule/ai/staff）を通常に下げるのは、品質責任者（classify_lower）のみ・理由必須。不確実な判定は通常にできない
create or replace function guard_classification() returns trigger language plpgsql security definer set search_path = public as $$
declare prev case_classifications;
begin
  select * into prev from case_classifications where review_revision_id = new.review_revision_id order by created_at desc, id desc limit 1;
  if new.class = 'normal' and new.uncertain then raise exception 'uncertain classification cannot be normal'; end if;
  if prev.class = 'sensitive' and prev.method <> 'pending' and new.class = 'normal'
     and not (has_cap('classify_lower') and new.method in ('staff','quality_review')) then
    raise exception 'lowering to normal requires a quality lead with a reason';
  end if;
  return new;
end $$;
-- 返信の作成時に、分類待ちの仮の行（sensitive・uncertain・method='pending'）を自動で追加する（[骨格] after insert on reply_drafts）。
--   分類できなかった口コミは、重大案件として品質責任者確認に回る（下の自動起票）
create or replace function open_case_for_sensitive() returns trigger language plpgsql security definer set search_path = public as $$
declare dr reply_drafts;
begin
  if new.method = 'pending' then return null; end if;
  if new.class = 'sensitive' or new.uncertain then
    for dr in select * from reply_drafts where review_id = new.review_id and based_on_revision_id = new.review_revision_id
                 and current_status not in ('posted','closed_no_reply','stale_review') loop
      if not exists (select 1 from quality_review_cases q where q.draft_id = dr.id and q.reason_code in ('sensitive_case','classification_uncertain') and
           coalesce((select e.status from quality_review_events e where e.case_id = q.id order by e.created_at desc, e.id desc limit 1),'open') <> 'resolved') then
        insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
          values (dr.client_id, dr.id, case when new.uncertain then 'classification_uncertain' else 'sensitive_case' end, case when new.method = 'ai' then 'ai' else 'rule' end);
      end if;
    end loop;
  end if;
  return null;
end $$;
create trigger trg_open_case_for_sensitive after insert on case_classifications for each row execute function open_case_for_sensitive();

-- ---------- S4. 「統括確認」→「品質責任者確認」（管理者の承認を必須にしない） ----------
alter table escalations rename to quality_review_cases;
alter table escalation_events rename to quality_review_events;
alter table quality_review_events rename column escalation_id to case_id;
alter table quality_review_cases drop constraint escalations_reason_code_check;
alter table quality_review_cases add constraint quality_review_cases_reason_code_check check (reason_code in
  ('sensitive_case','fact_check_needed','ai_undetermined','ai_low_confidence','run_disagreement','checker_conflict','autofix_exhausted',
   'classification_uncertain','fact_unverifiable','staff_raised','policy_gap','other'));
alter table quality_review_events drop constraint escalation_events_status_check, drop constraint escalation_events_resolution_check, drop constraint chk_resolved;
alter table quality_review_events
  add column owner uuid references staff(id),                 -- 一次判断の担当（受付した品質責任者）
  add column policy_content_id uuid,                          -- 対応方針の整理（保管庫）。生成の「確認済み方針」として使う
  add constraint quality_review_events_status_check check (status in ('open','in_review','awaiting_management','resolved','reassigned')),
  add constraint quality_review_events_resolution_check check (resolution in
    ('resume_normal','resume_with_policy','generic_reply_only','customer_confirmation','request_fact_check','no_reply','other')),
  add constraint chk_resolved check (status <> 'resolved' or (resolution is not null and coalesce(btrim(note),'') <> ''));   -- 判断には、種類と理由の記録が必須
-- 判断の効果（[骨格] resolve_quality_review）：
--   resume_normal ＝ 工程に復帰（検査から再開）。resume_with_policy ＝ 対応方針を付けて返信作成へ復帰。generic_reply_only ＝ 事実に触れない返信のみ許可。
--   request_fact_check ＝ 事実確認を開始。customer_confirmation ＝ 確認タスク。no_reply ＝ 終了（closed_no_reply。理由必須）
--   復帰後は、通常どおり検査と品質承認を通る。解決した品質責任者は、その返信の承認者になれない（reply_participants に含める）
create or replace function check_quality_review_event() returns trigger language plpgsql security definer set search_path = public as $$
declare pending boolean;
begin
  if new.status in ('in_review','reassigned') and not has_cap('quality_review_handle') then raise exception 'quality lead only'; end if;
  if new.status = 'resolved' then
    if not has_cap('quality_review_resolve') then raise exception 'quality lead only'; end if;
    -- 管理者への連絡が必要と記録されている場合は、その判断・対応方針の記録が済むまで解決できない（この案件だけが待つ。他の業務は止まらない）
    select exists (select 1 from management_contacts m where m.case_id = new.case_id and coalesce(
        (select e.status from management_contact_events e where e.contact_id = m.id order by e.created_at desc, e.id desc limit 1),'needed') in ('needed','contacted'))
      into pending;
    if pending then raise exception 'management contact is pending: record the decision first'; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_check_escalation_event on quality_review_events;
create trigger trg_check_quality_review_event before insert on quality_review_events for each row execute function check_quality_review_event();

-- 参照している v4 の関数を、新しい名称に置き換え
create or replace function generation_allowed(p_draft uuid, p_for_approval boolean default false) returns boolean
language sql stable security definer set search_path = public as $$
  select
    not exists (select 1 from fact_check_requests r where r.draft_id = p_draft and coalesce(
        (select e.status from fact_check_events e where e.request_id = r.id order by e.created_at desc, e.id desc limit 1), 'open') in ('open','info_provided','unverifiable'))
    and not exists (select 1 from quality_review_cases x where x.draft_id = p_draft and coalesce(
        (select e.status from quality_review_events e where e.case_id = x.id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved')
    and (p_for_approval or exists (select 1 from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
        where c.review_revision_id = d.based_on_revision_id and c.method <> 'pending' and not c.uncertain))
$$;
create or replace function check_fact_check_event() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('cleared','unverifiable') and not has_cap('clear_fact_check') then raise exception 'quality lead only'; end if;
  if new.status = 'unverifiable' then   -- 確認できない場合も、品質責任者確認の対象（一次判断は品質責任者）
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
      select r.client_id, r.draft_id, 'fact_unverifiable', 'rule' from fact_check_requests r where r.id = new.request_id;
  end if;
  return new;
end $$;
create or replace function on_inspection_undetermined() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; d reply_drafts;
begin
  if new.verdict = 'undetermined' then
    select d2.* into d from reply_drafts d2 join reply_versions v on v.draft_id = d2.id where v.id = new.version_id;
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via, source_ref_type, source_ref_id)
      values (d.client_id, d.id, 'ai_undetermined', 'ai', 'inspection', new.id);
    select current_status into cur from reply_drafts where id = d.id;
    if cur = 'inspecting' then
      insert into draft_status_events(client_id, draft_id, from_status, to_status, reason) values (d.client_id, d.id, cur, 'quality_review', 'inspection undetermined');
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;
-- 状態遷移の見直し：品質責任者確認からの復帰は品質責任者のみ（管理者は関与しない）。統括承認の段階は廃止
delete from draft_transitions where to_status = 'awaiting_executive' or from_status = 'awaiting_executive';
update draft_transitions set allowed_actors = '{quality_lead}' where from_status = 'quality_review';
update draft_transitions set allowed_actors = '{quality_lead}' where from_status = 'approved' and to_status = 'closed_no_reply';
update draft_transitions set allowed_actors = '{system,operator,quality_lead,admin}' where to_status = 'quality_review';

-- 管理者への連絡（アプリ内で管理者の承認を必須にしない。連絡と判断を「記録」する）
create table management_contacts (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, case_id uuid not null references quality_review_cases(id),
  reason_code text not null check (reason_code in ('management_judgment_needed','contract_or_money','legal_risk','reputational','policy_gap','other')),
  summary_content_id uuid not null,                          -- 経営判断が必要な理由の整理（保管庫）
  created_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (summary_content_id, client_id) references content_blobs(id, client_id)
);
create table management_contact_events (
  id uuid primary key default gen_random_uuid(),
  contact_id uuid not null references management_contacts(id), client_id uuid not null,
  status text not null check (status in ('needed','contacted','decided','not_needed','acknowledged')),   -- needed＝「管理者への連絡が必要」
  contacted_at timestamptz, channel text check (channel in ('phone','chat','in_person','email','other')),
  contacted_admin uuid references staff(id),                  -- 連絡した管理者（例：主管理者）
  decision_content_id uuid, policy_content_id uuid, decided_at timestamptz,    -- 外部連絡後の判断内容・対応方針
  note text, actor uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now(),
  foreign key (decision_content_id, client_id) references content_blobs(id, client_id),
  foreign key (policy_content_id, client_id) references content_blobs(id, client_id),
  constraint chk_contacted check (status <> 'contacted' or (contacted_at is not null and channel is not null and contacted_admin is not null)),
  constraint chk_decided check (status <> 'decided' or (decision_content_id is not null and policy_content_id is not null and decided_at is not null and contacted_admin is not null)),
  constraint chk_not_needed check (status <> 'not_needed' or coalesce(btrim(note),'') <> '')
);
create or replace function check_management_event() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status in ('needed','contacted','not_needed') and not has_cap('contact_admin') then raise exception 'quality lead only'; end if;
  if new.status = 'decided' and not has_cap('record_management_decision') then raise exception 'not allowed'; end if;
  if new.status = 'acknowledged' and not has_cap('ack_management_record') then raise exception 'admin only'; end if;
  if new.contacted_admin is not null and (select role from staff where id = new.contacted_admin) <> 'admin' then raise exception 'contacted person must be an admin'; end if;
  -- 注：連絡が口頭等でアプリの外で行われた場合、記録は記録者の申告である。管理者が acknowledged を付けると、記録の裏付けになる（付けなくても、業務は止まらない）
  return new;
end $$;
create trigger trg_check_management_event before insert on management_contact_events for each row execute function check_management_event();
create or replace view v_management_pending as   -- 管理者への連絡が必要・判断待ちの案件（管理者のダッシュボード。承認の要求ではなく、情報の提示）
  select m.id as contact_id, m.client_id, m.case_id, m.created_at,
         coalesce((select e.status from management_contact_events e where e.contact_id = m.id order by e.created_at desc, e.id desc limit 1), 'needed') as status
  from management_contacts m;

-- ---------- S5. 承認（置き換え）：管理者の統括承認を廃止。品質責任者が、自己承認なしで承認 ----------
alter table approvals drop constraint approvals_step_check;
alter table approvals add constraint approvals_step_check check (step = 'quality');
create or replace function required_steps(p_draft uuid) returns text[] language sql immutable as $$ select array['quality'] $$;
-- 返信の関与者：担当者、手動版の作成者、人が実行した検査依頼の実行者、
--   ＋品質責任者確認の判断者、事実確認の完了判断者（重大案件の返信は、確認した人と承認する人が別になる）
-- （戻り値の型は v4 と同じ（staff_id, role）のため、削除せずに置き換える。v_approval_queue が依存しているため）
create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s where s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind in ('manual','posted_actual')
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting'
    union select e.actor from quality_review_events e join quality_review_cases c on c.id = e.case_id where c.draft_id = p_draft and e.status in ('in_review','resolved')
    union select e.actor from fact_check_events e join fact_check_requests r on r.id = e.request_id where r.draft_id = p_draft and e.status in ('cleared','unverifiable'))
$$;
create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid; d reply_drafts; rev review_revisions;
begin
  if new.decision = 'rejected' then
    if not has_cap('reject_reply') then raise exception 'not allowed'; end if;
    if coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
    return new;
  end if;
  if not has_cap('approve_reply_quality') then raise exception 'quality lead only (admins do not approve replies)'; end if;
  select * into d from reply_drafts where id = new.draft_id;
  select id into latest from reply_versions where draft_id = new.draft_id order by version_no desc limit 1;
  if latest is distinct from new.version_id then raise exception 'only the latest version can be approved'; end if;
  if not exists (select 1 from (select verdict, has_critical from inspections where version_id = new.version_id order by created_at desc limit 1) q
                 where q.verdict = 'pass' and not q.has_critical) then raise exception 'latest inspection must be pass'; end if;
  select r.* into rev from review_revisions r where r.id = current_revision_id(d.review_id);
  if rev.id is distinct from d.based_on_revision_id or rev.state <> 'active' then raise exception 'review changed; approval is stopped'; end if;
  if not generation_allowed(new.draft_id, true) then raise exception 'open fact-check or quality review'; end if;
  if exists (select 1 from reply_participants(new.draft_id) p where p.staff_id = auth.uid()) then raise exception 'self-approval is not allowed'; end if;
  return new;
end $$;
create or replace function after_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status;
begin
  perform set_config('app.actor', 'system', true);
  select current_status into cur from reply_drafts where id = new.draft_id;
  insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason)
    values (new.client_id, new.draft_id, cur, case when new.decision = 'rejected' then 'rejected' else 'approved' end, new.decided_by, new.reason);
  perform set_config('app.actor', '', true);
  return new;
end $$;
-- 重大案件の返信：①案件が品質責任者確認で一次判断（担当 A）→ ②返信作成・検査 → ③品質承認は、A 以外の品質責任者（B）。品質責任者が2名以上いることが前提

-- ---------- S6. 投稿文の相違：意味・対応方針の変更は再承認 ----------
alter table reply_drafts
  add column purpose text not null default 'reply' check (purpose in ('reply','post_correction')),
  add column corrects_attempt_id uuid references post_attempts(id);      -- 実際の投稿文を再承認するための返信（purpose='post_correction'）
create table post_diff_reviews (   -- 内容の相違（diff_class='content'）の判断。判断されるまでは、意味が変わったものとして扱う（安全側）
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null, attempt_id uuid not null references post_attempts(id), event_id uuid not null references post_attempt_events(id),
  outcome text not null check (outcome in ('meaning_unchanged','meaning_or_policy_changed')),
  rationale text not null check (btrim(rationale) <> ''),
  judged_by uuid not null default auth.uid() references staff(id), created_at timestamptz not null default now()
);
create or replace function check_post_diff_review() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not has_cap('quality_review_handle') then raise exception 'quality lead only'; end if;
  if new.judged_by = (select initiated_by from post_attempts where id = new.attempt_id) then raise exception 'the poster cannot judge their own posting'; end if;
  return new;
end $$;
create trigger trg_check_post_diff_review before insert on post_diff_reviews for each row execute function check_post_diff_review();
-- 運用：
--   一致 → 通常。書式のみ → 警告表示（記録）。内容の相違 → 事案（posted_text_diverged）を自動起票し、品質責任者が post_diff_reviews で判断
--   meaning_unchanged（軽微な言い換え。意味・対応方針は同じ）→ 記録して終了。meaning_or_policy_changed → 実際の投稿文を新しい版（kind='posted_actual'）として
--     post_correction の返信に登録し、通常の検査・品質承認（投稿者以外の品質責任者）を通す。承認＝再承認（事後承認）。却下＝承認済みの文章での更新投稿（kind='update'）
--   未判断・未解決の間は、同じ口コミへの新規の投稿・更新を create_post_attempt が拒否する（v4 の条件に追加）

-- ---------- S7. 法務確認（実データによる本番運用開始の必須条件） ----------
create table legal_review_items (
  code text primary key, label_ja text not null, scope text not null check (scope in ('platform','client','ai_service'))
);
insert into legal_review_items(code, label_ja, scope) values
 ('review_data_handling',        '口コミデータの取得・保存・削除','platform'),
 ('client_contract_purpose',     '顧客との契約上の利用目的','client'),
 ('external_ai_transmission',    '外部AIへの情報送信','platform'),
 ('ai_vendor_terms',             'AI事業者のデータ処理条件','ai_service'),
 ('data_region_subprocessors',   'データ保存地域・再委託先','ai_service'),
 ('backup_retention_deletion',   'バックアップの保存・削除','platform'),
 ('erasure_request_handling',    '個人情報の削除要請','platform'),
 ('audit_history_retention',     '業務・監査履歴の保存期間','platform');
create table legal_reviews (   -- 外部の法務担当・顧問による確認の結果の記録（追記。意見書等の参照つき）
  id uuid primary key default gen_random_uuid(),
  item_code text not null references legal_review_items(code),
  client_id uuid references clients(id), ai_service_id uuid references ai_services(id),
  reviewer_name text not null,                                     -- 確認した法務担当・顧問の氏名・所属（スタッフではない）
  outcome text not null check (outcome in ('confirmed','confirmed_with_conditions','not_confirmed')),
  conditions text, evidence_ref text not null,                     -- 意見書・メール等の参照
  reviewed_on date not null, valid_until date not null,
  recorded_by uuid not null default auth.uid() references staff(id), admin_request_id uuid, created_at timestamptz not null default now(),
  constraint chk_conditions check (outcome <> 'confirmed_with_conditions' or coalesce(btrim(conditions),'') <> '')
);
create or replace function legal_gate_missing(p_client uuid) returns table(item_code text, ai_service_id uuid)
language sql stable security definer set search_path = public as $$
  select i.code, null::uuid from legal_review_items i
   where i.scope = 'platform' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.client_id is null and r.ai_service_id is null
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date
            and not exists (select 1 from legal_reviews r2 where r2.item_code = r.item_code and r2.client_id is null and r2.ai_service_id is null and r2.created_at > r.created_at and r2.outcome = 'not_confirmed'))
  union all
  select i.code, null::uuid from legal_review_items i
   where i.scope = 'client' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.client_id = p_client
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date)
  union all
  select i.code, s.id from legal_review_items i cross join (select distinct m.service_id as id from ai_models m where m.status = 'approved') s
   where i.scope = 'ai_service' and not exists (select 1 from legal_reviews r where r.item_code = i.code and r.ai_service_id = s.id
            and r.outcome in ('confirmed','confirmed_with_conditions') and r.valid_until >= current_date)
$$;
create or replace function legal_gate_ok(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from legal_gate_missing(p_client))
$$;
-- 本番モードへの切替（顧客単位。二者承認）：条件のすべてを満たさないと拒否
create or replace function set_client_production_mode(p_client uuid, p_request uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if not has_cap('admin_request') then raise exception 'admin only'; end if;
  if not exists (select 1 from admin_request_events e where e.request_id = p_request and e.status = 'approved') then raise exception 'two-person approval required'; end if;
  if not exists (select 1 from system_state_events where event = 'operational_declared') then raise exception 'system is not operational'; end if;
  if not legal_gate_ok(p_client) then raise exception 'legal review is not complete (see legal_gate_missing)'; end if;       -- 法務確認が必須条件
  if not lead_coverage_ok(p_client) then raise exception 'at least two quality leads must be assigned to this client'; end if;
  if not exists (select 1 from client_ai_consents c where c.client_id = p_client and c.valid_until >= current_date) then raise exception 'client consent missing'; end if;
  if not exists (select 1 from ai_models m join ai_service_reviews r on r.service_id = m.service_id and r.tier = 'production' and r.status = 'approved' and r.valid_until >= current_date
                  where m.status = 'approved') then raise exception 'no production-approved ai model'; end if;
  perform set_config('app.client_mode_change', 'on', true);
  update clients set data_mode = 'production' where id = p_client;
end $$;
-- clients.data_mode の直接更新は、この関数以外から拒否する（[骨格] before update trigger：current_setting('app.client_mode_change') を確認）
-- begin_ai_call（v4）の実データの分岐に追加：if not legal_gate_ok(p_client) then raise exception 'legal review lapsed'; end if;
--   ＝ 法務確認の有効期限が切れた場合・not_confirmed が記録された場合は、実データのAI送信が止まる（通知 legal_gate_lapsed）
-- 架空・匿名化データによる開発・検証は、法務確認の前から可能（data_mode='test'、評価区分のAIサービス。実データは送れない）
-- check_model_status（v4）の production 区分の承認に追加：ai_vendor_terms・data_region_subprocessors の法務確認（当該サービス）が有効であること

-- ---------- S8. 匿名化事例の審査（再特定の防止） ----------
create table anonymization_reviews (
  id uuid primary key default gen_random_uuid(),
  source_client_id uuid not null references clients(id),    -- 元の顧客（その顧客の削除要請・保持期限の対象に連動させるため）
  prepared_by uuid not null references staff(id), reviewed_by uuid not null references staff(id),
  checklist jsonb not null,     -- 下記の全項目が true
  reidentification_risk text not null check (reidentification_risk in ('low','medium','high')),
  residual_note text, created_at timestamptz not null default now(),
  constraint chk_two_person check (prepared_by <> reviewed_by),
  constraint chk_low_risk check (reidentification_risk = 'low'),
  constraint chk_checklist check (
    coalesce((checklist->>'direct_identifiers_removed')::boolean,false) and coalesce((checklist->>'store_brand_facility_removed')::boolean,false)
    and coalesce((checklist->>'region_generalized')::boolean,false) and coalesce((checklist->>'landmarks_generalized')::boolean,false)
    and coalesce((checklist->>'dates_amounts_generalized')::boolean,false) and coalesce((checklist->>'staff_names_removed')::boolean,false)
    and coalesce((checklist->>'unique_episode_abstracted')::boolean,false) and coalesce((checklist->>'rare_items_generalized')::boolean,false)
    and coalesce((checklist->>'web_search_test_done')::boolean,false) and coalesce((checklist->>'second_person_review_done')::boolean,false))
);
-- 点検項目：氏名等の直接の識別子／店名・ブランド・施設名／地域（市区町村より広い区分へ）／ランドマーク・最寄り駅等／日付・金額・席番号等（相対化・丸め）／
--           従業員の名前・特徴／固有のエピソード（その口コミだけで本人・店舗が分かる出来事の抽象化または除外）／珍しい商品・メニュー名／
--           固有の語句の Web 検索で元の口コミに辿り着けないこと（検索テスト）／作成者とは別の者による確認
alter table dataset_cases add column anonymization_review_id uuid references anonymization_reviews(id), add column source_client_id uuid references clients(id);
create or replace function guard_case() returns trigger language plpgsql security definer set search_path = public as $$
declare st text; dc uuid;
begin
  select status, client_id into st, dc from dataset_versions where id = new.dataset_version_id;
  if st <> 'draft' then raise exception 'dataset is frozen'; end if;
  if new.client_id is null and new.store_id is not null then raise exception 'platform case cannot reference a store'; end if;
  if new.origin = 'real_anonymized' and (new.anonymization_review_id is null or new.source_client_id is null) then raise exception 'anonymization review required'; end if;
  -- 匿名化していない実データ由来のケースは、本番モードの顧客のデータセットにのみ入れられる
  if new.origin in ('real_approved','real_edited','real_failure') and (select data_mode from clients where id = new.client_id) is distinct from 'production'
  then raise exception 'non-anonymized real data is not allowed in test mode'; end if;
  return new;
end $$;
-- 匿名化事例は、元の顧客から削除要請を受けた場合、または保持期限が来た場合、source_client_id によって特定し、除外・削除の対象とする
--   （再特定の恐れがある派生データを、元の顧客の権利に連動させるため）
-- 今回いただく事例（Geminiスキルの事例）は、この審査を経た匿名化事例のみ。審査前の事例は、評価・開発に使わない

-- ---------- S9. 追記専用・RLS・監査の追加 ----------
do $$
declare t text;
begin
  foreach t in array array['staff_availability','queue_claims','queue_claim_releases','handover_requests','handover_item_notes','management_contacts',
      'management_contact_events','post_diff_reviews','legal_reviews','anonymization_reviews','notification_outbox']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
  foreach t in array array['management_contact_events','post_diff_reviews','legal_reviews','quality_review_events','handover_requests','anonymization_reviews']
  loop execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t); end loop;
  foreach t in array array['case_category_defs','legal_review_items','business_hours','business_holidays']
  loop execute format('alter table %I enable row level security', t); end loop;
end $$;
-- notification_outbox の sent_at は、送信ジョブのみが更新する例外（追記専用の対象外にする場合は、送信記録を別テーブルにする）

create policy p_avail on staff_availability for select to authenticated using (has_cap('handover_manage') or has_cap('staff_manage') or staff_id = auth.uid());
create policy p_claims on queue_claims for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
create policy p_claimr on queue_claim_releases for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
create policy p_hand on handover_requests for select to authenticated using (has_cap('handover_manage') or has_cap('staff_manage'));
create policy p_handn on handover_item_notes for select to authenticated using (has_cap('quality_review_handle') and app_can_access(client_id));
create policy p_mc on management_contacts for select to authenticated using (app_can_access(client_id) and (has_cap('contact_admin') or has_cap('ack_management_record')));
create policy p_mce on management_contact_events for select to authenticated using (app_can_access(client_id) and (has_cap('contact_admin') or has_cap('ack_management_record')));
create policy p_pdr on post_diff_reviews for select to authenticated using (app_can_access(client_id) and has_cap('quality_review_handle'));
create policy p_legal on legal_reviews for select to authenticated using (has_cap('legal_review_record') or has_cap('admin_request'));
create policy p_legali on legal_review_items for select to authenticated using (true);
create policy p_anon on anonymization_reviews for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
create policy p_cat on case_category_defs for select to authenticated using (true);
create policy p_bh on business_hours for select to authenticated using (true);
create policy p_bhd on business_holidays for select to authenticated using (true);
create policy p_notif on notification_outbox for select to authenticated using (target_staff = auth.uid() or target_role = app_role());
-- v4 の p_esc / p_esce は、quality_review_cases / quality_review_events に引き継がれる（名称変更に伴い、ポリシー名を p_qrc / p_qre に付け替える）
