# 10 Haiku機械検査結果

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3 → v6.4のRPC設計（v6.4は未作成）
- 根拠資料：統合版v6.3-DDL案.sql（DDL）、検証/v64RPC全体設計/01〜08、DDL依存関係と未実装関数の整理.md、検証/v64メタデータ保護方針/02、既存資料（統合版v6・v6.1・v6.2・v6.3-DDL案.sql、検証/T01〜T12、移行仕様/39〜43）
- 作成担当：Haiku（独立の機械検査。設計の内容の評価ではなく、照合の結果のみ）
- 検査方法：読み取り専用。Read・Grep・Glob と、sha256sum・awk・sed・grep・comm・sort・uniq・wc による照合。SQLの実行・DB接続・外部接続なし。既存ファイルは変更していない。
- 判定の表記：合格／不合格／確認不能。機械的に判定できないものは合格としていない。

## 0. 検査で使った数（DDL・文書の実数）

| 対象 | 実数 | 根拠 |
|---|---|---|
| create table | 138（重複0） | DDL 全体の `create table` 行 |
| create view | 14（行は15。v_system_action_gaps が2行：4018行・4978行） | DDL 3882〜4978行 |
| create function（名前） | 130（行は131。business_minutes が2署名：1027行・1040行） | DDL 176〜5276行 |
| returns trigger の関数 | 62 | DDL |
| 非トリガー関数 | 68（= 130 − 62） | DDL |
| create trigger | 67 | DDL |
| RLS の制限的ポリシー（p_gate_restrict） | 137（5311〜5447行） | DDL |
| capabilities の insert コード | 40（うち 3件は 3605行で削除） | DDL 3556〜3721行 |

## 1. RPC一覧（01）の件数 ― 判定：合格

- 表の RPC 行：134（重複0。RPC名は134種類）
- 主体別：H 67／J 30／I 24／R 12／S 1（合計134）。本文の H67・J30・I24・R12・S1 と一致。
- 状態別：既存 22（既存 16＋既存（部分） 6）／未 87（未 86＋未（トリガーあり） 1）／新規 18（新規 17＋新規（要否は判定保留） 1）／要定義 7。合計 134。本文の「既存22・未87・新規18・要定義7」と一致。
- グループ別（節見出しの件数と、節内の行数）：A 4＝4、B 17＝17、C 5＝5、D 7＝7、E 3＝3、F 4＝4、G 7＝7、H 18＝18、I 21＝21、J 6＝6、K 12＝12、L 6＝6、M 11＝11、N 1＝1、R 12＝12。合計134。
- 注：`[a-z_]+` の正規表現だけでは migrate_notifications_v63 が漏れる（数字を含むため）。上の数はすべて数字を含めて数え直した値。

## 2. 件数・数値の食い違い（01・03・08 を含む 01〜08） ― 判定：不合格

照合した数：134・67・30・24・12・138・139・68・62・14、ほか 126・137・13・22・87・18・7。

| 数値 | 出典（行） | 判定 |
|---|---|---|
| 134 | 01:22、08:47 | 合格 |
| H 67 | 01:23、04:22、07:16、03（H行67） | 合格 |
| J 30 | 01:23、04:16、07:16、03（J行30） | 合格 |
| I 24 | 01:23、07:16、03（I行24） | 合格 |
| R 12 | 01:23、06:9、07:16、03（R行12） | 合格 |
| S 1 | 01:23、07:16、03（S行1） | 合格 |
| 138 | 02:104、01:5、01:16、08:22 | 合格（DDLの create table 138） |
| 139 | 08:22（138→139。ai_work_queue の新設） | 合格 |
| 68 | 02:9、02:82、01:5 | 合格（DDLの非トリガー関数 68） |
| 62 | 02:92、01:5 | 合格（DDLの returns trigger 62） |
| 14 | 02:84、01:5 | 合格（DDLの create view 14） |
| 126・12 | 02:105・02:106 | 合格（138 − 12 = 126） |
| 137 | 04:21、05:12 | 合格（DDLの p_gate_restrict 137） |
| 13（C区分の表） | 08:14、02 のC行 13 | 合格（meta-02 の区分 C 13表とも一致） |
| 22・87・18・7 | 08:47 | 合格 |
| **exec_*（13）** | **02:261** | **不合格**：01（I区分の exec_* は17行）・03（exec_ で始まる行 17）と食い違う。正しくは 17 |

## 3. RPC名と DDL の照合（既存・新規・未） ― 判定：合格

