# 13 Haiku機械検査結果

- 作成日：2026-12-12
- 対象：初期プロトタイプv1設計（`docs\検証\初期プロトタイプv1設計\` の 01〜11）
- 根拠資料：`docs\検証\初期プロトタイプv1設計\01〜11`、`docs\統合版v6.3-DDL案.sql`（5,465行・create table 138件）、`docs\検証\初期リリース再設計\`（01〜11）、`docs\検証\v64RPC全体設計\01〜03`、`docs\移行仕様\29・16`、その他 `docs` 配下のファイル名・フォルダ・更新日時
- 作成担当：Haiku（Haiku 5.5。機械検査。設計の正しさの判断は行わない）
- 状態：検査結果のみ。**既存ファイルの変更なし**。SQL実行・DB接続・外部接続なし。使用したのは Read・Grep・Glob と sha256sum・grep・awk・sort・comm・find・wc・sed 等の読み取りのみ（作業用の一時リストは作成後に削除）

## 検査の読み方
- 判定は、「合格」（機械的に一致を確認）／「不合格」（不一致・誤りを確認）／「確認不能」（ファイル上で照合できない、または対象外）の3つ。
- 根拠は、件数・ファイル名・行番号で示す。行番号は、いずれも `統合版v6.3-DDL案.sql`（以下 DDL）の行。
- 「合格」の項目に軽微な注記がある場合は、注記を付けた。

---

## 1. 機能の重複・欠落

| 項目 | 判定 | 根拠 |
|---|---|---|
| 1-a 02 の F01〜F31 の ID の欠落・重複 | **合格** | 02 の機能表は 31 行。F01〜F31 が連番で、欠落・重複は 0 件（02 §1） |
| 1-b 02 の機能名の重複 | **合格** | 31 件の機能名に重複 0 件 |
| 1-c 02 の『必須25・任意1・延期5』 | **合格** | 区分列の集計：必須 25（F01〜F25。F21〜F23 は「手順」の注記つき）、任意 1（F26）、延期 5（F27〜F31）。02 §2 の記載と一致（25＋1＋5＝31） |
| 1-d 02 の機能と 03（画面）・06（RPC）・05（表）の対応 | **合格** | 下の対応表。必須の 25 機能すべてに、画面・RPC・手順のいずれかの対応がある。延期 5 機能には対応がない（一貫） |
| 1-e 02 の「必要な権限（能力）」が DDL の capabilities にあるか | **合格** | 02 の権限の語（generate_reply・edit_reply・submit_reply・record_post・select_reply_candidate・approve_reply_quality・reject_reply・classify_raise・classify_lower・erasure_intake・erasure_approve・erasure_execute・rule_draft・staff_manage 等）は、すべて DDL の capabilities の insert（3556〜3569、3607〜3615、3618、3721 行。40 コード）に存在。注記：02 の F25（緊急停止）は権限を「—」とするが、DDL には posting_stop（admin・quality_lead）がある。07 は緊急停止を「アプリの設定」とする |
| 1-f 02 の『保存するデータ』の表が 05 に実在するか | **合格** | 02 の表名（ワイルドカード `erasure_*` を除く）は、すべて 05 の区分A・B（47表）に存在。延期（区分C・91表）に該当する表は 0 件 |

### 1-d 対応表（02 → 03 画面 → 06 RPC → 05 表）
| 機能 | 画面（03） | RPC（06 の番号） | 表（05） | 判定 |
|---|---|---|---|---|
| F01 顧客・店舗の登録 | S2 | manage_client（1） | clients・stores・row_history | 合格（能力は「要定義」） |
| F02 店舗の事実 | S2 | save_store_profile（2） | stores・store_facts | 合格 |
| F03 返信ルール | S2 | save_store_rules（3） | rule_sets・rule_set_versions | 合格 |
| F04 口コミの登録 | S3 | import_review（4） | reviews・review_revisions・reply_drafts 他 | 合格 |
| F05 口コミの更新 | S3・S4 | record_review_revision（5） | review_revisions・approval_invalidations | 合格 |
| F06 一覧・詳細 | S3 | なし（読み取り） | reviews・reply_drafts | 合格 |
| F07 案件の分類 | S4 | claim_classification_work（20）・record_classification（21）・hold_reply（12） | case_classifications | 合格 |
| F08 返信文の生成（3案） | S4 | request_generation（6）・claim_generation_work（22）・record_generation（23） | reply_candidate_sets・reply_candidates・generation_runs・ai_calls | 合格 |
| F09 再生成 | S4 | request_generation（6） | 同上 | 合格 |
| F10 候補の選択 | S4 | select_reply_candidate（7） | reply_candidate_selection_events・reply_versions | 合格 |
| F11 返信文の編集 | S4 | save_edit（8） | reply_versions・edit_records | 合格 |
| F12 品質検査 | S4・サーバー | submit_reply（9）・claim_inspection_work（24）・record_inspection（25） | inspections・inspection_findings・keyword_usage_records | 合格 |
| F13 承認への提出 | S4 | submit_reply（9） | draft_status_events | 合格 |
| F14 承認・差し戻し | S5 | approve_reply（10）・reject_reply（11） | approvals | 合格 |
| F15 保留・解除 | S4 | hold_reply（12） | case_classifications・draft_status_events | 合格 |
| F16 投稿の開始 | S6 | create_post_attempt（13） | post_attempts・post_attempt_state | 合格 |
| F17 投稿結果の記録 | S6 | record_post_result（14） | post_attempt_events | 合格 |
| F18 不一致の要確認 | S5 | resolve_post_diff（15） | post_diff_reviews | 合格 |
| F19 履歴の閲覧 | S7 | なし（読み取り） | 各履歴・audit_log | 合格 |
| F20 個人情報の削除 | S8 | create_erasure_request（16）〜execute_erasure（19） | erasure_requests・erasure_targets・erasure_ledger | 合格 |
| F21 復元後の再削除 | なし（手順） | なし | 台帳の複製（DB外） | 合格 |
| F22 スタッフ・権限 | S8（閲覧） | なし（手順） | staff・staff_assignments | 合格 |
| F23 システム設定 | S8（閲覧） | なし（手順） | ai_models・prompt_template_versions・client_ai_consents | 合格 |
| F24 AI利用の安全制御 | 内部 | claim_*・record_*（J） | ai_calls・ai_call_results | 合格 |
| F25 緊急停止 | S8（表示） | なし（設定） | — | 合格（注記 1-e） |
| F26 ダッシュボード（任意） | S1 | なし（集計ビュー） | — | 合格 |
| F27〜F31（延期） | 対応なし | 対応なし | 対応なし（05 §4 の 91表に分類） | 合格（一貫） |

---

## 2. 件数

| 項目 | 判定 | 根拠 |
|---|---|---|
| 2-a 05 の表（47表：A30・B17）の件数と本文の記載 | **合格** | 05 §3 の区分A表は 30 行、区分B表は 17 行。本文「30表」「17表」「47表」「138表→47表」と一致。区分C（§4）は 91 表 |
| 2-b 05 の表名が DDL の create table（rename後）に実在するか | **合格**（条件付き） | DDL の create table は 138 件（重複 0）。うち `escalations`・`escalation_events` は、DDL 2843・2845 行の `alter table ... rename to` により `quality_review_cases`・`quality_review_events` に改名（2847 行で列 `escalation_id`→`case_id`）。改名後は、05・11 の 138 表名と DDL の 138 表が一致 |
| 2-c 11 の A30・B17・C91（合計138）と 05 の一致 | **合格** | 11 §2 の A・B・C の名簿を 05 §3・§4 と突き合わせ：完全一致。11 の合計 138 は重複 0。30＋17＋91＝138 |
| 2-d 06 の RPC 28件（H19・J6・I3）の件数・番号の連続・重複 | **合格** | 06 の表は 28 行。番号は 1〜28 の連続。RPC 名の重複 0。区分の内訳は H 19（1〜19）、J 6（20〜25）、I 3（26〜28）。注記：DDL に function 本体があるのは 5 件（create_post_attempt・execute_erasure・store_content・erasure_apply・collect_blob_ids）。残り 23 件は、06 が根拠とする `検証\v64RPC全体設計\01〜03` に同名で存在（06 §5 の「23件は同名」と一致）。`submit_reply` は v64 では `submit_for_inspection` |

---

## 3. 参照切れ

| 項目 | 判定 | 根拠 |
|---|---|---|
| 3-a 01〜11 が引用するフォルダ・ファイル | **不合格**（1件） | 大半は実在を確認（`検証\T01〜T14`、`検証\v63セキュリティ修正案\01〜08`（8件）、`検証\v64作成前のセキュリティ整理\01〜08`（8件）、`検証\v64削除の二者承認設計\01〜08`（8件）、`検証\投稿方式の調査\01〜08`（8件）、`検証\v64RPC全体設計\01〜03`、`検証\初期リリース再設計\01〜11`（11件）、`移行仕様\02・08・11・12・20・21・25・29・33`、`検証\v64メタデータ保護方針\02`、`検証\期待値更新版v63\`）。**不合格**：10 の根拠資料「`検証\v63対応-期待値更新と検証計画\01〜11`」は、実在は 01〜08 の 8 件（09〜11 は存在しない）（10 の 5 行目） |
| 3-b DDL の行番号（61・108〜131・171・2421・2445・2467・2472〜2474・3556〜3627・3721・3590） | **合格** | 61：`create type draft_status`（8値）。108〜131：`stale_review`・`posted`・`awaiting_fact_check`・`awaiting_executive`・`escalated`・`closed_no_reply` の追加、131：`escalated`→`quality_review` の改名。171：`set check_function_bodies = off`。2421：`create table post_attempts`。2445：`create table post_attempt_events`。2467：`post_attempt_state` の state の check。2472・2474：`ux_post_open`・`ux_post_initial`。3556〜3627：capabilities・role_capabilities の insert と削除。3590：draft_transitions の insert。3721：select_reply_candidate の capability |
| 3-c 01〜11 の「移行仕様」の件数・章・行 | **不合格**（1件）・他は合格 | 01 §2「移行仕様 **49ファイル**」：実数は **47 ファイル**（49 は、サブフォルダ `原文`・`現行スキル出力-受領` を含む数）。02〜43（欠番 01）、枝番（02b・09b・09c・16a・16b）は実在。01 §2 の「統合版v6.3：5,465行」は一致（wc） |
| 3-d 01 の「検証\実行記録\ 36ディレクトリ（run-1〜run-37 の範囲）」 | **不合格**（軽微） | ディレクトリは 36 件で一致。範囲は **run-2〜run-37**（run-1 は存在しない） |
| 3-e 01 の「設計案 約12」「準備1〜5」「評価データ 15」「追加仕様 258行」 | **不合格**（軽微）／他は合格 | 設計案・最終設計の実数は **14**（設計案v2〜v5 の md 4＋DDL 4、最終設計v5.1 の md 1＋DDL 5）。「約12」は範囲外。評価データ 15（合格）、追加仕様 258行（合格）、準備1〜5（合格）、旧版 DDL 9（`DDL案-旧版\` の 9 件、合格） |
| 3-f 01 の SHA-256 先頭（移行仕様\原文\） | **合格**（先頭のみ） | `5348f787`・`57b7d204` が一致。末尾（`…ac4f03`・`…d479`）は未照合 |
| 3-g 01 の「T01〜T12：判定系211件」「T13・T14の新規122件」・「検証用DB（C:\Users\info\pgverify\）」 | **確認不能** | 試験件数・DB の存在を、本検査では数えていない（DB 接続禁止のため、DB 側は確認しない） |
| 3-h 08 の「資料16の3章」「移行仕様/11（重大案件7区分）」「移行仕様/12」「検証\v64RPC全体設計\09（A1）」 | **合格**（存在と章）／**確認不能**（A1 の中身） | `移行仕様\16` に §3（ver21固有規定の対応づけ）あり。`移行仕様\11`・`12`・`検証\v64RPC全体設計\09` は実在。09 の「A1」の内容は未照合 |
| 3-i 03 の「移行仕様/29（S-01〜S-11）」 | **合格**（存在） | 29 に S-01〜S-11 の 11 画面がある。注記は 7-a |
| 3-j 成果物名 01_既存資産調査.md … 11_既存設計からの流用・廃止一覧.md | **合格** | 新フォルダに 01〜11 の 11 ファイルが、指定の名称で揃っている |
| 3-k 成果物 12・13・14 | **確認不能**（12・14 は未作成） | 12（レビュー）・14（全体報告）は、依頼どおり未作成（12 はレビュー担当、14 は後で作成）。13 は本ファイル |

---

## 4. 既存設計との不整合

| 項目 | 判定 | 根拠 |
|---|---|---|
| 4-a 03 の状態名（未対応・作成中・確認待ち・承認済み・投稿済み・保留）と 04 の対応（draft_status の値） | **合格** | 03 の 6 語は画面の表示名（enum ではない）。04 §2 がこれを DDL の値に対応づけている。04 の 11 値（drafted・inspecting・needs_fix・awaiting_approval・approved・rejected・needs_human・needs_recheck・posted・stale_review・quality_review）は、すべて DDL の enum（61 行の 8 値、108・110・131 行の追加・改名）に存在 |
| 4-b generating・hold が『新設』と明記されているか | **合格**（注記あり） | 04 冒頭・§2・§5、05 §5 で「新設（generating・hold）」と明記。DDL の draft_status には generating も hold も無い（grep 0件。hold は decision_kind の値 79 行のみ）。注記：06 の row 6・22 は「生成中」の状態を使うが、新設の注記がない |
| 4-c 04 の遷移表と DDL の draft_transitions の整合 | **不合格**（5件） | (a) **T9「approved → drafted」（承認の失効）**：04 にあるが、DDL に無い（`'approved','drafted'` 0件。approved からは needs_recheck・posted・stale_review・closed_no_reply のみ）。(b) **T8・§2「rejected → drafted」**：DDL は rejected → inspecting のみ（3543 行）。(c) **T11「approved → posted」の実行者**：04 は「投稿者」（人）、DDL は `{system}`（3552 行）。(d) **T7「承認」の実行者**：04 は「品質責任者」のみ、DDL は `{quality_lead,admin}`（3541 行）で管理者を許可。承認は approvals のトリガーで approve_reply_quality を要求するため実害は限定的だが、遷移表と 04 は一致しない。(e) **T2「保留 → drafted」の実行者**：04 は「システム（規則・AI）／品質責任者」、DDL は `{quality_lead}` のみ（3599 行を 3641 行で上書き） |
| 4-d 04 の T12・T6・T13・T14 | **合格**（一部注記） | T12（approved → needs_recheck、system）は 3544・3663 行で一致。T6（drafted → inspecting → awaiting_approval）は 3535・3537 行で一致。T13（任意 → 保留）・T14（任意 → stale_review）は、DDL では遷移元を限定（例：quality_review は drafted・inspecting・needs_fix・awaiting_approval・awaiting_fact_check から）。「任意」の定義により判定が変わるため、注記とする |

---

## 5. 役割と能力

| 項目 | 判定 | 根拠 |
|---|---|---|
| 5-a 07 の役割×能力表と DDL の role_capabilities | **不合格**（軽微：記載漏れ） | 主要な能力は一致（admin＝統括管理者、quality_lead＝品質責任者、operator＝運用担当者・店舗担当者）。ただし 07 の operator 行に、DDL の operator の能力（3573 行：request_fact_check・incident_open、3621 行：raise_quality_review・set_availability_self）が無い（4 件の記載漏れ） |
| 5-b 削除：approve_reply_executive・raise_escalation・resolve_escalation の削除 | **合格** | 3603 行（role_capabilities の delete）と 3605 行（capabilities の delete）で、approve_reply_executive・raise_escalation・resolve_escalation が削除される。対象の行（operator・quality_lead・admin の raise_escalation、admin の resolve_escalation・approve_reply_executive）は、3571〜3586 行の insert から、削除後に残らない。注記：3603 行は clear_fact_check の行も削除するが、3620〜3623 行で quality_lead に再付与される |
| 5-c 付与：select_reply_candidate | **合格** | 3721 行（capabilities の insert）・3723 行（role_capabilities）で、operator と quality_lead に付与。admin には付与されていない（`'admin','select_reply_candidate'` 0件） |
| 5-d admin が approve_reply_quality を持たない | **合格** | 3580〜3586 行の admin の insert に approve_reply_quality は無い（grep 0件）。07 の記載と一致 |
| 5-e quality_lead が classify_lower を持つ | **合格** | 3576 行 `('quality_lead','classify_lower')` |

---

## 6. 算術

| 項目 | 判定 | 根拠（再計算） |
|---|---|---|
| 6-a 08 の費用（単価×トークン×件数） | **不合格**（丸め由来の差・軽微） | 単価（100万トークン当たり）：Sonnet 入力2・出力10、Haiku 入力0.10・出力0.50。1件の検査＋分類は、Sonnet：5,500×2＋1,300×10＝0.024、Haiku：0.0012。**合格**：Sonnet 500件 $12（1,800円）、2,000件 $48（7,200円）。Haiku 500件 $0.6（90円）、2,000件 $2.4（360円）。生成（仮の単価）1.5回分：7,500×2＋2,250×10＝0.0375。**差異**：2,000件の生成は、再計算 $75.0（記載 $76）。合計は、再計算 500件 $30.75（記載 $31）、2,000件 $123（記載 $124、円換算 18,450円→記載 18,600円）。記載の 76・124 は 0.038 に丸めた値による |
| 6-b 10 の工数表（行の低・高の合計、期間） | **不合格**（1件） | 中（記載）の合計 275：再計算 275。低（記載 205）：再計算 205。**高（記載 390）：再計算 391（差 1）**。期間：275÷20＝13.75≈14か月（記載 約14）、205÷20≈10.3、391÷20≈19.6（記載 10〜20か月）。2名：275÷40×1.15≈7.9、205÷40×1.15≈5.9、391÷40×1.15≈11.2（記載 7〜8・6〜11か月）。I2 の 76 人日÷28件＝2.7（記載の単価 2〜3人日と一致）。DB・RPC・検証（I1〜I5）＝15＋76＋21＋19＋30＝161（一致）。161÷468 の削減 約66%（一致） |
| 6-c 06 の RPC 内訳と延期の数 | **合格**（概数） | H19＋J6＋I3＝28。23（同名）＋5（統合・新設）＝28。06 §5「延期 約100（132−23−統合8）」は 101 で、概数として一致 |
| 6-d 11・05 の表数 | **合格** | 30＋17＝47、47＋91＝138、138−47＝91 |
| 6-e 09 の試験件数（約54件） | **合格** | 区分ごとの件数：N4・L7・A6・S3・C4・H5・E5・P5・G5・R5 の計 49、X（追加の観点）5。合計 54 |

---

## 7. 資料間の矛盾

| 項目 | 判定 | 根拠 |
|---|---|---|
| 7-a 画面数（03：8画面。ユーザーの候補9画面） | **不合格**（説明不足） | 03 §1 は 8 画面（1〜8）で、10 の A2「8画面」と一致。ユーザーの候補 9 画面は、ファイル上に無いため照合不能（確認不能）。ただし、03 が根拠とする 29 の画面は **S-01〜S-11（11 画面）**。03 がどの 11 画面を 8 画面にまとめたかの対応表がない |
| 7-b RPC数（06：28、01・14、11） | **不合格**（1件） | 06：28、10：28、11：28、07：H19・J6 と一致。**01 §6「RPC（26→28件）」が誤り**。前回は 21 件（初期リリース再設計/02・06、06 §5、01 §5「132→21」）。01 の「26」は誤り |
| 7-c 表数（47） | **合格** | 05・11（A30＋B17）・10（I4「47表」）で一致 |
| 7-d『前回21→28』（06 §5） | **合格** | 06 §5 の 21→28（H16→19、J2→6、I3）の内訳は、初期リリース再設計/02 の 21件（H16・J2・I3）と一致。追加 7 件（record_inspection・claim_inspection_work・claim_classification_work・record_classification・resolve_post_diff・record_review_revision・save_store_rules）も数が合う。01 の「26→28」は 7-b で不合格 |
| 7-e『34→47』（05 §1） | **合格** | 初期リリース再設計/03・06 の「138→34」と、05 の「前回34表→47表」が一致 |
| 7-f 前回の工数（約123人日）と完全版（約468人日） | **合格** | 初期リリース再設計/07 の DB・RPC・検証の合計：完全版 約468、初期 約123（95〜155）。10 の数値と一致（注記：初期リリース再設計/07 の合計行の記載は 470 だが、行の和は 468） |

---

## 8. 既存資料の保全

### 8-a DDL の SHA-256（先頭）
| ファイル | 記載（01〜11 / 指示） | 実測（先頭） | 判定 |
|---|---|---|---|
| 統合版v6-DDL案.sql | b0ee3bfc | b0ee3bfce1f87d16… | **合格** |
| 統合版v6.1-DDL案.sql | 7eaf4e78 | 7eaf4e787d8f6686… | **合格** |
| 統合版v6.2-DDL案.sql | e8a42a82 | e8a42a829b3f9b75… | **合格** |
| 統合版v6.3-DDL案.sql | 441f92d7 | 441f92d7054f6158… | **合格** |

### 8-b 新フォルダ以外の資料の最終更新日時
- 作業開始時刻は不明のため、**変更の有無は判定不能（確認不能）**。参考として、新フォルダ内の最初のファイル（`05_最小DB設計案.md`、11:06:09）と、フォルダ作成時刻（`docs\検証` の更新 11:06:09）を基準にすると、**その後に変更された新フォルダ外のファイルは 0 件**（新フォルダ外の最新の更新は 2026-12-12 10:57）。この基準は推定である。
- 新フォルダ外の総ファイル数：474 件。主な更新日時は次のとおり（最終更新の新しい順）。

| 場所 | 件数 | 最終更新（新しい順） |
|---|---|---|
| `検証\投稿方式の調査\` | 8 | 2026-12-12 10:57 |
| `検証\初期リリース再設計\` | 11 | 2026-12-12 10:40（10 は 03:08、09 は 10:38） |
| `検証\v64RPC全体設計\` | 11 | 2026-12-12 02:34 |
| `検証\v64削除の二者承認設計\` | 8 | 2026-12-12 02:53 |
| `検証\v64作成前のセキュリティ整理\` | 8 | 2026-12-12 01:55 |
| `検証\v64メタデータ保護方針\` | 5 | 2026-12-12 01:55 |
| `検証\v63対応-期待値更新と検証計画\` | 8 | 2026-12-11 22:25 |
| `検証\v63セキュリティ修正案\` | 8 | 2026-12-11 22:46 |
| `検証\期待値更新版v63\`（＋差分.txt） | 12＋1 | 2026-12-11 22:21 |
| `検証\実行記録\` | 248 | 2026-12-11 16:03 |
| `検証` 直下（T01〜T14・Q-・全検証・psqlf 等） | 38 | 2026-12-11 15:58（T14） |
| `移行仕様\` | 53（47 ファイル＋原文・受領の 2 フォルダ、ほか） | 2026-12-11 22:21 |
| `評価データ\` | 15 | 2026-12-11 03:36 |
| `DDL案-旧版\` | 10 | 2026-12-11 13:10 |
| 直下のDDL・md（統合版v6〜v6.3・設計案・最終設計・準備1〜5・調査報告書 ほか） | 約 35 | 2026-12-11 15:52（統合版v6.3-DDL案.sql・修正記録.json）以前 |
| 統合版 DDL（v6・v6.1・v6.2・v6.3）の mtime | — | 2026-12-11 13:07／13:35／14:09／15:52（作業開始の推定時刻より前。変更なし） |

---

## 不合格・確認不能の一覧

### 不合格
| No. | 項目 | 内容 | 重要度 |
|---|---|---|---|
| F-1 | 4-c 04 の遷移表 vs DDL | (a) approved→drafted が DDL に無い。(b) rejected→drafted が無く、DDL は rejected→inspecting。(c) approved→posted の実行者が DDL は system のみ。(d) 承認の実行者に、DDL は admin を許可。(e) 保留解除の実行者が、DDL は quality_lead のみ | 重大（状態遷移の仕様が一致しない） |
| F-2 | 7-b 01 §6 | 「RPC（26→28件）」。前回は 21 件（正しくは 21→28） | 重大（記載の誤り） |
| F-3 | 7-a 03 と 29 | 29 は S-01〜S-11（11 画面）、03 は 8 画面。対応が明示されていない | 中 |
| F-4 | 10 の根拠資料 | 「`検証\v63対応-期待値更新と検証計画\01〜11`」の 09〜11 は存在しない（実在は 01〜08） | 中（参照切れ） |
| F-5 | 6-b 10 の工数表 | 高位の合計 390 に対し、行の和は 391（差 1） | 軽微 |
| F-6 | 3-c 01 §2 | 「移行仕様 49ファイル」。実数は 47 ファイル（49 はフォルダ 2 件を含む） | 軽微 |
| F-7 | 3-e 01 §2 | 「設計案 約12」。実数は 14 | 軽微 |
| F-8 | 3-d 01 §3 | 「run-1〜run-37」。run-1 は存在せず、範囲は run-2〜run-37（36件） | 軽微 |
| F-9 | 5-a 07 の operator 行 | DDL の operator 能力のうち、request_fact_check・incident_open・raise_quality_review・set_availability_self が未記載 | 軽微 |
| F-10 | 6-a 08 の費用 | 2,000件の生成 76（再計算 75）、合計 124（再計算 123・円換算 18,600→18,450）。0.038 への丸め由来 | 軽微 |

### 確認不能
| No. | 項目 | 理由 |
|---|---|---|
| U-1 | 01 §3 の試験件数（T01〜T12 判定系 211件、T13・T14 122件） | 件数を数えていない（ファイル上で照合していない） |
| U-2 | 01 §3 の検証用DB（C:\Users\info\pgverify\、localhost:54329） | DB 接続禁止のため未確認 |
| U-3 | 01 §4 の SHA-256 末尾（…ac4f03、…d479） | 先頭のみ照合 |
| U-4 | 03 §1 のユーザーの候補9画面 | ファイル上に無い（ユーザー指定） |
| U-5 | 09 §5 の「T02・T04〜T12：約190件」 | 未照合 |
| U-6 | 08 の「検証\v64RPC全体設計\09（A1）」の内容 | 中身を照合していない（ファイルの存在のみ確認） |
| U-7 | 成果物 12（レビュー）・14（全体報告） | 未作成（依頼どおり。12 はレビュー、14 は後で作成） |
| U-8 | 新フォルダ外の資料の変更の有無 | 作業開始時刻が不明。11:06:09 を基準とした推定では、変更 0 件 |

---

## 全体判定

**不合格**

- 合格：DDL の構造（create table 138 件、改名 2843〜2847 行、draft_status の値、capabilities・role_capabilities の削除・付与、行番号の参照）、表の件数（47・91・138）、RPC 28 件の内訳と番号、02 の F01〜F31・必須 25／任意 1／延期 5、02 の権限・保存データの語の存在、DDL の SHA-256（4 版、先頭）、新フォルダの成果物名（01〜11）。
- 不合格の主因：(1) 04 の遷移表と DDL の draft_transitions の不一致（5 件。状態遷移の仕様に直接かかるため最優先で確認が必要）、(2) 01 の RPC 数の誤り（26→28）と移行仕様のファイル数の誤り、(3) 03 と 29 の画面数の対応の説明不足、(4) 10 の参照範囲と合計（390 対 391）、(5) 07 の記載漏れ 4 件、(6) 丸めによる軽微な差。
- 確認不能の主な項目：試験件数・DB・SHA-256 の末尾・ユーザー指定の 9 画面・作業開始時刻に基づく変更の有無。
- 次に行うとよい対応：F-1 は 04 の遷移表と DDL のどちらを正とするかを決めてから、両方を揃える。F-2〜F-10 は記載の修正のみ。

---

## 付記：作業の範囲
- 既存ファイルは変更していない。作成したのは本ファイルのみ。
- 作業中に作った一時リスト（scratchpad の中間ファイル）は、検査の後に削除した。
- 本検査は機械的な照合に限る。内容の妥当性（設計として正しいか）、Supabase 固有の挙動、Google の仕様は対象外。
