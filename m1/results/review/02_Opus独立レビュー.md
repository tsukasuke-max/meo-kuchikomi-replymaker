# 02 Opus独立レビュー：M1の権限・DB構造・認証（セキュリティの重大変更）

- レビュー日：2026-12-13
- レビュアー：Opus（独立。`m1/results/review/01_*`（Haiku）は読んでいない）
- 対象：`db/a_auth.sql`（工程A。前提として参照）、`m1/db/10_tables.sql`・`20_helpers_triggers.sql`・`30_rpc.sql`、`m1/server/server.mjs`・`stub_ai.mjs`、`m1/web/app.js`、`m1/scripts/*.sh`・`seed.mjs`、`m1/tests/m1_tests.sql`・`e2e.mjs`、試験結果（`m1/results/db_tests`・`e2e`）
- 参照した設計資料：`docs/検証/初期プロトタイプv1設計改訂/03・07`、`継続改善機能設計/02・06・07`、`最短実装計画/04・06・18`
- 方法：コードを読んで確認。M1専用クラスター（localhost:54330）に対して、読み取りのSQLだけを実行（`m1_proto`・`m1_test`。カタログの照会と、`begin read only` 内での `set local role authenticated` による読み取り）。PostgreSQLのサーバーログ（`C:/Users/info/m1dev/server.log`）を読んだ。DDL・DBへの書き込み・試験の実行・サーバーの起動はしていない。
- 限界：並行実行（レース）は、PostgreSQLの READ COMMITTED の仕様からの推論で、実機では再現していない。ブラウザでの攻撃（DNSリバインディング等）は実施していない。Supabase実機での挙動は判定不能。

---

## 1. 結論（先に）

**総合判定（M1のDB・権限・認証）：条件付き合格。ローカル・架空データでの試作・内部確認を続ける範囲に限る。**

- 重大：0件／**高：1件（S-01）**／中：10件／低：10件
- **高（S-01）が残っているため、実機・実データへの接続、M2への進行は認めない。**
- 条件（M1の利用を続けるために）：S-07（Host・Originの検査と、共通の公開パスワードの廃止）を、早めに直すこと。M1が「ローカル限定」であるという前提を、ブラウザ経由で破る経路だからです。
- 条件（M2の前に）：S-01の解消。S-02〜S-06・S-08〜S-11の解消、または経営判断での受容の明記。D-9・Q24・Q16の正式な承認。
- 判定不能：Supabase実機での動作（JWT・既定の権限・PostgREST）。今回の「合格」部分は、ローカルのPostgreSQL 17での確認に限ります。

中心となる安全要件（保留・未分類での生成・提出・承認・投稿の禁止、「通常」は品質責任者だけ、自己承認の禁止、承認と版・指紋の結びつき、学習項目の7状態とactiveだけの参照、学習なし(baseline)からの参照の禁止、顧客間の分離）は、**RPCとトリガーの両方で強制されていることを確認しました**。RPCを経由しない直接の書き込みには、権限そのものがありません。重大な迂回は見つかりませんでした。

指摘は、主に次の5つです。
- 手動投稿の照合・是正が、設計（07）より弱い
- 並行実行のときに、状態が食い違う
- 学習の承認の分離が、設計（02・06）からずれている
- 承認者の記録を上書きできる
- ローカル限定の前提が、ブラウザ経由で破れうる
- あわせて、試験には、主張した内容を実際には検証していない偽陽性があります。

---

## 2. 確認できた事項（問題なし）

