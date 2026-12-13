# 01 Haiku 機械検査（事実照合のみ）

検査日: 2026-12-13
対象: m1/db/10_tables.sql・20_helpers_triggers.sql・30_rpc.sql、m1/server/server.mjs、m1/tests/m1_tests.sql、m1/tests/e2e.mjs、工程A（db/a_auth.sql、db/tests/）
DB: m1_proto（localhost:54330、SELECT のみ。書き込み・DDL は行っていない）
判定は行わず、事実の照合結果のみを記す。

## 結果一覧

| # | 項目 | 結果 |
|---|------|------|
| 1 | 工程Aの SHA-256 | 判定不能（記録のある 4 件は一致。記録のない 3 件あり） |
| 2 | public 全表の RLS 有効 | 合格 |
| 3 | 4 ロールの public 表への書き込み権限なし | 合格 |
| 4 | public 関数の EXECUTE 付与 | 合格（注記あり） |
| 5 | rpc_* と SECURITY DEFINER 関数の search_path | 合格 |
| 6 | 追記専用トリガー（19 表） | 合格 |
| 7 | 本文を持つ列 | 合格 |
| 8 | learning_status と遷移表 | 合格（注記あり） |
| 9 | server.mjs の SQL 組み立て・接続先・ログ | 合格（注記あり） |
| 10 | 試験結果の記載 | 合格 |
| 11 | m1 外の更新ファイル | 不合格 |

不合格項目数: 1（項目 11）
判定不能項目数: 1（項目 1）

## 項目ごとの詳細

### 1. 工程Aのファイルの SHA-256（判定不能）

db/results/run-8/00-sha256.txt の記載値と実測値を比較した。

| ファイル | 記載値と実測値 |
|----------|----------------|
| db/a_auth.sql | 一致（7b57d060…cc8） |
| db/tests/a_tests.sql | 一致（0f874fda…3fce3） |
| db/tests/env_stub.sql | 一致（6a118a1b…a7558） |
| db/tests/verify_helpers.sql | 一致（cce2c3fb…e5e525f） |
| db/tests/a_concurrency.sh | 記載なし（実測 16dd37bd47e01bb4e9d901e8488c22c370889fb966de1c246990a9cf781ae404） |
| db/tests/a_inventory.sql | 記載なし（実測 f125a88f6e56da1e5fcd2927e67852029f3da9771e3ccf835091fe06e6c6a4b1） |
| db/tests/a_owner_checks.sh | 記載なし（実測 972e48a528e3ac6e09c479f963346a8a64a6f67d313a312fef95b023753abebe） |

db/results/run-1〜8 のいずれの 00-sha256.txt にも、上記 3 件（a_concurrency.sh、a_inventory.sql、a_owner_checks.sh）の記載はない。このため、これら 3 件は比較できず判定不能とした。

### 2. RLS（合格）

public スキーマの基底表 38 件すべてで relrowsecurity = t。有効でない表: なし。

### 3. 書き込み権限（合格）

information_schema.role_table_grants（authenticated・anon・service_role・m1_app、INSERT/UPDATE/DELETE/TRUNCATE）は 0 行。
pg_class.relacl を直接照会しても、PUBLIC を含め 0 行。

### 4. EXECUTE 付与（合格）

ロール oid: anon=16390、authenticated=16391、service_role=16392、app_owner=16393、m1_app=18383。

- authenticated と anon に EXECUTE がある関数は、すべて次のいずれかに該当した。
  - admin_*（10 関数）
  - rpc_*（31 関数）
  - app_gate_status（anon と authenticated）、app_role、has_cap、app_can_access
- PUBLIC（oid 0）への EXECUTE: なし。service_role への EXECUTE: なし。
- _m1_* への EXECUTE: 上記 4 ロールと PUBLIC には付与なし。
- m1_login_lookup の EXECUTE 付与先は m1_app と app_owner（関数の所有者ロール）。authenticated・anon・PUBLIC・service_role には付与なし。

注記: app_owner（所有者ロール）には public の全関数に EXECUTE が付与されている（所有者の既定の付与）。上記の判定は、指定された 4 ロールと PUBLIC を対象とした。「m1_app のみか」を所有者ロールを含めて厳密に読む場合、m1_login_lookup は不合格となる。

