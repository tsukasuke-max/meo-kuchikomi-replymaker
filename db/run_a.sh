#!/bin/bash
# 工程A：新規DB（名前は pgverify_a で始まるもののみ。既存のDBには触れない）を作成→環境の疑似定義→DDL→試験→結果の保存
# 使い方：run_a.sh <DB名> <実行番号>
set -e
DB="$1"; RUN="$2"
case "$DB" in pgverify_a*) ;; *) echo "DB名は pgverify_a で始まること"; exit 2;; esac
export PGCLIENTENCODING=UTF8
PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
H="C:/Users/info/Dev/meo-kuchikomi-reply/db"
OUT="$H/results/run-$RUN"; mkdir -p "$OUT"
P() { "$PG/psql.exe" -h localhost -p 54329 -U postgres -v ON_ERROR_STOP=1 "$@"; }
P -d postgres -q -c "drop database if exists $DB" -c "create database $DB encoding 'UTF8' template template0"
{ sha256sum "$H/a_auth.sql" "$H/tests/a_tests.sql" "$H/tests/env_stub.sql" "$H/tests/verify_helpers.sql"; } > "$OUT/00-sha256.txt"
P -d "$DB" -q -f "$H/tests/env_stub.sql" > "$OUT/01-env.txt" 2>&1
P -d "$DB" -q -f "$H/tests/verify_helpers.sql" >> "$OUT/01-env.txt" 2>&1
P -d "$DB" -q -f "$H/a_auth.sql" > "$OUT/02-ddl.txt" 2>&1
P -d "$DB" -q -f "$H/tests/a_inventory.sql" -A -t > "$OUT/03-inventory.txt" 2>&1
set +e
P -d "$DB" -q -A -t -f "$H/tests/a_tests.sql" > "$OUT/04-tests.txt" 2>&1
P -d "$DB" -q -A -t -c "select outcome||'|'||count(*) from verify.results group by outcome order by 1" > "$OUT/05-summary.txt" 2>&1
P -d "$DB" -q -A -t -F ' | ' -c "select outcome, grp, name, detail from verify.results order by id" > "$OUT/06-all.txt" 2>&1
cat "$OUT/05-summary.txt"
