# 02 RPCと既存機能の対応表

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3（変更していない）→ v6.4の設計
- 根拠資料：統合版v6.3-DDL案.sql、検証/v64RPC全体設計/01・03、検証/v64メタデータ保護方針/02（棚卸し）、DDL依存関係と未実装関数の整理.md
- 作成担当：Sonnet（対応の抽出は、読み取り専用のスクリプト。SQLは実行していない）。独立レビューは 09
- 状態：設計のみ

## 1. 既存の非トリガー関数（68）の位置づけ
最終的な、実行権限の構成：**authenticated＝認可ヘルパー（RLSのポリシーが呼ぶ9署名）＋H RPC＋gate_status／service_role＝J RPC＋gate_status／recovery_operator＝R／その他（内部ヘルパー・I・純粋計算）＝誰にも直接の実行権限なし**（定義者の権限で、RPCの内部から呼ぶ）。
| 関数 | 新設計での位置づけ | 主な呼び出し元 |
|---|---|---|
| store_content | I 内部 | 他のRPC（本文を書くもの全部） |
| begin_ai_call | J RPC（顧客ID引数を廃止し、作業の行から導出） | claim_generation_work 等と同一トランザクション |
| create_post_attempt | H RPC | — |
| prepare_erasure | 廃止して claim_erasure_journal_work（J）に統合 | — |
| record_journal_receipt | J RPC | — |
| execute_erasure | I 内部（run_approved_erasures が呼ぶ） | run_approved_erasures |
| app_role | 認可ヘルパー（authenticated 実行可・policy用） | RLSのポリシー・全H RPC |
| app_can_access | 認可ヘルパー（同上） | RLSのポリシー・全H RPC |
| has_cap | 認可ヘルパー（同上） | RLSのポリシー・全H RPC |
| app_gate_open | 内部ヘルパー（gate_status が、3列の公開を担う） | 全RPCの冒頭 |
| policy | 認可ヘルパー（authenticated 実行可・policy用）。ゲート確認を追加。SLA系の扱いは判定保留 | RLS・check系 |
| current_case_class | 認可ヘルパー（同上）。service_role 経路は廃止（J RPC が内部で呼ぶ） | RLS・承認系RPC |
| is_available | 認可ヘルパー（同上）。本人の分の扱いは判定保留 | RLS・承認系 |
| reply_participants | 認可ヘルパー（同上） | RLS・check系 |
| business_minutes | 計算ヘルパー（authenticated 実行可）。顧客別の署名は判定保留 | ビュー・通知ジョブ |
| finalize_regression_run | J RPC | — |
| required_dataset_versions | 内部ヘルパー | apply_rule_version |
| apply_rule_version | H RPC（DEFINER化） | — |
| rollback_rule | H RPC | — |
| current_revision_id | 内部ヘルパー | import系・claim系 |
| flag_enabled | 内部ヘルパー | begin_ai_call・create_post_attempt |
| declare_operational | H RPC（DEFINER化） | — |
| all_steps_done | 内部ヘルパー | on_status_event |
| legal_gate_missing | 内部ヘルパー | set_client_production_mode |
| legal_gate_ok | 内部ヘルパー | set_client_production_mode |
| set_client_production_mode | H RPC | — |
| lead_coverage_level | 内部ヘルパー | ビュー・通知ジョブ・record_client_restrictions |
| lead_coverage_ok | 内部ヘルパー | トリガー |
| generation_allowed | 内部ヘルパー | request_generation・check系トリガー |
| coverage_blocks | 内部ヘルパー | generation_allowed |
| open_incident | H RPC（DEFINER化）。システム起票は open_incident_system（I） | — |
| current_judgment | 内部ヘルパー | check系 |
| base_info_missing | 内部ヘルパー | begin_ai_call |
| labels_all_confirmed | 内部ヘルパー | dataset系 |
| latest_version_id | 内部ヘルパー | approve_reply・create_post_attempt |
| record_system_action | I 内部（直接の実行権限なし） | 全J RPC・システム処理 |
| version_is_released | 内部ヘルパー | check系 |
| approval_is_valid | 内部ヘルパー | create_post_attempt・check系 |
| vault_registry_gaps | 内部ヘルパー（verify_audit_chain が呼ぶ） | verify_audit_chain |
| erasure_status | 内部ヘルパー（run_approved_erasures・claim が呼ぶ）。利用者向けの状態は、画面が表（RLS）で読む | — |
| erasure_targets_digest | 内部ヘルパー | check_journal_receipt・claim・execute_erasure |
| migrate_notifications_v63 | I 内部（一度限り。運用開始前に実行し、権限を取り上げる） | — |
| rating_error_kind | 内部ヘルパー | import_review |
| erasure_apply | I 内部（誰も直接実行できない） | execute_erasure・recovery_reapply_entry・recovery_finish_reapply |
| collect_blob_ids | I 内部 | erasure_apply |
| recovery_guard | 内部（recovery_*） | recovery_* |
| recovery_log | R（付与の見直し） | — |
| recovery_close_gate | R | — |
| recovery_check_journal | R（記録簿を引数に取る形へ：前回の修正2） | — |
| recovery_verify_journal | R | — |
| recovery_reapply_entry | R | — |
| recovery_finish_reapply | R | — |
| recovery_open_gate | R | — |
| journal_entry_hash | 内部（純粋な計算。鍵は引数） | recovery_* |
| role_rank | 純粋計算 | RLS・check系 |
| current_actor_kind | 内部ヘルパー（設定値） | on_status_event |
| normalize_reply_text | 純粋計算 | record_post_result |
| classify_post_diff | 純粋計算 | on_attempt_event |
| required_steps | 純粋計算 | all_steps_done |
| normalize_rating_token | 純粋計算 | import_review |
| parse_rating | 純粋計算 | import_review |
| review_length_class | 純粋計算 | import系 |
| exists_sensitive_code | 純粋計算 | check系 |
| reply_codepoint_count | 純粋計算 | check_reply_length |
| jsonb_refs_only | 純粋計算 | check系 |
| body_state_conditions | 純粋計算 | check系 |
| review_body_class | 純粋計算 | import系 |
| is_reason_code | 純粋計算 | check制約 |

