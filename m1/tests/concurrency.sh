#!/bin/bash
# 並行実行の試験（S-02・T-01・T-02・T-03）：2つのセッションを重ね、先のセッションが、トランザクションを3秒間保持する間に、後のセッションを開始する。
# 後のセッションが「ロック待ち」になったこと（pg_stat_activity）を確認し、先のコミットの後の結果と、最終状態の不変条件を検査する。デッドロックは、起きてはならない。
# 前提：m1_test（m1_tests.sql の実行後）。結果：results/db_tests/06-concurrency.txt
source "$(dirname "$0")/../scripts/env.sh"
DB=m1_test; OUT="$REPO/m1/results/db_tests/06-concurrency.txt"; T="$REPO/m1/results/db_tests/tmp"; mkdir -p "$T"; : > "$OUT"
psq() { psqlm1 -d $DB -At -q "$@"; }
uid() { psq -c "select verify.id('$1')"; }
# 利用者として、1トランザクションで実行（コミット）。最後の結果の行を返す
run_as() { local u; u=$(uid "$1"); printf "begin;\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','%s',true);\n%s\ncommit;\n" "$u" "$2" > "$T/x.sql"; psq -f "$T/x.sql" 2>&1 | tail -1; }
emit() { echo "$1" | tee -a "$OUT"; }
check() { if eval "$2"; then emit "合格 $1"; else emit "不合格 $1 :: $3"; fi; }
SA1=$(psq -c "select verify.id('sA1')")
TXT_N='ランチがおいしかったです。スタッフの方も親切でした。'
mk_review() { local R; R=$(run_as OPA1 "select rpc_register_review('$SA1', 5, current_date, '$1');"); run_as OPA1 "select rpc_record_analysis('$R', 'stub', 'positive', '{}', '要約') ;" >/dev/null; echo "$R"; }
mk_awaiting() {   # 承認待ちの返信案：「通常」の口コミ→生成→選択→提出。echo "review draft"
  local R S D; R=$(mk_review "$TXT_N"); run_as QL1 "select rpc_confirm_normal('$R', 'ok', (select id from review_revisions where review_id = '$R' order by version_no desc limit 1));" >/dev/null
  S=$(run_as OPA1 "select rpc_record_generation('$R', 'with_learning', 'stub', verify.cands(), '{\"profile\":true}'::jsonb, null);")
  D=$(run_as OPA1 "select (rpc_select_candidate('$S', 1)->>'draft_id');"); run_as OPA1 "select rpc_submit_reply('$D', null, null, null, null, null);" >/dev/null; echo "$R $D"
}
# race 名前 先のユーザー 先のSQL 後のユーザー 後のSQL → 変数 R1（先の出力）・R2（後の出力）・WAITED（後が、ロック待ちになったか）
race() {
  local u1 u2; u1=$(uid "$2"); u2=$(uid "$4")
  printf "begin;\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','%s',true);\n%s\nselect pg_sleep(3);\ncommit;\n" "$u1" "$3" > "$T/a.sql"
  printf "begin;\nset local role authenticated;\nselect set_config('request.jwt.claim.sub','%s',true);\n%s\ncommit;\n" "$u2" "$5" > "$T/b.sql"
  psq -f "$T/a.sql" > "$T/a.out" 2>&1 & local pa=$!
  sleep 1
  psq -f "$T/b.sql" > "$T/b.out" 2>&1 & local pb=$!
  sleep 1
  WAITED=$(psq -c "select count(*) from pg_stat_activity where datname = '$DB' and wait_event_type = 'Lock'")
  wait $pa; wait $pb
  R1=$(cat "$T/a.out"); R2=$(cat "$T/b.out")
}
invariants() {
  local a b; a=$(psq -c "select count(*) from reply_drafts d join review_judgments j on j.review_id = d.review_id where d.status in ('awaiting_approval','approved') and j.judgment <> 'normal_reply'")
  b=$(psq -c "select count(*) from reply_drafts d where d.status = 'approved' and not exists (select 1 from approvals ap where ap.version_id = d.current_version_id)")
  check "$1：不変条件（保留・未分類で、承認待ち／承認済みの返信案が、残らない／承認済みなのに現在の版が未承認、がない）" "[ '$a' = 0 ] && [ '$b' = 0 ]" "保留と承認の併存=$a 承認の食い違い=$b"
  check "$1：デッドロックは起きない" "! echo \"\$R1\$R2\" | grep -qi 'deadlock'" "$R1 $R2"
}
vfp() { psq -c "select fingerprint from reply_versions where id = (select current_version_id from reply_drafts where id = '$1')"; }
vver() { psq -c "select current_version_id from reply_drafts where id = '$1'"; }

