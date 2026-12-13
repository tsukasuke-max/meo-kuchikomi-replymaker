# 23 未定義・未記述のRPCと関数の仕様一覧

- 作成日：2026-12-11（AIによる整理。**実装・SQL実行なし**。評価項目は32のまま）
- 対象：①今回の追補（v5.3・v5.4）で新設・定義した関数 ②既存のDDL案で未定義・部分の関数（[DDL依存関係と未実装関数の整理](../DDL依存関係と未実装関数の整理.md)の3章） ③書き込みの入口のRPC（同4章）
- 記載：用途／呼び出し元／必要な権限／入力→出力／状態変更／監査記録／依存関係。**能力名は、既存の能力モデル（capabilities）に合わせた。新しい能力は追加していない**
- 状態：「本書で定義（v5.4）」＝v5.4のDDL案に本体あり（未実行・構文未検証）。「未」＝本体なし
- 監査記録の「trg_audit」＝既存の監査ログ（連鎖ハッシュ）。「system_action_log」＝v5.4で新設するシステム処理の記録（22章の3）

| # | 名前 | 区分 | 状態 | 用途 | 呼び出し元 | 必要な権限 | 入力→出力 | 状態変更 | 監査記録 | 依存関係 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | `record_candidate_set` | 候補 | 未（骨格→本書で仕様化） | 生成した3案を、1つのトランザクションで保存 | サーバー（生成の記録。service_role） | generate_reply（操作者）＋ai_callの顧客一致 | 入力：draft, judgment, ai_call, 本文3件, 規則の版 → 出力：set_id | reply_candidate_sets・reply_candidates・rule_versions に追記。本文は store_content で保管庫へ | A（sets・candidatesは追記専用。監査は選択事象に集約） | record_judgment済み、begin_ai_call、store_content、check_candidate（v5.3）、body_state_conditions |
| 2 | `select_reply_candidate` | 候補 | 未 | 候補を1つ選び、最初の版を作る | 画面（操作者・品質責任者・管理者） | edit_reply＋対象店舗へのアクセス | 入力：candidate_id → 出力：version_id | reply_versions（generated・source_candidate_id）→ generation_runs・generation_rule_versions・char_count を写す → selection_events（selected）。同一トランザクション | trg_audit（selection_events） | check_selection_event、check_reply_length、block_generation、on_version_added |
| 3 | `release_reply_candidate` | 候補 | 未（v5.4で新設） | 選択を解除（やり直し） | 画面（操作者・品質責任者・管理者。承認済みは reject_reply 必須） | edit_reply（承認済みの解除は reject_reply） | 入力：version_id, reason_code, 補足（任意）→ 出力：event_id | selection_events（released）追記。承認の失効・状態の復帰（after_selection_event） | trg_audit＋system_action_log（状態復帰時） | check_selection_event、after_selection_event、record_system_action |
| 4 | `confirm_review_body_none` | 口コミ | 未（v5.4で新設） | 「本文なし」を確認して、口コミの版を記録（本文なしの確認） | 画面（操作者）／API取り込み（システム） | edit_reply（画面）／取り込みジョブ（API根拠） | 入力：review, basis（screen_checked／api_response_empty）→ 出力：revision_id | review_revisions（body_state=none）＋review_body_confirmations を同一トランザクションで追記 | trg_audit（confirmations） | check_body_confirmation、check_none_has_confirmation、on_review_revision |
| 5 | `record_review_revision` | 口コミ | 未 | 口コミの版（本文あり／本文未取得）を追記 | 画面・取り込み | edit_reply／取り込みジョブ | 入力：review, star, 本文の状態, 本文, 未取得の理由 → 出力：revision_id | review_revisions 追記（本文は保管庫）。変更があれば on_review_revision が承認を停止 | trg_audit | rating_inputs、store_content、on_review_revision（要修正：未了D） |
| 6 | `collect_blob_ids` | 削除 | 本書で定義（v5.4） | 削除要請の対象の保管庫IDを、種別ごとに集める | execute_erasure | （内部関数。呼び出しは管理者の削除実行のみ） | 入力：request, content_kind → 出力：uuid[] | なし（読み取り） | なし（呼び出し元が記録） | erasure_targets、全版・候補・修正・指摘・投稿の表。※content_kindに未登録の種別は対象外（22章） |
| 7 | `record_system_action` | 監査 | 本書で定義（v5.4） | システム処理の実行主体・理由・対象・前後の状態を記録 | 各トリガー・定期ジョブ | 内部関数（直接の呼び出しは不可。表の書き込み権限なし） | 入力：顧客, ジョブ名, 理由コード, 対象, 前後の状態, 原因 → 出力：action_id | system_action_log 追記 | trg_audit（連鎖ハッシュに統合） | audit_log、write_audit |
| 8 | `create_candidate` | 改善 | 未 | 改善候補（ルール案の候補）の作成 | サーバー／品質責任者 | candidate_propose | 入力：顧客・範囲・種別・提案・根拠 → 出力：candidate_id | improvement_candidates・candidate_evidence 追記 | trg_audit | 抽出条件（設計案v2 5章）、content vault |
| 9 | `evaluate_monitoring` | 改善 | 未 | 適用後の監視の評価（4指標） | 定期ジョブ | （ジョブ） | 入力：monitoring_id → 出力：評価行 | monitoring_evaluations 追記、閾値超過で事案 | trg_audit＋system_action_log | rule_monitorings、v_*集計 |
| 10 | `verify_audit_chain` | 監査 | 未 | 監査ログの連鎖と行ダイジェストの再計算・照合 | 日次ジョブ | （ジョブ） | 入力：なし → 出力：不一致の一覧 | 不一致時に事案を起票 | 事案の記録 | audit_log、各追記専用表 |
| 11 | `execute_admin_request` | 管理者 | 未 | 承認済みの管理者の変更を、kindごとに実行 | 承認後のジョブ／実行者 | admin_request（二者承認済み） | 入力：request_id → 出力：executed | kindごとの追記（設定値・権限・AI・データセット等）。executedイベント | trg_audit | admin_requests、kindごとの実行関数 |
| 12 | `execute_retention_erasure／propose_retention_erasure` | 削除 | 未 | 期限到来の口コミの削除要請の起票・実行 | 定期ジョブ | 管理者1名の承認（origin=retention） | 入力：v_retention_due → 出力：erasure_request | erasure_requests・events・ledger、保管庫の消去 | trg_audit＋system_action_log | v_retention_due、execute_erasure、collect_blob_ids |
| 13 | `reapply_erasures` | 削除 | 未 | 復元後に erasure_ledger に基づき再削除 | 復元手順（管理者） | admin | 入力：なし → 出力：件数 | 保管庫の再消去 | erasure_ledger | erasure_ledger、collect_blob_ids |
| 14 | `execute_erasure（匿名化の分岐ほか）` | 削除 | 部分 | 削除・匿名化の実行（匿名化の分岐、評価データの除外、外部タスク） | 管理者 | erasure_execute（要請者・承認者と別） | 入力：request → 出力：なし | content_blobs の消去・置換、dataset_case_withdrawals、erasure_ledger、external_tasks | trg_audit | collect_blob_ids、anonymized_texts |
| 15 | `record_post_result` | 投稿 | 未 | 手動投稿の結果（実際の文章・時刻）の記録 | 画面（投稿者） | record_post | 入力：attempt, event, 実際の文章, 実行日時, 出どころ, 結果 → 出力：event_id | post_attempt_events 追記（文章は保管庫）→ on_attempt_event（状態・相違の判定） | trg_audit | create_post_attempt、classify_post_diff、store_content |
| 16 | `on_attempt_event（修正）` | 投稿 | 部分 | 投稿イベントでの返信状態の更新・相違の3分類 | トリガー | （システム） | 入力：event → 出力：なし | 状態イベント経由で posted。相違→事案 | system_action_log（移行） | 状態遷移表、open_incident |
| 17 | `sweep_unknown_posts` | 投稿 | 未 | 進行中・不明の投稿の滞留を unknown／事案に | 定期ジョブ | （ジョブ） | 入力：なし → 出力：件数 | post_attempt_events 追記、事案 | system_action_log | policy、open_incident |
| 18 | `reconcile_post` | 投稿 | 未 | 投稿の照合（手動：担当者の確認／将来のAPI） | 画面／ジョブ | record_post | 入力：attempt → 出力：イベント | confirmed_posted／confirmed_not_posted 追記 | trg_audit | post_attempt_events |
| 19 | `resolve_quality_review` | 確認 | 未 | 品質責任者確認の解決（判断） | 画面（品質責任者） | quality_review_resolve | 入力：case, resolution, 方針 → 出力：イベント | quality_review_events 追記。管理者への連絡が未了なら拒否 | trg_audit | management_contacts、generation_judgments |
| 20 | `（分類待ちの仮の行）after insert on reply_drafts` | 確認 | 未 | 返信作成時に、分類待ちの仮の行を追加 | トリガー | （システム） | 入力：draft → 出力：なし | case_classifications 追記（pending） | trg_audit | case_classifications |
| 21 | `（clients.data_mode のガード）` | 本番化 | 未 | set_client_production_mode 以外からの更新を拒否 | トリガー | （システム） | — | 拒否のみ | — | app.client_mode_change |
| 22 | `apply_rule_version（修正）` | 改善 | 部分 | ルール版の適用（編集者の排除、根拠、データセット完全性） | 画面（rule_apply） | rule_apply | 入力：version → 出力：適用 | rule_sets の有効版の更新（トリガー経由）、監視開始 | trg_audit | rule_set_versions、dataset完全性、incident_links（未了A・E） |
| 23 | `begin_ai_call／check_model_status（修正）` | AI | 部分 | AI呼び出しの関門（法務確認・本番区分の確認） | 全ての生成・検査・分析 | サービス権限（service_role）経由 | 入力：目的・モデル・入力のダイジェスト → 出力：call_id | ai_calls 追記 | trg_audit | ai_service_reviews、legal確認（未了F） |
| 24 | `finalize_regression_run（修正）` | 回帰 | 部分 | 回帰テストの集計（除外ケース、k回の検証） | ジョブ／regression_request | regression_request | 入力：run → 出力：結果 | regression_run_finals 追記 | trg_audit | dataset_case_withdrawals（未了B） |
| 25 | `on_review_revision（修正）` | 口コミ | 部分 | 口コミの変更時に承認を停止、状態を更新 | トリガー | （システム） | 入力：revision → 出力：なし | 状態イベント（stale_review 等）。app.actor=system を設定 | system_action_log（移行） | 状態遷移表（未了D） |
| 26 | `（検査記録後の事案の起票）after insert on inspection_findings` | 検査 | 未 | 重大な指摘から事案を起票 | トリガー | （システム） | — | open_incident | system_action_log | open_incident |
| 27 | `generate_sla_notifications` | 通知 | 未 | 遅延・警告の通知の生成 | 定期ジョブ | （ジョブ） | 入力：なし → 出力：通知 | 通知の追記 | system_action_log | v_approval_queue、v_quality_review_queue |
| 28 | `record_client_restrictions` | 配置 | 未 | 配置状況の制限の履歴を記録 | 定期ジョブ | （ジョブ） | 入力：なし → 出力：履歴 | client_restriction_events 追記 | trg_audit | lead_coverage_level |
| 29 | `check_incident_close／check_analysis_run（修正）` | 事案・分析 | 部分 | 事案終了の条件／分析のai_call必須化 | トリガー | （システム） | — | 拒否のみ | — | incident_events、analysis_runs |
| 30 | `update_rule_draft` | 改善 | 未 | ルール草案の更新 | 画面 | rule_draft | 入力：version, 内容 → 出力：編集履歴 | rule_set_versions(draft)、rule_version_edits 追記 | trg_audit | rule_set_versions |
| 31 | `request_fact_check` | 確認 | 未 | 事実確認の依頼 | 画面 | request_fact_check | 入力：draft, 主張 → 出力：request_id | fact_check_requests 追記、状態を awaiting_fact_check へ | trg_audit | fact_check_requests、状態遷移 |
| 32 | `import_review／classify` | 口コミ | 未 | 口コミの取り込み・案件区分 | 画面・取り込み | edit_reply／classify_raise | 口コミ情報 → review_id／区分 | reviews・review_revisions・case_classifications 追記 | trg_audit | record_review_revision |
| 33 | `record_generation／record_judgment` | 生成 | 未 | 生成と判定の記録（候補は record_candidate_set） | サーバー | generate_reply | 判定・理由コード → judgment_id | generation_judgments 追記 | trg_audit（v5.2） | begin_ai_call |
| 34 | `switch_to_quality_review／release_quality_review` | 確認 | 未 | 品質責任者確認への切替・復帰 | 画面 | raise_quality_review／quality_review_resolve | draft, 理由 → 判定行 | generation_judgments 追記、状態イベント | trg_audit | generation_judgments |
| 35 | `record_inspection／finish_ai_call` | 検査 | 未 | 検査結果・AI呼び出しの結果の記録 | サーバー | サービス権限 | 検査結果 → inspection_id | inspections・findings・ai_call_results 追記 | trg_audit | begin_ai_call |
| 36 | `submit_for_inspection／save_edit` | 返信 | 未 | 検査への提出／返信の手動修正 | 画面 | submit_reply／edit_reply | draft／新本文 → version_id | reply_versions（manual）・edit_records 追記（承認の失効：on_version_added） | trg_audit＋system_action_log | check_not_on_released、check_reply_length |
| 37 | `approve_reply／reject_reply` | 承認 | 未 | 品質承認／差し戻し | 画面（品質責任者） | approve_reply_quality／reject_reply | version, 理由コード → approval_id | approvals 追記 → after_approval で状態 | trg_audit | check_approval、check_approval_version_active、reply_participants |
| 38 | `claim_item／release_claim／take_over_item` | 承認 | 未 | 承認待ちの案件の取得・解放・引き継ぎ | 画面 | approve_reply_quality 等 | item → claim | claims 追記 | trg_audit | v_approval_queue |
| 39 | `raise_quality_review／handle_quality_review` | 確認 | 未 | 品質責任者確認の起票・対応 | 画面 | raise_quality_review／quality_review_handle | draft → case | quality_review_cases／events 追記 | trg_audit | — |
| 40 | `clear_fact_check` | 確認 | 未 | 事実確認の完了判断 | 画面（品質責任者） | clear_fact_check | request, 事実 → event | fact_check_events 追記 | trg_audit | — |
| 41 | `record_management_contact／record_management_decision／ack_management_record` | 管理者連絡 | 未 | 管理者への連絡・判断の記録 | 画面 | contact_admin／record_management_decision／ack_management_record | 内容（保管庫）→ 記録 | management_contacts／events 追記 | trg_audit | — |
| 42 | `request_handover／add_handover_note／set_availability／end_availability` | 引き継ぎ | 未 | 引き継ぎ・不在の登録 | 画面 | handover_manage 等 | — | handover・availability 追記 | trg_audit | — |
| 43 | `judge_post_diff` | 投稿 | 未 | 投稿文の相違（内容）の判断 | 画面（品質責任者） | （投稿者以外） | event, outcome → 判断 | post_diff_reviews 追記 | trg_audit | post_attempt_events |
| 44 | `set_posting_stop／request_posting_resume` | 投稿 | 未 | 緊急停止・再開の申請 | 画面 | posting_stop／admin_request | — | system_flags 追記、二者承認 | trg_audit | — |
| 45 | `add_opinion／decide_candidate／create_rule_draft／request_regression／record_result_view` | 改善 | 未 | 改善候補の意見・判断、草案、回帰の依頼、結果の閲覧記録 | 画面 | candidate_propose／candidate_decide／rule_draft／regression_request | — | 各追記 | trg_audit | — |
| 46 | `rollback_rule` | 改善 | 定義済み（部分） | ルール版のロールバック | 画面 | rule_apply | — | 有効版の更新（トリガー経由） | trg_audit | — |
| 47 | `request_admin_change／approve_admin_change` | 管理者 | 未 | 管理者の変更の申請・承認 | 画面 | admin_request | — | admin_requests／events 追記 | trg_audit | — |
| 48 | `change_staff_role／deactivate_staff／transfer_primary_admin／assign_staff／unassign_staff` | スタッフ | 未 | スタッフ・権限の変更の実行（実行関数） | execute_admin_request | （二者承認済み） | — | staff・assignments 追記・更新（変更履歴） | log_history | — |
| 49 | `register_ai_service_review／approve_ai_model／record_legal_review／attest_backup／set_retention_policy` | AI・法務 | 未 | AI・法務・バックアップ・保持期間の記録 | 画面 | ai_service_manage／legal_review_record／admin_request | — | 各追記 | trg_audit | — |
| 50 | `create_erasure_request／approve_erasure` | 削除 | 未 | 削除要請の受付・承認 | 画面 | erasure_intake／erasure_approve | — | erasure_requests・events 追記 | trg_audit | — |
| 51 | `update_incident／add_corrective_action／close_incident` | 事案 | 未 | 事案の更新・是正・終了 | 画面 | incident_manage／incident_close | — | incident_events 追記 | trg_audit | check_incident_close |

## 集計

| 状態 | 行数（まとめて記載した名前を含む） |
|---|---|
| 未 | 41 |
| 本書で定義 | 2 |
| 部分 | 7 |
| 定義済み | 1 |

注：1行に複数の名前をまとめた行がある。

## 実装前に必要な共通の判断

1. サービス権限（service_role）が呼ぶ関数（生成・検査・分析・ジョブ）は、RLSを迂回するため、**顧客・店舗の一致を関数内で確認**する（複合外部キーで守れない箇所）
2. システム実行（トリガー・ジョブ）は、**record_system_action に移行**する（既存の after_approval・on_review_revision・on_attempt_event 等。v_system_events_without_action で漏れを検出）
3. 人の操作から呼ぶ関数は、能力（has_cap）で統一する（既存の app_role() 判定の置き換え：未了H）