| 区分 | 確認内容 | 根拠 |
|---|---|---|
| 関数の権限 | 公開スキーマの91関数はすべて app_owner の所有で、`search_path = pg_catalog, public, pg_temp` に固定。`_m1_*`・トリガー関数のEXECUTEは app_owner だけ。`rpc_*`（33個）は authenticated だけ。`m1_login_lookup` は m1_app だけ（authenticated にはない）。PUBLICのEXECUTEはない | `pg_proc.proacl` の照会。`has_function_privilege('authenticated','m1_login_lookup(text)','execute') = f` |
| 表の権限 | authenticated には、表のSELECTだけ（INSERT・UPDATE・DELETE・TRUNCATEはない）。シーケンスの権限もない。`m1_login`・`app_gate`・`capabilities`・`role_capabilities` は、authenticated に権限なし | `pg_class.relacl` |
| RLS | 公開スキーマの42表すべてでRLSが有効。M1の表には、顧客・店舗の範囲の許可ポリシーと、ゲートの制限ポリシーがある。`m1_login` はポリシーなし（全拒否） | `pg_policies` |
| m1_app | ログイン可・非スーパーユーザー・NOINHERIT・NOBYPASSRLS。authenticated のメンバーで、`inherit_option = f`・`set_option = t`。表への直接の権限はない（`has_table_privilege('m1_app','reviews','select') = f`）。SET ROLE しないと読めない | `pg_roles`・`pg_auth_members` |
| PostgreSQL | `listen_addresses = localhost`。pg_hba は 127.0.0.1・::1・local だけで、すべて scram-sha-256。拡張は plpgsql だけ（dblink 等はない） | `pg_hba_file_rules`・`pg_extension` |
| 保留のDB強制 | 生成（`trg_gen_gate`）、承認待ち・承認・投稿への遷移（`trg_draft_gate`）、承認（`trg_approval_gate`）、投稿の記録（`trg_post_gate`）が、判定 `normal_reply` 以外を拒否する。RPC側でも検査している（二重） | 20_helpers_triggers.sql 169-251 |
| 「通常」の確定 | `confirm_normal_review` を持つのは品質責任者だけ（統括管理者・運用担当者は持たない）。確定のときに、DBが保管庫の本文から重大案件の規則を独立に再算出する（30_rpc.sql 140）。規則が記録できるのは quality_review・insufficient_base_info・unclassified だけ | 30_rpc.sql 15-23・130-145 |
| 承認 | 承認できるのは品質責任者の本人だけ（`approved_by = auth.uid()`）。現在の版だけ。指紋が一致すること。その版の最新の検査が合格であること。口コミが最新の版であること。自己承認を禁止（作成・版の作成・選択・編集・提出の履歴の全体を見る）。承認・版・保管庫は追記専用 | 20_helpers_triggers.sql 218-239・127-137 |
| 失効 | 保留への引き上げ・規則による保留・口コミの新しい版・再選択・編集で、承認待ち／承認済みの案は作成中に戻る | 30_rpc.sql 39-46・236・260・262、20_helpers_triggers.sql 149-166 |
| 学習 | 7状態のenum。遷移表にない遷移は拒否（自動でactiveにする経路はない）。生成時の文脈と参照の記録は、activeの学習項目だけ（`trg_ref_gate`）。baselineは学習項目・事例を参照できない。内容は変更できない。使う語句・結びの文に、補償・重大案件の語・店舗の禁止語は登録できない | 20_helpers_triggers.sql 182-202・262-291、30_rpc.sql 186 |
| 顧客の分離 | 全RPCが、対象のオブジェクトから顧客・店舗を導出する（`_m1_store`／`_m1_review`／`_m1_draft`／`_m1_item` など。他顧客のIDには「not found」を返し、存在を示さない）。主要な系列は複合外部キー | 30_rpc.sql 25-38、10_tables.sql |
| サーバー | 127.0.0.1だけで待ち受ける。SQLはすべてパラメーター化されている（文字列の連結は定数だけ）。POSTには `X-M1: 1` が必須。Cookieは HttpOnly・SameSite=Strict。トークンは32バイトの乱数。scryptで照合し、存在しない利用者・無効な利用者でも時間をそろえている。外部への通信のコードはない | server.mjs 14・23-57・245-279 |
| XSS | `innerHTML` に入れる利用者由来の値は、すべて `esc()` を通っている。エスケープしていない補間は、定数・数値・列挙・ID。ハッシュ由来のIDは、先にAPI（36文字の16進の正規表現）で検証されてから描画される | web/app.js 3・108-110・257-258 |
| データ | m1_proto の顧客・店舗・スタッフは、すべて「架空」の名前。口コミは11件 | 読み取りのSELECT |

---

## 3. 指摘一覧

### S-01【高】手動投稿の「別担当者の照合」と「不一致の是正」が、設計（07）どおりにDBで強制されていない

- 根拠
  - `rpc_verify_post`（30_rpc.sql 366-374）：照合者は、結果（`confirmed_ok`／`confirmed_mismatch`）を選ぶだけです。設計07 §3は、「照合者が、Googleの画面で実際の返信を確認し、その文章を貼り付けて、再度一致を確認する（投稿者の入力に依存しない）」としています。しかし、貼り付けた文章の受け取りも、DBによる要約値（ダイジェスト）の再計算もありません。さらに、**不一致の試行（`matched = false`）に対しても `confirmed_ok` を記録できます**。
  - `rpc_resolve_post_diff`（30_rpc.sql 375-387）：品質責任者が備考を書くだけで、要確認の案が「投稿済み（posted）」になります。設計07 §3は、「不一致の是正：再度の承認が必要。是正の投稿も記録（新しい試行）」としています。しかし、再承認も、新しい試行も、再照合もありません。結果として、**承認と異なる文章が公開されたままでも、システム上は「投稿済み」になります**。是正する人に、記録者・承認者との分離もありません。
  - 手動方式では、未承認の文章の投稿を防げません（07 §2）。照合・是正は、最優先の条件（承認と異なる文章を、未承認のまま投稿させない）に対する唯一の検知・是正の手段です。その手段が、人の自己申告で完結してしまいます。