# P1：編集（先）× 承認（後）
read R D < <(mk_awaiting); VER=$(vver "$D"); FP=$(vfp "$D")
race P1 OPA1 "select rpc_save_edit('$D','ご来店ありがとうございます。いただいたお言葉を励みに、スタッフ一同、努めてまいります。またお待ちしております。');" QL2 "select rpc_approve_reply('$D','$VER','$FP',null,null);"
check "P1 編集（先）×承認（後）：承認は、ロック待ちになり、編集の後、承認待ちでない返信案の承認を拒否する" "[ \"\$WAITED\" -ge 1 ] && echo \"\$R2\" | grep -q 'not awaiting approval'" "待機=$WAITED $R2"
check "P1 最終状態：作成中・承認の記録なし" "[ \"\$(psq -c \"select status from reply_drafts where id='$D'\")\" = drafting ] && [ \"\$(psq -c \"select count(*) from approvals where draft_id='$D'\")\" = 0 ]" "最終状態の不一致"
invariants P1
# P2：承認（先）× 編集（後）
read R D < <(mk_awaiting); VER=$(vver "$D"); FP=$(vfp "$D")
race P2 QL2 "select rpc_approve_reply('$D','$VER','$FP',null,null);" OPA1 "select rpc_save_edit('$D','ご来店ありがとうございます。いただいたお言葉を励みに、スタッフ一同、努めてまいります。またお待ちしております。');"
check "P2 承認（先）×編集（後）：編集は、承認の後に適用され、承認は失効する（作成中に戻る）" "[ \"\$WAITED\" -ge 1 ] && [ \"\$(psq -c \"select status from reply_drafts where id='$D'\")\" = drafting ]" "待機=$WAITED"
invariants P2
# P3：保留への引き上げ（先）× 承認（後）
read R D < <(mk_awaiting); VER=$(vver "$D"); FP=$(vfp "$D")
race P3 OPA1 "select rpc_hold_review('$R','staff_manual','確認');" QL2 "select rpc_approve_reply('$D','$VER','$FP',null,null);"
check "P3 保留（先）×承認（後）：承認は、保留の後に拒否される" "[ \"\$WAITED\" -ge 1 ] && echo \"\$R2\" | grep -q 'ERROR' && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = quality_review ]" "待機=$WAITED $R2"
invariants P3
# P4：承認（先）× 保留への引き上げ（後）
read R D < <(mk_awaiting); VER=$(vver "$D"); FP=$(vfp "$D")
race P4 QL2 "select rpc_approve_reply('$D','$VER','$FP',null,null);" OPA1 "select rpc_hold_review('$R','staff_manual','確認');"
check "P4 承認（先）×保留（後）：保留が適用され、承認済みの返信案は、作成中に戻る" "[ \"\$WAITED\" -ge 1 ] && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = quality_review ] && [ \"\$(psq -c \"select status from reply_drafts where id='$D'\")\" = drafting ]" "待機=$WAITED"
invariants P4
# P5：保留（先）× 「通常」の確定（後）（T-01の例1）
R=$(mk_review "$TXT_N")
race P5 OPA1 "select rpc_hold_review('$R','staff_manual','規則にない理由');" QL1 "select rpc_confirm_normal('$R','ok',(select id from review_revisions where review_id = '$R' order by version_no desc limit 1));"
check "P5 保留（先）×通常の確定（後）：保留は、「通常」で上書きされない（確定は、ロック後の判定で拒否）" "[ \"\$WAITED\" -ge 1 ] && echo \"\$R2\" | grep -q 'only an unclassified' && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = quality_review ]" "待機=$WAITED $R2"
invariants P5
# P6：「通常」の確定（先）× 保留（後）
R=$(mk_review "$TXT_N")
race P6 QL1 "select rpc_confirm_normal('$R','ok',(select id from review_revisions where review_id = '$R' order by version_no desc limit 1));" OPA1 "select rpc_hold_review('$R','staff_manual','規則にない理由');"
check "P6 通常の確定（先）×保留（後）：保留が適用される（最終は、保留）" "[ \"\$WAITED\" -ge 1 ] && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = quality_review ]" "待機=$WAITED"
invariants P6
# P7：保留の解除（先・旧版を確認）× 新しい版の登録（後）（T-01の例2）
R=$(run_as OPA1 "select rpc_register_review('$SA1', 1, current_date, '弁護士に相談します。');"); run_as OPA1 "select rpc_record_analysis('$R','stub','negative','{}','重大');" >/dev/null
V1=$(psq -c "select id from review_revisions where review_id='$R' and version_no=1")
race P7 QL1 "select rpc_release_hold('$R','確認した',null,'$V1');" OPA1 "select rpc_add_revision('$R','弁護士に相談します。詐欺だと思います。');"
check "P7 解除（先）×新しい版（後）：確認していない新しい版が、「通常」のままにならない（未分類に戻る）" "[ \"\$WAITED\" -ge 1 ] && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = unclassified ]" "待機=$WAITED"
invariants P7
# P8：新しい版の登録（先）× 保留の解除（後・旧版を確認）
R=$(run_as OPA1 "select rpc_register_review('$SA1', 1, current_date, '弁護士に相談します。');"); run_as OPA1 "select rpc_record_analysis('$R','stub','negative','{}','重大');" >/dev/null
V1=$(psq -c "select id from review_revisions where review_id='$R' and version_no=1")
race P8 OPA1 "select rpc_add_revision('$R','弁護士に相談します。詐欺だと思います。');" QL1 "select rpc_release_hold('$R','確認した',null,'$V1');"
check "P8 新しい版（先）×解除（後）：確認した版が最新でないため、解除は拒否され、保留のまま" "[ \"\$WAITED\" -ge 1 ] && echo \"\$R2\" | grep -q 'updated after' && [ \"\$(psq -c \"select judgment from review_judgments where review_id='$R'\")\" = quality_review ]" "待機=$WAITED $R2"
invariants P8
# P9：再選択（先）× 承認（後）
read R D < <(mk_awaiting); VER=$(vver "$D"); FP=$(vfp "$D"); SETID=$(psq -c "select set_id from reply_drafts where id='$D'")
race P9 OPA1 "select rpc_select_candidate('$SETID', 2);" QL2 "select rpc_approve_reply('$D','$VER','$FP',null,null);"
check "P9 再選択（先）×承認（後）：承認は、再選択の後に拒否される" "[ \"\$WAITED\" -ge 1 ] && echo \"\$R2\" | grep -q 'ERROR' && [ \"\$(psq -c \"select count(*) from approvals where draft_id='$D'\")\" = 0 ]" "待機=$WAITED $R2"
invariants P9
N=$(grep -c '^合格' "$OUT"); F=$(grep -c '^不合格' "$OUT"); emit "並行試験：合格 $N／不合格 $F"
