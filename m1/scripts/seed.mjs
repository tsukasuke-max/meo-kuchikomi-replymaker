// M1の初期データ（すべて架空）。実在の顧客・人物・口コミは、一切含まない。
// 使い方：node scripts/seed.mjs [DB名=m1_proto] [--no-history]
//  1) 最初の管理者と、ログイン情報の登録は、DB所有者（postgres）の初期設定（actor=NULLで監査される）。それ以降は、すべて利用者のRPC経由。
//  2) 履歴の再現（--no-history で省略）：架空の過去の返信を、実際のRPCと同じ流れで作る（学習候補の入力になる修正の記録）。
import fs from 'node:fs';
import crypto from 'node:crypto';
import pg from 'pg';
import { diffSentences } from '../server/stub_ai.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
import { generateV2, GENERATOR_VERSION } from '../server/generator_v2.mjs';
import { PG_PORT, PGPASS_FILE, APPPASS_FILE, accountsFile, readSecret } from '../config.mjs';

const DBNAME = process.argv.find((a, i) => i > 1 && !a.startsWith('--')) || 'm1_proto';
const HISTORY = !process.argv.includes('--no-history');
const ACCOUNTS_FILE = accountsFile(DBNAME);   // アカウントごとのランダムなパスワード（リポジトリ外・ローカルのみ。README・コードに、パスワードを書かない）
const PASSWORDS = {};
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBNAME });
const app = new pg.Pool({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'm1_app', password: readSecret(APPPASS_FILE), database: DBNAME, max: 4 });
await su.connect();

const ids = {};
const uid = (n) => `33333333-0000-0000-0000-${String(n).padStart(12, '0')}`;
const staffDefs = [
  ['admin', '管理者（架空）', 'admin', 1, null], ['ql1', '品質責任者A（架空）', 'quality_lead', 2, 'A'], ['ql2', '品質責任者B（架空）', 'quality_lead', 3, 'A'],
  ['op1', '運用担当者1（架空）', 'operator', 4, 'A'], ['op2', '運用担当者2（架空）', 'operator', 5, 'A'], ['qlb', '品質責任者C（架空・顧客B）', 'quality_lead', 6, 'B'], ['opb', '運用担当者3（架空・顧客B）', 'operator', 7, 'B'],
];
async function as(staff, fn) {
  const c = await app.connect();
  try { await c.query('begin'); await c.query('set local role authenticated'); await c.query("select set_config('request.jwt.claim.sub', $1, true)", [staff]); const r = await fn(c); await c.query('commit'); return r; }
  catch (e) { await c.query('rollback'); throw e; } finally { c.release(); }
}
const val = async (c, sql, p) => (await c.query(sql, p)).rows[0].v;

// ---- 1) 初期設定（DB所有者）：認証アカウント・最初の管理者・ログイン情報 ----
const existing = (await su.query('select count(*)::int as n from staff')).rows[0].n;
if (existing > 0) { console.log('既にデータがあります。新しいDBで実行してください（build_db.sh m1_proto → seed）'); process.exit(1); }
await su.query('begin');
for (const [, , , n] of staffDefs) await su.query('insert into auth.users(id) values ($1)', [uid(n)]);
await su.query("select set_config('app.audit_reason', 'bootstrap first admin', true)");
await su.query("insert into staff(id, display_name, role, person_ref) values ($1, '管理者（架空）', 'admin', 'M1-DEMO-001')", [uid(1)]);
await su.query('commit');

