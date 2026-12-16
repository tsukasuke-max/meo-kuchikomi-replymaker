#!/bin/bash
# バックアップから、新しいDBに復元する（既存のDBは、上書きしない）。使い方：scripts/restore_db.sh <バックアップ（.sql または .sql.enc）> <新しいDB名>
#   .sql.enc は、M1_BACKUP_PASSPHRASE_FILE（合言葉のファイル）で、復号する。復元後、件数を表示する。
#   復元後は、期限つき本文（Googleの口コミ本文）は、空。未返信の口コミは、次の同期で、Googleから、再取得される。アプリ用ロール（m1_app）の権限は、build_db.sh と同じ手順で、付け直すこと（このスクリプトは、データの復元のみ）
cd "$(dirname "$0")/.." || exit 1
source scripts/env.sh
SRC="$1"; NEWDB="$2"
[ -f "$SRC" ] && [[ "$NEWDB" =~ ^[a-z0-9_]{2,40}$ ]] || { echo "使い方：restore_db.sh <バックアップ> <新しいDB名（英小文字・数字・_）>" >&2; exit 1; }
if psqlm1 -d postgres -At -c "select 1 from pg_database where datname = '$NEWDB'" | grep -q 1; then echo "DB '$NEWDB' は、すでにあります。上書きしません（別の名前にしてください）" >&2; exit 1; fi
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
if [[ "$SRC" == *.enc ]]; then
  [ -s "$M1_BACKUP_PASSPHRASE_FILE" ] || { echo "M1_BACKUP_PASSPHRASE_FILE（合言葉のファイル）が、必要です" >&2; exit 1; }
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in "$SRC" -out "$TMP" -pass "file:$M1_BACKUP_PASSPHRASE_FILE" || { echo "復号に失敗しました（合言葉の違い・ファイルの破損）" >&2; exit 1; }
else cp "$SRC" "$TMP"; fi
psqlm1 -d postgres -q -c "create database $NEWDB" || exit 1
psqlm1 -d "$NEWDB" -q -f "$TMP" > /dev/null 2>&1 || { echo "復元に失敗しました。作成した DB '$NEWDB' を、確認・削除してください" >&2; exit 1; }
R="$(psqlm1 -d "$NEWDB" -At -F ' ' -c "select (select count(*) from reviews), (select count(*) from staff), (select count(*) from gbp_review_content)")"   # 日本語の文字列を、-c に渡すと、Windowsで、文字化けするため、数字だけ取得する
set -- $R
echo "復元完了：口コミ ${1}件／職員 ${2}人／期限つき本文 ${3}件（0が、正常）"
