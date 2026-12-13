# 03 RPCの入出力・権限仕様

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3 → v6.4の設計（未作成）
- 根拠資料：01、統合版v6.3-DDL案.sql（capabilities・role_capabilities：3556〜3627行ほか）、検証/v64メタデータ保護方針/01〜05
- 作成担当：Sonnet（独立レビューは 09）
- 状態：設計のみ。**能力コードのうち「（要定義）」は、DDLに存在しない**（新設が必要。判定保留）

## 0. 共通仕様（クラスごとの標準。個別の差分は、各RPCの行に記載）
| 項目 | H 利用者のJWT | J ジョブ・サーバー | I 内部 | R 復旧 | S 状態の公開 |
|---|---|---|---|---|---|
| 呼び出し可能な役割 | authenticated（JWT。能力は、has_cap） | service_role のみ | **なし**（定義者の権限で、他のRPCから呼ぶ） | recovery_operator のみ（session_user） | authenticated・service_role |
| ゲート閉鎖時 | G1：拒否（例外 gate closed） | G1：拒否 | 呼び出し元に従う | G0：ゲートに非依存（閉鎖中も動く） | G0：閉鎖中も返す |
| 監査記録 | A1：監査ログ（連鎖・write_audit）＋状態イベント | A2：record_system_action（ジョブ名・理由コード）＋監査ログ | 呼び出し元に従う | A3：recovery_audit_log（読み取りも記録）＋監査ログ | なし（読み取りのみ） |
| 失敗時 | F1：全体をロールバック。エラーコード（内容・本文を含まない） | F2：ロールバック。作業は、キューに残り、冪等キーで再試行。上限で事案化 | 呼び出し元に従う | F3：ロールバック。復旧監査に失敗を記録（可能な範囲） | — |

- **入力値の検証（V1：全RPC共通）**：型・長さ・列挙値・NULL・UUIDの形式。許容されない値は、例外（値をエラーに含めない）。状態遷移・整合は、既存のトリガー（check_*）が、最終の防御。**自由記述は、保管庫（content_blobs）へ。理由コードは、is_reason_code で検査**（日本語・長文は不可）。
- **共通の実装条件**：SECURITY DEFINER・`set search_path = public, pg_temp`・冒頭でゲート確認・引数に顧客ID・操作者IDを取らない（取る場合は、検証して、導出値と一致を確認）・戻り値は、本文・個人情報を含まない（claim 系を除く）・エラーメッセージに、入力値・他の顧客の情報を含めない。
- **顧客IDの確認方法の凡例**：
  - obj：対象のID（draft_id・review_id 等）から顧客・店舗を**DBで導出**し、app_can_access(顧客, 店舗) で確認。**顧客IDは引数に取らない**
  - self：本人（auth.uid）の分のみ。代理は handover_manage ＋ 担当の確認
  - adm：管理者の能力（has_cap）で確認。対象の顧客は、対象のIDから導出
  - drv：**ジョブが、DBの行（作業キュー・承認記録・期限）から導出**。呼び出し側は、顧客・操作者を指定できない
  - none：顧客に非依存（全体の設定・状態）
- **戻り値の既定**：作成した行のID・状態（本文・個人情報を返さない）。claim 系は、入力の束（本文を含む）を、**作業に紐づく1件のみ**返す。

## 1. 各RPCの仕様
（列：RPC／主体／能力／顧客の確認／読み取り／書き込み／ゲート閉鎖／入力検証（共通V1＋個別）／戻り値／監査／失敗時。標準と同じ項目は「標準」と記載）

### A 口コミ
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| import_review | H | generate_reply（取込の能力は、要定義） | obj | stores, review_dedup_keys | reviews, review_revisions, review_dedup_keys, content_blobs, rating_inputs, review_body_confirmations | 標準 | V1＋店舗ID→顧客を導出。星の解析（parse_rating）、本文の長さ、重複の指紋 | 口コミID・版ID（本文を返さない） | 標準 | 標準 |
| record_review_revision | H | edit_reply（要定義） | obj | reviews, review_revisions | review_revisions, content_blobs, rating_inputs | 標準 | V1 | 標準 | 標準 | 標準 |
| confirm_review_body | H | quality_review_handle（要定義） | obj | review_revisions | review_body_confirmations, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| link_review_external_ref | H | edit_reply（要定義） | obj | reviews | review_external_refs | 標準 | V1 | 標準 | 標準 | 標準 |

