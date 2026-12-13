# DDLの定義・依存関係の確認と、未実装・未記述の関数の実装内容の整理

- 作成日：2026-12-11
- 方法：DDL案（v2〜v5.1、5ファイル）を**実行せず**、静的に読み取って、表・関数・トリガー・ビュー・RLS・追記専用の定義と参照を突き合わせた（点検用の一時スクリプト：`C:\Users\info\AppData\Local\Temp\claude\s\242215250772\scratchpad\ddl-deps.mjs`。プロジェクトのファイルではない）。**解析は近似**であり（動的に作るトリガー、複数行の記述などは取りこぼし得る）、最終の確認は、検証環境での適用で行う
- **結論：DDLは完成していない。** 未実装・未記述の関数が残っており、今回の点検で、設計上の不具合も見つかった。**「DDL完成」とは判断していない**（完成の基準は8章）

---

## 1. 目録（静的に数えた範囲）

| 種類 | 数 | 備考 |
|---|---|---|
| 表 | 約117 | 改名・削除を反映（`escalations` → `quality_review_cases` など） |
| 関数 | 約72（定義の重複を除く） | 同名で複数回定義されたもの15（後の定義が有効） |
| トリガー | 約47（個別）＋動的に作成（追記専用・監査・履歴） | 追記専用88表、監査ログのトリガー、変更履歴 |
| ビュー | 11 | |
| RLSのポリシー | 約112（読み取り） | 書き込みは関数経由の設計 |
| 型 | 17＋追加の値 | |

---

## 2. 点検で見つけた不具合

### 2.1 修正済み（DDL案を更新した）

| # | 不具合 | 修正 |
|---|---|---|
| 1 | v4で関数を作り直す際、v3のビューが依存していて削除に失敗する | ビューを先に削除（v4） |
| 2 | v5でも同じ関数を不要に削除していた | 置き換えに変更（v5） |
| 3 | ビューの列が変わるのに `create or replace view` を使っていた（v5・v5.1） | 先に削除して再作成 |
| 4 | **口コミの「最新の版」を可変の列で持つ設計が、追記専用（`reviews` は追記専用）と矛盾**。更新が必ず拒否される | 列をやめ、`current_revision_id(review_id)` 関数で求める（v3・v4・v5・v5.1） |
| 5 | `declare_operational` の本体が、品質責任者「1名以上」のまま（v5・v5.1の方針は2名以上。コメントのみの更新だった） | 本体を2名以上に修正（v4） |
| 6 | **承認後の状態遷移（システムの処理）が、遷移表で許可されていない**（`{quality_lead,admin}` のみ）。承認しても `approved` にならない | 遷移表にシステムを追加（v5.1） |
| 7 | **ビューが所有者の権限で実行され、基の表のRLSを迂回する**（顧客をまたいで読める恐れ） | 全ビューを `security_invoker` に（v5.1。PostgreSQL 15以降） |
| 8 | RLSが有効なのに読み取りのポリシーがなく、**全拒否になる表が7つ** | ポリシーを追加（v5.1） |
| 9 | 設定・マスタ表（スタッフ・担当・営業時間・AI設定・分類など）に変更履歴がない | 変更履歴のトリガーを追加（v5.1） |
| 10 | `open_incident` が呼び出されるだけで、本体が未定義 | 本体を記述（v5.1。システム実行者の扱いは未決：3章） |
| 11 | `on_status_event`・`check_admin_request_event` が、コメントで「置き換える」とだけ書かれ、本体はv2のまま | 最終の本体を記述（v5.1） |

### 2.2 未修正（本書の3〜5章で実装内容を整理。実装は未）