（68関数の網羅：下の自己検査で、未割当0・余分0を確認）

## 2. ビュー（14）
| 区分 | 内容 |
|---|---|
| 利用者（authenticated） | 画面の読み取りは、従来どおり、ビューを RLS＋制限的ポリシー（ゲート）で参照（security_invoker）。**RPCは不要** |
| サーバー（service_role） | ビューを直接読まない（SELECT 権限なし）。必要な集計は、J RPC（claim 系・通知・SLA ジョブ・検証ジョブ）が、内部で、定義者の権限で行う |
| 復旧 | v_system_action_gaps 等の件数は、必要なら、R の読み取り関数で集計値のみ |
対象：v_review_completion・v_retention_due・v_post_record・v_management_pending・v_management_open（＋summary・days）・v_lead_coverage・v_quality_review_queue・v_approval_queue・v_anonymized_lineage・v_label_confirmation_status・v_system_events_without_action・v_system_action_gaps。

## 3. トリガー関数（62）と、RPCとの関係
**トリガーは、RPCの書き込みによって、発火する**。RPCが SECURITY DEFINER（所有者の権限）で書き込むため、トリガー関数が表を読む・別の表へ書く処理は、所有者の権限で動く（service_role・authenticated の表の権限に依存しない）。**トリガー関数は、直接実行できない**（トリガーとしてのみ）。service_role からの実行権限・TRIGGER 権限は、取り上げる（前回のS13）。
| 区分 | 関数（例） | 動作 | 発火するRPC |
|---|---|---|---|
| 追記専用・変更禁止 | forbid_mutation（動的に88表ほか）、guard_blob、guard_* | 更新・削除の拒否 | 全RPC（書き込みの前提） |
| 検証（BEFORE INSERT/UPDATE） | check_*（約35：check_approval・check_post_preconditions・check_candidate・check_notification・check_journal_receipt ほか） | 状態遷移・整合・顧客の一致・権限の最終防御 | 対応する表を書くRPC |
| 連鎖の書き込み（AFTER/BEFORE） | on_status_event・on_attempt_event・on_attempt_created・on_review_revision・on_version_added・after_approval・after_judgment・after_selection_event・on_inspection_undetermined・open_case_for_sensitive・on_case_withdrawn・on_run_final・on_rule_application | 状態イベント・事案・通知・失効の書き込み | 承認・投稿・生成・検査・規則・削除の各RPC |
| 監査・履歴 | write_audit（動的）・log_history・log_history_nokey | 監査ログの連鎖・変更履歴 | 全RPC |
| 配置の下限 | check_admin_floor・check_client_lead_floor | 管理者・品質責任者の下限 | exec_* のスタッフ系・declare_operational |
| 未実装のトリガー（DDL依存関係と未実装関数の整理 3章） | 分類待ちの仮の行・事案の起票（検査後）・clients.data_mode のガード | 設計済み・本体なし | create_reply_draft・record_inspection・set_client_production_mode |
- **注意（前回の指摘）**：トリガー関数のうち、GUC（app.erasing・app.actor・app.notif_migration・app.client_mode_change）に依存するガードは、**権限で守られない**。RPC化により、GUC を設定できるのは、定義者の権限の RPC のみ（service_role・authenticated は、表への書き込み権限がないため、GUC を設定しても、書き込めない）。**GUCのみに依存するガードを、実行ロールの確認（定義者であること）に強化する設計は、v6.4の作成時に行う**。

