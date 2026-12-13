# 04 service_role 最終権限設計（RPC設計を前提とした案）

- 作成日：2026-12-12
- 対象バージョン：統合版v6.3（変更していない）→ v6.4の設計（未作成）
- 根拠資料：検証/v64RPC全体設計/01〜03、検証/v64メタデータ保護方針/01〜05、検証/v63セキュリティ修正案/02・03、検証/v64作成前のセキュリティ整理/01〜08
- 作成担当：Sonnet（独立レビューは 09）
- 状態：設計のみ（DDL・SQL実行なし）。評価は静的。Supabase固有の挙動は判定不能

## 1. 最終権限（service_role）
| 項目 | 最終案 | 備考 |
|---|---|---|
| 表の SELECT | **app_gate の3列（open・reason_code・changed_at）のみ**。他の表・ビューは、なし | 保護対象（P1・P2・R・H・C）の読み取りは、J の RPC のみ |
| 表の INSERT・UPDATE・DELETE | **なし（全表）** | 書き込みは、RPC（定義者の権限）のみ。RETURNING・ON CONFLICT が不要になる。エラーメッセージによる存在の確認（一意制約・外部キー）の経路も、なくなる |
| TRUNCATE・TRIGGER・REFERENCES・MAINTAIN | **なし（全表）** | 前回のS13（処理を飛ばすトリガーの設置）の対策 |
| スキーマ public の CREATE・データベースの TEMPORARY | **なし** | 前回の修正1（pg_temp）の補強 |
| 関数の EXECUTE | **J の RPC（30）＋ gate_status のみ** | 内部ヘルパー・I・トリガー関数・R・H は、なし。**既定の権限（alter default privileges）で、今後の関数の実行権限も、service_role に付けない** |
| 列の権限 | app_gate の3列のみ | key_fp 等は、なし |
| シーケンス | なし | 多くの表の ID は gen_random_uuid()。**identity 列（例：recovery_audit_log.id）がある**ため、採番は、書き込む RPC（定義者の権限）が行う。service_role・authenticated には、シーケンスの権限を付けない（Opus指摘：「シーケンスに依存しない」は誤り） |

## 2. authenticated の最終権限（参考）
- 表：SELECT のみ（RLS＋制限的ポリシー137表。**app_gate は3列**）。受領・復旧監査の SELECT は、**取り上げる**。DML なし。
- 関数：認可ヘルパー（9署名：app_role・app_can_access・has_cap・policy・current_case_class・is_available・reply_participants・business_minutes×2）＋ H の RPC（65）＋ gate_status。**「authenticated が実行できるのは8関数のみ」という v6.2 の不変条件は、「認可ヘルパー9署名＋承認された H の RPC の一覧」に、置き換わる**（T09 の期待値が変わる。新しい不変条件は、「一覧と一致すること」を、名前で照合）。

## 3. 呼び出し主体の信頼の設計（service_role の RPC）
| 論点 | 設計 |
|---|---|
| 顧客ID・操作者を、呼び出し側の申告で信用しない | J の RPC は、**顧客ID・操作者ID・actor の引数を持たない**。対象は、(a)作業キュー（ai_work_queue）の行、(b)承認記録（admin_request_events・erasure_request_events）、(c)期限・状態（ジョブが、DBから列挙）、のいずれかから導出 |
| 人の依頼の実行（AI処理） | **作業キュー方式**（01の0章3）：依頼は、利用者のJWTで記録（H）。サーバーは、記録された依頼のみ、claim して実行し、結果は、依頼の行を指定して記録（J）。依頼者・顧客・対象は、依頼の行から導出 |
| claim の正当性 | claim は、**作業トークン**（一度限り・ハッシュで保存）を発行。record は、トークンの提示を要する。**トークンのない結果の記録・他の作業のトークンでの記録は、拒否**。claim の有効期限を設け、期限切れは、再 claim 可能（二重実行は、結果の記録が、一度限り） |
| 削除 | **承認は、管理者のJWT（H）で、DBが記録**（承認者＝auth.uid・受付者・要請者とは別人）。**実行は、ジョブ（J：run_approved_erasures）が、承認済み・受領済みの要請のみ**。管理者の偽装（前回のS22・C1）の、**表への直接の挿入による経路は、DML 権限がないため、閉じる**。**ただし、サーバーが、利用者のJWTを中継する構成では、侵害されたサーバーが、中継するJWTで、管理者の承認を作れる**（Opus指摘 B1。「偽装の余地がない」は過大）。**ジョブによる実行（run_approved_erasures）は、v6.3の表（actor 列が not null・default auth.uid()、check_admin_request_event が has_cap を要求）と、このままでは両立しない**（service_role では auth.uid() が null）。**ジョブの実行者の表現は、未設計（08）** |
| 記録簿 | サーバー（J）が、記録簿へ追記し、受領を記録（record_journal_receipt）。**受領の真正性は、サーバーの申告**（検知は、復旧側の記録簿との全件照合：前回の修正2） |
| 通知 | claim_notifications・mark_notification_sent：未送信の通知の取得と記録のみ。宛先の連絡先は、初期リリースでは、DBから渡さない（判定保留） |

