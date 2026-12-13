#!/bin/bash
# M1専用のローカルPostgreSQL（既存の検証用クラスターとは別）。架空データのみ。Supabase・外部AIには接続しない。
# 場所は、環境変数で変えられる（一覧は m1/config.mjs。既定は、<ホーム>/m1dev）。環境ごとの設定は、$M1_HOME/env.local.sh に書ける。
#   M1_HOME / M1_PG_BIN（psql・pg_ctl のあるフォルダ。未設定なら PATH の psql）/ M1_PGPORT / M1_PGPASS_FILE / M1_PGDATA / M1_APP_PASS_FILE
export PGCLIENTENCODING=UTF8
export PGOPTIONS="${PGOPTIONS:--c lc_messages=C}"   # DBのエラー文言を英語に固定（試験・サーバーが、文言で判定するため。OSのロケールに依存させない）
if [ -z "$M1_HOME" ]; then M1_HOME="$( (cygpath -m "$HOME" 2>/dev/null || echo "$HOME") )/m1dev"; fi
export M1_HOME
[ -f "$M1_HOME/env.local.sh" ] && source "$M1_HOME/env.local.sh"
EXE=""; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=".exe";; esac
if [ -z "$M1_PG_BIN" ]; then
  P="$(command -v psql 2>/dev/null)"
  if [ -n "$P" ]; then M1_PG_BIN="$(dirname "$P")"; else echo "PostgreSQL の bin フォルダが見つかりません。M1_PG_BIN を設定してください（psql・pg_ctl のある場所）" >&2; fi
fi
export M1_PG_BIN
export PG="$M1_PG_BIN"
export M1_PORT="${M1_PGPORT:-54330}"; export M1_PGPORT="$M1_PORT"
export M1_PGDATA="${M1_PGDATA:-$M1_HOME/data}"
export M1_PGPASS_FILE="${M1_PGPASS_FILE:-$M1_HOME/pgpass.txt}"
export M1_APP_PASS_FILE="${M1_APP_PASS_FILE:-$M1_HOME/apppass.txt}"
export PGPASSWORD="$(cat "$M1_PGPASS_FILE")"
export REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && (pwd -W 2>/dev/null || pwd))"
# psql だけ、DBのエラー文言を英語に固定（試験が、文言で判定するため。OSのロケールに依存させない）。環境変数で全体に出すと、node の pg にも効き、一般ロールが、接続できなくなる
psqlm1() { PGOPTIONS="-c lc_messages=C" "$PG/psql$EXE" -h localhost -p $M1_PORT -U postgres -v ON_ERROR_STOP=1 "$@"; }
