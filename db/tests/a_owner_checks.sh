#!/bin/bash
# 工程A：app_owner の異常系の試験（DDLが、危険な既存ロールを拒否するか）。使い方：a_owner_checks.sh <DB名（新規・pgverify_a で始まる）> <実行番号>
# 注意：ロールはクラスタ全体で共有される。試験後に、app_owner を安全な状態へ戻す。DDLは、拒否されれば、適用されない。
DB="$1"; RUN="$2"
case "$DB" in pgverify_a*) ;; *) echo "DB名は pgverify_a で始まること"; exit 2;; esac
export PGCLIENTENCODING=UTF8
PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"; export PGPASSWORD="$(cat C:/Users/info/pgverify/work/pgpass.txt)"
H="C:/Users/info/Dev/meo-kuchikomi-reply/db"; OUT="$H/results/run-$RUN"; mkdir -p "$OUT"; LOG="$OUT/10-owner-checks.txt"
P() { "$PG/psql.exe" -h localhost -p 54329 -U postgres "$@"; }
: > "$LOG"
P -d postgres -q -c "drop database if exists $DB" -c "create database $DB encoding 'UTF8' template template0" >> "$LOG" 2>&1
P -d "$DB" -q -v ON_ERROR_STOP=1 -f "$H/tests/env_stub.sql" >> "$LOG" 2>&1
check() { # 名前 付与文 戻し文
  P -d "$DB" -q -c "$2" >> "$LOG" 2>&1
  R=$(P -d "$DB" -q -v ON_ERROR_STOP=1 -f "$H/a_auth.sql" 2>&1 | grep -c "unsafe attributes")
  T=$(P -d "$DB" -Atc "select count(*) from pg_class where relnamespace='public'::regnamespace and relkind='r'")
  P -d "$DB" -q -c "$3" >> "$LOG" 2>&1
  if [ "$R" -ge 1 ] && [ "$T" = "0" ]; then echo "合格: $1（DDLが拒否・表0件）" | tee -a "$LOG"; else echo "不合格: $1（拒否=$R 表=$T）" | tee -a "$LOG"; fi
}
check "LOGIN付き" "alter role app_owner login" "alter role app_owner nologin"
check "BYPASSRLS付き" "alter role app_owner bypassrls" "alter role app_owner nobypassrls"
check "INHERIT付き" "alter role app_owner inherit" "alter role app_owner noinherit"
check "REPLICATION付き" "alter role app_owner replication" "alter role app_owner noreplication"
check "CREATEROLE付き" "alter role app_owner createrole" "alter role app_owner nocreaterole"
check "他ロールのメンバー（pg_monitor）" "grant pg_monitor to app_owner" "revoke pg_monitor from app_owner"
check "他ロールが、app_owner のメンバー（authenticated）" "grant app_owner to authenticated" "revoke app_owner from authenticated"
echo "最終状態: $(P -d postgres -Atc "select rolname||' login='||rolcanlogin||' bypassrls='||rolbypassrls||' inherit='||rolinherit from pg_roles where rolname='app_owner'")" | tee -a "$LOG"
