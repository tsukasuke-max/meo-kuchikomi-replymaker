# 02 RPCの必要最小構成

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3（変更していない）→ 初期リリース（v6.4相当の簡素版）の設計
- 根拠資料：検証/v64RPC全体設計/01〜03（132件）、統合版v6.3-DDL案.sql、検証/v64削除の二者承認設計/01〜08
- 作成担当：Sonnet（Opus・Haikuの結果は、09・10に別ファイルで保存）
- 状態：**調査・設計のみ**（DDL作成・SQL実行・DB変更・コード変更・Supabase接続・Git操作なし）。評価は静的。**検証に合格するまで完成扱いにしない**。Supabase固有の事項は判定不能

## 1. 結論
- **RPC：132件 → 21件**（利用者のJWT＝16／サーバー＝2／内部＝3）。削減：111件（84%）。
- 区分別（現行132件の行き先）：初期リリースに必須 12／安全性のため必須 6／統合・簡素化 10／延期可能 87／現時点では不要 17（合計132）。
- **削減しても維持する原則**：書き込みは、すべて RPC（SECURITY DEFINER・`set search_path = public, pg_temp`）。**顧客IDは、対象のIDから、DBで導出**（引数に取らない）。承認・投稿の検査は、DB（トリガー・制約）が最終防御。service_role の RPC は、2件のみ。

## 2. 必要最小構成（21件）
| RPC | 主体 | 目的 | 能力（既存の capabilities） | 区分 |
|---|---|---|---|---|
| import_review | H | 口コミの登録（本文・星・種別・投稿日）と、返信案（下書き）の作成 | generate_reply | F |
| request_generation | H | 返信案3案の生成の依頼（下書きの状態を、生成の依頼に） | generate_reply | F |
| select_reply_candidate | H | 候補の選択 | select_reply_candidate | F |
| save_edit | H | 編集の保存（版・差分） | edit_reply | F |
| submit_reply | H | 承認への提出 | submit_reply | F |
| approve_reply | H | 承認（版・指紋に結びつく） | approve_reply_quality | F |
| reject_reply | H | 差し戻し（理由コード） | reject_reply | F |
| create_post_attempt | H | 投稿の開始（承認済み・指紋一致・保留でないこと） | record_post | F |
| record_post_result | H | 投稿の結果の記録（実際の文章との照合・相違の検出） | record_post | F |
| hold_reply | H | 重大案件の保留・解除（保留中は、投稿できない） | classify_raise／classify_lower | S |
| manage_client | H | 顧客の登録・更新（管理者） | admin（要定義：staff_manage の流用の可否） | F |
| save_store_profile | H | 店舗・店舗の事実の登録・更新 | （要定義） | F |
| create_erasure_request | H | 削除要請の受付 | erasure_intake | S |
| approve_erasure | H | 削除の承認（申請者と別人の管理者） | erasure_approve | S |
| reject_erasure | H | 削除の却下・取り下げ | erasure_approve／申請者 | S |
| execute_erasure | H | 削除の実行（承認者と別人の管理者） | erasure_execute | S |
| claim_generation_work | J | 生成の入力の取得（次の依頼）・AI呼び出しの開始 | （サーバー） | F |
| record_generation | J | 生成結果（3案）の記録・AI呼び出しの完了 | （サーバー） | F |
| store_content | I | 本文の保管（内部） | （内部） | F |
| erasure_apply | I | 本文の消去（内部） | （内部） | S |
| collect_blob_ids | I | 対象の本文IDの収集（内部） | （内部） | S |
- 主体：H＝利用者のJWT（authenticated）／J＝サーバー（service_role。顧客・操作者を引数に取らない）／I＝内部専用（直接の実行権限なし）。
- 新設（統合）：submit_reply（旧 submit_for_inspection）・hold_reply（旧 classify_raise／lower）・save_store_profile（旧 manage_store_fact ほか）。
- 能力のうち「（要定義）」は、DDLにない（新設か、既存の能力の流用かが未決。**権限を勝手に追加しない**：判断事項）。

