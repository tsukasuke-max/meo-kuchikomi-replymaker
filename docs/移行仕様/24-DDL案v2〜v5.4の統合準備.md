# 24 DDL案 v2〜v5.4 の統合準備（統合後のDDL案を1つにまとめるための資料）

- 作成日：2026-12-11（AIによる整理。**既存のDDL案は直接変更していない**。SQL実行・DB構築なし。人への依頼なし）
- 目的：8つのDDL案（追補の積み重ね）を、**1つの整合したDDL案**にするための、順序・置き換え・依存関係・手順の整理
- 前提：統合版も、**構文・実行は未検証**。統合の実作業（1ファイル化）は、**このあとの承認を待つ**

## 1. 現状（静的な数え方）

| 項目 | 数 |
|---|---|
| ファイル | 8（v2〜v5.4） |
| 表 | 134 |
| 関数（定義の重複を除く） | 110 |
| トリガー | 75 |
| ビュー | 15 |
| 読み取りのポリシー | 136 |
| 追記専用の表 | 105（対象外29：設定・マスタ・保管庫・状態を持つ表など） |
| 同名で複数回定義された関数 | 23（後の定義が有効） |

## 2. ファイルの役割と、統合時の扱い

| ファイル | 役割 | 統合時の扱い |
|---|---|---|
| 設計案v2 | 基盤：返信・版・検査・修正・承認・状態遷移・評価データ・回帰・改善候補・監査・追記専用・RLS | 土台。以降の追補を畳み込む |
| 設計案v3 | 保管庫（本文の分離）、削除要請、口コミの版、投稿、AIの台帳、列の置き換え（本文→保管庫） | v2の表定義に**畳み込み**（列の置き換えを反映） |
| 設計案v4 | 能力モデル、保持期間、事実確認、品質責任者確認の前身、AIサービス、運用開始 | 畳み込み |
| 設計案v5 | 品質責任者確認、管理者への連絡、承認の置き換え、投稿の訂正、引き継ぎ | 畳み込み |
| 最終設計v5.1 | 営業日カレンダー、不在、品質責任者0名時の停止、ビューの権限、方針の漏れ、評価データの除外 | 畳み込み |
| 最終設計v5.2 | 判定区分、星評価の正規化、文字数の計測、地域キーワード・個別性・偏り・方向性・ラベルの確認 | 畳み込み |
| 最終設計v5.3 | 候補3案・選択・承認の失効・投稿版の一致・本文の状態 | **v5.4で置き換わる部分を除いて**畳み込み |
| 最終設計v5.4 | 選択・解除の事象、システム処理の記録、本文なしの確認、承認理由のコード化、collect_blob_ids、ai_calls整合 | **最終の定義として採用** |

## 3. 置き換え・削除の対応表（統合時は、最後の定義のみを採用）

| 対象 | 経緯 | 統合版での扱い |
|---|---|---|
| reply_candidate_selections（表） | v5.3で作成 → v5.4で削除し、reply_candidate_selection_events に置換 | **v5.4の事象型のみ作成**（作成→削除はしない） |
| check_version_has_selection、check_candidate_selection | v5.3 → v5.4で置換／削除 | v5.4の定義のみ |
| approval_is_valid | v5.3 → v5.4（解除された版を除外） | v5.4のみ |
| on_version_added | v5.3 → v5.4（システム処理の記録つき） | v5.4のみ |
| reply_participants | v3〜v5で4回、v5.3で追加、v5.4で再置換（計5回） | v5.4のみ（戻り値の型は共通。依存ビュー：v_approval_queue） |
| uq_version_per_candidate（索引） | v5.3で作成 → v5.4で削除 | 作成しない |
| reply_candidate_sets の prompt_version・model_name | v5.3で作成 → v5.4で削除（ai_callsに集約） | 作成しない |
| approval_invalidations の reason_code 制約 | v5.3 → v5.4（selection_released を追加） | v5.4の制約のみ |
| check_approval（5回）、generation_allowed（3回）、on_status_event（2回）ほか | 既存の置き換え | 最後の定義のみ |

## 4. 作成順（依存の層）

既存の層（[DDL依存関係と未実装関数の整理](../DDL依存関係と未実装関数の整理.md)の7章）に、今回の対象を加える。

| 層 | 内容 | 今回追加 |
|---|---|---|
| 0 | 拡張、列挙型、共通関数 | content_kind の追加の値（別トランザクション。22章2-2の1） |
| 1 | スタッフ、顧客、店舗、能力、設定値 | — |
| 2 | 保管庫、ルール、口コミ・口コミの版、返信、生成・検査・修正・承認・状態遷移 | review_revisions の本文の状態、reply_versions の source_candidate_id・一意制約、approvals の一意制約・理由のコード化 |
| 3 | データセット、回帰、改善候補、AI、法務・保持・削除 | collect_blob_ids の本体 |
| 4 | 投稿、事案、事実確認・品質責任者確認、引き継ぎ・不在、匿名化 | post_attempts の複合外部キー2件 |
| 5（新） | **候補・選択・承認の失効・システム処理の記録・本文なしの確認** | reply_candidate_sets／rule_versions／candidates／selection_events、approval_invalidations、system_action_log、review_body_confirmations（system_action_log は、draft_status_events・selection_events より先に作成） |
| 6 | ビュー、トリガー（追記専用・監査・履歴）、RLS、security_invoker | v_system_events_without_action ほか |
| 7 | 初期データ（能力・遷移表・分類・営業時間・設定値） | draft_transitions に approved→needs_recheck のsystem実行者を追加 |

