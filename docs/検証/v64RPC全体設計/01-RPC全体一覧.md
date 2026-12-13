# 01 RPC全体一覧

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3（変更していない）→ v6.4の設計（未作成）
- 根拠資料：統合版v6.3-DDL案.sql（138表・14ビュー・非トリガー68関数・トリガー関数62）、DDL依存関係と未実装関数の整理.md（RPCの定義状況）、検証/v64メタデータ保護方針/01〜05、検証/v64作成前のセキュリティ整理/01〜08
- 作成担当：Sonnet（独立レビューは 09・機械検査は 10）
- 状態：**設計のみ**（DDL・SQL実行なし）。本一覧は、設計案であり、**実装済みではない**。「既存」は、v6.3のDDLに定義があるもの（部分＝修正が必要）

## 0. 設計の原則（全RPC共通）
1. **入口はRPCに統一**：authenticated・service_role とも、保護対象の表への直接の読み書きは、しない（権限なし）。利用者の画面の読み取りは、authenticated が、RLS＋制限的ポリシー（ゲート）を通して表・ビューを読む（RPCは不要）。
2. **呼び出し主体の区分**：
   - **H（利用者のJWT）**：人の操作。操作者は auth.uid()、能力は has_cap、顧客は対象から導出。サーバーは、利用者のJWTを、そのままDBへ渡す（service_role を使わない）。
   - **J（ジョブ・サーバー）**：service_role。**顧客・操作者を、呼び出し側の申告で受け取らない**。ジョブは、固定のジョブ名で動き、対象は、DBの行（作業キュー・承認記録・期限）から導出する。
   - **I（内部）**：直接の実行権限なし。H・J のRPCから呼ぶ。
   - **R（復旧）**・**S（状態の公開）**。
3. **作業キュー方式（AI処理など、人の依頼をサーバーが実行する処理）**：人が H の RPC で「依頼」を記録（依頼者・顧客・対象は、その時点で、DBが確定）→ サーバーは、J の claim RPC で、記録された依頼だけを取得・実行 → J の record RPC で、結果を、依頼の行から導出した顧客・対象へ記録。**サーバーが、依頼のない処理や、他の顧客の処理を、行うことはできない**（侵害時も、既存の依頼の範囲に限定）。新設案：`ai_work_queue`（表。138表に追加）。
4. **削除は、承認と実行を分離**：承認は、H（管理者のJWT）が記録。実行は、J のジョブが、承認済み・受領済みの要請のみ（承認者の偽装の余地をなくす）。
5. **ゲート**：すべての H・J の RPC は、冒頭でゲートを確認（閉鎖中は拒否）。復旧（R）と状態の公開（S）は、ゲートに依存しない。
6. **本文**：本文を持つ書き込みは、内部の store_content（I）を経由。本文を返す RPC は、claim 系（J）と get_content（H・要否は判定保留）に限定。

## 1. 件数
- RPC合計：132（新設案の表 ai_work_queue を含む設計）
- 呼び出し主体別：H＝65／J＝30／I＝24／S＝1／R＝12
- 状態別：未＝85／新規＝18／既存＝22／要定義＝7（既存＝v6.3に定義あり／未＝本体なし／新規＝本設計で追加／要定義＝能力・方式が未定義）
- グループ別：A 口コミ＝4／B 生成・検査（AI）＝17／C 承認・状態＝5／D 確認・エスカレーション＝5／E 管理者への連絡＝3／F 引き継ぎ・不在＝4／G 投稿＝7／H 改善・ルール＝18／I 管理者の変更＝21／J 本番化・マスタ＝6／K 削除＝12／L 事案＝6／M 保管庫・通知・ジョブ＝11／N 状態の公開＝1／R 復旧＝12

## 2. 一覧

### A 口コミ（4）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| import_review | H | 横断 | 口コミの手入力の登録（本文・星・種別・投稿日） | 未 |
| record_review_revision | H | 横断 | 口コミの更新（版の追加） | 未 |
| confirm_review_body | H | 書 | 本文なしの確認の記録（二者の確認） | 未 |
| link_review_external_ref | H | 書 | 外部の参照（Google）の紐づけ | 未 |

