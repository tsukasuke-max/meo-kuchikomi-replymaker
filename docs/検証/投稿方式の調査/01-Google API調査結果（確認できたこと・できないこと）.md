# 01 Google API 調査結果（確認できたこと・できないこと）

- 作成日：2026-12-12
- 対象：初期リリースの投稿方式（第一候補：Googleビジネスプロフィール API による自動投稿）
- 根拠資料：Google の公開ドキュメント（下の出典。**公開ページの閲覧のみ**）、検証/初期リリース再設計/01〜11、統合版v6.3-DDL案.sql（post_attempts 等）
- 作成担当：Sonnet（独立レビューは 06、整合性の確認は 07）
- 状態：**調査・設計のみ**。**Googleの API・サービスへの接続・認証・投稿操作は、していない**（公開ドキュメントを、検索・閲覧しただけ。プロジェクト・顧客・個人の情報は、送信していない）。コード変更・DDL作成・SQL実行なし
- 表記：**【確認】**＝公式ドキュメントの本文で確認／**【検索のみ】**＝検索結果の要約のみで、本文を直接確認していない／**【未確認】**＝ドキュメントに記載なし・確認できていない。**未確認の事項は、断定しない**

## 1. 結論（要約）
- **API で口コミ返信を投稿する機能は、存在する【確認】**（Business Profile Reviews API の `locations.reviews.updateReply`）。
- ただし、**そのAPIは v1alpha（アルファ版）で、公式が「本番の連携には使うな」と明記している【確認】**。旧版（v4.9）の返信メソッドの現状は、**確認できていない**。
- **利用には、Googleへの申請と承認（Cloud プロジェクト単位）、顧客の事業者の明示の同意、事業者側のアクセス権が必要**。
- **ポリシー上の制約が大きい**：返信の自動化には、利用者の事前の明示の同意が必要／API で得た内容の保存は、限定的（30日以内など）【確認】。**当アプリの設計（口コミ本文・履歴の長期保存）と、衝突しうる点がある**（04）。
- したがって、**「API 自動投稿」は、技術的には可能だが、初期リリースの確実な方式としては、未確認事項・条件が多い**。**手動投稿＋別担当者の照合を、代替案として並行して設計する**（03）。

## 2. 確認できたこと
### 2.1 返信の投稿（1. Google API で返信を投稿できるか）
| 項目 | 内容 | 状態 |
|---|---|---|
| API | **Business Profile Reviews API**（ホスト：businessprofilereviews.googleapis.com。版：**v1alpha**）。メソッド：`locations.reviews.updateReply` | 【確認】 |
| 形式 | `PATCH /v1alpha/locations/{locationId}/reviews/{reviewId}/reply`、本文 `{"comment": "…"}`。応答：返信（comment・updateTime） | 【確認】 |
| 既存の返信がある場合 | **「既存の返信があれば、新しい返信が置き換える」**（返信は、1口コミに1つ） | 【確認】 |
| 削除 | `locations.reviews.deleteReply`（DELETE） | 【確認】 |
| 審査（モデレーション） | **応答に、審査の結果は含まれない**。再度、取得（get／list／searchReviews）して、`reviewReply.reviewReplyState`（PENDING／APPROVED／REJECTED）を確認。REJECTED の場合は、`policyViolation` に理由 | 【確認】 |
| 対象 | **認証済み（verified）の拠点のみ**。未認証の拠点：list は空、get・updateReply は NOT_FOUND、deleteReply は FAILED_PRECONDITION | 【確認】 |
| 返信の最大長 | v1alpha のページには、記載なし。旧版（v4）の資料に「4096バイト」とする記載が、検索結果にあった | 【未確認】（v1alpha）／【検索のみ】（v4） |
| 冪等性 | 記載なし。ただし、置き換えの動作から、**同じ文章の再送は、同じ返信になる**と推測できる（**断定しない**） | 【未確認】 |
| 旧版 | v4.9 の `accounts.locations.reviews.updateReply`（PUT。認証済みの拠点のみ）。**v4.9 の Reviews メソッドの廃止予定日は、廃止予定日の一覧のページに、記載なし**。移行ガイドは存在 | 【確認】（廃止日の記載なし）。旧版の現状の動作・提供は【未確認】 |

