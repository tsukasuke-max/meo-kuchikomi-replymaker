// 統合版v6.2 → 統合版v6.3。v6〜v6.2 は変更しない。修正の記録：統合版v6.3-修正記録.json／移行仕様/38・39
const fs=require('fs'),cp=require('child_process');
const P=require('C:/Users/info/AppData/Local/Temp/claude/s/242215250772/scratchpad/ddlparse.cjs');
const ROOT='C:/Users/info/Dev/meo-kuchikomi-reply/docs/';
const IN=ROOT+'統合版v6.2-DDL案.sql',OUT=ROOT+'統合版v6.3-DDL案.sql',LOG=ROOT+'統合版v6.3-修正記録.json';
let t=fs.readFileSync(IN,'utf8');const inHash=cp.execSync('sha256sum "'+IN+'"').toString().slice(0,64);
const rec=[];
const stmts=()=>P.split(t).filter(s=>s.text.trim()).map(s=>({...s,c:P.classify(s.text)}));
function stmtOf(cat,name){const m=stmts().filter(s=>s.c.cat===cat&&s.c.name===name);if(m.length!==1)throw new Error(cat+' '+name+' が '+m.length+' 件');return m[0].text}
function replaceExact(a,b,id){const n=t.split(a).length-1;if(n!==1)throw new Error(id+': 置換元が '+n+' 件');t=t.split(a).join(b)}
function replaceFunction(name,text,id,what){replaceExact(stmtOf('function',name),text.trim(),id);rec.push({id,kind:'関数の置き換え',target:name,what})}
function guardAfterBegin(name,line,id,what){const old=stmtOf('function',name);const i=old.indexOf('\nbegin\n');if(i<0)throw new Error(name);replaceExact(old,old.slice(0,i+7)+'  '+line+'   -- v6.3 '+id+'\n'+old.slice(i+7),id);rec.push({id,kind:'関数への確認の追加',target:name,what})}
const GATE="coalesce((select open from app_gate), false)";
const GATEMSG="if not "+GATE+" then raise exception 'gate closed: normal operation is stopped until the erasure reapply is completed'; end if;";

// ===== H1 ゲート：app_role・app_can_access・has_cap が、閉鎖中は偽（NULL）を返す
replaceFunction('app_role',`create or replace function app_role() returns staff_role language sql stable security definer set search_path = public as $$
  select role from staff where id = auth.uid() and active and ${GATE}   -- v6.3 H1：閉鎖中は NULL
$$;`,'H1a','app_role：再適用待ちの間は NULL');
replaceFunction('app_can_access',`create or replace function app_can_access(p_client uuid, p_store uuid default null) returns boolean
language sql stable security definer set search_path = public as $$
  select ${GATE} and exists (   -- v6.3 H1：閉鎖中は偽
    select 1 from staff s
    where s.id = auth.uid() and s.active and (
      s.role = 'admin' or exists (
        select 1 from staff_assignments a
        where a.staff_id = s.id and a.client_id = p_client
          and (a.store_id is null or p_store is null or a.store_id = p_store)))
  )
$$;`,'H1b','app_can_access：再適用待ちの間は偽');
replaceFunction('has_cap',`create or replace function has_cap(p_cap text) returns boolean language sql stable security definer set search_path = public as $$
  select ${GATE} and exists (select 1 from staff s join role_capabilities rc on rc.role = s.role
                  where s.id = auth.uid() and s.active and rc.capability = p_cap)   -- v6.3 H1：閉鎖中は偽
$$;`,'H1c','has_cap：再適用待ちの間は偽');
guardAfterBegin('begin_ai_call',GATEMSG,'H1d','begin_ai_call：再適用待ちの間は、AIの呼び出しを拒否');
guardAfterBegin('create_post_attempt',GATEMSG,'H1e','create_post_attempt：再適用待ちの間は、投稿の開始を拒否');
guardAfterBegin('store_content',GATEMSG,'H1f','store_content：再適用待ちの間は、保管庫への書き込みを拒否');

// ===== H2 通知：顧客の分離（open_incident の通知に、顧客を設定）
const OI=stmtOf('function','open_incident');const oiOld="insert into notification_outbox(kind, target_role, ref_type, ref_id) values ('incident_opened', 'quality_lead', 'incident', v), ('incident_opened', 'admin', 'incident', v);";
const oiNew="insert into notification_outbox(kind, target_role, ref_type, ref_id, client_id, scope) values ('incident_opened', 'quality_lead', 'incident', v, p_client, 'client'), ('incident_opened', 'admin', 'incident', v, p_client, 'client');   -- v6.3 H2";
if(OI.split(oiOld).length!==2)throw new Error('open_incident の通知の挿入');replaceExact(OI,OI.replace(oiOld,()=>oiNew),'H2a');rec.push({id:'H2a',kind:'関数の部分修正',target:'open_incident',what:'通知に、事案の顧客（client_id）と scope=client を設定'});

