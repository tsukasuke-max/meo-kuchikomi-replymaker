# 03 recovery_operator 経路の設計（復旧情報の取得）

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3 → v6.4の設計（未作成）
- 根拠資料：統合版v6.3-DDL案.sql（recovery_* 8関数：5170〜5290行付近、権限 5449〜5465行）、検証/v64メタデータ保護方針/01・02、検証/v64作成前のセキュリティ整理/03・04・06
- 作成担当：Sonnet（独立レビュー未実施）
- 状態：設計案のみ（DDL・SQL実行なし）。**Supabaseの接続経路（プーラー）で session_user が想定どおりかは、判定不能**

## 1. 要件（ユーザーの区分④）
復旧に必要な情報は、**通常の管理者画面や service_role 経由ではなく、専用の recovery_operator 経路**で取得する。service_role・通常アプリからは、R 区分の表を直接読めない（02）。

## 2. 現状（v6.3）
- recovery_operator：表の権限なし。実行できるのは、recovery_log・close_gate・check_journal・verify_journal・reapply_entry・finish_reapply・open_gate の7関数（recovery_guard は内部用）。すべて、`session_user = 'recovery_operator'` と操作者の識別名を要求し、復旧監査（recovery_audit_log）に記録する。
- **読み取り専用の関数がない**：復旧の判断に必要な情報（ゲートの詳細・受領の一覧・復旧監査・バックアップ確認記録・運用開始の状態）を、recovery_operator が、直接の表の読み取りなしに取得する手段がない（現状は、関数の戻り値に含まれる一部のみ）。
- 現状は、受領・復旧監査は、authenticated も読め（DDL 5451行）、`app_gate` は全列が全利用者に見える（key_fp を含む）。service_role も、全部読める。→ **R 区分が、通常経路から読める状態**。

## 3. 案：読み取り専用の関数（recovery_operator のみ実行可）
すべて、SECURITY DEFINER・`session_user = 'recovery_operator'` の確認・復旧監査への記録（読み取りも記録）・返す列の限定。**ゲートの開閉に依存しない**（閉鎖中も動く）。

| 関数（案） | 返す情報（最小限） | 返さない情報 |
|---|---|---|
| recovery_status() | ゲートの開閉・理由コード・変更時刻・検証時刻・再適用完了時刻・applied_journal_seq・key_fp の**有無**（値は返さない）・運用開始の宣言の有無 | key_fp の値、顧客名・スタッフ |
| recovery_list_receipts(p_after_seq, p_limit) | 受領：要請ID（UUID）・段階・連番・entry_hash・targets_digest・記録時刻（記録簿との照合に必要） | 顧客ID・口コミID・本文・理由 |
| recovery_audit_tail(p_limit) | 復旧監査の直近の行：操作者の識別名・操作・結果コード・時刻（params_digest・detail は、鍵・件数を含まないもののみ） | 鍵・仮名（ref_token は、記録簿との照合に必要なため、**要判断**） |
| recovery_backup_status() | バックアップ確認記録：有効期限・保持日数・PITR の有無（確認者・根拠は、**要判断**：担当者の特定に当たる） | 確認者の氏名・根拠の参照 |
| recovery_erasure_summary() | 削除の件数（日別・状態別）・期限到来の外部タスクの件数。**顧客・要請の識別子は返さない** | 要請・顧客・口コミの識別子 |

- 追加するのは、読み取り専用の関数（上の5つ。数は変わりうる）。**T09 の「復旧用関数8件」は、8＋追加分になる**（期待値の更新が必要）。
- 戻り値は、**集計値と、記録簿との照合に必要な識別子（要請ID・ハッシュ）のみ**。顧客・口コミ・本文は、復旧の判断に不要なため、返さない。再適用（recovery_reapply_entry）は、記録簿の仮名（HMAC）で、DB内の口コミを特定するが、**識別子を、呼び出し側に返さない**（現状も、件数のみを返す：確認済み）。

## 4. 権限の設計
| ロール | R 区分の表 | recovery_* の関数 | 通常の関数 |
|---|---|---|---|
| recovery_operator | **直接の SELECT なし**（関数経由のみ） | 実行可（読み取り・操作とも）。**public スキーマへの CREATE・TEMPORARY は付与しない**（前回の修正1） | 実行不可 |
| service_role | **なし**（R は読めない。app_gate の3列のみ S1） | **実行不可**（現状どおり） | 02の案 |
| authenticated | **なし**（受領・復旧監査の select grant を**取り上げる**。app_gate は3列のみ） | 不可 | 8関数のみ（ゲート確認の見直し：01の4章） |
| anon | なし | なし | なし |

- 現状 authenticated に付与されている受領・復旧監査の select（DDL 5451行）は、**R 区分に反するため、取り上げる**。
- 復旧の運用者以外（通常の管理者）が、復旧状況を確認する必要がある場合は、S1（ゲートの開閉・理由コード）のみ。詳細は、recovery_operator の画面・手順で行う（通常の管理者画面には出さない）。

## 5. 復旧中（ゲート閉鎖中）の整合
- 復旧の関数は、ゲートに依存しない（閉鎖中も動く）。**ゲート閉鎖中に、復旧の関数が参照する表（reviews・erasure_requests 等）は、definer 関数の所有者権限で読む**（service_role の権限と無関係）。したがって、service_role の SELECT を取り上げても、復旧の機能は影響を受けない（**要検証：入れ子の definer、`revoke all` 後の権限の再付与の影響**）。
- 閉鎖中の「読み取り」関数も、復旧監査に記録する。復旧監査の書き込みは、recovery_* の definer のみ（service_role・authenticated の書き込みは、取り上げる：前回の修正3）。

## 6. 未解決・要判断
1. recovery_audit_tail の ref_token・recovery_backup_status の確認者・根拠を、返すか（担当者の特定・仮名）。
2. recovery_operator が複数人の場合の、操作者の識別名の管理（recovery_guard は、識別名の形式のみ検査し、本人確認はしない）。
3. Supabaseでの recovery_operator の作成・接続（プーラー・session_user）：判定不能。
4. 前回の指摘の、鍵（引数）がログに残る問題（バインドパラメータ・ログ設定）：未解決。
