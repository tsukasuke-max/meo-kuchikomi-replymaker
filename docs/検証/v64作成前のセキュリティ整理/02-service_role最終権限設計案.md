# 02 service_role 最終権限設計案（v6.4の設計案。**未適用**）

- 作成日：2026-12-11
- 対象バージョン：統合版v6.3 → v6.4（未作成）
- 根拠資料：01（R1〜R4）、検証/v63セキュリティ修正案/01〜06、統合版v6.3-DDL案.sql、検証/検証用-環境の疑似定義.sql
- 作成担当：Sonnet。独立監査は 06（Opus）
- 状態：設計案のみ。**RPC（書き込みの関数）が未実装のため、「サーバーが呼ぶ関数」の一覧は未確定。本案は、その確定までの暫定の許可表**

## 1. 原則
1. **許可リスト方式**：service_role に付ける権限は、必要なものを明示して付与する（「全権限を既定で付与」を、v6.4では、`revoke all` の後に、必要な権限だけを付け直す）。将来の表・関数の既定の権限も、同様に絞る。
2. 権限の**切り替えはしない**（R4不採用）。ゲートの確認は、関数の中で行う。
3. 制御系・保管庫・監査は、**書き込みを definer 関数に限定**。
4. TRIGGER・TRUNCATE・REFERENCES・MAINTAIN（PG17）の権限は、**全表で、service_role から取り上げる**（S13）。
5. 通常運用の読み取りは、BYPASSRLS のため止められない。機微な列は、R3（関数経由）で守る。

## 2. 表の権限（service_role）

| 区分 | 対象 | select | insert | update | delete | truncate・trigger・references・maintain | 備考 |
|---|---|---|---|---|---|---|---|
| 制御系 | app_gate、erasure_journal_receipts、recovery_audit_log | 許可 | **禁止** | **禁止** | **禁止** | **禁止** | 書き込みは、definer 関数（record_journal_receipt・recovery_*）のみ。key_fp は、authenticated に非公開（案） |
| 保管庫 | content_blobs | **列を限定**（id、client_id、kind、status、digest、created_at、erased_at、erasure_request_id）。**body・hmac_key は禁止（R3）** | 禁止（store_content のみ） | **禁止**（erasure_apply のみ） | 禁止 | 禁止 | 本文の読み取りは、ゲート確認つきの読み取り関数（RPC設計と一体） |
| 保管庫 | anonymized_texts | 本文の列は禁止（R3） | 禁止（確認者・作成者の別人検査つきの関数のみ） | 禁止 | 禁止 | 禁止 | S16：匿名化文の注入の防止 |
| 削除関連 | erasure_requests、erasure_targets、erasure_request_events、erasure_ledger、erasure_external_tasks | 許可 | **判定保留**（受付・承認のRPCの設計に合わせる。ledger・events・external_tasks は、execute_erasure のみに限定する案） | 禁止（ledger・events は追記専用） | 禁止 | 禁止 | erasure_targets は、顧客の整合の検査が必要（04） |
| 状態・運用開始 | system_state_events、backup_attestations、policy_settings | 許可 | **判定保留**（宣言・確認記録のRPCの設計後） | 禁止 | 禁止 | 禁止 | operational_declared の偽造の影響を要確認 |
| 監査 | audit_log、system_action_log | 許可 | **禁止**（write_audit・record_system_action の definer のみ） | 禁止（追記専用） | 禁止 | 禁止 | S21：偽の監査行の防止 |
| 業務表 | reviews、review_revisions、reply_*、stores、clients、staff、notification_outbox 等 | 許可 | 判定保留（RPC設計後に「関数のみ」とする案） | 判定保留 | 判定保留 | 禁止（truncate・trigger・references・maintain） | 現段階では、DML は、既存どおり（RPC未実装のため） |

## 3. 関数の実行権限（service_role）
| 区分 | 関数 | 案 |
|---|---|---|
| 禁止 | **トリガー関数（戻り値が trigger の全関数）** | 実行権限を取り上げる（S13：処理を飛ばすトリガーの作成の防止）。pg_proc を条件にした一括処理が必要（`revoke ... on all functions` では絞れない） |
| 禁止 | erasure_apply、collect_blob_ids | 取り上げる（definer 関数からの呼び出しは、所有者の権限で成立） |
| 禁止 | recovery_*（8関数） | 既に取り上げ済み（recovery_operator のみ） |
| 許可（暫定） | begin_ai_call、create_post_attempt、store_content、prepare_erasure、record_journal_receipt、execute_erasure（ゲート確認あり） | 許可。execute_erasure は、呼び出し経路が未決定（04の S22） |
| 判定保留 | その他の内部関数（open_incident、record_system_action、apply_rule_version、rollback_rule、finalize_regression_run、set_client_production_mode、migrate_notifications_v63、erasure_status、erasure_targets_digest 等） | **「サーバーが呼ぶ関数」の許可リストを、RPC設計で確定**。それまでは、現状維持（ただし、閉鎖中に拒否すべき関数の表を作成） |