### B 生成・検査（AI）（17）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| request_generation | H | AI | 返信案の生成の依頼（作業キューに記録） | 新規 |
| claim_generation_work | J | AI | 生成の入力の取得（作業の確保：口コミ本文・店舗の事実・規則） | 新規 |
| begin_ai_call | J | AI | AI呼び出しの開始（モデル・法務・同意・地域の確認、秘匿化の確認） | 既存（部分） |
| record_generation | J | AI | 生成結果の記録（返信版・実行記録・候補） | 未 |
| finish_ai_call | J | AI | AI呼び出しの結果の記録（トークン・費用・エラー） | 未 |
| record_redaction | J | AI | 秘匿化の結果の記録 | 未 |
| submit_for_inspection | H | AI | 検査・承認への提出（検査の依頼） | 未 |
| claim_inspection_work | J | AI | 検査の入力の取得（返信文・口コミ・規則） | 新規 |
| record_inspection | J | AI | 検査結果の記録（判定・指摘） | 未 |
| claim_classification_work | J | AI | 案件区分・方向の判定の入力の取得 | 新規 |
| record_classification | J | AI | 案件区分・方向・生成の判定の記録 | 未 |
| classify_raise | H | 書 | 案件区分の引き上げ | 未 |
| classify_lower | H | 書 | 案件区分の引き下げ（理由必須） | 未 |
| save_edit | H | 横断 | 返信の修正の保存（版・差分・理由） | 未 |
| select_reply_candidate | H | 横断 | 返信候補の選択 | 未（トリガーあり） |
| record_keyword_usage | J | 書 | キーワード使用・個別化の評価の記録 | 未 |
| create_reply_draft | H | 横断 | 返信案（下書き）の作成（口コミに対して） | 未 |

### C 承認・状態（5）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| approve_reply | H | 横断 | 返信の承認（品質／統括の段階） | 未 |
| reject_reply | H | 横断 | 返信の差し戻し | 未 |
| claim_item | H | 書 | 承認待ちの案件の確保 | 未 |
| release_claim | H | 書 | 確保の解除 | 未 |
| take_over_item | H | 書 | 案件の引き取り | 未 |

### D 確認・エスカレーション（5）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| raise_quality_review | H | 書 | 品質責任者確認へ上げる | 未 |
| handle_quality_review | H | 書 | 受付・内容確認・事実確認の依頼・方針の整理 | 未 |
| resolve_quality_review | H | 横断 | 品質責任者確認の判断 | 未 |
| request_fact_check | H | 横断 | 事実確認の依頼 | 未 |
| clear_fact_check | H | 横断 | 事実確認の完了判断 | 未 |

### E 管理者への連絡（3）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| record_management_contact | H | 書 | 管理者への連絡の記録 | 未 |
| record_management_decision | H | 書 | 管理者の判断内容の記録 | 未 |
| ack_management_record | H | 書 | 連絡記録の確認 | 未 |

### F 引き継ぎ・不在（4）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| request_handover | H | 書 | 引き継ぎの依頼 | 未 |
| add_handover_note | H | 書 | 引き継ぎの注記 | 未 |
| set_availability | H | 書 | 不在の登録（本人／代理） | 未 |
| end_availability | H | 書 | 不在の終了 | 未 |

### G 投稿（7）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| create_post_attempt | H | 投稿 | 投稿の試行の開始（承認済みの版・口コミの確認） | 既存 |
| record_post_result | H | 投稿 | 投稿の結果の記録（実際の文章・日時・結果） | 未 |
| judge_post_diff | H | 書 | 投稿文の相違の判断 | 未 |
| reconcile_post | H | 書 | 投稿の状態の確認 | 未 |
| set_posting_stop | H | 書 | 投稿・AI呼び出しの緊急停止 | 未 |
| request_posting_resume | H | 書 | 投稿の再開の申請 | 未 |
| sweep_unknown_posts | J | ジョブ | 未確認の投稿の状態の更新・事案化 | 未 |

