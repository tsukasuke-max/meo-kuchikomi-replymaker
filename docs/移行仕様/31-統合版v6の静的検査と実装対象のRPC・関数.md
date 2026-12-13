# 31 統合版v6の静的検査結果と、実装対象のRPC・関数の整理

- 作成日：2026-12-11（AIによる静的検査。**SQL実行・DB構築・コード変更なし**。評価項目は32のまま）
- 対象：[統合版v6-DDL案.sql](../統合版v6-DDL案.sql)／統合の記録：[30](30-統合版v6の統合記録（統合元・変更履歴・追跡）.md)
- 検査は、DDL案の文を字句的に解析したもの（**実行による検証ではない**）。近似の検査を含む

## 1. 静的検査の結果

| 区分 | 検査 | 結果 | 補足 |
|---|---|---|---|
| 構造 | ドル引用($$)の個数が偶数 | **合格** | 236個 |
| 構造 | 未分類の文がない（set check_function_bodies を除く） | **合格** |  |
| 構造 | 統合元の注記（[src:]）が、全ての文にある（do ブロックを除く） | **合格** | 注記 701 件 |
| 依存順 | 外部キーの参照先が、参照元より前に作成されている（表の文の順） | **合格** |  |
| 依存順 | 関数の引数の型が、組み込み型または作成済みの型 | **合格** |  |
| 参照 | 関数本体が参照する表・ビューが存在する（近似の字句検査。変数・別名は除外） | **合格** |  |
| トリガー | トリガー関数・対象の表が存在し、同じ表に同名のトリガーが重複しない（静的＋do ブロック） | **合格** | ｜静的 72・動的 254 |
| RLS | ポリシーの対象の表が存在し、重複がない | **合格** | ｜134件 |
| RLS | すべての表で、行レベルセキュリティが有効 | **合格** | ｜有効 134 / 表 134 |
| RLS | RLS有効の表すべてに、読み取りのポリシーがある（0件＝全拒否の表なし） | **合格** |  |
| 追記専用 | 追記専用でない表（設定・マスタ・保管庫・状態を持つ表）の一覧 | **合格** | 29表：staff,clients,industries,stores,staff_assignments,store_facts,rule_sets,rule_set_versions,reply_drafts,issue_tags,draft_transitions,dataset_versions,dataset_cases,improvement_candidates,content_bl |
| 権限 | has_cap で使う能力が、capabilities に定義されている | **合格** | ｜使用 22・定義 40 |
| 権限 | 使う能力の、少なくとも1つのロールが保有している | **合格** | 保有者なし： |
| 権限 | 候補の選択（select_reply_candidate）は、操作者・品質責任者のみ（管理者は不可） | **合格** | ["operator","quality_lead"] |
| 権限 | 返信の品質承認（approve_reply_quality）は、品質責任者のみ | **合格** | ["quality_lead"] |
| 権限 | 管理者の承認（approve_reply_executive）が残っていない（v5で廃止） | **合格** | [] |
| 権限 | 選択者・解除者が、返信の関与者（自己承認の禁止の対象）に含まれる | **合格** |  |
| 権限 | 選択の検査が select_reply_candidate を使い、承認済みの解除は reject_reply を要求 | **合格** |  |
| 権限 | check_approval の最終定義が、関与者（自己承認）を拒否する | **合格** | 1定義→最終 |
| 権限 | app_role() の固定判定の残り（不具合H：統合版でも未解消） | **要対応** | 54 箇所（解消は、次工程の書き換え） |
| 削除 | 登録表の種別が、content_kind に存在する | **合格** |  |
| 削除 | 「口コミ」範囲の登録列が、すべて collect_blob_ids に現れる | **合格** | ｜登録 47件 |
| 削除 | 保管庫を参照する列（*_content_id）が、すべて登録表にある（漏れ検出の静的版） | **合格** |  |
| 削除 | 登録表の列が、すべて実在する | **合格** |  |
| 削除 | execute_erasure が、新しい種別を対象にし、匿名化文のない行を消去する | **合格** |  |
| 削除 | 匿名化文は、review_body のみ・再特定リスクの検査（anonymization_reviews）必須（トリガー） | **合格** |  |
| 削除 | 本文なしの確認：元データの確認根拠・確認者必須、API の空欄だけでは本文なしにならない | **合格** |  |
| 権限 | 表の権限の取り上げ（revoke）が、すべての表の作成より後にある | **合格** | revoke の位置 706／最後の表の文 447 |
| 権限 | 今後作る表の既定の権限も取り上げる（alter default privileges） | **合格** |  |