### B 生成・検査（AI）
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| request_generation | H | generate_reply | obj | reply_drafts, review_revisions, generation_judgments | ai_work_queue（新設案） | 標準 | V1 | 作業ID | 標準 | 標準 |
| claim_generation_work | J | （ジョブ） | drv | ai_work_queue, review_revisions, content_blobs, store_facts, rule_set_versions, stores, case_classifications | ai_work_queue | 拒否 | V1 | 入力の束（本文を含む。作業に紐づく1件のみ） | 標準 | 標準 |
| begin_ai_call | J | （ジョブ） | drv | clients, ai_service_reviews, client_ai_restrictions, ai_models, redaction_reports, client_ai_consents, system_flags | ai_calls | 標準 | V1 | 標準 | 標準 | 標準 |
| record_generation | J | （ジョブ） | drv | ai_work_queue, ai_calls | reply_versions, generation_runs, generation_rule_versions, reply_candidate_sets, reply_candidates, reply_candidate_rule_versions, content_blobs, draft_status_events, ai_work_queue | 標準 | V1 | 版ID | 標準 | 標準 |
| finish_ai_call | J | （ジョブ） | drv | ai_calls | ai_call_results | 標準 | V1 | 標準 | 標準 | 標準 |
| record_redaction | J | （ジョブ） | drv | review_revisions, ai_work_queue | redaction_reports, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| submit_for_inspection | H | submit_reply | obj | reply_drafts, reply_versions | ai_work_queue, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_inspection_work | J | （ジョブ） | drv | ai_work_queue, reply_versions, content_blobs, rule_set_versions | ai_work_queue | 拒否 | V1 | 標準 | 標準 | 標準 |
| record_inspection | J | （ジョブ） | drv | ai_work_queue, ai_calls | inspections, inspection_findings, inspection_rule_versions, content_blobs, draft_status_events, incidents, incident_links, incident_events, ai_work_queue | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_classification_work | J | （ジョブ） | drv | ai_work_queue, review_revisions, content_blobs | ai_work_queue | 標準 | V1 | 標準 | 標準 | 標準 |
| record_classification | J | （ジョブ） | drv | ai_work_queue | case_classifications, review_direction_judgments, generation_judgments, content_blobs, quality_review_cases | 標準 | V1 | 標準 | 標準 | 標準 |
| classify_raise | H | classify_raise | obj | case_classifications, reply_drafts | case_classifications, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| classify_lower | H | classify_lower | obj | case_classifications, reply_drafts | case_classifications, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| save_edit | H | edit_reply | obj | reply_drafts, reply_versions | reply_versions, edit_records, edit_reason_links, edit_issue_links, content_blobs, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| select_reply_candidate | H | select_reply_candidate | obj | reply_candidates, reply_candidate_sets | reply_candidate_selection_events, reply_versions, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| record_keyword_usage | J | （ジョブ） | drv | reply_versions, stores | keyword_usage_records, personalization_evaluations | 標準 | V1 | 標準 | 標準 | 標準 |
| create_reply_draft | H | generate_reply | obj | reviews, review_revisions | reply_drafts, draft_status_events, case_classifications | 標準 | V1 | 標準 | 標準 | 標準 |

### C 承認・状態
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| approve_reply | H | approve_reply_quality（統括承認の能力 approve_reply_executive は v5 で削除。現行の能力は要確認） | obj | reply_drafts, reply_versions, approvals, inspections | approvals, content_blobs, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| reject_reply | H | reject_reply | obj | reply_drafts | approvals, content_blobs, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_item | H | approve_reply_quality 等 | obj | queue_claims, reply_drafts | queue_claims | 標準 | V1 | 標準 | 標準 | 標準 |
| release_claim | H | 本人／handover_manage | obj | queue_claims | queue_claim_releases | 標準 | V1 | 標準 | 標準 | 標準 |
| take_over_item | H | handover_manage | obj | queue_claims, handover_requests | queue_claims, queue_claim_releases | 標準 | V1 | 標準 | 標準 | 標準 |

