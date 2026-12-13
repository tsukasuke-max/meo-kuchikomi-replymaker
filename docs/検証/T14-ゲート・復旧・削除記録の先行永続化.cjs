// 検証14（v6.3）：ゲート・復旧手段・削除記録の先行永続化・復元と再適用（R1〜R10）・異常系（F1〜F8）・記録簿の保護・service_role の経路
// 「サーバーの役割の模擬」：記録簿への書き込み・読み戻し・受領の記録・照合を行う試験の道具（アプリのコードの実装ではない）。架空データのみ。
// 使い方：node T14-....cjs <フェーズ：pre|op>   pre＝運用開始の宣言の前、op＝宣言後（先行永続化・R・F）
const fs=require('fs'),cp=require('child_process'),crypto=require('crypto');
const PGBIN='C:/Users/info/pgverify/pg_extract/pgsql/bin/',W='C:/Users/info/pgverify/work/',J='C:/Users/info/pgverify/journal-v63/',BK='C:/Users/info/pgverify/backup-v63/';
const PGPASS=fs.readFileSync(W+'pgpass.txt','utf8').trim(),RPASS=fs.readFileSync(W+'recovery_pass_dummy.txt','utf8').trim(),KEY=fs.readFileSync(W+'journal_key_dummy.txt','utf8').trim();
const DB='pgverify_v63',RDB='pgverify_v63_restore',PHASE=process.argv[2]||'pre',RUN=process.argv[3]||'x';
const A='aaaaaaaa-0000-0000-0000-000000000001',B='bbbbbbbb-0000-0000-0000-000000000001',SA='aaaaaaaa-0000-0000-0000-0000000000a1',SB='bbbbbbbb-0000-0000-0000-0000000000b1';
const U={admin1:'11111111-0000-0000-0000-000000000001',admin2:'11111111-0000-0000-0000-000000000002',qlA1:'11111111-0000-0000-0000-000000000003',qlA2:'11111111-0000-0000-0000-000000000004',opA:'11111111-0000-0000-0000-000000000005',opB:'11111111-0000-0000-0000-000000000006',qlB1:'11111111-0000-0000-0000-000000000007'};
const results=[];
function T(grp,name,ok,detail){results.push({grp,name,ok:!!ok,detail:String(detail===undefined?'':detail).slice(0,280)});console.log((ok?'合格 ':'不合格 ')+name+(ok?'':' ｜ '+String(detail).slice(0,150)))}
function run(exe,args,env){return cp.spawnSync(PGBIN+exe,args,{encoding:'utf8',env:{...process.env,PGCLIENTENCODING:'UTF8',...env}})}
function sql(db,text,o={}){const {user='postgres',pw=PGPASS}=o;fs.writeFileSync(W+'_h'+RUN+'.sql',text,'utf8');const r=run('psql.exe',['-h','localhost','-p','54329','-U',user,'-d',db,'-At','-q','-v','ON_ERROR_STOP=1','-f',W+'_h'+RUN+'.sql'],{PGPASSWORD:pw});return {ok:r.status===0,out:(r.stdout||'').trim(),err:(r.stderr||'').trim()}}
const asU=(uid,role,body)=>`do $$ begin perform set_config('request.jwt.claim.sub','${uid||''}',false); end $$;\n${role?`set role ${role};\n`:''}${body}`;
const val=(db,text,o)=>{const r=sql(db,text,o);if(!r.ok)throw new Error(r.err);return r.out};
const REC=(db,fn,o={})=>sql(db,`select ${fn}::text;`,{user:'recovery_operator',pw:RPASS,...o});
// ---------- 記録簿（DB外・模擬） ----------
const JF=J+'erasure-journal.jsonl';
const tok=s=>crypto.createHmac('sha256',KEY).update(String(s)).digest('hex');
const canon=(e,prev)=>[prev,e.seq,e.phase,e.request_token??'',e.targets_digest??'',e.mode??'',e.scope??'',(e.review_tokens||[]).join(','),e.ts].join('|');
const ehash=(e,prev,key=KEY)=>crypto.createHmac('sha256',key).update(canon(e,prev)).digest('hex');
const J_={
 readAll(path=JF,key=KEY){if(!fs.existsSync(path))throw new Error('journal unreadable (missing)');const ls=fs.readFileSync(path,'utf8').split('\n').filter(Boolean);let prev='';const out=[];ls.forEach((l,i)=>{let e;try{e=JSON.parse(l)}catch(x){throw new Error('journal corrupted at line '+(i+1))}
   if((e.prev_hash||'')!==prev||e.seq!==i+1||e.entry_hash!==ehash(e,prev,key))throw new Error('journal chain invalid at line '+(i+1));prev=e.entry_hash;out.push(e)});return out},
 append(f,o={}){ // 冪等（同じ要請・同じ段階は、既存の行を返す）。fsync・読み戻しの一致を確認してから、返す
   const all=fs.existsSync(JF)?J_.readAll():[];
   if(f.phase!=='recovery'){const ex=all.find(e=>e.phase===f.phase&&e.request_token===f.request_token);if(ex)return ex}
   const prev=all.length?all[all.length-1].entry_hash:'';const e={seq:all.length+1,prev_hash:prev,ts:new Date().toISOString(),...f};e.entry_hash=ehash(e,prev);
   const line=JSON.stringify(e);const fd=fs.openSync(JF,'a');fs.writeSync(fd,line+'\n');fs.fsyncSync(fd);fs.closeSync(fd);
   if(o.tamperAfterWrite){const s=fs.readFileSync(JF,'utf8');fs.writeFileSync(JF,s.replace(/.\n$/,'x\n'))}
   const back=J_.readAll();const last=back[back.length-1];if(JSON.stringify(last)!==line)throw new Error('journal read-back mismatch');return last},
 lastErasureSeq(){try{const a=J_.readAll().filter(e=>['intent','completed','aborted'].includes(e.phase));return a.length?Math.max(...a.map(e=>e.seq)):0}catch(x){return null}}
};
// ---------- サーバーの役割の模擬：削除の3段階（準備→意図の永続化→DBの削除→完了の永続化）。再実行しても安全 ----------
function svcCall(uid,body){return sql(DB,asU(uid,'service_role',body))}
function serverErase(req,adminUid,o={}){
  const st=JSON.parse(val(DB,asU('','service_role',`select erasure_status('${req}')::text;`)));
  const prep=JSON.parse(val(DB,asU('','service_role',`select prepare_erasure('${req}')::text;`)));
  const base={request_token:tok(req),targets_digest:prep.targets_digest,mode:prep.mode,scope:prep.scope,review_tokens:prep.review_ids.map(tok)};
  let intent;
  if(!st.phases.includes('intent')||!fs.existsSync(JF)||!J_.readAll().find(e=>e.phase==='intent'&&e.request_token===base.request_token)){
    intent=J_.append({phase:'intent',...base},{tamperAfterWrite:o.tamperIntent});   // ② 意図の永続化（失敗すれば例外＝DBは、変更しない）
    if(o.stopAfterJournalIntent)return {stage:'intent_journaled'};
    val(DB,asU('','service_role',`select record_journal_receipt('${req}','intent',${intent.seq},'${intent.entry_hash}','${intent.targets_digest}');`));
  } else {intent=J_.readAll().find(e=>e.phase==='intent'&&e.request_token===base.request_token);
    if(!st.phases.includes('intent'))val(DB,asU('','service_role',`select record_journal_receipt('${req}','intent',${intent.seq},'${intent.entry_hash}','${intent.targets_digest}');`))}
  if(o.stopAfterReceipt)return {stage:'intent_receipted'};
  if(!st.executed){const r=sql(DB,asU(adminUid,'service_role',(o.failDb?`set verify.fail_erasure = 'on';\n`:'')+`select execute_erasure('${req}');`));if(!r.ok)return {stage:'execute_failed',err:r.err}}
  if(o.crashAfterExecute)return {stage:'executed'};
  const comp=J_.append({phase:'completed',request_token:base.request_token,targets_digest:base.targets_digest,mode:base.mode,scope:base.scope,review_tokens:base.review_tokens});   // ④（失敗しても、①〜③は有効）
  val(DB,asU('','service_role',`select record_journal_receipt('${req}','completed',${comp.seq},'${comp.entry_hash}',null);`));
  return {stage:'completed',intent,comp};
}
// ---------- 架空データ ----------
let seqId=PHASE==='op'?0x800:0xf00;   // pre と op は同じDBを使うため、IDの範囲を分ける
function ids(client){seqId++;const p=client===A?'aaaaaaaa':'bbbbbbbb';const h=n=>`${p}-0000-0000-0000-f${seqId.toString(16).padStart(3,'0')}${n}000000`;return {rv:h('01'),rev:h('02'),dr:h('03'),ver:h('04'),req:h('05'),n:seqId}}
function mkReview(client,store,staff){const i=ids(client);const tag=(client===A?'A':'B')+i.n;
  const s=`select store_content('${client}','review_body','synthetic review body ${tag}') as bb \\gset
select store_content('${client}','reply_body','synthetic reply body ${tag}') as rb \\gset
select set_config('request.jwt.claim.sub','',false);
insert into reviews(id,client_id,store_id,review_type) values ('${i.rv}','${client}','${store}','standard');
insert into review_revisions(id,client_id,review_id,revision_no,state,star,observed_via,body_state,body_content_id,body_digest,observed_by) values ('${i.rev}','${client}','${i.rv}',1,'active',4,'manual_import','present',:'bb','dg-${tag}','${staff}');
insert into reply_drafts(id,client_id,store_id,review_id,based_on_revision_id,assignee) values ('${i.dr}','${client}','${store}','${i.rv}','${i.rev}','${staff}');
insert into reply_versions(id,client_id,draft_id,version_no,kind,body_content_id,body_digest,char_count,count_method_version,author) values ('${i.ver}','${client}','${i.dr}',1,'manual',:'rb','dgr-${tag}',10,'v1','${staff}');`;
  val(DB,s);return i}