- 「既存」「既存（部分）」の 22 件は、すべて DDL に `create or replace function` として実在（22／22）。
  - 既存：create_post_attempt・rollback_rule・declare_operational・set_client_production_mode・erasure_apply・collect_blob_ids・store_content・record_system_action・migrate_notifications_v63・recovery_close_gate・recovery_check_journal・recovery_verify_journal・recovery_reapply_entry・recovery_finish_reapply・recovery_open_gate・recovery_log（16）
  - 既存（部分）：begin_ai_call・finalize_regression_run・apply_rule_version・record_journal_receipt・execute_erasure・open_incident（6）
- 「新規」「未」（105件）の名前と、DDL の function 名・table 名との衝突：0件。
- DDL の recovery_* は 8（recovery_guard・recovery_log・recovery_close_gate・recovery_check_journal・recovery_verify_journal・recovery_reapply_entry・recovery_finish_reapply・recovery_open_gate）。recovery_guard は内部関数で、01 には RPC として載らない。01 の R 行のうち、新規は recovery_status・recovery_list_receipts・recovery_audit_tail・recovery_backup_status・recovery_erasure_summary の 5件（DDL になし）。

## 4. 03 の仕様表 ― 判定：（a）合格、（b）合格、（c）合格、（d）確認不能

- （a）列：03 の RPC 行は134行。各行は11列（RPC・主体・能力・顧客の確認・読み取り・書き込み・ゲート閉鎖・入力検証・戻り値・監査・失敗時）で、空欄は0件。
- （b）J の顧客の確認：drv 27、none 3（verify_dataset_integrity 124行・verify_audit_chain 197行・verify_system_action_coverage 198行）。drv・none 以外は0件。
- （c）H の顧客の確認：obj 53、adm 9、self 2（set_availability・end_availability）、none 3（manage_rule_source 125行・create_prompt_version 149行・declare_operational 155行）。obj・self・adm・none 以外は0件。
- （d）引数で顧客IDを取る J がないか：**確認不能**。03 に引数の列はなく、RPC の本体も DDL にないため、機械的に判定できない（03 の 0章の記述「引数に顧客IDを取らない」は記述上の約束にとどまる）。

## 5. 03 の「読み取り」「書き込み」の表名 ― 判定：確認不能（列挙された名前は合格。等・他・追記専用表・多数の部分は判定不能）

- 03 の読み取り・書き込みの列挙名（重複除く）：129が DDL の create table に実在（合格）。
- ビュー（列挙名）：v_approval_queue（193行）・v_quality_review_queue（193行）・v_system_action_gaps（198行）・v_retention_due（168行。括弧内）。いずれも DDL の create view に実在。
- 関数（列挙名）：lead_coverage_level（193・196行）。DDL の function に実在。
- ai_work_queue：DDL の create table にはない。03 の 41行は「ai_work_queue（新設案）」と明記。ただし他の 11 行（claim_generation_work・record_generation 等）では注記なしで使う。判定基準（138表または ai_work_queue）では許容。
- 列挙されていない箇所（判定不能）：130行 policy_settings 他、132行 admin_request_events 他、168行 reviews 等、174行 多数（保管庫の参照元）、192行 reply_versions 等、193行 backup_attestations 等、197行 追記専用表。

## 6. 02 の関数・トリガー・ビューの網羅 ― 判定：合格

- 非トリガー関数：DDL 68 と 02 §1 の表（11〜80行）の関数名 68 は完全一致。未割当0、余分0。
- トリガー関数：DDL の returns trigger は 62（02 の 92行の 62 と一致）。
- ビュー：DDL の distinct 14（v_system_action_gaps は2行だが1件）。02 §2（90行）の14件と完全一致。
- 参考：check_* のトリガー関数は 35（02 の 97行「約35」と一致）。

## 7. 「RPCがない表12」 ― 判定：合格

- 03 の書き込み列から計算した、どの RPC も書かない DDL 表：approval_invalidations・capabilities・case_category_defs・checker_versions・draft_transitions・industries・issue_tags・legal_review_items・prompt_templates・role_capabilities・row_history・vault_registry（12件）。
- 02 の 106行の12件と完全一致。
- 03 の書き込みに現れる DDL 表は126件（02 の 105行の126と一致）。03 の書き込みで DDL にない名前は ai_work_queue の1件。

## 8. 能力（capability）― 判定：不合格