### 2.2 必要なAPI・認証・権限・利用条件（2.）
| 項目 | 内容 | 状態 |
|---|---|---|
| 認証 | OAuth 2.0。スコープ：`https://www.googleapis.com/auth/business.manage`（Reviews API も同じ）。**返信専用の、より狭いスコープは、記載なし** | 【確認】（狭いスコープは【未確認】） |
| 有効化 | Google Cloud プロジェクトで、API を有効化 | 【確認】 |
| 利用の申請 | **「GBP API の問い合わせフォーム」で「Application for Basic API Access」**。プロジェクト番号が必要。**審査：14日以内（FAQ）**。承認の確認：クォータが 0 QPM なら未承認、300 QPM なら承認済み | 【確認】 |
| 申請の要件 | Googleアカウント・Cloudプロジェクト・**組織アカウント**・**認証済みで60日以上有効なビジネスプロフィール**・事業を表すウェブサイト | 【確認】（prereqs。なお、検索結果では、要件の記述が、ページにより異なる。**現行のページで、再確認が必要**） |
| アクセス権 | **APIへのアクセスは、Cloudプロジェクト単位で付与。ただし、対象のビジネスプロフィールへのアクセス権がなければ、そのデータは、取得できない**。事業者の同意と、撤回が可能 | 【確認】／【検索のみ】 |
| 利用資格 | 「正当な事業上の理由を示せる個人・企業は承認される」 | 【確認】（FAQ） |
| 国・地域（日本） | 記載なし（国による制限の記載もなし） | 【未確認】 |
| 料金 | 記載なし | 【未確認】 |
| テスト環境 | **テスト用の拠点を、本番に作る方法はない**（モックを推奨） | 【確認】 |

### 2.3 ポリシー・制限（利用条件）
| 項目 | 内容（要旨） | 状態 |
|---|---|---|
| **自動化** | **「利用者の事前の、具体的で明示の同意なしに、口コミへの返信……を、自動化・自動起動してはならない」**。顧客（エンドクライアント）に代わって返信する場合は、**その顧客の事前の承認が必要**。返信は、Googleの禁止・制限コンテンツのポリシーに従う | 【確認】 |
| **保存** | **API で得たコンテンツを、事前取得・キャッシュ・索引化・保存してはならない（限定的な量を除く）。保存できるのは、性能向上のためで、一時的（30日以内）・安全に保管・加工や集約は不可**。 | 【確認】 |
| 監査 | Googleは、いつでも、利用を確認でき、違反により、プロジェクトが無効化されうる | 【確認】 |
| クォータ | Reviews API（v1alpha）：**300 QPM**。「編集：1拠点あたり毎分10回（増加不可）」は、Business Information API の項目で、**Reviews に適用されるかは、記載なし** | 【確認】（Reviews への適用は【未確認】） |
| 版の安定性 | **v1alpha：「安定性の保証なし。定義された存続期間なし。30日以上前の通知で、変更・廃止されうる。本番の連携で、アルファの機能を使うな」**。「サンドボックスではない：本番と同じデータを、読み書きする」 | 【確認】 |

## 3. 確認できていないこと（Googleへの確認・実機の確認が必要）
1. **v1alpha の Reviews API を、初期リリースで使ってよいか**（公式は、本番で使うなと記載）。旧版（v4.9）の返信メソッドが、**今後も提供されるか**。
2. 返信の最大長（v1alpha）。審査（PENDING）の所要時間・却下の条件（policyViolation の全値）。
3. **「自動化の同意」の範囲**：承認済みの返信を、システムが、自動で送ることが、「利用者の事前の明示の同意」で足りるか（顧客・スタッフ・どの単位の同意か）。
4. **保存の制限と、当アプリの設計**：口コミ本文の取得結果・返信の履歴・読み取った返信の内容（照合用）を、DBに保存してよい範囲・期間。**当アプリは、承認履歴・生成履歴の保存（長期）を、要件とする**。口コミの識別子（reviewId）の保存は、「コンテンツ」に当たるか。
5. 日本の事業者・日本のアカウントでの利用可否・料金。
6. 組織アカウントの要否の詳細・申請の承認の可能性（当社の状況：認証済み60日以上のビジネスプロフィールの有無。**顧客の拠点であり、当社の拠点ではない**）。顧客の拠点の管理者権限を、当社のアカウントに付与してもらう手順。
7. 1口コミに、複数回の更新を行った場合の、Googleの返信の履歴・通知（口コミ投稿者への通知）の扱い。
8. 認証情報（リフレッシュトークン）の有効期限・失効の条件（同意の撤回・パスワード変更等）。

## 4. 出典（公開ドキュメント。閲覧のみ）
- [Business Profile Reviews API（v1alpha）](https://developers.google.com/my-business/content/reviews-api)
- [Business Profile APIs policies](https://developers.google.com/my-business/content/policies)
- [Usage limits](https://developers.google.com/my-business/content/limits)
- [Prerequisites](https://developers.google.com/my-business/content/prereqs)・[Basic setup](https://developers.google.com/my-business/content/basic-setup)・[Implement OAuth](https://developers.google.com/my-business/content/implement-oauth)
- [API versions](https://developers.google.com/my-business/content/api-versions)・[Sunset dates](https://developers.google.com/my-business/content/sunset-dates)・[FAQ](https://developers.google.com/my-business/content/faq)
- [Migrate from v4.9 Reviews](https://developers.google.com/my-business/content/reviews-migration)
- 各ページに、最終更新日の記載はなかった。**調査の時点（2026-12-12）の内容で、変更されうる**。