### D 確認・エスカレーション
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| raise_quality_review | H | raise_quality_review | obj | reply_drafts | quality_review_cases, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| handle_quality_review | H | quality_review_handle | obj | quality_review_cases | quality_review_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| resolve_quality_review | H | quality_review_resolve | obj | quality_review_cases, management_contacts | quality_review_events, draft_status_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| request_fact_check | H | request_fact_check | obj | reply_drafts, review_revisions | fact_check_requests, fact_check_events, content_blobs, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| clear_fact_check | H | clear_fact_check | obj | fact_check_requests | fact_check_events, content_blobs, draft_status_events | 標準 | V1 | 標準 | 標準 | 標準 |

### E 管理者への連絡
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| record_management_contact | H | contact_admin | obj | quality_review_cases | management_contacts, management_contact_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| record_management_decision | H | record_management_decision | obj | management_contacts | management_contact_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| ack_management_record | H | ack_management_record | obj | management_contacts | management_contact_events | 標準 | V1 | 標準 | 標準 | 標準 |

### F 引き継ぎ・不在
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| request_handover | H | handover_manage | obj | staff_assignments | handover_requests, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| add_handover_note | H | handover_manage | obj | handover_requests | handover_item_notes, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| set_availability | H | set_availability_self／handover_manage | self | staff | staff_availability, notification_outbox | 標準 | V1 | 標準 | 標準 | 標準 |
| end_availability | H | set_availability_self／handover_manage | self | staff_availability | staff_availability_ends | 標準 | V1 | 標準 | 標準 | 標準 |

### G 投稿
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| create_post_attempt | H | record_post | obj | reply_drafts, reply_versions, approvals, review_revisions, store_posting_modes, generation_runs, inspections, content_blobs, system_flags | post_attempts, post_attempt_rule_versions, post_attempt_state | 標準 | V1 | 標準 | 標準 | 標準 |
| record_post_result | H | record_post | obj | post_attempts | post_attempt_events, post_attempt_state, content_blobs, draft_status_events, google_reply_observations | 標準 | V1 | 標準 | 標準 | 標準 |
| judge_post_diff | H | approve_reply_quality 等（要定義） | obj | post_attempt_events | post_diff_reviews, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| reconcile_post | H | record_post | obj | post_attempts | post_attempt_events, google_reply_observations | 標準 | V1 | 標準 | 標準 | 標準 |
| set_posting_stop | H | posting_stop | adm | system_flags | system_flags | 標準 | V1 | 標準 | 標準 | 標準 |
| request_posting_resume | H | posting_stop | adm | system_flags | admin_requests | 標準 | V1 | 標準 | 標準 | 標準 |
| sweep_unknown_posts | J | （ジョブ） | drv | post_attempt_state, post_attempt_events | post_attempt_events, post_attempt_state, incidents, incident_events, incident_links | 標準 | V1 | 標準 | 標準 | 標準 |

