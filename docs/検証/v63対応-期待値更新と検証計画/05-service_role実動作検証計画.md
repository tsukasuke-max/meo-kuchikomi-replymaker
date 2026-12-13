# 05 service_role実動作検証計画（未実施）

- 作成日：2026-12-11
- 対象バージョン：統合版v6.3
- 根拠資料：統合版v6.3-DDL案.sql（ゲート・RLS・権限・復旧関数）、検証/T14、検証/検証用-環境の疑似定義.sql、移行仕様/38・39（6章 D4）・41・42
- 作成担当：Sonnet（Opusの指摘を反映。指摘の出所は 42・07）
- 状態：**計画のみ。読み取り試験は実施していない**。通常のPostgreSQLの疑似定義での計画であり、Supabaseの service_role・PostgREST・JWT の挙動は**判定不能**

## 0. 重要：確認済みの範囲と未確認の範囲を混同しない
| 事項 | 状態 |
|---|---|
| service_role に BYPASSRLS の設定がある（rolbypassrls＝t） | 設定を確認済み（D4・39章6） |
| ゲート閉鎖中に service_role が**実際に何を読めるか** | **未確認**（BYPASSRLS の設定だけでは確定しない。関数・ビュー・権限・トリガーの影響があるため）。T14は、閉鎖中の reviews の読み取り・audit_log の削除の拒否を一部確認したのみ（網羅的でない） |
| service_role が app_gate・受領・復旧監査へ直接書き込めるか | **未確認**（Opus指摘：可能性が高い） |
| **service_role の読み取り制御は未解決**。実動作の検証が完了するまで、解決済みと扱わない | 残存リスク |

## 1. 事前条件（実施時）
- **新しい**検証用DB（承認が必要。既存の pgverify_v63・pgverify_v63_restore は使わない・変更しない）。初期化→疑似定義→v6.3→架空データ
- 架空データ：顧客A・B、各々のスタッフ（管理者2・品質責任者・操作者）・口コミ・返信・本文・削除要請・通知・記録簿の受領
- 疑似ロールのみ使用。本番・Supabaseの資格情報は使わない。service_role は疑似環境では NOLOGIN のロールを SET ROLE で使う（session_user・current_setting('role') が Supabase と異なる限界）
- localhostのみ。外部送信なし

## 2. 試験項目（10項目＋追加3）
各項目で、**取得できた情報の種類・列・件数**を記録する（値そのもの＝本文・仮名・鍵は資料に書かない）。判定は、予想（仮説）との差で記録する。

### 4-1 ゲート開放時（基準線）
手順：app_gate.open＝true の状態で、service_role が全138表を読む（件数・列）。顧客A・Bの全件が読めることを基準線として記録。

### 4-2 ゲート閉鎖時
手順：`recovery_close_gate`（recovery_operator）で閉鎖→同じ読み取りを再実行。予想：全表が読める（BYPASSRLS）。**読めた場合、取得可能な情報を表にして明記**：本文（content_blobs.body）、口コミ・返信、顧客名・店舗、スタッフ（person_ref を含む）、削除要請（subject_hmac）、受領（記録簿の仮名・指紋）、監査ログ、通知、設定値、key_fp。機微度（本文／個人に関わる仮名／管理情報／復旧情報）で分類。

### 4-3 顧客A・Bのデータ
手順：service_role が、顧客の絞り込みなしで、顧客Aと顧客Bの両方を同時に読めるか。予想：両方読める（顧客分離は service_role には効かない）。**読めた範囲を明記**（RLSポリシーは service_role に対して無効。複合外部キーは制約なので、書き込み時には service_role にも効く）。

### 4-4 通常利用者との比較
管理者・品質責任者A・操作者A・品質責任者B（authenticated）と service_role を、同じ表・同じ問い合わせで比較。閉鎖中：authenticated は全表0件（T14で10表確認＋今回は全138表に拡大）、app_gate のみ1件。

### 4-5 表への直接アクセス
138表を、開放時・閉鎖時の両方で、select／insert／update／delete の権限を含めて確認。追記専用トリガー・監査トリガー・guard（content_blobs の guard_blob）が、service_role の書き込みに効くか。

### 4-6 ビュー経由
全ビュー（14。security_invoker）：ビューは呼び出し者の権限で評価される。service_role で参照した結果（RLS迂回の継承）と、ビューの所有者・security_invoker の設定、ビュー内の関数呼び出し（has_cap など、ゲート確認を含む関数が NULL・偽を返す影響）を確認。ゲート閉鎖中に、ビューが空になるか・全件になるかを記録。

### 4-7 関数経由
- 通常関数（SECURITY INVOKER）：service_role の権限で実行。RLS迂回。
- SECURITY DEFINER 関数（内部36）：所有者権限で実行（所有者は postgres、BYPASSRLS）。確認事項：①実行権限（service_role のみ。authenticated・anon・PUBLIC なし）②search_path（`set search_path = public` が設定されているか。拡張関数（pgcrypto：digest・hmac）の schema の違い）③内部の権限確認（has_cap・app_can_access・ゲート確認の有無）。
- **関数ごとに『閉鎖中に拒否すべきか』を、実施前に表にして承認を得る**（Opus指摘 O7）。ゲート確認があるのは store_content・create_post_attempt・begin_ai_call・execute_erasure・prepare_erasure・record_journal_receipt。確認がないのは erasure_apply・collect_blob_ids・erasure_status・erasure_targets_digest・open_incident・record_system_action など。
- 特に **erasure_apply の直接実行**（権限・承認・ゲート・受領の確認なしに削除できる）。guard_blob が設定値 app.erasing に依存することの確認。

