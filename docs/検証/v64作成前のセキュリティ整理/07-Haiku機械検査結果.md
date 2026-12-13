# 07 Haiku機械検査結果（01〜05の独立検査）

- 作成日：2026-12-11
- 対象バージョン：統合版v6.3→v6.4の設計
- 根拠資料：検証/v64作成前のセキュリティ整理/01〜05、統合版v6.3-DDL案.sql、検証/検証用-環境の疑似定義.sql、検証/T14-ゲート・復旧・削除記録の先行永続化.cjs（補助として T06・T07・T09 の存在を確認）
- 作成担当：Haiku
- 方法：Read／Grep／Glob と、sha256sum・grep・awk・sed・wc・ls などの読み取りコマンドのみを使用。SQL実行・DB接続・外部接続・既存ファイルの変更は行っていない。
- 判定の凡例：**合格**（機械的な根拠で一致を確認）／**不合格**（根拠が食い違う、または欠落がある）／**確認不能**（機械的に判定できない、資料が存在しない）
- 注意：この検査は静的な照合であり、PostgreSQL・Supabase上での動作は確認していない。grep・awk による件数は、書式（改行・複数行の文）によっては取りこぼしの可能性がある。

---

## 1. 権限（DDL内の grant／revoke）

DDL内の grant／revoke は17行（4787〜5462行）。主な内容は次のとおり。

| 行 | 文（要約） | 対象 |
|---|---|---|
| 4787 | revoke all on all tables from anon, authenticated | 表 |
| 4788 | grant select on all tables to authenticated | 表 |
| 4796〜4797 | revoke execute ... from public, anon ／ grant execute ... to authenticated, service_role | 関数 |
| 4961〜4962 | revoke select on staff from authenticated ／ 列単位で grant select | 表（列） |
| 4965〜4968 | revoke execute ... from authenticated ／ grant ... to authenticated（8名・9署名）・service_role | 関数 |
| 5156 | grant select on app_gate to authenticated | 表 |
| 5451 | grant select on notification_unresolved, erasure_journal_receipts, recovery_audit_log to authenticated | 表 |
| 5452 | revoke execute on all functions from public, anon, authenticated | 関数 |
| 5453〜5455 | grant execute（authenticated 向けの9署名）・grant execute on all functions to service_role | 関数 |
| 5456〜5457 | revoke execute on function recovery_guard, recovery_log, recovery_close_gate, recovery_check_journal, recovery_verify_journal, recovery_reapply_entry, recovery_finish_reapply, recovery_open_gate from service_role | 関数（8名） |
| 5461〜5462 | grant usage on schema public ／ grant execute（recovery_*）to recovery_operator | スキーマ・関数 |

| 検査項目 | 結果 | 根拠 |
|---|---|---|
| service_role に対する表の revoke がないこと | **合格**（事実として「ない」ことを確認） | service_role を対象とする表の revoke は0行。表の revoke は 4787（anon・authenticated）と 4961（authenticated・staff列）のみ。service_role の表の権限は、DDL上は既定のまま残る |
| TRIGGER・TRUNCATE・REFERENCES の取り上げがないこと | **合格**（事実として「ない」ことを確認） | DDL内に、trigger・truncate・references・maintain の権限を取り上げる文は0行。検証用の疑似定義（`alter default privileges ... grant all on tables to anon, authenticated, service_role`）により、service_role は既定で全表の権限（TRIGGER・TRUNCATE・REFERENCES を含む）を持つ |
| トリガー関数（戻り値 trigger）の数 | **合格** | 関数ヘッダの走査で、`returns trigger` は62件（definer 49件、invoker 13件） |
| トリガー関数のうち service_role が実行できる数 | **合格**（62件が実行可能） | 5452 で全関数の execute を取り上げ、5455 で `grant execute on all functions to service_role`。5456 で取り上げるのは recovery_* 8件のみ。したがってトリガー関数62件は、service_role が実行できる（取り上げなし） |

補足：5452 で全関数の execute を一度取り上げた後、5455 で service_role に全関数を再付与している。これは、recovery_* 以外について service_role の実行権限を残す意図と読める。

---

## 2. 関数

