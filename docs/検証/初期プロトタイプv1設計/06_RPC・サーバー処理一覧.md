# 06 RPC・サーバー処理一覧

- 作成日：2026-12-12
- 対象：口コミ返信文作成アプリ 初期プロトタイプ（v1）
- 根拠資料：検証/初期リリース再設計/02、検証/v64RPC全体設計/01〜03（132件）、検証/v64削除の二者承認設計、検証/投稿方式の調査、統合版v6.3-DDL案.sql（capabilities・create_post_attempt・begin_ai_call・execute_erasure ほか）
- 作成担当：Sonnet（Opus：12、Haiku：13）
- 状態：設計のみ。**132件の既存RPCは、引き継がない**。v1に必要な処理だけを抽出

## 1. 結論
- **28件**（132件の約21%）：**画面から実行（H：利用者のJWT）19件／サーバー側の実行（J：service_role または専用のDBロール）6件／内部専用（I）3件**。
- 区分：
  - **画面から直接実行する処理（H）**：利用者の操作。操作者は `auth.uid()`、顧客は、対象のIDから、DBで導出。
  - **サーバー側で実行する処理（J）**：AI呼び出しの前後（生成・検査・分類）。**顧客・操作者を、引数に取らない**。対象は、返信案・口コミの状態（待ち）から導出。
  - **内部処理（I）**：他のRPCから呼ぶ。直接の実行権限なし。
- 共通：SECURITY DEFINER・`set search_path = public, pg_temp`・**書き込みは、すべて RPC**・**表への DML 権限なし（authenticated・service_role）**・顧客IDを、引数に取らない・エラーに、入力値・他顧客の情報を含めない。**DBのゲートは、設けない**（運用で代替：判断事項）。

