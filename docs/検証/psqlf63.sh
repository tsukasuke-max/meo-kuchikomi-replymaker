#!/bin/bash
# v6.3 用：DB名を環境変数 VDB（既定 pgverify_v63）で指定して、SQLファイルを実行する（日本語名のファイルは、ASCII名にコピー）
export PGCLIENTENCODING=UTF8
PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
cp "$1" "C:/Users/info/pgverify/work/_run63.sql"
"$PG/psql.exe" -h localhost -p 54329 -U postgres -d "${VDB:-pgverify_v63}" "${@:2}" -f "C:/Users/info/pgverify/work/_run63.sql"