| 検査項目 | 結果 | 根拠 |
|---|---|---|
| SECURITY DEFINER の件数 | **合格**（100件） | 関数ヘッダ（`create ... function` から `$$` まで）131件中、definer は100件。同名オーバーロード（business_minutes）を含むため、名前は130種 |
| 内部の件数（36） | **確認不能** | DDL・01〜05とも、「内部36」の定義（どの関数を内部とみなすか）が書かれていない。機械的に再現できない |
| recovery_* の件数（8） | **合格** | recovery_check_journal・close_gate・finish_reapply・guard・log・open_gate・reapply_entry・verify_journal の8件。いずれも definer |
| トリガー関数の総数（62）・うち definer | **合格** | 62件（前述）。うち definer は49件 |
| 本文（body・hmac_key・anonymized_body 等）を戻り値・引数に含む関数 | **合格**（戻り値に本文を含む関数は0件。引数で本文・鍵を受けるものは下表） | 下表 |

本文・鍵を引数に受ける関数（静的な走査）：

| 関数 | 種別 | 引数 | 本文・鍵の扱い |
|---|---|---|---|
| store_content（454行） | definer | p_body text | 引数の本文を content_blobs へ insert（459〜460行）。戻り値は id のみ |
| recovery_verify_journal（5211行） | definer | p_key text | 鍵で HMAC を検証。戻り値は検証結果 |
| recovery_reapply_entry（5225行） | definer | p_key text | 鍵の指紋を照合（5231行）。戻り値は件数等 |
| recovery_finish_reapply（5252行） | definer | p_key text | 鍵の指紋を照合（5257行）。戻り値は完了情報 |
| journal_entry_hash（5207行） | invoker（immutable） | p_key text | HMAC 計算のみ。戻り値はハッシュ |

本文・匿名化文を読む・書く関数（定義本体の走査）：

- erasure_apply（5119行、definer）：content_blobs の body と hmac_key を null にする（5128行）、anonymized_body を body へ書く（5132行）。戻り値は jsonb の件数情報で、本文は返さない。
- check_anonymized_text（1633行、トリガー・definer）：content_blobs を読む（1636行）。戻り値は trigger。
- check_reply_length（1292行）、check_candidate（1322行）：content_blobs の body を読む。トリガー関数。
- check_edit_reason（478行）、check_body_confirmation（1645行）、create_post_attempt（637行）、collect_blob_ids（1518行）：いずれも本文を戻り値へ出さない（ダイジェストまたは id のみ）。

結論：本文を戻り値に含む definer 関数は、静的な走査では見つからなかった。ただし本文の読み取り関数は未実装（01・02のとおり）であり、将来の読み取り関数が加わる場合は、この検査を再度行う必要がある。

---

## 3. 表

### 3-1. content_blobs 以外で、長い text 列を持つ表（DDL本文の走査）

`create table` 内の `text` 型の列を走査した。主な該当は次のとおり（列名のみ。一部は列名の判定に基づく）。

| 表 | 列 | 性質 |
|---|---|---|
| reviews | body | 口コミ本文 |
| candidate_opinions | body | 候補の意見（本文） |
| prompt_template_versions | body | プロンプト本文 |
| dataset_cases | review_body | 評価データの本文 |
| inspection_findings | quote・reason・fix_hint | 引用・理由・修正案 |
| edit_records | reason_text | 修正理由 |
| anonymization_reviews | residual_note | 残存リスクの自由記述 |
| dataset_label_confirmations | comment | 自由記述 |
| approvals・candidate_decisions・dataset_candidates | reason | 理由 |
| incident_events・monitoring_evaluations・management_contact_events・escalation_events 等 | note | 自由記述 |
| retention_policies | basis_note | 根拠の記述 |
| rule_applications | comment | 自由記述 |
| store_facts | content | 店舗の情報 |
| keyword_usage_records | not_used_reason・region_keywords_snapshot | 自由記述・スナップショット |

判定：**合格**（列の一覧を機械的に得た）。ただし、本文の列は reviews.body と candidate_opinions.body など複数あり、01〜05が「本文は content_blobs のみ」とする記述とは、表のみを比べると一致しない。01〜05 は、本文の列を content_blobs.body と anonymized_texts.anonymized_body に限定しているように読めるため、reviews.body 等の扱いは資料間で明記されていない（不一致の確認が必要）。

### 3-2. anonymized_texts・erasure_targets の定義

| 表 | DDL上の定義（行） | 資料の記述との比較 | 判定 |
|---|---|---|---|
| anonymized_texts | 2244〜2245行：content_id（PK、content_blobs 参照）、anonymized_body text、prepared_by、checked_by、`check (prepared_by <> checked_by)` | 02・04の「匿名化文（anonymized_body）」「作成者と確認者は別人」と一致 | **合格** |
| erasure_targets | 2218〜2221行：request_id（erasure_requests 参照）、review_id（reviews 参照）、primary key (request_id, review_id)。client_id の列は無い | 04の「erasure_targets は (request_id, review_id) のみ」と一致 | **合格**（記述どおり） |

