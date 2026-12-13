// 統合版v6.1 → 統合版v6.2（暫定の検証基準版の修正版）。v6.1 は変更しない。修正はすべて、下の記録（G1〜）に残す。
// 使い方：node 修正版v62の作成.cjs   （入力：統合版v6.1-DDL案.sql、出力：統合版v6.2-DDL案.sql、修正の記録：統合版v6.2-修正記録.json）
const fs=require('fs'),cp=require('child_process'),path=require('path');
const P=require('C:/Users/info/AppData/Local/Temp/claude/s/242215250772/scratchpad/ddlparse.cjs');
const ROOT='C:/Users/info/Dev/meo-kuchikomi-reply/docs/';
const IN=ROOT+'統合版v6.1-DDL案.sql',OUT=ROOT+'統合版v6.2-DDL案.sql',LOG=ROOT+'統合版v6.2-修正記録.json';
let t=fs.readFileSync(IN,'utf8');const inHash=cp.execSync('sha256sum "'+IN+'"').toString().slice(0,64);
const rec=[];
function stmtOf(cat,name){const st=P.split(t).filter(s=>s.text.trim()).map(s=>({...s,c:P.classify(s.text)}));const m=st.filter(s=>s.c.cat===cat&&s.c.name===name);if(m.length!==1)throw new Error(cat+' '+name+' の定義が '+m.length+' 件');return m[0].text}
function replaceExact(a,b,id){const n=t.split(a).length-1;if(n!==1)throw new Error(id+': 置換元が '+n+' 件');t=t.split(a).join(b)}
function replaceFunction(name,newText,id,what){const old=stmtOf('function',name);replaceExact(old,newText.trim(),id);rec.push({id,kind:'関数の置き換え',target:name,what})}
function guardAfterBegin(name,line,id,what){const old=stmtOf('function',name);const i=old.indexOf('\nbegin\n');if(i<0)throw new Error(name+' に begin がない');const nw=old.slice(0,i+7)+'  '+line+'   -- v6.2 '+id+'\n'+old.slice(i+7);replaceExact(old,nw,id);rec.push({id,kind:'関数への確認の追加',target:name,what})}
function replaceIn(cat,name,a,b,id,what){const old=stmtOf(cat,name);const n=old.split(a).length-1;if(n<1)throw new Error(id+' '+name+': 置換元なし');const nw=old.split(a).join(b);replaceExact(old,nw,id);rec.push({id,kind:(cat==='function'?'関数':'ビュー')+'の部分修正',target:name,what,count:n})}
const SYS="current_setting('role', true) is distinct from 'authenticated'";   // 利用者（authenticated）以外の文脈（システム処理・service_role・移行）

// ===== G1 呼び出しの許可された8関数の、間接的な権限迂回の防止（利用者として呼ばれた場合のみ、顧客・権限で絞る）
replaceFunction('policy',`create or replace function policy(p_key text) returns jsonb language sql stable security definer set search_path = public as $$
  select value from policy_settings where key = p_key
    and (${SYS} or p_key like 'sla.%' or has_cap('candidate_view') or has_cap('admin_request'))   -- 利用者は、SLA以外の設定を、閲覧権限なしに読めない
  order by effective_from desc, id desc limit 1
$$;`,'G1a','policy()：利用者（authenticated）が直接呼ぶと、RLS（品質責任者・管理者のみ）を迂回して、全設定値を読めた。SLA以外は閲覧権限を要求');
replaceFunction('reply_participants',`create or replace function reply_participants(p_draft uuid) returns table(staff_id uuid, role staff_role)
language sql stable security definer set search_path = public as $$
  select s.id, s.role from staff s
  where (${SYS} or exists (select 1 from reply_drafts d where d.id = p_draft and app_can_access(d.client_id, d.store_id)))   -- 利用者は、自分の顧客の返信のみ
    and s.id in (
    select assignee from reply_drafts where id = p_draft
    union select author from reply_versions where draft_id = p_draft and kind in ('manual','posted_actual')
    union select actor from reply_candidate_selection_events where draft_id = p_draft and actor is not null
    union select actor from draft_status_events where draft_id = p_draft and actor is not null and to_status = 'inspecting'
    union select e.actor from quality_review_events e join quality_review_cases c on c.id = e.case_id where c.draft_id = p_draft and e.status in ('in_review','resolved')
    union select e.actor from fact_check_events e join fact_check_requests r on r.id = e.request_id where r.draft_id = p_draft and e.status in ('cleared','unverifiable'))
$$;`,'G1b','reply_participants()：利用者が、他の顧客の返信の関与者（スタッフID・役割）を取得できた。利用者には、自分の顧客の返信のみ');
replaceFunction('current_case_class',`create or replace function current_case_class(p_draft uuid) returns case_class language sql stable security definer set search_path = public as $$
  select case when not (${SYS}) and not exists (select 1 from reply_drafts d where d.id = p_draft and app_can_access(d.client_id, d.store_id)) then null   -- 利用者は、自分の顧客の返信のみ
    else coalesce((select c.class from case_classifications c join reply_drafts d on d.review_id = c.review_id and d.id = p_draft
                    where c.review_revision_id = d.based_on_revision_id and (c.draft_id is null or c.draft_id = p_draft)
                    order by c.created_at desc, c.id desc limit 1), 'sensitive'::case_class) end
$$;`,'G1c','current_case_class()：利用者が、他の顧客の返信の案件区分（重大案件か）を取得できた');
replaceFunction('is_available',`create or replace function is_available(p_staff uuid, p_at timestamptz default now()) returns boolean language sql stable security definer set search_path = public as $$
  select case when not (${SYS}) and p_staff is distinct from auth.uid() and not has_cap('staff_manage')
                   and not exists (select 1 from staff_assignments a where a.staff_id = p_staff and app_can_access(a.client_id)) then null   -- 利用者は、本人・同じ顧客の同僚のみ
    else not exists (select 1 from staff_availability a
                      where a.staff_id = p_staff and p_at between a.from_at and a.to_at
                        and not exists (select 1 from staff_availability_ends e where e.availability_id = a.id and e.ended_at <= p_at)) end
$$;`,'G1d','is_available()：利用者が、他の顧客のスタッフの不在状況を取得できた');

