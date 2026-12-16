#!/bin/bash
# M1専用クラスターに、DBを新規作成する（既存のDBには触れない）。使い方：build_db.sh <DB名(m1_で始まる)> [verify]
#  工程A（db/a_auth.sql）は、そのまま流用（無断で作り直さない）。M1の追加（m1/db/10,20,30）を、その上に適用する。
set -e
source "$(dirname "$0")/env.sh"
DB="$1"; case "$DB" in m1_*) ;; *) echo "DB名は m1_ で始まること"; exit 2;; esac
psqlm1 -d postgres -q -c "drop database if exists $DB" -c "create database $DB encoding 'UTF8' template template0"
psqlm1 -d $DB -q -f "$REPO/db/tests/env_stub.sql"
[ "$2" = "verify" ] && psqlm1 -d $DB -q -f "$REPO/db/tests/verify_helpers.sql"
psqlm1 -d $DB -q -f "$REPO/db/a_auth.sql"
for f in 10_tables 20_helpers_triggers 30_rpc 40_access 50_auto_normal 60_self_approval 70_post_learning 80_reject_learning 90_keywords 95_fact_edit 96_fact_length 97_ai_usage 98_gbp_content 99_gbp_connect 100_gbp_sync 101_gbp_post 102_security; do psqlm1 -d $DB -q -f "$REPO/m1/db/$f.sql"; done
# アプリ用の接続ロール（ログイン可。利用者ロール authenticated に SET ROLE して操作する。スーパーユーザー・RLS迂回なし）
APPPASS="$(cat "$M1_APP_PASS_FILE" 2>/dev/null || (mkdir -p "$(dirname "$M1_APP_PASS_FILE")"; head -c 18 /dev/urandom | base64 | tr -d '/+=' | tee "$M1_APP_PASS_FILE"))"
psqlm1 -d $DB -q -c "do \$\$ begin if not exists (select 1 from pg_roles where rolname='m1_app') then create role m1_app login nosuperuser nocreatedb nocreaterole noinherit nobypassrls; end if; end \$\$" -c "alter role m1_app password '$APPPASS'"
psqlm1 -d $DB -q -c "alter role m1_app set lc_messages = 'C'"   # DBのエラー文言を英語に固定（サーバー・試験が、文言で判定するため。OSのロケールに依存させない。ロールごとの設定は、管理者が設定すれば、一般ロールにも効く）
psqlm1 -d $DB -q -c "grant authenticated to m1_app" -c "grant usage on schema public to m1_app" -c "grant execute on function m1_login_lookup(text) to m1_app" -c "grant execute on function m1_resolve_url(text), m1_resolve_code(text), m1_staff_in_client(uuid, uuid), m1_session_valid(uuid, uuid, uuid), m1_record_access(uuid, uuid, text) to m1_app"
psqlm1 -d $DB -q -c "grant execute on function m1_gbp_purge_expired(), m1_gbp_secret_put(uuid, text, text, text), m1_gbp_secret_get(uuid), m1_gbp_secret_delete(uuid), m1_gbp_touch(uuid, boolean, text), m1_gbp_due_syncs(), m1_gbp_claim_post(), m1_gbp_post_result(uuid, text, text, text, text), m1_gbp_due_checks(), m1_set_password(uuid, text, text), m1_login_by_staff(uuid), m1_session_create(text, uuid, text, uuid, jsonb, int), m1_session_get(text), m1_session_delete(text), m1_session_delete_staff(uuid, text), m1_session_purge() to m1_app"   # 期限切れの口コミ本文の、定期の削除（サーバーの定期処理）
echo "built $DB"