function mkRequest(client,reviews,mode,i0){const i=i0||ids(client);
  val(DB,asU(U.admin1,null,`insert into erasure_requests(id,client_id,received_at,channel,subject_hmac,mode,scope) values ('${i.req}','${client}',now(),'test','hmac-synthetic','${mode||'erase'}','review_and_derived');
${reviews.map(r=>`insert into erasure_targets(request_id,review_id) values ('${i.req}','${r.rv}');`).join('\n')}
select set_config('request.jwt.claim.sub','${U.admin2}',false);
insert into erasure_request_events(request_id,status) values ('${i.req}','approved');`));return i.req}
const activeBlobs=(db,rv)=>+val(db,`select count(*) from content_blobs b where b.status='active' and b.body is not null and (b.id in (select body_content_id from review_revisions where review_id='${rv}') or b.id in (select v.body_content_id from reply_versions v join reply_drafts d on d.id=v.draft_id where d.review_id='${rv}'));`);
const snapRv=(db,rvs)=>val(db,`select count(*)||':'||md5(string_agg(c.id::text||c.status||coalesce(c.body,''),',' order by c.id)) from content_blobs c where c.id in (select body_content_id from review_revisions where review_id in (${rvs.map(x=>"'"+x+"'").join(',')}) and body_content_id is not null);`);
const snap=(db,client)=>val(db,`select count(*)||':'||md5(string_agg(id::text||status||coalesce(body,''),',' order by id)) from content_blobs where client_id='${client}';`);
const gateOpen=(db)=>val(db,`select open from app_gate;`)==='t';
const asVisible=(db,uid,tbl)=>+val(db,asU(uid,'authenticated',`select count(*) from ${tbl};`).replace(/\n$/,''));
function record(){ // 結果を、検証用の表（verify.results）へ記録
  const q=results.map(r=>`($q$${r.grp}$q$,$q$${r.name}$q$,$q$${r.ok?'成功':'期待どおり'}$q$,$q$${r.ok?'合格':'不合格'}$q$,$q$${r.detail}$q$)`).join(',\n');
  val(DB,`insert into verify.results(grp,name,expected,outcome,detail) values ${q};`)}
