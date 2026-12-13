# 08 Haiku機械検査 工程A

- 検査日: 2026-12-13
- 性質: 機械的な検査のみ（読み取り専用）。SQL実行・DB接続・ファイルの作成と変更は行っていない（本レポートのみ作成）。
- 判定の凡例: 合格 / 不合格 / 判定不能（判定不能は判定不能のまま記載）

## 総合結果

| # | 項目 | 判定 |
|---|---|---|
| 1 | 原本DDLのSHA-256 | 合格 |
| 2 | db\a_auth.sql の件数 | 合格 |
| 3 | 全create functionの search_path 指定 | 合格 |
| 4 | 関数名・トリガー名・ポリシー名の重複 | 合格 |
| 5 | run-4 の 06-all.txt 集計・run-2/3/4 比較 | 合格（※試験名の列の指定に注意。下記参照） |
| 6 | run-4 00-sha256.txt と実ファイルのハッシュ一致 | 不合格（a_auth.sql・a_tests.sql が不一致） |
| 7 | docs配下の既存ファイル変更（更新日時 2026-12-13） | 合格（対象外の変更なし） |

## 1. 原本DDLのSHA-256

| ファイル | 期待値 | 実測値 | 判定 |
|---|---|---|---|
| docs\統合版v6-DDL案.sql | b0ee3bfc で始まる | B0EE3BFCE1F87D1649E4C4FEC0BC7295DC0C2ADF2A8E347D7B2C114C01539449 | 合格 |
| docs\統合版v6.1-DDL案.sql | 7eaf4e78 で始まる | 7EAF4E787D8F6686F82CD9A064DED0A4F2B3A10BF490C08AF18AE6AFD48DF64F | 合格 |
| docs\統合版v6.2-DDL案.sql | e8a42a82 で始まる | E8A42A829B3F9B758C22427521A19C07C3345DDE196AB3BA2A4535B86D549971 | 合格 |
| docs\統合版v6.3-DDL案.sql | 441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99 | 441F92D7054F615869EBD46D3001716971581803E08876A9DEC4148B1AD0AD99（大文字小文字を除き完全一致） | 合格 |

## 2. db\a_auth.sql の件数

行頭が create で始まる文を数えた（コメント行の中の語は数えていない）。

| 項目 | 期待値 | 実測値 | 判定 |
|---|---|---|---|
| create table | 8 | 8（app_gate, clients, stores, staff, staff_assignments, capabilities, role_capabilities, audit_log） | 合格 |
| create function | 22 | 22 | 合格 |
| create trigger | 17 | 17 | 合格 |
| create policy | 10 | 10 | 合格 |
| うち as restrictive | 5 | 5（g_clients, g_stores, g_staff, g_assign, g_audit） | 合格 |
| security definer を含む create function | 20 | 20（非該当は forbid_mutation, gate_touch の2件） | 合格 |

grant execute の対象関数名（実測）:

- anon, authenticated に付与: app_gate_status()
- authenticated に付与: app_role(), has_cap(text), app_can_access(uuid, uuid)
- authenticated に付与（RPC 10件）: admin_create_client, admin_update_client, admin_create_store, admin_update_store, admin_register_staff, admin_set_staff_role, admin_set_staff_active, admin_assign_client, admin_unassign_client, admin_verify_audit_chain
- 付与なし（所有者のみ。ファイル内コメントの記載どおり）: _admin_check, _set_reason, audit_write, トリガー関数（forbid_mutation, gate_touch, audit_row, staff_guard, assignment_guard）

grant 対象 14関数 + 所有者のみ 8関数 = 22関数で、create function の一覧と一致。

## 3. create function の search_path 指定

- 期待値: 全22関数（forbid_mutation と gate_touch を含む）に `set search_path = pg_catalog, public, pg_temp` が付く
- 実測: 文字列 `set search_path = pg_catalog, public, pg_temp` の出現は 22 件。関数ごとの対応を確認し、22関数すべてに付いている（audit_write は定義の2行目に記載）。
- 付いていない関数: なし
- 判定: 合格

## 4. 重複の有無

- 関数名（create function）: 22件すべて一意。重複なし。判定: 合格
- トリガー名: 17件すべて一意。重複なし。判定: 合格
- ポリシー名: 10件すべて一意。重複なし（参考）。判定: 合格

## 5. db\results の集計

### run-4 06-all.txt

- 総行数 125（合格 122、判定不能 3、不合格 0）
- 期待値: 合格122・判定不能3・不合格0 → 実測と一致。判定: 合格
- 判定不能の行（3件。判定不能のまま記載）:
  1. 7-迂回: authenticated による request.jwt.claim.sub の自己設定（なりすまし）。【実機で未確認】
  2. 8-監査: 末尾の行の削除の検知（ハッシュ連鎖だけでは検知できない残存リスク）
  3. 0-Supabase: 個人別ロール・プーラー接続・既定の権限・Auth管理API・auth.users への REFERENCES 付与（Supabase実機でのみ確認可能）
