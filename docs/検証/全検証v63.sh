#!/bin/bash
# v6.3：初期状態から、DDLの適用→回帰（T01〜T12。変更しない）→T13（通知）→T14（運用開始の宣言の前：ゲート・復旧・期限）→T14（宣言後：先行永続化・復元と再適用・異常系）。使い方：全検証v63.sh <DDLファイル> <実行番号>
D="C:/Users/info/Dev/meo-kuchikomi-reply/docs/検証"
bash "$D/全検証v63-回帰.sh" "$1" "$2" > /dev/null 2>&1
OUT="$D/実行記録/run-$2"
"$D/psqlf63.sh" "$D/T13-通知の顧客分離と移行.sql" -q >> "$OUT/04-試験の出力.txt" 2>&1
node "$D/T14-ゲート・復旧・削除記録の先行永続化.cjs" pre "$2" > "$OUT/07-T14-pre.txt" 2>&1
node "$D/T14-ゲート・復旧・削除記録の先行永続化.cjs" op "$2" > "$OUT/08-T14-op.txt" 2>&1
"$D/psqlf63.sh" "$D/Q-結果の集計.sql" -q > "$OUT/05-結果の集計.txt" 2>&1
"$D/psqlf63.sh" "$D/Q-全結果.sql" -q > "$OUT/06-全結果.txt" 2>&1
cat "$OUT/05-結果の集計.txt"
