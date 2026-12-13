# 04 DB・RPC構成案（案。DDL・コードは作成しない）

- 作成：Sonnet（2026-12-13）。**構成の案であり、DDL・SQL・RPCの実装ではない。名称は確定していない。** 表・RPCの数は**概数**で、依存の静的検査（v1設計改訂/02のX1）で、増える可能性がある（改訂-13 §3：52表は、53以上になりうる）。
- 既存資産：工程A（`db/a_auth.sql`・`db/tests/`・`db/results/`）、統合版v6.3 DDL（138表・132RPC相当）、検証 T01〜T14・期待値更新版v63。**いずれも、変更しない。新しい構成は、別ファイル（将来）で作る。**
- 出典の略称：改訂＝初期プロトタイプv1設計改訂、継続＝継続改善機能設計、品質＝口コミ品質優先の再設計、実準＝実装準備。

## 1. 流用できる範囲（Sonnetの調査）
| 資産 | 流用の可否 | 内容・条件 |
|---|---|---|
| **工程A（`db/a_auth.sql`）** | **そのまま流用**（疑似環境の範囲） | 8表（app_gate・clients・stores・staff・staff_assignments・capabilities・role_capabilities・audit_log）・約23関数・RLS・ハッシュ連鎖の監査・最後の管理者の保護。試験：合格130・不合格0・判定不能3（run-8）。**残：A-H1（管理RPCの公開）の判断、資料10の修正（F-1・F-5・F-2・F-3）、Supabase実機の判定不能（S1〜S11）** |
| 工程Aの試験（`db/tests/`） | 流用 | a_tests・a_inventory・a_concurrency・a_owner_checks・env_stub・verify_helpers |
| v6.3のDDL | 部分的に流用（概念・既存の定義） | v1設計/11：A（そのまま）30表・B（再設計）17表・C（不要）91表。**ただし、Aの30表のうち、少なくとも7表は変更が必要**（Opus12 E2）。**本計画では、A・Bの件数を、再集計していない**（未確認） |
| T02〜T12の試験 | 期待値の更新と再編のうえ流用（B区分） | 期待値更新版v63を出発点。T13（通知）・T14（ゲート・復旧）は、T14が、M2のL15で、必要 |
| 検証の補助・ビルダー（`検証/` の `.cjs`・`.sh`・`検証用-*.sql`） | 流用（新DDLの用に別ファイル） | v1用のビルダーは、別ファイルで作る（既存は上書きしない） |
| 検査器・分析器・プロンプト | **流用不可（未実装）** | 設計のみ。ver21（既存スキル）の入力可否は、D-11b(7)により、外部AIの契約確認までは保留 |