| # | 不具合 | 内容 |
|---|---|---|
| A | `apply_rule_version`（v2）が、v3で作り直した `incidents` の存在しない列（`status`、`rule_set_id`）を参照 | 実行時に失敗する。事案との関連は `incident_links`（ルール版）経由で判定する形に書き換える |
| B | `finalize_regression_run` が一時表（`on commit drop`）を使う | 同一トランザクションで2回呼ぶと失敗する。CTEまたは一意な名前に書き換える |
| C | `on_attempt_event`（v3）が、返信の状態を直接更新（状態遷移表を迂回）し、相違の3分類・正規化の比較が未実装 | 状態イベント経由・3分類に書き換える（3章） |
| D | `on_review_revision`（v3）が、システム実行の指定なしで状態イベントを追記する | 人の操作から呼ばれると、システム用の遷移が拒否される。冒頭で `app.actor=system` を設定する |
| E | `apply_rule_version` への追加条件（編集者の排除、全社共通の根拠、有効データセットの完全性）がコメントのみ | 本体に実装する |
| F | `begin_ai_call` の法務確認の確認、`check_model_status` の本番区分の法務確認がコメントのみ | 実装する |
| G | `check_pipeline_content` が、機械的検査の版（`checker_versions`）を確認しない | 追加する |
| H | RLSの一部が `app_role() in (...)` のまま（能力モデルと不整合） | `has_cap(...)` に統一 |
| I | インシデントの `incident_events.actor` が not null で、システム起票の実行者が存在しない | システム用のアカウントを置く／列を null 許容にする、のいずれか（要判断） |

---

## 3. 未実装・未記述の関数の実装内容

状態：**未**＝本体なし／**部分**＝本体はあるが追加・修正が必要。