### service_role の資格情報が侵害された場合の最大の露出（設計上）
- **ゲートが開いている間**：J の RPC を呼べる。取得できるのは、claim 系が返す「キューにある作業の入力」と、期限・承認済みの削除の対象ID、未送信の通知のメタデータ、のみ。**任意の顧客・口コミ・本文の読み取りはできない**。書き込みは、既存の作業トークン・承認記録の範囲に限定（キューにない作業の結果は、記録できない）。
- **ゲートが閉じている間**：J の RPC は、すべて拒否。取得できるのは、gate_status（3項目）のみ。
- 限界：キューにある作業の入力（本文を含む）は、開放中は取得できる。作業トークンを得た者は、その作業の結果を偽造できる（結果の内容の真正性は、検査・承認の工程（人）で担保）。

## 4. 区分別の権限表（service_role）
| 項目 | 許可 | 禁止 |
|---|---|---|
| **読み取り** | gate_status（open・reason_code・changed_at）。J の RPC が返す、作業に紐づく入力（開放中のみ） | 全表・全ビュー・内部関数の直接の読み取り。本文・鍵・スタッフ・顧客・理由・自由記述・履歴・通知・監査ログ・受領・復旧監査 |
| **書き込み** | J の RPC 経由の、作業の結果・ジョブの記録・通知の送信済み・受領（開放中のみ） | 全表への直接の INSERT・UPDATE・DELETE・TRUNCATE。トリガーの設置。app_gate・受領・復旧監査・保管庫・承認記録への直接の書き込み |
| **ゲート閉鎖中に実行できる操作** | gate_status のみ | 他のすべて（J の RPC は、拒否） |
| **復旧専用の操作** | **なし**（recovery_* は、recovery_operator のみ） | recovery_*・erasure_apply・collect_blob_ids の実行 |
| **削除処理を実行できる条件** | run_approved_erasures（J）が、**承認済み（別の管理者）・受領済み（記録簿の意図）・指紋が一致・未実行・ゲートが開放**の要請のみ実行 | 削除の直接の実行。承認の記録。対象の追加（受領の後） |

## 5. 前回までの指摘との対応
| 指摘 | 本設計での扱い |
|---|---|
| 修正3（制御系の書き込み）・S13（TRIGGER） | DML・TRIGGER・TRUNCATE を、全表で、なし |
| 修正4（erasure_apply・保管庫） | I（内部）。誰も直接実行できない。content_blobs の更新・削除なし |
| C1（二者承認が保証されない） | 承認の挿入は、H の RPC のみ。承認者＝auth.uid（引数に取らない） |
| S22（execute_erasure の呼び出し経路） | 承認＝H、実行＝J のジョブ。**要判断**（08） |
| S16（匿名化文の注入・対象の追加） | 書き込みは、RPCのみ。**対象の追加の禁止（受領の後）・顧客の整合の制約は、v6.4の作成時に設計** |
| 修正1（pg_temp） | 全関数に pg_temp を最後に。CREATE・TEMPORARY を、取り上げ |
