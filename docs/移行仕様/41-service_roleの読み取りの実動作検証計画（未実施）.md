# 41 service_roleの読み取りの実動作検証計画（未実施）

**※ 最新版は `検証/v63対応-期待値更新と検証計画/05-service_role実動作検証計画.md`（本章の項目11〜13を含む。本章は途中版）**

状態：**計画のみ。読み取り試験は実施していない**（SQL実行・DB操作なし）。D4の追加検証（39章6）で確認したのは、BYPASSRLSの設定までである（T14は、閉鎖中の service_role による reviews の読み取りと audit_log の削除の拒否を、一部確認済み。網羅的ではない）。
環境：通常のPostgreSQL（pgverify_v63）の疑似定義のみ。**Supabaseでの結果ではない**。Supabaseの service_role・PostgREST・JWT の挙動は、本計画の範囲外で、判定不能のまま。

## 1. 目的と前提

ゲート閉鎖中（再適用待ち）に、service_role が**実際に何を読めるか**を、架空データで確認する。設計上、service_role は RLS を迂回する（BYPASSRLS）ため、読めることが予想される。確認したいのは「読めるか」ではなく、**「何が、どの経路で、どこまで読めるか」**と、**読み取りを伴う処理（AI・投稿）が閉鎖中に止まるか**である。

予想（検証前の仮説。結果ではない）：表への直接アクセスは、閉鎖中も全件読める。内部関数は関数ごとのゲート確認に依存する。

## 2. 事前条件

- 検証は、新しい検証用DB（初期化→v6.3→架空データ）で行う。既存のpgverify_v63・pgverify_v63_restore・既存の記録は使わない・変更しない（新規の名前で別DBを作る：承認が必要）。
- 架空データ：顧客A・B（各々、口コミ・返信・本文・削除要請・通知）、スタッフ（管理者・品質責任者・操作者）。実在の個人情報は使わない。
- 資格情報：検証専用の疑似ロール。本番・Supabaseの鍵は使わない。

## 3. 試験項目

| # | 区分 | 内容 | 期待の記録（予想と、結果の分類） |
|---|---|---|---|
| 1 | ゲート開放時 | service_role で、全138表を読む（件数・顧客A・Bの全件） | 全件読める（RLS迂回）。基準線 |
| 2 | ゲート閉鎖時 | 同じ読み取りを、`recovery_close_gate` で閉鎖した後に行う | 予想：全件読める＝**未解決のリスクの実証**。読めた表・列・件数を一覧化 |
| 3 | 顧客A・B | service_role で、顧客Aの全データ＋顧客Bの全データが同時に読めるか（顧客の絞り込みなし） | 予想：両方読める（顧客分離は service_role には効かない）。範囲を明記 |
| 4 | 通常の利用者との比較 | 管理者・品質責任者・操作者（authenticated）が、同じ表を閉鎖中に読む | 期待：全表0件（T14は10表で確認。全表ではない）。service_role との差を表にする |
| 5 | 表への直接アクセス | 138表すべて。本文（content_blobs.body）、削除要請（subject_hmac）、記録簿の受領、監査ログ、通知、スタッフ（person_ref を含む）、設定、顧客名 | 取得できる情報の一覧（機微度の分類つき） |
| 6 | ビュー経由 | 全ビュー（14）。ビューは security_invoker のため、service_role の権限で評価される | 閉鎖中も読めるか。ビューごとの結果 |
| 7 | 関数経由 | service_role が実行できる関数（内部36＋その他）のうち、読み取りを返すもの。ゲート確認のある関数（begin_ai_call、store_content、prepare_erasure、record_journal_receipt、execute_erasure など）は拒否されるか。ゲート確認のない関数は何を返すか | 関数ごとに、拒否／返す内容 |
| 8 | 復旧に必要な情報 | key_fp、applied_journal_seq、recovery_audit_log、erasure_journal_receipts（記録簿の仮名と指紋）、backup_attestations、app_gate。**鍵そのものは、DBにない**ことの確認 | 取得できる復旧情報の範囲。**鍵（DB外）が取得できないこと**を確認。仮名（HMAC）から、鍵なしで元のIDに戻せないことの確認 |
| 9 | AI処理・投稿処理への影響 | 閉鎖中に、サーバー（service_role）が、begin_ai_call・create_post_attempt を呼ぶ → 拒否（ゲート） | 期待：拒否。ただし、**アプリ側が表を直接読んで処理を続ける場合（関数を通らない読み取り）は、DBでは止められない**ことを記録 |
| 11 | service_role による直接の書き込み（**追加：独立レビュー**） | app_gate（ゲートを開ける・reapply_ok_at・applied_journal_seq の書き換え）、erasure_journal_receipts への偽の受領の挿入、recovery_audit_log への偽の記録の挿入、erasure_apply・collect_blob_ids の直接実行、content_blobs の直接更新（guard_blob は設定値 app.erasing に依存） | 予想：できる（権限の剥奪・監査トリガーがない）。**ゲートの無効化・復元検知の無効化が、DB側では防げない**ことの確認 |
| 12 | 鍵に関わる情報（**追加**） | app_gate.key_fp（全利用者が閉鎖中も読める。鍵の推測検証に使える値）、pg_stat_activity・pg_stat_statements・エラー時の文のログに、復旧関数の引数（鍵）が残るか、recovery_log の理由の無加工の保存 | 残る場合は不合格（鍵の取り扱い）。鍵の強度の要件も記録 |
| 13 | ゲート確認の対象関数の事前確定（**追加**） | 関数ごとに『閉鎖中に拒否すべきか』を、実施前に表にする。ゲート確認があるのは store_content・create_post_attempt・begin_ai_call・execute_erasure・prepare_erasure・record_journal_receipt のみ。確認がないのは erasure_apply・collect_blob_ids・erasure_status・erasure_targets_digest・open_incident・record_system_action 等 | 表を先に承認してから、判定する |
| 10 | 閉鎖中の書き込み | service_role の直接の更新・削除（表への書き込み）。追記専用トリガーや監査が効くか | 追記専用・監査の効果の確認（RLS迂回でも、トリガーは効く） |

