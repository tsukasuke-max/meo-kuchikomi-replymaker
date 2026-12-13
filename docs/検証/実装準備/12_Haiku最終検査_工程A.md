# 12 Haiku最終検査 工程A

- 検査日: 2026-12-13
- 性質: 機械的な検査のみ（読み取り専用）。SQL実行・DB接続・既存ファイルの作成と変更は行っていない（本レポートのみ作成）。
- 判定の凡例: 合格 / 不合格 / 判定不能（判定不能は判定不能のまま記載）

## 総合結果

| # | 項目 | 判定 |
|---|---|---|
| 1 | docs の原本DDLのSHA-256（v6 / v6.1 / v6.2 / v6.3） | 合格 |
| 2 | db\a_auth.sql の件数（table / function / trigger / policy / security definer） | 合格 |
| 2b | 全 create function の search_path 指定 | 合格 |
| 3 | run-7 / run-8 の 06-all.txt 集計・試験名の重複・不合格行 | 合格（不合格0） |
| 3b | run-7 / run-8 の 03-inventory.txt の schema_fingerprint 一致 | 合格 |
| 4 | 00-sha256.txt の記録と現在のファイルのハッシュ一致（run-7 / run-8 各4ファイル） | 合格 |
| 5 | run-7 の 09-concurrency.txt の判定 / 10-owner-checks.txt の件数 | 合格 |
| 6 | docs 配下で本日更新されたファイル（docs\検証\実装準備\ 以外） | 該当なし |

## 1. 原本DDLのSHA-256

| ファイル | 期待値 | 実測値 | 判定 |
|---|---|---|---|
| docs\統合版v6-DDL案.sql | b0ee3bfc… | B0EE3BFCE1F87D1649E4C4FEC0BC7295DC0C2ADF2A8E347D7B2C114C01539449 | 合格 |
| docs\統合版v6.1-DDL案.sql | 7eaf4e78… | 7EAF4E787D8F6686F82CD9A064DED0A4F2B3A10BF490C08AF18AE6AFD48DF64F | 合格 |
| docs\統合版v6.2-DDL案.sql | e8a42a82… | E8A42A829B3F9B758C22427521A19C07C3345DDE196AB3BA2A4535B86D549971 | 合格 |
| docs\統合版v6.3-DDL案.sql | 441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99 | 441F92D7054F615869EBD46D3001716971581803E08876A9DEC4148B1AD0AD99 | 合格（全64桁一致） |

## 2. db\a_auth.sql の件数

| 種別 | 期待 | 実測 | 判定 |
|---|---|---|---|
| create table | - | 8（app_gate, clients, stores, staff, staff_assignments, capabilities, role_capabilities, audit_log） | 記録のみ |
| create function | - | 23 | 記録のみ |
| create trigger（constraint trigger を含む） | - | 20（うち constraint trigger 1: trg_admin_floor。通常トリガー19） | 記録のみ |
| create policy | - | 10（うち restrictive 5: g_clients, g_stores, g_staff, g_assign, g_audit。permissive 5） | 記録のみ |
| security definer 付きの関数 | - | 21（definer なし2: forbid_mutation, gate_touch） | 記録のみ |

注: grep の「security definer」一致は22行だが、うち1行は説明コメント（9行目）のため、関数としては21。

### 2b. search_path の指定

- 全23関数の定義に `set search_path = pg_catalog, public, pg_temp` が付いていることを確認（audit_write は次行に set 句があるため、119行で確認）。
- 期待: 23 / 23。実測: 23 / 23。判定: 合格。

### 2c. 関数名・トリガー名・ポリシー名の重複

- 関数名: 23件すべて別名。重複なし。
- トリガー名: 20件すべて別名。重複なし。
- ポリシー名: 10件すべて別名。重複なし。
- 判定: 合格。
- 注: 目視での照合による（機械的な集計スクリプトは使用していない）。

## 3. 試験結果（run-7 / run-8 の 06-all.txt）

