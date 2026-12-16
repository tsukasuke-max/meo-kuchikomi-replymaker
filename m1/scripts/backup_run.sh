#!/bin/bash
# 定期バックアップ（cron・systemd timer から実行）：バックアップ → 暗号化 → 古いものの削除 →（任意）別の場所へコピー
#   使い方：scripts/backup_run.sh [DB名（既定 m1_proto）]
#   環境変数：
#     M1_BACKUP_DIR              保存先（既定 $M1_HOME/backups）
#     M1_BACKUP_PASSPHRASE_FILE  暗号化の合言葉のファイル（必須。権限600。リポジトリの外。**これを失うと、復元できない**ため、別の場所にも控える）
#     M1_BACKUP_KEEP             残す世代数（既定 14）
#     M1_BACKUP_COPY_CMD         （任意）別の場所へコピーするコマンド。{} が、暗号化したファイルのパスに置き換わる（例：rclone copy {} remote:m1-backups）
# 期限つき本文（Googleの口コミ本文）は、バックアップに含まれない（backup_db.sh が、確認する）。平文のバックアップは、暗号化の後、削除する。
cd "$(dirname "$0")/.." || exit 1
source scripts/env.sh
DB="${1:-${M1_DB:-m1_proto}}"; DIR="${M1_BACKUP_DIR:-$M1_HOME/backups}"; KEEP="${M1_BACKUP_KEEP:-14}"
[ -n "$M1_BACKUP_PASSPHRASE_FILE" ] && [ -s "$M1_BACKUP_PASSPHRASE_FILE" ] || { echo "M1_BACKUP_PASSPHRASE_FILE（暗号化の合言葉のファイル）が、必要です" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl が、見つかりません" >&2; exit 1; }
OUTMSG="$(bash scripts/backup_db.sh "$DB" "$DIR")" || { echo "$OUTMSG" >&2; exit 1; }
PLAIN="$(echo "$OUTMSG" | sed 's/.*：//')"
[ -f "$PLAIN" ] || { echo "バックアップのファイルが、見つかりません" >&2; exit 1; }
openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -in "$PLAIN" -out "$PLAIN.enc" -pass "file:$M1_BACKUP_PASSPHRASE_FILE" || { rm -f "$PLAIN" "$PLAIN.enc"; echo "暗号化に失敗しました" >&2; exit 1; }
rm -f "$PLAIN"
chmod 600 "$PLAIN.enc" 2>/dev/null
# 古い世代の削除
ls -1t "$DIR/${DB}_"*.sql.enc 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r f; do rm -f "$f"; done
if [ -n "$M1_BACKUP_COPY_CMD" ]; then eval "${M1_BACKUP_COPY_CMD//\{\}/\"$PLAIN.enc\"}" || { echo "別の場所へのコピーに失敗しました（バックアップ自体は、保存済み：$PLAIN.enc）" >&2; exit 3; }; fi
echo "バックアップ完了（暗号化済み・期限つき本文なし）：$PLAIN.enc"