## 2. 段階ごとの構成案（M1）
| 段階 | 主な表（案・概数） | 主なRPC・サーバー処理（案） | 出所 |
|---|---|---|---|
| **A（済）** | 上記8表（約8） | 管理RPC（admin_create_client 等・約9）・権限関数（has_cap・app_can_access 等） | 工程A |
| **L1 ゲート・監査（最小）** | system_action_log・個別ロールの対応表・（ゲートの制限的ポリシーを、全表に生成：ビルダー）（約2〜3） | ゲートの開閉（最小）・権限の行列（app_worker・ops_admin） | 改訂-05・06 |
| **L1b 削除の設計（設計のみ。実装はM2）**【O-03】 | 表は作らない（設計書）。①削除の対象種別の一覧（M1で作る全表を含む）、②本文は保管庫（content_blobs）だけに置き、他の表は参照だけを持つ規則、③削除時の学習項目・事例・評価データへの波及（継続-09 CI-21）、④erasure_targets・DB外の記録の項目と、M1の表の主キーとの整合（実準-04 31行） | 設計の確定とOpusレビュー（L2の着手前）。静的検査：新しい表が削除の対象種別に登録され、本文を保管庫以外に持たない | 実準-03・04、継続-09 CI-21、品質-10 段階7 |
| **L2 口コミ・店舗・版** | reviews・review_revisions・content_blobs（保管庫）・store_facts・rule_sets・rule_set_versions・store_profile_versions（約7〜9）。**【O-01・O-02・O-04】データの出どころの列（例：synthetic。M2のゲートが開くまで、synthetic以外はCHECKで拒否）・外部AIへの送信記録（出どころがsyntheticの行に限る検査。v6.3のdata_origin・begin_ai_callの流用候補）・ver21の共通ルールv1としての登録（rule_set_versions：scope=common。原文のハッシュ照合）** | 口コミの登録・更新（版）・店舗情報の登録（約4〜6） | v1設計/05・品質-07 T-3 |
| **L3 分析** | review_analyses・review_analysis_items・analysis_corrections（約3） | 分析の要求・結果の記録・人の確認／修正（約3） | 品質-07 T-1・T-2・T-6 |
| **L5a 保留・検査（QC-1〜10・MC-1〜8）** | review_judgments（口コミ単位の判定）・判定の履歴・inspections・inspection_findings・checker_versions（約5〜6） | hold_review・confirm_normal_review・release_hold・検査の記録（約5） | 改訂-03 §4 |
| **L4 生成** | generation_runs・ai_calls・ai_call_results・reply_candidate_sets・reply_candidates・reply_versions・generation_references（約7〜8） | request_generation・claim_generation_work（app_worker）・record_generation・select_reply_candidate（約5） | 改訂-06・継続-02 |
| **L5b 確認・編集・承認** | edit_records・approvals・draft_transitions・approval_invalidations（約4） | save_edit・submit_reply・approve_reply（approve_reply_quality）・reject_reply（約4） | v1設計/06 |
| **L6 修正の記録** | edit_classifications（分類・重さ・理由・範囲）・（示唆の出どころ・受け入れの記録）（約1〜2） | 修正の分類の記録（約1〜2） | 品質-07 T-5・継続-02 |
| **L7 店舗固有の学習** | learning_items・learning_item_events・learning_item_evidence・learning_exposures・reply_outcomes・rule_applications（約6）。**事例（store_cases・case_tags）・user_ratingsは、後回し／判断待ち** | 提案・確認・承認・適用・ロールバック・生成用の参照（active のみ返す）（約6〜8） | 継続-02・03 |
| **L8a／L8b 評価** | eval_datasets・dataset_cases・case_labels・eval_runs・eval_results・metric_definitions（約6）・rule_monitorings（1） | 評価の実行・合否の計算（DB）・適用ゲートの判定（約3〜4） | 品質-07 T-13〜T-16・品質-08 |
| **M1 合計（概数）** | **約50〜60表**（工程Aの8を含む） | **約45〜55件**（管理RPCを含む） | **Sonnetの概算。出典の52表・40RPCは、学習を含まず、M2の表を含む** |

## 3. M2の追加（実データの前）
| 段階 | 主な表・RPC（案） | 出所 |
|---|---|---|
| L13 削除記録の基盤（B2） | erasure_journal_receipts・erasure_ledger（対象ID列つき）・recovery_audit_log（約3） | 改訂-05 |
| L14 手動投稿・照合（G） | post_attempts・post_attempt_events・post_diff_reviews（約3〜4）。RPC：投稿の記録・照合（投稿者≠照合者：DB強制）・不一致の是正 | 改訂-07 |
| L15 削除・復旧（H） | erasure_requests・erasure_approvals・erasure_targets（顧客の整合：複合外部キー・追記専用）・復旧の関数5（recovery_operator） | 改訂-05 |
| L16 （欠番：検査器は、すべてL5aに置く。【O-05】） | — | — |

