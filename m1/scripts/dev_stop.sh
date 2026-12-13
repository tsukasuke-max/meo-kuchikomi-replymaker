#!/bin/bash
# M1の画面サーバーとローカルPostgreSQL（M1専用クラスター）を止める。他のプロセスには触れない。
source "$(dirname "$0")/env.sh"
"$PG/pg_ctl.exe" -D C:/Users/info/m1dev/data stop -m fast 2>&1 | tail -1