// ---- 2) 管理RPC：顧客・店舗・スタッフ・担当 ----
await as(uid(1), async (c) => {
  const cA = await val(c, "select admin_create_client('架空顧客A（カフェ・美容室）') as v"), cB = await val(c, "select admin_create_client('架空顧客B（ラーメン店）') as v");
  ids.cA = cA; ids.cB = cB;
  ids.s1 = await val(c, "select admin_create_store($1, '架空カフェ ひだまり') as v", [cA]);
  ids.s2 = await val(c, "select admin_create_store($1, '架空美容室 つむぎ') as v", [cA]);
  ids.s3 = await val(c, "select admin_create_store($1, '架空ラーメン 麺屋かなた') as v", [cB]);
  for (const [, name, role, n] of staffDefs.slice(1)) await c.query('select admin_register_staff($1, $2, $3, $4, $5)', [uid(n), name, role, `M1-DEMO-00${n}`, 'M1 demo seed']);
  for (const [, , , n, cl] of staffDefs.slice(1)) await c.query('select admin_assign_client($1, $2, $3)', [uid(n), cl === 'A' ? cA : cB, 'M1 demo seed']);
});
for (const [login, , , n] of staffDefs) {
  PASSWORDS[login] = crypto.randomBytes(9).toString('base64url');
  const salt = crypto.randomBytes(16), hash = crypto.scryptSync(PASSWORDS[login], salt, 32);
  await su.query('insert into m1_login(staff_id, login_name, salt, hash) values ($1, $2, $3, $4)', [uid(n), login, salt.toString('hex'), hash.toString('hex')]);
}

// ---- 3) 店舗情報（品質責任者）：つむぎ（店舗2）は、あえて未登録（基礎情報不足の保留を確認できる） ----
await as(uid(2), async (c) => {
  await c.query("select rpc_upsert_store_profile($1, 'friendly', 'またのご来店を、スタッフ一同、お待ちしております。', $2)", [ids.s1, ['絶対', '必ず治る']]);
  await c.query("select rpc_add_store_fact($1, '営業時間', '9:00〜18:00（水曜定休）', 'confirmed')", [ids.s1]);
  await c.query("select rpc_add_store_fact($1, '提供', 'ランチはパスタ・サンドイッチ。ケーキは数量限定', 'confirmed')", [ids.s1]);
});
await as(uid(6), async (c) => { await c.query("select rpc_upsert_store_profile($1, 'polite', 'またのご来店を心よりお待ちしております。', '{}')", [ids.s3]); });

// ---- 4) 口コミ（架空） ----
async function register(staff, store, star, body) {
  return as(staff, async (c) => {
    const id = await val(c, 'select rpc_register_review($1, $2, current_date, $3) as v', [store, star, body]);
    const a = analyzeReviewV2({ body, star });
    await c.query('select rpc_record_analysis($1, $2, $3, $4, $5, $6, $7)', [id, a.analyzer, a.sentiment, a.topics, a.summary, a.intent, a.policy]);
    return id;
  });
}
const demo = {};
demo.normal1 = await register(uid(4), ids.s1, 5, '友人とランチに来ました。スタッフの方の笑顔が素敵で、ゆっくり過ごせました。パスタもおいしかったです。');
demo.normal2 = await register(uid(4), ids.s1, 4, 'ケーキセットを頼みました。コーヒーの香りが良く、落ち着く雰囲気でした。');
demo.neutral = await register(uid(5), ids.s1, 3, '料理はおいしかったですが、提供まで少し時間がかかりました。席の雰囲気は良かったです。');
demo.severe = await register(uid(4), ids.s1, 1, '食べた後に腹痛と下痢が続いています。食中毒ではないでしょうか。返金を求めます。');
demo.fact = await register(uid(5), ids.s1, 3, '日曜に行ったら閉まっていました。営業時間の案内を出してほしいです。');
demo.nobase = await register(uid(4), ids.s2, 5, 'カットがとても上手で、仕上がりに満足しました。落ち着いた雰囲気でした。');
demo.b1 = await register(uid(7), ids.s3, 5, '濃厚なスープで満足しました。店員さんの対応も親切でした。');