### 3-3. erasure_targets への顧客整合の検査（トリガー・複合外部キー）

- erasure_targets を対象とするトリガー：0件（`trigger ... on erasure_targets` の検索はヒットなし。ヒットしたのは policy と関数内の参照のみ）
- 複合外部キー（request_id, client_id）・（review_id, client_id）：0件。erasure_requests・reviews には、`unique (id, client_id)` の制約はあるが、erasure_targets が参照する複合外部キーはない（erasure_requests には unique (id, client_id) 自体が無い）
- 関連：recovery_reapply_entry の 5233行 `min(r.client_id::text)::uuid` は、口コミの顧客を1つに丸める処理（04の指摘と一致）

判定：**不合格**（DDL に顧客整合の検査が無いことを確認。04の指摘は事実と一致するが、v6.3 の設計欠陥であり、v6.4 で修正が必要）

---

## 4. 参照（01〜05 が引用する DDL 行番号・資料・章）

| 引用（資料） | 引用された位置 | DDL上の実在位置 | 判定 |
|---|---|---|---|
| erasure_targets 2218行（04） | 2218 | 2218〜2221行（create table erasure_targets） | **合格** |
| execute_erasure 1573行付近（04） | 1573 | 関数ヘッダは1570行（`create or replace function execute_erasure`）、1573行は `language plpgsql security definer` | **合格**（付近として一致） |
| erasure_apply 5119行（04） | 5119 | 5119行（`create or replace function erasure_apply`） | **合格** |
| collect_blob_ids 1518行（04） | 1518 | 1518行（`create or replace function collect_blob_ids`） | **合格** |
| recovery_reapply_entry 5240行付近の `min(`（04） | 5240 | 関数ヘッダは5225行。`min(` は **5233行**（`min(r.client_id::text)::uuid`）。5240行は insert 文 | **不合格**（ずれ：実際は5233行） |
| guard_blob 464行（04） | 464 | 464行（`create or replace function guard_blob`） | **合格** |
| app_gate 5144行付近（02・03・05 等） | 5144 | 5144行は H8 の見出しコメント、5145行が `create table app_gate` | **合格**（付近として一致） |
| p_gate_restrict 5311〜5447行（01） | 5311〜5447 | 5311行（admin_request_events）から5447行（vault_registry）まで。5404・5405行に改名後の quality_review_cases・events の同ポリシー | **合格** |
| 権限 5449〜5465行（01） | 5449〜5465 | 5449行（H13 の見出し）から5465行（ファイル末尾）。5455行が `grant execute on all functions to service_role` | **合格** |

その他の参照：

| 引用 | 実在の確認 | 判定 |
|---|---|---|
| 01・02・03・04・05 が引く「検証/v63セキュリティ修正案/01〜08（特に03・06）」 | 01〜08 の8件とも存在 | **合格** |
| 「移行仕様/36・37・38・39」（04・05）、「移行仕様/38・39」（01・05） | 36〜43 の各ファイルが存在 | **合格** |
| 「検証/T06・T14」（04） | T06-削除処理・匿名化・本文なしの確認.sql、T14-ゲート・復旧・削除記録の先行永続化.cjs が存在 | **合格** |
| 「T07」（04）、「T09」（03・05） | T07-顧客の分離（複合外部キー）.sql、T09-関数の実行権限と間接的な迂回.sql が存在 | **合格** |
| 「Opus前回指摘 S20」（01） | v63セキュリティ修正案/06 に S20 が定義されている（R1 と承認事項④の食い違い） | **合格** |
| 「01の問題4」（04） | v63セキュリティ修正案/01 の「問題4 service_role による erasure_apply の直接実行」 | **合格** |
| 「S1〜S22」（03） | 06 には S1〜S29 が定義されており、S1〜S22 を含む | **合格** |
| 「T14 の check・finish の呼び出し8箇所」（03） | T14 内の recovery_check_journal が4箇所、recovery_finish_reapply が4箇所（合計8） | **合格** |
| 「T14 R4〜R10」（03） | T14 内に R4〜R10 のラベルが存在 | **合格** |
| 「会話記録（承認事項④）」（01） | ファイルとして存在しないため、機械的に照合できない | **確認不能** |