### H 改善・ルール（18）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| create_candidate | J | 横断 | 改善候補の作成（分析ジョブ） | 未 |
| create_candidate_manual | H | 横断 | 改善候補の手動の作成 | 未 |
| add_opinion | H | 書 | 改善候補への意見 | 未 |
| decide_candidate | H | 書 | 改善候補の判断 | 未 |
| create_rule_draft | H | 書 | ルールの草案の作成 | 未 |
| update_rule_draft | H | 書 | ルールの草案の更新 | 未 |
| request_regression | H | AI | 回帰テストの依頼（キューに記録） | 未 |
| claim_regression_work | J | AI | 回帰の入力の取得（評価ケース・規則） | 新規 |
| record_regression_result | J | AI | 回帰の結果の記録 | 未 |
| finalize_regression_run | J | 更新 | 回帰の確定 | 既存（部分） |
| apply_rule_version | H | 横断 | ルールの適用 | 既存（部分） |
| rollback_rule | H | 更新 | ルールのロールバック | 既存 |
| record_result_view | H | 書 | 結果の閲覧の記録 | 未 |
| evaluate_monitoring | J | ジョブ | 適用後の監視の評価 | 未 |
| nominate_dataset_case | H | 書 | 評価データの候補の指定・承認 | 未 |
| record_keyword_bias_report | J | ジョブ | キーワードの偏りの報告 | 未 |
| verify_dataset_integrity | J | ジョブ | 評価データの整合性の検証 | 未 |
| manage_rule_source | H | 書 | ルールの根拠（出典）の登録・確認 | 要定義 |

### I 管理者の変更（21）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| request_admin_change | H | 書 | 重要な変更の申請 | 未 |
| approve_admin_change | H | 書 | 重要な変更の承認（申請者以外） | 未 |
| execute_admin_request | J | ジョブ | 承認済みの変更の実行（kind ごとの内部関数を呼ぶ） | 未 |
| exec_change_staff_role | I | 更新 | 役割の変更 | 未 |
| exec_deactivate_staff | I | 更新 | スタッフの無効化 | 未 |
| exec_transfer_primary_admin | I | 更新 | 主管理者の交代 | 未 |
| exec_assign_staff | I | 書 | 担当の割当 | 未 |
| exec_unassign_staff | I | 更新 | 担当の解除 | 未 |
| exec_register_ai_service_review | I | 書 | AIサービスの確認の登録 | 未 |
| exec_approve_ai_model | I | 書 | AIモデルの承認 | 未 |
| exec_record_legal_review | I | 書 | 法務確認の結果の記録 | 未 |
| exec_attest_backup | I | 書 | バックアップの確認の記録 | 未 |
| exec_set_retention_policy | I | 書 | 保持方針の設定 | 未 |
| exec_set_policy_setting | I | 書 | 設定値の追記 | 未 |
| exec_set_system_flag | I | 書 | 運用フラグの設定 | 未 |
| exec_cross_store_authorization | I | 書 | 店舗横断の許可・取消 | 未 |
| exec_set_posting_mode | I | 書 | 投稿方式の設定 | 未 |
| exec_activate_dataset | I | 書 | 評価データの有効化 | 未 |
| exec_set_client_ai | I | 書 | 顧客のAI制限・同意の設定 | 未 |
| create_prompt_version | H | 書 | プロンプトの版の作成（草案→承認） | 要定義 |
| exec_register_ai_catalog | I | 書 | AIサービス・モデルの登録 | 未 |

### J 本番化・マスタ（6）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| declare_operational | H | 書 | 運用開始の宣言 | 既存 |
| set_client_production_mode | H | 書 | 顧客の本番モードへの切替（二者承認） | 既存 |
| manage_client | H | 書 | 顧客・店舗の登録・更新（マスタ） | 要定義 |
| manage_store_fact | H | 書 | 店舗の事実の登録・失効 | 要定義 |
| manage_business_hours | H | 書 | 営業時間・休日の登録 | 要定義 |
| manage_gbp_location | H | 書 | Googleの店舗の紐づけ | 要定義 |