- 再現（試験用DBで）：`rpc_record_post(D, '違う文章')` → needs_check → 別の運用担当者が `rpc_verify_post(attempt, 'confirmed_ok', 'x')`（成功する）→ 品質責任者が `rpc_resolve_post_diff(attempt, 'x')` → posted。読み取りで確認する場合：`select a.matched, v.result from post_attempts a join post_verifications v on v.attempt_id = a.id where not a.matched and v.result = 'confirmed_ok'`（1行でも出れば矛盾。現在の m1_proto は0行）。
- 試験：e2e B-流れ・m1_tests 3-流れ は、「記録者≠照合者」だけを検証しています。照合の内容と是正の条件は、検証していません。
- 修正案
  1. `rpc_verify_post(p_attempt, p_observed_text, p_note)` に変える。DBが要約値を計算し、承認済みの版と比べて結果を決める（照合者が選んだ結果は信用しない）。
  2. 不一致の試行に `confirmed_ok` を記録できないよう、トリガーで拒否する。
  3. 是正では、品質責任者による再承認（記録者≠承認者）、新しい試行（kind='update'）、再照合を必須にする。「投稿済み」への遷移は、一致した試行があり、それが照合済みの場合だけにする。
  4. 07のJ9・J10（不一致後の遷移、手動での受容）の経営判断を、M2の前に得る。

### S-02【中】承認と同時の編集・再選択で、状態が食い違う（行をロックしていない）

- 根拠：`_m1_draft`（30_rpc.sql 25-31）と、承認のトリガー（20_helpers_triggers.sql 221-227）は、`reply_drafts` を `for update` なしで読みます。`rpc_approve_reply` は、承認を挿入した後に、`update reply_drafts set status = 'approved' where id = d.id`（323行）と、条件を付けずに更新します。
  - READ COMMITTED での推論は、次のとおりです。品質責任者の承認（T1）と運用担当者の `rpc_save_edit`（T2）が重なる。T2が先に版V2を作り、作成中にしてコミットする。その後、T1の更新が再評価され、`id` だけで一致して、**状態が「承認済み」で、現在の版がV2（未承認）**になります。採否の記録（`reply_outcomes`）と事例の候補は、V1で作られます。
  - 投稿は、`trg_post_gate`（現在の版の承認が必要）で止まります。このため、未承認の投稿にはなりません。ただし、状態の表示・品質測定の数値（初回採用率など）が実際と食い違い、案は承認も提出もできない状態で止まります。保留の引き上げと提出・投稿が同時に起きた場合も、判定の行をロックしていないため、「保留」と「承認待ち／投稿済み」が併存しえます（承認・投稿のゲートは、その後も有効です）。
- 再現（試験用DBで、2つのpsql）：S1で `begin; select rpc_approve_reply(...)` の途中まで進める（またはトリガー内に `pg_sleep` を入れた複製で）。S2で `rpc_save_edit` をコミット。S1をコミットした後、`select status, current_version_id from reply_drafts` と `approvals.version_id` を比べる。読み取りの確認：`select count(*) from reply_drafts d where status = 'approved' and not exists (select 1 from approvals a where a.version_id = d.current_version_id)`（現在の m1_proto は0件）。
- 修正案：状態を変えるRPCでは、`_m1_draft` を `select ... for update` にする。承認のトリガーでも `for update` で読み直す。更新は `where id = d.id and status = 'awaiting_approval' and current_version_id = v.id` とし、更新件数が0なら例外にする。ゲートでの判定は、`review_judgments` を `for share` で読む。

### S-03【中】統括管理者に、学習項目の承認・適用（approve_learning）と提案（propose_learning）を付与している。設計（06 §2）を超える

- 根拠：30_rpc.sql 23（`('admin','propose_learning'),('admin','approve_learning')`）。設計06 §2では、「店舗ルールの適用・廃止（active／retired）」は統括管理者が×、「学習候補の提案」も統括管理者は「—」です。統括管理者の関与は、「品質責任者の自己提案の確認（D-5）」に限られます。D-9の能力の案でも、`approve_learning` は品質責任者だけです。実装（20_helpers_triggers.sql 276-284）では、統括管理者は、**品質責任者が確認した、どの項目でもactiveにできます**。自分で提案した項目を、自分で承認することもできます（役割がadminなら、提案者＝承認者を許すため）。
- 再現（読み取り）：`select capability from role_capabilities where role = 'admin' and capability in ('approve_learning', 'propose_learning')` → 2行。
- 修正案：統括管理者の active は、「提案者が品質責任者で、かつ提案者＝承認者になる場合（D-5）」に限る（トリガーで、`proposed_by` の役割を確認する）。統括管理者から `propose_learning` を外す。または、この付与を、D-9の承認事項として明記し、経営判断を得る。

### S-04【中】候補の確認（candidate→reviewed）で、提案者＝確認者を拒否していない。機械の提案の「提案者」が、修正した人ではなく、集計を起動した人になっている