## 3. 作業キュー（ai_work_queue）は、設けない（ジョブキューの要否）
- v6.3後の設計案（作業キュー表＋30のジョブRPC）は、**不要**。理由：初期リリースの AI 処理は、利用者が画面で「3案を生成」を押した時の**同期処理**（サーバーのAPIルートが、AIを呼ぶ）。
- 作業の状態は、既存の**返信案の状態遷移**（reply_drafts・draft_status_events：generation_requested → generating → drafted）で表現。**キューの表は、新設しない**。
- 流れ：①利用者のJWTで request_generation（H：権限・担当を確認し、状態を generation_requested に、依頼者を記録）②サーバーが claim_generation_work（J：引数なし。**状態が generation_requested の返信案を1件確保（generating へ）し、入力を返す。AI呼び出しの開始（モデル・同意の確認）を内部で実施**）③AI呼び出し（DBの外）④record_generation（J：generating の返信案に対してのみ、3案を記録し、状態を drafted へ。AI呼び出しの完了を記録）。
- **利用者が、結果を偽造できない**（record_generation は service_role のみ）。**サーバーが、依頼のない返信案に結果を記録できない**（状態が generating のものに限る）。claim の期限切れ（generating のまま放置）は、再 claim 可能にする（期限の列）。
- 定期ジョブ・バックグラウンドの処理は、**初期リリースでは、なし**（通知の送信・SLAの生成・検証ジョブは、延期）。

## 4. 現行132件の行き先（全件）

### F：初期リリースに必須（12）
| 現行のRPC | 行き先・理由 |
|---|---|
| import_review | 維持（口コミ・版・返信案の作成を統合） |
| request_generation | 維持 |
| claim_generation_work | 維持（AI呼び出しの開始を統合。J） |
| record_generation | 維持（AI呼び出しの完了を統合。J） |
| save_edit | 維持 |
| select_reply_candidate | 維持 |
| approve_reply | 維持 |
| reject_reply | 維持 |
| create_post_attempt | 維持 |
| record_post_result | 維持（相違の判定・確認を統合） |
| manage_client | 維持（管理者） |
| store_content | 維持（内部） |

### S：安全性のため必須（6）
| 現行のRPC | 行き先・理由 |
|---|---|
| create_erasure_request | 維持（個人情報の削除） |
| approve_erasure | 維持 |
| reject_erasure | 維持（取り下げを統合） |
| execute_erasure | 維持（人が実行。別の管理者。H に変更） |
| erasure_apply | 維持（内部） |
| collect_blob_ids | 維持（内部） |

### D：初期リリース後に延期可能（87）
| 現行のRPC | 行き先・理由 |
|---|---|
| record_review_revision | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| confirm_review_body | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| link_review_external_ref | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_redaction | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| claim_inspection_work | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_inspection | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| claim_classification_work | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_classification | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_keyword_usage | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| claim_item | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| release_claim | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| take_over_item | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| raise_quality_review | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| handle_quality_review | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| resolve_quality_review | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| request_fact_check | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| clear_fact_check | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_management_contact | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_management_decision | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| ack_management_record | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| request_handover | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| add_handover_note | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| set_availability | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| end_availability | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| set_posting_stop | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| request_posting_resume | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| sweep_unknown_posts | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| create_candidate | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| create_candidate_manual | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| add_opinion | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| decide_candidate | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| create_rule_draft | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| update_rule_draft | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| request_regression | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| claim_regression_work | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_regression_result | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| finalize_regression_run | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| apply_rule_version | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| rollback_rule | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_result_view | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| evaluate_monitoring | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| nominate_dataset_case | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_keyword_bias_report | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| request_admin_change | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| approve_admin_change | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| execute_admin_request | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_change_staff_role | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_deactivate_staff | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_transfer_primary_admin | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_assign_staff | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_unassign_staff | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_register_ai_service_review | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_approve_ai_model | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_record_legal_review | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_attest_backup | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_set_retention_policy | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_set_policy_setting | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_set_system_flag | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_cross_store_authorization | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_set_posting_mode | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_activate_dataset | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_set_client_ai | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| declare_operational | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| set_client_production_mode | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| manage_business_hours | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| manage_gbp_location | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| propose_retention_erasure | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| update_external_task | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| abort_erasure | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| open_incident | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| open_incident_system | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| update_incident | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| add_corrective_action | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| close_incident | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| add_followup_task | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| get_content | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| generate_sla_notifications | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| claim_notifications | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| mark_notification_sent | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| record_client_restrictions | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| verify_audit_chain | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| verify_system_action_coverage | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| sync_gbp_state | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| verify_dataset_integrity | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| manage_rule_source | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| create_prompt_version | 初期リリース後（または、運用手順・管理用スクリプトで代替） |
| exec_register_ai_catalog | 初期リリース後（または、運用手順・管理用スクリプトで代替） |

