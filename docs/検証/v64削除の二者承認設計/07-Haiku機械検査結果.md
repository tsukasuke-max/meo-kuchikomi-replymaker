# 07 Haiku機械検査結果（削除の二者承認設計 01〜05）

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3→v6.4の設計（v6.4は未作成。DDL・既存ファイルは変更していない）
- 根拠資料：検証/v64削除の二者承認設計/01〜05、統合版v6.3-DDL案.sql（5465行）、docs/統合版v6〜v6.3-DDL案.sql、検証/v64RPC全体設計/08・09・11、移行仕様/36〜43
- 作成担当：Haiku
- 検査方法：Read・Grep・Glob と、sha256sum・grep・sed・wc・sort・uniq・ls 等の読み取りコマンドのみ。SQL実行・DB接続・外部接続・既存ファイルの変更は行っていない。構文の正しさは判定していない（静的な文字列照合のみ）。

## 0. 結果一覧

| # | 検査項目 | 判定 |
|---|---|---|
| 1 | 能力（表と DDL の一致、DDL での削除・変更、権限追加の提案） | 不合格（一部） |
| 2 | DDL 行番号・内容の引用 | 合格 |
| 3 | default auth.uid() の数、実行者列の定義、system_action_log の値 | 不合格（一部） |
| 4 | 提案名と DDL 既存名との衝突 | 合格 |
| 5 | R・J・S の番号、章番号、参照先の実在 | 合格 |
| 6 | 05 の判断事項と、01〜04 の参照内容の一致 | 不合格 |
| 7 | 既存資料の保全（SHA-256・最終更新日時） | 確認不能（SHA-256 は合格。最終更新の変更有無は判定不能） |
| 8 | 新フォルダのファイル番号の欠落・重複 | 合格 |

## 1. 能力

### 1-a 能力の表と DDL の一致：合格

| 能力 | 01 の表 | DDL の挿入文（capabilities 3556〜3570行、role_capabilities 3571〜3586行） | 一致 |
|---|---|---|---|
| erasure_intake | quality_lead・admin | quality_lead（3579行）、admin（3585行） | 一致 |
| erasure_approve | admin のみ | admin（3585行）のみ | 一致 |
| erasure_execute | admin のみ | admin（3585行）のみ | 一致 |

- 能力コードは capabilities に 3568行で挿入されている（3 件とも）。

### 1-b DDL での削除・変更：合格（削除権限系に限る）

- capabilities・role_capabilities への delete・update は、3603行（role_capabilities：approve_reply_executive・resolve_escalation・raise_escalation・clear_fact_check）と、3605行（capabilities：approve_reply_executive・resolve_escalation・raise_escalation）の 2 文のみ。erasure_* は対象外。
- 参考：clear_fact_check は 3603行で削除されたが、3618行（capabilities）と 3620〜3627行（role_capabilities の再挿入）で戻されている。

### 1-c 権限の追加の提案：不合格

- 01〜05 の「新設」「付与」「追加」を全件確認した。既定案・確定事項では「権限を追加していない」と明記されている（01 の 7行・14行、05 の 7行・29行）。
- 一方、05 の J1 の選択肢 (c) に「第2承認者に管理者以外（品質責任者）を認める（能力の新設・付与が必要＝勝手に追加しない）」と記載されている（05 の 12行）。
- 05 の J10 の選択肢 (b) に「権限の追加に当たるため、勝手に決めない」と記載されている（05 の 21行）。
- 判定：権限追加は、既定案としては提案されていない。ただし、選択肢として追加の提案が含まれるため、機械的には合格にしない。

## 2. DDL 行番号・内容の引用：合格