- 根拠：設計02 §2・06 §2・§3-1 は、「candidate→reviewed：提案者≠承認者（品質責任者の自己提案は、統括管理者の確認を追加）」としています。実装のトリガー（20_helpers_triggers.sql 275）は、`reviewed_by is null` だけを検査しており、提案者＝確認者を許します。試験 m1_tests.sql 224 自体が、QL1の自己提案→QL1の確認（成功）→QL1の承認（拒否）という流れで、**自己確認が通ることを示しています**。
  - `rpc_propose_learning_from_edits`（30_rpc.sql 396-424）は、`proposed_by = auth.uid()`（起動した人）を記録します。たとえば、品質責任者QL1が自分の編集で同じ語句を3回加え、運用担当者が集計を起動すると、提案者は運用担当者になります。その後、QL1が一人で確認と承認（active）をできます。件数の条件は `count(distinct draft_id) >= 3` だけで、設計02の「担当者2名以上、または品質責任者の確認」の「担当者の人数」を見ていません。
- 修正案
  1. reviewed への遷移で、`reviewed_by <> proposed_by` を強制する（統括管理者の確認の記録がある場合を例外にする）。
  2. 機械の提案では、根拠（`learning_item_evidence`）にある編集者の集合を算出し、確認者・承認者がその集合に含まれないことを強制する。または、異なる担当者が2名以上いることを条件にする。

### S-05【中】状態の変わらない操作で、承認者・確認者の記録を上書きできる（事例では、作成者の検査も迂回される）

- 根拠
  - `rpc_approve_learning`（30_rpc.sql 447-454）は、先に `update learning_items set approved_by = auth.uid()` を実行してから、状態を active にします。対象がすでに active の場合、状態は変わりません。トリガー（20_helpers_triggers.sql 271・286）は、状態が変わらないと遷移の検査をせず、内容が同じなら通します。このため、**approve_learning を持つ人なら誰でも（提案者本人でも）、active の項目の `approved_by` を自分に上書きできます**。`rpc_review_learning` の accept でも、reviewed の項目の `reviewed_by` を同じように上書きできます。
  - `rpc_set_case_status(c, 'active')`（30_rpc.sql 469）を、すでに active の事例に対して実行すると、`approved_by` が上書きされます。トリガー（20_helpers_triggers.sql 303）は `old.status <> 'active'` のときだけ検査するため、**返信の作成者本人でも、自分を承認者として記録できます**。
  - どちらも、イベント・監査の記録は残ります（active→active）。しかし、「誰が承認したか」の列（学習の分離・D-5を後から確認するときの根拠）が改ざんされます。
- 修正案：RPCで、現在の状態を先に検査する（review は candidate だけ、approve は reviewed だけ、事例の active は candidate／retired だけ）。トリガーで、`reviewed_by`・`approved_by` の変更を、対応する遷移と同時の場合だけに限る。状態の変わらない更新は拒否する。

### S-06【中】m1_app の資格情報で、全利用者（統括管理者を含む）になりすませる。DB層では身元を検証していない

- 根拠：`auth.uid()` は、GUCの `request.jwt.claim.sub` を読むだけです（db/tests/env_stub.sql）。このGUCは、どのセッションでも設定できます。m1_app は、`set role authenticated` と `set_config('request.jwt.claim.sub', 任意のID, true)` で、任意のスタッフとして全RPCを実行できます。これには、管理RPC（役割の変更・担当の割当。A-H1）も含まれます。
  - m1_app は、`m1_login_lookup` で、任意のログイン名の salt とハッシュを取得できます。
  - m1_app は、クラスター内のすべてのDB（m1_test・m1_e2e・m1_base_check・postgres）に接続できます（`has_database_privilege('m1_app','m1_test','connect') = t`）。一時オブジェクトも作れます（`temp = t`。関数の search_path は pg_temp が最後なので、乗っ取りの経路は確認できませんでした）。
  - パスワードは、平文のファイル `C:/Users/info/m1dev/apppass.txt` にあります。
  - 「SET ROLE authenticated だけで足りるか」：利用者の操作に必要な権限としては足ります。ただし、**サーバーを完全に信頼する前提**です。学習の記録の `source`（`m1.src` のGUC。20_helpers_triggers.sql 296）も、同じく自己申告です。
  - M1（単一の利用者・ローカル・架空データ）では、この前提を受容できます。M2・実データでは受容できません。
- 修正案（M1）：m1_proto 以外のDBで、m1_app の CONNECT を取り消す（`revoke connect on database ... from public` と、m1_proto への個別の付与）。pg_hba で、m1_app を m1_proto に限定する。
- 修正案（M2）：署名を検証したJWT（Supabase）に移る。`m1_login_lookup` の方式（ハッシュの返却）は廃止する。

### S-07【中】ローカル限定の前提が、ブラウザ経由（DNSリバインディング）で破れうる。全員共通のパスワードが公開されている

