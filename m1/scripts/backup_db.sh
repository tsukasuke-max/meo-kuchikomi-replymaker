#!/bin/bash
# DBの論理バックアップ（pg_dump）。使い方：scripts/backup_db.sh [DB名（既定 m1_proto）] [出力先フォルダ（既定 $M1_HOME/backups）]
# Googleから取得した口コミ本文は、期限つきの置き場（UNLOGGED表 gbp_review_content）にあり、30日を超えて保存してはならない。
# そのため、必ず --no-unlogged-table-data を付け、出力に、その表のデータが、含まれないことを、確認する（含まれていたら、出力を削除して、失敗にする）。
# 復元後は、期限つきの本文は、空になる（画面は「期限切れ」の案内になり、未返信の口コミは、次の同期で、Googleから、再取得される）。
cd "$(dirname "$0")/.." || exit 1
source scripts/env.sh
DB="${1:-${M1_DB:-m1_proto}}"; OUT_DIR="${2:-$M1_HOME/backups}"
mkdir -p "$OUT_DIR" || exit 1
OUT="$OUT_DIR/${DB}_$(date +%Y%m%d_%H%M%S).sql"
"$PG/pg_dump$EXE" -h localhost -p "$M1_PORT" -U postgres --no-unlogged-table-data -f "$OUT" "$DB" || { echo "バックアップに失敗しました" >&2; rm -f "$OUT"; exit 1; }
# 確認：期限つきの置き場のデータが、ないこと（--no-unlogged-table-data では、その表の COPY 自体が、出力されない。もし出ていて、行があれば、失敗）
N=$(awk '/^COPY public\.gbp_review_content /{f=1; n=0; next} f&&/^\\\.$/{print n; exit} f{n++}' "$OUT")
if [ -n "$N" ] && [ "$N" != "0" ]; then echo "中止：期限つきの本文が、バックアップに含まれています（行数=$N）。出力を削除しました。" >&2; rm -f "$OUT"; exit 2; fi
echo "バックアップ完了（期限つきの本文は、含まれていません）：$OUT"