### H 改善・ルール
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| create_candidate | J | （ジョブ） | drv | reply_versions, edit_records, inspections, analysis_runs | improvement_candidates, candidate_evidence, analysis_runs, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| create_candidate_manual | H | candidate_propose | obj | reply_versions, edit_records | improvement_candidates, candidate_evidence, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| add_opinion | H | candidate_propose | obj | improvement_candidates | candidate_opinions, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| decide_candidate | H | candidate_decide | obj | improvement_candidates | candidate_decisions, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| create_rule_draft | H | rule_draft | obj | rule_sets | rule_sets, rule_set_versions, rule_version_sources | 標準 | V1 | 標準 | 標準 | 標準 |
| update_rule_draft | H | rule_draft | obj | rule_set_versions | rule_set_versions, rule_version_edits | 標準 | V1 | 標準 | 標準 | 標準 |
| request_regression | H | regression_request | obj | rule_set_versions, dataset_versions | ai_work_queue, regression_runs | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_regression_work | J | （ジョブ） | drv | ai_work_queue, dataset_cases, rule_set_versions, dataset_versions, content_blobs | ai_work_queue | 標準 | V1 | 標準 | 標準 | 標準 |
| record_regression_result | J | （ジョブ） | drv | ai_work_queue | regression_results, ai_calls, ai_call_results | 標準 | V1 | 標準 | 標準 | 標準 |
| finalize_regression_run | J | （ジョブ） | drv | regression_runs, regression_results, dataset_versions, dataset_cases | regression_run_finals | 標準 | V1 | 標準 | 標準 | 標準 |
| apply_rule_version | H | rule_apply | adm | rule_sets, rule_set_versions, regression_runs, dataset_versions, dataset_activations, candidate_decisions, incidents | rule_sets, rule_applications, rule_monitorings, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| rollback_rule | H | rule_apply | adm | rule_sets, rule_applications | rule_sets, rule_applications | 標準 | V1 | 標準 | 標準 | 標準 |
| record_result_view | H | rule_apply 等 | obj | regression_run_finals | rule_result_views | 標準 | V1 | 標準 | 標準 | 標準 |
| evaluate_monitoring | J | （ジョブ） | drv | rule_monitorings, reply_versions, inspections, approvals | monitoring_evaluations, incidents, incident_events, incident_links, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| nominate_dataset_case | H | dataset_nominate | obj | reply_drafts, anonymization_reviews | dataset_candidates, dataset_cases, anonymization_reviews, anonymized_texts, content_blobs, dataset_case_labels, dataset_label_confirmations | 標準 | V1 | 標準 | 標準 | 標準 |
| record_keyword_bias_report | J | （ジョブ） | drv | keyword_usage_records | keyword_bias_reports | 標準 | V1 | 標準 | 標準 | 標準 |
| verify_dataset_integrity | J | （ジョブ） | none | dataset_cases, dataset_case_labels, dataset_versions | dataset_integrity_events, incidents, incident_events | 標準 | V1 | 標準 | 標準 | 標準 |
| manage_rule_source | H | rule_draft（要定義） | none | rule_sources | rule_sources, rule_version_sources | 標準 | V1 | 標準 | 標準 | 標準 |

### I 管理者の変更
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| request_admin_change | H | admin_request | adm | policy_settings 他 | admin_requests, admin_request_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| approve_admin_change | H | admin_request | adm | admin_requests | admin_request_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| execute_admin_request | J | （ジョブ） | drv | admin_requests, admin_request_events | admin_request_events 他（kind による） | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_change_staff_role | I | （内部） | adm | staff | staff | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_deactivate_staff | I | （内部） | adm | staff, staff_assignments | staff | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_transfer_primary_admin | I | （内部） | adm | staff | staff | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_assign_staff | I | （内部） | adm | staff, clients | staff_assignments | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_unassign_staff | I | （内部） | adm | staff_assignments | staff_assignments | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_register_ai_service_review | I | （内部） | none | ai_services | ai_service_reviews | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_approve_ai_model | I | （内部） | none | ai_models, regression_runs | ai_model_status_events | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_record_legal_review | I | （内部） | adm | legal_review_items | legal_reviews | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_attest_backup | I | （内部） | none | — | backup_attestations | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_set_retention_policy | I | （内部） | adm | — | retention_policies | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_set_policy_setting | I | （内部） | none | policy_settings | policy_settings | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_set_system_flag | I | （内部） | none | system_flags | system_flags | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_cross_store_authorization | I | （内部） | adm | cross_store_authorizations | cross_store_authorizations, cross_store_authorization_stores, cross_store_authorization_revocations | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_set_posting_mode | I | （内部） | adm | stores | store_posting_modes | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_activate_dataset | I | （内部） | adm | dataset_versions | dataset_activations, dataset_versions | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_set_client_ai | I | （内部） | adm | clients | client_ai_restrictions, client_ai_consents, client_restriction_events | 標準 | V1 | 標準 | 標準 | 標準 |
| create_prompt_version | H | admin_request（要定義） | none | prompt_templates, prompt_template_versions | prompt_template_versions | 標準 | V1 | 標準 | 標準 | 標準 |
| exec_register_ai_catalog | I | （内部） | none | ai_services, ai_models | ai_services, ai_models | 標準 | V1 | 標準 | 標準 | 標準 |