集計：合格 28／要対応 1（要対応は、既知の不具合H＝`app_role()` の固定判定の残りのみ。統合では解消せず、次工程）。

### 追加の点検（統合元との照合）

| 点検 | 結果 |
|---|---|
| 旧版9ファイルと保存した旧版のSHA-256 | 全9件一致（旧版は未変更） |
| 統合元の和集合と統合版の、表・関数・トリガー・ビュー・ポリシー・索引・型の名前の差 | 統合元のみにあるもの：表 reply_candidate_selections、関数 check_candidate_selection・check_escalation_event（後者は統合時の判断で除去）、トリガー trg_check_escalation_event・trg_check_selection、ポリシー p_inc・p_incev・p_cand_sel、索引 ux_reviews_gref・uq_version_per_candidate（**いずれも、旧版で置換・削除されたもの、または統合時に除去したもの**）。**統合版のみにあるもの：なし** |
| 表134・関数112種類（business_minutes の2署名を含め113定義）・トリガー72（静的）＋254（do ブロックの展開）・ポリシー134（表ごとに一意）・ビュー14 | 統合元の和集合から、置換・削除分を除いた数と一致 |
| 依存順（外部キー） | 参照先が先に作成されている（rule_applications→incidents は再追加で解消） |
| 削除処理 | 登録表47件、登録漏れ0、収集関数に現れない列0、種別の未定義0。execute_erasure の匿名化は review_body のみ（再特定リスクの検査必須）、他は消去 |
| 権限 | 使う能力22件がすべて定義され（定義は40件）、保有者あり。select_reply_candidate＝操作者・品質責任者のみ。approve_reply_quality＝品質責任者のみ。approve_reply_executive は廃止 |
| RLS・追記専用 | 全134表でRLS有効、全表に読み取りのポリシーあり。追記専用でない表は29（設定・マスタ・保管庫・状態を持つ表。従来どおり） |

### 静的検査で見つけた、統合上の不具合（統合版で解消したもの・残るもの）

| # | 内容 | 扱い |
|---|---|---|
| 1 | begin_ai_call の署名変更（別の関数になる） | **解消**（旧署名を除去） |
| 2 | rule_applications→incidents の外部キー（元の順序では削除が失敗） | **解消**（再作成の後に再追加） |
| 3 | do ブロックの二重のトリガー作成 | **解消**（表ごとに1回） |
| 4 | 権限の取り上げが、v3以降の表に及ばない | **解消**（末尾に移動＋既定の権限） |
| 5 | 廃止された能力を参照する関数（check_escalation_event） | **解消**（除去） |
| 6 | `app_role()` の固定判定が、統合版にも残る（不具合H） | **未解消**（次工程：能力への置き換え） |
| 7 | 関数本体の一時表（finalize_regression_run の _agg：不具合B） | **未解消**（書き換えが必要） |
| 8 | business_minutes の2引数・3引数の2つが共存（v5.1。2引数が3引数を呼ぶ形） | 意図的（互換）。統合時に確認 |

## 2. 未実装のRPC・関数：実装対象と依存関係

- 実装対象＝初期リリースの区分A（[26](26-RPC・関数51件の分類（初期リリース範囲）.md)の37行）に含まれる名前を、**名前単位に展開**したもの：55件（うち、定義済み・部分は状態に記載）
- 「層」＝実装の順序（0＝他の未実装の関数に依存しない。数字が大きいほど後）。「26の行」＝26の区分Aの行番号
- 依存関係の検査：**書き込む表・読む表・呼ぶ関数・必要な能力のすべてが、統合版v6に存在する**（未定義の参照 0件）。必要な能力は、すべて保有者あり