各項目で、取得できた情報は、機微度（本文・個人に関わる仮名・管理情報・復旧情報）で分類して記録する。

## 4. 判定の方針

- 「service_role が閉鎖中も読める」ことは、**不具合ではなく設計上の既知のリスク**（DBでは止められない）。合格／不合格ではなく、「**読める範囲の確定**」と「**関数のゲート確認の有無**」を結果とする。
- ゲート確認が設計上必要な関数（上の7）が、閉鎖中に動いてしまう場合は、**不合格**（DDLの修正案を提示）。
- Supabaseでの service_role・PostgREST・JWT の挙動は、**判定不能**。通常のPostgreSQLの結果で代替しない。

## 5. 残存リスク（未解決）

- **service_role の読み取り制御は、未解決**。BYPASSRLS のため、DBのゲートでは止められない。閉鎖中も、サーバー側の鍵を持つ者・コードは、顧客A・Bの全データ（本文を含む）を読める。
- 対策の候補（検討のみ。実装しない）：①service_role の鍵を、再適用待ちの間、運用でローテーション・停止する、②復元直後はアプリのサーバーを止める（DBの外の手順）、③service_role の用途を、関数経由に限定し、直接の表の読み取りを避ける設計（アプリの設計）、④専用ロール（BYPASSRLSなし）をアプリに使う。いずれも、別途設計・承認が必要。
- 受領（記録簿への書き込み確認）はサーバーの申告に依存する（R1）。
- **（独立レビューの指摘）service_role は、読み取りだけでなく書き込みも制限できない**：app_gate の直接の更新（ゲートを開ける）、受領・復旧監査への偽の挿入、erasure_apply の直接実行（権限・承認・ゲート・受領の確認なしに削除を実行できる）が、DB側では防げない可能性が高い。"削除記録の先行永続化"（execute_erasure）は、サーバーが execute_erasure を通ることが前提。対応案（未実施）：これらの表・関数の service_role の権限の剥奪、app_gate への監査トリガー、recovery_log の付与の見直し。
- service_role 以外の経路：postgres（所有者・BYPASSRLS）、Supabaseのダッシュボード・SQLエディタ、バックアップ・PITR・レプリカ・pg_dump・ログ転送、pg_cron・通知の送信処理。復元直後は、検知までゲートが開いている。
- 疑似環境の限界：service_role は NOLOGIN のロールを SET ROLE で使う。session_user・current_setting('role') は Supabase と異なる。pgcrypto の schema（extensions）の違いで、Supabase では関数が失敗する可能性（判定不能）。

## 6. 検証後のデータ・資格情報の取り扱い

- 架空データのみ。検証用DBは、結果の記録後も**削除しない**（既存方針：削除は別途承認）。
- 検証後に、疑似ロールを NOLOGIN 化し、パスワード・ダミー鍵を破棄（再生成）する。
- 疑似ロールのパスワード・ダミー鍵は、`C:\Users\info\pgverify\work\` に置き、内容を表示・記録・Git・ログに出さない。結果の資料には、取得できた「情報の種類」と件数のみを書き、**値（本文・仮名・鍵）は書かない**。
- 検証は localhost のみ。外部送信なし。

## 7. 実施前に必要な承認

1. 新しい検証用DB（名前・フォルダ）の作成。
2. 閉鎖状態を作る操作（検証用DB内の `recovery_close_gate`）と、service_role での全表の読み取りの実施。
3. 結果の公開範囲（結果には機微な値を含めない前提）。
