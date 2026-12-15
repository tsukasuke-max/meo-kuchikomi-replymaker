# Googleへの確認事項（問い合わせ文案）

- 作成：2026-12-15
- 用途：Google Business Profile API の問い合わせ（公式のフォーム。「Application for Basic API Access」の申請とは別に、設計上の確認として送る）に、**人が貼り付けて送る**ための案。**私（AI）は、送信していません**
- 目的：GBP連携（第2段階）を、**規約の範囲で設計**するための確認。回答が出るまで、GBP連携の保存設計・複数顧客の構成は、確定しません（`Gemini・GBP連携_現状調査と判断事項.md` の C1・C4・C3）
- 送る前に埋める箇所：`【　】`（会社名・Google Cloud プロジェクト番号・連絡先・サイトのURL）。**未確認のことは、書かないでください**

## 1. 確認したいこと（優先順）
| # | 確認事項 | 回答で決まること |
|---|---|---|
| Q1 | APIで得た口コミ（本文・評価・返信）を、返信の管理・監査のために、30日を超えて保存してよいか | 口コミの保存期間・学習への利用・履歴画面の設計（C1） |
| Q2 | 1つのCloudプロジェクトで、複数の顧客（店舗オーナー）の拠点を、各顧客のOAuth同意のもとで管理してよいか | 複数顧客を一元管理する構成の成否（C4） |
| Q3 | 新規の連携で、v4.9（Reviews）と v1alpha のどちらを使うべきか | APIアダプターの優先順位（ADR-2） |
| Q4 | 人が1件ずつ承認した返信を、APIで投稿することは、「自動化・自動起動」に当たるか。必要な同意の形 | 投稿機能の運用・契約の範囲（C4） |
| Q5 | 返信の審査（PENDING）の公開状態・所要時間・最大文字数・冪等性・v4.9の割当（QPM） | 投稿後の状態管理・再試行の設計 |
| Q6 | 顧客が連携を解除したとき、保存済みのデータ・トークンの扱い | 連携解除の処理・削除の設計 |
| Q7 | 投稿者の表示名・プロフィール画像など、個人に関わる情報の保存・処理の規定 | 個人情報の取り扱い（M2：保管庫・削除） |

## 2. 問い合わせ文（日本語）
```
件名：Business Profile APIs（口コミ返信の管理ツール）の利用条件に関する確認

【会社名】【Google Cloud プロジェクト番号】【連絡先】

当社は、複数の店舗事業者に代わって、Googleマップの口コミへの返信を、作成・承認・投稿するための業務ツールを開発しています。返信文は、人（店舗側の責任者）が、1件ずつ確認・承認したものだけを投稿します。Business Profile Reviews API（v4.9 または v1alpha）の利用を検討しており、規約（Business Profile APIs policies）の解釈について、確認させてください。

1. 保存について
policies には、「APIで得たコンテンツは、性能向上のための限定的な量に限り、一時的（30暦日以内）に保存できる」とあります。次の用途で、口コミ本文・評価・投稿日時・当社が投稿した返信を、30日を超えて保存することは、許されますか。許される場合の、範囲と期間を教えてください。
 (a) 返信の作成・承認・投稿の履歴（誰が、いつ、どの口コミに、何を承認したかの監査記録）
 (b) 店舗事業者が、過去の口コミと返信を、管理画面で参照すること
 (c) 人が返信案を修正した内容を、その店舗の次回以降の返信案の改善に使うこと（口コミ本文そのものではなく、修正の傾向のみを保存する場合も含めて）
許されない場合、監査記録として、保存してよい最小限の項目（口コミID・返信の本文・承認日時など）はありますか。

2. 複数顧客の管理について
policies には、「代理店・顧客による、自動・プログラムによる利用は、それぞれ自分のBusiness Profileプロジェクトを使う必要がある」とあります。当社が1つのCloudプロジェクトを持ち、各顧客が、当社のアプリにOAuthで同意して、その顧客の拠点を管理する構成は、許されますか。それとも、顧客ごとにプロジェクトが必要ですか。

3. APIの版について
v1alpha は、「本番の連携では使わない」とされています。v4.9 の Reviews メソッドは、廃止の予定が発表されていないと理解していますが、新規の連携で、v4.9 を使い続けてよいですか。v1（正式版）の予定はありますか。

4. 返信の投稿について
返信文は、人が承認した後に、当社のツールが、APIで投稿します。これは、「ユーザーの事前の、具体的で明示の同意なしに、返信を自動化・自動起動してはならない」の対象になりますか。対象となる場合、どのような同意（契約書・アプリ内の同意の記録など）が必要ですか。

5. 技術的な仕様について
 - 返信（reviewReply）の最大文字数
 - 返信の審査（PENDING）の間、返信は、公開されますか。審査の所要時間の目安
 - updateReply を、同じ内容で再送した場合の動作（冪等性）
 - v4.9 の Reviews メソッドのクォータ（QPM）

6. 連携の解除について
顧客が連携を解除した場合、当社が保存済みの口コミデータ・返信データ・OAuthトークンを、いつまでに、どのように扱う必要がありますか（削除の期限など）。

7. 個人情報について
口コミの投稿者の表示名・プロフィール画像のURLを、保存・表示・処理する場合の、規定や制限はありますか。

ご回答のほど、よろしくお願いいたします。
```