// ===== G2 承認・確認などの書き込みの検査に、顧客の確認を追加（権限昇格の防止：他の顧客の行への書き込み）
replaceFunction('check_approval',`create or replace function check_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare latest uuid; d reply_drafts; rev review_revisions;
begin
  select * into d from reply_drafts where id = new.draft_id;
  if auth.uid() is not null and not app_can_access(d.client_id, d.store_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2a
  if new.decision = 'rejected' then
    if not has_cap('reject_reply') then raise exception 'not allowed'; end if;
    if coalesce(btrim(new.reason),'') = '' then raise exception 'reason required'; end if;
    return new;
  end if;
  if not has_cap('approve_reply_quality') then raise exception 'quality lead only (admins do not approve replies)'; end if;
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
end $$;`,'G2a','承認・差し戻し：他の顧客の品質責任者が、承認・差し戻しできた（顧客の確認がなかった）');
const TG="if auth.uid() is not null and not app_can_access(";
guardAfterBegin('guard_classification',TG+"new.client_id) then raise exception 'not allowed for this client'; end if;",'G2b','案件区分：他の顧客の口コミの区分を変更できた');
guardAfterBegin('check_quality_review_event',TG+"(select c.client_id from quality_review_cases c where c.id = new.case_id)) then raise exception 'not allowed for this client'; end if;",'G2c','品質責任者確認：他の顧客の案件を処理できた');
guardAfterBegin('check_management_event',TG+"new.client_id) then raise exception 'not allowed for this client'; end if;",'G2d','管理者への連絡：他の顧客の記録を追加できた');
guardAfterBegin('check_post_diff_review',TG+"new.client_id) then raise exception 'not allowed for this client'; end if;",'G2e','投稿文の相違の判断：他の顧客の判断を追加できた');
guardAfterBegin('check_judgment',TG+"new.client_id) then raise exception 'not allowed for this client'; end if;",'G2f','判定：他の顧客の判定を追加できた');
guardAfterBegin('check_body_confirmation',TG+"new.client_id) then raise exception 'not allowed for this client'; end if;",'G2g','本文なしの確認：他の顧客の確認を追加できた');
guardAfterBegin('check_availability',"if auth.uid() is not null and new.staff_id is distinct from auth.uid() and not has_cap('staff_manage') and not exists (select 1 from staff_assignments a where a.staff_id = new.staff_id and app_can_access(a.client_id)) then raise exception 'not allowed for this staff'; end if;",'G2h','不在の登録：他の顧客のスタッフの不在を登録できた');

// ===== G3 関数内の app_role() の固定判定を、能力（has_cap）に置き換え
replaceIn('function','guard_rule_version',"if app_role() not in ('quality_lead','admin') then raise exception 'not allowed'; end if;","if not has_cap('rule_draft') then raise exception 'not allowed'; end if;",'G3a','ルール草案の編集：ロール固定→ rule_draft（品質責任者・管理者）');
replaceIn('function','check_decision',"if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;","if not has_cap('candidate_decide') then raise exception 'admin only'; end if;",'G3b','改善候補の判断：ロール固定→ candidate_decide（管理者）');
replaceIn('function','apply_rule_version',"if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;","if not has_cap('rule_apply') then raise exception 'admin only'; end if;",'G3c','ルールの適用：ロール固定→ rule_apply（管理者）');
replaceIn('function','rollback_rule',"if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;","if not has_cap('rule_apply') then raise exception 'admin only'; end if;",'G3d','ロールバック：ロール固定→ rule_apply（管理者）');
replaceIn('function','check_incident_close',"if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;","if not has_cap('incident_close') then raise exception 'admin only'; end if;",'G3e','事案の終了：ロール固定→ incident_close（管理者）');
replaceIn('function','check_label_confirmation',"if app_role() is distinct from 'quality_lead' or not has_cap('dataset_nominate') then","if not (has_cap('dataset_nominate') and has_cap('quality_review_handle')) then",'G3f','評価データのラベルの確認：ロール固定（品質責任者）→ dataset_nominate かつ quality_review_handle（品質責任者のみが両方を保有）');
replaceIn('function','execute_erasure',"if app_role() is distinct from 'admin' then raise exception 'admin only'; end if;","if not has_cap('erasure_execute') then raise exception 'admin only'; end if;",'G3g','削除の実行：ロール固定→ erasure_execute（管理者）');
replaceIn('function','create_post_attempt',"if app_role() is null or not app_can_access(d.client_id, d.store_id) then","if not has_cap('record_post') or not app_can_access(d.client_id, d.store_id) then",'G3h','投稿の開始：ロールの存在確認→ record_post（全ロール）');
replaceIn('function','check_selection_event',"if app_role() is null or not app_can_access(dr.client_id, dr.store_id)","if not app_can_access(dr.client_id, dr.store_id)",'G3i','候補の選択：ロールの存在確認を除去（has_cap の確認で足りる）');
replaceIn('function','check_body_confirmation',"if app_role() is null or not has_cap('edit_reply')","if not has_cap('edit_reply')",'G3j','本文なしの確認：ロールの存在確認を除去（has_cap の確認で足りる）');