### J 本番化・マスタ
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| declare_operational | H | admin_request | none | staff, retention_policies, backup_attestations, system_state_events | system_state_events | 標準 | V1 | 標準 | 標準 | 標準 |
| set_client_production_mode | H | admin_request | adm | clients, admin_request_events, ai_service_reviews, ai_models, client_ai_consents | clients, system_state_events | 標準 | V1 | 標準 | 標準 | 標準 |
| manage_client | H | （要定義） | adm | clients, stores, industries | clients, stores | 標準 | V1 | 標準 | 標準 | 標準 |
| manage_store_fact | H | （要定義） | obj | stores, store_facts | store_facts | 標準 | V1 | 標準 | 標準 | 標準 |
| manage_business_hours | H | （要定義） | adm | business_hours, business_holidays | business_hours, business_holidays | 標準 | V1 | 標準 | 標準 | 標準 |
| manage_gbp_location | H | （要定義） | obj | stores | gbp_locations, integration_sync_state | 標準 | V1 | 標準 | 標準 | 標準 |

### K 削除
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| create_erasure_request | H | erasure_intake | obj | reviews, clients | erasure_requests, erasure_targets, erasure_request_events, dataset_case_withdrawals | 標準 | V1＋対象の口コミの顧客＝要請の顧客（DBが検査：複合外部キー／トリガー）。要請の仮名（subject_hmac）は、サーバーの鍵で計算（要設計） | 標準 | 標準 | 標準 |
| approve_erasure | H | erasure_approve | obj | erasure_requests, erasure_request_events | erasure_request_events, content_blobs | 標準 | V1＋承認者＝auth.uid（引数に取らない）。受付者・過去の承認者との別人を確認 | 標準 | 標準 | 標準 |
| reject_erasure | H | erasure_approve | obj | erasure_requests | erasure_request_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| propose_retention_erasure | J | （ジョブ） | drv | retention_policies, reviews 等（v_retention_due） | erasure_requests, erasure_targets, erasure_request_events | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_erasure_journal_work | J | （ジョブ） | drv | erasure_requests, erasure_targets, erasure_request_events, erasure_journal_receipts | — | 拒否 | V1 | 要請ID・対象の口コミID・指紋・mode・scope（承認済み・受領のないものに限る） | 標準 | 標準 |
| record_journal_receipt | J | （ジョブ） | drv | erasure_journal_receipts, erasure_requests | erasure_journal_receipts | 標準 | V1＋連番・ハッシュ・要請の仮名の形式。**検証済みの記録簿との照合は復旧側（recovery_check_journal）** | 標準 | 標準 | 標準 |
| run_approved_erasures | J | （ジョブ） | drv | erasure_requests, erasure_request_events, erasure_journal_receipts, backup_attestations | erasure_ledger, erasure_request_events, erasure_external_tasks, notification_outbox, system_action_log, content_blobs（内部） | 標準 | V1 | 標準 | 標準 | 標準 |
| execute_erasure | I | （内部） | drv | erasure_requests, erasure_request_events, erasure_journal_receipts | erasure_ledger, erasure_request_events, erasure_external_tasks, notification_outbox, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| erasure_apply | I | （内部） | drv | content_blobs, anonymized_texts | content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| collect_blob_ids | I | （内部） | drv | 多数（保管庫の参照元） | — | 標準 | V1 | 標準 | 標準 | 標準 |
| update_external_task | H | erasure_execute（要定義） | obj | erasure_external_tasks | erasure_external_tasks, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| abort_erasure | H | erasure_approve | obj | erasure_requests | erasure_request_events | 標準 | V1 | 標準 | 標準 | 標準 |