### 5. SECURITY DEFINER と search_path（合格）

- 30_rpc.sql の create function のうち rpc_* は全件（31 件）が SECURITY DEFINER かつ `set search_path = pg_catalog, public, pg_temp`。持たない rpc_* 関数: なし。
- 20_helpers_triggers.sql の SECURITY DEFINER 関数は全件が同じ search_path を持つ。
- SECURITY DEFINER でない関数（対象外）: 30_rpc.sql の _m1_rate、20_helpers_triggers.sql の _m1_sha256、_m1_diff_ratio、_m1_min_severity、_m1_sev_rank、_m1_forbid。

### 6. 追記専用トリガー（合格）

pg_trigger で確認した。指定の 19 表すべてに、_m1_forbid による UPDATE/DELETE 用トリガー（tgtype 27、有効 O）と TRUNCATE 用トリガー（tgtype 34、有効 O）がある。無い表: なし。

### 7. 本文を持つ列（合格）

information_schema.columns で列名が body・review_text・reply_text・posted_text のものは content_blobs.body（text）の 1 件のみ。

### 8. learning_status と遷移（合格）

- enum 7 値（順序どおり）: recorded, pending_analysis, candidate, reviewed, active, rejected, retired。DB と 10_tables.sql:15 が一致。
- 20_helpers_triggers.sql:272〜273 の許可遷移は、指定の 7 遷移と完全に一致。
- candidate→active などを許す記述: なし。

注記: 30_rpc.sql:452〜453 の rpc_approve_learning は、現在の状態を確認せずに `_m1_advance(i.id, 'active', ...)` を呼ぶ。遷移の可否は、20_helpers_triggers.sql:274 の遷移検査（reviewed→active 以外は例外）が拒否する。

### 9. server.mjs（合格）

- SQL のテンプレートリテラルに `${...}` が埋め込まれている箇所は、次の 2 行のみ。
  - server.mjs:82、83 の `${base}`。`base` は 80 行の固定の SELECT 文字列で、ユーザー入力は含まれない（固定 SQL 断片）。
  - ほかに `${...}` を含む行は、表示用の日本語文字列（68 行）、URL（246 行）、Cookie（257 行）、起動ログ（281 行）で、SQL ではない。
- pool.query・c.query を含む呼び出しは、値をすべて $1 以降のプレースホルダで渡している。
- DB 接続先: server.mjs:16 で host は 'localhost'。19 行で localhost と 127.0.0.1 以外なら例外を投げる。
- ログ出力:
  - 281 行（console.log）は、DB 名・host・port・バージョン表記のみ。
  - 276 行（console.error）は `e.code` と `e.message.slice(0, 200)` を出力する。本文と req の内容は出力していない。
  - 注記: DB 例外メッセージには、一意制約違反の詳細として値が含まれうる（ux_learning_open は learning content を含む）。口コミ本文そのものは含まれないことを確認した。
  - RAISE 文の % 引数（cap 名、status、tg_op など）に本文は含まれない。

### 10. 試験結果（合格）

- m1/results/db_tests/03-summary.txt: `合格|140`。
- m1/results/db_tests/02-run.txt: 合格行 140、不合格行・FAIL 行 0。05-failures.txt は 0 バイト。
- m1/results/e2e/summary.txt: 1 行目が「合格 77／不合格 0」。判定行は 77 件（うち不合格 0 件）。

再実行はしていない（ファイルの内容のみ確認）。

### 11. m1 外の更新ファイル（不合格）

m1 内で最も古いファイル: m1/scripts/env.sh（2026-12-13 21:32:55）。
この時刻より後に更新された m1 外のファイルは次の 1 件。

- `.gitignore`（2026-12-13 21:43:49）

db/ と docs/ の全ファイルは、基準時刻より前の更新であった（db/ は 2026-12-13 01:xx、docs/ は 2026-12-11）。
この結果は更新の是非を判断したものではなく、基準時刻より後に更新されたファイルの列挙である。

## 補足

- 検査は読み取りのみ。DB への書き込み・DDL は行っていない。
- 書き出したのはこのファイルのみ（m1/results/review/ を新規作成）。