// ===== G4 システム処理7件の記録（record_system_action）と、状態履歴への参照
replaceFunction('after_approval',`create or replace function after_approval() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; nxt draft_status; act uuid;
begin
  select current_status into cur from reply_drafts where id = new.draft_id;
  nxt := (case when new.decision = 'rejected' then 'rejected' else 'approved' end)::draft_status;
  act := record_system_action(new.client_id, 'after_approval', case when new.decision = 'rejected' then 'approval_rejected' else 'approval_decided' end,
                              'reply_drafts', new.draft_id, cur::text, nxt::text, 'approvals', new.id);
  perform set_config('app.actor', 'system', true);
  insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
    values (new.client_id, new.draft_id, cur, nxt, new.decided_by, new.reason, act);
  perform set_config('app.actor', '', true);
  return new;
end $$;`,'G4a','after_approval：承認・差し戻しの後の状態遷移を、システム処理として記録');
replaceFunction('after_judgment',`create or replace function after_judgment() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; cid uuid; act uuid;
begin
  if new.judgment = 'quality_review' then
    select current_status into cur from reply_drafts where id = new.draft_id;
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
      values (new.client_id, new.draft_id,
              case when 'staff_manual' = any(new.reason_codes) then 'staff_raised' else 'fact_check_needed' end,
              case new.source when 'staff' then 'staff' when 'model' then 'ai' else 'rule' end)
      returning id into cid;
    perform record_system_action(new.client_id, 'after_judgment', 'quality_review_case_opened', 'quality_review_cases', cid, null, 'open', 'generation_judgments', new.id);
    if cur in ('drafted','inspecting','needs_fix','awaiting_approval','approved') then
      act := record_system_action(new.client_id, 'after_judgment', 'judgment_quality_review', 'reply_drafts', new.draft_id, cur::text, 'quality_review', 'generation_judgments', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (new.client_id, new.draft_id, cur, 'quality_review', new.set_by, 'judgment: quality_review', act);
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;`,'G4b','after_judgment：品質責任者確認の案件の作成と状態遷移を、システム処理として記録');
replaceFunction('on_inspection_undetermined',`create or replace function on_inspection_undetermined() returns trigger language plpgsql security definer set search_path = public as $$
declare cur draft_status; d reply_drafts; cid uuid; act uuid;
begin
  if new.verdict = 'undetermined' then
    select d2.* into d from reply_drafts d2 join reply_versions v on v.draft_id = d2.id where v.id = new.version_id;
    perform set_config('app.actor', 'system', true);
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via, source_ref_type, source_ref_id)
      values (d.client_id, d.id, 'ai_undetermined', 'ai', 'inspection', new.id) returning id into cid;
    perform record_system_action(d.client_id, 'on_inspection_undetermined', 'quality_review_case_opened', 'quality_review_cases', cid, null, 'open', 'inspections', new.id);
    select current_status into cur from reply_drafts where id = d.id;
    if cur = 'inspecting' then
      act := record_system_action(d.client_id, 'on_inspection_undetermined', 'inspection_undetermined', 'reply_drafts', d.id, cur::text, 'quality_review', 'inspections', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, reason, system_action_id) values (d.client_id, d.id, cur, 'quality_review', 'inspection undetermined', act);
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return null;
end $$;`,'G4c','on_inspection_undetermined：検査の判定不能による案件の作成と状態遷移を、システム処理として記録');
replaceFunction('on_review_revision',`create or replace function on_review_revision() returns trigger language plpgsql security definer set search_path = public as $$
declare d record; prev_digest text; act uuid; p record; tid uuid;
begin
  perform set_config('app.actor', 'system', true);   -- v6.1 F7
  select body_digest into prev_digest from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1;
  if new.revision_no > 1 and (new.state = 'deleted' or new.body_digest is distinct from prev_digest or new.star is distinct from
      (select star from review_revisions where review_id = new.review_id and revision_no = new.revision_no - 1)) then
    -- 投稿前の返信：承認を停止（古い情報に基づく返信を承認・投稿させない）
    for d in select id, client_id, current_status from reply_drafts
             where review_id = new.review_id and current_status in ('drafted','inspecting','needs_fix','awaiting_approval','approved','needs_human','needs_recheck','rejected') loop
      act := record_system_action(d.client_id, 'on_review_revision', 'review_revised', 'reply_drafts', d.id, d.current_status::text, 'stale_review', 'review_revisions', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (d.client_id, d.id, d.current_status, 'stale_review', null, 'review revision ' || new.revision_no || ' (' || new.state || ')', act);
    end loop;
    -- 投稿済みの返信：状態は変えず、品質責任者の確認タスクを作る（作成を記録）
    for p in select p2.client_id, p2.draft_id from post_attempt_state s join post_attempts p2 on p2.id = s.attempt_id
             where p2.review_id = new.review_id and s.state = 'succeeded' loop
      insert into followup_tasks(client_id, kind, ref_type, ref_id)
        values (p.client_id, case when new.state = 'deleted' then 'review_deleted_after_post' else 'review_edited_after_post' end, 'reply_draft', p.draft_id)
        returning id into tid;
      perform record_system_action(p.client_id, 'on_review_revision', 'followup_task_created', 'followup_tasks', tid, null, 'open', 'review_revisions', new.id);
    end loop;
  end if;
  perform set_config('app.actor', '', true);   -- v6.1 F7
  return new;
end $$;`,'G4d','on_review_revision：口コミの変更による状態遷移・確認タスクの作成を、システム処理として記録（F7の設定は維持）');
replaceFunction('on_attempt_event',`create or replace function on_attempt_event() returns trigger language plpgsql security definer set search_path = public as $$
declare cur text; nxt text; a post_attempts; dcur draft_status; act uuid;
begin
  select state into cur from post_attempt_state where attempt_id = new.attempt_id for update;
  select * into a from post_attempts where id = new.attempt_id;
  nxt := case
    when cur = 'in_progress' and new.event = 'succeeded' then 'succeeded'
    when cur = 'in_progress' and new.event = 'failed' then 'failed'
    when cur = 'in_progress' and new.event = 'unknown' then 'unknown'
    when cur = 'in_progress' and new.event = 'abandoned' then 'abandoned'
    when cur = 'unknown' and new.event = 'confirmed_posted' then 'succeeded'
    when cur = 'unknown' and new.event = 'confirmed_not_posted' then 'failed'
    else null end;
  if nxt is null then raise exception 'invalid post event % in state %', new.event, cur; end if;
  if new.event = 'abandoned' and coalesce(btrim(new.note),'') = '' then raise exception 'reason required'; end if;
  update post_attempt_state set state = nxt, updated_at = now() where attempt_id = new.attempt_id;
  if nxt = 'succeeded' then
    -- 返信の状態は、状態イベント（遷移表：approved→posted は system のみ）を経由して更新する（不具合C：直接の更新を廃止）
    select current_status into dcur from reply_drafts where id = a.draft_id;
    perform set_config('app.actor', 'system', true);   -- 以降はシステム処理（状態遷移・事案の起票）
    if dcur = 'approved' then
      act := record_system_action(a.client_id, 'on_attempt_event', 'post_succeeded', 'reply_drafts', a.draft_id, 'approved', 'posted', 'post_attempt_events', new.id);
      insert into draft_status_events(client_id, draft_id, from_status, to_status, actor, reason, system_action_id)
        values (a.client_id, a.draft_id, 'approved', 'posted', null, 'post_succeeded', act);
    end if;
    if new.actual_digest is distinct from a.approved_body_digest then
      perform open_incident(a.client_id, 'posted_text_diverged', 'critical', 'posted text differs from approved text', 'post_attempt', a.id);   -- システムによる起票（G4h）
    end if;
    perform set_config('app.actor', '', true);
  end if;
  return new;
end $$;`,'G4e','on_attempt_event：投稿成功による「投稿済み」への遷移を、状態イベント経由・システム処理の記録つきに（不具合Cの状態更新部分）');
replaceFunction('check_fact_check_event',`create or replace function check_fact_check_event() returns trigger language plpgsql security definer set search_path = public as $$
declare r fact_check_requests; cid uuid;
begin
  select * into r from fact_check_requests where id = new.request_id;
  if auth.uid() is not null and not app_can_access(r.client_id) then raise exception 'not allowed for this client'; end if;   -- v6.2 G2i
  if new.status in ('cleared','unverifiable') and not has_cap('clear_fact_check') then raise exception 'quality lead only'; end if;
  if new.status = 'unverifiable' then
    insert into quality_review_cases(client_id, draft_id, reason_code, raised_via) values (r.client_id, r.draft_id, 'fact_unverifiable', 'rule') returning id into cid;
    perform record_system_action(r.client_id, 'check_fact_check_event', 'fact_unverifiable', 'quality_review_cases', cid, null, 'open', 'fact_check_events', new.id);
  end if;
  return new;
end $$;`,'G4f','check_fact_check_event：確認不能による案件の作成を、システム処理として記録。他の顧客の事実確認の記録を拒否（G2i）');
replaceFunction('open_case_for_sensitive',`create or replace function open_case_for_sensitive() returns trigger language plpgsql security definer set search_path = public as $$
declare dr reply_drafts; cid uuid;
begin
  if new.method = 'pending' then return null; end if;
  if new.class = 'sensitive' or new.uncertain then
    for dr in select * from reply_drafts where review_id = new.review_id and based_on_revision_id = new.review_revision_id
                 and current_status not in ('posted','closed_no_reply','stale_review') loop
      if not exists (select 1 from quality_review_cases q where q.draft_id = dr.id and q.reason_code in ('sensitive_case','classification_uncertain') and
           coalesce((select e.status from quality_review_events e where e.case_id = q.id order by e.created_at desc, e.id desc limit 1),'open') <> 'resolved') then
        insert into quality_review_cases(client_id, draft_id, reason_code, raised_via)
          values (dr.client_id, dr.id, case when new.uncertain then 'classification_uncertain' else 'sensitive_case' end, case when new.method = 'ai' then 'ai' else 'rule' end)
          returning id into cid;
        perform record_system_action(dr.client_id, 'open_case_for_sensitive', case when new.uncertain then 'classification_uncertain' else 'sensitive_classified' end,
                                     'quality_review_cases', cid, null, 'open', 'case_classifications', new.id);
      end if;
    end loop;
  end if;
  return null;
end $$;`,'G4g','open_case_for_sensitive：重大案件・判断困難の案件の作成を、システム処理として記録');


