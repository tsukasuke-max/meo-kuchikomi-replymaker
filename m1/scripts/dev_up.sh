#!/bin/bash
# M1の開発環境を起動する（ローカルPostgreSQL:54330 → 画面サーバー:8787）。架空データ専用。Supabase・外部AIには接続しない。
source "$(dirname "$0")/env.sh"
if ! psqlm1 -d postgres -Atc "select 1" >/dev/null 2>&1; then
  "$PG/pg_ctl.exe" -D C:/Users/info/m1dev/data -l C:/Users/info/m1dev/server.log -o "-p $M1_PORT -c listen_addresses=localhost" start >/dev/null 2>&1 &
  for i in $(seq 1 30); do sleep 1; psqlm1 -d postgres -Atc "select 1" >/dev/null 2>&1 && break; done
fi
# 開発中は、パスワードなしでログインできる（ローカル専用）。パスワードを求めたいときは、M1_DEV_NOAUTH=0 を付けて起動する
export M1_DEV_NOAUTH="${M1_DEV_NOAUTH:-1}"
cd "$REPO/m1" && exec node server/server.mjs