| 項目 | run-7 | run-8 | 判定 |
|---|---|---|---|
| 合格 | 130 | 130 | 記録のみ |
| 不合格 | 0 | 0 | 合格（期待 0） |
| 判定不能 | 3 | 3 | 記録のみ |
| 合計行数 | 133 | 133 | 整合（130+3=133） |
| 試験名（3列目）の重複 | なし | なし | 合格 |
| 06-all.txt の SHA-256 | - | run-7 と同一 | 記録のみ |

判定不能の3件（判定不能のまま記載）:
- 7-迂回: authenticated による request.jwt.claim.sub の自己設定（なりすまし）。疑似環境の制約。【実機で未確認】
- 8-監査: 末尾の行の削除の検知。ハッシュ連鎖だけでは検知できない（残存リスク）。
- 0-Supabase: 個人別ロール・プーラー接続・既定の権限・Auth管理API・auth.users への REFERENCES 付与。Supabase実機でのみ確認可能。

不合格の行: なし。

### 3b. schema_fingerprint

- run-7: `dc92caf22f2b1c791e01dd9945f783d5`
- run-8: `dc92caf22f2b1c791e01dd9945f783d5`
- 判定: 合格（同一）。

## 4. 00-sha256.txt の記録と現在のファイルの比較

| ファイル | 記録（run-7 / run-8 共通） | 現在のファイル | 判定 |
|---|---|---|---|
| db\a_auth.sql | 7b57d0609a26d921d954ff535ec4aa6e4de4fda128ce1b2398f42b248760bcc8 | 7b57d0609a26d921d954ff535ec4aa6e4de4fda128ce1b2398f42b248760bcc8 | 合格 |
| db\tests\a_tests.sql | 0f874fdaad52fd45859121ecea3b739e6ed755e77ebe6507165cd2657243fce3 | 0f874fdaad52fd45859121ecea3b739e6ed755e77ebe6507165cd2657243fce3 | 合格 |
| db\tests\env_stub.sql | 6a118a1b36075c191f046e24e19fa1cd886ffab4b311825a903aee61728a7558 | 6a118a1b36075c191f046e24e19fa1cd886ffab4b311825a903aee61728a7558 | 合格 |
| db\tests\verify_helpers.sql | cce2c3fbb42d0436932990e7937f65cac444d1c6099113338d248be90e5e525f | cce2c3fbb42d0436932990e7937f65cac444d1c6099113338d248be90e5e525f | 合格 |

- run-7 と run-8 の 00-sha256.txt の内容も同一。
- 判定: 合格（run-7 / run-8 とも、4ファイル全て現在のファイルと一致）。

## 5. 並行性・オーナー権限の確認（run-7）

- 09-concurrency.txt: 判定行は「判定: 合格（管理者が0名にならない）」。開始時の有効な管理者2名、終了時1名。2つ目のセッションは `cannot remove the last active admin` で拒否。期待どおり。判定: 合格。
- 10-owner-checks.txt: 合格 7 / 不合格 0。期待（合格7・不合格0）と一致。判定: 合格。
  - 最終状態: app_owner login=false bypassrls=false inherit=false

## 6. docs 配下で本日（2026-12-13）更新されたファイル

- docs 配下 511 ファイルのうち、更新日時が 2026-12-13 のものは、すべて docs\検証\実装準備\ 配下（01〜10 の 10 ファイル）。
- docs\検証\実装準備\ 以外で本日更新されたファイル: なし。
- 判定: 該当なし（対象外の変更なし）。
- 注: 本レポート（12_Haiku最終検査_工程A.md）は本検査で新規作成したもの。

## 総括

- 全項目で期待どおり（不合格0）。
- 試験の判定不能3件は、疑似環境と Supabase 実機の差に起因するもので、判定不能のまま残す（実機確認が必要）。
- 本検査は読み取り専用。SQL実行・DB接続は行っていない。