- 根拠：server.mjs 245-279 は、`Host`・`Origin` を検査していません。DNSリバインディングでは、悪意のあるサイトが、自分のドメインの名前解決を 127.0.0.1 に切り替えます。そうすると、そのページは「同じ生成元」として `http://攻撃者ドメイン:8787/` に、`X-M1` ヘッダー付きのPOSTを送れます（同じ生成元なので、プリフライトも不要です）。
  - Cookieは 127.0.0.1 に結びついているため、利用者のセッションは使われません。しかし、**全員のパスワードが `m1-demo-pass` で、README.md 11行目と seed.mjs 12行目に公開されています**。このため、攻撃者は `/api/login` で、admin・ql1 としてログインし、全データの閲覧・承認・解除を実行できます。
  - ブラウザによっては、ローカルネットワークへのアクセスの制限で緩和されますが、すべてのブラウザで保証されるわけではありません。
  - 現在は架空データだけなので、被害は限られます。ただし、実データが混入した場合（S-20）は、情報漏えいの経路になります。
  - CSP・frame-ancestors もありません（SameSite=Strict のため、枠の中ではログイン状態にならず、クリックジャッキングは概ね緩和されています）。
- 修正案
  1. `Host` を許可リスト（`127.0.0.1:PORT`・`localhost:PORT`）で検査し、それ以外は421／403にする。
  2. POSTでは、`Origin` が同じ許可リストに一致することも必須にする。
  3. パスワードは、seed の実行時に利用者ごとに乱数で作り、ローカルのファイルにだけ出す（READMEに書かない）。
  4. `Content-Security-Policy: default-src 'self'; frame-ancestors 'none'` を付ける。

### S-08【中】「本文は保管庫にだけ置く」が守られていない（返信本文の断片・自由記述が、他の表に入る）。試験は列名だけで合格している

- 根拠
  - `edit_classifications.removed_phrases／added_phrases`（10_tables.sql 265-266）は、返信本文の**文そのもの**（文単位の差分）を、配列として保持します。
  - `learning_items.content`（131）は、その文から作られます。
  - `review_judgment_events.note`（96）は、保留の解除の理由と事実確認の結果を保持します（30_rpc.sql 158）。設計03 §3は「理由（保管庫）必須」です。
  - `draft_events.detail`（300）は、差し戻しの理由・是正の備考・検査の所見を保持します。`post_verifications.note`・`learning_item_events.note` も同様です。
  - 試験 m1_tests.sql 270-271 は、列名（body・review_text・reply_text・posted_text）だけを見て合格しているため、**主張（本文は保管庫だけ）を検証していません**。
  - M1は架空データだけなので、現時点の害はありません。しかし、M2の削除・匿名化の設計の対象から漏れる危険があります。
- 修正案：差分の語句・学習の内容・理由・備考を、保管庫（content_blobs）の参照にする。または、これらの列を、M2の削除・匿名化の対象として、設計に明記する。試験は、text型・text[]型・jsonb型の自由記述の列の一覧を、許可リストと照合する方式に変える。

### S-09【中】盲検比較の割り当て（学習あり／なし）が、DBでは伏せられていない。評価者は、学習ありの案を別の画面で見られる

- 根拠
  - `blind_comparisons` には、authenticated のSELECTを付与しています（30_rpc.sql 619-621）。このため、`a_is_learning` の列を、RLSの範囲内で直接読めます。「評価の記録前は、新旧を伏せる」は、`rpc_blind_view`（539-552）だけの約束です。
  - 学習なし(baseline)の候補の組（`reply_candidate_sets`・`reply_candidates`）も読めます（m1_proto で、品質責任者として baseline の組を4件読めることを確認）。
  - 画面の口コミの詳細（server.mjs 148-153）は、学習ありの組の本文を表示します。このため、品質責任者は、詳細の画面と盲検の画面を見比べるだけで、AとBの割り当てを特定できます。
  - 学習の効果を主張するための唯一の根拠（07 §4のG3）が、成り立たなくなります（「学習の効果は断言しない」という方針に関わります）。
- 修正案：`blind_comparisons` を列単位の権限にする（`a_is_learning` を除く）か、SELECTを取り消してRPCだけにする。評価者は、その口コミの詳細を開いていない品質責任者に限る（閲覧の記録が必要）。または、盲検の評価専用の役割を設け、口コミの詳細を表示させない。

### S-10【中】試験の偽陽性と欠落（試験は通るのに、主張を検証していない箇所）

