# 08 Haiku機械検査：candidate_checks / rpc_record_candidate_checks / p_revision 必須化

- 検査者：Haiku（機械検査・読み取り専用。DBファイルは変更していない）
- 対象：m1/db/10_tables.sql、20_helpers_triggers.sql、30_rpc.sql
- リスク区分：セキュリティ・権限・DB構造の変更 → 上位区分。**HaikuとOpusの独立確認が必須**（レビュー方針メモ）。本書はHaiku側のみ。Opus確認は未実施。

## 結果一覧

| # | 確認項目 | 判定 | 該当行 |
|---|---|---|---|
| 1 | candidate_checks に RLS が有効、UPDATE/DELETE（TRUNCATE含む）が拒否される | 合格 | RLS: 30_rpc.sql:633 / 追記専用トリガー: 20_helpers_triggers.sql:156-159（before update or delete の行トリガー、before truncate の文トリガー）。表定義は 10_tables.sql:198-215 |
| 2 | rpc_record_candidate_checks が SECURITY DEFINER・search_path 固定・権限検査（ロックより前）をしている | 合格（注記あり） | 10_tables.sql ではなく 30_rpc.sql:225-226（security definer / search_path = pg_catalog, public, pg_temp）、229-231（表の参照後、app_can_access と _m1_require('generate_reply') を挿入より前に実施）。注記：この関数は行ロックを取らない（FOR UPDATE なし）。(3) の件数検査が直列化されていない。 |
| 3 | 推奨は1セットにつき最大1件、事実性・安全性が不合格の案は推奨不可を強制 | **不合格** | 下記「重大指摘 A・B」 |
| 4 | p_revision が必須で、最新版と一致しない場合に拒否される | 合格 | 30_rpc.sql:134（rpc_confirm_normal、DEFAULT なし）、142（null・不一致を拒否）、152（rpc_release_hold、DEFAULT なし）、160（同）。rpc_add_revision は判定行をロックしてから版を登録する（30_rpc.sql:90）ため、確認と確定の間の競合は閉じている。 |
| 5 | authenticated / anon への直接 INSERT/UPDATE 権限が無い | 合格（注記あり） | 付与は select のみ（30_rpc.sql:662-664）。insert/update/delete の grant は無い。insert/update の許可ポリシーも無いため、RLS で書き込みは拒否される。注記：下記「判定不能 C」 |
| 6 | 既存の表・権限の意味を弱めていない | 合格（注記あり） | 追加は intent/policy 列（10_tables.sql:118-119、nullable・check 付き）と、厳格化（p_revision 必須、追記専用化）のみ。注記：下記「判定不能 D」 |

## 重大指摘（(3) 不合格の内容）

- **A. 「1セット最大1件の推奨」が1回の呼び出し内でしか検査されていない。** 30_rpc.sql:232-233 は今回の入力配列だけを数える。candidate_checks には (set_id) の部分一意インデックスが無い（`create unique index` は 10_tables.sql:147、252 の2件のみ）。checker_version を変えて2回呼べば、同じセットに recommended=true が2件入る。
- **B. 「事実性・安全性の不合格は推奨不可」が、入力の申告値だけで検査されている。** 30_rpc.sql:237 は入力の gate_pass を見るだけで、同じ候補の過去の行を見ない。一意制約は (candidate_id, checker_version) のみ（10_tables.sql:214）。v1 で gate_pass=false と記録された候補を、v2 で gate_pass=true・recommended=true として登録できる。
- **修正案（参考、判断は担当者）**：(a) candidate_checks に `check (not recommended or gate_pass)` を追加する。(b) `create unique index ... on candidate_checks(set_id) where recommended` を追加する。(c) 関数で reply_candidate_sets を FOR UPDATE で取り、同じ候補の既存行（gate_pass=false）を検査する。

## 判定不能・残存事項

- **C（判定不能）：デフォルト権限。** 本ファイル群には ALTER DEFAULT PRIVILEGES が無い。Supabase 等で新規 public 表に anon/authenticated への既定付与がある場合、表の権限は見えない。ただし RLS（書き込みの許可ポリシーなし）と追記専用トリガーで書き込みは拒否されるため、影響は限定的と判断する。
- **C'（残存・既存の問題）：rpc_* の EXECUTE が PUBLIC に残っている。** 30_rpc.sql:667-671 は authenticated にだけ付与するが、PostgreSQL は関数の EXECUTE を既定で PUBLIC に付与し、本ファイルは REVOKE していない。anon は rpc_* を呼べる。多くの関数は _m1_require で拒否されるが、関数ごとの確認は本検査の範囲外。今回の変更で生じた問題ではない。
- **D（判定不能）：既に配備済みの DB の旧シグネチャ。** 本ファイルは `create function`（`or replace` ではない）で定義している。配備済みの DB に旧版の rpc_confirm_normal / rpc_release_hold（p_revision なし）があれば、新旧2つのオーバーロードが並存し、旧版が呼べる可能性がある。DROP FUNCTION は本ファイル群に無い。旧版の有無は、これらのファイルだけでは判定できない。

## 判定

- **総合：不合格（(3)）。** 重大指摘 A・B を解消するまで合格扱いにしない（レビュー方針メモの共通ルール3）。
- (1)(2)(4)(5)(6) は、判定不能 C・C'・D の注記つきで合格。
- 次の作業：A・B の修正後、変更箇所（rpc_record_candidate_checks と候補検査の表制約）だけを再検査する。加えて、HaikuとOpusの独立確認を行う（セキュリティ・権限の区分）。
