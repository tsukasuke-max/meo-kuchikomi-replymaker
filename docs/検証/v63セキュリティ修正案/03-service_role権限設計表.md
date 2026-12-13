# 03 service_role 権限設計表（案。**未適用**）

- 作成日：2026-12-11
- 対象バージョン：統合版v6.3 → 修正版（案：v6.4）
- 根拠資料：01・02、統合版v6.3-DDL案.sql、移行仕様/37・38・39・41、検証/v63対応-期待値更新と検証計画/05・07
- 作成担当：Sonnet。独立レビューは別資料（06）
- 状態：設計案のみ。**RPC（書き込みの関数）の本実装は未着手のため、「書き込みは、関数経由」の範囲は、設計上の前提であり、確認できていない**。Supabaseでの動作は判定不能

## 1. 設計の考え方
- service_role は、サーバー側の信頼する資格情報。RLS（BYPASSRLS）は効かない。**読み取りは、DBのゲートでは止められない**（既知の残存リスク）。
- 方針：①**制御系（ゲート・受領・復旧監査・保管庫の更新・削除の実行）は、書き込みを関数に限定**（service_role の直接の書き込みを禁止）。②読み取りは、当面、許可（DBでは止められないため、明示して、運用で守る）。③通常の業務表の書き込みは、RPCの設計（未着手）と合わせて決定（判定保留）。
- 関数の実行は、所有者の権限（definer）で動くため、service_role に表の書き込み権限がなくても、関数経由の処理は成立する。

## 2. 読み取り

| 区分 | 情報 | 現状（v6.3） | 案 | 理由・条件 |
|---|---|---|---|---|
| 許可 | 業務データ（口コミ・返信案・店舗・顧客・スタッフ（person_ref を含む）・通知）、監査ログ | 全件 | **許可（変更なし）**。ただし、DBでは止められないため、ゲート閉鎖中も読めることを残存リスクとして明記 | AI処理（生成・検査）・投稿の準備・管理画面のサーバー側取得に必要 |
| 許可 | 保管庫の本文（content_blobs.body） | 全件 | 当面は許可。**選択肢R3で、本文の読み取りを、ゲート確認つきの関数に限定可能**（下の4章） | AI・投稿に必要。ゲート閉鎖中の読み取りは、止められない |
| 許可（読み取りのみ） | 復旧の情報：app_gate（key_fp を含む）、受領、復旧監査、バックアップ確認記録 | 全件（受領・復旧監査は authenticated も読める） | 許可。ただし、key_fp は、**authenticated からは読めないようにすることを提案**（鍵の推測検証に使えるため） | 状態の確認に必要。key_fp の公開は、Opus指摘（中） |
| 禁止（DBでは不可能） | ゲート閉鎖中の全表の読み取りの停止 | 不可（BYPASSRLS） | 不可のまま | 未解決の残存リスク。実動作の検証が必要（検証計画） |
| 禁止（既に実現） | 鍵そのもの（記録簿の鍵） | DBに保存しない | 変更なし | 引数に渡す際、ログ・統計への残りは別途確認 |

## 3. 書き込み

| 対象 | 現状（v6.3） | 案 | 修正 | 備考 |
|---|---|---|---|---|
| app_gate | 全権限（既定） | **禁止**（insert・update・delete・truncate）。変更は、recovery_* のみ | 修正3 | ゲートの改ざん・削除の防止 |
| erasure_journal_receipts | 直接の insert 可（update・delete はトリガーで拒否） | **禁止**。受領は record_journal_receipt のみ | 修正3 | 偽の受領・連番の水増しの防止 |
| recovery_audit_log | 直接の insert 可 | **禁止**。記録は recovery_* のみ | 修正3 | 偽の復旧監査の防止 |
| content_blobs の更新・削除 | 更新可（guard_blob は GUC のみ） | **禁止**（update・delete・truncate）。更新は erasure_apply（definer）のみ。insert は store_content | 修正4 | 保管庫の改ざん（匿名化名目の書き換え）の防止 |
| erasure_requests・erasure_targets・erasure_ledger・erasure_request_events | 直接の insert 可 | **判定保留**（削除要請の受付・承認のRPCの設計と合わせて決定）。ledger・events は、execute_erasure のみに限定する案 | — | 偽の要請を作って、erasure_apply を呼ぶ経路は、修正4で遮断 |
| system_state_events・backup_attestations | 直接の insert 可 | **判定保留**（運用開始の宣言・確認記録のRPCの設計と合わせて決定） | — | 運用開始の宣言の偽造（`operational_declared`）の影響を要確認 |
| 通常の業務表（reviews・reply_* 等） | 直接の insert・update 可 | **判定保留**（RPCの設計後。「書き込みは関数のみ」の方針とする場合は、取り上げる） | — | 現段階で一括の取り上げは、RPC未実装のため、判断できない |
| audit_log・追記専用の表 | トリガーで update・delete・truncate を拒否済み | 変更なし | — | 既に実現（service_role にも効く） |

## 4. ゲート閉鎖中に実行できる操作