- DDL の capabilities の insert コードは40件（3556〜3569行、3607〜3616行、3618行、3721行）。3605行の `delete from capabilities where code in ('approve_reply_executive','resolve_escalation','raise_escalation')` で3件を削除。有効な DDL のコードは37件。
- 03 の能力列の具体的なコードは36種。
  - 有効な DDL のコードに存在：33件。
  - **DDL に存在しない（削除済み）3件：approve_reply_executive（03の62行：approve_reply の能力「approve_reply_quality／approve_reply_executive」）、raise_escalation（03の76行）、resolve_escalation（03の77行）**。いずれも「要定義」の注記がなく、03 の仕様と DDL が食い違う。
- 03 の能力列の「（要定義）」注記：
  - コードなしで要定義（DDLに存在しない）：manage_client（157行）・manage_store_fact（158行）・manage_business_hours（159行）・manage_gbp_location（160行）。03 の7行目の記述と一致。
  - コードはDDLに存在するのに要定義と注記：import_review（33行、generate_reply）・record_review_revision（34行、edit_reply）・confirm_review_body（35行、quality_review_handle）・link_review_external_ref（36行、edit_reply）・judge_post_diff（99行、approve_reply_quality 等）・manage_rule_source（125行、rule_draft）・create_prompt_version（149行、admin_request）・update_external_task（175行、erasure_execute）・add_followup_task（186行、incident_manage）の9行。03 の7行目「（要定義）は、DDLに存在しない」と矛盾する。
- 01 と 03 の不一致：sync_gbp_state は 01 の200行で「要定義」、03 の201行では能力「（ジョブ）」。
- 参考：有効な DDL のコードのうち、03 のどの行でも使われていないもの：ai_service_manage・candidate_view・legal_review_record・staff_manage（4件）。

## 9. 参照（行番号・節番号・他資料）の実在 ― 判定：不合格（capabilities の行範囲）

| 参照（出典） | 実際の値 | 判定 |
|---|---|---|
| app_gate 5144行〜（05 の5行） | 5144行は節の見出しコメント。`create table app_gate` は 5145行 | 合格（注記：ずれ +1） |
| p_gate_restrict 5311〜5447行（05 の5行） | 先頭5311行・末尾5447行、計137件 | 合格 |
| recovery_* 5170〜5290行付近（06 の5行） | recovery_guard 5172行〜recovery_open_gate 5276行（〜5289行） | 合格（付近） |
| capabilities・role_capabilities 3556〜3627行（03 の5行） | capabilities の insert は 3556〜3569行・3607〜3616行・3618行・3721行。3620〜3627行は role_capabilities の insert。3721行は範囲外 | **不合格**（端がずれ：3627行は role_capabilities。capabilities の後続の挿入 3721行を含まない） |
| DDL依存関係と未実装関数の整理 3章（02 の101行） | 3章は「未実装・未記述の関数の実装内容」（DDL依存関係…md の56行） | 合格 |
| 検証/v64メタデータ保護方針/01〜05 | 01〜05 の5件が存在 | 合格 |
| 検証/v64作成前のセキュリティ整理/01〜08（01・04・06・08） | 01〜08 の8件が存在 | 合格 |
| 検証/v63セキュリティ修正案/02・03・05（04・07） | 01〜08 の8件が存在 | 合格 |
| 01の0章3（04・03） | 01 の「0. 設計の原則」の3番（作業キュー方式） | 合格 |
| 前回指摘の識別子（S22・S13・S11・S16・S18・C1・C2・S8・R4・S1・H1・D2・M8） | 各資料に出現（S22 10件、S13 10件、S11 7件、S16 8件、S18 3件、C1 5件、C2 4件、S8 9件、R4 16件、S1 16件、H1 8件、D2 3件、M8 1件）。対応先の内容の一致は未確認 | 確認不能（出現は確認。内容は判定不能） |

## 10. 既存資料の保全 ― 判定：SHA-256 は合格。変更の有無は確認不能

- SHA-256（全文）
  - 統合版v6-DDL案.sql：b0ee3bfce1f87d1649e4c4fec0bc7295dc0c2adf2a8e347d7b2c114c01539449（先頭 b0ee3bfc：一致）
  - 統合版v6.1-DDL案.sql：7eaf4e787d8f6686f82cd9a064ded0a4f2b3a10bf490c08af18ae6afd48df64f（先頭 7eaf4e78：一致）
  - 統合版v6.2-DDL案.sql：e8a42a829b3f9b758c22427521a19c07c3345dde196ab3ba2a4535b86d549971（先頭 e8a42a82：一致）
  - 統合版v6.3-DDL案.sql：441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99（先頭 441f92d7：一致）