| # | 関数（呼び出し元） | 状態 | 実装内容（入力・確認・書き込み） |
|---|---|---|---|
| 1 | `create_candidate(...)`（サーバー／品質責任者の手動） | 未 | 入力：顧客・範囲・検出種別・提案・根拠の配列（種別・参照ID・役割・要約）。確認：v2 5.2のC1〜C8（異なる返信3件以上、理由つきまたは確認済み1件以上、反例の探索、同一顧客、承認済みの横断分析、店舗固有の事実の混入なし、重複なし）。`distinct_replies`・`distinct_staff`・`individual_preference_risk` は根拠の行から**関数内で算出**。書き込み：`improvement_candidates`、`candidate_evidence`（同一トランザクション） |
| 2 | `evaluate_monitoring(monitoring_id)`（定期ジョブ） | 未 | 変更後・変更前の返信集合の作成、4指標（初回合格率・修正率・差し戻し率・重大不備率）の算出、信頼区間、判定（ok／warning／undetermined）、`monitoring_evaluations` への追記、期間の延長、即時調査の事案化 |
| 3 | `verify_audit_chain()`（日次ジョブ） | 未 | `audit_log` の連鎖の再計算、各追記専用表の行ダイジェストの再計算と照合。不一致を返し、事案（`integrity_check_failed`）を起票 |
| 4 | `execute_admin_request(request_id)` | 未 | 承認済み・未実行を確認し、`kind` ごとの実行関数（設定値の追記、権限の変更、AIサービス・モデル、データセットの有効化、横断分析の承認、投稿方式、再開、保持期間、本番モード、運用開始、バックアップの確認）を呼び、`executed` を追記。**kind ごとに1関数**（約16） |
| 5 | `collect_blob_ids(request, kind)`（`execute_erasure`） | 未 | 削除要請の対象の口コミ→版→返信→修正→検査→投稿→評価データのケース（`source_review_id`）→根拠の要約、をたどり、対象の `content_id` を返す。範囲（口コミのみ／派生物を含む）と種別で絞る |
| 6 | `execute_retention_erasure` / `propose_retention_erasure` | 未 | `v_retention_due` から削除要請（`origin=retention`）を起票。管理者1名の承認後、ジョブが `execute_erasure` と同じ処理を実行（承認者≠実行者） |
| 7 | `reapply_erasures()`（復元後の手順） | 未 | `erasure_ledger` と対象の記録に基づき、復元で戻った本文を再削除 |
| 8 | `execute_erasure` | 部分 | 匿名化（anonymize）の分岐、`dataset_case_withdrawals` の記録、外部タスクの作成の確認 |
| 9 | `record_post_result(attempt, event, …)` | 未 | 入力：実際の文章・実行日時・出どころ・結果の分類・識別・取得不可の理由。処理：文章を保管庫へ保存し、**正規化した文章とダイジェスト**を算出、承認文と比較（3分類）、`post_attempt_events` を追記。手動方式の投稿直前の口コミ再確認の記録も同時に |
| 10 | `on_attempt_event`（トリガー） | 部分 | 状態表（`post_attempt_state`）の更新（実装済み）。**修正**：返信の状態は、状態イベント経由（システム実行）で `posted` へ。3分類（`classify_post_diff`）の判定と、`content` の相違での事案の起票・`format_only` での警告のタスク |
| 11 | `sweep_unknown_posts()`（定期ジョブ） | 未 | 一定時間を超えた `in_progress` を `unknown` に。一定時間を超えた `unknown` を事案化 |
| 12 | `reconcile_post(attempt)` | 未 | 手動：担当者の確認の記録（確認者・時刻）。API：口コミの再取得による照合（将来） |
| 13 | `resolve_quality_review(case, resolution, note, policy)` | 未 | 品質責任者のみ。管理者への連絡が未完了なら拒否（トリガーでも確認）。`quality_review_events` に `resolved` を追記し、解決の種別に応じて、返信の状態を戻す（`resume_normal`→inspecting、`resume_with_policy`→対応方針を付けて生成へ、`generic_reply_only`、`request_fact_check`→事実確認の作成、`customer_confirmation`→確認タスク、`no_reply`→closed_no_reply） |
| 14 | 分類待ちの仮の行の作成（`reply_drafts` の挿入後のトリガー） | 未 | 返信の作成時に、`sensitive`・`uncertain`・`method='pending'` の分類を追加。規則・AIの分類の実行が失敗したままの場合は、期限で品質責任者確認へ（ジョブ） |
| 15 | `clients.data_mode` の更新のガード | 未 | `set_client_production_mode`（`app.client_mode_change`）以外からの更新を拒否。テストモードへ戻す専用の関数も、二者承認で |
| 16 | `apply_rule_version` | 部分 | 2.2のA・E。さらに：`rule_monitorings` の作成（監視の開始）、全社共通ルールの根拠の確認、有効データセットの完全性（除外で劣化していない）の確認 |
| 17 | `begin_ai_call` / `check_model_status` | 部分 | 2.2のF（法務確認の確認） |
| 18 | `finalize_regression_run` | 部分 | 2.2のB。除外されたケース（`dataset_case_withdrawals`）の除外、k回の実行の集計の検証 |
| 19 | `on_review_revision`（トリガー） | 部分 | 2.2のD。`app.actor=system` の設定、状態イベントの追記、投稿済みの確認タスクの作成 |
| 20 | 検査の記録後の事案の起票（`inspection_findings` の挿入後） | 未 | 重大度＝重大かつ項目が口コミ整合・店舗情報の正確性の指摘で、`open_incident('critical_fact_error')`。同じ返信で重複しない |
| 21 | 遅延・警告の通知の生成（定期ジョブ）`generate_sla_notifications()` | 未 | `v_approval_queue`・`v_quality_review_queue`・承認者0名・配置状況の悪化・法務確認の期限・バックアップの確認の期限・管理者判断待ちの滞留から、`notification_outbox` に追記（重複の抑止） |
| 22 | 配置状況の制限の記録 `record_client_restrictions()`（定期ジョブ） | 未 | `lead_coverage_level` の変化を `client_restriction_events` に追記（履歴用。制限そのものは導出値で、記録に依存しない） |
| 23 | `check_incident_close` | 部分 | 「調査者のみで終了」の判定の対象（`investigating` の記録）の整理（v3の状態名と整合） |
| 24 | `check_analysis_run` 等の `analysis_runs` の ai_call | 部分 | `ai_call_id` の必須化と、顧客の一致の確認 |
| 25 | 品質ルールの草案の更新 `update_rule_draft` | 未 | 品質責任者・管理者のみ。`rule_set_versions` の draft の内容の更新と、`rule_version_edits` の追記（編集者の記録） |
| 26 | 事実確認・店舗への連絡のタスク `request_fact_check` | 未 | `fact_check_requests` の作成と、返信の状態を `awaiting_fact_check` へ |