- 不合格を含む行: 0件
- 試験名の重複:
  - 試験名（3列目）: 重複なし。
  - 注: 2列目は試験の区分（B-初期, 1-分離, 2-権限 など）であり、区分が同じ行が複数あるのは構造上当然のため、重複判定の対象外とした。試験名を2列目と読むのか3列目と読むのかは、指示の意図を確認してほしい。
- 判定: 合格

### run-1 / run-2 / run-3 / run-4 の比較

| run | 合格 | 判定不能 | 不合格 | 総行数 | 05-summary.txt |
|---|---|---|---|---|---|
| run-1 | 117 | 3 | 2 | 122 | 不合格\|2, 判定不能\|3, 合格\|117 |
| run-2 | 120 | 3 | 0 | 123 | 判定不能\|3, 合格\|120 |
| run-3 | 120 | 3 | 0 | 123 | 判定不能\|3, 合格\|120 |
| run-4 | 122 | 3 | 0 | 125 | 判定不能\|3, 合格\|122 |

- run-4 は run-3 から合格が +2（総行数 +2）。run-4 の 05-summary.txt と 06-all.txt の集計は一致する。
- run-1 のみ不合格 2 件を含む。run-2 以降は不合格 0。
- 注: 05-summary.txt は run-2 以降、不合格の行を出力していない（0件のため省略されていると見られる）。

## 6. run-4 00-sha256.txt と実ファイルの照合

| ファイル | run-4 記録値 | 現在の実測値 | 判定 |
|---|---|---|---|
| db\a_auth.sql | b2209444… | 7c7676f5b8018219cc482ca8bd72a204cf86e4dfbb8102b9ae6f9e9822db02a0 | 不合格（不一致） |
| db\tests\a_tests.sql | 16a9f53d… | 5ea0bec8258b7578dc08e75705b01cb5c24b0a70694ed42a696b539deccc41d0 | 不合格（不一致） |
| db\tests\env_stub.sql | 6a118a1b… | 6a118a1b36075c191f046e24e19fa1cd886ffab4b311825a903aee61728a7558 | 合格 |
| db\tests\verify_helpers.sql | cce2c3fb… | cce2c3fbb42d0436932990e7937f65cac444d1c6099113338d248be90e5e525f | 合格 |

- 不一致の補足（原因の特定はしていない）:
  - 改行コードの差ではない。a_auth.sql, a_tests.sql とも CRLF は 0 で、LF 正規化後の SHA-256 も現在の値と同じだった。
  - a_auth.sql の記録値（b2209444）は run-1〜run-4 で同一。現在の内容はこの記録より後に変わっている、または記録が実ファイルと対応していないと考えられる。
  - a_tests.sql の記録値は run-1 から run-4 で 85bd98cd → 16a9f53d と変わっており、いずれも現在の値（5ea0bec8）と一致しない。
  - 00-sha256.txt の時刻（01:17:47）は a_auth.sql の更新時刻（01:17:46）の直後だが、記録値と現在値が一致しない事実は変わらない。
- 判定: 不合格（a_auth.sql と a_tests.sql の2件が記録値と不一致）。この2ファイルを基準に run-4 の結果を再現扱いにするには、ハッシュを再取得して記録を整理する必要がある。

## 7. docs 配下の既存ファイルの変更

- 検査内容: docs 配下で更新日時が 2026-12-13 のファイルを列挙し、docs\検証\実装準備\ 以外にあるか確認。
- docs 配下の更新日時の分布: 2026-12-11 が 424 件、2026-12-12 が 77 件、2026-12-13 が 6 件。
- 2026-12-13 の 6 件（すべて docs\検証\実装準備\ 内）:
  - 01_既存資産と実装環境の確認.md
  - 02_初期仕様の確定と矛盾・判断事項.md
  - 03_実装単位A〜Hの計画.md
  - 04_Aの実装準備と事前確認.md
  - 05_Aの未決事項と承認依頼・全体報告.md
  - 06_Opus実装前レビュー_工程A.md
- docs\検証\実装準備\ 以外で 2026-12-13 に更新されたファイル: 0件
- 判定: 合格（対象外の既存ファイルの変更は検出されず）
- 限界: 更新日時による確認であり、内容の同一性までは保証しない。docs 配下の既存ファイルについて基準となるハッシュ記録はないため、12-11 や 12-12 に更新されたファイルが内容として入れ替わっていないことは、この検査では確認できない。

## 付記: 数値以外の所見

- 上記 3・4 の確認は、ファイル内の文字列の機械的な照合による。関数本体の正しさ・権限設計の妥当性は対象外。
- 判定不能の 3 件（5 の判定不能の行）は、検査の性質上、Supabase 実機または実環境でのみ確定できる。
