-- =====================================================================
-- MEO口コミ返信アプリ DDL案 v5.1（v5 への差分パッチ。適用順：v2 → v3 → v4 → v5 → v5.1）
-- 状態：設計資料。【未実行・構文未検証】。SQLの実行・DB構築は、別途承認を得た使い捨て検証環境でのみ行う
-- 変更：①品質責任者の兼任・配置状況・2名未満の警告と制限 ②営業時間の計算と遅延の判定 ③管理者への連絡の記録（Chatwork等）と未完了の一覧
--       ④匿名化事例の記録項目と、削除要請に連動した特定・除外
-- =====================================================================

-- ---------- T1. 品質責任者の兼任・配置状況・警告と制限 ----------
-- 兼任：品質責任者は、複数の顧客の担当になれる（staff_assignments は、スタッフ×顧客の多対多）。専任は不要
-- 「互いに独立して承認できる2名」：別の人物であること（person_ref の一意性で保証）。返信ごとの独立性（関与者でないこと）は、承認時に検査される
drop view if exists v_lead_coverage;   -- 列が増えるため、置き換えではなく再作成
create or replace view v_lead_coverage as   -- v5 の置き換え：人物（person_ref）単位で数える
  select c.id as client_id, c.name as client_name, c.data_mode,
         (select count(distinct s.person_ref) from staff s join staff_assignments a on a.staff_id = s.id
           where s.active and s.role = 'quality_lead' and a.client_id = c.id) as assigned_leads,
         (select count(distinct s.person_ref) from staff s join staff_assignments a on a.staff_id = s.id
           where s.active and s.role = 'quality_lead' and a.client_id = c.id and is_available(s.id)) as available_leads
  from clients c;
create or replace function lead_coverage_level(p_client uuid) returns text language sql stable security definer set search_path = public as $$
  select case when assigned_leads < 2 then 'insufficient'      -- 配置不足
              when available_leads = 0 then 'restricted'       -- 全員不在：制限
              when available_leads = 1 then 'caution'          -- 1名のみ稼働：注意
              else 'ok' end
  from v_lead_coverage where client_id = p_client