## 5. 今回の追補の依存関係（作成に必要な既存の対象）

| 新しい対象 | 依存する既存の対象 |
|---|---|
| reply_candidate_sets | reply_drafts、generation_judgments、review_revisions、ai_calls、content_blobs（候補の本文） |
| reply_candidates | reply_candidate_sets、content_blobs。reply_codepoint_count（v5.2） |
| reply_candidate_selection_events | reply_candidate_sets、reply_candidates、reply_versions、reply_drafts、content_blobs、system_action_log、staff。能力 edit_reply・reject_reply |
| reply_versions の追加列・制約 | reply_candidates。body_digest（v3） |
| approvals の一意制約・理由のコード化 | content_blobs |
| post_attempts の複合外部キー | approvals（一意制約）、reply_versions（一意制約） |
| approval_invalidations | approvals、reply_versions、reply_drafts |
| system_action_log | clients、staff。audit_log・write_audit |
| review_body_confirmations | review_revisions（body_state・observed_via）、content_blobs |
| collect_blob_ids | erasure_targets、review_revisions、reply_*、edit_records、inspections、inspection_findings、post_attempts、post_attempt_events、approvals、selection_events |

## 6. 統合の手順（案。実行は承認後）

1. 8ファイルを、層の順に**1つの作成スクリプトに再編**（置き換え・削除は、最後の定義のみ。作成→削除の組は作らない）
2. **畳み込み後の静的検査**（ddl-deps＋追加の点検）：定義の重複0、未定義の呼び出し0、RLS・ポリシー・追記専用の網羅、作成順の依存（先に作る表の外部キー）
3. **検証用データベースでの検証**（別途承認：PostgreSQLの導入が前提）：構文、制約・遅延制約・トリガーの動作、RLS、書き込み経路
4. 未定義のRPC・関数（[23](23-未定義のRPCと関数の仕様一覧.md)）の本体の実装と、結合の検査
5. 回帰：評価データ（比較テストケース・重大案件7区分）に対する動作の確認

## 7. 統合前の既知の不足（一覧）

| 区分 | 内容 | 参照 |
|---|---|---|
| 未定義・部分の関数・RPC | 51行（未41、部分7、本書定義2、定義済み1） | 23 |
| 既存の不具合（未修正） | apply_rule_versionの存在しない列の参照 ほか（A〜I） | DDL依存関係と未実装関数の整理 2.2 |
| 個人情報 | content_kindの不足、自由記述の列 | 22 の2-2 |
| システム処理の記録 | 既存のシステム処理の移行 | 22 の3 |
| 動作の未検証 | v5.3・v5.4の遅延制約・複合外部キー・トリガー | 21、22 |
| 能力モデルの不整合 | 一部のポリシーが app_role() のまま（H） | DDL依存関係… 5章 |

---

## 8. 追記（2026-12-11）：最終設計v5.5

- [最終設計v5.5-DDL案.sql](../最終設計v5.5-DDL案.sql)を、**最終の追補**として加える（9ファイル：v2〜v5.5）。内容：保管庫の種別の追加・登録表・自由記述の列の整理・facts_snapshotの制約・collect_blob_idsの全面置き換え・execute_erasureの置き換え・事案の実行者・システム処理の記録漏れの検出ビュー（[25](25-個人情報管理の完全性（保管庫・種別・削除漏れ防止）.md)、[28](28-システム処理の洗い出しと記録漏れの検出.md)）
- 置き換え：collect_blob_ids（v5.4→v5.5）、execute_erasure（v3→v5.5）、v_system_events_without_action（v5.4→v_system_action_gaps）。統合版は最後の定義のみ
- 静的検査：表135・関数113・トリガー76・ビュー15・ポリシー137。トリガー関数の未定義0／RLS未設定0／ポリシーなし0
- 統合時の書き換え：旧列（コード形式のみ）を直接参照する関数、app_role() の固定判定（63行）、不具合C・D・F・I の関数（[27](27-既存の不具合A〜Iの解消案.md)）

---

## 9. 追記（2026-12-11）：統合版v6の作成

- 統合版v6を作成：[統合版v6-DDL案.sql](../統合版v6-DDL案.sql)。統合の記録：[30](30-統合版v6の統合記録（統合元・変更履歴・追跡）.md)、静的検査と実装対象：[31](31-統合版v6の静的検査と実装対象のRPC・関数.md)。旧版は [DDL案-旧版/](../DDL案-旧版/) に保存（原本は未変更）
- 本書の3〜6章の整理（置き換え・作成順・依存・手順1〜2）は、統合版v6で実施した。手順3以降（検証用データベースでの検証、RPCの実装、回帰）は、別途承認