---

## 4. RPC（書き込みの入口）の定義状況

**重要な構造上の点**：設計では、`authenticated` に表への書き込み権限を一切与えず、書き込みは `SECURITY DEFINER` のRPC関数だけが行う。しかし、**DDL案に定義されたRPCは少数**（`create_post_attempt`・`apply_rule_version`・`rollback_rule`・`execute_erasure`・`declare_operational`・`set_client_production_mode`・`store_content`・`begin_ai_call` 程度）で、**残りの約45のRPCは関数として未定義**。単純な追記（例：承認・事案の記録）も、関数がなければ実行できない。

**方針案**：次の2種に分けて実装する。
1. **薄いラッパー**：1つの表への追記（権限・状態の検査はBEFOREトリガーが行う）。例：`approve_reply`、`record_management_contact`、`judge_post_diff`、`add_opinion`、`set_availability`
2. **複数表にまたがる処理**：本体を持つ。例：`import_review`、`save_edit`、`record_generation`、`record_inspection`、`create_candidate`、`resolve_quality_review`

（代替案：単純な追記表に限り、`authenticated` に追記（INSERT）の権限を与え、RLSの `with check` とトリガーで守る。RPCの数は減るが、入口が分散する。**入口をRPCに統一する案を推奨**。判断事項）

| 区分 | RPC | 状態 |
|---|---|---|
| 口コミ | `import_review`、`record_review_revision`、`classify` | 未 |
| 生成・検査 | `record_generation`、`record_inspection`、`finish_ai_call`、`submit_for_inspection`、`save_edit` | 未 |
| 承認 | `approve_reply`、`reject_reply`、`claim_item`、`release_claim`、`take_over_item` | 未 |
| 品質責任者確認 | `raise_quality_review`、`handle_quality_review`、`resolve_quality_review`、`request_fact_check`、`clear_fact_check` | 未 |
| 管理者への連絡 | `record_management_contact`、`record_management_decision`、`ack_management_record` | 未 |
| 引き継ぎ・不在 | `request_handover`、`add_handover_note`、`set_availability`、`end_availability` | 未 |
| 投稿 | `create_post_attempt` | **定義済み** |
| | `record_post_result`、`judge_post_diff`、`reconcile_post`、`set_posting_stop`、`request_posting_resume` | 未 |
| 改善・ルール | `create_candidate`、`add_opinion`、`decide_candidate`、`create_rule_draft`、`update_rule_draft`、`request_regression`、`record_result_view` | 未 |
| | `apply_rule_version`、`rollback_rule` | 定義済み（部分。3章16） |
| 管理者の変更 | `request_admin_change`、`approve_admin_change`、`execute_admin_request` と、kind ごとの実行関数 | 未 |
| スタッフ・権限 | `change_staff_role`、`deactivate_staff`、`transfer_primary_admin`、`assign_staff`、`unassign_staff` | 未（実行関数として） |
| AI・法務 | `register_ai_service_review`、`approve_ai_model`、`record_legal_review`、`attest_backup`、`set_retention_policy` | 未 |
| 本番化 | `declare_operational`、`set_client_production_mode` | 定義済み |
| AIゲート | `begin_ai_call` | 定義済み（部分） |
| 削除 | `create_erasure_request`、`approve_erasure` | 未 |
| | `execute_erasure` | 定義済み（部分） |
| 事案 | `open_incident` | v5.1で定義 |
| | `update_incident`、`add_corrective_action`、`close_incident` | 未 |
| 保管庫 | `store_content` | 定義済み |

---

## 5. RLS・権限の点検結果