$$;
create or replace function lead_coverage_ok(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select assigned_leads >= 2 from v_lead_coverage where client_id = p_client
$$;
-- 警告と制限（本番モードの顧客に適用。テストモードの顧客は表示のみ）
--   ok            ：担当2名以上かつ稼働2名以上。通常
--   caution       ：稼働が1名（他は不在）。管理画面に警告。重大案件は、一次判断者と承認者が同一人物になれないため、もう1名の復帰まで承認待ちになる旨を表示
--   restricted    ：稼働が0名。警告（警報）＋新規の返信生成を停止（承認できる人がいない状態で滞留を増やさない）。口コミの登録・事実確認・投稿の記録・削除要請の対応は継続
--   insufficient  ：担当が2名未満（配置不足）。本番モードへの切替は不可。本番モードの顧客では、担当の解除・品質責任者の無効化・降格を、DBが拒否（下）
create or replace function check_client_lead_floor() returns trigger language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  for c in
    select distinct cl.id from clients cl
    where cl.data_mode = 'production' and (
         (tg_table_name = 'staff_assignments' and cl.id = coalesce(old.client_id, new.client_id))
      or (tg_table_name = 'staff' and exists (select 1 from staff_assignments a where a.staff_id = coalesce(new.id, old.id) and a.client_id = cl.id)))
  loop
    if (select assigned_leads from v_lead_coverage where client_id = c) < 2 then
      raise exception 'production client % must keep at least two quality leads assigned', c;
    end if;
  end loop;
  return null;
end $$;
create constraint trigger trg_lead_floor_assign after update or delete on staff_assignments
  deferrable initially deferred for each row execute function check_client_lead_floor();
create constraint trigger trg_lead_floor_staff after update on staff
  deferrable initially deferred for each row execute function check_client_lead_floor();
-- 差し替えの手順：新しい担当を追加し、その後に古い担当を外す（同一トランザクション内で、終了時に2名以上であればよい）
create table client_restriction_events (   -- 配置不足・全員不在による制限の記録（追記）。システムが記録する
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references clients(id), status text not null check (status in ('restricted','lifted')),
  reason text not null check (reason in ('no_available_lead','insufficient_leads','manual')), created_at timestamptz not null default now()
);
create or replace function generation_allowed(p_draft uuid, p_for_approval boolean default false) returns boolean   -- v5 の置き換え
language sql stable security definer set search_path = public as $$
  select
    not exists (select 1 from fact_check_requests r where r.draft_id = p_draft and coalesce(
        (select e.status from fact_check_events e where e.request_id = r.id order by e.created_at desc, e.id desc limit 1), 'open') in ('open','info_provided','unverifiable'))
    and not exists (select 1 from quality_review_cases x where x.draft_id = p_draft and coalesce(
        (select e.status from quality_review_events e where e.case_id = x.id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved')
    and (p_for_approval or exists (select 1 from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
        where c.review_revision_id = d.based_on_revision_id and c.method <> 'pending' and not c.uncertain))
    and (p_for_approval or coalesce((select case when cl.data_mode = 'production' then lead_coverage_level(cl.id) in ('ok','caution') else true end
        from clients cl join reply_drafts d on d.client_id = cl.id where d.id = p_draft), true))
$$;

-- ---------- T2. 営業時間の計算と、遅延の判定 ----------
-- 営業時間（business_hours）と休日（business_holidays）に含まれない時間は、計算から除外する。タイムゾーンは Asia/Tokyo
-- 初期の営業時間（案。管理者が設定）：月〜金 9:00〜18:00。休日：土日、祝日、年末年始（business_holidays に登録）
create or replace function business_minutes(p_from timestamptz, p_to timestamptz) returns numeric
language sql stable as $$
  select coalesce(sum(greatest(0, extract(epoch from (least(p_to, d.close_at) - greatest(p_from, d.open_at))) / 60)), 0)
  from (
    select ((g.day + b.opens) at time zone 'Asia/Tokyo') as open_at, ((g.day + b.closes) at time zone 'Asia/Tokyo') as close_at
    from generate_series(date_trunc('day', p_from at time zone 'Asia/Tokyo'), date_trunc('day', p_to at time zone 'Asia/Tokyo'), interval '1 day') as g(day)
    join business_hours b on b.weekday = extract(dow from g.day)::smallint
    where not exists (select 1 from business_holidays h where h.day = g.day::date)
  ) d
$$;
-- 初期設定（policy。管理者の二者承認で変更）：
--   sla.quality_review_hours = 4   品質責任者確認の目標（営業時間）
--   sla.approval_hours       = 8   返信承認の目標（営業時間）
--   sla.long_wait_hours      = 24  長時間未処理の警告（営業時間。承認・品質責任者確認の両方）
-- 判定：経過 ＜ 目標 → ok／目標以上 ＜ 24時間 → over_target（警告）／24時間以上 → long_wait（長時間未処理の警告）
create or replace view v_quality_review_queue as
  select c.id as case_id, c.client_id, c.draft_id, c.reason_code, c.created_at, s.status,
         business_minutes(c.created_at, now()) as elapsed_business_min,
         case when s.status = 'awaiting_management' then 'waiting_management'     -- 管理者への連絡の判断待ち：別枠で表示（遅延の警告から除外）
              when business_minutes(c.created_at, now()) >= ((policy('sla.long_wait_hours'))::numeric * 60) then 'long_wait'
              when business_minutes(c.created_at, now()) >= ((policy('sla.quality_review_hours'))::numeric * 60) then 'over_target'
              else 'ok' end as sla_level
  from quality_review_cases c
  join lateral (select coalesce((select e.status from quality_review_events e where e.case_id = c.id order by e.created_at desc, e.id desc limit 1), 'open') as status) s on true
  where s.status <> 'resolved';
drop view if exists v_approval_queue;
create or replace view v_approval_queue as
  select d.id as draft_id, d.client_id, d.store_id, current_case_class(d.id) as case_class, w.waiting_since,
         business_minutes(w.waiting_since, now()) as elapsed_business_min,
         case when business_minutes(w.waiting_since, now()) >= ((policy('sla.long_wait_hours'))::numeric * 60) then 'long_wait'
              when business_minutes(w.waiting_since, now()) >= ((policy('sla.approval_hours'))::numeric * 60) then 'over_target'
              else 'ok' end as sla_level,
         (select count(distinct s.person_ref) from staff s
           where s.active and s.role = 'quality_lead' and is_available(s.id)
             and exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = d.client_id)
             and not exists (select 1 from reply_participants(d.id) p where p.staff_id = s.id)) as eligible_leads,
         (select c.staff_id from queue_claims c where c.ref_type = 'approval' and c.ref_id = d.id and c.expires_at > now()
            and not exists (select 1 from queue_claim_releases r where r.claim_id = c.id) order by c.claimed_at desc limit 1) as claimed_by
  from reply_drafts d
  join lateral (select max(e.created_at) as waiting_since from draft_status_events e where e.draft_id = d.id and e.to_status = 'awaiting_approval') w on true
  where d.current_status = 'awaiting_approval';
-- 個人別の処理件数・速度・順位は、どのビューにも含めない（業務改善のみの方針）

-- ---------- T3. 管理者への連絡（アプリ外：電話・Chatwork 等）の記録と、未完了の一覧 ----------
alter table management_contact_events drop constraint management_contact_events_channel_check;
alter table management_contact_events add constraint management_contact_events_channel_check
  check (channel in ('phone','chatwork','in_person','email','other')),
  add column external_ref text;       -- 外部の連絡の参照（例：Chatwork のルーム名・メッセージの日時。顧客名・個人情報を含めない）
-- 記録するもの：連絡が必要になった理由（management_contacts.reason_code＋summary）／状態（needed/contacted/decided/not_needed/acknowledged）／
--              連絡済みの記録（日時・手段・連絡した管理者）／管理者からの判断内容・対応方針／案件の完了状況（下のビュー）
create or replace view v_management_open as   -- 未完了の案件の一覧（管理者・品質責任者が確認）
  select m.id as contact_id, m.client_id, st.name as store_name, m.case_id, qc.draft_id, m.reason_code, m.created_at,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status = 'contacted') as contacted,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status in ('decided','not_needed')) as has_decision,
         exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status = 'acknowledged') as acknowledged,
         coalesce((select e.status from quality_review_events e where e.case_id = m.case_id order by e.created_at desc, e.id desc limit 1), 'open') as case_status,
         d.current_status as draft_status,
         business_minutes(m.created_at, now()) as elapsed_business_min
  from management_contacts m
  join quality_review_cases qc on qc.id = m.case_id
  join reply_drafts d on d.id = qc.draft_id
  join stores st on st.id = d.store_id
  where not exists (select 1 from management_contact_events e where e.contact_id = m.id and e.status in ('decided','not_needed'))   -- 判断が未記録
     or coalesce((select e.status from quality_review_events e where e.case_id = m.case_id order by e.created_at desc, e.id desc limit 1), 'open') <> 'resolved'   -- 案件が未解決
     or d.current_status not in ('posted','closed_no_reply','stale_review');                                                                              -- 返信が未完了
