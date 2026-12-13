#!/bin/bash
# v6.3 用：pgverify_v63 を初期化し、疑似定義と DDL を、最初から適用する。pgverify_v6 には、触らない。使い方：再実行スクリプトv63.sh <DDLファイル> <実行番号>
set -u
export PGCLIENTENCODING=UTF8
PGBIN="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
P="$PGBIN/psql.exe -h localhost -p 54329 -U postgres"
DDL="$1"; RUN="$2"; DOCS="C:/Users/info/Dev/meo-kuchikomi-reply/docs"
OUT="$DOCS/検証/実行記録/run-$RUN"; mkdir -p "$OUT"
node -e "
const fs=require('fs');const t=fs.readFileSync(process.argv[1],'utf8');const m='-- ###################### TRANSACTION BOUNDARY';const i=t.indexOf(m);const j=t.indexOf('\n',i);
fs.writeFileSync('C:/Users/info/pgverify/work/run63-part1.sql',t.slice(0,i));fs.writeFileSync('C:/Users/info/pgverify/work/run63-part2.sql',t.slice(j+1));" "$DDL"
echo "DDL: $DDL  sha256=$(sha256sum "$DDL" | cut -c1-64)  DB=pgverify_v63" > "$OUT/00-実行条件.txt"
$P -d postgres -Atc "select pg_terminate_backend(pid) from pg_stat_activity where datname='pgverify_v63' and pid<>pg_backend_pid()" >/dev/null
$P -d postgres -Atc "drop database if exists pgverify_v63" >> "$OUT/00-実行条件.txt" 2>&1
$P -d postgres -Atc "create database pgverify_v63 encoding 'UTF8' template template0 lc_collate 'C' lc_ctype 'C'" >> "$OUT/00-実行条件.txt" 2>&1
$P -d pgverify_v63 -v ON_ERROR_STOP=1 -f "$DOCS/検証/検証用-環境の疑似定義.sql" > "$OUT/01-shim.out" 2>&1; echo "shim exit $?" | tee -a "$OUT/00-実行条件.txt"
$P -d pgverify_v63 -f "C:/Users/info/pgverify/work/run63-part1.sql" > "$OUT/02-part1.out" 2>&1; echo "part1 exit $? errors=$(grep -c 'ERROR' "$OUT/02-part1.out")" | tee -a "$OUT/00-実行条件.txt"
$P -d pgverify_v63 -f "C:/Users/info/pgverify/work/run63-part2.sql" > "$OUT/03-part2.out" 2>&1; echo "part2 exit $? errors=$(grep -c 'ERROR' "$OUT/03-part2.out")" | tee -a "$OUT/00-実行条件.txt"