## 4. ゲート閉鎖中に実行できる操作（service_role）
- **拒否**（関数内のゲート確認）：begin_ai_call・create_post_attempt・store_content・prepare_erasure・record_journal_receipt・execute_erasure、**本文の読み取り関数**（R3）。
- **許可（止められない）**：機微でない表の読み取り。
- **不可**：制御系・保管庫の直接の書き込み、復旧操作、トリガーの作成。

## 5. 復旧専用の操作（recovery_operator のみ）
- recovery_check_journal・recovery_verify_journal・recovery_close_gate・recovery_reapply_entry・recovery_finish_reapply・recovery_open_gate・recovery_log。
- 案：recovery_log の付与は外す（偽の監査記録の防止）。署名を変更する場合、権限の一覧を更新し、**recovery_operator が実行できる関数の一覧を、名前で照合する試験**を追加（S19）。
- recovery_operator に、TEMPORARY・CREATE（public スキーマ）を付与しない。

## 6. 削除処理を実行できる条件（案）
| 経路 | 条件 | DB内部で保証できる | 外部（運用・記録簿）に依存 |
|---|---|---|---|
| 通常の削除 | execute_erasure のみ：ゲートが開いている／管理者の権限／**別の管理者**の承認／未実行・未却下／運用開始の宣言後は、記録簿の intent の受領と対象の指紋の一致／aborted でない／**対象の顧客が、要請の顧客と一致（04：未実装の検査）** | 左の各条件（受領は、サーバーの申告として記録される） | 受領の真正性（記録簿に実際に書かれたか）。承認者の同一性（auth.uid は、セッション設定値） |
| 復旧の再適用 | recovery_reapply_entry のみ：ゲートが閉鎖／記録簿の連鎖が検証済み／鍵の指紋が一致 | 左の各条件 | 記録簿の内容の真正性（外部の固定点が必要）、鍵の管理 |
| 直接実行・直接更新 | **誰も不可**（erasure_apply の実行権限なし、content_blobs の更新権限なし、guard_blob の所有者確認） | 権限・トリガー（S13対策込み） | — |
| 偽の要請を作る | erasure_requests・targets への insert は、判定保留（RPC設計）。ただし、execute_erasure の承認・受領の条件を満たさないと、削除は確定しない | 承認・受領の確認 | — |

## 7. 必要な処理が成立するかの確認（設計上。実機は未確認）
| 処理 | 評価 |
|---|---|
| AI処理 | 本文の取得は、読み取り関数経由が前提。**設計が必要（RPC未実装）**。開放時は成立、閉鎖時は拒否 |
| 投稿処理 | create_post_attempt は definer。投稿前の本文参照は、読み取り関数経由 |
| 削除処理 | execute_erasure が erasure_apply を所有者の権限で呼ぶ。**要検証**（definer の入れ子で、実行権限・guard_blob の所有者確認が、期待どおりか） |
| 復旧処理 | 同上（recovery_reapply_entry → erasure_apply） |
| 運用開始の宣言・確認記録 | 書き込みの経路が未設計（判定保留） |

## 8. 限界（DBでは保証できない）
- 機微でない読み取りの停止（R1の範囲）。
- service_role の資格情報で、直接のSQL接続が可能な場合の、auth.uid の偽装（承認者の偽装）。HTTP（PostgREST）経由では、service_role のキーに、sub claim がないため、auth.uid が NULL になり、has_cap が偽になる可能性（**execute_erasure を HTTP の service_role から呼べない＝経路が未決定**）。
- 受領・記録簿の真正性。


## 訂正（Opus監査 06）
- 6章の「別の管理者の承認」を DB が保証する、とした記述は、**成り立たない**（05 の U20：承認行の actor は任意）。承認行の作成を承認用の関数に限定し、直接の insert を取り上げる修正が前提。
- 1章の「許可リスト方式」は、**関数については、拒否リストのまま**で、矛盾していた（Opus指摘）。関数も許可リストにするには、「サーバーが呼ぶ関数」の確定（RPC設計）が前提。
- 2章の MAINTAIN の取り上げは、PostgreSQL 15・16 では構文エラーになる（Opus指摘）。対象のバージョン（17）に限定して記載する。


## 更新（2026-12-12：承認事項④の決定）
ユーザーが、**メタデータも保護対象に含める**方針を決定した（区分：本文・個人・顧客情報／顧客に紐づく履歴・通知／稼働状況の最小限／復旧情報は recovery_operator 経路／閉鎖中は、管理者も顧客情報を読めない）。R3を基本案とし、追加設計を行う。詳細は `検証/v64メタデータ保護方針/01〜05`。**本資料の、「R1（メタデータは閉鎖中も読める）を受け入れる」旨の記載は、この決定により、置き換えられた**（R4は、引き続き不採用）。