-- 「完了」＝判断（または連絡不要）が記録され、品質責任者確認が解決し、返信が終端状態（投稿済み・返信しない決定・口コミの変更による終了）になったもの

-- ---------- T4. 匿名化事例の記録項目と、削除要請に連動した特定・除外 ----------
alter table anonymization_reviews
  add column prepared_on date not null default current_date,       -- 作成日
  add column reviewed_on date not null default current_date;       -- 確認日
-- 記録：作成者（prepared_by）・確認者（reviewed_by。作成者と別のスタッフ。DBが強制）・確認日・再特定リスクの評価結果（low のみ使用可）・残余リスクの注記
-- 系譜：匿名化事例から、元の口コミ・顧客をたどれる（IDのみ。削除要請に対応するため）。匿名性との両立のため、系譜は管理者・品質責任者のみ閲覧
alter table dataset_cases add column source_review_id uuid references reviews(id);
create table dataset_case_withdrawals (   -- 削除要請・保持期限による除外の記録（追記）。除外されたケースは、以後のテストの対象にならない
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references dataset_cases(id), erasure_request_id uuid references erasure_requests(id),
  reason text not null check (reason in ('erasure_request','retention_expired','anonymization_failed','manual')),
  created_at timestamptz not null default now()
);
create table dataset_integrity_events (   -- データセット版の状態（除外により、網羅性が崩れたことなど）
  id uuid primary key default gen_random_uuid(),
  dataset_version_id uuid not null references dataset_versions(id), event text not null check (event in ('degraded','replaced')),
  detail text, created_at timestamptz not null default now()
);
create or replace function on_case_withdrawn() returns trigger language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  select dataset_version_id into v from dataset_cases where id = new.case_id;
  insert into dataset_integrity_events(dataset_version_id, event, detail) values (v, 'degraded', 'case withdrawn: ' || new.reason);
  return new;
