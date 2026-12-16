#!/bin/bash
# 通常利用・運用担当者のホーム・承認の連続処理の試験を、それぞれ、新しい試験用DB（m1_access_test）で実行する（試験は、DBの状態に依存するため、毎回、作り直す）。
cd "$(dirname "$0")/.."
source scripts/env.sh
for t in access_e2e ui_op ui_queue ai_server_mock gbp_a1_mock gbp_a2_mock gbp_a3_mock gbp_fix_mock ui_gbp gbp_hidden security_prod; do
  scripts/build_db.sh m1_access_test > /dev/null 2>&1 && node scripts/seed.mjs m1_access_test > /dev/null 2>&1
  echo "== $t"; node tests/$t.mjs 2>&1 | tail -1
done
psqlm1 -d m1_access_test -q -At -f tests/access_db_checks.sql 2>&1 | tail -2 | head -1