// ===== H3 execute_erasure：先行永続化の受領・期限の計算（確認記録に基づく）・ゲート・システム処理の記録。内部の削除処理 erasure_apply を分離
const KINDS="array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary']::content_kind[]";
const KINDS2="array['review_body','reviewer_identity','redacted_body','dataset_text','evidence_summary','reply_body','edit_diff','edit_reason','finding_quote','post_actual_text','fact_check_note','handover_note','management_note','review_decision_note','judgment_reason','evaluation_note','approval_note','selection_note','confirmation_note','case_note','incident_note']::content_kind[]";
replaceFunction('execute_erasure',`create or replace function execute_erasure(p_request uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r erasure_requests; n jsonb; att backup_attestations; due date; bstatus text; rc erasure_journal_receipts; client uuid;
begin
  ${GATEMSG}
  if not has_cap('erasure_execute') then raise exception 'admin only'; end if;
  select * into r from erasure_requests where id = p_request;
  if not exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status = 'approved' and e.actor <> auth.uid())
  then raise exception 'needs approval by another admin'; end if;
  if exists (select 1 from erasure_request_events e where e.request_id = p_request and e.status in ('executed','rejected')) then raise exception 'closed'; end if;
  -- v6.3 H3：運用開始の宣言後は、DB外の記録簿に「意図（intent）」が永続化されたことの受領が、なければ、削除を確定しない
  if exists (select 1 from system_state_events where event = 'operational_declared') then
    select * into rc from erasure_journal_receipts where request_id = p_request and phase = 'intent';
    if rc.id is null then raise exception 'journal intent receipt required: erasure is not executed before the journal entry is persisted'; end if;
    if exists (select 1 from erasure_journal_receipts where request_id = p_request and phase = 'aborted') then raise exception 'erasure intent was aborted'; end if;
    if rc.targets_digest is distinct from erasure_targets_digest(p_request) then raise exception 'journal receipt does not match the current targets (digest mismatch)'; end if;
  end if;
  n := erasure_apply(p_request);
  -- v6.3 H3：バックアップの期限は、バックアップ確認記録（実際の設定）から計算する。無ければ「未確認」（削除そのものは実行する）
  select * into att from backup_attestations where valid_until >= current_date order by verified_at desc, valid_until desc limit 1;
  if att.id is not null then due := current_date + att.retention_days; bstatus := 'confirmed'; else due := null; bstatus := 'unconfirmed'; end if;
  insert into erasure_ledger(request_id, executed_by, counts_by_kind, mode, backup_purge_due_at, backup_status, backup_attestation_id)
    values (p_request, auth.uid(), n, r.mode, due, bstatus, att.id);
  insert into erasure_request_events(request_id, status, note) values (p_request, 'executed', 'executed');
  insert into erasure_external_tasks(request_id, kind, due_on, note) values
    (p_request, 'backup_expiry', due, case when bstatus = 'confirmed' then 'confirmed' else 'unconfirmed' end),
    (p_request, 'llm_provider_deletion_request', current_date + 14, null),
    (p_request, 'google_reply_removal', current_date + 14, null);
  if bstatus = 'unconfirmed' then
    insert into notification_outbox(kind, target_role, ref_type, ref_id, scope) values ('backup_attestation_due', 'admin', 'erasure_request', p_request, 'global');
  end if;
  perform record_system_action(r.client_id, 'execute_erasure', case when bstatus = 'confirmed' then 'erasure_executed' else 'erasure_executed_backup_unconfirmed' end,
                               'erasure_requests', p_request, 'approved', 'executed', 'erasure_requests', p_request);
end $$;`,'H3','execute_erasure：受領の確認、期限の計算（確認記録）、未確認の記録、ゲート、システム処理の記録。削除の本体は erasure_apply に分離');