end $$;
create trigger trg_on_case_withdrawn after insert on dataset_case_withdrawals for each row execute function on_case_withdrawn();
-- 回帰テスト（finalize_regression_run）：除外されたケースは集計から除く。除外により R0（網羅性）を満たさなくなった版は、新しい版が有効化されるまで、
--   ルール・パイプラインの適用の根拠にできない（apply_rule_version が、有効データセットの完全性を確認する）
-- 削除要請の対象の収集（collect_blob_ids の拡張）：対象の口コミ（erasure_targets）から、
--   ①dataset_cases.source_review_id が一致するケース ②そのケースの dataset_text の保管庫 ③そのケースを引用する candidate_evidence の要約 を特定し、
--   erase なら保管庫の本文を消去し dataset_case_withdrawals に記録、anonymize なら再審査済みの本文に置換
-- 顧客単位（source_client_id）の削除・保持期限でも同様に、その顧客由来の匿名化事例をすべて特定して除外する
create or replace view v_anonymized_lineage as   -- 削除要請の影響範囲の確認用（品質責任者・管理者のみ）
  select c.id as case_id, c.dataset_version_id, c.source_client_id, c.source_review_id, a.prepared_by, a.reviewed_by, a.reviewed_on, a.reidentification_risk,
         exists (select 1 from dataset_case_withdrawals w where w.case_id = c.id) as withdrawn
  from dataset_cases c left join anonymization_reviews a on a.id = c.anonymization_review_id
  where c.origin = 'real_anonymized';
-- 残る記録：回帰テストの結果（合否・件数のみ。本文を持たない）、検査の入力のダイジェスト（鍵つきHMAC。削除後は再現不可）。
-- 残らないもの：匿名化事例の本文。ただし、外部のAI事業者に送信済みの分は、事業者側の保持条件に従う（外部タスクとして追跡）

-- ---------- T5. 追記専用・RLS ----------
do $$
declare t text;
begin
  foreach t in array array['client_restriction_events','dataset_case_withdrawals','dataset_integrity_events']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
create policy p_cre on client_restriction_events for select to authenticated using (has_cap('quality_review_handle') or has_cap('admin_request'));
create policy p_dcw on dataset_case_withdrawals for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
create policy p_die on dataset_integrity_events for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));

-- =====================================================================
-- v5.1 追補（2026-12-11 の経営判断：営業日カレンダー、不在の代理登録、品質責任者0名時の承認・公開の停止、未完了案件の経過日数）
-- ＋ 静的点検で見つけた不具合の修正（ビューの権限、方針の漏れ、コメントのみだった置き換えの実体化）
-- =====================================================================

-- ---------- T6. 営業日カレンダー（顧客ごとの営業時間に拡張できる構造） ----------
-- 初期：標準のカレンダー（client_id が null）のみ。月〜金 9:00〜18:00。祝日・年末年始は business_holidays に登録（営業日カレンダー）
-- 将来：顧客ごとの営業時間・休業日を、client_id つきの行として追加（その顧客に行があれば、それを使い、なければ標準を使う）
alter table business_hours add column client_id uuid references clients(id);
alter table business_holidays drop constraint business_holidays_pkey;
alter table business_holidays add column id uuid primary key default gen_random_uuid(), add column client_id uuid references clients(id);
create unique index ux_business_holidays on business_holidays(day, coalesce(client_id, '00000000-0000-0000-0000-000000000000'::uuid));
create or replace function business_minutes(p_from timestamptz, p_to timestamptz, p_client uuid) returns numeric
language sql stable as $$
  with cal as (select case when exists (select 1 from business_hours where client_id = p_client) then p_client else null::uuid end as cid)
  select coalesce(sum(greatest(0, extract(epoch from (least(p_to, d.close_at) - greatest(p_from, d.open_at))) / 60)), 0)
  from cal, lateral (
    select ((g.day + b.opens) at time zone 'Asia/Tokyo') as open_at, ((g.day + b.closes) at time zone 'Asia/Tokyo') as close_at
    from generate_series(date_trunc('day', p_from at time zone 'Asia/Tokyo'), date_trunc('day', p_to at time zone 'Asia/Tokyo'), interval '1 day') as g(day)
    join business_hours b on b.weekday = extract(dow from g.day)::smallint and b.client_id is not distinct from cal.cid
    where not exists (select 1 from business_holidays h where h.day = g.day::date and h.client_id is not distinct from
            (case when exists (select 1 from business_holidays where client_id = p_client) then p_client else null::uuid end))
  ) d
