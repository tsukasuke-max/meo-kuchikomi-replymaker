#!/bin/bash
# 検証用データベース pgverify_v6 を初期化し、疑似定義と DDL を、最初から適用する（検証専用。localhost:54329 のみ）。
# 使い方：再実行スクリプト.sh <DDLファイル> <実行番号> [stop]   （stop を付けると、最初のエラーで停止）
set -u
PGBIN="C:/Users/info/pgverify/pg_extract/pgsql/bin"
export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
P="$PGBIN/psql.exe -h localhost -p 54329 -U postgres"
DDL="$1"; RUN="$2"; STOP="${3:-}"
DOCS="C:/Users/info/Dev/meo-kuchikomi-reply/docs"
OUT="$DOCS/検証/実行記録/run-$RUN"; mkdir -p "$OUT"
node -e "
const fs=require('fs');const t=fs.readFileSync(process.argv[1],'utf8');const m='-- ###################### TRANSACTION BOUNDARY';const i=t.indexOf(m);const j=t.indexOf('\n',i);
fs.writeFileSync(process.argv[2]+'/part1.sql',t.slice(0,i));fs.writeFileSync(process.argv[2]+'/part2.sql',t.slice(j+1));" "$DDL" "C:/Users/info/pgverify/work"
mv "C:/Users/info/pgverify/work/part1.sql" "C:/Users/info/pgverify/work/run-part1.sql"; mv "C:/Users/info/pgverify/work/part2.sql" "C:/Users/info/pgverify/work/run-part2.sql"
echo "DDL: $DDL  sha256=$(sha256sum "$DDL" | cut -c1-64)" > "$OUT/00-実行条件.txt"
$P -d postgres -Atc "select pg_terminate_backend(pid) from pg_stat_activity where datname='pgverify_v6' and pid<>pg_backend_pid()" >/dev/null
$P -d postgres -Atc "drop database if exists pgverify_v6" >> "$OUT/00-実行条件.txt" 2>&1
$P -d postgres -Atc "create database pgverify_v6 encoding 'UTF8' template template0 lc_collate 'C' lc_ctype 'C'" >> "$OUT/00-実行条件.txt" 2>&1
OPT=""; [ "$STOP" = "stop" ] && OPT="-v ON_ERROR_STOP=1"
$P -d pgverify_v6 -v ON_ERROR_STOP=1 -f "$DOCS/検証/検証用-環境の疑似定義.sql" > "$OUT/01-shim.out" 2>&1; echo "shim exit $?" | tee -a "$OUT/00-実行条件.txt"
$P -d pgverify_v6 $OPT -f "C:/Users/info/pgverify/work/run-part1.sql" > "$OUT/02-part1.out" 2>&1; echo "part1 exit $? errors=$(grep -c 'ERROR' "$OUT/02-part1.out")" | tee -a "$OUT/00-実行条件.txt"
$P -d pgverify_v6 $OPT -f "C:/Users/info/pgverify/work/run-part2.sql" > "$OUT/03-part2.out" 2>&1; echo "part2 exit $? errors=$(grep -c 'ERROR' "$OUT/03-part2.out")" | tee -a "$OUT/00-実行条件.txt"
