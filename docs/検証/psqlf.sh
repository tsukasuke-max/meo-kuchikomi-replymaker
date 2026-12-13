#!/bin/bash
# 日本語のファイル名を、psql に渡すと失敗することがあるため、作業用の ASCII 名にコピーして実行する
export PGCLIENTENCODING=UTF8
PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
cp "$1" "C:/Users/info/pgverify/work/_run.sql"
"$PG/psql.exe" -h localhost -p 54329 -U postgres -d pgverify_v6 "${@:2}" -f "C:/Users/info/pgverify/work/_run.sql"