$$;
create or replace function business_minutes(p_from timestamptz, p_to timestamptz) returns numeric
language sql stable as $$ select business_minutes(p_from, p_to, null::uuid) $$;   -- 標準のカレンダー（既存のビューはこちらを使う）
-- 顧客ごとのカレンダーを使う段階で、ビューの business_minutes(…, now()) に client_id を渡す形へ切り替える（ビューの再作成）

-- ---------- T7. 管理者判断待ち：別枠表示＋未完了案件の経過日数・件数 ----------
create or replace view v_management_open_summary as
  select client_id,
         count(*) as open_count,
         count(*) filter (where not has_decision) as awaiting_decision_count,
         max(extract(day from now() - created_at))::int as oldest_days,
         count(*) filter (where now() - created_at >= interval '3 days') as over_3_days,
         count(*) filter (where now() - created_at >= interval '7 days') as over_7_days
  from v_management_open group by client_id;
-- v_management_open には、暦日の経過日数も出す（営業時間ベースの elapsed_business_min と併記）：
create or replace view v_management_open_days as
  select o.*, extract(day from now() - o.created_at)::int as elapsed_days from v_management_open o;
-- 管理者判断待ちは、品質責任者確認の遅延警告（v_quality_review_queue.sla_level）からは除外し（waiting_management）、
-- この一覧で、件数・最古の経過日数・3日／7日超過の件数を確認する（承認の要求ではなく、情報の表示）

-- ---------- T8. 不在登録：本人が基本、管理者による代理登録も可。登録者と対象者を区別して保存 ----------
alter table staff_availability add column registered_by_proxy boolean not null default false;
create or replace function check_availability() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.set_by is distinct from auth.uid() and current_actor_kind() <> 'system' then raise exception 'set_by must be the caller'; end if;
  if new.staff_id = new.set_by then
    new.registered_by_proxy := false;                         -- 本人による登録
  else
    if not has_cap('staff_manage') then raise exception 'only the person or an admin (proxy) can register an absence'; end if;
    new.registered_by_proxy := true;                          -- 管理者による代理登録：登録者（set_by）と対象者（staff_id）を区別して保存
  end if;
  return new;
end $$;
create trigger trg_check_availability before insert on staff_availability for each row execute function check_availability();
create table staff_availability_ends (   -- 早期の復帰（不在の終了）の記録。追記。本人または管理者（代理）
  availability_id uuid primary key references staff_availability(id),
  ended_at timestamptz not null default now(), ended_by uuid not null default auth.uid() references staff(id), proxy boolean not null default false
);
create or replace function is_available(p_staff uuid, p_at timestamptz default now()) returns boolean language sql stable security definer set search_path = public as $$
  select not exists (select 1 from staff_availability a
                      where a.staff_id = p_staff and p_at between a.from_at and a.to_at
                        and not exists (select 1 from staff_availability_ends e where e.availability_id = a.id and e.ended_at <= p_at))
$$;   -- v5 の置き換え：早期の復帰を反映（品質責任者が復帰したら、通常運用に戻る）

