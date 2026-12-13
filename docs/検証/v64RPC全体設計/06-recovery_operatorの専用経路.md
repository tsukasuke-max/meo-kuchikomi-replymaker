# 06 recovery_operator の専用経路

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3（変更していない）→ v6.4の設計（未作成）
- 根拠資料：統合版v6.3-DDL案.sql（recovery_* 5170〜5290行付近）、検証/v64メタデータ保護方針/03、検証/v64作成前のセキュリティ整理/03・04・06、検証/v63セキュリティ修正案/02
- 作成担当：Sonnet（独立レビューは 09）
- 状態：設計のみ。Supabaseの接続経路（プーラー）での session_user は、判定不能

## 1. 構成（R：12）
| 区分 | 関数 | 内容 |
|---|---|---|
| 操作（7） | recovery_close_gate・recovery_check_journal・recovery_verify_journal・recovery_reapply_entry・recovery_finish_reapply・recovery_open_gate・recovery_log | 既存（v6.3）。**修正（前回の案）**：check・finish は、記録簿（全行）と鍵を引数に取り、DB内で連鎖と照合を検証（連番の申告値をやめる）。open の条件に、finish の成立と照合の成立を含める。recovery_log は、付与の見直し（偽の監査記録の防止） |
| 読み取り（5） | recovery_status・recovery_list_receipts・recovery_audit_tail・recovery_backup_status・recovery_erasure_summary | 新規。メタデータ保護方針 03 のとおり。返す情報は、ゲートの詳細・受領（要請ID・段階・連番・ハッシュ）・復旧監査の直近・バックアップ確認の状態・削除の件数。**顧客・口コミ・本文・スタッフの識別子は返さない** |
| 内部 | recovery_guard | session_user ＝ recovery_operator と、操作者の識別名の形式 |
- すべて、SECURITY DEFINER・`set search_path = public, pg_temp`。**ゲートに非依存**（閉鎖中も動く）。**読み取りも、復旧監査に記録**（誰が、何を、いつ見たか）。

## 2. 権限
| ロール | 権限 |
|---|---|
| recovery_operator | R の関数の EXECUTE のみ。表の権限なし。スキーマ public の CREATE・TEMPORARY なし。pg_hba で、復旧用のデータベースからの接続のみ（ネットワークの制限も） |
| service_role・authenticated・anon | R の実行権限なし。R の表（app_gate の詳細・受領・復旧監査・バックアップ確認・運用開始の記録・削除の台帳・外部タスク）の SELECT なし（app_gate の3列のみ公開） |

## 3. 復旧の流れと、RPCの関係
1. **検知**：recovery_check_journal（記録簿の全行と鍵を渡す）→ 復元の検知・受領の照合の失敗・記録簿の不正で、ゲートを閉じる。通常のRPC（H・J）は、すべて、拒否される。
2. **確認**：recovery_status・recovery_list_receipts・recovery_audit_tail で、状態を確認（読み取り専用）。
3. **検証**：recovery_verify_journal（鍵つきHMACの連鎖）。
4. **再適用**：recovery_reapply_entry を、記録簿の intent ごとに（顧客の取り違えを防ぐ検査：対象の口コミの顧客が1つでない場合は、拒否）。内部で、erasure_apply（I）を呼ぶ。
5. **完了確認**：recovery_finish_reapply（記録簿の全 intent が、再適用済みであること。要請がDBにない intent は、未完了として扱う：前回のC2）。
6. **開放**：recovery_open_gate（完了確認の成立が条件）。以降、通常のRPCが動く。

## 4. 取得できる情報の範囲（判定保留を含む）
| 情報 | 返す／返さない | 備考 |
|---|---|---|
| ゲートの状態（open・reason_code・changed_at・検証時刻・完了時刻・連番）、key_fp の有無 | 返す（key_fp の値は、返さない） | 低リスク |
| 受領：要請ID（UUID）・段階・連番・ハッシュ・指紋・時刻 | 返す | 記録簿との照合に必要。識別子は、顧客・口コミに直接は結びつかない（要請IDで、要請に結びつくが、要請の内容は返さない） |
| 復旧監査：操作者の識別名・操作・結果コード・時刻 | 返す | |
| **復旧監査の ref_token（記録簿の仮名）** | **判定保留** | 記録簿との照合に便利だが、仮名は、鍵があれば、特定可能。要判断 |
| バックアップ確認：有効期限・保持日数・PITR | 返す | |
| **バックアップ確認の確認者・根拠の参照** | **判定保留** | 担当者の特定に当たる。要判断 |
| 削除の件数（日別・状態別）・外部タスクの件数 | 返す（識別子なし） | |
| 顧客名・口コミ・本文・スタッフ・要請の理由 | **返さない** | |

## 5. 残る限界
- 記録簿の全行を引数に渡す方式は、**鍵（引数）がログ・統計に残る問題**（前回のS11）が残る。バインドパラメータ・ログ設定の運用で対応（未確認）。
- recovery_operator の資格情報の管理・操作者の本人確認（識別名は、形式のみ検査）。複数人の運用の記録は、運用。
- 記録簿・DBの同時の巻き戻しは、検知できない（外部の固定点）。
