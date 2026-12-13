# Haiku機械検査：T-01〜T-04（および T-02・T-09）の変更箇所

検査者：Haiku（機械検査・事実照合のみ。判断はしない）
対象：m1/db/10_tables.sql・20_helpers_triggers.sql・30_rpc.sql、m1/server/server.mjs、m1/web/app.js、m1/tests/concurrency.sh
DB：m1_proto（localhost:54330、SELECTのみ）。ファイル・DB・テストの再実行はしていない。

## 検査結果

| # | 検査項目 | 判定 | 根拠（ファイル:行 ／ DB） |
|---|---|---|---|
| 1 | 権限検査→判定の行のロック→状態の読み取りの順 | 合格（注記あり） | 下記「項目1の詳細」 |
| 2 | _m1_draft：アクセス検査がロックより先。判定 for share → 返信案 for update。rpc_select_candidate も同順 | 合格 | 30_rpc.sql:28（アクセス検査）→:29（検査）→:30（`for share`）→:31（`for update`）。rpc_select_candidate は :231（アクセス検査）→:232（_m1_require）→:233（`for share`）→:238（`for update`） |
| 3 | _m1_set_judgment が for update で読み、p_expected 不一致で 40001。5つのRPCが p_expected を渡す | 合格 | 20_helpers_triggers.sql:79（`for update`）、:80-82（`p_expected is not null and v_from is distinct from p_expected` → `errcode = '40001'`）。渡し元：30_rpc.sql:131（rpc_hold_review、`j`）、:150（rpc_confirm_normal、'unclassified'）、:165（rpc_release_hold、'quality_review'）、:172（rpc_recheck_base_info、'insufficient_base_info'）、:62（rpc_upsert_store_profile、'insufficient_base_info'） |
| 4 | confirm_normal・release_hold が p_revision を検査（40001）。server が revision_id（uuid形式）を必須。app.js が data-rev を持ち revision_id を送信 | 合格（注記あり） | DB：30_rpc.sql:142（確定）、:160（解除）で `p_revision <> rev.id` → `errcode = '40001'`。server.mjs:120・:121 で `/^[0-9a-f-]{36}$/` 不一致を 400。app.js:127・:130 に `data-rev="${latest.id}"`、app.js:317・:318 で `revision_id: t.dataset.rev` を送信。注記：server の形式検査は 36 文字の16進・ハイフンの判定で、8-4-4-4-12 の厳密な形式ではない（最終的な型検査は DB の uuid 型）。また DB 側の p_revision は既定 null のため、省略時は検査されない（server が必須化して補っている） |
| 5 | _m1_item_involved が、提案者・分類者・版の作成者・返信案の作成者・draft_events の selected／edited／submitted を含む。reviewed・active の遷移で使用 | 合格 | 20_helpers_triggers.sql:89（proposed_by）、:91（ec.created_by）、:92（reply_versions.created_by）、:93（reply_drafts.created_by）、:94（draft_events の 'selected','edited','submitted'）。使用：:305（reviewed、reviewed_by）、:314（active、approved_by）。DB の prosrc でも同内容を確認 |
| 6 | 根拠の修正が3件未満で reviewed_by = approved_by なら拒否。submit の語句検査（削除語句・追加語句） | 合格 | 20_helpers_triggers.sql:323（`count(distinct ec.draft_id) ... < 3 and new.reviewed_by is not distinct from new.approved_by` → 'fewer than 3 edits requires different people'）。30_rpc.sql:292（削除：`position(ph in base_body) = 0 or position(ph in cur_body) > 0` で拒否）、:295（追加：`position(ph in cur_body) = 0 or position(ph in base_body) > 0` で拒否）。DB の prosrc でも確認 |
| 7 | chk_learning_proposer が DB に存在 | 合格 | DB（pg_constraint）：`chk_learning_proposer` が存在。定義は 10_tables.sql:142 と同じ（edit_pattern は proposed_by・proposer_role が NULL、manual は両方 NOT NULL） |
| 8 | server.mjs：40001・40P01 を 409。利用者向けの文言 | 合格 | server.mjs:283（`(e.code === '40001' || e.code === '40P01') ? 409`）。:245（利用者向けの文言「同時に操作されたため、処理が取り消されました。画面を更新して、状態を確認してから、やり直してください」） |
| 9 | reviewUi・approveUi が能力・involved_me・reviewed_by_me・evidence_drafts を使用。/api/learning が involved_me・reviewed_by_me・evidence_drafts・proposer_role を返す | 合格 | app.js:242-253（reviewUi：`can('review_learning')`、`i.involved_me`。approveUi：`i.proposer_role`、`can('approve_learning')`、`i.involved_me`、`i.evidence_drafts`、`i.reviewed_by_me`）。server.mjs:205（reviewed_by_me・proposer_role・proposed_by_me）、:206（evidence_drafts）、:211（involved_me） |
| 10 | 結果ファイル：03-summary（合格187・不合格0）、06-concurrency（合格28・不合格0。P1〜P9すべてに「デッドロックは起きない」の合格）、e2e/summary（合格97・不合格0）。negative_control.sql が T-01 の修正を無効にする内容か | 合格（注記あり） | 03-summary.txt は「合格\|187」で、不合格の欄はない（05-failures.txt は 0 バイト）。06-concurrency.txt は「並行試験：合格 28／不合格 0」、合格行 28、不合格行 0、「デッドロックは起きない」の合格行 9（P1〜P9 各1件）。e2e/summary.txt は見出し「合格 97／不合格 0」、試験行の合格 97（見出し行を除く）、不合格 0。negative_control.sql は存在し、_m1_lock_judgment を for update なしに、_m1_set_judgment を for update・p_expected 検査なしに置き換える（T-01 の修正を無効化） |
| 11 | admin の行（propose_learning なし、approve_learning あり）、規則（品質責任者提案→統括管理者のみ／それ以外→統括管理者不可）が残っている | 合格（前回比は判定不能） | DB の role_capabilities（role='admin'）：analyze_review, approve_learning, edit_reply, generate_reply, hold_review, manage_staff, manage_store_info, register_review, reject_reply, submit_reply, view_quality_metrics の11件。propose_learning なし、approve_learning あり。admin の manage_staff は db/a_auth.sql:94 の seed と一致。規則：20_helpers_triggers.sql:317-321（DB の prosrc にも「items proposed by a quality lead must be approved by an admin」「admins may only approve items proposed by a quality lead」が存在）。前回の DB 値はこの検査の入力にないため、前回からの差分は判定不能 |
| 12 | 工程Aファイル4件の SHA-256 が db/results/run-8/00-sha256.txt と一致 | 合格 | db/a_auth.sql `7b57d060…c8`、db/tests/a_tests.sql `0f874fda…3ce3`、db/tests/env_stub.sql `6a118a1b…a558`、db/tests/verify_helpers.sql `cce2c3fb…e525`。4件すべて記録値と一致 |