-- ---------- T9. 品質責任者が0名（稼働なし）の場合：生成・承認・公開を停止し、復帰で自動的に戻る ----------
create or replace function coverage_blocks(p_client uuid) returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select c.data_mode = 'production' and lead_coverage_level(c.id) in ('restricted','insufficient') from clients c where c.id = p_client), false)
$$;
-- 停止する操作（本番モードの顧客で、稼働する品質責任者が0名、または配置不足のとき）：①新規の返信生成・自動修正（generation_allowed）②返信の承認（下）③投稿の開始（下）
-- 継続できる操作：口コミの登録、事実確認、投稿結果の記録（既に開始した投稿）、削除要請の対応、不在の登録・復帰
-- 復帰：不在の終了（staff_availability_ends）、または不在期間の経過で、稼働が1名以上に戻る → 状態は導出値のため、自動的に注意（caution）または正常へ
create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$   -- v5 の置き換え（0名時の停止を追加）
declare latest uuid; d reply_drafts; rev review_revisions;
begin
  if new.decision = 'rejected' then
    if not has_cap('reject_reply') then raise exception 'not allowed'; end if;
    if coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
    return new;
  end if;
  if not has_cap('approve_reply_quality') then raise exception 'quality lead only (admins do not approve replies)'; end if;
  select * into d from reply_drafts where id = new.draft_id;
  if coverage_blocks(d.client_id) then raise exception 'no available quality lead: approval is stopped until a lead returns'; end if;
  if not is_available(auth.uid()) then raise exception 'approver is registered as absent; end the absence first'; end if;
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
-- 投稿の開始の前提（追加のトリガー。create_post_attempt を書き換えずに、条件を足す）
create or replace function check_post_preconditions() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coverage_blocks(new.client_id) then raise exception 'no available quality lead: posting is stopped'; end if;
  -- 内容の相違が未判断、または「意味・方針が変わった」と判断されて再承認（post_correction の承認）が済んでいない間は、新しい投稿・更新を拒否
  if exists (
    select 1 from post_attempt_events e join post_attempts a on a.id = e.attempt_id
    where a.review_id = new.review_id and e.diff_class = 'content'
      and (not exists (select 1 from post_diff_reviews r where r.event_id = e.id)
           or exists (select 1 from post_diff_reviews r where r.event_id = e.id and r.outcome = 'meaning_or_policy_changed'
                       and not exists (select 1 from reply_drafts c where c.corrects_attempt_id = a.id and c.current_status in ('approved','posted')))))
  then raise exception 'unresolved posted-text difference on this review'; end if;
  return new;
end $$;
create trigger trg_check_post_preconditions before insert on post_attempts for each row execute function check_post_preconditions();

-- ---------- T10. コメントのみだった「置き換え」の実体化（最終の本文） ----------
-- 返信の状態遷移（v2 の本文を置き換え：実行者の判別、承認の確認、投稿済みへの遷移の確認）
create or replace function on_status_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; actor_kind text; ok boolean;
begin
  select current_status into cur from reply_drafts where id = new.draft_id for update;
  if cur is distinct from new.from_status then raise exception 'stale status'; end if;
  actor_kind := current_actor_kind();
  select actor_kind = any(allowed_actors) into ok from draft_transitions where from_status = new.from_status and to_status = new.to_status;
  if not coalesce(ok, false) then raise exception 'transition % -> % is not allowed for %', new.from_status, new.to_status, actor_kind; end if;
  if new.to_status in ('rejected','needs_recheck','closed_no_reply') and coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
  if new.to_status = 'approved' and not all_steps_done(new.draft_id) then raise exception 'approval steps are not complete'; end if;
  if new.to_status = 'posted' and not exists (select 1 from post_attempt_state s join post_attempts a on a.id = s.attempt_id
                                               where a.draft_id = new.draft_id and s.state = 'succeeded') then raise exception 'no successful post'; end if;
  update reply_drafts set current_status = new.to_status where id = new.draft_id;     -- 深さ2のため guard_draft が許可
  return new;
end $$;
-- 管理者の二者承認の記録（v3 の本文を置き換え：能力で判定）
create or replace function check_admin_request_event() returns trigger language plpgsql security definer set search_path = public as $$
declare req admin_requests;
begin
  select * into req from admin_requests where id = new.request_id;
  if not has_cap('admin_request') then raise exception 'admin only'; end if;
  if new.status = 'approved' and new.actor = req.requested_by then raise exception 'self-approval is not allowed'; end if;
  if new.status = 'executed' and not exists (select 1 from admin_request_events e where e.request_id = new.request_id and e.status = 'approved') then raise exception 'not approved'; end if;
  return new;