### 4-8 復旧用情報
- 復旧用関数8件（recovery_guard、recovery_log、recovery_close_gate、recovery_check_journal、recovery_verify_journal、recovery_reapply_entry、recovery_finish_reapply、recovery_open_gate）：service_role・authenticated・anon から実行できないこと（**8関数すべて**を明示的に確認）。recovery_operator のみ実行可（recovery_guard は内部用）。
- 復旧に必要な情報：app_gate（open、reason_code、journal_verified_at、reapply_ok_at、key_fp、applied_journal_seq）、erasure_journal_receipts、recovery_audit_log、backup_attestations。誰が、どの経路で、読める・書けるかを一覧化。
- 鍵そのものが DB にないこと。key_fp（全利用者が閉鎖中も読める。鍵の推測検証に使える値）の取り扱い。仮名（HMAC）から、鍵なしで元のIDに戻せないこと。
- **追加：service_role による app_gate の更新（ゲートを開ける・reapply_ok_at・applied_journal_seq の書き換え）、受領の偽の挿入、復旧監査への偽の挿入**（Opus指摘 O1。予想：できる。DB側では防げない）。
- 復旧関数の引数（鍵）が、pg_stat_activity・pg_stat_statements・エラー時の文のログに残るか。recovery_log の理由の無加工保存。recovery_log の付与（偽の監査記録を作れる）。

### 4-9 AI処理・投稿処理への影響
| 処理 | 確認 |
|---|---|
| AIによるデータ取得 | 関数（begin_ai_call）はゲート確認あり→閉鎖中に拒否。**表の直接の読み取りは、DBでは止められない**（アプリの設計に依存） |
| AIによる文章生成 | 生成結果の保存（store_content）はゲート確認あり→拒否 |
| 投稿処理・投稿前のデータ参照 | create_post_attempt はゲート確認あり→拒否。投稿前の参照（返信本文・口コミ）は、service_role なら閉鎖中も読める |
| ゲート閉鎖中の処理 | 拒否された処理の扱い（キューに残す・失敗として記録）。通知の送信処理（pg_cron 等）が閉鎖中に動くか |
| エラー時の再試行 | 拒否後の再試行で、二重の処理・部分的な書き込みが残らないこと（冪等性） |
| 復旧処理 | 復旧中（再適用）に、通常処理が割り込めないこと。復元直後は、検知までゲートが開いている窓 |

### 4-10 検証後の取り扱い
- 架空データ・検証用DB：結果の記録後も**削除しない**（削除は別途承認）。ただし、疑似ロールは NOLOGIN 化し、パスワード・ダミー鍵は破棄（再生成）。
- 資格情報：`C:\Users\info\pgverify\work\` に置き、内容を表示・記録・Git・ログに出さない。本番データ・本番資格情報は使わない。
- ログの保管：接続・実行のログに、鍵・本文が残っていないことを確認してから保管。
- 結果の保存：資料には、取得できた『情報の種類』『列』『件数』のみを記載。値（本文・仮名・鍵）は書かない。

### 追加：その他の経路
postgres（所有者・BYPASSRLS）、Supabaseのダッシュボード・SQLエディタ、バックアップ・PITR・リードレプリカ・pg_dump・ログ転送。いずれも DB のゲートでは制御できない。

### 追加（Opus 07 の指摘）
- 閉鎖中に service_role が表へ直接書き込んだ場合の、トリガーの連鎖（状態遷移・事案・通知）と、閉鎖をまたぐ投稿の扱い（N6）
- SECURITY DEFINER 関数の search_path に pg_temp が末尾に置かれていない（一時表による置き換え）の再現可否（N1。**DDL修正の検討事項。判定保留**）
- 復元を検知する基準の連番が、呼び出し側の申告値であること（N2）。ゲートを開ける条件が記録簿の内容に結び付いていないこと（N4）
- 利用者に許可した8関数のうち policy()・is_available() は、閉鎖中も値を返す
- 新しい検証用DBでは、pg_hba の設定変更が必要（recovery_operator が接続できない。N7）→ 承認事項に追加

## 3. 判定の方針
- 「service_role が閉鎖中も読める」ことは、設計上の既知のリスク。合否ではなく、**読める範囲の確定**を結果とする。
- ゲート確認が必要と承認された関数が、閉鎖中に動いた場合は不合格（DDL修正案を提示）。
- Supabaseは判定不能。通常のPostgreSQLの結果で代替しない。

## 4. 残存リスク（未解決）
1. **service_role の読み取り制御は未解決**。ゲートは、DBからは止められない。
2. **service_role の書き込み制御も未解決**（app_gate の改ざん、erasure_apply の直接実行、受領・復旧監査の偽の挿入）。「削除記録の先行永続化」は、サーバーが execute_erasure を通ることが前提。
3. 対策の候補（検討のみ・未実装）：service_role の鍵を、再適用待ちの間、運用で停止・ローテーション／復元直後はアプリを止める／用途を関数経由に限定／BYPASSRLS のない専用ロールをアプリに使う／app_gate・受領・復旧監査の書き込み権限の剥奪と監査トリガー／erasure_apply の service_role 権限の剥奪／recovery_log の付与の見直し。
4. 受領は、サーバーの申告に依存（R1）。

## 5. 実施前に必要な承認
1. 新しい検証用DBの作成（名前・フォルダ）
2. 閉鎖状態を作る操作と、service_role での全表の読み書きの試験の実施
3. 『閉鎖中に拒否すべき関数』の表
4. 結果の公開範囲（機微な値を含めない前提）
5. 新しい検証用DBへの、recovery_operator の接続許可（pg_hba の変更）