## 項目1の詳細（ロック前の判定・版の読み取りの列挙）

| 関数 | 順序（行） | ロック前の判定・版の読み取り |
|---|---|---|
| rpc_hold_review | _m1_review（:127の前）→ _m1_require（:127）→ 理由検査（:128）→ _m1_lock_judgment（:129）→ 状態（:130） | なし |
| rpc_confirm_normal | _m1_review → _m1_require（:137）→ _m1_lock_judgment（:138）→ 状態・版（:139以降） | なし |
| rpc_release_hold | _m1_review → _m1_require（:155）→ _m1_lock_judgment（:156）→ 版（:159以降） | なし |
| rpc_recheck_base_info | _m1_review → _m1_require（:170）→ _m1_lock_judgment（:171） | なし |
| rpc_add_revision | _m1_review → _m1_require（:89）→ _m1_lock_judgment（:90）→ 版の採番（:91） | なし |
| rpc_record_analysis | _m1_review → _m1_require（:102）→ _m1_lock_judgment（:103）→ 最新の版（:104）・判定（:109以降） | なし |
| rpc_upsert_store_profile | _m1_store → _m1_require（:56）→ store_profiles への書き込み（:57-58）→ 判定の候補の列挙（:60）→ 行ごとに _m1_lock_judgment（:61）→ ロック後の判定で再確認（:61） | **あり：:60 の `select review_id from review_judgments where ... judgment = 'insufficient_base_info'` は、ロックなしで対象の口コミ（候補）を列挙している。判定の値の決定は、:61 のロック後の再確認で行う** |

## 不合格項目

不合格：0 件（判定不能：項目11 の前回比の部分のみ。ほかに判定不能の項目はなし）

## 補足（事実のみ）

- 項目1の rpc_upsert_store_profile の :60 は、ロック前に判定を読む（候補列挙）。判定の決定はロック後（:61）。
- 項目4：server.mjs:120・:121 の形式検査は `/^[0-9a-f-]{36}$/`。
- 項目10：03-summary.txt には「不合格」の欄がなく、不合格 0 は 05-failures.txt（0 バイト）から読み取った。
- 項目11：前回の role_capabilities の値は、この検査の入力に含まれないため、前回からの差分は確認していない。