let add=`

-- =====================================================================
-- v6.3 追補（2026-12-11）：①通知の顧客の分離 ②削除記録の先行永続化（DB外の記録簿）③バックアップの期限管理の分離 ④復元後の再適用・通常運用の禁止（ゲート） ⑤通常アプリと分離した復旧手段
-- 修正の記録：統合版v6.3-修正記録.json／移行仕様/38・39
-- =====================================================================

-- ---------- H4 通知の表：顧客の分離（client_id・scope）。既存の行は、scope='unresolved'（保留）。推測では補完しない ----------
alter table notification_outbox
  add column client_id uuid references clients(id),
  add column scope text not null default 'unresolved' check (scope in ('client','global','personal','unresolved'));
alter table notification_outbox add constraint chk_notification_scope check (
     (scope = 'client' and client_id is not null)
  or (scope = 'global' and client_id is null and kind in ('backup_attestation_due','legal_gate_lapsed'))
  or (scope = 'personal' and client_id is null and target_staff is not null)
  or (scope = 'unresolved' and client_id is null));
create table notification_unresolved (   -- 顧客を特定できなかった通知の保留の記録（追記専用。管理者が確認して、顧客を確定するか、無効にする）
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null unique references notification_outbox(id),
  reason_code text not null check (reason_code in ('no_reference','reference_not_found','reference_type_unknown')),
  recorded_at timestamptz not null default now()
);
create or replace function check_notification() returns trigger language plpgsql security definer set search_path = public as $$
declare c uuid;
begin
  if tg_op = 'UPDATE' then
    if (new.client_id is distinct from old.client_id or new.scope is distinct from old.scope or new.kind is distinct from old.kind
        or new.ref_type is distinct from old.ref_type or new.ref_id is distinct from old.ref_id or new.target_staff is distinct from old.target_staff or new.target_role is distinct from old.target_role)
       and current_setting('app.notif_migration', true) is distinct from 'on' then
      raise exception 'notification routing columns are immutable (only sent_at may change)';
    end if;
    return new;
  end if;
  if new.scope = 'client' then
    if new.ref_type = 'incident' then select client_id into c from incidents where id = new.ref_id;
    elsif new.ref_type = 'reply_draft' then select client_id into c from reply_drafts where id = new.ref_id;
    elsif new.ref_type = 'quality_review' then select client_id into c from quality_review_cases where id = new.ref_id;
    elsif new.ref_type = 'erasure_request' then select client_id into c from erasure_requests where id = new.ref_id; end if;
    if c is not null and c is distinct from new.client_id then raise exception 'notification client does not match its reference'; end if;
    if new.target_staff is not null and not exists (select 1 from staff s where s.id = new.target_staff and (s.role = 'admin' or exists (select 1 from staff_assignments a where a.staff_id = s.id and a.client_id = new.client_id)))
      then raise exception 'notification target is not assigned to the client'; end if;
  end if;
  return new;
end $$;
create trigger trg_check_notification before insert or update on notification_outbox for each row execute function check_notification();
drop policy if exists p_notif on notification_outbox;
create policy p_notif on notification_outbox for select to authenticated using (
     (scope = 'client' and app_can_access(client_id) and (target_staff = auth.uid() or target_role = app_role()))
  or (scope = 'global' and has_cap('admin_request') and (target_staff = auth.uid() or target_role = app_role()))
  or (scope = 'personal' and target_staff = auth.uid())
  or (scope = 'unresolved' and has_cap('admin_request')));
-- 既存の通知の移行：参照先の行から、顧客が機械的に一意に決まるもの（事案・返信の下書き・品質責任者確認の案件）のみ設定。それ以外は保留として記録（推測しない）
create or replace function migrate_notifications_v63() returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; c uuid; moved int := 0; held int := 0; why text;
begin
  perform set_config('app.notif_migration', 'on', true);
  for r in select n.* from notification_outbox n where n.scope = 'unresolved' and not exists (select 1 from notification_unresolved u where u.notification_id = n.id) loop
    c := null; why := null;
    if r.ref_type is null or r.ref_id is null then why := 'no_reference';
    elsif r.ref_type = 'incident' then select client_id into c from incidents where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    elsif r.ref_type = 'reply_draft' then select client_id into c from reply_drafts where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    elsif r.ref_type = 'quality_review' then select client_id into c from quality_review_cases where id = r.ref_id; if c is null then why := 'reference_not_found'; end if;
    else why := 'reference_type_unknown'; end if;
    if c is not null then update notification_outbox set client_id = c, scope = 'client' where id = r.id; moved := moved + 1;
    else insert into notification_unresolved(notification_id, reason_code) values (r.id, why); held := held + 1; end if;
  end loop;
  perform set_config('app.notif_migration', '', true);
  return jsonb_build_object('migrated', moved, 'held', held);
end $$;

-- ---------- H5 削除の実施記録：バックアップの期限管理を、削除から分離（確認記録に基づく。未確認を記録） ----------
alter table erasure_ledger
  alter column backup_purge_due_at drop not null,
  alter column executed_by drop not null,
  add column executed_via text not null default 'app' check (executed_via in ('app','recovery')),
  add column backup_status text not null default 'unconfirmed' check (backup_status in ('confirmed','unconfirmed')),
  add column backup_attestation_id uuid references backup_attestations(id),
  add constraint chk_ledger_backup check (backup_status <> 'confirmed' or (backup_purge_due_at is not null and backup_attestation_id is not null));

-- ---------- H6 削除の記録簿（DB外）の受領：記録簿への永続化の確認（サーバーの申告）と、対象の指紋の一致 ----------
create table erasure_journal_receipts (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references erasure_requests(id),
  phase text not null check (phase in ('intent','completed','aborted')),
  journal_seq int not null check (journal_seq >= 1),
  entry_hash text not null check (entry_hash ~ '^[0-9a-f]{64}$'),
  targets_digest text,
  recorded_at timestamptz not null default now(),
  unique (request_id, phase),
  constraint chk_receipt_digest check (phase <> 'intent' or targets_digest is not null)
);
create or replace function check_journal_receipt() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.phase = 'intent' and new.targets_digest is distinct from erasure_targets_digest(new.request_id) then raise exception 'intent digest does not match the current targets'; end if;
  if new.phase = 'intent' and exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'aborted') then raise exception 'erasure intent was aborted'; end if;
  if new.phase = 'completed' and not exists (select 1 from erasure_ledger where request_id = new.request_id) then raise exception 'completed receipt requires the erasure to be executed'; end if;
  if new.phase = 'completed' and not exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'intent') then raise exception 'completed receipt requires an intent receipt'; end if;
  if new.phase = 'aborted' and exists (select 1 from erasure_ledger where request_id = new.request_id) then raise exception 'an executed erasure cannot be aborted'; end if;
  if new.phase = 'aborted' and not exists (select 1 from erasure_journal_receipts where request_id = new.request_id and phase = 'intent') then raise exception 'aborted receipt requires an intent receipt'; end if;
  return new;
end $$;
create trigger trg_check_journal_receipt before insert on erasure_journal_receipts for each row execute function check_journal_receipt();
create or replace function erasure_targets_digest(p_request uuid) returns text language sql stable security definer set search_path = public as $$
  select encode(digest(coalesce((select string_agg(t.review_id::text, ',' order by t.review_id) from erasure_targets t where t.request_id = p_request), '') || '|' || r.mode || '|' || r.scope, 'sha256'), 'hex')
  from erasure_requests r where r.id = p_request
$$;
create or replace function prepare_erasure(p_request uuid) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r erasure_requests;
begin
  ${GATEMSG}
  select * into r from erasure_requests where id = p_request;
  if r.id is null then raise exception 'erasure request not found'; end if;
  return jsonb_build_object('request_id', r.id, 'client_id', r.client_id, 'mode', r.mode, 'scope', r.scope,
    'review_ids', coalesce((select jsonb_agg(t.review_id order by t.review_id) from erasure_targets t where t.request_id = p_request), '[]'::jsonb),
    'targets_digest', erasure_targets_digest(p_request));
end $$;
create or replace function erasure_status(p_request uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('executed', exists (select 1 from erasure_ledger l where l.request_id = p_request),
    'phases', coalesce((select jsonb_agg(x.phase order by x.journal_seq) from erasure_journal_receipts x where x.request_id = p_request), '[]'::jsonb))
$$;
create or replace function record_journal_receipt(p_request uuid, p_phase text, p_seq int, p_entry_hash text, p_digest text) returns uuid
language plpgsql security definer set search_path = public as $$
declare id uuid; ex erasure_journal_receipts;
begin
  ${GATEMSG}
  select * into ex from erasure_journal_receipts where request_id = p_request and phase = p_phase;
  if ex.id is not null then
    if ex.entry_hash is distinct from p_entry_hash or ex.journal_seq is distinct from p_seq then raise exception 'receipt conflict: the same phase is already recorded with a different journal entry'; end if;
    return ex.id;   -- 冪等：同じ記録は、既存の受領を返す（再実行が安全）
  end if;
  insert into erasure_journal_receipts(request_id, phase, journal_seq, entry_hash, targets_digest) values (p_request, p_phase, p_seq, p_entry_hash, p_digest) returning erasure_journal_receipts.id into id;
  return id;
end $$;

-- ---------- H7 内部の削除処理（erasure_apply）：execute_erasure と、復旧の再適用が共用。権限の確認は、呼び出し側が行う ----------
create or replace function erasure_apply(p_request uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare r erasure_requests; kinds content_kind[]; n jsonb := '{}'::jsonb; cnt int; cnt2 int; k content_kind; ids uuid[];
begin
  select * into r from erasure_requests where id = p_request;
  kinds := case r.scope when 'review_only' then ${KINDS} else ${KINDS2} end;
  perform set_config('app.erasing', 'on', true);
  foreach k in array kinds loop
    ids := collect_blob_ids(p_request, k);
    if r.mode = 'erase' then
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
      get diagnostics cnt = row_count;
    else
      -- 匿名化：匿名化文（再特定リスクの検査つき）がある行のみ置換。無い行は消去（承認：匿名化文がない場合は消去）
      update content_blobs b set body = a.anonymized_body, hmac_key = null, status = 'anonymized', erased_at = now(), erasure_request_id = p_request
        from anonymized_texts a where a.content_id = b.id and b.id = any(ids) and b.status = 'active';
      get diagnostics cnt = row_count;
      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';
      get diagnostics cnt2 = row_count; cnt := cnt + cnt2;
    end if;
    n := n || jsonb_build_object(k::text, cnt);
  end loop;
  perform set_config('app.erasing', 'off', true);
  return n;
end $$;

-- ---------- H8 ゲート（再適用待ち：通常運用の禁止）。管理者を含め、通常のアプリからの閲覧・書き込みを止める ----------
create table app_gate (
  singleton boolean primary key default true check (singleton),
  open boolean not null default true,
  reason_code text, changed_at timestamptz not null default now(),
  journal_verified_at timestamptz, reapply_ok_at timestamptz,
  key_fp text,                              -- 検証した記録簿の鍵の指紋（鍵そのものは保存しない）。再適用は、同じ鍵のみ
  applied_journal_seq int not null default 0   -- 再適用が反映した、記録簿の最終の連番（照合で、復元と誤検知しないため）
);
insert into app_gate default values;
alter table app_gate enable row level security;
create policy p_gate_read on app_gate for select to authenticated using (true);
grant select on app_gate to authenticated;
create or replace function app_gate_open() returns boolean language sql stable security definer set search_path = public as $$
  select ${GATE}
$$;

-- ---------- H9 復旧用の監査の記録（顧客に紐づかない。追記専用。監査ログの連鎖に統合） ----------
create table recovery_audit_log (
  id bigint generated always as identity primary key,
  operator text not null check (operator ~ '^[a-z0-9_.-]{3,40}$'),   -- 復旧操作者の識別名（コード。人の特定は、運用の記録と照合）
  operation text not null, ref_token text, params_digest text,
  result_code text not null check (result_code ~ '^[a-z0-9_ ]{1,60}$'),
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- ---------- H10 復旧用の関数（recovery_operator のみ。ゲート・app_can_access に依存しない） ----------
create or replace function recovery_guard(p_operator text, p_op text) returns void language plpgsql security definer set search_path = public as $$
begin
  if session_user <> 'recovery_operator' then raise exception 'recovery functions are only available to the recovery_operator role'; end if;
  if p_operator is null or p_operator !~ '^[a-z0-9_.-]{3,40}$' then raise exception 'operator identifier is required (a code of 3-40 characters)'; end if;
end $$;
create or replace function recovery_log(p_operator text, p_op text, p_result text, p_ref text, p_params text, p_detail jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, p_op);
  insert into recovery_audit_log(operator, operation, ref_token, params_digest, result_code, detail)
    values (p_operator, p_op, p_ref, case when p_params is null then null else encode(digest(p_params, 'sha256'), 'hex') end, p_result, coalesce(p_detail, '{}'::jsonb));
end $$;
create or replace function recovery_close_gate(p_operator text, p_reason text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, 'close_gate');
  update app_gate set open = false, reason_code = left(regexp_replace(lower(coalesce(p_reason,'unspecified')), '[^a-z0-9_ ]', '', 'g'), 60), changed_at = now(), journal_verified_at = null, reapply_ok_at = null, key_fp = null;
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'close_gate', 'closed', jsonb_build_object('reason', p_reason));
  return jsonb_build_object('open', false);
end $$;
-- 記録簿と DB の照合：DB の受領の最大の連番が、記録簿の最終の連番より小さければ、復元とみなして、ゲートを閉じる。記録簿が読めない場合も、閉じる（安全側）
create or replace function recovery_check_journal(p_operator text, p_journal_ok boolean, p_journal_last_seq int) returns jsonb language plpgsql security definer set search_path = public as $$
declare db_max int; verdict text;
begin
  perform recovery_guard(p_operator, 'check_journal');
  select greatest(coalesce(max(journal_seq), 0), (select applied_journal_seq from app_gate)) into db_max from erasure_journal_receipts;
  if not coalesce(p_journal_ok, false) then verdict := 'journal_unreadable';
  elsif coalesce(p_journal_last_seq, 0) > db_max then verdict := 'restore_detected';
  else verdict := 'consistent'; end if;
  if verdict <> 'consistent' then
    update app_gate set open = false, reason_code = verdict, changed_at = now(), journal_verified_at = null, reapply_ok_at = null, key_fp = null;
    if verdict = 'restore_detected' then insert into system_state_events(event, snapshot) values ('restore_detected', jsonb_build_object('db_max_seq', db_max, 'journal_last_seq', p_journal_last_seq)); end if;
  end if;
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'check_journal', verdict, jsonb_build_object('db_max_seq', db_max, 'journal_last_seq', p_journal_last_seq));
  return jsonb_build_object('verdict', verdict, 'db_max_seq', db_max, 'open', (select open from app_gate));
end $$;
-- 記録簿の連鎖（鍵つきHMAC）の検証：鍵は、DBに保存しない（引数）。entry_hash = HMAC(prev_hash|seq|phase|request_token|digest|mode|scope|review_tokens|ts)
create or replace function journal_entry_hash(e jsonb, p_key text) returns text language sql immutable as $$
  select encode(hmac(coalesce(e->>'prev_hash','') || '|' || (e->>'seq') || '|' || (e->>'phase') || '|' || coalesce(e->>'request_token','') || '|' || coalesce(e->>'targets_digest','') || '|' || coalesce(e->>'mode','') || '|' || coalesce(e->>'scope','') || '|' ||
    coalesce((select string_agg(x, ',' order by o) from jsonb_array_elements_text(coalesce(e->'review_tokens','[]'::jsonb)) with ordinality as t(x, o)), '') || '|' || coalesce(e->>'ts',''), p_key, 'sha256'), 'hex')
$$;
create or replace function recovery_verify_journal(p_operator text, p_entries jsonb, p_key text) returns jsonb language plpgsql security definer set search_path = public as $$
declare e jsonb; prev text := ''; i int := 0; bad int := 0; last_seq int := 0;
begin
  perform recovery_guard(p_operator, 'verify_journal');
  for e in select * from jsonb_array_elements(coalesce(p_entries, '[]'::jsonb)) loop
    i := i + 1;
    if coalesce(e->>'prev_hash','') is distinct from prev or (e->>'seq')::int is distinct from i or journal_entry_hash(e, p_key) is distinct from (e->>'entry_hash') then bad := i; exit; end if;
    prev := e->>'entry_hash'; last_seq := i;
  end loop;
  insert into recovery_audit_log(operator, operation, result_code, params_digest, detail) values (p_operator, 'verify_journal', case when bad = 0 then 'chain_valid' else 'chain_invalid' end, encode(digest(p_entries::text, 'sha256'), 'hex'), jsonb_build_object('entries', i, 'first_bad', bad));
  if bad = 0 then update app_gate set journal_verified_at = now(), key_fp = encode(hmac('key-check', p_key, 'sha256'), 'hex'); end if;
  return jsonb_build_object('valid', bad = 0, 'entries', i, 'first_bad', bad);
end $$;
-- 1件の削除（intent）の再適用：口コミの特定は、記録簿の仮名（HMAC）と、DBの全口コミのHMACの照合。aborted は呼ばない（呼び出し側で除く）
create or replace function recovery_reapply_entry(p_operator text, p_entry jsonb, p_key text) returns jsonb language plpgsql security definer set search_path = public as $$
declare req uuid; client uuid; rids uuid[]; n jsonb; created boolean := false; tok text := p_entry->>'request_token';
begin
  perform recovery_guard(p_operator, 'reapply_entry');
  if (select open from app_gate) then raise exception 'the gate must be closed before reapplying'; end if;
  if (select journal_verified_at from app_gate) is null then raise exception 'the journal chain must be verified before reapplying'; end if;
  if (select key_fp from app_gate) is distinct from encode(hmac('key-check', p_key, 'sha256'), 'hex') then raise exception 'the key differs from the key used to verify the journal'; end if;
  if p_entry->>'phase' <> 'intent' then raise exception 'only intent entries can be reapplied'; end if;
  select coalesce(array_agg(r.id), '{}'), min(r.client_id::text)::uuid into rids, client from reviews r
    where encode(hmac(r.id::text, p_key, 'sha256'), 'hex') in (select jsonb_array_elements_text(p_entry->'review_tokens'));
  if cardinality(rids) = 0 then
    insert into recovery_audit_log(operator, operation, ref_token, result_code, detail) values (p_operator, 'reapply_entry', tok, 'no_targets_in_restored_db', '{}'::jsonb);
    return jsonb_build_object('targets', 0, 'counts', '{}'::jsonb);
  end if;
  select id into req from erasure_requests where encode(hmac(id::text, p_key, 'sha256'), 'hex') = tok;
  if req is null then
    insert into erasure_requests(client_id, received_at, channel, subject_hmac, mode, scope, requested_by, origin)
      values (client, now(), 'recovery', tok, p_entry->>'mode', p_entry->>'scope', null, 'internal') returning id into req;
    created := true;
  end if;
  insert into erasure_targets(request_id, review_id) select req, x from unnest(rids) x on conflict do nothing;
  n := erasure_apply(req);
  insert into recovery_audit_log(operator, operation, ref_token, result_code, detail)
    values (p_operator, 'reapply_entry', tok, 'reapplied', jsonb_build_object('targets', cardinality(rids), 'request_recreated', created, 'counts', n));
  return jsonb_build_object('targets', cardinality(rids), 'request_recreated', created, 'counts', n);
end $$;
-- 再適用の完了の確認：全ての対象で、再度の削除が0件（有効な本文が残っていない）であること。確認できて初めて、reapply_ok_at を記録
create or replace function recovery_finish_reapply(p_operator text, p_entries jsonb, p_key text, p_journal_last_seq int) returns jsonb language plpgsql security definer set search_path = public as $$
declare e jsonb; req uuid; left_over int := 0; rem jsonb; total int := 0; checked int := 0;
begin
  perform recovery_guard(p_operator, 'finish_reapply');
  if (select open from app_gate) then raise exception 'the gate is not closed'; end if;
  if (select key_fp from app_gate) is distinct from encode(hmac('key-check', p_key, 'sha256'), 'hex') then raise exception 'the key differs from the key used to verify the journal'; end if;
  for e in select * from jsonb_array_elements(coalesce(p_entries, '[]'::jsonb)) x where x->>'phase' = 'intent'
           and not exists (select 1 from jsonb_array_elements(p_entries) y where y->>'phase' = 'aborted' and y->>'request_token' = x->>'request_token') loop
    total := total + 1;
    select id into req from erasure_requests where encode(hmac(id::text, p_key, 'sha256'), 'hex') = e->>'request_token';
    if req is not null then
      checked := checked + 1;
      select coalesce(sum(v::int), 0) into left_over from jsonb_each_text(erasure_apply(req)) as j(k, v);   -- 残っていれば、ここで消える（0なら、残りなし）
      if left_over > 0 then
        insert into recovery_audit_log(operator, operation, ref_token, result_code, detail) values (p_operator, 'finish_reapply', e->>'request_token', 'not_complete_remaining_found', jsonb_build_object('remaining', left_over));
        return jsonb_build_object('complete', false, 'remaining', left_over);
      end if;
    end if;
  end loop;
  update app_gate set reapply_ok_at = now(), applied_journal_seq = greatest(applied_journal_seq, coalesce(p_journal_last_seq, 0));
  insert into system_state_events(event, snapshot) values ('reapply_completed', jsonb_build_object('entries', total, 'checked', checked));
  insert into recovery_audit_log(operator, operation, result_code, detail) values (p_operator, 'finish_reapply', 'complete', jsonb_build_object('entries', total, 'checked', checked));
  return jsonb_build_object('complete', true, 'entries', total, 'checked', checked);
end $$;
create or replace function recovery_open_gate(p_operator text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform recovery_guard(p_operator, 'open_gate');
  if (select open from app_gate) then return jsonb_build_object('open', true, 'changed', false); end if;
  if (select reapply_ok_at from app_gate) is null then
    insert into recovery_audit_log(operator, operation, result_code) values (p_operator, 'open_gate', 'refused_reapply_not_completed');
    return jsonb_build_object('open', false, 'refused', 'the gate cannot be opened before the reapply is completed');   -- 例外にすると、拒否の記録まで取り消されるため、拒否を値で返す（記録は残す）
  end if;
  update app_gate set open = true, reason_code = null, changed_at = now();
  insert into recovery_audit_log(operator, operation, result_code) values (p_operator, 'open_gate', 'opened');
  return jsonb_build_object('open', true, 'changed', true);
end $$;
alter table system_state_events drop constraint system_state_events_event_check;
alter table system_state_events add constraint system_state_events_event_check check (event in ('operational_declared','restore_detected','reapply_completed'));

-- ---------- H11 追記専用・RLS・監査（新設の表） ----------
do $$
declare t text;
begin
  foreach t in array array['erasure_journal_receipts','recovery_audit_log','notification_unresolved']
  loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
    execute format('alter table %I enable row level security', t);
    execute format('create trigger trg_audit after insert on %I for each row execute function write_audit()', t);
  end loop;
end $$;
-- H14 通知の表は、追記専用の対象だった（v6〜v6.2）が、送信済みの時刻（sent_at）を更新する設計と矛盾（更新が、すべて拒否される）。更新は、送信済みの時刻のみ（check_notification が、宛先・顧客・種類の変更を拒否）、削除は禁止
drop trigger trg_append_only on notification_outbox;
create trigger trg_no_delete_notification before delete on notification_outbox for each row execute function forbid_mutation();
create policy p_receipts on erasure_journal_receipts for select to authenticated using (has_cap('admin_request') or has_cap('erasure_intake'));
create policy p_recovery_audit on recovery_audit_log for select to authenticated using (has_cap('admin_request'));
create policy p_notif_unresolved on notification_unresolved for select to authenticated using (has_cap('admin_request'));
`;
rec.push({id:'H4',kind:'通知の表',target:'notification_outbox',what:'client_id・scope・制約・トリガー・ポリシー。移行関数（参照先から一意に決まるもののみ）、保留の表'});
rec.push({id:'H5',kind:'表の変更',target:'erasure_ledger',what:'期限・実行者を NULL 可、実行の経路・バックアップの状態・確認記録を追加'});
rec.push({id:'H6',kind:'新設',target:'erasure_journal_receipts ほか',what:'記録簿の受領、指紋、準備・状態・受領の記録の関数'});
rec.push({id:'H7',kind:'新設',target:'erasure_apply',what:'削除の本体を分離（execute_erasure と再適用が共用）'});
rec.push({id:'H8',kind:'新設',target:'app_gate',what:'ゲートの状態（1行）。閉鎖中は、閲覧・書き込みを止める'});
rec.push({id:'H9',kind:'新設',target:'recovery_audit_log',what:'復旧操作の監査（追記専用）'});
rec.push({id:'H10',kind:'新設',target:'recovery_* 関数',what:'復旧用の関数（recovery_operator のみ）。記録簿の連鎖の検証・再適用・完了の確認・ゲートの開閉'});
rec.push({id:'H11',kind:'追記専用・RLS',target:'新設の表',what:'追記専用・監査・読み取りのポリシー'});
t+=add;