- 偽陽性
  - m1_tests.sql 180「二重の防御：保留中に、承認を直接INSERTしても、トリガーが拒否する」：実際の拒否理由は `approver must be the acting user` でした（results/db_tests/04-all.txt 92）。保留の検査には到達しておらず、許容パターンが広すぎるため、合格になっています。
  - m1_tests.sql 235-236「他店舗の学習項目は、参照できない（複合外部キー）」：実際の拒否理由は `only active ...（status=candidate）` でした（04-all.txt 115）。複合外部キーと店舗の分離は、検証されていません。しかも、店舗A1とA2は同じ顧客Aです（e2eの「別顧客」の主張とは別）。
  - m1_tests.sql 252「学習に使った口コミの比較は、証明から除外される」：`excluded_in_sample >= 0` は、常に真です。
  - m1_tests.sql 270-271「本文を持つ列は保管庫だけ」：列名だけを見ています（S-08）。
  - e2e.mjs 216「サーバーのログに本文が出ていない」：Nodeのログだけを見ています。PostgreSQLのログは対象外です（S-13）。
  - e2e「H-分析 15/15」：同じ作者が作った規則と金ラベルの照合であり、仕様の自己確認です（試験側でも注記済み。精度の根拠にはならない）。
- 欠落
  - 承認済み（approved）の案がある口コミの保留（設計03 H13）と、口コミの新しい版による承認済みの失効は、試験がありません（試験されているのは、承認待ちの失効だけ）。コードは対応していますが、未検証です。
  - 並行実行（S-02）。
  - 統括管理者による、自己提案以外の項目の active（S-03）。
  - 提案者＝確認者（S-04）。
  - 承認者の上書き（S-05）。
  - 照合の内容・是正の条件（S-01）。
  - m1_app の権限・接続先（`q_priv.sql` はあるが、試験の一式に入っていない）。
  - `Host`・`Origin`、ログイン試行の制限の迂回（S-07・S-12）。
  - 他顧客の学習項目・事例・店舗情報のIDを `p_refs` に渡す試験（複合外部キー・トリガーの店舗の検査）。
- 修正案：上記の試験について、期待するエラーのパターンを、目的の拒否理由に絞る（例：`approval is blocked`）。認証済みの利用者（`auth.uid()` を設定した状態）で実行する。不足している試験を追加する。

### S-11【中】設計判断の扱い：D-9・Q24・Q16・D-10 が未承認のまま実装されている（ただし、M1の範囲としては妥当）

- 根拠：30_rpc.sql 6-23 は、17の能力を新設しています。コードの注記（「M2・本番の前に、正式な承認が必要」）は適切です。ただし、資料上の状態は次のとおりです。
  - 最短実装計画/06・18：Q6（D-9）は「承認待ち／停止」。Q24（DB設計の拡張は原則停止）は「経営者の確認待ち（判定不能）」。Q16は「店舗の学習（L7）は、再現確認の後」。
  - 能力の内容も、06 §2の案と異なります（S-03）。
  - 学習項目の active は、07 §4の適用ゲート（G1〜G4）を経ず、人の確認だけで行われます。これは、07 §4の「小規模店舗の扱い（低リスクの種別の限定適用。D-10は未決）」に相当します。適用後の監視・ロールバックは、未実装です。
- 評価：表の追加（学習・測定・盲検）と能力の追加は、品質・継続学習・安全（承認の分離・activeだけの参照・baselineの分離）に必要な範囲に収まっています。新しい外部接続・共通ルール・実データ由来の候補は、追加していません（D-11・D-11a・D-11bの逸脱はない）。M1（架空データ・ローカル）の試作としては、経営指示に基づく実装として受容できます。
- 修正案：M2の前に、Q6（D-9：能力の一覧と、統括管理者の付与の範囲を含む）・Q24・Q16・D-10の正式な承認を得る。承認を得るまで、M1の能力の定義は「試作の暫定」と明記したまま、他の環境に持ち込まない。

### S-12【低】ログイン試行の制限を迂回できる（配列での送信・並列の送信）。利用者名単位のロックアウトで妨害できる

- 根拠：server.mjs 47-57。`fails` は、受け取った `name` をそのままキーにしています。`{"login": ["ql1"], ...}` を送ると、照合は `String(["ql1"]) = "ql1"` で行われますが、`fails` のキーは毎回別の配列オブジェクトになるため、**回数が数えられません**。
  - また、照合の前に配列を作り（48行）、DBの照会を待った後に `fails.set(name, f)` で上書きします。このため、並列の要求では失敗が1回分しか増えません。
  - 一方で、誰でも、他人の利用者名で5回失敗させれば、10分間ロックできます。
  - 現状は、パスワードが公開されているため（S-07）、実質的な影響はありません。
- 修正案：`typeof login === 'string'`・`typeof password === 'string'` を検査し、それ以外は400にする。失敗の計数を、照会の前に予約する（同期で加算する）。送信元ごとの制限を併用する。

### S-13【低】PostgreSQLのサーバーログに、制約違反の詳細（本文の先頭64字まで）が出力されうる