- 検証/T01〜T12 原本の最終更新日時（ls の値。年は2026）：
  - T01-準備データ.sql：12-11 13:24／T02-RLSと権限.sql：12-11 13:27／T03-準備（返信の流れの架空データ）.sql：12-11 13:24／T04-構造と制約.sql：12-11 13:26／T05-返信の流れ（候補・選択・承認・失効・投稿）.sql：12-11 13:34／T06-削除処理・匿名化・本文なしの確認.sql：12-11 13:39／T07-顧客の分離（複合外部キー）.sql：12-11 13:39／T08-スタッフ・担当割当の顧客分離.sql：12-11 14:06／T09-関数の実行権限と間接的な迂回.sql：12-11 14:09／T10-顧客間の情報漏えいの走査.sql：12-11 14:10／T11-権限昇格と能力ベースの判定.sql：12-11 14:09／T12-システム処理の記録と監査ログ.sql：12-11 14:09
- 移行仕様/39〜43 の最終更新日時：39-v6.3の修正内容と検証結果.md 12-11 21:54／40-T01〜T12の期待値更新版（v6.3）・変更理由・判定保留.md 12-11 22:08／41-service_roleの読み取りの実動作検証計画（未実施）.md 12-11 22:21／42-AIによる独立確認の結果（Haikuの機械検査・Opusの独立レビュー）.md 12-11 22:21／43-期待値更新版とservice_role検証計画の作業結果報告.md 12-11 22:08
- 変更の有無：確認不能（本検査の作業開始時刻が不明のため）。参考として、すべての最終更新は 2026-12-11 以前で、01〜08 の作成（2026-12-12 02:04〜02:11）より前。

## 11. 新フォルダのファイル番号 ― 判定：合格

- 検証/v64RPC全体設計/ の番号：01〜08 の8件。欠落なし、重複なし。
- 09（レビュー）は未作成。10（本ファイル）を作成。11 は後で作成。

## 12. 不合格・確認不能の一覧

| # | 区分 | 項目 | 根拠（ファイル・行） | 内容 |
|---|---|---|---|---|
| 1 | 不合格 | 2 | 02:261 | exec_*（13）→ 正しくは17（01・03 と一致しない） |
| 2 | 不合格 | 8 | 03:62・76・77 | 削除済みの能力（approve_reply_executive・raise_escalation・resolve_escalation）を、要定義の注記なしで使用 |
| 3 | 不合格 | 8 | 03:7・33〜36・99・125・149・175・186 | 「要定義はDDLに存在しない」の記述と、DDLに存在するコードに要定義を付けた9行が矛盾 |
| 4 | 不合格 | 8 | 01:200・03:201 | sync_gbp_state：01 は要定義、03 は（ジョブ） |
| 5 | 不合格 | 9 | 03:5 | capabilities の行範囲「3556〜3627」：3627行は role_capabilities、3721行の capabilities を含まない |
| 6 | 確認不能 | 4 (d) | 03 全体 | 引数で顧客IDを取るJの有無は、03 に引数の列がなく、RPC本体もないため判定不能 |
| 7 | 確認不能 | 5 | 03:130・132・168・174・192・193・197 | 「等」「他」「多数」「追記専用表」で表名が列挙されず、照合できない |
| 8 | 確認不能 | 9 | 前回指摘の識別子 | 出現は確認したが、対応先の内容は未確認 |
| 9 | 確認不能 | 10 | T01〜T12・39〜43 の日時 | 作業開始時刻が不明のため、変更の有無は判定不能（日時は上記のとおり） |

## 13. 全体判定

**不合格**（不合格5件・確認不能4件）

- 合格：1（件数）、3（既存22の実在・名前の衝突0）、6（非トリガー関数68・トリガー関数62・ビュー14）、7（表12）、11（番号）、10（SHA-256 の4件）、4（a）〜（c）、9（大半の参照）。
- 修正が必要な点：(1) 02:261 の exec_*（13）→17。(2) 03 の能力：削除済みの3コードの扱い、要定義の注記の整理（03:7の記述と9行の矛盾）、01:200 と 03:201 の不一致。(3) 03:5 の capabilities の行範囲。
- 確認不能の解消には、RPC本体（DDLまたは v6.4 の仕様）、03 への引数の列の追加、03 の「等」「他」の表名の列挙、既存資料の変更記録（作業開始時刻を含む）が必要。

## 14. 検査手順上の注記

- 検査中、読み取り専用の範囲を超えるコマンド（ファイルへの書き出しを含むもの）を3回試み、権限の拒否で止まった。作成されたファイルはない（検証フォルダ内の `.x`、/tmp、ホーム直下、ルート直下のいずれにも残っていないことを確認済み）。
- 本ファイル以外のファイルは作成・変更していない。