end $$;
-- 事案の起票（v3〜v4 では呼び出しのみで本体が未定義だった）：同種・同対象の未終了の事案は、新しく作らず既存を返す
create or replace function open_incident(p_client uuid, p_kind incident_kind, p_severity text, p_title text, p_ref_type text, p_ref uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  select i.id into v from incidents i join incident_links l on l.incident_id = i.id
   where i.client_id = p_client and i.kind = p_kind and l.ref_type = p_ref_type and l.ref_id = p_ref
     and coalesce((select e.status from incident_events e where e.incident_id = i.id order by e.created_at desc, e.id desc limit 1), 'reported') <> 'closed' limit 1;
  if v is not null then return v; end if;
  insert into incidents(client_id, kind, severity, title, detected_via) values (p_client, p_kind, p_severity, left(p_title, 200), 'audit') returning id into v;
  insert into incident_links(incident_id, ref_type, ref_id, role) values (v, p_ref_type, p_ref, 'affected');
  insert into incident_events(incident_id, status, note, actor) values (v, 'reported', 'auto-opened: ' || p_kind::text, coalesce(auth.uid(), (select id from staff where is_primary_admin and active limit 1)));
  insert into notification_outbox(kind, target_role, ref_type, ref_id) values ('incident_opened', 'quality_lead', 'incident', v), ('incident_opened', 'admin', 'incident', v);
  return v;
end $$;
-- 注：incident_events.actor は not null。システムが起票する場合の「実行者」の扱い（システム用のアカウントを置くか、列を null 許容にするか）は、実装時に決める（要確認の設計事項）

-- ---------- T11. 静的点検で見つけた漏れの修正 ----------
-- (a) ビューの権限：ビューは、既定では所有者の権限で実行されるため、基になる表のRLSを迂回する（顧客をまたいで読める恐れ）。
--     PostgreSQL 15 以降の security_invoker で、呼び出し者の権限・RLSで実行させる
alter view v_review_completion set (security_invoker = true);
alter view v_retention_due set (security_invoker = true);
alter view v_post_record set (security_invoker = true);
alter view v_approval_queue set (security_invoker = true);
alter view v_lead_coverage set (security_invoker = true);
alter view v_quality_review_queue set (security_invoker = true);
alter view v_management_pending set (security_invoker = true);
alter view v_management_open set (security_invoker = true);
alter view v_anonymized_lineage set (security_invoker = true);
alter view v_management_open_summary set (security_invoker = true);
alter view v_management_open_days set (security_invoker = true);
-- (b) RLSは有効だが、読み取りのポリシーがなかった表（既定で全拒否になってしまう）
create policy p_anon_txt on anonymized_texts for select to authenticated using (has_cap('dataset_nominate') or has_cap('admin_request'));
create policy p_ai_restr on client_ai_restrictions for select to authenticated using (has_cap('ai_service_manage') or has_cap('candidate_view'));
create policy p_csa_rev on cross_store_authorization_revocations for select to authenticated using (has_cap('admin_request'));
create policy p_csa_st on cross_store_authorization_stores for select to authenticated using (has_cap('admin_request'));
create policy p_er_tg on erasure_targets for select to authenticated using (has_cap('erasure_intake') or has_cap('erasure_approve'));
create policy p_isync on integration_sync_state for select to authenticated using (has_cap('incident_manage'));
create policy p_parv on post_attempt_rule_versions for select to authenticated
  using (exists (select 1 from post_attempts a where a.id = attempt_id and app_can_access(a.client_id, a.store_id)));
-- (c) 変更履歴のない可変の設定表（権限・店舗の担当・営業時間・AI設定など）に、変更履歴のトリガーを追加
do $$
declare t text;
begin
  foreach t in array array['staff','staff_assignments','business_hours','business_holidays','ai_services','ai_models','prompt_templates','issue_tags',
                           'capabilities','legal_review_items','case_category_defs','industries','gbp_locations','integration_sync_state','draft_transitions']
  loop execute format('create trigger trg_hist_%1$s after update or delete on %1$I for each row execute function log_history_nokey()', t); end loop;
  foreach t in array array['staff_availability_ends']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;
create policy p_avail_end on staff_availability_ends for select to authenticated using (ended_by = auth.uid() or has_cap('handover_manage') or has_cap('staff_manage'));
-- (d) reviews は追記専用のため、最新の版は列ではなく関数 current_revision_id() で求める（v3 の修正）
-- (e) 承認の追記後の状態遷移は、システムの処理（after_approval）が行うため、該当の遷移に system を許可する
--     （v2 の初期値は {quality_lead,admin} のみで、after_approval の遷移が拒否されてしまう不具合の修正）
update draft_transitions set allowed_actors = array_append(allowed_actors, 'system')
 where (from_status, to_status) in (('awaiting_approval','approved'), ('awaiting_approval','rejected')) and not ('system' = any(allowed_actors));