replaceFunction('open_incident',`create or replace function open_incident(p_client uuid, p_kind incident_kind, p_severity text, p_title text, p_ref_type text, p_ref uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; act uuid;
begin
  select i.id into v from incidents i join incident_links l on l.incident_id = i.id
   where i.client_id = p_client and i.kind = p_kind and l.ref_type = p_ref_type and l.ref_id = p_ref
     and coalesce((select e.status from incident_events e where e.incident_id = i.id order by e.created_at desc, e.id desc limit 1), 'reported') <> 'closed' limit 1;
  if v is not null then return v; end if;
  insert into incidents(client_id, kind, severity, title, detected_via) values (p_client, p_kind, p_severity, left(p_title, 200), 'audit') returning id into v;
  insert into incident_links(incident_id, ref_type, ref_id, role) values (v, p_ref_type, p_ref, 'affected');
  if auth.uid() is not null and current_setting('app.actor', true) is distinct from 'system' then
    insert into incident_events(incident_id, status, note, actor, actor_kind) values (v, 'reported', 'auto-opened: ' || p_kind::text, auth.uid(), 'human');   -- 人の操作による起票
  else
    -- システムによる起票：実行者は記録せず（主管理者を実行者にしない：不具合I）、システム処理として記録する
    act := record_system_action(p_client, 'open_incident', 'incident_opened', 'incidents', v, null, 'reported', p_ref_type, p_ref);
    insert into incident_events(incident_id, status, note, actor, actor_kind, system_action_id) values (v, 'reported', 'auto-opened: ' || p_kind::text, null, 'system', act);
  end if;
  insert into notification_outbox(kind, target_role, ref_type, ref_id) values ('incident_opened', 'quality_lead', 'incident', v), ('incident_opened', 'admin', 'incident', v);
  return v;
end $$;`,'G4h','open_incident：システムによる起票で、主管理者を実行者として記録していた（不具合I）。実行者なし・システム処理の記録つきに。主管理者がいない場合に起票が失敗する問題も解消（on_attempt_event の相違の起票で使用）');