// ---- 5) 履歴の再現：架空の過去の返信（実際のRPCと同じ流れ）。修正の記録が、学習候補の入力になる ----
if (HISTORY) {
  const pastBodies = [
    ['朝のモーニングで利用しました。スタッフの対応が丁寧で、パンも焼きたてでおいしかったです。', 5],
    ['ケーキがとてもおいしかったです。接客も親切で、居心地の良いお店でした。', 5],
    ['コーヒーの香りが良く、静かな雰囲気でゆっくりできました。スタッフの方も親切でした。', 4],
    ['サンドイッチが絶品でした。笑顔の接客で、また来たいと思います。', 5],
  ];
  for (let i = 0; i < pastBodies.length; i++) {
    const [body, star] = pastBodies[i];
    const r = await register(uid(4), ids.s1, star, body);
    await as(uid(2), (c) => c.query("select rpc_confirm_normal($1, '架空データの履歴', (select id from review_revisions where review_id = $1 order by version_no desc limit 1))", [r]));
    const draft = await as(uid(4), async (c) => {
      const ctx = (await c.query('select rpc_generation_context($1) as v', [r])).rows[0].v;
      const an = analyzeReviewV2({ body: ctx.review.body, star: ctx.review.star });
      const gctx = { review: ctx.review, analysis: an, profile: ctx.profile, facts: ctx.facts, learning_items: ctx.learning_items, cases: ctx.cases };
      const w = generateV2(gctx, { useLearning: true, attempt: 0 }), b = generateV2(gctx, { useLearning: false, attempt: 0 });
      const setId = await val(c, 'select rpc_record_generation($1, $2, $3, $4, $5, null) as v', [r, 'with_learning', GENERATOR_VERSION, JSON.stringify(w.candidates), JSON.stringify(w.refs)]);
      await c.query('select rpc_record_generation($1, $2, $3, $4, $5, null)', [r, 'baseline', GENERATOR_VERSION, JSON.stringify(b.candidates), JSON.stringify({ profile: true })]);
      const sel = (await c.query('select rpc_select_candidate($1, 1) as v', [setId])).rows[0].v;
      const baseBody = (await c.query('select b.body from reply_versions v join content_blobs b on b.id = v.body_blob where v.id = $1', [sel.version_id])).rows[0].body;
      // 担当者の修正（架空）：硬い一文を削り、店舗らしい一文を足す
      const edited = baseBody.replace(/スタッフへのお言葉、[^。]*。/, '').replace(/(またのご来店[^。]*。)$/, 'ぜひまたお顔を見せてくださいね。$1');   // 修正の癖：スタッフへの定型の一文を削り、店舗らしい一文を足す
      await c.query('select rpc_save_edit($1, $2)', [sel.draft_id, edited]);
      const d = diffSentences(baseBody, edited);
      await c.query('select rpc_submit_reply($1, $2, $3, $4, $5, $6)', [sel.draft_id, ['EC-4', 'EC-6'], 'minor', '店舗らしい親しみのある結びに調整', d.removed, d.added]);
      return sel.draft_id;
    });
    const dv = (await as(uid(3), (c) => c.query('select current_version_id as v, (select fingerprint from reply_versions where id = current_version_id) as fp from reply_drafts where id = $1', [draft]))).rows[0];
    await as(uid(3), (c) => c.query('select rpc_approve_reply($1, $2, $3, $4, $5)', [draft, dv.v, dv.fp, star, JSON.stringify({ fit: star })]));
    const txt = (await as(uid(5), (c) => c.query('select b.body from reply_versions v join content_blobs b on b.id = v.body_blob where v.id = $1', [dv.v]))).rows[0].body;
    const att = await as(uid(5), async (c) => (await c.query('select rpc_record_post($1, $2) as v', [draft, txt])).rows[0].v.attempt_id);
    await as(uid(4), (c) => c.query("select rpc_verify_post($1, $2, '架空：表示と一致')", [att, txt]));
  }
}
fs.writeFileSync(ACCOUNTS_FILE, JSON.stringify(PASSWORDS, null, 1));
await su.end(); await app.end();
console.log(JSON.stringify({ db: DBNAME, logins: staffDefs.map(s => s[0]), passwords_file: ACCOUNTS_FILE, history: HISTORY }, null, 1));