## 4. 表（138）と、書き込むRPC
- **書き込み経路のRPCがある表**：126表（本カタログの writes に記載）
- **RPCがない表（12）**：row_history（H）、industries（C）、issue_tags（C）、draft_transitions（C）、prompt_templates（C）、capabilities（C）、role_capabilities（C）、checker_versions（C）、case_category_defs（C）、legal_review_items（C）、approval_invalidations（P2）、vault_registry（C）
  - 非個人のカタログ（C）：**マイグレーション（DDLの配布）で管理**し、RPCを設けない（変更は、コード審査・配布。判定保留：管理者の画面から変更する要件の有無）。
  - row_history・approval_invalidations：トリガーが書く（RPCの副作用）。
### 表→書き込むRPC（抜粋でなく全件）
| 表 | 区分 | 書き込むRPC |
|---|---|---|
| row_history | H | （RPCなし） |
| staff | P1 | exec_change_staff_role, exec_deactivate_staff, exec_transfer_primary_admin |
| clients | P1 | set_client_production_mode, manage_client |
| industries | C | （RPCなし） |
| stores | P1 | manage_client |
| staff_assignments | P1 | exec_assign_staff, exec_unassign_staff |
| store_facts | P1 | manage_store_fact |
| policy_settings | H | exec_set_policy_setting |
| rule_sets | P2 | create_rule_draft, apply_rule_version, rollback_rule |
| rule_set_versions | P2 | create_rule_draft, update_rule_draft |
| reviews | P1 | import_review |
| reply_drafts | P2 | create_reply_draft |
| reply_versions | P1 | record_generation, save_edit, select_reply_candidate |
| generation_runs | P2 | record_generation |
| generation_rule_versions | P2 | record_generation |
| inspections | P2 | record_inspection |
| inspection_rule_versions | P2 | record_inspection |
| inspection_findings | P1 | record_inspection |
| edit_records | P1 | save_edit |
| edit_reason_links | P2 | save_edit |
| edit_issue_links | P2 | save_edit |
| issue_tags | C | （RPCなし） |
| draft_transitions | C | （RPCなし） |
| draft_status_events | P2 | record_generation, submit_for_inspection, record_inspection, save_edit, approve_reply, reject_reply, raise_quality_review, resolve_quality_review ほか4件 |
| approvals | P2 | approve_reply, reject_reply |
| dataset_versions | P2 | exec_activate_dataset |
| dataset_cases | P1 | nominate_dataset_case |
| dataset_candidates | P2 | nominate_dataset_case |
| dataset_activations | P2 | exec_activate_dataset |
| regression_runs | P2 | request_regression |
| regression_results | P2 | record_regression_result |
| regression_run_finals | P2 | finalize_regression_run |
| analysis_runs | P2 | create_candidate |
| improvement_candidates | P2 | create_candidate, create_candidate_manual |
| candidate_evidence | P1 | create_candidate, create_candidate_manual |
| candidate_opinions | P1 | add_opinion |
| candidate_decisions | P1 | decide_candidate |
| rule_result_views | P2 | record_result_view |
| rule_applications | P2 | apply_rule_version, rollback_rule |
| rule_monitorings | P2 | apply_rule_version |
| monitoring_evaluations | P2 | evaluate_monitoring |
| audit_log | H | record_system_action |
| cross_store_authorizations | P2 | exec_cross_store_authorization |
| cross_store_authorization_stores | P2 | exec_cross_store_authorization |
| cross_store_authorization_revocations | P2 | exec_cross_store_authorization |
| admin_requests | P1 | request_posting_resume, request_admin_change |
| admin_request_events | P1 | request_admin_change, approve_admin_change, execute_admin_request |
| content_blobs | P1 | import_review, record_review_revision, confirm_review_body, record_generation, record_redaction, record_inspection, record_classification, classify_raise ほか36件 |
| review_revisions | P1 | import_review, record_review_revision |
| erasure_requests | P1 | create_erasure_request, propose_retention_erasure |
| erasure_targets | P1 | create_erasure_request, propose_retention_erasure |
| erasure_request_events | P1 | create_erasure_request, approve_erasure, reject_erasure, propose_retention_erasure, run_approved_erasures, execute_erasure, abort_erasure |
| erasure_ledger | R | run_approved_erasures, execute_erasure |
| erasure_external_tasks | R | run_approved_erasures, execute_erasure, update_external_task |
| anonymized_texts | P1 | nominate_dataset_case |
| followup_tasks | P2 | add_followup_task |
| followup_task_events | P2 | add_followup_task |
| ai_services | C | exec_register_ai_catalog |
| ai_service_reviews | H | exec_register_ai_service_review |
| client_ai_restrictions | P2 | exec_set_client_ai |
| ai_models | C | exec_register_ai_catalog |
| redaction_reports | P1 | record_redaction |
| prompt_templates | C | （RPCなし） |
| prompt_template_versions | H | create_prompt_version |
| ai_calls | P2 | begin_ai_call, record_regression_result |
| ai_call_results | P2 | finish_ai_call, record_regression_result |
| rule_version_edits | P2 | update_rule_draft |
| rule_sources | H | manage_rule_source |
| rule_version_sources | H | create_rule_draft, manage_rule_source |
| store_posting_modes | P2 | exec_set_posting_mode |
| system_flags | H | set_posting_stop, exec_set_system_flag |
| post_attempts | P2 | create_post_attempt |
| post_attempt_rule_versions | P2 | create_post_attempt |
| post_attempt_events | P2 | record_post_result, reconcile_post, sweep_unknown_posts |
| post_attempt_state | P2 | create_post_attempt, record_post_result, sweep_unknown_posts |
| google_reply_observations | P2 | record_post_result, reconcile_post |
| incidents | P1 | record_inspection, sweep_unknown_posts, evaluate_monitoring, open_incident, open_incident_system, verify_audit_chain, verify_system_action_coverage, verify_dataset_integrity |
| incident_links | P1 | record_inspection, sweep_unknown_posts, evaluate_monitoring, open_incident, open_incident_system |
| incident_events | P1 | record_inspection, sweep_unknown_posts, evaluate_monitoring, open_incident, open_incident_system, update_incident, close_incident, verify_audit_chain ほか2件 |
| corrective_actions | P1 | add_corrective_action |
| corrective_action_events | P1 | add_corrective_action |
| capabilities | C | （RPCなし） |
| role_capabilities | C | （RPCなし） |
| system_state_events | R | declare_operational, set_client_production_mode, recovery_close_gate, recovery_check_journal, recovery_verify_journal, recovery_reapply_entry, recovery_finish_reapply, recovery_open_gate ほか1件 |
| retention_policies | H | exec_set_retention_policy |
| backup_attestations | R | exec_attest_backup |
| review_dedup_keys | P2 | import_review |
| review_external_refs | P2 | link_review_external_ref |
| gbp_locations | P2 | manage_gbp_location |
| integration_sync_state | P2 | manage_gbp_location, sync_gbp_state |
| integration_ingest_log | P2 | sync_gbp_state |
| client_ai_consents | P2 | exec_set_client_ai |
| checker_versions | C | （RPCなし） |
| ai_model_status_events | H | exec_approve_ai_model |
| case_classifications | P1 | record_classification, classify_raise, classify_lower, create_reply_draft |
| fact_check_requests | P1 | request_fact_check |
| fact_check_events | P1 | request_fact_check, clear_fact_check |
| staff_availability | P1 | set_availability |
| queue_claims | P1 | claim_item, take_over_item |
| queue_claim_releases | P1 | release_claim, take_over_item |
| handover_requests | P1 | request_handover |
| handover_item_notes | P1 | add_handover_note |
| business_hours | H | manage_business_hours |
| business_holidays | C | manage_business_hours |
| notification_outbox | P2 | set_availability, run_approved_erasures, execute_erasure, open_incident, open_incident_system, generate_sla_notifications, mark_notification_sent, migrate_notifications_v63 |
| case_category_defs | C | （RPCなし） |
| management_contacts | P1 | record_management_contact |
| management_contact_events | P1 | record_management_contact, record_management_decision, ack_management_record |
| post_diff_reviews | P2 | judge_post_diff |
| legal_review_items | C | （RPCなし） |
| legal_reviews | P1 | exec_record_legal_review |
| anonymization_reviews | P1 | nominate_dataset_case |
| client_restriction_events | P2 | exec_set_client_ai, record_client_restrictions |
| dataset_case_withdrawals | P1 | create_erasure_request |
| dataset_integrity_events | P1 | verify_dataset_integrity |
| staff_availability_ends | P1 | end_availability |
| generation_judgments | P1 | record_classification |
| rating_inputs | P1 | import_review, record_review_revision |
| keyword_usage_records | P1 | record_keyword_usage |
| personalization_evaluations | P1 | record_keyword_usage |
| dataset_case_labels | P1 | nominate_dataset_case |
| dataset_label_confirmations | P2 | nominate_dataset_case |
| keyword_bias_reports | P2 | record_keyword_bias_report |
| review_direction_judgments | P1 | record_classification |
| reply_candidate_sets | P2 | record_generation |
| reply_candidate_rule_versions | P2 | record_generation |
| reply_candidates | P1 | record_generation |
| approval_invalidations | P2 | （RPCなし） |
| system_action_log | P2 | run_approved_erasures, record_system_action |
| reply_candidate_selection_events | P2 | select_reply_candidate |
| review_body_confirmations | P1 | import_review, confirm_review_body |
| vault_registry | C | （RPCなし） |
| notification_unresolved | P2 | generate_sla_notifications, migrate_notifications_v63 |
| erasure_journal_receipts | R | record_journal_receipt |
| app_gate | S1 | recovery_close_gate, recovery_check_journal, recovery_verify_journal, recovery_reapply_entry, recovery_finish_reapply, recovery_open_gate, recovery_log |
| recovery_audit_log | R | recovery_close_gate, recovery_check_journal, recovery_verify_journal, recovery_reapply_entry, recovery_finish_reapply, recovery_open_gate, recovery_log |
| quality_review_cases | P1 | record_classification, raise_quality_review |
| quality_review_events | P1 | handle_quality_review, resolve_quality_review |