### L 事案
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| open_incident | H | incident_open | obj | incidents | incidents, incident_links, incident_events, notification_outbox, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| open_incident_system | I | （内部） | drv | incidents | incidents, incident_links, incident_events, notification_outbox | 標準 | V1 | 標準 | 標準 | 標準 |
| update_incident | H | incident_manage | obj | incidents | incident_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| add_corrective_action | H | incident_manage | obj | incidents | corrective_actions, corrective_action_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| close_incident | H | incident_close | obj | incidents, corrective_actions | incident_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| add_followup_task | H | incident_manage（要定義） | obj | followup_tasks | followup_tasks, followup_task_events, content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |

### M 保管庫・通知・ジョブ
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| store_content | I | （内部） | drv | — | content_blobs | 標準 | V1 | 標準 | 標準 | 標準 |
| get_content | H | 表示の能力（対象による） | obj | content_blobs, review_revisions, reply_versions 等 | — | 標準 | V1 | 標準 | 標準 | 標準 |
| generate_sla_notifications | J | （ジョブ） | drv | v_approval_queue, v_quality_review_queue, lead_coverage_level, backup_attestations 等 | notification_outbox, notification_unresolved | 標準 | V1 | 標準 | 標準 | 標準 |
| claim_notifications | J | （ジョブ） | drv | notification_outbox, staff（宛先） | — | 標準 | V1 | 標準 | 標準 | 標準 |
| mark_notification_sent | J | （ジョブ） | drv | notification_outbox | notification_outbox | 標準 | V1 | 標準 | 標準 | 標準 |
| record_client_restrictions | J | （ジョブ） | drv | lead_coverage_level | client_restriction_events | 標準 | V1 | 標準 | 標準 | 標準 |
| verify_audit_chain | J | （ジョブ） | none | audit_log, 追記専用表 | incidents, incident_events | 標準 | V1 | 標準 | 標準 | 標準 |
| verify_system_action_coverage | J | （ジョブ） | none | v_system_action_gaps | incidents, incident_events | 標準 | V1 | 標準 | 標準 | 標準 |
| record_system_action | I | （内部） | drv | — | system_action_log, audit_log | 標準 | V1 | 標準 | 標準 | 標準 |
| migrate_notifications_v63 | I | （内部） | none | reply_drafts, incidents | notification_outbox, notification_unresolved | 標準 | V1 | 標準 | 標準 | 標準 |
| sync_gbp_state | J | （ジョブ） | drv | gbp_locations | integration_sync_state, integration_ingest_log | 標準 | V1 | 標準 | 標準 | 標準 |

### N 状態の公開
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| gate_status | S | （なし。authenticated・service_role とも） | none | app_gate（3列） | — | 閉鎖中も返す（S1） | V1 | open, reason_code, changed_at | 標準 | 標準 |