| 点検 | 結果 |
|---|---|
| RLSが有効でない表 | なし（全表で有効） |
| RLSが有効で、読み取りのポリシーがない表 | 7表（2.1の8で修正） |
| ポリシーが存在しない表を対象にしているもの | なし |
| ビューのRLS迂回 | 2.1の7で修正（`security_invoker`）。**PostgreSQL 15未満では使えない**ため、版は15以上（Supabaseの既定は17）。検証環境も15以上にする |
| 能力モデルとの不整合 | 一部のポリシーが `app_role()` のまま（2.2のH）。統合時に `has_cap` へ統一 |
| 書き込み権限 | 全表から `anon`・`authenticated` の書き込みを取り上げる設計。**RPCが未定義の間は、書き込みの経路がない**（4章） |
| `service_role` の扱い | RLSを迂回する。整合は複合FK・トリガー・関数で守る設計。**`service_role` が呼ぶ関数（生成・検査の記録・分析・定期ジョブ）の一覧を、サーバー側の設計で確定**する |

---

## 6. 追記専用と、可変の表の整理

| 区分 | 表 | 備考 |
|---|---|---|
| 追記専用 | 約88表 | 業務・監査・イベント・台帳 |
| 状態を持つ可変の列（トリガーからのみ更新） | `reply_drafts.current_status`、`rule_sets.active_version_id`、`rule_set_versions.status`、`improvement_candidates.status`、`post_attempt_state` | 直接の更新は、`pg_trigger_depth()` で拒否 |
| 削除・匿名化のみ可変 | `content_blobs` | |
| 削除要請で行を削除 | `review_dedup_keys` | |
| 設定・マスタ（変更履歴つきで可変） | `clients`、`stores`、`store_facts`、`staff`、`staff_assignments`、営業時間・休日、AIサービス・モデル、プロンプトの枠、分類・法務の項目の定義、`gbp_locations`、`integration_sync_state`、`draft_transitions`、`role_capabilities` | v5.1で履歴のトリガーを追加 |
| 追記専用の表への更新の矛盾 | **解消済み**（`reviews` の最新版の列を廃止） | 静的に確認した範囲 |

---

## 7. 作成順（依存の層）

統合・検証では、次の順で作成する（各層は、前の層に依存）。

| 層 | 内容 |
|---|---|
| 0 | 拡張、列挙型（値の追加は別のトランザクション）、共通関数（`forbid_mutation`、`log_history*`、`current_actor_kind`） |
| 1 | スタッフ、顧客、店舗、能力、設定値、営業時間 |
| 2 | 保管庫、ルール（版）、口コミ・口コミの版、返信、生成・検査・修正・承認・状態遷移 |
| 3 | データセット、回帰テスト、改善候補、AI（サービス・モデル・プロンプト・台帳）、法務・保持・削除 |
| 4 | 投稿、事案、事実確認・品質責任者確認・管理者への連絡、引き継ぎ・不在、匿名化 |
| 5 | ビュー、トリガー（追記専用・監査・履歴）、RLS、`security_invoker` |
| 6 | 初期データ（能力・遷移表・分類・法務の項目・営業時間・設定値）。**マイグレーションとして投入**（運用開始の宣言前に限る） |

---

## 8. 「DDL完成」の判定基準

次の**すべて**を満たすまで、DDLの完成とは判断しない。

1. 本書3章の全関数が、本体を持つ（`[骨格]`の記述が0件。コメントだけの「置き換え」が0件）
2. 4章のすべてのRPCが定義されている（または、直接の追記を採る表が、RLSの `with check` つきで定義されている）
3. すべてのトリガー・ビュー・ポリシーが、参照先を持つ（静的な点検で未定義の参照が0件）
4. すべての表に、RLSと、読み取りのポリシー（またはサービス専用の明記）がある
5. v2〜v5.1を順に適用して、**エラーなく成功**し、`pg_dump` で出力した統合DDLを、空のDBに再適用して成功する
6. 12層の検証（準備5）のすべてが、期待どおり（拒否すべきものが通る失敗は0件）

**現状**：1〜6のいずれも未達（1・2・5・6は未着手または一部）。次の工程で、検証環境の準備後に進める。

---

## 9. 次の作業

1. 3章・4章の実装内容を、DDL（最終形）として記述する（承認後のコード・SQLの作成）
2. 設計判断：RPCの方式（4章）、システム起票の実行者（2.2のI）の決定
3. 検証環境の準備（導入前の確認：準備4）