## 5. 既存機能と、RPCの対応
| 機能 | 利用者の操作（H） | サーバー・ジョブ（J） | 内部（I） | 復旧（R） |
|---|---|---|---|---|
| 口コミの登録 | import_review・record_review_revision・confirm_review_body | — | store_content | — |
| 返信の生成・検査（AI） | create_reply_draft・request_generation・submit_for_inspection・save_edit・select_reply_candidate・classify_raise/lower | claim_generation_work・begin_ai_call・record_redaction・record_generation・finish_ai_call・claim_inspection_work・record_inspection・claim_classification_work・record_classification | store_content・open_incident_system・record_system_action | — |
| 承認・状態 | approve_reply・reject_reply・claim_item・release_claim・take_over_item | — | — | — |
| 投稿 | create_post_attempt・record_post_result・judge_post_diff・reconcile_post・set_posting_stop・request_posting_resume | sweep_unknown_posts | — | — |
| 削除 | create_erasure_request・approve_erasure・reject_erasure・abort_erasure・update_external_task | propose_retention_erasure・claim_erasure_journal_work・record_journal_receipt・run_approved_erasures | execute_erasure・erasure_apply・collect_blob_ids | recovery_*（再適用） |
| 復旧 | — | — | erasure_apply | recovery_close/check/verify/reapply/finish/open・recovery_log・読み取り5関数 |
| 改善・ルール | create_candidate_manual・add_opinion・decide_candidate・create_rule_draft・update_rule_draft・request_regression・apply_rule_version・rollback_rule・record_result_view・nominate_dataset_case | create_candidate・claim_regression_work・record_regression_result・finalize_regression_run・evaluate_monitoring・record_keyword_bias_report・verify_dataset_integrity | — | — |
| 管理者の変更 | request_admin_change・approve_admin_change・declare_operational・set_client_production_mode | execute_admin_request | exec_*（17） | — |
| 事案・フォロー | open_incident・update_incident・add_corrective_action・close_incident・add_followup_task | （他のRPCから） | open_incident_system | — |
| 通知・監視 | — | generate_sla_notifications・claim_notifications・mark_notification_sent・record_client_restrictions・verify_audit_chain・verify_system_action_coverage | migrate_notifications_v63 | — |