---

## 5. 件数の整合

| 件数 | 01〜05 での記載 | DDL上の実数 | 判定 |
|---|---|---|---|
| 138表 | 01（28行）：「138表への一括の変更」 | create table 文は138件。escalations→quality_review_cases、escalation_events→quality_review_events に改名（2843・2845行）があるが、改名後の表数は138で一致 | **合格** |
| 137ポリシー | 01〜05 には記載なし | p_gate_restrict は137件（app_gate を除く全表。改名後の quality_review_* を含む） | **確認不能**（資料に記載がなく、食い違いは検出できない） |
| 100（definer） | 01〜05 には記載なし | 100件 | **確認不能**（記載なし） |
| 36（内部） | 01〜05 には記載なし（移行仕様/36 の参照のみ） | 定義が無く算出不能 | **確認不能** |
| 34 | 01〜05 には記載なし | 算出の根拠なし | **確認不能** |
| 8（recovery_*） | 02（33行）「recovery_*（8関数）」、03「authenticated の許可関数が8→9」 | recovery_* は8件。authenticated 向けは8名・9署名（business_minutes が2署名） | **合格** |

「06」「07」「05の1章」などの節・ファイル参照：

| 参照 | 実在 | 判定 |
|---|---|---|
| 「独立監査は 06（Opus）」（02・03・04・05 の冒頭） | 同じフォルダに 06 は存在しない。01（6行・51行）は「06（Opus）」「06（今回）」と書くが、「検証/v63セキュリティ修正案/06」を指すのか、同フォルダの 06 を指すのかが資料内で明示されていない | **不合格**（同フォルダの 06 が無く、参照先が曖昧） |
| 「07」 | 01〜05 で、ファイル番号としての 07 の参照は無い（04 の「T07」はテスト番号） | **合格**（参照なし） |
| 「05の1章」 | 05 の §1「原本管理」が存在 | **合格** |
| 「3章」（01 の21行） | 01 の §3「R4の検証」が存在 | **合格** |

---

## 6. 原本管理（SHA-256）

| ファイル | 05 に記載の値 | 再計算した値 | 判定 |
|---|---|---|---|
| 統合版v6.3-DDL案.sql | 441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99 | 441f92d7054f615869ebd46d3001716971581803e08876a9dec4148b1ad0ad99 | **合格** |
| 統合版v6.3-修正記録.json | 1e466449d5d2855eef2d11e59f442faac05467354dc41a92c5c15ebda5c6f6b1 | 1e466449d5d2855eef2d11e59f442faac05467354dc41a92c5c15ebda5c6f6b1 | **合格** |
| 統合版v6.2-DDL案.sql | e8a42a829b3f9b758c22427521a19c07c3345dde196ab3ba2a4535b86d549971 | e8a42a829b3f9b758c22427521a19c07c3345dde196ab3ba2a4535b86d549971 | **合格** |

v6〜v6.2 のハッシュ先頭（参考）：

| ファイル | 先頭8桁（期待） | 再計算 | 判定 |
|---|---|---|---|
| 統合版v6-DDL案.sql | b0ee3bfc | b0ee3bfce1f87d1649e4c4fec0bc7295dc0c2adf2a8e347d7b2c114c01539449 | **合格** |
| 統合版v6.1-DDL案.sql | 7eaf4e78 | 7eaf4e787d8f6686f82cd9a064ded0a4f2b3a10bf490c08af18ae6afd48df64f | **合格** |
| 統合版v6.2-DDL案.sql | e8a42a82 | e8a42a82… | **合格** |

「過去から変更されていないとは断言できない」旨：05 の §1 に、「これは、本日の作業時点の基準値であり、過去から変更されていないことの証明ではない」「作業前の基準値は存在しないため、『変更されていない』とは断言しない」と明記されている。**合格**。

補足：05 の「最終更新：2026-12-11 15:52」は、DDL の更新時刻（15:52）と一致。

---

## 7. 既存資料の最終更新日時（ファイルの mtime、ローカル時刻）

本作業の開始時刻は不明のため、本作業による変更の有無は**判定不能**。以下は、現時点の更新日時の一覧である。

