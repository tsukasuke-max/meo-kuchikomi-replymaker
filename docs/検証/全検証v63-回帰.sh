#!/bin/bash
# v6.3：初期状態から DDL を適用し、既存の試験 T01〜T12（変更しない）を実行する。使い方：全検証v63-回帰.sh <DDLファイル> <実行番号>
D="C:/Users/info/Dev/meo-kuchikomi-reply/docs/検証"
bash "$D/再実行スクリプトv63.sh" "$1" "$2"
OUT="$D/実行記録/run-$2"
for f in T01-準備データ.sql 検証用-試験の補助.sql T03-準備（返信の流れの架空データ）.sql T02-RLSと権限.sql T04-構造と制約.sql T05-返信の流れ（候補・選択・承認・失効・投稿）.sql T06-削除処理・匿名化・本文なしの確認.sql T07-顧客の分離（複合外部キー）.sql 検証用-試験の補助v62.sql T08-スタッフ・担当割当の顧客分離.sql T09-関数の実行権限と間接的な迂回.sql T10-顧客間の情報漏えいの走査.sql T11-権限昇格と能力ベースの判定.sql T12-システム処理の記録と監査ログ.sql; do
  echo "=== $f" >> "$OUT/04-試験の出力.txt"; "$D/psqlf63.sh" "$D/$f" -q >> "$OUT/04-試験の出力.txt" 2>&1
done
"$D/psqlf63.sh" "$D/Q-結果の集計.sql" -q > "$OUT/05-結果の集計.txt" 2>&1
"$D/psqlf63.sh" "$D/Q-全結果.sql" -q > "$OUT/06-全結果.txt" 2>&1
cat "$OUT/05-結果の集計.txt" | tail -12