// ===== G5 スタッフ数の表示用ビュー：person_ref を参照しない（person_ref は、利用者に公開しない列にするため）
replaceIn('view','v_lead_coverage','count(distinct s.person_ref)','count(distinct s.id)','G5a','v_lead_coverage：人数を、スタッフのIDで数える（表示用。承認の停止の判定は、別の関数〔coverage_blocks〕が person_ref で行い、変更なし）');
replaceIn('view','v_approval_queue','count(distinct s.person_ref)','count(distinct s.id)','G5b','v_approval_queue：承認できる品質責任者の数を、スタッフのIDで数える（表示用）');

// ===== G6〜G9：末尾の追補（ポリシー・権限・初期値・記録漏れの検出）
const CV="has_cap('candidate_view')",IM="has_cap('incident_manage')",AD="has_cap('admin_request')";
const POL=[ // [表, ポリシー名, 新しい条件, 理由]
 ['staff','p_staff',"id = auth.uid() or has_cap('staff_manage') or role = 'admin' or exists (select 1 from staff_assignments a where a.staff_id = staff.id and app_can_access(a.client_id))",'本人・同じ顧客の同僚・管理者（連絡先）のみ。管理者（staff_manage）は全員'],
 ['staff_assignments','p_assign',"staff_id = auth.uid() or app_can_access(client_id)",'本人の割当と、自分が担当する顧客の割当のみ（管理者は全件）'],
 ['staff_availability','p_avail',"staff_id = auth.uid() or has_cap('staff_manage') or (has_cap('handover_manage') and exists (select 1 from staff_assignments a where a.staff_id = staff_availability.staff_id and app_can_access(a.client_id)))",'本人・同じ顧客の同僚（引き継ぎの担当）・管理者のみ'],
 ['staff_availability_ends','p_avail_end',"ended_by = auth.uid() or has_cap('staff_manage') or (has_cap('handover_manage') and exists (select 1 from staff_availability v where v.id = availability_id))",'不在の記録が見える範囲に限定'],
 ['handover_requests','p_hand',"(has_cap('handover_manage') or has_cap('staff_manage')) and (client_id is null or app_can_access(client_id))",'顧客で絞る'],
 ['queue_claims','p_claims',`(has_cap('quality_review_handle') or ${AD}) and ((ref_type = 'approval' and exists (select 1 from reply_drafts d where d.id = ref_id and app_can_access(d.client_id, d.store_id))) or (ref_type = 'quality_review' and exists (select 1 from quality_review_cases c where c.id = ref_id and app_can_access(c.client_id))))`,'着手の記録：対象の返信・案件の顧客で絞る'],
 ['queue_claim_releases','p_claimr',`(has_cap('quality_review_handle') or ${AD}) and exists (select 1 from queue_claims c where c.id = claim_id)`,'着手の記録が見える範囲に限定'],
 ['admin_request_events','p_are',AD,'ロール固定→能力'],['admin_requests','p_ar',AD,'ロール固定→能力'],
 ['ai_call_results','p_aicr',`${CV} and exists (select 1 from ai_calls a where a.id = call_id and app_can_access(a.client_id))`,'ロール固定→能力。AI呼び出しの顧客で絞る'],
 ['ai_models','p_aim',CV,'ロール固定→能力（全社の設定）'],['ai_service_reviews','p_air',CV,'同上'],['ai_services','p_ai',CV,'同上'],
 ['anonymization_reviews','p_anon',`(has_cap('dataset_nominate') or ${AD}) and app_can_access(source_client_id)`,'元の顧客で絞る'],
 ['anonymized_texts','p_anon_txt',`(has_cap('dataset_nominate') or ${AD}) and exists (select 1 from anonymization_reviews r where r.id = anonymization_review_id and app_can_access(r.source_client_id))`,'元の顧客で絞る'],
 ['audit_log','p_audit',AD,'ロール固定→能力'],['row_history','p_hist',AD,'ロール固定→能力'],
 ['business_holidays','p_bhd',"client_id is null or app_can_access(client_id)",'顧客ごとのカレンダーは、その顧客のみ'],['business_hours','p_bh',"client_id is null or app_can_access(client_id)",'同上'],
 ['candidate_decisions','p_decide',`${CV} and exists (select 1 from improvement_candidates c where c.id = candidate_id and (c.client_id is null or app_can_access(c.client_id)))`,'ロール固定→能力。候補の顧客で絞る'],
 ['candidate_opinions','p_opin',`${CV} and exists (select 1 from improvement_candidates c where c.id = candidate_id and (c.client_id is null or app_can_access(c.client_id)))`,'同上'],
 ['client_ai_consents','p_cons',"has_cap('ai_service_manage') and app_can_access(client_id)",'顧客で絞る'],
 ['client_ai_restrictions','p_ai_restr',`(has_cap('ai_service_manage') or ${CV}) and app_can_access(client_id)`,'顧客で絞る'],
 ['client_restriction_events','p_cre',`(has_cap('quality_review_handle') or ${AD}) and app_can_access(client_id)`,'顧客で絞る'],
 ['corrective_action_events','p_cae',`${IM} and exists (select 1 from corrective_actions a join incidents i on i.id = a.incident_id where a.id = action_id and app_can_access(i.client_id))`,'ロール固定→能力。事案の顧客で絞る'],
 ['corrective_actions','p_ca',`${IM} and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id))`,'同上'],
 ['cross_store_authorizations','p_csa',AD,'ロール固定→能力'],
 ['dataset_activations','p_dsact',`${CV} and (client_id is null or app_can_access(client_id))`,'ロール固定→能力。顧客で絞る'],
 ['dataset_case_labels','p_dcl',`(has_cap('dataset_nominate') or ${AD}) and exists (select 1 from dataset_cases c where c.id = case_id and (c.client_id is null or app_can_access(c.client_id)))`,'評価データの顧客で絞る'],
 ['dataset_case_withdrawals','p_dcw',`(has_cap('dataset_nominate') or ${AD}) and exists (select 1 from dataset_cases c where c.id = case_id and (c.client_id is null or app_can_access(c.client_id)))`,'同上'],
 ['dataset_integrity_events','p_die',`(has_cap('dataset_nominate') or ${AD}) and exists (select 1 from dataset_versions v where v.id = dataset_version_id and (v.client_id is null or app_can_access(v.client_id)))`,'同上'],
 ['dataset_label_confirmations','p_dlc',`(has_cap('dataset_nominate') or ${AD}) and exists (select 1 from dataset_case_labels l join dataset_cases c on c.id = l.case_id where l.id = label_id and (c.client_id is null or app_can_access(c.client_id)))`,'同上'],
 ['edit_issue_links','p_eil',`${CV} and exists (select 1 from edit_records e where e.id = edit_record_id and app_can_access(e.client_id))`,'ロール固定→能力。修正の顧客で絞る'],
 ['erasure_external_tasks','p_ert',AD,'ロール固定→能力'],['erasure_ledger','p_erl',AD,'同上'],['erasure_request_events','p_ere',AD,'同上'],
 ['erasure_requests','p_er',`${AD} and app_can_access(client_id)`,'ロール固定→能力'],
 ['erasure_targets','p_er_tg',"(has_cap('erasure_intake') or has_cap('erasure_approve')) and exists (select 1 from erasure_requests r where r.id = request_id)",'削除要請が見える範囲に限定'],
 ['followup_task_events','p_followe',`${IM} and exists (select 1 from followup_tasks t where t.id = task_id and app_can_access(t.client_id))`,'ロール固定→能力。顧客で絞る'],
 ['generation_rule_versions','p_genrv',`${CV} and exists (select 1 from generation_runs g where g.id = generation_run_id and app_can_access(g.client_id))`,'同上'],
 ['incident_events','p_incev3',`${IM} and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id))`,'同上'],
 ['incident_links','p_incl',`${IM} and exists (select 1 from incidents i where i.id = incident_id and app_can_access(i.client_id))`,'同上'],
 ['inspection_rule_versions','p_insrv',`${CV} and exists (select 1 from inspections i where i.id = inspection_id and app_can_access(i.client_id))`,'同上'],
 ['integration_ingest_log','p_ing',`${IM} and app_can_access(client_id, store_id)`,'顧客で絞る'],
 ['integration_sync_state','p_isync',`${IM} and exists (select 1 from stores s where s.id = store_id and app_can_access(s.client_id, s.id))`,'店舗の顧客で絞る'],
 ['issue_tags','p_tags',CV,'ロール固定→能力（全社の設定）'],
 ['keyword_usage_records','p_kwuse',`(has_cap('quality_review_handle') or ${CV}) and app_can_access(client_id, store_id)`,'顧客で絞る'],
 ['legal_reviews','p_legal',`(has_cap('legal_review_record') or ${AD}) and (client_id is null or app_can_access(client_id))`,'顧客で絞る'],
 ['monitoring_evaluations','p_moneval',`${CV} and exists (select 1 from rule_monitorings m where m.id = monitoring_id and (m.client_id is null or app_can_access(m.client_id)))`,'ロール固定→能力。顧客で絞る'],
 ['policy_settings','p_policy',CV,'ロール固定→能力'],
 ['prompt_template_versions','p_ptv',CV,'同上'],['prompt_templates','p_pt',CV,'同上'],
 ['regression_runs','p_runs',`${CV} and exists (select 1 from dataset_versions v where v.id = dataset_version_id and (v.client_id is null or app_can_access(v.client_id)))`,'ロール固定→能力。評価データの顧客で絞る'],
 ['regression_results','p_results',`${CV} and exists (select 1 from regression_runs r where r.id = run_id)`,'同上（実行が見える範囲）'],
 ['regression_run_finals','p_finals',`${CV} and exists (select 1 from regression_runs r where r.id = run_id)`,'同上'],
 ['retention_policies','p_ret',`(${AD} or has_cap('erasure_intake')) and (client_id is null or app_can_access(client_id))`,'顧客で絞る'],
 ['rule_applications','p_apps',`${CV} and exists (select 1 from rule_sets r where r.id = rule_set_id and (r.client_id is null or app_can_access(r.client_id)))`,'ロール固定→能力。ルールの顧客で絞る'],
 ['rule_monitorings','p_mon',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['rule_result_views','p_views',AD,'ロール固定→能力'],
 ['rule_sources','p_src',CV,'ロール固定→能力（全社の根拠）'],
 ['rule_version_edits','p_rve',`${CV} and exists (select 1 from rule_set_versions v where v.id = rule_set_version_id and (v.client_id is null or app_can_access(v.client_id)))`,'ロール固定→能力。顧客で絞る'],
 ['rule_version_sources','p_rvs',`${CV} and exists (select 1 from rule_set_versions v where v.id = rule_set_version_id and (v.client_id is null or app_can_access(v.client_id)))`,'同上'],
 ['system_flags','p_flags',"has_cap('posting_stop')",'ロール固定→能力（品質責任者・管理者）'],
 // 顧客で絞ってあるが、ロール固定の判定が残っていたもの
 ['rule_sets','p_rule_sets',`${CV} and (client_id is null or app_can_access(client_id))`,'ロール固定→能力'],
 ['rule_set_versions','p_rule_vers',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['dataset_versions','p_ds',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['dataset_cases','p_cases',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['dataset_candidates','p_dscand',`${CV} and app_can_access(client_id)`,'同上'],
 ['analysis_runs','p_analysis',`${CV} and app_can_access(client_id)`,'同上'],
 ['improvement_candidates','p_cand',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['candidate_evidence','p_evid',`${CV} and (client_id is null or app_can_access(client_id))`,'同上'],
 ['content_blobs','p_blobs',"app_can_access(client_id) and (kind <> 'reviewer_identity' or has_cap('edit_reply'))",'ロールの存在確認→能力（全ロールが保有）'],
 ['incidents','p_inc3',`${IM} and app_can_access(client_id)`,'同上'],
 ['followup_tasks','p_follow',`${IM} and app_can_access(client_id)`,'同上'],
 ['ai_calls','p_aic',`${CV} and app_can_access(client_id)`,'同上'],
 ['redaction_reports','p_red',`${CV} and app_can_access(client_id)`,'同上'],
];
let add=`

-- =====================================================================
-- v6.2 追補（2026-12-11）：セキュリティ（顧客の分離・関数の実行権限）、app_role() の置き換え、policy_settings の初期値、システム処理の記録漏れの検出
-- 修正の記録：統合版v6.2-修正記録.json／移行仕様/35
-- =====================================================================

-- ---------- G6 ポリシーの置き換え（app_role() の固定判定 → has_cap、顧客に紐づく行は app_can_access） ----------
`;
for(const [tb,pn,q,why] of POL){add+=`drop policy if exists ${pn} on ${tb};\ncreate policy ${pn} on ${tb} for select to authenticated using (${q});   -- ${why}\n`;rec.push({id:'G6',kind:'ポリシーの置き換え',target:tb+'.'+pn,what:why,new:q})}
add+=`
-- ---------- G7 スタッフの列の公開範囲：person_ref（内部の識別子）は、利用者（authenticated）に公開しない（service_role のみ） ----------
revoke select on staff from authenticated;
grant select (id, display_name, role, active, created_at, is_primary_admin) on staff to authenticated;

-- ---------- G8 関数の実行権限（F6の見直し）：利用者には、ポリシー・ビューが呼ぶ8関数（9署名）のみ。内部の関数は service_role のみ ----------
revoke execute on all functions in schema public from authenticated;
grant execute on function app_can_access(uuid, uuid), app_role(), business_minutes(timestamptz, timestamptz), business_minutes(timestamptz, timestamptz, uuid),
  current_case_class(uuid), has_cap(text), is_available(uuid, timestamptz), policy(text), reply_participants(uuid) to authenticated;
grant execute on all functions in schema public to service_role;
alter default privileges in schema public revoke execute on functions from authenticated;

-- ---------- G9 policy_settings の初期値：確定済みの SLA のみ（営業時間）。他の6キーは、根拠がないため投入しない ----------
insert into policy_settings(key, value, reason) values
  ('sla.quality_review_hours', '4', 'initial_decision'),
  ('sla.approval_hours', '8', 'initial_decision'),
  ('sla.long_wait_hours', '24', 'initial_decision');

-- ---------- G10 システム処理の記録漏れの検出：システムが作成した品質責任者確認の案件（raised_via＝ai／rule）も対象に追加 ----------
create or replace view v_system_action_gaps with (security_invoker = true) as
  select 'draft_status_events'::text as source_table, e.id as row_id, e.client_id, e.created_at from draft_status_events e where e.actor_kind = 'system' and e.system_action_id is null
  union all select 'incident_events', i.id, null::uuid, i.created_at from incident_events i where i.actor_kind = 'system' and i.system_action_id is null
  union all select 'reply_candidate_selection_events', s.id, s.client_id, s.created_at from reply_candidate_selection_events s where s.actor_kind = 'system' and s.system_action_id is null
  union all select 'quality_review_cases', q.id, q.client_id, q.created_at from quality_review_cases q
    where q.raised_via in ('ai','rule') and not exists (select 1 from system_action_log l where l.target_table = 'quality_review_cases' and l.target_id = q.id);
`;
rec.push({id:'G7',kind:'列の権限',target:'staff.person_ref',what:'利用者に公開しない（service_role のみ）'});
rec.push({id:'G8',kind:'関数の実行権限',target:'全関数',what:'利用者は8関数（9署名）のみ。他は service_role のみ'});
rec.push({id:'G9',kind:'初期データ',target:'policy_settings',what:'SLA 3キー（4・8・24営業時間）のみ投入。他6キーは未設定のまま'});
rec.push({id:'G10',kind:'ビューの置き換え',target:'v_system_action_gaps',what:'システムが作成した品質責任者確認の案件の記録漏れも検出'});
t+=add;
const hdr=`-- =====================================================================
-- 統合版v6.2 DDL案（暫定の検証基準版 v6.1 の修正版。【検証用】）。入力：統合版v6.1（sha256=${inHash}）。v6.1 は変更していない。
-- 修正：${rec.length}件（G1〜G10。詳細は 統合版v6.2-修正記録.json と 移行仕様/35）。削除処理（バックアップ確認記録がない場合）は、設計上の問題点の報告を先に行うため、変更していない
-- =====================================================================
`;
fs.writeFileSync(OUT,hdr+t);
fs.writeFileSync(LOG,JSON.stringify({input:'統合版v6.1-DDL案.sql',inputSha256:inHash,output:'統合版v6.2-DDL案.sql',outputSha256:cp.execSync('sha256sum "'+OUT+'"').toString().slice(0,64),records:rec},null,1));
console.log('修正',rec.length,'件', '出力', OUT);
