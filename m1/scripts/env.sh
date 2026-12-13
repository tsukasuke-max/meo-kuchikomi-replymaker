#!/bin/bash
# M1専用のローカルPostgreSQL（既存の検証用クラスターとは別。ポート54330）。架空データのみ。Supabase・外部AIには接続しない。
export PGCLIENTENCODING=UTF8
export PG="C:/Users/info/pgverify/pg_extract/pgsql/bin"
export M1_PORT=54330
export PGPASSWORD="$(cat C:/Users/info/m1dev/pgpass.txt)"
export REPO="C:/Users/info/Dev/meo-kuchikomi-reply"
psqlm1() { "$PG/psql.exe" -h localhost -p $M1_PORT -U postgres -v ON_ERROR_STOP=1 "$@"; }