- 根拠：`log_min_error_statement = error`・`log_error_verbosity = default`。SECURITY DEFINER の関数の中（所有者の app_owner。所有者にはRLSが適用されない）で、検査制約・NOT NULLの違反が起きると、DETAIL「Failing row contains (...)」に、各列の先頭64字が出ます。たとえば、5000字を超える口コミ・返信の保存がこれに当たります（content_blobs の CHECK。サーバーの上限は200KB）。
  - 現在のログ（439行）には、本文は見当たりませんでした。パラメーターは `'...'` に伏せられています（`log_parameter_max_length_on_error = 0`）。
- 修正案：RPCで、長さを事前に検査し、22023で拒否する（DETAILを出さない）。M1のクラスターで `log_error_verbosity = terse` にする。e2eのログの検査に、PostgreSQLのログを加える。

### S-14【低】m1_proto に、検証用の既定の権限（postgres が作るオブジェクトに、authenticated・anonの全権限）が残っている

- 根拠：`pg_default_acl` に、postgres／public の r・S・f の付与が3行あります（db/tests/env_stub.sql の「最悪ケースの再現」）。M1のDDLは、すべて `set local role app_owner` で作られているため、現時点では効いていません。しかし、今後、postgres で作った表・関数は、authenticated に書き込み・実行の権限を与えます（RLSも無効のまま）。
- 修正案：m1_proto では、env_stub の既定の権限の付与を適用しない（構築を分ける）。または、構築の後に `alter default privileges for role postgres in schema public revoke all ... from anon, authenticated, service_role` を実行する。試験に「pg_default_acl に、利用者ロールへの付与がない」ことを加える。

### S-15【低】試験用DBが同じクラスターに残っており、m1_app が接続できる。そこには、スーパーユーザー所有で search_path が固定されていない SECURITY DEFINER の関数がある

- 根拠：m1_test の `verify.id`・`verify.put` は、postgres の所有で、SECURITY DEFINER、`proconfig` なし（search_path が固定されていない）です。EXECUTEは PUBLIC／authenticated にあります（verify_helpers.sql 127-129、m1_tests.sql 7-9）。`verify.id` には、修飾していない `=` があります。m1_app には、作成できるスキーマがない（public の CREATE は取り消し済み。演算子は pg_temp から検索されない）ため、乗っ取りの経路は確認できませんでした。ただし、構成としては危険です。
- 修正案：試験の後に、試験用DBを削除する。または、m1_app の CONNECT を m1_proto に限定する（S-06）。verify の関数に `set search_path = pg_catalog, verify` を付け、PUBLIC のEXECUTEを取り消す。

### S-16【低】子表の顧客の整合が、複合外部キーではなく、RPCでの導出だけに依存している

- 根拠：次の表・列は、単独の外部キーまたは外部キーなしで、`client_id`／`store_id` を別に持っています。
  - `reply_candidates.set_id`、`inspections.version_id`、`approvals.client_id`（版・案との整合）、`draft_events.client_id`、`user_ratings.version_id`、`post_verifications.attempt_id`、`edit_classifications.version_id／base_version_id／review_id`、`reply_outcomes.version_id／review_id`、`post_attempts.version_id`、`store_cases.version_id`、`generation_references.store_case_id`（トリガーで補完）、`learning_exposures`、`learning_item_evidence`、`blind_comparisons.learning_set_id／baseline_set_id`
  - `client_id` だけを持つ表のRLSは、その行の `client_id` で判定します。このため、RPCに不具合があって誤った顧客で書き込まれると、そのまま他顧客に見えます。
  - 現在のRPCは、すべて親から導出しているため、問題はありません（多層防御の不足）。
- 修正案：上記に、(id, client_id[, store_id]) の複合外部キーを付ける（親側の unique を追加する）。

### S-17【低】自己承認の範囲に、生成の依頼者が含まれない。差し戻された版を、無修正のまま再提出し、別の品質責任者が承認できる

- 根拠：承認のトリガー（20_helpers_triggers.sql 233-235）は、`reply_candidate_sets.requested_by` を見ていません（最短実装計画/04は「作成者・選択者・編集者≠承認者」。「作成者」の解釈が必要）。`rpc_submit_reply` は、needs_fix（差し戻し）からの、同じ版の再提出を許しています。
- 修正案：生成の依頼者を、自己承認の判定の対象に含めるかを決めて、明記する。差し戻しの後は、新しい版（編集）を必須にするか、差し戻した本人以外の承認を求めるかを決める。

### S-18【低】重大案件の規則判定が、文字を正規化していない

- 根拠：`_m1_severe_hits`（20_helpers_triggers.sql 55-56）は、`position(keyword in body)` で照合するだけです。全角・半角（ｹｶﾞ）、ひらがな（へんきん）、空白の挿入（返 金）で、一致しなくなります。すべての口コミは未分類から始まり、品質責任者の確定が必要なので、見逃しは人が補います（設計03の残存リスク「規則の網羅性」）。
- 修正案：NFKCの正規化、空白の除去、かな表記の揺れの辞書を加える。