| 引用（文書・行） | 引用内容 | DDL の実際 | 判定 |
|---|---|---|---|
| 能力 3556〜3586行（01） | 能力・役割の挿入 | capabilities の挿入は 3556行、role_capabilities の挿入は 3571〜3586行 | 合格 |
| erasure_requests 2208行（01・02・03） | 表の定義 | create table 2208行（requested_by は 2215行） | 合格 |
| erasure_request_events 2223行（01・02） | 表の定義 | create table 2223行（status 2226行、actor 2227行） | 合格 |
| erasure_ledger 2230行（02・03） | 表の定義 | create table 2230行（executed_by は 2232行。後述の 3-b を参照） | 合格（行番号） |
| execute_erasure 1570行付近（01・02・03） | 関数の定義 | create or replace function 1570行。has_cap('erasure_execute') は 1575行。actor <> auth.uid() の確認は 1577行 | 合格 |
| 期限到来の注記 2596〜2599行（01） | 顧客の注記・期限到来の注記 | 2596〜2597行：顧客からの要請の注記。2598〜2599行：期限到来（origin='retention'）の注記（承認＝管理者1名、実行＝ジョブ） | 合格 |
| system_action_log 3292行（02） | 表の定義 | create table 3292行。actor_kind 3295行、caused_by_actor 3298行 | 合格 |
| current_actor_kind 672行（02・05） | 関数の定義 | create or replace function 672行（app.actor の GUC を参照） | 合格 |
| incident_events の actor_kind 1150〜1154行（02） | 関数本文の挿入 | 1150行（人の操作）、1154行（システム）。actor_kind 列の追加は 3513行（alter table 3511行） | 合格（列の追加行は 3513行を併記） |
| check_admin_request_event 1132行付近（02） | has_cap('admin_request') の確認 | 関数 1128行、has_cap は 1132行 | 合格 |
| check_admin_floor（01） | 運用開始後の下限（管理者2名以上、品質責任者2名以上、主管理者1名） | 関数 784行、トリガー trg_admin_floor は 3788行（constraint trigger）。下限の内容は 784〜792行で一致 | 合格（行番号は引用されていないため、実際の値を併記） |

## 3. default auth.uid() ・実行者の列・system_action_log：不合格（一部）

### 3-a 件数：合格
- `default auth.uid()` は 58 回出現（58 行）。文書の「58箇所」と一致。

### 3-b 実行者の列の not null：不合格

| 列 | 作成時の定義 | 後の変更 | 現行 | 文書の記述 | 判定 |
|---|---|---|---|---|---|
| erasure_request_events.actor | `uuid not null default auth.uid()`（2227行） | 変更なし（3511行の alter は incident_events のもの） | not null | 02 の I1 で「not null」と記載 | 合格 |
| erasure_ledger.executed_by | `uuid not null`（2232行） | **alter column executed_by drop not null（5057行）** | **null 可** | 02 の I1、03 の 1.3 で「not null」と記載 | **不合格**（現行と不一致） |

- 02 の I1 と 03 の 1.3 は、DDL 5057行による変更を反映していない。これは、「実行者の列が not null で記録できない」という 02 の記述の根拠を弱める。
- 参考（01〜05 では not null と記載していない）：erasure_requests.requested_by は 2215行で `not null default auth.uid()` だが、2593行で `alter column requested_by drop not null`（2592行の alter table erasure_requests）により null 可になっている。02 の 6章の「申請者の記録」は、この列に依存している。

### 3-c system_action_log：合格
- actor_kind の check 値：`'system_trigger','scheduled_job','human_caused_system'`（3295行）。
- client_id：`uuid not null references clients(id)`（3294行）。
- caused_by_actor：`uuid references staff(id)`（3298行）。null 可（コメントでは「ジョブ・自動起動のときは null」）。

## 4. 提案名と DDL の既存名との衝突：合格