### R 復旧
| RPC | 主体 | 能力 | 顧客の確認 | 読み取り | 書き込み | ゲート閉鎖 | 入力検証 | 戻り値 | 監査 | 失敗時 |
|---|---|---|---|---|---|---|---|---|---|---|
| recovery_close_gate | R | （recovery_operator） | none | app_gate, recovery_audit_log | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_check_journal | R | （recovery_operator） | none | erasure_journal_receipts, app_gate, system_state_events | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_verify_journal | R | （recovery_operator） | none | app_gate | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_reapply_entry | R | （recovery_operator） | none | reviews, erasure_requests, erasure_targets, content_blobs | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_finish_reapply | R | （recovery_operator） | none | erasure_requests, system_state_events | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_open_gate | R | （recovery_operator） | none | app_gate | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_log | R | （recovery_operator） | none | recovery_audit_log | app_gate, recovery_audit_log, system_state_events | 閉鎖中も動く（ゲートに依存しない） | V1 | 標準 | 標準 | 標準 |
| recovery_status | R | （recovery_operator） | none | app_gate, erasure_journal_receipts, recovery_audit_log, backup_attestations, erasure_ledger, erasure_external_tasks | （読み取りの記録：recovery_audit_log） | 閉鎖中も動く | V1 | 標準 | 標準 | 標準 |
| recovery_list_receipts | R | （recovery_operator） | none | app_gate, erasure_journal_receipts, recovery_audit_log, backup_attestations, erasure_ledger, erasure_external_tasks | （読み取りの記録：recovery_audit_log） | 閉鎖中も動く | V1 | 標準 | 標準 | 標準 |
| recovery_audit_tail | R | （recovery_operator） | none | app_gate, erasure_journal_receipts, recovery_audit_log, backup_attestations, erasure_ledger, erasure_external_tasks | （読み取りの記録：recovery_audit_log） | 閉鎖中も動く | V1 | 標準 | 標準 | 標準 |
| recovery_backup_status | R | （recovery_operator） | none | app_gate, erasure_journal_receipts, recovery_audit_log, backup_attestations, erasure_ledger, erasure_external_tasks | （読み取りの記録：recovery_audit_log） | 閉鎖中も動く | V1 | 標準 | 標準 | 標準 |
| recovery_erasure_summary | R | （recovery_operator） | none | app_gate, erasure_journal_receipts, recovery_audit_log, backup_attestations, erasure_ledger, erasure_external_tasks | （読み取りの記録：recovery_audit_log） | 閉鎖中も動く | V1 | 標準 | 標準 | 標準 |

## 2. 備考のあるRPC（個別の注意）
- **link_review_external_ref**：初期リリースは、手動運用。要否は判定保留
- **request_generation**：依頼者・顧客・対象は、依頼時に、DBが記録（以降、サーバーは、記録された依頼のみ実行できる）
- **claim_generation_work**：顧客・口コミは、作業の行から導出。呼び出し側は指定しない
- **begin_ai_call**：顧客は、作業の行から導出（引数の顧客IDを廃止）
- **record_inspection**：重大な事実誤りの指摘で、事案を起票（open_incident を内部で呼ぶ）
- **raise_quality_review**：DDL上の表名は、改名後の quality_review_cases（DDL 2843行：escalations から改名）
- **create_post_attempt**：初期リリースは、手動投稿のため、利用者が呼ぶ（JWT）。DDL上は SECURITY DEFINER
- **set_posting_stop**：停止は、ゲート閉鎖中も、拒否ではなく、許可するか（安全側の操作）→ 判定保留
- **create_candidate**：手動の作成は、create_candidate_manual（H・candidate_propose）
- **apply_rule_version**：現状は SECURITY INVOKER。DEFINER化（JWT経路）
- **execute_admin_request**：実行は、承認済み・未実行の依頼のみ。申告ではなく、DBの記録に基づく
- **declare_operational**：現状は SECURITY INVOKER。DEFINER化
- **manage_client**：能力・方式が未定義。判定保留
- **manage_gbp_location**：初期リリースは手動運用。API連携は、範囲外
- **run_approved_erasures**：現行の execute_erasure（管理者のJWT）を、ジョブに置き換える案。承認者の偽装（S22）を避けるため。**要判断**
- **erasure_apply**：直接の実行権限なし（service_role・authenticated とも）
- **abort_erasure**：受領（aborted）は、サーバーのジョブが記録
- **open_incident**：現状は SECURITY INVOKER。システム起票は、内部関数 open_incident_system（I）
- **store_content**：直接の実行権限を、service_role から取り上げる（内部専用）
- **get_content**：画面が、表（RLS）で本文を読める設計の場合は不要
- **claim_notifications**：宛先の連絡先（person_ref）は、初期リリースでは、API取得を設けない（既定）→ 通知の送信方式は、判定保留
- **record_system_action**：直接の実行権限を、service_role から取り上げる
- **migrate_notifications_v63**：一度限りの移行。運用開始前に実行し、実行権限を取り上げる
- **sync_gbp_state**：初期リリースは範囲外（判定保留）
- **create_reply_draft**：分類待ちの仮の行は、トリガー（未実装）で作成