// ===== H12 全表への制限的ポリシー（ゲート）。復旧・監査・記録簿の表の分類は 移行仕様/39
const st=stmts();const created=new Set(),renamed={},dropped=new Set();
for(const s of st){if(s.c.cat==='table'&&s.c.op==='create')created.add(s.c.table);if(s.c.cat==='table'&&s.c.rename){created.delete(s.c.table);created.add(s.c.rename)}if(s.c.cat==='drop'&&s.c.obj==='table'){created.delete(s.c.name)}}
['notification_unresolved','erasure_journal_receipts','recovery_audit_log'].forEach(x=>created.add(x));created.add('app_gate');
const tables=[...created].filter(x=>x!=='app_gate').sort();
let g=`
-- ---------- H12 ゲートの制限的（RESTRICTIVE）ポリシー：全${tables.length}表（app_gate を除く）。既存の許可ポリシーとの「かつ」。閉鎖中は、authenticated は何も読めず、書けない ----------
`;
for(const x of tables)g+=`create policy p_gate_restrict on ${x} as restrictive for all to authenticated using (coalesce((select open from app_gate), false)) with check (coalesce((select open from app_gate), false));\n`;
rec.push({id:'H12',kind:'ポリシーの追加',target:'全'+tables.length+'表',what:'ゲートの制限的ポリシー（閉鎖中は、閲覧・書き込みを止める）'});
t+=g;