### K 削除（12）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| create_erasure_request | H | 削除 | 削除要請の受付 | 未 |
| approve_erasure | H | 削除 | 削除の承認（受付者・要請者とは別の管理者） | 未 |
| reject_erasure | H | 削除 | 削除の却下 | 未 |
| propose_retention_erasure | J | 削除 | 保持期限の到来による削除要請の起票 | 未 |
| claim_erasure_journal_work | J | 削除 | 記録簿への意図の追記が必要な、承認済みの要請と、対象の口コミIDの取得（記録簿の仮名の計算用） | 新規 |
| record_journal_receipt | J | 削除 | 記録簿への書き込みの受領の記録 | 既存（部分） |
| run_approved_erasures | J | 削除 | 承認済み・受領済みの要請の削除の実行（execute_erasure を内部で呼ぶ） | 新規 |
| execute_erasure | I | 削除 | 削除の確定（承認・受領・指紋・ゲートの確認） | 既存（部分） |
| erasure_apply | I | 削除 | 本文の消去・匿名化の内部処理 | 既存 |
| collect_blob_ids | I | 読 | 対象の本文IDの収集 | 既存 |
| update_external_task | H | 更新 | 外部の削除依頼のタスクの更新（完了の記録） | 未 |
| abort_erasure | H | 削除 | 削除の取り消し（記録簿に aborted を追記するための状態） | 新規 |

### L 事案（6）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| open_incident | H | 横断 | 事案の起票（利用者） | 既存（部分） |
| open_incident_system | I | 横断 | 事案のシステム起票（他のRPC・ジョブから） | 新規 |
| update_incident | H | 書 | 事案の更新 | 未 |
| add_corrective_action | H | 書 | 是正措置の登録 | 未 |
| close_incident | H | 書 | 事案の終了 | 未 |
| add_followup_task | H | 書 | フォローのタスクの登録・更新 | 未 |

### M 保管庫・通知・ジョブ（11）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| store_content | I | 書 | 本文の保管（他のRPCの内部） | 既存 |
| get_content | H | 読 | 本文の取得（画面表示。対象のオブジェクト経由） | 新規（要否は判定保留） |
| generate_sla_notifications | J | ジョブ | 遅延・警告の通知の生成 | 未 |
| claim_notifications | J | ジョブ | 未送信の通知の取得（宛先・種類・参照） | 新規 |
| mark_notification_sent | J | ジョブ | 通知の送信済みの記録 | 新規 |
| record_client_restrictions | J | ジョブ | 配置状況の制限の履歴の記録 | 未 |
| verify_audit_chain | J | ジョブ | 監査ログの連鎖と行ダイジェストの検証 | 未 |
| verify_system_action_coverage | J | ジョブ | システム処理の記録漏れの検出・事案化 | 未 |
| record_system_action | I | 書 | システム処理の記録（他のRPC・ジョブの内部） | 既存 |
| migrate_notifications_v63 | I | 更新 | 通知の顧客IDの移行（一度限り） | 既存 |
| sync_gbp_state | J | ジョブ | Google連携の同期・取込のログ | 要定義 |

### N 状態の公開（1）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| gate_status | S | 読 | ゲートの開閉・理由コード・変更時刻のみ | 新規 |

### R 復旧（12）
| RPC | 主体 | 種別 | 利用目的 | 状態 |
|---|---|---|---|---|
| recovery_close_gate | R | 復旧 | ゲートを閉じる | 既存 |
| recovery_check_journal | R | 復旧 | 記録簿の照合（復元の検知） | 既存 |
| recovery_verify_journal | R | 復旧 | 記録簿の連鎖の検証 | 既存 |
| recovery_reapply_entry | R | 復旧 | 1件の削除の再適用 | 既存 |
| recovery_finish_reapply | R | 復旧 | 再適用の完了確認 | 既存 |
| recovery_open_gate | R | 復旧 | ゲートを開く | 既存 |
| recovery_log | R | 復旧 | 復旧の記録 | 既存 |
| recovery_status | R | 読 | ゲートの詳細・状態（key_fp の有無のみ） | 新規 |
| recovery_list_receipts | R | 読 | 受領の一覧（要請ID・段階・連番・ハッシュ） | 新規 |
| recovery_audit_tail | R | 読 | 復旧監査の直近 | 新規 |
| recovery_backup_status | R | 読 | バックアップ確認記録の状態 | 新規 |
| recovery_erasure_summary | R | 読 | 削除の件数（識別子なし） | 新規 |