## 4. 学習の構成における未決・制約（継続-09の重大7件。未修正）
| ID | 内容 | 構成案への影響 |
|---|---|---|
| CI-01 | 「activeのみ生成に使う」と、適用ゲート・影の生成が、両立しない | 生成用の参照RPC（activeのみ返す）に、**評価用の別RPC**（候補の版を、評価環境で使う）を設けるか、経営者の解釈（本番の返信案に使わない）を確認する。**決定まで、L8bを確定しない** |
| CI-02 | D-11b(4)の適用範囲（外部AIへの入力全般に及ぶか） | **及ぶ場合、実データ由来の店舗ルール・事例を、生成の指示に入れられない**（M2の学習の前提が崩れる）。M1（架空データ）は影響しない |
| CI-03 | 事例の品質評価が、修正した本人の★で満たせる | 事例・user_ratingsを後回し。評価の対象・評価者の決定後に設計 |
| CI-04 | 品質責任者が自分の好みを自分で承認・適用できる | 学習項目の承認に、提案者≠承認者のDB検査を追加。**統括管理者の確認の範囲は、D-5・D-12** |
| CI-05 | 状態遷移表と、画面・測定が食い違う | 継続-02 §状態の修正を、先に行う |
| CI-06 | generation_referencesのref_type＋ref_idには、外部キーを張れない | 参照の種別ごとの外部キー（複合外部キー）に分ける。生成処理の自己申告に頼らない |
| CI-07 | 実データで何ができて何ができないかが、読み取れない | M1の架空データでの学習は、仕組みの検証のみ。実データでの学習は、継続-08 U-1・D-2・D-11bの確認後 |

## 5. DB強制（画面・アプリに頼らない）の一覧（維持）
| 規則 | 強制の場所 | 試験（流用元） |
|---|---|---|
| 判定がない・保留中は、生成・承認・投稿ができない | RPCの検査＋挿入前トリガー（生成・提出・承認） | H1〜H15（改訂-09）・T05（更新） |
| AI・規則は、「通常」を記録できない | トリガー（source の検査） | 改訂-03 §3 |
| 自己承認の禁止（作成者・選択者・編集者≠承認者） | 承認の挿入前のトリガー | T05・T11 |
| 承認は、版・指紋に結びつく。編集・口コミの更新で失効 | トリガー・承認の検査 | T05 |
| 顧客間の分離 | RLS・複合外部キー・RPCの導出 | T02・T07・T08・T10・工程A |
| 削除：申請者≠承認者1≠承認者2・実行はシステム | 検査トリガー・erasure_targetsの顧客の整合 | 改訂-05・T06・T14 |
| 学習項目：active以外は、生成に参照されない | 生成用の参照RPC（activeのみ）＋試験 | 継続-02（CI-01の決定後） |
| 学習に使った口コミは、改善の証拠から除外 | 評価の集計の除外（learning_exposures） | 継続-07 |
| 実データ由来の共通ルール候補は、作れない | 表・RPCを作らない（D-11） | 継続-06 |
| **M1の期間、実顧客由来のデータ（匿名化したものを含む）は入らない**【O-02】 | データの出どころの列＋CHECK（M2のゲートが開くまで synthetic のみ）。外部AIへの送信の記録は、出どころが synthetic の行に限る。**完全には強制できない**（入力の中身が本当に架空かは、人の確認に依存する）。M1の環境を、M2・本番と分ける（§6） | 新規（v6.3のdata_origin・redaction_reports・begin_aiの流用を検討） |
| 共通ルール：確認＝品質責任者、最終承認・適用＝統括管理者 | （後回し。作る場合は、DB検査） | — |

## 6. M1とM2・本番の環境（【O-02】。案。未決：06 Q27）
- **推奨（Sonnet）**：M1の環境（架空データ）を、M2・本番（実データ）とは、**別のSupabaseプロジェクト・別のDB**にする。M1のデータ・学習項目・評価データが、M2の実データと混ざらない。
- **同じ環境を使う場合**：M2の前に、M1のデータを消去する（または、出どころの列で識別して隔離する）。削除の設計（L1b）の対象に、この消去を含める。
- **決定は未了**（経営者・設計の判断。06 Q27）。

## 7. 判定不能・未確認（合格扱いにしない）
- Supabase固有：個別ロールの作成・SET ROLE・プーラー接続・既定の権限・なりすまし（A-M4）・多要素認証・PostgREST／pg_graphqlの公開範囲。工程Aの疑似環境の合格は、実機の合格ではない。
- v6.3のAの30表のうち、変更が必要な表の特定（再集計していない）。
- 表・RPCの総数（概数のみ）。
- 学習の表（継続-02の9表）の設計は、**継続-05の重大7件の修正後**に確定する。