### N：現時点では不要（17）
| 現行のRPC | 行き先・理由 |
|---|---|
| claim_erasure_journal_work | DB外の記録簿の簡素化（台帳の日次複製） |
| record_journal_receipt | 同左 |
| run_approved_erasures | 削除は、人が実行（ジョブにしない） |
| migrate_notifications_v63 | 移行の道具（新規構築では不要） |
| gate_status | DBのゲートを設けない（運用手順で代替。判断事項） |
| recovery_close_gate | 復旧用ロールを設けない（手順書） |
| recovery_check_journal | 同左 |
| recovery_verify_journal | 同左 |
| recovery_reapply_entry | 同左 |
| recovery_finish_reapply | 同左 |
| recovery_open_gate | 同左 |
| recovery_log | 同左 |
| recovery_status | 同左 |
| recovery_list_receipts | 同左 |
| recovery_audit_tail | 同左 |
| recovery_backup_status | 同左 |
| recovery_erasure_summary | 同左 |

### M：統合・簡素化（10）
| 現行のRPC | 行き先・理由 |
|---|---|
| begin_ai_call | claim_generation_work に統合（出どころ・モデルの確認を、DBの記録から導出） |
| finish_ai_call | record_generation に統合 |
| submit_for_inspection | submit_reply（新設。承認への提出）に統合 |
| classify_raise | hold_reply（新設。重大案件の保留）に統合 |
| classify_lower | hold_reply に統合 |
| judge_post_diff | record_post_result に統合 |
| reconcile_post | record_post_result に統合 |
| manage_store_fact | save_store_profile（新設）に統合 |
| record_system_action | 監査ログのトリガー（write_audit）に統合 |
| create_reply_draft | import_review に統合 |


## 訂正・追記（Opus 09 の指摘の取り込み。Sonnetの判断として記載。**Opusの原文は 09**）
- **E1（高・同意）**：record_review_revision（口コミの版の更新）は、**安全上必須**。投稿者が Google 上で口コミを書き換えた場合、承認は、古い版の本文に対するものになる。**必要最小構成に追加（21→22件。H 17）**。承認の失効・再承認の流れを含む。
- **D2（同意）**：claim の「状態による確保」は、同期処理と、期限切れ後の再確保で、どの claim の結果かを区別できない。**claim ごとの識別（作業の番号）を、状態に持たせる**（作業トークン相当。新しい表は、作らない：reply_drafts の列）。
- **D3（同意）**：request_generation の乱発・AI費用に、DB側の上限がない。**利用者・顧客ごとの回数の上限（DBの検査）を追加**（小さな検査）。
- **E（判断事項）**：返信案の再生成・編集の取り消し・投稿の失敗の再試行・顧客／スタッフの無効化（退職の即時無効化）は、初期リリースの必要性を、判断事項（08 の D16・D17）。
- **A5（同意）**：AI提供元の条件（モデルの承認）の確認が、DBで行われなくなる点は、claim_generation_work の中で、承認済みモデルの確認を残す（案どおり）。表は、ai_models（承認の列）。