| 提案名 | DDL での検索結果 |
|---|---|
| approve_erasure・reject_erasure・create_erasure_request・revoke_erasure_approval・withdraw_erasure_request・get_erasure_trace・run_approved_erasures・erasure_request_state | 0 件（衝突なし） |
| approval_slot・request_revision・supersedes_request_id・request_fingerprint・revokes_event_id・auth_assurance・technical_role・actor_staff_id・system_actor・actor_role_snapshot | 0 件（衝突なし） |
| fingerprint | 2 件。review_dedup_keys（2607行以降）の列 `fingerprint`（2609行）のみ。別の表のため衝突なし |
| actor_kind | 27 件。incident_events（1150・3513行）と system_action_log（3295行）で使用。値域は、system_action_log が 3 種、incident_events が human／system の 2 種。02 の提案（human／system）は incident_events に合わせている。値域の統一は未決（注記） |
| reason_code | 68 件。quality_review_cases 等で使用。erasure_request_events には列がない（note 列に is_reason_code の check が 3477行） |

- 注記：既存の erasure 関数として prepare_erasure（5090行）・erasure_apply（5119行）・record_journal_receipt（5104行）があり、03 はこれらの統合・変更を提案している。名前の衝突ではない。

## 5. 01〜05 の間の番号・参照：合格

- 規則 R1〜R12：01 の 31〜42行で定義（欠落・重複なし）。03・04 の参照（R1〜R5）は定義内。
- 判断事項 J1〜J15：05 の 12〜26行で定義（欠落・重複なし）。
- シナリオ S1〜S22：04 の 23〜44行で定義（欠落・重複なし）。04 の 47行の「S1〜S22」と一致。
- 見出しの章番号：01（1〜6）、02（1〜7）、03（1〜6。1.1〜1.3 を含む）、04（1〜3）、05（1〜3）。すべて連番。
- 章参照の実在：01 の 5章・6章、02 の 2章・5章・6章、03 の 6章、いずれも存在する。02 の I4（03・04 から参照）も存在する。
- 注記：例示の「03の5章」は、01〜05 のどこにも現れない（実在しない参照は見つからなかった）。
- 注記：参照先の内容の一致は 6 で扱う。

## 6. 05 の判断事項と、01〜04 の参照内容の一致：不合格

| 参照箇所 | 参照の内容 | 05 の該当項目 | 判定 |
|---|---|---|---|
| 01 の 17行「05 の J1」 | 実行する管理者が第2承認者に置き換わり、実行はシステムが行う（既存仕様の変更として報告） | J1 は「申請者が管理者の場合、管理者3名が必要」。この内容は 05 のどの項目にもない | **不合格** |
| 01 の 26行「05 の J7」 | person_ref の整備 | J7 | 合格 |
| 01 の 74行「05 J2」 | retention の承認数 | J2 | 合格 |
| 01 の 76行「05 J3」 | recovery の扱い | J3 | 合格 |
| 02 の 28行「05 の J4」 | 全表のシステム実行主体の表現 | J4 | 合格 |
| 02 の 30行「05 の J5」 | GUC による判別 | J5 | 合格 |
| 02 の 50・51行「05 の J6」 | 直接／中継、再認証 | J6 | 合格 |
| 03 の 55行「05の J6」 | 直接呼び出しか中継か | J6 | 合格 |
| 03 の 63行「05 の J8」 | 承認者の有資格の再確認 | J8（降格・無効化） | 合格 |
| 03 の 81行「05 の J3」 | 承認の記録の復元との整合 | J3 | 合格 |
| 04 の 14行「05 の J9」 | 管理者は全顧客 | J9 | 合格 |
| 04 の 16行「05 の J8」 | 有効期限・再承認 | J8 | 合格 |
| 04 の 34行「05 の J8」 | 承認後の降格 | J8 | 合格 |
| 04 の 42行「05 の J1」 | 管理者不足による承認の不成立 | J1 | 合格 |

## 7. 既存資料の保全：確認不能（一部合格）

### 7-a SHA-256（先頭8桁）：合格（4 件とも一致）