## 2. 一覧
| # | RPC | 区分 | 目的 | 呼び出せる役割 | 必要な能力 | 顧客の確認 | 書き込み先 |
|---|---|---|---|---|---|---|---|
| 1 | manage_client | H | 顧客の登録・更新 | 統括管理者 | （要定義） | 管理者の能力 | clients・row_history |
| 2 | save_store_profile | H | 店舗・店舗の事実・キーワードの登録・更新 | 統括管理者・品質責任者 | （要定義） | 顧客から導出・app_can_access | stores・store_facts |
| 3 | save_store_rules | H | 返信ルール・禁止表現・方針の草案・有効化 | 品質責任者・統括管理者 | rule_draft | 店舗から導出 | rule_sets・rule_set_versions |
| 4 | import_review | H | 口コミの登録＋返信案の作成 | 運用担当者・店舗担当者・品質責任者・統括管理者 | generate_reply | **店舗から顧客を導出**・app_can_access | reviews・review_revisions・review_dedup_keys・content_blobs（内部）・reply_drafts・case_classifications（既定：保留） |
| 5 | record_review_revision | H | 口コミの更新（版の追加）・承認の失効 | 同上 | edit_reply | 口コミから導出 | review_revisions・approval_invalidations |
| 6 | request_generation | H | 生成の依頼（再生成を含む） | 同上 | generate_reply | 返信案から導出 | reply_drafts（状態：生成中）・draft_status_events |
| 7 | select_reply_candidate | H | 候補の選択・解除 | 運用担当者・店舗担当者・品質責任者 | select_reply_candidate | 返信案から導出 | reply_candidate_selection_events・reply_versions |
| 8 | save_edit | H | 編集の保存 | 同上＋統括管理者 | edit_reply | 返信案から導出 | reply_versions・edit_records・approval_invalidations |
| 9 | submit_reply | H | 承認への提出（検査の依頼） | 同上 | submit_reply | 返信案から導出 | draft_status_events |
| 10 | approve_reply | H | 承認 | **品質責任者のみ** | approve_reply_quality | 返信案から導出。**自己承認の禁止** | approvals・draft_status_events |
| 11 | reject_reply | H | 差し戻し | 品質責任者・統括管理者 | reject_reply | 同上 | approvals・draft_status_events |
| 12 | hold_reply | H | 保留・保留の解除 | 保留：全員／解除：品質責任者 | classify_raise／classify_lower | 返信案から導出 | case_classifications・draft_status_events |
| 13 | create_post_attempt | H | 投稿の開始（手動） | 運用担当者・店舗担当者・品質責任者・統括管理者 | record_post | 返信案から導出。**承認が有効・指紋の一致・保留でない** | post_attempts・post_attempt_state |
| 14 | record_post_result | H | 投稿結果の記録・一致確認 | 同上 | record_post | 試行から導出 | post_attempt_events・content_blobs（内部）・draft_status_events |
| 15 | resolve_post_diff | H | 不一致の確認・是正の記録 | 品質責任者 | approve_reply_quality（要定義） | 試行から導出 | post_diff_reviews・draft_status_events |
| 16 | create_erasure_request | H | 削除要請の受付 | 品質責任者・統括管理者 | erasure_intake | 対象の口コミから顧客を導出・**対象の顧客の一致** | erasure_requests・erasure_targets・erasure_request_events |
| 17 | approve_erasure | H | 削除の承認 | 統括管理者（申請者以外） | erasure_approve | 要請から導出。**承認者≠申請者** | erasure_request_events |
| 18 | reject_erasure | H | 削除の却下・取り下げ | 統括管理者・申請者 | erasure_approve／申請者 | 同上 | erasure_request_events |
| 19 | execute_erasure | H | 削除の実行 | 統括管理者（承認者以外） | erasure_execute | 要請から導出。**実行者≠承認者・承認済み・未実行** | erasure_ledger・erasure_external_tasks・erasure_request_events・content_blobs（内部） |
| 20 | claim_classification_work | J | 分類の入力の取得 | サーバー | （サーバー） | 状態（分類待ち）から導出 | （状態） |
| 21 | record_classification | J | 分類の結果の記録 | サーバー | （サーバー） | 作業から導出 | case_classifications・draft_status_events |
| 22 | claim_generation_work | J | 生成の入力の取得・AI呼び出しの開始（モデル・同意の確認を含む） | サーバー | （サーバー） | 状態（生成中）から導出 | ai_calls |
| 23 | record_generation | J | 3案の記録・AI呼び出しの完了 | サーバー | （サーバー） | 作業から導出 | reply_candidate_sets・reply_candidates・reply_versions・generation_runs・ai_call_results・content_blobs（内部）・draft_status_events |
| 24 | claim_inspection_work | J | 検査の入力の取得 | サーバー | （サーバー） | 状態（検査待ち）から導出 | ai_calls |
| 25 | record_inspection | J | 検査結果の記録 | サーバー | （サーバー） | 作業から導出 | inspections・inspection_findings・keyword_usage_records・ai_call_results・draft_status_events |
| 26 | store_content | I | 本文の保管 | （内部） | — | — | content_blobs |
| 27 | erasure_apply | I | 本文の消去 | （内部：execute_erasure のみ） | — | — | content_blobs |
| 28 | collect_blob_ids | I | 対象の本文IDの収集 | （内部） | — | — | — |

## 3. 共通の仕様
| 項目 | 内容 |
|---|---|
| 入力値の検証 | 型・長さ・列挙値・UUIDの形式。理由コードは、コード（is_reason_code）。自由記述は、保管庫。口コミの本文の長さの上限（要判断） |
| 戻り値 | 作成した行のID・状態。**本文は、返さない**（claim 系を除く） |
| 監査記録 | 履歴の表（追記専用）＋監査ログ（連鎖）。AI呼び出しは、ai_calls・ai_call_results |
| 失敗時 | 単一のトランザクションで、全体をロールバック。エラーコード（入力値・他顧客の情報を含まない）。**AIの失敗は、DBに、失敗として記録**（再試行の上限） |
| ゲート | **設けない**（運用：復元中は、アプリ・APIを停止） |
| 顧客IDの扱い | **引数に取らない**。対象のID（口コミ・返信案・試行・要請・店舗）から、DBが導出し、app_can_access で確認 |