### S-19【低】承認の後に店舗の禁止語が変わっても、承認済みの返信は失効しない

- 根拠：`rpc_upsert_store_profile`（30_rpc.sql 51-62）は、承認待ち・承認済みの案を失効させません。投稿のゲートも、検査をやり直しません。activeの「使う語句」が、後から禁止語に該当した場合も同じです（ただし、提出時の機械検査で止まります）。
- 修正案：禁止語が変わったときは、その店舗の承認待ち・承認済みの案を失効させ、再検査する。

### S-20【低】実データの混入を技術的に止める仕組みがなく、混入したときに削除する手段もない

- 根拠：口コミの登録は、自由入力です。画面の表示（「M1・架空データ専用」）だけが歯止めです。保管庫・版・イベントは追記専用のトリガーで、削除できません（削除・復旧はM2で未実装）。
- 修正案：混入時の手順（そのDBを丸ごと削除して作り直す。ログ・WALの扱いを含む）を、READMEに明記する。登録の画面に、架空データであることの確認を入れる。

### S-21【低】機能上の注意（安全側だが、運用で混乱しうる）

- 品質責任者が重大案件の保留を解除した後、だれかが再び「分析」を実行すると、規則に該当するため、再び保留になります（30_rpc.sql 107-110。安全側）。
- 承認済みの案を差し戻した後、同じ版を再提出すると、`approvals.version_id` の一意制約で、二度と承認できません（編集が必要。画面での説明がない）。
- 修正案：解除の後の再分析の扱い（解除の記録がある版では、規則による再保留をしない、など）を決める。差し戻しの後の手順を、画面で示す。

---

## 4. 確認事項ごとの回答（要約）

| 確認事項 | 回答 |
|---|---|
| 1. 権限昇格・迂回 | 関数の search_path・EXECUTE、表の権限、RLS、m1_login の保護は、適切です（§2）。RPCを経由しない直接の書き込みは、権限がないため不可能です。トリガーは、所有者・RPCの不具合に対する二重の防御として働いています（superuser での直接の書き込みの試験でも拒否）。各RPCの `_m1_require` は、役割の仕様と概ね一致しています。逸脱は、統括管理者の approve_learning・propose_learning（S-03）。m1_app 自体は、SET ROLE なしでは `m1_login_lookup` 以外を何もできませんが、SET ROLE と GUC で全員になりすませます（S-06）。 |
| 2. 安全要件のDB強制 | ①〜④・⑥は、成立しています。抜け道は、並行実行による状態の食い違い（S-02。投稿のゲートで止まる）です。⑤は、7状態・activeだけの参照・自動昇格なし・安全を緩める語の拒否は成立しています。一方、提案者＝確認者の未検査（S-04）と、承認者の上書き（S-05）があります。approved の後の保留は、コードは対応していますが、試験がありません（S-10）。 |
| 3. 顧客間の分離 | RPCでの導出（他顧客のIDは not found）、RLS、主要な複合外部キーは、成立しています。子表の一部は、RPCでの導出だけに依存しています（S-16）。 |
| 4. 認証・サーバー | scrypt・セッション・SameSite=Strict・X-M1・127.0.0.1・パラメーター化・esc は、適切です。問題は、Host・Origin の未検査と、公開された共通のパスワード（S-07）、試行の制限の迂回（S-12）、PostgreSQLのログの詳細（S-13）です。エラーの応答は、DBの拒否理由（個人情報を含まない）と、コードだけです。 |
| 5. 試験の十分さ | 偽陽性が5件あり、欠落が多数あります（S-10）。 |
| 6. 設計判断の逸脱 | D-9・Q24・Q16・D-10 は、未承認です（S-11）。拡張は、品質・継続学習・安全に必要な範囲に収まっています。ただし、統括管理者の権限の付与は、設計案を超えています（S-03）。 |
| 前提（架空・ローカル）が破れる経路 | 外部AI・Supabase・外部ネットワークへの接続のコードはありません。PostgreSQLは localhost だけです。破れる経路は、ブラウザ経由のDNSリバインディング＋公開パスワード（S-07）と、人による実データの入力（S-20）です。 |

---

## 5. 総合判定

**M1のDB・権限・認証：条件付き合格（ローカル・架空データでの試作・内部確認の継続に限る）**

- 高（S-01）が残っているため、**実機・実データへの接続、M2への進行は認めない**。
- M1の利用を続ける条件：S-07（Host・Originの検査と、パスワードの非公開化）を早期に実施すること。S-20の手順を明記すること。
- M2の前の条件：S-01の解消。S-02〜S-06・S-08〜S-10の解消（または経営判断での受容の明記）。S-11（D-9・Q24・Q16・D-10）の正式な承認。Supabase実機での確認（現状は判定不能）。
- この判定は「合格」ではない。判定不能の部分（Supabase実機・並行実行の実測・ブラウザでの実証）を、合格に読み替えないこと。
