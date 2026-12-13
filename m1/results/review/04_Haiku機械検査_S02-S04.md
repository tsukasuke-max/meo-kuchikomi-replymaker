# Haiku 機械検査：S-02・S-03・S-04 の修正

- 検査日：2026-12-13
- 性質：読み取り専用の事実照合（判断はしていない）。DBはSELECTのみ（`default_transaction_read_only=on`）。
- 対象：m1/db/10_tables.sql・20_helpers_triggers.sql・30_rpc.sql、m1/web/app.js、m1/results/db_tests/、m1/results/e2e/、db/results/run-8/、db/ の工程Aファイル。
- 判定：合格／不合格／判定不能

## 結果一覧

| 項目 | 内容 | 判定 |
|---|---|---|
| 1 | `_m1_draft` の volatile・for update、下書きの読み取り、承認の更新と0件時の例外 | 合格 |
| 2 | 4ゲートが `_m1_judgment_share` を使用 | 合格（注記あり） |
| 3 | admin に propose_learning が無く、approve_learning がある | 合格（付記あり） |
| 4 | learning_items.proposer_role 列、提案者の記録、機械提案の提案者 NULL | 合格 |
| 5 | _m1_t_learning_gate の (a)(b)(c) | 合格 |
| 6 | 03-summary・06-concurrency・e2e/summary の内容 | 合格 |
| 7 | app.js の approveUi の表示分岐 | 合格 |
| 8 | 工程Aファイルの SHA-256 と run-8 の記録 | 合格 |

不合格項目数：**0**

## 項目ごとの根拠

### 1. 30_rpc.sql（合格）
- `_m1_draft`（25行目）：`volatile`。28行目 `select * into d from reply_drafts where id = p_draft for update;` で行をロック。
- `rpc_select_candidate`（231行目）：`select * into d from reply_drafts where review_id = s.review_id and status <> 'posted' for update;`
- `rpc_approve_reply`（323行目）：`update reply_drafts set status = 'approved' where id = d.id and status = 'awaiting_approval' and current_version_id = v.id;` の直後に `if not found then raise exception ... using errcode = '40001';`（0件なら例外）。

### 2. 20_helpers_triggers.sql（合格）
- `_m1_judgment_share`（52行目）：`for share` を持つ。
- 4ゲートはすべて `_m1_judgment_share` を使用。
  - 生成ゲート `_m1_t_gen_gate`（178行目）
  - 下書き状態ゲート `_m1_t_draft_gate`（216行目）
  - 承認ゲート `_m1_t_approval_gate`（232行目）
  - 投稿ゲート `_m1_t_post_gate`（255行目）
- `_m1_judgment(` の残存箇所（注記）：
  - 20_helpers_triggers.sql 161行目 `j := _m1_judgment(new.review_id);`：`_m1_t_revision_ins`（review_revisions への挿入。口コミ版の更新による再分類のトリガー）。ゲートではないため、意図的に残る箇所。
  - 30_rpc.sql の 105・118・126・135・151・165・176・228・272行目：RPC本体の事前判定（ゲートではない）。内訳は、105・118（rpc_record_analysis）、126（rpc_hold_review）、135（rpc_confirm_normal）、151（rpc_release_hold）、165（rpc_recheck_base_info）、176（rpc_generation_context）、228（rpc_select_candidate）、272（rpc_submit_reply）。

### 3. role_capabilities（合格）
- ソース（30_rpc.sql 15〜25行目）：admin の行は `register_review, analyze_review, hold_review, generate_reply, edit_reply, submit_reply, reject_reply, approve_learning, view_quality_metrics, manage_store_info`。`propose_learning` は無く、`approve_learning` はある。
- DB（m1_proto）の `select count(*) from role_capabilities where role='admin' and capability='propose_learning'` は 0。`approve_learning` は行あり。
- 付記：DBの admin の能力には `manage_staff` も含まれる（11行）。30_rpc.sql の insert には無い。`manage_staff` は工程A（db/a_auth.sql 91・94行目）で定義されているため、出所は工程Aであり、M1の判定の不一致ではない。

### 4. proposer_role（合格）
- DB：learning_items に `proposer_role`（text、NULL可、既定値なし）、`proposed_by`（uuid）、`reviewed_by`、`approved_by` がある。
- ソース（10_tables.sql 135〜136行目）：`proposer_role text check (proposer_role in ('operator', 'quality_lead'))`。
- `rpc_propose_learning`（437行目以降）：insert に `proposer_role` として `app_role()::text` を記録。
- `rpc_propose_learning_from_edits`（408行目以降）：insert の列に `proposed_by` として `null`、`proposer_role` の列は指定なし（既定値なしのため NULL）。

### 5. _m1_t_learning_gate（合格）（20_helpers_triggers.sql 269行目以降）
- (a) reviewed への遷移：`if new.reviewed_by is not distinct from new.proposed_by or exists (... v.created_by = new.reviewed_by)` で「提案者」「根拠の編集者」を拒否。
- (b) active への遷移：
  - 同じ検査（`new.approved_by is not distinct from new.proposed_by` と根拠の編集者）。
  - `if new.proposer_role = 'quality_lead'` のとき、承認者の role が 'admin' 以外なら拒否。
  - `elsif` で、承認者の role が 'admin' なら拒否（統括管理者は、それ以外を承認しない）。
- (c) 上書き禁止：`reviewed_by`・`approved_by` が既に設定済みで変わる場合に、`reviewer / approver records cannot be overwritten` で拒否。

### 6. 結果ファイル（合格）
- db_tests/03-summary.txt：`合格|160`。不合格の行はない。04-all.txt は「合格」の行が160件、「不合格」の行が0件で一致。05-failures.txt は0バイト。
- db_tests/06-concurrency.txt：3行とも「合格」。
  - 1行目に psql の `ERROR: draft is not awaiting approval (status=drafting)` の文字列があるが、これは「承認待ちでなくなった下書きの承認を拒否する」ことを確かめた想定どおりの拒否メッセージ。
- e2e/summary.txt：`合格 79／不合格 0`。項目行は79件（先頭の見出し行を除き、`合格` で始まる行は計80行で、見出し1行を除くと79件）。不合格の行は0件。

### 7. app.js の approveUi（合格）（web/app.js 242〜249行目）
- `needAdmin = i.proposer_role === 'quality_lead'`。
- 品質責任者が提案した項目：`mayRole = me.role === 'admin'`。管理者以外には「統括管理者が承認します（D-5）」を表示。
- それ以外の項目：`mayRole = me.role === 'quality_lead'`。品質責任者以外には「承認できるのは、品質責任者です（統括管理者は、品質責任者が提案した項目のみ）」を表示。
- 提案者本人は「自分が提案した項目は、承認できません」を表示。

### 8. 工程Aのハッシュ（合格）
- db/results/run-8/00-sha256.txt の記録と、現在のファイルの SHA-256 は、4件とも一致。
  - db/a_auth.sql：`7b57d060…bcc8`
  - db/tests/a_tests.sql：`0f874fda…3fce3`
  - db/tests/env_stub.sql：`6a118a1b…a7558`
  - db/tests/verify_helpers.sql：`cce2c3fb…e5e525f`

## 検査の範囲外・未実施
- m1/server/server.mjs と m1/tests/ のソースは、本検査の項目では個別に照合していない（結果ファイルの内容のみ確認）。
- 上記の判定は、指定の項目に対する事実照合であり、設計の妥当性の判断は含まない。
