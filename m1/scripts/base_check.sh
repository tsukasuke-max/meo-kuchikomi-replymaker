#!/bin/bash
# 工程A（db/a_auth.sql）を、M1専用クラスターの使い捨てDBに適用し、既存の工程A試験を再実行して、流用できることを確認する。工程Aのファイルは変更しない。
set -e
source "$(dirname "$0")/env.sh"
DB=m1_base_check; H="$REPO/db"; OUT="$REPO/m1/results/base_check"; mkdir -p "$OUT"
psqlm1 -d postgres -q -c "drop database if exists $DB" -c "create database $DB encoding 'UTF8' template template0"
psqlm1 -d $DB -q -f "$H/tests/env_stub.sql" > "$OUT/01-env.txt" 2>&1
psqlm1 -d $DB -q -f "$H/tests/verify_helpers.sql" >> "$OUT/01-env.txt" 2>&1
psqlm1 -d $DB -q -f "$H/a_auth.sql" > "$OUT/02-ddl.txt" 2>&1
psqlm1 -d $DB -q -f "$H/tests/a_inventory.sql" -A -t > "$OUT/03-inventory.txt" 2>&1
set +e
psqlm1 -d $DB -q -A -t -f "$H/tests/a_tests.sql" > "$OUT/04-tests.txt" 2>&1
psqlm1 -d $DB -q -A -t -c "select outcome||'|'||count(*) from verify.results group by outcome order by 1" | tee "$OUT/05-summary.txt"