| フォルダ | ファイル | 最終更新 |
|---|---|---|
| docs\移行仕様 | 39 | 12-11 21:54 |
| docs\移行仕様 | 40 | 12-11 22:08 |
| docs\移行仕様 | 41 | 12-11 22:21 |
| docs\移行仕様 | 42 | 12-11 22:21 |
| docs\移行仕様 | 43 | 12-11 22:08 |
| docs\検証\v63セキュリティ修正案 | 01 | 12-11 22:38 |
| docs\検証\v63セキュリティ修正案 | 02・03・04・05・08 | 12-11 22:46 |
| docs\検証\v63セキュリティ修正案 | 06 | 12-11 22:45 |
| docs\検証\v63セキュリティ修正案 | 07 | 12-11 22:38 |
| docs\検証\v63対応-期待値更新と検証計画 | 01・02・04・06 | 12-11 22:21 |
| docs\検証\v63対応-期待値更新と検証計画 | 03・05・08 | 12-11 22:25 |
| docs\検証\v63対応-期待値更新と検証計画 | 07 | 12-11 22:24 |

判定：**確認不能**（開始時刻が不明のため、本作業前後の差分を判定できない。資料を変更していないことは、このファイルの作成手順（読み取りのみ）から言えるが、機械的な証明ではない）。

---

## 8. 新フォルダのファイル番号

新フォルダ（v64作成前のセキュリティ整理）の既存ファイル：01・02・03・04・05 に、本ファイル07を加えると、番号は 01〜05・07 となる。

| 検査 | 結果 | 根拠 |
|---|---|---|
| 欠落 | **不合格**（06 が欠落） | 01〜05 は 06（独立監査）を参照しているが、06 は存在しない |
| 重複 | **合格** | 同じ番号のファイルは無い |

---

## 9. 追加の確認（T14 の service_role 関係、03 の記述の検証）

03 の「Haikuの確認では、service_role の直接の書き込みは0件」という記述を検査した。

- T14 内で、`set role service_role` を使う DML は、`delete from audit_log`（111行）の1件のみ。これは「追記専用なので削除できないこと」を確認する試験で、失敗が期待される。
- その他の直接 DML（61〜70行、125〜146行、158行、202行）は、sql() の既定ユーザー（postgres）で実行されており、service_role の書き込みではない。
- 122行の `update recovery_audit_log` は、ロールを指定しない既定ユーザーで実行されている。

判定：**合格**（service_role による成功した直接の書き込みは0件）。ただし、テストの準備用の書き込みが既定ユーザーで行われている点は、本番の権限モデルを再現していない。

---

## 10. 不合格・確認不能の一覧

### 不合格

| # | 項目 | 内容 |
|---|---|---|
| F1 | 3-3 erasure_targets の顧客整合 | DDL に、顧客整合を検査するトリガー・複合外部キーが無い（2218〜2221行）。04の指摘は事実と一致 |
| F2 | 4 recovery_reapply_entry の `min(` | 04 は5240行付近とするが、実際は5233行 |
| F3 | 5 「06」の参照 | 同フォルダに 06 が無く、参照先（独立監査）が資料内で特定できない |
| F4 | 8 番号の欠落 | 06 が欠落（01〜05・07） |

### 確認不能

| # | 項目 | 理由 |
|---|---|---|
| U1 | 2 「内部36」 | 定義が無く算出できない |
| U2 | 5 「137ポリシー」「100」「36」「34」 | 01〜05 に記載がなく、食い違いを確認できない（DDL上の実数は、ポリシー137・definer 100） |
| U3 | 7 既存資料の変更 | 開始時刻が不明。mtime の一覧のみ作成 |
| U4 | 4 「会話記録（承認事項④）」 | ファイルとして存在しない |
| U5 | 3-1 本文の列の扱い | reviews.body・candidate_opinions.body など、本文を持つ表が、資料の「本文は content_blobs のみ」という記述と一致するかは、資料の解釈が必要 |

---

## 11. 全体判定

**不合格（修正が必要）**。

- DDL の事実（権限の欠落、トリガー関数の実行権限、definer 100件、recovery_* 8件、138表、137ポリシー、ハッシュ）は、01〜05 の記述と概ね一致した。
- ただし、(a) erasure_targets の顧客整合の欠落（F1）は、04 が指摘するとおり v6.4 での修正対象であり、(b) 行番号のずれ（F2）と 06 の参照の曖昧さ（F3）・番号の欠落（F4）は、資料の修正が必要。
- 確認不能の項目（U1〜U5）は、資料側で定義を補うか、ユーザーの確認が必要。
- 機械検査は静的な照合であり、PostgreSQL・Supabase 上での動作は確認していない。