## 3. 問い合わせ文（英語・フォームが英語の場合）
```
Subject: Questions about Business Profile APIs policies for a review-reply management tool

[Company name] [Google Cloud project number] [Contact]

We are building a business tool that helps multiple store owners draft, approve, and post replies to Google Maps reviews. A human reviewer at the store side approves each reply before it is posted. We are considering the Business Profile Reviews API (v4.9 or v1alpha) and would like to confirm our interpretation of the Business Profile APIs policies.

1. Storage. The policies allow storing limited Content only temporarily (no more than 30 calendar days). Is it permitted to keep, beyond 30 days, review text, rating, timestamps, and the replies we post, for: (a) an audit trail of who approved and posted which reply and when; (b) letting the store owner view past reviews and replies in our dashboard; (c) improving future reply drafts for that store based on how a human edited earlier drafts (even if only edit patterns, not the review text, are kept)? If not, what is the minimum we may retain as an audit record (e.g., review ID, our reply text, approval time)?

2. Multiple clients. The policies say agencies and end-clients that use the APIs programmatically must use their own Business Profile project. May our company operate one Cloud project, where each client store owner grants access to our app through OAuth and we manage that client's locations? Or must each client have its own project?

3. API version. v1alpha is described as not for production. We understand no deprecation has been announced for the v4.9 Reviews methods. May we use v4.9 for a new production integration? Is a stable v1 planned?

4. Automation and consent. Replies are posted by our tool only after a human approves each one. Does this fall under "automate or trigger review replies without the user's prior specific and express consent"? If so, what form of consent is required (a contract, an in-app consent record)?

5. Technical details. (a) maximum reply length; (b) whether a reply in PENDING state is publicly visible and how long moderation usually takes; (c) behavior when the same updateReply request is sent again (idempotency); (d) quota (QPM) for the v4.9 reviews methods.

6. Disconnection. When a client revokes access, by when and how must we delete stored review data, reply data, and OAuth tokens?

7. Personal data. Are there rules or limits on storing, displaying, or processing reviewers' display names and profile image URLs?

Thank you.
```

## 4. 回答を受けたあと（設計への反映）
| 回答 | 設計の変更 |
|---|---|
| Q1：30日を超える保存は、不可 | 同期した口コミ本文は、30日で削除（期限つきの保存）。監査・学習は、口コミ本文を含まない形（口コミID・返信本文・承認記録・修正の傾向）のみ。許される最小限の範囲を、確認 |
| Q1：許可 | 同期した口コミを、履歴として保存（範囲・期間は、回答のとおり） |
| Q2：顧客ごとにプロジェクトが必要 | 顧客単位のOAuthクライアント／プロジェクトの設定を、顧客ごとに登録する構成（複数顧客の一元管理は、設定管理の機能として） |
| Q3：v4.9 は、継続可 | v4.9 アダプターを第一に実装（v1alpha は、移行用） |
| Q4：同意が必要 | 顧客の同意の記録（誰が・いつ・何に同意）を、連携の前提条件にする（DBの構造の変更。事前に報告） |
| Q5 | 投稿後の状態遷移（送信・審査中・公開・却下）・再試行・二重投稿の防止の設計に反映 |
| Q6・Q7 | 連携解除の削除処理・個人情報の扱い（M2：保管庫・削除）の設計に反映 |

## 5. 送信前のチェック
- [ ] 会社名・プロジェクト番号・連絡先を入れた（**APIキー・OAuthの秘密情報・顧客の個人情報は、書かない**）
- [ ] 実在の顧客名・店舗名を、書いていない
- [ ] 「Application for Basic API Access」の申請（組織アカウント・認証済みで60日以上有効なビジネスプロフィール・事業を表すウェブサイトが必要）は、別に、行う（この文面は、設計上の確認）
