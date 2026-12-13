#!/bin/bash
# M1 DB試験：m1_test を新規構築→試験→結果を m1/results/db_tests/ に保存。
set -e
source "$(dirname "$0")/env.sh"
OUT="$REPO/m1/results/db_tests"; mkdir -p "$OUT"
"$(dirname "$0")/build_db.sh" m1_test verify > "$OUT/00-build.txt" 2>&1
{ sha256sum "$REPO/m1/db/10_tables.sql" "$REPO/m1/db/20_helpers_triggers.sql" "$REPO/m1/db/30_rpc.sql" "$REPO/m1/tests/m1_tests.sql" "$REPO/db/a_auth.sql"; } > "$OUT/01-sha256.txt"
set +e
psqlm1 -d m1_test -q -A -t -v bootstrap="$REPO/db/bootstrap_first_admin.sql" -f "$REPO/m1/tests/m1_tests.sql" > "$OUT/02-run.txt" 2>&1
psqlm1 -d m1_test -q -A -t -c "select outcome||'|'||count(*) from verify.results group by outcome order by 1" | tee "$OUT/03-summary.txt"
psqlm1 -d m1_test -q -A -t -F ' | ' -c "select outcome, grp, name, detail from verify.results order by id" > "$OUT/04-all.txt"
psqlm1 -d m1_test -q -A -t -f "$REPO/m1/tests/q_fail.sql" | tee "$OUT/05-failures.txt"   # 日本語を含む検索は、-c では文字化けするため、ファイルで渡す
bash "$REPO/m1/tests/concurrency.sh"