// ===== H13 関数の実行権限（再設定）と、復旧ロールの権限
t+=`
-- ---------- H13 関数の実行権限の再設定：利用者は8関数（9署名）のみ。内部は service_role のみ。recovery_* は recovery_operator のみ ----------
-- 新設の表の読み取り権限（v6.2までの『全表への grant』より後に作る表のため、明示する。書き込みの権限は付けない）
grant select on notification_unresolved, erasure_journal_receipts, recovery_audit_log to authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function app_can_access(uuid, uuid), app_role(), business_minutes(timestamptz, timestamptz), business_minutes(timestamptz, timestamptz, uuid),
  current_case_class(uuid), has_cap(text), is_available(uuid, timestamptz), policy(text), reply_participants(uuid) to authenticated;
grant execute on all functions in schema public to service_role;
revoke execute on function recovery_guard(text, text), recovery_log(text, text, text, text, text, jsonb), recovery_close_gate(text, text), recovery_check_journal(text, boolean, int),
  recovery_verify_journal(text, jsonb, text), recovery_reapply_entry(text, jsonb, text), recovery_finish_reapply(text, jsonb, text, int), recovery_open_gate(text) from service_role;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'recovery_operator') then   -- 復旧用のロールは、環境側で作成する（Supabaseでは、別途）。最小権限：recovery_* の実行のみ
    grant usage on schema public to recovery_operator;
    grant execute on function recovery_log(text, text, text, text, text, jsonb), recovery_close_gate(text, text), recovery_check_journal(text, boolean, int),
      recovery_verify_journal(text, jsonb, text), recovery_reapply_entry(text, jsonb, text), recovery_finish_reapply(text, jsonb, text, int), recovery_open_gate(text) to recovery_operator;
  end if;
end $$;
`;
rec.push({id:'H14',kind:'トリガー',target:'notification_outbox',what:'追記専用の保護を外し（sent_at の更新ができない矛盾の解消）、削除のみ禁止。宛先・顧客・種類の変更は check_notification が拒否'});
rec.push({id:'H13b',kind:'権限',target:'新設の3表',what:'authenticated に読み取り権限（ポリシーで絞る）'});
rec.push({id:'H13',kind:'権限',target:'関数の実行権限',what:'利用者8関数・内部は service_role・recovery_* は recovery_operator のみ'});
// H15 check_client_lead_floor：staff 表には client_id 列がなく、staff の更新で『record old has no field client_id』になる（v6〜v6.2 からの不具合。T14で発見）。jsonb経由で参照する
replaceFunction('check_client_lead_floor',`create or replace function check_client_lead_floor() returns trigger language plpgsql security definer set search_path = public as \$\$
declare c uuid;
begin
  for c in
    select distinct cl.id from clients cl
    where cl.data_mode = 'production' and (
         (tg_table_name = 'staff_assignments' and cl.id = (coalesce(to_jsonb(old), to_jsonb(new))->>'client_id')::uuid)
      or (tg_table_name = 'staff' and exists (select 1 from staff_assignments a where a.staff_id = coalesce(new.id, old.id) and a.client_id = cl.id)))
  loop
    if (select assigned_leads from v_lead_coverage where client_id = c) < 2 then
      raise exception 'production client % must keep at least two quality leads assigned', c;
    end if;
  end loop;
  return null;
end \$\$;`,'H15','staff 表の更新で old.client_id を参照して失敗する不具合（jsonb経由に変更）');
const hdr=`-- =====================================================================
-- 統合版v6.3 DDL案（検証用）。入力：統合版v6.2（sha256=${inHash}）。v6〜v6.2 は変更していない。
-- 修正：H1〜H13（統合版v6.3-修正記録.json／移行仕様/38・39）。**検証に合格するまで、完成扱いにしない**。Supabaseでの動作は、未確認。
-- =====================================================================
`;
fs.writeFileSync(OUT,hdr+t);
fs.writeFileSync(LOG,JSON.stringify({input:'統合版v6.2-DDL案.sql',inputSha256:inHash,output:'統合版v6.3-DDL案.sql',outputSha256:cp.execSync('sha256sum "'+OUT+'"').toString().slice(0,64),gateTables:tables.length,records:rec},null,1));
console.log('修正',rec.length,'件、ゲートの対象の表',tables.length,'出力',OUT);
