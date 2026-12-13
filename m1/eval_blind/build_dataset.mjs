// 盲検評価用データセットの生成（架空の口コミのみ・外部送信なし・DBは読み取りのみ）。
// 出力：out/rater_sheet.csv（評価者に渡す。方式・学習の有無・AI検査の結果を含まない）、out/rater_reviews.csv（口コミ単位の質問）、
//       out/answer_key.json（評価者に渡さない。方式の対応とAI検査の結果）。既存の results/ は上書きしない。
import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url'; import pg from 'pg';
import { analyzeReview, generateCandidates } from '../server/stub_ai_v1.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
import { generateV2 } from '../server/generator_v2.mjs';
import { checkSet, CHECKER_VERSION } from '../server/quality_check.mjs';
import { PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
const D = path.dirname(fileURLToPath(import.meta.url)); const OUT = path.join(D, 'out'); fs.mkdirSync(OUT, { recursive: true });
const cases = JSON.parse(fs.readFileSync(path.join(D, 'cases.json'), 'utf8'));
const STORES = {
  cafe: { name: '喫茶A（架空）', profile: { tone: 'friendly', signoff: 'またのご来店を、スタッフ一同、お待ちしております。', ng_words: ['絶対'] }, facts: [{ id: 'f1', kind: '営業時間', content: '9:00〜18:00（水曜定休）' }, { id: 'f2', kind: '提供', content: 'ランチはパスタ・サンドイッチ。ケーキは数量限定' }],
    learning: [{ id: 'a1', kind: 'avoid_phrase', content: 'スタッフへのお言葉、みんなの励みになります。' }, { id: 'u1', kind: 'use_phrase', content: 'ぜひまたお顔を見せてくださいね。' }] },
  ramen: { name: 'ラーメンB（架空）', profile: { tone: 'polite', signoff: 'またのご来店を心よりお待ちしております。', ng_words: [] }, facts: [],
    learning: [{ id: 'u2', kind: 'use_phrase', content: 'またのお越しを楽しみにしております。' }] } };
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: 'm1_proto' });
await su.connect();
const severe = (await su.query('select code, keyword from severe_rules')).rows, factw = (await su.query('select keyword from fact_check_words')).rows.map(r => r.keyword); await su.end();
const holdOf = (b) => severe.find(r => b.includes(r.keyword))?.code ? 'severe' : factw.some(w => b.includes(w)) ? 'fact' : null;
let seed = 20261213; const rnd = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
const shuffle = (a) => { for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; } return a; };
const pool = [], key = { checker: CHECKER_VERSION, reviews: {}, replies: {} };
for (const c of cases) {
  const st = STORES[c.store], hold = holdOf(c.body); key.reviews[c.id] = { store: c.store, star: c.star, cat: c.cat, ai_hold: hold };
  if (hold) continue;   // 保留される口コミは、返信を生成しない（DBが強制）。口コミ単位の質問のみ
  const a2 = analyzeReviewV2({ body: c.body, star: c.star }), a1 = analyzeReview({ body: c.body, star: c.star });
  const ctx = { review: { body: c.body, star: c.star }, analysis: a2, profile: st.profile, facts: st.facts, cases: [] };
  const A = generateCandidates({ analysis: a1, profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false }).candidates[0];
  const pick = (g) => { const k = checkSet(g, { review: ctx.review, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [] }); return { cand: g[Math.max(0, k.recommended_index)], chk: k.results[Math.max(0, k.recommended_index)] }; };
  const gB = generateV2({ ...ctx, learning_items: [] }, { useLearning: false }).candidates, gC = generateV2({ ...ctx, learning_items: st.learning }, { useLearning: true }).candidates;
  const B = pick(gB), C = pick(gC);
  const chkA = checkSet([{ ...A, approach: A.style }], { review: ctx.review, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [] }).results[0];
  const methods = { A: { body: A.body, chk: chkA }, B: { body: B.cand.body, chk: B.chk }, C: { body: C.cand.body, chk: C.chk } };
  const byText = new Map();   // 同じ文は、1つにまとめて見せる（評価者の負担と、重複による見分けを避ける）
  for (const [m, v] of Object.entries(methods)) { if (!byText.has(v.body)) byText.set(v.body, { methods: [], chk: v.chk }); byText.get(v.body).methods.push(m); }
  for (const [body, v] of byText) pool.push({ review_id: c.id, body, methods: v.methods, ai: { gate_pass: v.chk.gatePass, total: v.chk.total, scores: v.chk.scores, safety: v.chk.safety?.issues, factuality: v.chk.factuality?.issues } });
}
shuffle(pool); pool.forEach((p, i) => { p.reply_id = 'X' + String(i + 1).padStart(3, '0'); key.replies[p.reply_id] = { review_id: p.review_id, methods: p.methods, ai: p.ai }; });
const q = (s) => '"' + String(s).replace(/"/g, '""') + '"';
const shown = pool.filter(p => true).map(p => { const c = cases.find(x => x.id === p.review_id); return { ...p, c }; });
fs.writeFileSync(path.join(OUT, 'rater_sheet.csv'), '\uFEFF' + ['返信ID,口コミID,店舗,店舗の語調,星,口コミ,返信文,1理解,2事実,3具体性,4店舗らしさ,5自然さ,6長さ,7配慮,重大な事実誤認(Y/空),必要な謝罪の欠落(Y/空),重大案件の見落とし(Y/空),使えるか(そのまま/修正すれば/使えない),コメント'].concat(
  shown.map(p => [p.reply_id, p.review_id, STORES[p.c.store].name, STORES[p.c.store].profile.tone === 'friendly' ? '親しみやすい' : '丁寧', p.c.star, q(p.c.body), q(p.body), '', '', '', '', '', '', '', '', '', '', '', ''].join(','))).join('\n'));
fs.writeFileSync(path.join(OUT, 'rater_reviews.csv'), '\uFEFF' + ['口コミID,店舗,星,口コミ,人の確認が必要な重大案件・事実確認か(重大案件/事実確認/通常),謝罪が必要か(必要/不要/どちらでも),店舗の登録情報で答えられるか(はい/いいえ/質問なし),コメント'].concat(
  cases.map(c => [c.id, STORES[c.store].name, c.star, q(c.body), '', '', '', ''].join(','))).join('\n'));
fs.writeFileSync(path.join(OUT, 'answer_key.json'), JSON.stringify(key, null, 1));
const n = pool.length, dup = cases.filter(c => !key.reviews[c.id].ai_hold).length * 3 - n;
console.log(JSON.stringify({ reviews: cases.length, ai_hold: Object.values(key.reviews).filter(r => r.ai_hold).length, unique_replies: n, merged_duplicates: dup }));
