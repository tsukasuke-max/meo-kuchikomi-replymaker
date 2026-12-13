#!/bin/bash
# 工程A：同時実行の試験（2セッション）。run_a.sh の実行後の DB に対して実行する。使い方：a_concurrency.sh <DB名> <実行番号>
# 試験：管理者が2名（A1・A2）の状態で、2セッションが、互いを同時に無効化する。両方が成功すると、管理者が0名になる（不合格）。
DB="$1"; RUN="$2"
case "$DB" in pgverify_a*) ;; *) echo "DB名は pgverify_a で始まること"; exit 2;; esac
export PGCLIENTENCODING=UTF8
PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
OUT="C:/Users/info/Dev/meo-kuchikomi-reply/db/results/run-$RUN"; mkdir -p "$OUT"
P() { "$PG/psql.exe" -h localhost -p 54329 -U postgres -d "$DB" -A -t "$@"; }
A1=11111111-0000-0000-0000-000000000001; A2=11111111-0000-0000-0000-000000000002
P -c "update staff set active=true where role='admin'" > /dev/null
echo "開始時の有効な管理者数: $(P -c "select count(*) from staff where role='admin' and active")" > "$OUT/09-concurrency.txt"
( P -c "begin; update staff set active=false where id='$A2'; select pg_sleep(4); commit;" > "$OUT/09-s1.txt" 2>&1 ) &
sleep 1
( P -c "begin; update staff set active=false where id='$A1'; commit;" > "$OUT/09-s2.txt" 2>&1 ) &
wait
echo "セッション1: $(tr '\n' ' ' < "$OUT/09-s1.txt")" >> "$OUT/09-concurrency.txt"
echo "セッション2: $(tr '\n' ' ' < "$OUT/09-s2.txt")" >> "$OUT/09-concurrency.txt"
N=$(P -c "select count(*) from staff where role='admin' and active")
echo "終了時の有効な管理者数: $N" >> "$OUT/09-concurrency.txt"
if [ "$N" -ge 1 ]; then echo "判定: 合格（管理者が0名にならない）" >> "$OUT/09-concurrency.txt"; else echo "判定: 不合格" >> "$OUT/09-concurrency.txt"; fi
P -c "update staff set active=true where role='admin'" > /dev/null
cat "$OUT/09-concurrency.txt"