| # | 名前 | 領域 | 工程 | 26の行 | 層 | 呼び出し元 | 必要な能力 | 書き込む表 | 読む表 | 呼ぶ関数 | 状態 | 備考 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `import_review` | 口コミ | 2 | 32 | 1 | 画面・取り込み | edit_reply | reviews、review_revisions、rating_inputs、review_dedup_keys、case_classifications | stores | `parse_rating`、`store_content`、`record_review_revision` | 未 | 星評価の正規化（parse_rating）。重複の検知 |
| 2 | `record_review_revision` | 口コミ | 2 | 5 | 0 | 画面・取り込み | edit_reply | review_revisions | review_revisions、rating_inputs | `store_content`、`current_revision_id` | 未 | 変更検知は on_review_revision（不具合D の修正が前提） |
| 3 | `confirm_review_body_none` | 口コミ | 2 | 4 | 0 | 画面（スタッフ） | edit_reply | review_revisions、review_body_confirmations | review_revisions | `store_content`、`check_body_confirmation` | 未 | 元データを確認したスタッフが確定。API の空欄だけでは不可（方針3） |
| 4 | `classify` | 判定 | 3 | 32 | 0 | 画面・サーバー | classify_raise | case_classifications | case_classifications | `exists_sensitive_code` | 未 | 引き下げは classify_lower＋理由 |
| 5 | `record_judgment` | 判定 | 3 | 33 | 0 | サーバー・画面 | generate_reply | generation_judgments | reviews | `current_judgment`、`base_info_missing`、`store_content` | 未 | 基礎情報不足は機械が判定（モデルを呼ばない） |
| 6 | `switch_to_quality_review` | 判定 | 3 | 34 | 1 | 画面 | raise_quality_review | generation_judgments | generation_judgments | `record_judgment` | 未 |  |
| 7 | `release_quality_review` | 判定 | 3 | 34 | 1 | 画面 | quality_review_resolve | generation_judgments | quality_review_cases | `record_judgment` | 未 |  |
| 8 | `raise_quality_review` | 確認 | 3 | 39 | 0 | 画面 | raise_quality_review | quality_review_cases、quality_review_events | reply_drafts |  | 未 |  |
| 9 | `handle_quality_review` | 確認 | 3 | 39 | 0 | 画面 | quality_review_handle | quality_review_events | quality_review_cases |  | 未 |  |
| 10 | `resolve_quality_review` | 確認 | 3 | 19 | 0 | 画面（品質責任者） | quality_review_resolve | quality_review_events | management_contacts、management_contact_events、quality_review_cases | `store_content` | 未 | 管理者への連絡が未了なら拒否（check_quality_review_event） |
| 11 | `request_fact_check` | 確認 | 3 | 31 | 0 | 画面 | request_fact_check | fact_check_requests | reply_drafts | `store_content` | 未 | 状態を awaiting_fact_check へ |
| 12 | `clear_fact_check` | 確認 | 3 | 40 | 0 | 画面（品質責任者） | clear_fact_check | fact_check_events | fact_check_requests | `store_content` | 未 |  |
| 13 | `record_management_contact` | 管理者連絡 | 3 | 41 | 0 | 画面 | contact_admin | management_contacts、management_contact_events | quality_review_cases | `store_content` | 未 |  |
| 14 | `record_management_decision` | 管理者連絡 | 3 | 41 | 0 | 画面 | record_management_decision | management_contact_events | management_contacts | `store_content` | 未 |  |
| 15 | `ack_management_record` | 管理者連絡 | 3 | 41 | 0 | 画面 | ack_management_record | management_contact_events | management_contacts |  | 未 |  |
| 16 | `begin_ai_call` | 生成 | 4 | 23 | 0 | 全てのAI呼び出し | generate_reply | ai_calls | ai_models、ai_service_reviews、clients | `check_model_status` | 部分（定義済み。不具合F：法務確認が未実装） | 署名は4.（v4）の10引数に統一（統合時に旧署名を除去） |
| 17 | `record_candidate_set` | 生成 | 4 | 1 | 0 | サーバー（生成の記録） | generate_reply | reply_candidate_sets、reply_candidates、reply_candidate_rule_versions | generation_judgments、reply_drafts、review_revisions | `store_content`、`current_judgment`、`generation_allowed`、`reply_codepoint_count`、`body_state_conditions` | 未 | 3案ちょうど（遅延制約） |
| 18 | `finish_ai_call` | 生成 | 4 | 35 | 0 | サーバー | generate_reply | ai_call_results | ai_calls |  | 未 |  |
| 19 | `select_reply_candidate` | 生成 | 5 | 2 | 0 | 画面（操作者・品質責任者） | select_reply_candidate | reply_versions、generation_runs、generation_rule_versions、reply_candidate_selection_events | reply_candidates、reply_candidate_sets、reply_candidate_rule_versions | `reply_codepoint_count`、`current_judgment` | 未 | 最初の版と選択事象を同一トランザクションで作る |
| 20 | `release_reply_candidate` | 生成 | 5 | 3 | 0 | 画面 | select_reply_candidate | reply_candidate_selection_events | reply_candidate_selection_events、reply_drafts | `version_is_released` | 未 | 承認済みの解除は reject_reply も必要 |
| 21 | `save_edit` | 修正 | 6 | 36 | 0 | 画面 | edit_reply | reply_versions、edit_records | reply_versions | `store_content`、`reply_codepoint_count`、`latest_version_id` | 未 | 新しい版＝以前の承認は失効（on_version_added） |
| 22 | `submit_for_inspection` | 検査 | 7 | 36 | 0 | 画面 | submit_reply | draft_status_events | reply_drafts |  | 未 |  |
| 23 | `record_inspection` | 検査 | 7 | 35 | 0 | サーバー（機械検査・AI検査） | submit_reply | inspections、inspection_findings、inspection_rule_versions | reply_versions、checker_versions | `store_content` | 未 | 不具合G：checker_versions の確認 |
| 24 | `approve_reply` | 承認 | 8 | 37 | 0 | 画面（品質責任者） | approve_reply_quality | approvals | reply_versions、inspections、reply_drafts | `reply_participants`、`generation_allowed`、`latest_version_id`、`current_revision_id`、`check_judgment_for_publish` | 未 | 最新版・検査合格・自己承認なし・判定が通常返信 |
| 25 | `reject_reply` | 承認 | 8 | 37 | 0 | 画面（品質責任者） | reject_reply | approvals | reply_versions | `store_content` | 未 | 理由はコード＋保管庫 |
| 26 | `create_post_attempt` | 投稿 | 9 | — | 0 | 画面 | record_post | post_attempts、post_attempt_rule_versions | approvals、reply_versions、reply_drafts、review_revisions、store_posting_modes、content_blobs | `current_revision_id`、`flag_enabled`、`approval_is_valid` | 定義済み | 承認版との複合外部キー（v5.3） |
| 27 | `record_post_result` | 投稿 | 10 | 15 | 2 | 画面（投稿者） | record_post | post_attempt_events | post_attempts | `classify_post_diff`、`normalize_reply_text`、`store_content`、`open_incident` | 未 | 不具合C：状態イベント経由に |
| 28 | `judge_post_diff` | 投稿 | 10 | 43 | 0 | 画面 | quality_review_handle | post_diff_reviews | post_attempt_events、post_attempts | `store_content` | 未 | 投稿者本人は判断できない |
| 29 | `set_posting_stop` | 安全 | — | 44 | 0 | 画面 | posting_stop | system_flags |  |  | 未 |  |
| 30 | `request_posting_resume` | 安全 | — | 44 | 0 | 画面 | admin_request | admin_requests、admin_request_events | system_flags |  | 未 | 二者承認 |
| 31 | `open_incident` | 事案 | 10 | — | 1 | トリガー・ジョブ・画面 | incident_open | incidents、incident_events、incident_links | staff | `record_system_action` | 定義済み（v5.1） | 不具合I：システム起票の実行者 |
| 32 | `update_incident` | 事案 | 10 | 51 | 0 | 画面 | incident_manage | incident_events | incidents | `store_content` | 未 |  |
| 33 | `add_corrective_action` | 事案 | 10 | 51 | 0 | 画面 | incident_manage | corrective_actions、corrective_action_events | incidents | `store_content` | 未 |  |
| 34 | `close_incident` | 事案 | 10 | 51 | 0 | 画面 | incident_close | incident_events | incidents、corrective_actions | `check_incident_close` | 未 |  |
| 35 | `record_system_action` | 監査 | — | 7 | 0 | トリガー・ジョブ | （内部） | system_action_log |  |  | 定義済み（v5.4） |  |
| 36 | `verify_audit_chain` | 監査 | 11 | 10 | 2 | 日次ジョブ | （ジョブ） | incidents | audit_log | `open_incident` | 未 |  |
| 37 | `verify_system_action_coverage` | 監査 | 11 | — | 2 | 日次ジョブ | （ジョブ） | incidents | v_system_action_gaps | `open_incident` | 未 | v_system_action_gaps が0件 |
| 38 | `collect_blob_ids` | 削除 | — | 6 | 0 | execute_erasure | （内部） |  | erasure_targets、vault_registry |  | 定義済み（v5.5） |  |
| 39 | `execute_erasure` | 削除 | — | 14 | 1 | 管理者 | erasure_execute | content_blobs、erasure_ledger、erasure_request_events、erasure_external_tasks | erasure_requests、anonymized_texts | `collect_blob_ids`、`policy` | 定義済み（v5.5で修正） | 匿名化は review_body のみ。リスク検査必須（方針2） |
| 40 | `create_erasure_request` | 削除 | — | 50 | 0 | 画面 | erasure_intake | erasure_requests、erasure_targets、erasure_request_events | reviews |  | 未 |  |
| 41 | `approve_erasure` | 削除 | — | 50 | 0 | 画面（管理者） | erasure_approve | erasure_request_events | erasure_requests |  | 未 | 承認者と実行者は別 |
| 42 | `reapply_erasures` | 削除 | — | 13 | 1 | 復元手順（管理者） | erasure_execute | content_blobs | erasure_ledger、erasure_targets | `collect_blob_ids` | 未 |  |
| 43 | `request_admin_change` | 管理 | — | 47 | 0 | 画面（管理者） | admin_request | admin_requests、admin_request_events |  |  | 未 | 二者承認 |
| 44 | `approve_admin_change` | 管理 | — | 47 | 0 | 画面（管理者） | admin_request | admin_request_events | admin_requests |  | 未 |  |
| 45 | `execute_admin_request` | 管理 | — | 11 | 0 | 承認後のジョブ | admin_request | admin_request_events、policy_settings | admin_requests |  | 未 | kindごとの実行 |
| 46 | `assign_staff` | 管理 | — | 48 | 0 | 実行関数 | staff_manage | staff_assignments | staff、stores |  | 未 |  |
| 47 | `register_ai_service_review` | AI・法務 | — | 49 | 0 | 画面 | ai_service_manage | ai_service_reviews | ai_services |  | 未 |  |
| 48 | `approve_ai_model` | AI・法務 | — | 49 | 0 | 画面 | ai_service_manage | ai_model_status_events | ai_models | `check_model_status` | 未 | 不具合F |
| 49 | `record_legal_review` | AI・法務 | — | 49 | 0 | 画面 | legal_review_record | legal_reviews | legal_review_items |  | 未 |  |
| 50 | `attest_backup` | AI・法務 | — | 49 | 0 | 画面 | admin_request | backup_attestations |  |  | 未 |  |
| 51 | `set_retention_policy` | AI・法務 | — | 49 | 0 | 画面 | admin_request | retention_policies |  |  | 未 |  |
| 52 | `register_store` | 店舗 | 1 | — | 0 | 画面（管理者） | admin_request | stores | clients |  | 未 | 変更履歴（log_history） |
| 53 | `update_store_facts` | 店舗 | 1 | — | 0 | 画面（管理者） | admin_request | store_facts | stores |  | 未 | 変更履歴（log_history） |
| 54 | `record_analysis_run` | 改善 | 12 | — | 1 | ジョブ・品質責任者 | candidate_propose | analysis_runs | ai_calls | `begin_ai_call` | 未 | 顧客を混ぜない |
| 55 | `create_candidate` | 改善 | 12 | 8 | 0 | サーバー・品質責任者 | candidate_propose | improvement_candidates、candidate_evidence | analysis_runs、edit_records、inspection_findings | `store_content` | 未 | 抽出条件（設計案v2 5章） |