| 操作 | 現状（v6.3） | 案 |
|---|---|---|
| 関数：begin_ai_call・create_post_attempt・store_content・prepare_erasure・record_journal_receipt・execute_erasure | 拒否（ゲート確認あり） | 変更なし |
| 関数：erasure_apply・collect_blob_ids | ゲート確認なし。service_role が直接実行可 | **service_role は実行不可**（修正4） |
| 関数：open_incident・record_system_action・apply_rule_version・rollback_rule・finalize_regression_run・set_client_production_mode・migrate_notifications_v63 等 | ゲート確認なし | **『閉鎖中に拒否すべきか』を、関数ごとに決める表が必要**（Opus指摘 O7。判定保留）。案：状態を変える関数は、閉鎖中は拒否。記録（record_system_action）は、閉鎖中も許可（復旧の記録のため） |
| 表の読み取り | 可（止められない） | 可（残存リスク） |
| 表の書き込み | 可（制御系を除き、判定保留） | 制御系は禁止。他は判定保留 |
| 復旧操作 | service_role は不可（revoke 済み） | 変更なし（recovery_operator のみ） |

利用者（authenticated）の許可関数 policy()・is_available() は、閉鎖中も値を返す（読み取りのみ・関数の仕様。Opus指摘：低）。

## 5. 復旧専用の操作（recovery_operator のみ）
recovery_check_journal・recovery_verify_journal・recovery_close_gate・recovery_reapply_entry・recovery_finish_reapply・recovery_open_gate・recovery_log。
- 前提：`session_user = 'recovery_operator'`＋操作者の識別名。Supabaseの接続経路（プーラー）で、session_user が想定どおりかは、**未確認（判定不能）**。
- 案：recovery_log の付与は、外すか、書ける操作の種類を限定（偽の監査記録を作れるため。Opus指摘：低）。
- 案：ゲートを開ける条件に、**記録簿の検証済みの最終連番と、受領・DBの状態の一致**を含める（Opus指摘 N4：空の記録簿で「検証→完了→開放」が通る）。

## 6. 削除処理を実行できる条件（案）
1. 削除の確定：`execute_erasure` のみ。条件：ゲートが開いている／`has_cap('erasure_execute')`（管理者）／別の管理者の承認／未実行・未却下／運用開始の宣言後は、記録簿の intent の受領と対象の指紋の一致／aborted でない。
2. 本文の変更：erasure_apply（所有者権限）のみ。service_role・利用者は、直接実行も、表の更新も不可（修正4）。
3. 復旧の再適用：recovery_operator の recovery_reapply_entry のみ（ゲートが閉鎖・記録簿の検証済み・鍵の指紋の一致）。
4. 限界：auth.uid は、セッションの設定値のため、直接のDB接続の service_role は、管理者を装える。承認の正当性は、DBでは保証できない（サーバー側の資格情報の管理）。

## 7. 必要な処理が成立するかの確認（設計上の評価。実機の確認は未実施）
| 処理 | 成立するか | 根拠・懸念 |
|---|---|---|
| AI処理（取得・生成・検査） | 成立（読み取りは許可。begin_ai_call・store_content は definer で書き込み） | 閉鎖中は拒否（意図どおり） |
| 投稿処理 | 成立（create_post_attempt は definer） | 同上 |
| 削除処理（通常） | 成立（execute_erasure が erasure_apply を所有者の権限で呼ぶ） | 要検証：definer から definer の呼び出しで、実行権限の確認が所有者で行われること（05 V4） |
| 復旧処理（再適用） | 成立（recovery_reapply_entry が erasure_apply を呼ぶ） | 同上。guard_blob の current_user 判定が、入れ子の definer で、所有者になること（要検証） |
| 運用開始の宣言・バックアップの確認記録 | 判定保留 | 書き込みの方式が未設計 |
| 通知の移行（migrate_notifications_v63） | 判定保留 | GUC（app.notif_migration）による保護。同様の GUC 依存（Opus指摘：低） |

## 8. 読み取りの制御に関する選択肢（判断が必要。未解決）
| 選択肢 | 内容 | 長所 | 短所 |
|---|---|---|---|
| R1 | 読み取りは、止められないことを、残存リスクとして受け入れ、運用（資格情報の管理・復元直後のサーバー停止）で守る | 変更が最小 | ゲート閉鎖中の読み取りは、DBでは防げない |
| R2 | サーバーの通常の処理には、BYPASSRLS のない専用ロール（app_server）を使い、ゲートの制限的ポリシーを効かせる | 閉鎖中の読み取りが、DBで止まる | 設計の大幅な変更。Supabaseでの運用方法は未確認 |
| R3 | 本文など機微な列を、ゲート確認つきの関数のみで読めるようにし、service_role の直接の select を取り上げる | 機微な情報のみ制御 | 関数の設計・性能。RPCの実装と合わせて決める必要 |
推奨（暫定）：当面は R1＋書き込みの禁止（修正3・4）。R2・R3は、RPCの設計時に、判断する。


## 追補（Opus 06 の指摘。案）
- **R4（追加の選択肢）**：BYPASSRLS は、RLSだけを迂回し、**表の権限は迂回しない**。ゲートの開閉（recovery_*）に合わせて、service_role の読み取り権限（grant/revoke）を切り替える方式なら、DB側でも閉鎖中の読み取りを止められる可能性がある（S20）。ただし、権限の変更は、実行中の処理・接続への影響、Supabaseでの可否が未確認。R1は、承認事項④（再適用待ちは、管理者を含め通常アプリから閲覧禁止）と食い違うおそれがあるため、R1を暫定推奨とした前の記載は、**R4の検討が終わるまで、保留に変更する**。
- 03の「削除処理は成立」は、本番で execute_erasure を呼ぶ経路（サーバー側のPostgREST・管理者のJWT）が未決定のため、**仮置き**（S22）。
- 問題3・4の経路Aは、service_role のキーだけで、HTTP（PostgREST）経由でも成立し得る（S1）。