| ファイル | 期待値 | 実測（全体） | 判定 |
|---|---|---|---|
| 統合版v6-DDL案.sql | b0ee3bfc | b0ee3bfce1f87d1649e4c4fec0bc7295dc0c2adf2a8e347d7b2c114c01539449 | 合格 |
| 統合版v6.1-DDL案.sql | 7eaf4e78 | 7eaf4e787d8f6686f82cd9a064ded0a4f2b3a10bf490c08af18ae6afd48df64f | 合格 |
| 統合版v6.2-DDL案.sql | e8a42a82 | e8a42a829b3f9b758c22427521a19c07c3345dde196ab3ba2a4535b86d549971 | 合格 |
| 統合版v6.3-DDL案.sql | 441f92d7 | 441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99 | 合格 |

### 7-b 最終更新日時（一覧のみ）：確認不能

- 統合版v6.3-DDL案.sql：2026-12-11 15:52:56（01〜05 の作成より前）。
- 検証/v64RPC全体設計/01〜11：2026-12-12 02:10:51〜02:34:26（01〜05 の作成開始 02:37:46 より前。09 は 02:32:41、11 は 02:34:26）。
- 移行仕様/39〜43：2026-12-11 21:54:36〜22:21:40（39：21:54:36、40：22:08:24、41：22:21:40、42：22:21:40、43：22:08:50）。
- 判定不能の理由：作業開始時刻と、変更前の基準が不明のため、この会話中に変更されたかは判定できない。「変更なし」は確認できない。

## 8. 新フォルダのファイル番号：合格

- 検証/v64削除の二者承認設計 には、01〜05 が存在する。欠落・重複はない。
- 06（独立レビュー）、08（後で作成）は未作成で、予定どおり。07 は本ファイル。

## 不合格・確認不能の一覧

| # | 区分 | 内容 | 該当箇所 |
|---|---|---|---|
| 1 | 不合格 | 権限追加の選択肢の記載（既定案では追加なし） | 05 の 12行（J1 (c)）、21行（J10 (b)） |
| 3 | 不合格 | erasure_ledger.executed_by は、5057行で null 可に変更済み。02・03 は not null と記載 | 02 の I1、03 の 1.3（DDL 2232・5057行） |
| 6 | 不合格 | 01 の「05 の J1」は、05 の J1（管理者3名）と内容が一致しない。対応する判断事項は 05 にない | 01 の 17行 |
| 7 | 確認不能 | 既存資料の最終更新の変更有無は判定不能（SHA-256 は合格） | 検証/v64RPC全体設計/01〜11、移行仕様/39〜43 |
| 注記 | 参考 | erasure_requests.requested_by は、2593行で null 可に変更済み（01・02 は言及なし） | DDL 2215・2593行 |
| 注記 | 参考 | actor_kind の値域が、system_action_log（3種）と incident_events（2種）で異なる。02 の提案の値域の統一は未決 | DDL 3295・3513行、02 の 2章 |

## 全体判定

**不合格**

- 理由：項目 1（権限追加の選択肢の記載）、項目 3（executed_by の記述が DDL の変更を反映していない）、項目 6（01 の 05 の J1 参照の内容が一致しない）が不合格。
- 合格：項目 2、4、5、8。
- 確認不能：項目 7 の最終更新日時の部分。
- 修正の候補（本検査では修正していない）：(a) 02 の I1 と 03 の 1.3 に、5057行の変更（executed_by の null 可）を反映する。(b) 01 の 17行の参照先を修正するか、05 に「実行する管理者の置き換え」の判断事項を追加する。(c) 05 の J1 (c)・J10 (b) の扱いを明示する（追加しない、の表記を確認）。(d) requested_by が null 可である点を 02 の 6章の追跡の前提に反映する。

## 検査の限界

- 静的な文字列照合のみ。SQL の構文・実行結果・Supabase 固有の挙動（JWT・MFA・プーラー・person_ref の運用）は判定していない。
- 行番号は、検査時点の統合版v6.3-DDL案.sql（5465行、SHA-256 441f92d7）に基づく。