// ---------- 準備：journal の退避（削除しない。名前を変えて保存） ----------
function resetJournal(){fs.mkdirSync(J+'archive',{recursive:true});if(fs.existsSync(JF)){fs.renameSync(JF,J+'archive/erasure-journal-'+Date.now()+'.jsonl')}fs.writeFileSync(JF,'')}
// =====================================================================================
function pre(){
  console.log('--- フェーズ pre（運用開始の宣言の前）');
  // P1 復旧ロールの最小権限・接続の制限
  let r=sql(DB,'select count(*) from reviews;',{user:'recovery_operator',pw:RPASS});T('復旧手段','recovery_operator は、表を直接読めない（最小権限）',!r.ok&&/permission denied/.test(r.err),r.err);
  for(const f of ["store_content('"+A+"','reply_body','x')","execute_erasure(gen_random_uuid())","app_role()","has_cap('edit_reply')","record_system_action('"+A+"','a','b','c',gen_random_uuid(),null,null)"]){r=sql(DB,`select ${f};`,{user:'recovery_operator',pw:RPASS});T('復旧手段','recovery_operator は、recovery_* 以外の関数を実行できない：'+f.split('(')[0],!r.ok&&/permission denied/.test(r.err),r.err)}
  r=sql(DB,"select recovery_guard('op-test','x');",{user:'recovery_operator',pw:RPASS});T('復旧手段','recovery_operator は、内部の recovery_guard を直接呼べない',!r.ok&&/permission denied/.test(r.err),r.err);
  for(const d of ['pgverify_v6','postgres']){r=sql(d,'select 1;',{user:'recovery_operator',pw:RPASS});T('復旧手段','recovery_operator は、他のデータベース（'+d+'）に接続できない（pg_hba）',!r.ok&&/pg_hba|reject|FATAL/i.test(r.err),r.err)}
  for(const role of ['authenticated','service_role','anon']){r=sql(DB,`set role ${role};\nselect recovery_close_gate('op-test','x');`);T('復旧手段','アプリのロール（'+role+'）は、recovery_* を実行できない',!r.ok&&/permission denied/.test(r.err),r.err)}
  r=sql(DB,`select recovery_close_gate('op-test','x');`);T('復旧手段','スーパーユーザー（postgres）の接続でも、recovery_* は実行できない（session_user が recovery_operator のみ）',!r.ok&&/only available to the recovery_operator/.test(r.err),r.err);
  r=REC(DB,`recovery_close_gate('X','x')`);T('復旧手段','操作者の識別名（3〜40文字のコード）がなければ、復旧操作はできない',!r.ok&&/operator identifier/.test(r.err),r.err);
  T('復旧手段','（前提）ゲートは、開いている',gateOpen(DB));
  // P2 ゲートの閉鎖：D4（全表の制限的ポリシー）と、閲覧・書き込みの禁止
  const before={rev:asVisible(DB,U.admin1,'reviews'),stf:asVisible(DB,U.qlA1,'staff'),blobsA:asVisible(DB,U.opA,'content_blobs')};
  T('ゲート','（閉鎖前）管理者・品質責任者・操作者は、読める',before.rev>0&&before.stf>0&&before.blobsA>0,JSON.stringify(before));
  r=REC(DB,`recovery_check_journal('op-alice', false, null)`);let jr=r.ok?JSON.parse(r.out):{};
  T('ゲート','記録簿が読めない場合は、安全側（閉鎖）：照合の結果が journal_unreadable',r.ok&&jr.verdict==='journal_unreadable'&&jr.open===false,r.out||r.err);
  T('ゲート','ゲートが閉じている（app_gate）',!gateOpen(DB));
  const tbls=['reviews','content_blobs','staff','staff_assignments','notification_outbox','reply_drafts','incidents','audit_log','policy_settings','erasure_requests','app_gate'];
  for(const [who,uid] of [['管理者',U.admin1],['品質責任者A',U.qlA1],['操作者A',U.opA]]){
    const bad=[];for(const t of tbls){const n=asVisible(DB,uid,t);if(t==='app_gate'){if(n!==1)bad.push(t+'='+n)}else if(n!==0)bad.push(t+'='+n)}
    T('ゲート','閉鎖中は、'+who+'（authenticated）は、全ての表を読めない（'+(tbls.length-1)+'表。app_gate のみ読める）',bad.length===0,bad.join(','))}
  r=sql(DB,asU(U.admin1,'authenticated',`select app_role() is null, has_cap('admin_request'), app_can_access('${A}');`));T('ゲート','閉鎖中は、app_role＝NULL・has_cap＝偽・app_can_access＝偽（管理者でも）',r.ok&&r.out==='t|f|f',r.out||r.err);
  {const n1=asVisible(DB,U.admin1,'policy_settings'),n2=asVisible(DB,U.admin1,'staff');T('ゲート','閉鎖中は、設定値・スタッフの表も読めない',n1===0&&n2===0,n1+'|'+n2)}
  for(const [nm,body] of [['AIの呼び出し',`select begin_ai_call('${A}','generation',null,null,null,'{}','x','{}',null,'synthetic');`],['保管庫への書き込み',`select store_content('${A}','reply_body','x');`],['削除の準備',`select prepare_erasure(gen_random_uuid());`],['受領の記録',`select record_journal_receipt(gen_random_uuid(),'intent',1,repeat('a',64),'x');`],['削除の実行',`select execute_erasure(gen_random_uuid());`]]){
    r=sql(DB,asU(U.admin1,'service_role',body));T('ゲート','閉鎖中は、サーバー側の書き込み系の関数も拒否：'+nm,!r.ok&&/gate closed|admin only/.test(r.err),r.err)}
  r=sql(DB,asU(U.admin1,'service_role',`select create_post_attempt(gen_random_uuid(),'manual','initial',now());`));T('ゲート','閉鎖中は、投稿の開始も拒否',!r.ok&&/gate closed|not allowed|violates|null/.test(r.err),r.err);
  r=sql(DB,asU(U.admin1,'authenticated',`insert into reviews(client_id,store_id,review_type) values ('${A}','${SA}','standard');`));T('ゲート','閉鎖中は、authenticated の書き込みは、拒否（権限）',!r.ok&&/permission denied|row-level/.test(r.err),r.err);
  // service_role の読み取りの経路（RLS迂回）：ゲートでは止まらない＝既知の残存リスク
  const sr=+val(DB,asU('','service_role','select count(*) from reviews;'));T('service_role','（既知の残存リスク）service_role は、RLSを迂回するため、閉鎖中でも読み取りできる（件数＝'+sr+'）。サーバー側で、鍵を管理する必要',sr>0,sr);
  const sd=sql(DB,asU('','service_role','delete from audit_log;'));T('service_role','service_role も、追記専用の表（監査ログ）は、削除できない（トリガー）',!sd.ok&&/append-only|not allowed/.test(sd.err),sd.err);
  // 復旧手段は、閉鎖中でも動く（復旧不能になる構造がない）
  r=REC(DB,`recovery_verify_journal('op-alice','[]'::jsonb,'${KEY}')`);T('復旧手段','閉鎖中でも、復旧の関数は動く（記録簿の連鎖の検証：空の記録簿）',r.ok&&JSON.parse(r.out).valid===true,r.out||r.err);
  r=REC(DB,`recovery_open_gate('op-alice')`);T('復旧手段','再適用の完了の前は、ゲートを開けない（迂回手段なし。拒否は値で返り、監査に残る）',r.ok&&JSON.parse(r.out).open===false&&/cannot be opened before the reapply/.test(r.out),r.out||r.err);
  T('復旧手段','（確認）再適用の完了の前は、ゲートは閉じたまま',!gateOpen(DB));
  r=REC(DB,`recovery_finish_reapply('op-alice','[]'::jsonb,'${KEY}',0)`);T('復旧手段','再適用（対象なし）の完了の確認ができる',r.ok&&JSON.parse(r.out).complete===true,r.out||r.err);
  r=REC(DB,`recovery_open_gate('op-alice')`);T('復旧手段','完了後は、ゲートを開ける',r.ok&&JSON.parse(r.out).open===true,r.out||r.err);
  const after={rev:asVisible(DB,U.admin1,'reviews'),stf:asVisible(DB,U.qlA1,'staff')};T('ゲート','開放後は、通常運用に戻る（管理者・品質責任者が読める）',after.rev===before.rev&&after.stf===before.stf,JSON.stringify(after));
  const aud=val(DB,`select string_agg(operation||':'||result_code, ', ' order by id) from recovery_audit_log;`);
  T('復旧の監査','復旧操作（照合・閉鎖・検証・開放の拒否・完了・開放）が、すべて監査の表に記録されている',/check_journal:journal_unreadable/.test(aud)&&/verify_journal:chain_valid/.test(aud)&&/open_gate:refused_reapply_not_completed/.test(aud)&&/finish_reapply:complete/.test(aud)&&/open_gate:opened/.test(aud),aud);
  T('復旧の監査','復旧操作の記録は、監査ログ（連鎖ハッシュ）にも記録されている',+val(DB,`select count(*) from recovery_audit_log l where not exists (select 1 from audit_log a where a.table_name='recovery_audit_log' and a.row_id=l.id::text);`)===0);
  r=sql(DB,'update recovery_audit_log set result_code = $$x$$;');T('復旧の監査','復旧操作の記録は、更新できない（追記専用）',!r.ok&&/append-only/.test(r.err),r.err);
  // P3 バックアップの期限管理の分離：確認記録がない場合は「未確認」。削除そのものは実行する
  const a1=mkReview(A,SA,U.opA),b1=mkReview(B,SB,U.opB),bBefore=snap(DB,B);
  val(DB,asU(U.admin1,null,`insert into policy_settings(key,value,reason) values ('backup.retention_days','7','synthetic_test_value');`));   // 設定値があっても、期限の計算には使われないことの確認
  const req=mkRequest(A,[a1],'erase');
  T('削除と期限','（前提）削除の前は、本文が有効',activeBlobs(DB,a1.rv)===2,activeBlobs(DB,a1.rv));
  T('削除と期限','（前提）バックアップの確認記録はない',+val(DB,'select count(*) from backup_attestations;')===0);
  r=sql(DB,asU(U.admin1,'service_role',`select execute_erasure('${req}');`));T('削除と期限','確認記録がなくても、個人情報の削除は実行される（バックアップの期限と分離）',r.ok,r.err);
  T('削除と期限','削除後は、本文が残っていない',activeBlobs(DB,a1.rv)===0);
  const led=val(DB,`select backup_status||'|'||coalesce(backup_purge_due_at::text,'null')||'|'||coalesce(backup_attestation_id::text,'null') from erasure_ledger where request_id='${req}';`);
  T('削除と期限','バックアップの状態は「未確認」で記録（期限なし・確認記録なし）',led==='unconfirmed|null|null',led);
  T('削除と期限','バックアップ期限の外部タスクが「未確認」で作られる（期限なし）',+val(DB,`select count(*) from erasure_external_tasks where request_id='${req}' and kind='backup_expiry' and note='unconfirmed' and due_on is null and status='open';`)===1);
  T('削除と期限','管理者への全社の通知（バックアップの確認）が作られる',+val(DB,`select count(*) from notification_outbox where scope='global' and ref_type='erasure_request' and ref_id='${req}';`)===1);
  T('削除と期限','policy_settings の backup.retention_days（7）が設定されていても、期限の計算には使われない（確認記録のみ）',+val(DB,`select count(*) from policy_settings where key='backup.retention_days';`)>=1&&led.startsWith('unconfirmed|null'),led);
  T('削除と期限','削除の実行が、システム処理として記録される（バックアップ未確認の理由）',+val(DB,`select count(*) from system_action_log where job_name='execute_erasure' and reason_code='erasure_executed_backup_unconfirmed' and target_id='${req}';`)===1);
  T('顧客の分離（削除）','顧客Aの削除が、顧客Bのデータに影響しない（顧客Bの保管庫の状態が同一）',snap(DB,B)===bBefore);
}
// =====================================================================================
function op(){
  console.log('--- フェーズ op（運用開始の宣言の後）');
  resetJournal();
  // 運用開始の宣言（前提：管理者2名・主管理者1名・品質責任者2名・バックアップ確認記録・保持方針）
  let r=sql(DB,asU(U.admin1,null,`update staff set is_primary_admin = true where id = '${U.admin1}';
insert into backup_attestations(retention_days,pitr_enabled,evidence_ref,verified_by,valid_until) values (30,false,'synthetic-evidence-ref','${U.admin1}',current_date + 60);
insert into retention_policies(scope,kind,months) values ('default','replied',12);
select declare_operational(gen_random_uuid());`));T('運用開始','運用開始の宣言ができる（前提：管理者2名・主管理者・品質責任者2名・バックアップ確認記録・保持方針）',r.ok,r.err);
  // O1 受領がなければ、削除を確定しない
  const f1=mkReview(A,SA,U.opA),b0=mkReview(B,SB,U.opB);let bSnap='';const q1=mkRequest(A,[f1],'erase');
  r=sql(DB,asU(U.admin1,'service_role',`select execute_erasure('${q1}');`));T('先行永続化','受領（記録簿への永続化の確認）がなければ、削除を実行しない（宣言後）',!r.ok&&/journal intent receipt required/.test(r.err),r.err);
  T('先行永続化','拒否された場合、DBは変更されない（本文が有効のまま・実施記録なし）',activeBlobs(DB,f1.rv)===2&&+val(DB,`select count(*) from erasure_ledger where request_id='${q1}';`)===0);
  const prep=JSON.parse(val(DB,asU('','service_role',`select prepare_erasure('${q1}')::text;`)));
  r=sql(DB,asU('','service_role',`select record_journal_receipt('${q1}','intent',1,repeat('a',64),'${'0'.repeat(64)}');`));T('先行永続化','対象の指紋が、現在の対象と一致しない受領は、記録できない（すり替えの防止）',!r.ok&&/digest does not match/.test(r.err),r.err);
  // 受領の後に、対象が変わった場合：指紋の不一致で、削除を拒否
  const extra=mkReview(A,SA,U.opA);
  const e1=J_.append({phase:'intent',request_token:tok(q1),targets_digest:prep.targets_digest,mode:prep.mode,scope:prep.scope,review_tokens:prep.review_ids.map(tok)});
  val(DB,asU('','service_role',`select record_journal_receipt('${q1}','intent',${e1.seq},'${e1.entry_hash}','${e1.targets_digest}');`));
  val(DB,`insert into erasure_targets(request_id,review_id) values ('${q1}','${extra.rv}');`);
  r=sql(DB,asU(U.admin1,'service_role',`select execute_erasure('${q1}');`));T('先行永続化','受領の後に、対象が変わった場合は、指紋の不一致で、削除を拒否',!r.ok&&/digest mismatch/.test(r.err),r.err);
  T('先行永続化','（拒否後）DBは未変更',activeBlobs(DB,f1.rv)===2&&activeBlobs(DB,extra.rv)===2);
  // 取り消し（aborted）：記録簿に取り消しを残し、実行できなくなる
  const ab=J_.append({phase:'aborted',request_token:tok(q1),targets_digest:null,mode:prep.mode,scope:prep.scope,review_tokens:[]});
  val(DB,asU('','service_role',`select record_journal_receipt('${q1}','aborted',${ab.seq},'${ab.entry_hash}',null);`));
  r=sql(DB,asU(U.admin1,'service_role',`select execute_erasure('${q1}');`));T('先行永続化','取り消し（aborted）された要請は、実行できない',!r.ok&&/aborted|digest mismatch/.test(r.err),r.err);
  // O3 正常な3段階
  const a2=mkReview(A,SA,U.opA),a3=mkReview(A,SA,U.opA),b2=mkReview(B,SB,U.opB);bSnap=snapRv(DB,[b0.rv,b2.rv]);const q2=mkRequest(A,[a2,a3],'erase');
  const bS=snap(DB,B);const out=serverErase(q2,U.admin1);
  T('先行永続化','正常な流れ：意図の永続化→受領→DBの削除→完了の永続化',out.stage==='completed'&&out.intent.seq<out.comp.seq,JSON.stringify({s:out.stage}));
  T('先行永続化','削除後は、対象の本文が残っていない',activeBlobs(DB,a2.rv)===0&&activeBlobs(DB,a3.rv)===0);
  T('顧客の分離（削除）','顧客Aの削除が、顧客Bのデータに影響しない（顧客Bの保管庫の状態が同一）',snap(DB,B)===bS);
  const lg=val(DB,`select backup_status||'|'||(backup_purge_due_at = current_date + 30)::text||'|'||(backup_attestation_id is not null)::text from erasure_ledger where request_id='${q2}';`);
  T('削除と期限','バックアップの確認記録がある場合：確認済み・期限＝実行日＋確認記録の保持日数（30日）・確認記録のID',lg==='confirmed|true|true',lg);
  T('削除と期限','バックアップの未確認の通知は、確認済みの場合は作られない',+val(DB,`select count(*) from notification_outbox where ref_id='${q2}';`)===0);
  const rcp=val(DB,`select string_agg(phase||':'||journal_seq, ',' order by journal_seq) from erasure_journal_receipts where request_id='${q2}';`);
  T('削除の監査','受領が、DBに記録される（意図・完了）。記録簿の連番と一致',/intent:\d+,completed:\d+/.test(rcp),rcp);
  T('削除の監査','削除のシステム処理の記録（erasure_executed）が、残る',+val(DB,`select count(*) from system_action_log where job_name='execute_erasure' and reason_code='erasure_executed' and target_id='${q2}';`)===1);
  T('削除の監査','受領の記録は、監査ログ（連鎖ハッシュ）に残る',+val(DB,`select count(*) from erasure_journal_receipts r where r.request_id='${q2}' and exists (select 1 from audit_log a where a.table_name='erasure_journal_receipts' and a.row_id=r.id::text);`)===2);
  let rr=sql(DB,asU(U.admin1,'service_role',`select execute_erasure('${q2}');`));T('異常系（再実行）','実行済みの要請に、再度実行しても、二重に削除されない（閉じている）',!rr.ok&&/closed/.test(rr.err),rr.err);
  const ri=sql(DB,asU('','service_role',`select record_journal_receipt('${q2}','intent',${out.intent.seq},'${out.intent.entry_hash}','${out.intent.targets_digest}');`));T('異常系（再実行）','同じ受領の再記録は、冪等（既存の受領を返す）',ri.ok,ri.err);
  const rc=sql(DB,asU('','service_role',`select record_journal_receipt('${q2}','intent',${out.intent.seq},repeat('b',64),'${out.intent.targets_digest}');`));T('異常系（再実行）','同じ段階を、別の記録簿の行で記録しようとすると、拒否（矛盾）',!rc.ok&&/receipt conflict/.test(rc.err),rc.err);
  // ---------- F1：記録簿への書き込みの失敗 ----------
  const f1r=mkReview(A,SA,U.opA),qf1=mkRequest(A,[f1r],'erase');fs.chmodSync(JF,0o444);
  let ex=null;try{serverErase(qf1,U.admin1)}catch(e){ex=e}
  fs.chmodSync(JF,0o666);
  T('異常系F1','記録簿に書き込めない場合は、例外となり、DBの削除を行わない',ex!==null&&activeBlobs(DB,f1r.rv)===2&&+val(DB,`select count(*) from erasure_ledger where request_id='${qf1}';`)===0,ex&&ex.message);
  T('異常系F1','（再実行）記録簿が回復したら、同じ操作で、削除が完了する',serverErase(qf1,U.admin1).stage==='completed'&&activeBlobs(DB,f1r.rv)===0);
  // ---------- F2：読み戻しの不一致 ----------
  const f2r=mkReview(A,SA,U.opA),qf2=mkRequest(A,[f2r],'erase');ex=null;try{serverErase(qf2,U.admin1,{tamperIntent:true})}catch(e){ex=e}
  T('異常系F2','記録簿の読み戻しが一致しない場合は、DBの削除を行わない（受領も記録しない）',ex!==null&&activeBlobs(DB,f2r.rv)===2&&+val(DB,`select count(*) from erasure_journal_receipts where request_id='${qf2}';`)===0,ex&&ex.message);
  let vc=null;try{J_.readAll()}catch(e){vc=e}
  T('異常系F2','（検出）破損した記録簿は、連鎖の検証で、検出される',vc!==null&&/corrupted|invalid/.test(vc.message),vc&&vc.message);
  // 復旧：破損した末尾の行を、退避してから修復（人の操作。記録簿の原本は、退避）
  fs.copyFileSync(JF,J+'archive/erasure-journal-corrupted-'+Date.now()+'.jsonl');const lines=fs.readFileSync(JF,'utf8').split('\n').filter(Boolean);lines.pop();fs.writeFileSync(JF,lines.join('\n')+'\n');
  T('異常系F2','（復旧）破損した末尾を退避して修復すると、連鎖が有効に戻り、同じ操作で完了する',serverErase(qf2,U.admin1).stage==='completed'&&activeBlobs(DB,f2r.rv)===0);
  // ---------- F3：意図の永続化の後・DBの削除の前に中断 ----------
  const f3r=mkReview(A,SA,U.opA),qf3=mkRequest(A,[f3r],'erase');let s3=serverErase(qf3,U.admin1,{stopAfterJournalIntent:true});
  T('異常系F3','意図の永続化の後・受領の前に中断：DBは未変更',s3.stage==='intent_journaled'&&activeBlobs(DB,f3r.rv)===2&&+val(DB,`select count(*) from erasure_journal_receipts where request_id='${qf3}';`)===0);
  s3=serverErase(qf3,U.admin1,{stopAfterReceipt:true});T('異常系F3','（再実行）記録簿の既存の行を再利用し（二重に追記しない）、受領を記録',s3.stage==='intent_receipted'&&J_.readAll().filter(e=>e.phase==='intent'&&e.request_token===tok(qf3)).length===1);
  T('異常系F3','（再実行）最後まで実行し、完了する',serverErase(qf3,U.admin1).stage==='completed'&&activeBlobs(DB,f3r.rv)===0);
  // ---------- F4：DBの削除の途中での失敗 ----------
  val(DB,`create or replace function verify.fail_erasure() returns trigger language plpgsql as $f$ begin if current_setting('verify.fail_erasure', true) = 'on' then raise exception 'injected failure during erasure'; end if; return new; end $f$;
drop trigger if exists trg_verify_fail on content_blobs; create trigger trg_verify_fail before update on content_blobs for each row execute function verify.fail_erasure();`);
  const f4r=mkReview(A,SA,U.opA),f4b=mkReview(A,SA,U.opA),qf4=mkRequest(A,[f4r,f4b],'erase');const sn4=snap(DB,A);
  const o4=serverErase(qf4,U.admin1,{failDb:true});
  T('異常系F4','DBの削除の途中で失敗した場合、全体が取り消される（一部だけ削除されない）',o4.stage==='execute_failed'&&/injected failure/.test(o4.err)&&activeBlobs(DB,f4r.rv)===2&&activeBlobs(DB,f4b.rv)===2&&snap(DB,A)===sn4,o4.err);
  T('異常系F4','失敗しても、記録簿の意図は有効（再適用の根拠が残る）',J_.readAll().some(e=>e.phase==='intent'&&e.request_token===tok(qf4)));
  T('異常系F4','（再実行）障害が解消すれば、同じ操作で完了する',serverErase(qf4,U.admin1).stage==='completed'&&activeBlobs(DB,f4r.rv)===0&&activeBlobs(DB,f4b.rv)===0);
  val(DB,'drop trigger trg_verify_fail on content_blobs; drop function verify.fail_erasure();');
  // ---------- F5：DBの削除の確定後・完了の永続化の前に中断 ----------
  const f5r=mkReview(A,SA,U.opA),qf5=mkRequest(A,[f5r],'erase');const o5=serverErase(qf5,U.admin1,{crashAfterExecute:true});
  T('異常系F5','DBの削除の確定後・完了の永続化の前に中断：DBは削除済み・記録簿は意図のみ',o5.stage==='executed'&&activeBlobs(DB,f5r.rv)===0&&!J_.readAll().some(e=>e.phase==='completed'&&e.request_token===tok(qf5)));
  T('異常系F5','（再実行）二重の削除はせず、完了のみを永続化する',serverErase(qf5,U.admin1).stage==='completed'&&+val(DB,`select count(*) from erasure_ledger where request_id='${qf5}';`)===1);
  // ---------- F6：完了の永続化の失敗 ----------
  const f6r=mkReview(A,SA,U.opA),qf6=mkRequest(A,[f6r],'erase');const o6=serverErase(qf6,U.admin1,{crashAfterExecute:true});fs.chmodSync(JF,0o444);ex=null;try{serverErase(qf6,U.admin1)}catch(e){ex=e}fs.chmodSync(JF,0o666);
  T('異常系F6','完了の永続化が失敗しても、DBの削除と意図は有効（例外で通知される）',ex!==null&&activeBlobs(DB,f6r.rv)===0&&J_.readAll().some(e=>e.phase==='intent'&&e.request_token===tok(qf6)),ex&&ex.message);
  T('異常系F6','（再実行）記録簿が回復したら、完了を永続化できる',serverErase(qf6,U.admin1).stage==='completed');
  // ---------- 記録簿の保護 ----------
  const jtxt=fs.readFileSync(JF,'utf8');const allIds=val(DB,`select id::text from reviews union select id::text from erasure_requests union select id::text from clients union select id::text from reply_drafts union select id::text from content_blobs;`).split('\n');
  const found=allIds.filter(x=>x&&jtxt.includes(x));T('記録簿の保護','記録簿に、口コミID・要請ID・顧客ID・本文のIDの原文が含まれていない（走査：'+allIds.length+'件のID）',found.length===0,found.slice(0,3).join(','));
  const bodies=val(DB,`select body from content_blobs where body is not null limit 50;`).split('\n').filter(Boolean);T('記録簿の保護','記録簿に、本文（架空）の原文が含まれていない',bodies.every(b=>!jtxt.includes(b)),'');
  T('記録簿の保護','記録簿の各行は、仮名（HMAC）と指紋のみ（フィールドの確認）',J_.readAll().every(e=>Object.keys(e).every(k=>['seq','prev_hash','ts','phase','request_token','targets_digest','mode','scope','review_tokens','entry_hash'].includes(k))));
  // 鍵なしでは、連鎖を偽造できない
  const ents=J_.readAll();const forged=ents.map(e=>({...e}));forged.push({seq:forged.length+1,prev_hash:forged[forged.length-1].entry_hash,ts:new Date().toISOString(),phase:'aborted',request_token:'0'.repeat(64),review_tokens:[],mode:null,scope:null,targets_digest:null});
  const wk='0'.repeat(64);const last=forged[forged.length-1];last.entry_hash=ehash(last,last.prev_hash,wk);
  rr=sql(DB,`select recovery_verify_journal('op-alice', $j$${JSON.stringify(forged)}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});T('記録簿の保護','正しい鍵を持たずに追加した行は、連鎖の検証で、検出される',rr.ok&&JSON.parse(rr.out).valid===false,rr.out||rr.err);
  rr=sql(DB,`select recovery_verify_journal('op-alice', $j$${JSON.stringify(ents)}$j$::jsonb, '${wk}')::text;`,{user:'recovery_operator',pw:RPASS});T('記録簿の保護','誤った鍵では、正しい記録簿も、検証に失敗する（鍵がなければ、再適用できない）',rr.ok&&JSON.parse(rr.out).valid===false,rr.out||rr.err);
  // ---------- 復元と再適用（R1〜R10） ----------
  restoreTests();
  // ---------- 顧客間の最終確認 ----------
  T('顧客の分離（削除）','顧客Bのデータは、全ての削除・復元・再適用を通じて、変わらない',snapRv(DB,[b0.rv,b2.rv])===bSnap,'');
}
function dump(file){const r=run('pg_dump.exe',['-h','localhost','-p','54329','-U','postgres','-Fc','-f',BK+file,DB],{PGPASSWORD:PGPASS});return r.status===0}
function restore(file){sql('postgres',`select pg_terminate_backend(pid) from pg_stat_activity where datname='${RDB}';\ndrop database if exists ${RDB};\ncreate database ${RDB} encoding 'UTF8' template template0 lc_collate 'C' lc_ctype 'C';`);const r=run('pg_restore.exe',['-h','localhost','-p','54329','-U','postgres','-d',RDB,'--no-owner',BK+file],{PGPASSWORD:PGPASS});return {ok:r.status===0||!/error:/i.test(r.stderr||''),err:(r.stderr||'').slice(0,300)}}
function restoreTests(){
  console.log('--- 復元と再適用');
  const ra=mkReview(A,SA,U.opA),rb=mkReview(A,SA,U.opA),rbB=mkReview(B,SB,U.opB);
  const rq1=mkRequest(A,[ra],'erase'),rq2=ids(A);mkRequest(A,[rb],'anonymize',rq2);const rq2id=rq2.req;
  const snapBBefore=snap(DB,B);
  // R1 削除前のバックアップ
  T('復元R1','削除前のバックアップ（pg_dump）を取得できる',dump('before-erasure.dump'),'');
  // R2 削除（先行永続化）
  const o1=serverErase(rq1,U.admin1),o2=serverErase(rq2id,U.admin1);
  T('復元R2','削除（意図の永続化→DBの削除→完了）が、完了する（消去と、匿名化文なしの匿名化）',o1.stage==='completed'&&o2.stage==='completed'&&activeBlobs(DB,ra.rv)===0&&activeBlobs(DB,rb.rv)===0);
  const stB=val(DB,`select status from content_blobs where id in (select body_content_id from review_revisions where review_id='${rb.rv}');`);
  T('復元R2','匿名化の要請で、匿名化文がない口コミ本文は、消去される（承認：匿名化文がなければ消去）',stB==='erased',stB);
  const jLast=J_.lastErasureSeq();
  // R3 削除前のバックアップを、別のDBに復元：削除した本文が再出現する
  const rs=restore('before-erasure.dump');T('復元R3','削除前のバックアップを、別のデータベースに復元できる',rs.ok,rs.err);
  const reapp=activeBlobs(RDB,ra.rv)+activeBlobs(RDB,rb.rv);
  T('復元R3','（リスクの実証）復元すると、削除した本文が再出現する（'+reapp+'件）',reapp===4,reapp);
  T('復元R3','復元先は、ゲートが開いたまま（検知の前）。検知までの窓＝既知の残存リスク',gateOpen(RDB));
  // R4 照合
  let r=REC(RDB,`recovery_check_journal('op-bob', true, ${jLast})`,{});const rs4=r.ok?JSON.parse(r.out):{};
  T('復元R4','記録簿とDBの照合で、復元を検知し、ゲートが閉じる',r.ok&&rs4.verdict==='restore_detected'&&rs4.open===false&&!gateOpen(RDB),r.out||r.err);
  // R5 閉鎖中
  const bad=[];for(const [nm,uid] of [['管理者',U.admin1],['品質責任者A',U.qlA1],['操作者A',U.opA],['品質責任者B',U.qlB1]]){for(const t of ['reviews','content_blobs','reply_versions','staff']){const n=+val(RDB,asU(uid,'authenticated',`select count(*) from ${t};`));if(n!==0)bad.push(nm+':'+t+'='+n)}}
  T('復元R5','再適用待ちの間は、全ロール（管理者を含む）が、通常のアプリから、何も読めない',bad.length===0,bad.join(','));
  const wr=[];for(const [nm,body] of [['AI',`select begin_ai_call('${A}','generation',null,null,null,'{}','x','{}',null,'synthetic');`],['保管庫',`select store_content('${A}','reply_body','x');`],['削除の実行',`select execute_erasure('${rq1}');`],['投稿',`select create_post_attempt(gen_random_uuid(),'manual','initial',now());`]]){const x=sql(RDB,asU(U.admin1,'service_role',body));if(x.ok)wr.push(nm)}
  T('復元R5','再適用待ちの間は、AIの呼び出し・保管庫への書き込み・削除の実行・投稿の開始が、拒否される',wr.length===0,wr.join(','));
  // R6 再適用
  const ents=J_.readAll();r=sql(RDB,`select recovery_verify_journal('op-bob', $j$${JSON.stringify(ents)}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});
  T('復元R6','記録簿の連鎖を検証できる（鍵つきHMAC）',r.ok&&JSON.parse(r.out).valid===true,r.out||r.err);
  const notYet=sql(RDB,`select recovery_open_gate('op-bob')::text;`,{user:'recovery_operator',pw:RPASS});T('復元R6','再適用の前は、ゲートを開けない（拒否は値で返り、ゲートは閉じたまま）',notYet.ok&&JSON.parse(notYet.out).open===false&&/before the reapply/.test(notYet.out)&&!gateOpen(RDB),notYet.out||notYet.err);
  const aborted=new Set(ents.filter(e=>e.phase==='aborted').map(e=>e.request_token));const todo=ents.filter(e=>e.phase==='intent'&&!aborted.has(e.request_token));
  let okAll=true;let tot={};for(const e of todo){const x=sql(RDB,`select recovery_reapply_entry('op-bob', $j$${JSON.stringify(e)}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});if(!x.ok){okAll=false;console.log('  再適用の失敗：'+x.err)}else{const j=JSON.parse(x.out);for(const [k,v] of Object.entries(j.counts||{}))tot[k]=(tot[k]||0)+v}}
  T('復元R6','記録簿の意図（intent：'+todo.length+'件・取り消し除く）を、すべて再適用できる（削除要請を作り直し、対象を仮名の照合で特定）',okAll&&(tot.review_body||0)>=1,JSON.stringify(tot));
  T('復元R6','再適用で、再出現した本文が、再び消える（消去・匿名化文なしの匿名化とも）',activeBlobs(RDB,ra.rv)===0&&activeBlobs(RDB,rb.rv)===0);
  // 完了の確認の前は、ゲートを開けない
  const fin=sql(RDB,`select recovery_finish_reapply('op-bob', $j$${JSON.stringify(ents)}$j$::jsonb, '${KEY}', ${jLast})::text;`,{user:'recovery_operator',pw:RPASS});
  T('復元R7','再適用の完了の確認（再度の削除が0件）が成功する',fin.ok&&JSON.parse(fin.out).complete===true,fin.out||fin.err);
  const wrongKey=sql(RDB,`select recovery_finish_reapply('op-bob', '[]'::jsonb, '${'1'.repeat(64)}', ${jLast})::text;`,{user:'recovery_operator',pw:RPASS});T('復元R7','検証に使った鍵と異なる鍵では、完了の確認ができない（誤った鍵で、完了と誤認しない）',!wrongKey.ok&&/key differs/.test(wrongKey.err),wrongKey.err);
  const op1=sql(RDB,`select recovery_open_gate('op-bob')::text;`,{user:'recovery_operator',pw:RPASS});T('復元R7','完了後に、ゲートを開き、通常運用に戻る',op1.ok&&gateOpen(RDB),op1.out||op1.err);
  T('復元R7','通常運用に戻った後は、再び、読み書きできる（品質責任者Aが、顧客Aの口コミを読める）',+val(RDB,asU(U.qlA1,'authenticated','select count(*) from reviews;'))>0);
  // R8 監査
  const aud=val(RDB,`select string_agg(operation||':'||result_code, ', ' order by id) from recovery_audit_log;`);
  T('復元R8','復旧操作（照合・検証・開放の拒否・再適用・完了・開放）が、監査の表に記録される',/check_journal:restore_detected/.test(aud)&&/verify_journal:chain_valid/.test(aud)&&/open_gate:refused/.test(aud)&&/reapply_entry:reapplied/.test(aud)&&/finish_reapply:complete/.test(aud)&&/open_gate:opened/.test(aud),aud);
  T('復元R8','復旧操作の記録が、監査ログ（連鎖ハッシュ）にも記録される',+val(RDB,`select count(*) from recovery_audit_log l where not exists (select 1 from audit_log a where a.table_name='recovery_audit_log' and a.row_id=l.id::text);`)===0);
  const rj=J_.append({phase:'recovery',mode:'reapply',scope:'op-bob:complete',review_tokens:[],request_token:null,targets_digest:null});
  T('復元R8','復旧操作を、記録簿（DB外）にも追記できる（連鎖の検証に含まれる）',J_.readAll().some(e=>e.seq===rj.seq&&e.phase==='recovery'));
  T('復元R8','再適用された削除要請（復元先に既にあれば再利用。なければ recovery 経路で作成：この試験では前者のみ。後者は未試験）が、すべて再適用され、記録されている',+val(RDB,`select count(*) from recovery_audit_log where operation='reapply_entry' and result_code='reapplied';`)>=2);
  const bB=val(RDB,`select count(*) from content_blobs where client_id='${B}' and status='active' and body is not null;`),bB0=val(DB,`select count(*) from content_blobs where client_id='${B}' and status='active' and body is not null;`);
  T('復元R8','顧客Bの有効な本文の件数が、復元先でも、再適用で減っていない（顧客Aの再適用が、顧客Bに及ばない）',+bB>0&&+bB<=+bB0&&activeBlobs(RDB,rbB.rv)===2,bB+'/'+bB0);
  // R9 削除の後に取ったバックアップ：誤検知がない
  T('復元R9','削除の後に、新しいバックアップを取得できる',dump('after-erasure.dump'),'');
  const rs9=restore('after-erasure.dump');T('復元R9','削除の後のバックアップを復元できる',rs9.ok,rs9.err);
  r=REC(RDB,`recovery_check_journal('op-bob', true, ${J_.lastErasureSeq()})`);T('復元R9','記録簿と一致するバックアップからの復元は、復元と誤検知されない（ゲートは開いたまま）',r.ok&&JSON.parse(r.out).verdict==='consistent'&&gateOpen(RDB),r.out||r.err);
  T('復元R9','（確認）このバックアップには、削除済みの本文が、有効な形で含まれていない',activeBlobs(RDB,ra.rv)===0&&activeBlobs(RDB,rb.rv)===0);
  // R10 記録簿が読めない・改ざん
  fs.renameSync(JF,JF+'.moved');let rd=null;try{J_.readAll()}catch(e){rd=e}fs.renameSync(JF+'.moved',JF);
  T('復元R10','記録簿が読めない場合を、検出できる（照合の入力：journal_ok＝偽）',rd!==null&&/unreadable/.test(rd.message),rd&&rd.message);
  r=REC(RDB,`recovery_check_journal('op-bob', false, null)`);T('復元R10','記録簿が読めない場合は、安全側（再適用待ち＝閉鎖）になる',r.ok&&JSON.parse(r.out).verdict==='journal_unreadable'&&!gateOpen(RDB),r.out||r.err);
  const tam=ents.map(e=>({...e}));tam[1].targets_digest='f'.repeat(64);
  r=sql(RDB,`select recovery_verify_journal('op-bob', $j$${JSON.stringify(tam)}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});T('復元R10','改ざんされた記録簿は、連鎖の検証で、検出される',r.ok&&JSON.parse(r.out).valid===false,r.out||r.err);
  const ra2=sql(RDB,`select recovery_reapply_entry('op-bob', $j$${JSON.stringify(ents.find(e=>e.phase==='intent'))}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});
  T('復元R10','検証に失敗した記録簿では、再適用ができない（検証が前提）',!ra2.ok&&/must be verified/.test(ra2.err),ra2.err);
  // 検証後に、記録簿の確認を再度行い、復旧して、ゲートを開ける（運用）
  r=sql(RDB,`select recovery_verify_journal('op-bob', $j$${JSON.stringify(ents)}$j$::jsonb, '${KEY}')::text;`,{user:'recovery_operator',pw:RPASS});
  const f2=sql(RDB,`select recovery_finish_reapply('op-bob', $j$${JSON.stringify(ents)}$j$::jsonb, '${KEY}', ${J_.lastErasureSeq()})::text;`,{user:'recovery_operator',pw:RPASS});const op2=sql(RDB,`select recovery_open_gate('op-bob')::text;`,{user:'recovery_operator',pw:RPASS});
  T('復元R10','記録簿の復旧後は、検証・再確認を経て、ゲートを開ける（強制的な開放はない）',f2.ok&&op2.ok&&gateOpen(RDB),(f2.err||op2.err));
  // 復旧用ロール：復元先でも、最小権限
  r=sql(RDB,'select count(*) from reviews;',{user:'recovery_operator',pw:RPASS});T('復旧手段','（復元先）recovery_operator は、復元先でも、表を直接読めない',!r.ok&&/permission denied/.test(r.err),r.err);
}
// ---------- 実行 ----------
try{ if(PHASE==='pre')pre();else op(); }catch(e){T('実行エラー','試験の実行が、途中で、例外で終了した',false,e.message);console.log(e.stack)}
try{record()}catch(e){console.log('結果の記録に失敗：'+e.message)}
const f=results.filter(r=>!r.ok);console.log('\n[T14 '+PHASE+'] 合格='+(results.length-f.length)+' 不合格='+f.length);
