// 統合版v6 から、統合版v6.1 を作る（統合版v6は変更しない。修正は、下の置換のみ。各置換は、回数を確認する）
const fs=require('fs'),cp=require('child_process');
const ROOT='C:/Users/info/Dev/meo-kuchikomi-reply/docs/';
const IN=ROOT+'統合版v6-DDL案.sql',OUT=ROOT+'統合版v6.1-DDL案.sql';
let t=fs.readFileSync(IN,'utf8');const h=cp.execSync('sha256sum "'+IN+'"').toString().slice(0,64);
const patches=[
 {id:'F1',what:'draft_status の値 escalated は、v5で quality_review に改名済み。初期データ（遷移表）の旧名を新名に',
  apply:s=>{let n=0;const out=s.replace(/^( *\('[a-z_]+','escalated'|\('escalated','[a-z_]+'|.*\('escalated','stale_review'.*)$/gm,l=>{n++;return l});
    // 遷移表の行（draft_transitions への insert）のみを対象にする
    const re=/(insert into draft_transitions values[\s\S]*?;)/g;let c=0;const r=s.replace(re,m=>{if(!/'escalated'/.test(m))return m;c++;return m.replace(/'escalated'/g,"'quality_review'")});return [r,c]}},
 {id:'F3',what:'初期データ（遷移表）：v4の行 (drafted, stale_review) が、v3で挿入済みの行と重複し、主キー違反（元の順序でも失敗する不具合）。重複する行を除く',
  apply:s=>{const a="('drafted','stale_review','{system}'),('awaiting_fact_check','stale_review'";const b="('awaiting_fact_check','stale_review'";return [s.split(a).join(b),s.split(a).length-1]}},

 {id:'F4',what:'vault_registry_gaps：like の escape 句が \\ （2文字）で、実行時にエラー（escape は1文字）',
  apply:s=>{const a="escape '\\\\'";const b="escape '\\'";const c=s.split(a).length-1;return [s.split(a).join(b),c]}},
 {id:'F5',what:'review_revisions の制約 chk_active_has_body が、本文（body_content_id）を必須とし、本文なし・本文未取得（v5.3以降）と矛盾。星（star）の必須のみに置き換え',
  apply:s=>[s+'\n-- ===== v6.1 修正 F5：本文の状態（present／none／not_fetched）と矛盾する制約の置き換え =====\nalter table review_revisions drop constraint chk_active_has_body;\nalter table review_revisions add constraint chk_active_has_body check (state = \'deleted\' or star is not null);   -- 本文の有無は、chk_body_state が、状態ごとに保証する\n',1]},
 {id:'F6',what:'関数の実行権限：既定で PUBLIC（anon を含む）が、すべての関数を実行できる（SECURITY DEFINER を含む）。PUBLIC・anon から取り上げ、authenticated・service_role に付与（RPC ごとの絞り込みは、実装時）',
  apply:s=>[s+'\n-- ===== v6.1 修正 F6：関数の実行権限 =====\nrevoke execute on all functions in schema public from public, anon;\ngrant execute on all functions in schema public to authenticated, service_role;\nalter default privileges in schema public revoke execute on functions from public, anon;\n',1]},

 {id:'F7',what:'on_review_revision（不具合D）：システム処理として状態イベントを追記するが、app.actor=system を設定しないため、人の操作から呼ばれると、遷移（stale_review は system のみ許可）が拒否され、口コミの版の追加ごと失敗する。冒頭で設定し、末尾で解除',
  apply:s=>{const a="declare d record; prev_digest text;\nbegin\n  select body_digest into prev_digest";const b="declare d record; prev_digest text;\nbegin\n  perform set_config('app.actor', 'system', true);   -- v6.1 F7\n  select body_digest into prev_digest";
    const a2="      where p.review_id = new.review_id and s.state = 'succeeded';\n  end if;\n  return new;";const b2="      where p.review_id = new.review_id and s.state = 'succeeded';\n  end if;\n  perform set_config('app.actor', '', true);   -- v6.1 F7\n  return new;";
    const c=(s.split(a).length-1)+(s.split(a2).length-1);return [s.split(a).join(b).split(a2).join(b2),c]}},
 {id:'F8',what:'vault_registry_gaps：ビュー（v_post_record.actual_content_id）の列まで数え、登録漏れと誤判定。実表のみを対象にする',
  apply:s=>{const a="and c.table_name <> 'vault_registry'";const b="and c.table_name <> 'vault_registry' and c.table_name in (select table_name from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE')";const c=s.split(a).length-1;return [s.split(a).join(b),c]}},

 {id:'F9',what:'body_state_conditions（v5.3）：select * が、状態の列（state）を含み、戻り値の定義（5列）と一致せず、呼び出すたびにエラー（候補の作成が、すべて失敗する）。必要な5列のみを返す',
  apply:s=>{const a='  select * from (values\n    (\'present\',';const b='  select v.generation_allowed, v.length_band_applies, v.personalization_applies, v.direction_by_body_applies, v.review_length_class from (values\n    (\'present\',';const c=s.split(a).length-1;return [s.split(a).join(b),c]}},

 {id:'F10',what:'after_approval（v5）：CASE 式が text 型で、列 to_status（draft_status 型）に挿入できず、承認の追加のたびにエラー（承認が、すべて失敗する）。型を明示（::draft_status）',
  apply:s=>{const a="case when new.decision = 'rejected' then 'rejected' else 'approved' end, new.decided_by";const b="(case when new.decision = 'rejected' then 'rejected' else 'approved' end)::draft_status, new.decided_by";const c=s.split(a).length-1;return [s.split(a).join(b),c]}},

 {id:'F11',what:'execute_erasure（v5.5）：匿名化の分岐で、匿名化文のない行を消去しても、その件数が ledger（実施記録）に加算されない（匿名化した件数のみが記録され、消去した返信の本文の件数が0になる）。消去した件数を加算',
  apply:s=>{const a="declare r erasure_requests; kinds content_kind[]; n jsonb := '{}'::jsonb; cnt int; k content_kind; ids uuid[];";const b="declare r erasure_requests; kinds content_kind[]; n jsonb := '{}'::jsonb; cnt int; cnt2 int; k content_kind; ids uuid[];";
    const c="（修正：従来は、何もされずに本文が残っていた）\n      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';\n    end if;";
    const d="（修正：従来は、何もされずに本文が残っていた）\n      update content_blobs set body = null, hmac_key = null, status = 'erased', erased_at = now(), erasure_request_id = p_request where id = any(ids) and status = 'active';\n      get diagnostics cnt2 = row_count; cnt := cnt + cnt2;   -- v6.1 F11\n    end if;";
    const k=(s.split(a).length-1)+(s.split(c).length-1);return [s.split(a).join(b).split(c).join(d),k]}},
 {id:'F2',what:'ポリシー p_esce が、改名前の列 escalation_id を参照（v5で case_id に改名済み）',
  apply:s=>{const a='where x.id = escalation_id and app_can_access(x.client_id)';const b='where x.id = case_id and app_can_access(x.client_id)';const c=s.split(a).length-1;return [s.split(a).join(b),c]}},
];
const log=[];
for(const p of patches){const [r,c]=p.apply(t);log.push(p.id+'：'+p.what+'（置換 '+c+' 文）');t=r}
const hdr='-- =====================================================================\n-- 統合版v6.1 DDL案（検証用の修正版。【未実行→検証中】）。統合版v6（sha256='+h+'）から、検証で見つかった不具合の修正のみを加えたもの。\n-- 統合版v6は変更していない。修正の内容：\n'+log.map(l=>'--   '+l).join('\n')+'\n-- 修正の記録：移行仕様/33（検証の結果と不具合の記録）\n-- =====================================================================\n';
fs.writeFileSync(OUT,hdr+t);console.log(log.join('\n'));
