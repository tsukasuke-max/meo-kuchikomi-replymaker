# 12 Haiku機械検査：統括管理者の学習項目の確認・承認（2026-12-14の経営判断）

検査日：2026-12-14。方法：読み取りのみ（DBへは接続していない）。変更したのは、この結果ファイルだけ。
区分：権限の変更のため、メモリの方針（レビュー方針）の「セキュリティ・権限」区分に当たる。**Haikuの機械検査は、Opusの独立確認の代わりにならない。** Opusの独立確認が必要（下の「未了」を参照）。

## 対象（行番号）

- `db/20_helpers_triggers.sql`：`_m1_item_involved` 88〜94、`_m1_item_involves_role` 97〜98、`_m1_t_learning_gate` 290〜343（遷移の許可 302〜305、reviewed段 306〜315、active段 316〜336）
- `db/30_rpc.sql`：能力の追加 13、能力表 19〜23、`rpc_review_learning` 474〜486、`rpc_approve_learning` 488〜494、`rpc_retire_learning` 496〜501、`rpc_set_case_status` 503〜509、`rpc_items_ql_info` 615〜617、権限の付与ループ 674〜677
- `db/a_auth.sql`（工程A、参照のみ）：`app_role` 100〜102、`has_cap` 103〜105、`app_can_access` 106〜
- `web/app.js`：`reviewUi` 259〜264、`approveUi` 265〜273
- `server/server.mjs`：`/api/learning` 215〜234（involved・ql情報の付与は 222〜225）

## 判定

| # | 確認項目 | 判定 | 該当行・根拠 |
|---|---|---|---|
| 1 | 統括管理者の確認（reviewed）は「品質責任者が提案・修正に関与した項目」に限られ、却下も同様か | **RPC：合格／トリガー：不合格（中）** | RPC：480行で、`review_ql_learning` の能力と `_m1_item_involves_role(…,'quality_lead')` を、accept と reject の分岐の前に検査している。トリガー：reviewed段（312〜314）は、確認（accept）に限って統括管理者の条件を検査している。却下の遷移（303〜304行の `('candidate','rejected')`、`('reviewed','rejected')`）には、役割・関与の検査がない。現状はRPCが唯一の書き込み経路で（authenticated にテーブルの書き込み権限はない）、防止は保たれている。ただし、トリガーは多層防御として却下を制限していない。 |
| 2 | 統括管理者の承認（active）は「品質責任者が関与」か「品質責任者が確認」だけか。提案者・根拠の編集者は、役割に関係なく確認・承認できないままか | **承認：合格。確認・却下の関与の検査：不合格（中）** | 承認：approver の関与の検査（321〜323）。品質責任者提案は統括管理者のみ（324〜325）。統括管理者は、`_m1_item_involves_role(quality_lead)` か reviewer が quality_lead のときだけ承認可（326〜330）。確認（accept）の関与の検査は 309〜311（役割に関係なし）。不合格の点：却下（reject）の経路（RPC 480行以降の reject 分岐、トリガー 303〜304）は、提案者・編集者による却下を拒否しない。画面（reviewUi 262）は関与者に却下を出さないので、DBと画面に差がある。 |
| 3 | 根拠3件未満の項目で、確認者＝承認者を禁じる規則が残っているか | **合格** | 332〜335：`count(distinct ec.draft_id) < 3` かつ `reviewed_by is not distinct from approved_by` なら拒否。画面の文言（app.js 271）も同じ条件。 |
| 4 | `review_ql_learning` が admin 以外に付与されていないか。review_learning・approve_learning・approve_reply の能力表が、他の役割で変わっていないか | **合格** | `review_ql_learning` の付与は、admin（23行）だけ。`review_learning` は quality_lead だけ（20〜21行、admin・operator になし）。`approve_learning` は quality_lead と admin（21・23行）。`approve_reply` は quality_lead だけ（20行）。注記：「approve」という名前の能力はない。`approve_reply`（返信の承認）と解釈して検査した。前回の確認（results/review/05・07）の統括管理者の能力一覧と比べ、差分は `review_ql_learning` の追加だけ。 |
| 5 | 統括管理者に、返信の承認・通常の確定・保留の解除・事例の承認・学習の廃止の能力が付いていないか | **合格** | admin の能力は、register_review・analyze_review・hold_review・generate_reply・edit_reply・submit_reply・reject_reply・approve_learning・review_ql_learning・view_quality_metrics・manage_store_info（23行）。approve_reply・confirm_normal_review・release_hold はなし。事例の承認（`rpc_set_case_status` 509）と学習の廃止（`rpc_retire_learning` 500）は、`review_learning` を要求し、admin はそれを持たない。注記：reject_reply（返信の差し戻し）と hold_review は、今回の変更の対象外で、設計上の既存の能力。 |
| 6 | 画面の条件（reviewUi・approveUi）が、DBの条件と一致しているか | **不合格（低。画面が厳しい方向のずれ）** | 一致：reviewUi の確認（260、`review_learning` または `review_ql_learning`＋`involves_ql`）は、RPC 479〜480行と同じ。approveUi の統括管理者の条件（266〜268）は、トリガー 324〜330行と同じ。3件未満の条件（271）は、332〜335行と同じ。不一致：却下のボタン。DBは `review_learning` を持つ人（品質責任者）の却下を、関与・提案者の条件なしに許可する。画面は、approveUi で品質責任者提案の項目（266〜269行で early return）と関与者（270行）に却下を出さない。これは、既存の報告（results/review/07 の U-05）と同じ未解決事項。安全側のずれで、誤って active になることはない。 |
| 7 | 新関数 `rpc_items_ql_info` が、app_can_access で顧客分離を検査しているか | **合格** | 617行：`where i.id = any(p_items) and app_can_access(i.client_id, i.store_id)`。`app_can_access`（a_auth.sql 106〜）は app_gate_status と有効な担当者を検査する。674〜677行の付与ループで authenticated に実行権が付く。 |

## 指摘

- **中（トリガー・RPC）**：却下（reject）に、トリガーでの役割・関与の検査がない（303〜304行）。RPCの検査（480行）が唯一の防止。提案者・編集者による却下も、RPC・トリガーのどちらでも拒否されない。対応案：トリガーの `('candidate','rejected')`・`('reviewed','rejected')` に、統括管理者と関与者の検査を加える。または、却下も確認と同じ規則にすると決める（経営判断）。
- **低（画面とDBのずれ）**：却下ボタンの条件（approveUi 266〜272、reviewUi 262〜263）が、DBより厳しい。既存の U-05 と同じ。

## 判定できないこと・未了

- 実行試験は行っていない（DBに接続しない指示）。新しい規則（統括管理者の確認・承認、`rpc_items_ql_info`）の拒否動作は、`results/db_tests` に2026-12-14の実行結果がないため判定不能。
- 権限変更のため、Opusの独立確認が必要（メモリの方針）。中の指摘（却下の検査）が解消されるまで、この変更は合格扱いにしない。
- 文法の検証（PL/pgSQL の構文）は行っていない。