集計：未実装:49,部分:1,定義済み:5。層別：0層=45、1層=7、2層=3、3層=0。

### 実装の順序（案）

1. **土台**（層0）：`store_content`（定義済み）、`record_system_action`・`collect_blob_ids`・`execute_erasure`（v5.4・v5.5で定義）。口コミ・判定・生成・検査・承認の入口（層0）
2. 層1以降：他のRPCを呼ぶもの（例：`import_review`→`record_review_revision`、`switch_to_quality_review`→`record_judgment`、`verify_*`→`open_incident`）
3. **トリガー関数の書き換え**（不具合C・D、システム処理の記録への移行）は、RPCと同時：[27](27-既存の不具合A〜Iの解消案.md)、[28](28-システム処理の洗い出しと記録漏れの検出.md)

## 3. 実装前の依存する未解決事項

| 事項 | 影響するRPC・関数 |
|---|---|
| 不具合F（法務確認）の実装 | begin_ai_call、approve_ai_model（生成・検査のすべて） |
| 不具合C・D の関数の書き換え | record_post_result、record_review_revision、import_review |
| 不具合H（app_role の固定判定） | すべての読み取りのポリシー（RPCの権限判定は has_cap） |
| 不具合I：open_incident のシステム起票の実行者 | verify_audit_chain、verify_system_action_coverage、record_post_result |
| content_kind・自由記述の列の移行（v5.5） | 各RPCは、コード＋保管庫の格納（store_content）で書く |