## 4. サーバー側の処理（J）の設計
- **生成**：S4 の「生成」→ request_generation（H）が、状態を「生成中」にする → サーバーが claim_generation_work（J：次の生成待ちの返信案の入力を取得し、**モデルの承認・同意・回数の上限を、DBが確認**して、AI呼び出しを開始）→ AI（08）→ record_generation（J：3案を記録。失敗は、failed として記録）。
- **検査**：submit_reply（H）→ サーバーが claim_inspection_work → AI検査＋機械検査 → record_inspection（J）。
- **分類**：登録後、claim_classification_work → 規則・AIで分類 → record_classification（J）。**結果が不明・重大の可能性なら、保留のまま**。
- **J の資格情報**：**service_role を使わず、専用のDBログインロール（J の6件の EXECUTE のみ）**を推奨（前回の指摘：service_role の鍵による Auth の管理APIの乗っ取り。Supabaseでの可否は、判定不能）。
- **J の悪用の限界**：J のRPCは、**待ちの作業の入力の取得と、結果の記録のみ**（任意の顧客の読み取りは、できない）。結果の偽造（作業の範囲内）は、人の承認で、最終確認。

## 5. 132件との対応
| 区分 | 件数 | 内容 |
|---|---|---|
| v1に含める（28件） | 28 | 上の一覧。**うち23件は、132件の中に同名で存在**し、**5件は、統合・新設**（save_store_profile・save_store_rules・submit_reply（旧 submit_for_inspection）・hold_reply（旧 classify_raise／lower）・resolve_post_diff（旧 judge_post_diff））。 |
| 初期版では不要（延期・不要） | 約100（132 − 23 − 統合された旧RPC約8） | 作業キュー・ジョブ・通知・SLA・事案・是正・引き継ぎ・不在・管理者の変更申請・exec_*・品質改善・API連携・復旧・ゲート・記録簿・匿名化 ほか（検証/v64RPC全体設計/01の一覧のうち、上記に含まれないもの） |
- **「28」の内訳の変更（前回21件から）**：品質検査（record_inspection・claim_inspection_work）・分類（claim／record_classification）・不一致の確認（resolve_post_diff）・口コミの更新（record_review_revision）・店舗のルール（save_store_rules）を追加。

## 6. 未確定事項（判断事項）
1. 能力の新設・流用：manage_client・save_store_profile・resolve_post_diff（権限を、勝手に追加しない）。
2. J の資格情報（service_role か専用のDBロールか）。
3. 分類（record_classification）の「通常への引き下げ」を、システムが行ってよいか（v6.3：引き下げは、品質責任者のみ）。
4. 手動投稿の一致確認は、**投稿者の入力に依存**（独立した証拠ではない）。別担当者の照合の採否。


## 訂正・追記（Opus 12 の指摘の取り込み。Sonnetの判断として記載。**Opusの原文は 12**）
- **A2**：#21 record_classification は、**保留（重大）への引き上げのみ**。「通常」への引き下げは、行わない（品質責任者の解除のみ）。**06の「未確定事項3」は、「システムが引き下げてはならない」に、確定**（Opus・Sonnet一致）。
- **A9（高・同意）J の claim**：引数のない claim で、**全顧客の待ち作業の本文を、順に取得できる**（資格情報が、侵害された場合の露出）。専用のDBロールでも、**待ち作業の範囲の読み取り・結果の偽造（保留の解除・検査結果の偽造）の可能性**。**緩和**：claim は、1件ずつ・リースつき・待ち作業のみ。**record は、claim のトークンつき**（結果の偽造を、claim した作業に限定）。**保留の解除・通常への引き下げは、J に、許さない**。
- **E2**：**record_system_action（system_action_log）が、v1に、必要**（トリガーが、使用）。06の一覧の「書き込み先」に、system_action_log・followup_tasks（口コミの更新）を、追加。
- **C4（高）管理用手順**：「DB管理者」と「DB所有者」の混同。権限変更の実行者が、記録されない（changed_by が NULL）。→ **運用ロールと、管理用の関数（実行者を記録）**を、v1 に含める（判断事項）。
