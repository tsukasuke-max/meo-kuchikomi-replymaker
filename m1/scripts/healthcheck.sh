#!/bin/bash
# 稼働の確認（cron・systemd timer から、5〜10分ごとに実行）。異常があれば、メッセージを出して、終了コード 2。M1_ALERT_WEBHOOK_URL があれば、そこへ、通知する。
#   確認：①画面サーバー（/healthz）②PostgreSQL ③最新のバックアップの新しさ ④ディスクの空き
#   環境変数：M1_HEALTH_URL（既定 http://127.0.0.1:8787）／M1_PUBLIC_HOST（本番：Hostヘッダーに使う）／M1_BACKUP_DIR・M1_BACKUP_MAX_AGE_HOURS（既定 36）・M1_DISK_MIN_FREE_PERCENT（既定 10）
#   M1_ALERT_WEBHOOK_URL（任意：Slack等の受信URL。{"text": "…"} を、POSTする。本文に、口コミ・個人情報は、含めない。このURLは、秘密として扱う）／M1_BACKUP_CHECK=0（バックアップの確認を、しない）
cd "$(dirname "$0")/.." || exit 1
source scripts/env.sh
URL="${M1_HEALTH_URL:-http://127.0.0.1:8787}"; MAXH="${M1_BACKUP_MAX_AGE_HOURS:-36}"; MINFREE="${M1_DISK_MIN_FREE_PERCENT:-10}"; DIR="${M1_BACKUP_DIR:-$M1_HOME/backups}"
PROBLEMS=()
HOSTH=(); [ -n "$M1_PUBLIC_HOST" ] && HOSTH=(-H "Host: $M1_PUBLIC_HOST")
CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "${HOSTH[@]}" "$URL/healthz" 2>/dev/null)"
[ "$CODE" = "200" ] || PROBLEMS+=("画面サーバーが、応答しません（/healthz: ${CODE:-接続できません}）")
psqlm1 -d postgres -Atc "select 1" >/dev/null 2>&1 || PROBLEMS+=("PostgreSQLに、接続できません")
if [ "${M1_BACKUP_CHECK:-1}" != "0" ]; then
  LAST="$(ls -1t "$DIR"/*.sql.enc 2>/dev/null | head -1)"
  if [ -z "$LAST" ]; then PROBLEMS+=("バックアップが、見つかりません（$DIR）")
  else AGE=$(( ( $(date +%s) - $(stat -c %Y "$LAST" 2>/dev/null || stat -f %m "$LAST") ) / 3600 )); [ "$AGE" -le "$MAXH" ] || PROBLEMS+=("最新のバックアップが、古すぎます（${AGE}時間前。上限 ${MAXH}時間）"); fi
fi
USED="$(df -P "${M1_PGDATA:-$M1_HOME}" 2>/dev/null | awk 'NR==2 {gsub("%","",$5); print $5}')"
[ -n "$USED" ] && [ $((100 - USED)) -lt "$MINFREE" ] && PROBLEMS+=("ディスクの空きが、少なくなっています（空き $((100 - USED))%。下限 ${MINFREE}%）")
if [ ${#PROBLEMS[@]} -gt 0 ]; then
  MSG="M1の異常：$(IFS='；'; echo "${PROBLEMS[*]}")"; echo "$MSG" >&2
  if [ -n "$M1_ALERT_WEBHOOK_URL" ]; then printf '{"text": "%s"}' "${MSG//\"/\'}" | curl -s -o /dev/null --max-time 10 -X POST -H 'Content-Type: application/json' --data-binary @- "$M1_ALERT_WEBHOOK_URL" || echo "通知の送信に失敗しました" >&2; fi
  exit 2
fi
exit 0
