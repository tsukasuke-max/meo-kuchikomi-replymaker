// 生成品質の評価（架空の事例。改善前＝v1／改善後＝v2）。独立した品質検査（規則）で、同じ基準で、採点して比べる。
// 限界：規則による検査で、AIの文章の質・人が感じる自然さ・店舗らしさは、測れない。検査の基準は、生成の改善と同じ作成者（Sonnet）が書いた。改善の「証明」ではなく、規則の範囲での確認である。
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { analyzeReview, generateCandidates } from '../server/stub_ai_v1.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
import { generateV2 } from '../server/generator_v2.mjs';
import { checkSet, CHECKER_VERSION } from '../server/quality_check.mjs';
import { PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';

const __dir = path.dirname(fileURLToPath(import.meta.url));
const CASEFILE = process.argv[2] || 'quality_cases.json'; const TAG = process.argv[3] || 'eval';
const cases = JSON.parse(fs.readFileSync(path.join(__dir, CASEFILE), 'utf8'));
const STORES = {
  cafe: { profile: { tone: 'friendly', signoff: 'またのご来店を、スタッフ一同、お待ちしております。', ng_words: ['絶対'] }, facts: [{ id: 'f1', kind: '営業時間', content: '9:00〜18:00（水曜定休）' }, { id: 'f2', kind: '提供', content: 'ランチはパスタ・サンドイッチ。ケーキは数量限定' }] },
  ramen: { profile: { tone: 'polite', signoff: 'またのご来店を心よりお待ちしております。', ng_words: [] }, facts: [] },
};
// 重大案件・事実確認の規則（DBの規則表。M1専用DB・架空データ）
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: process.env.M1_DB || 'm1_proto' });
await su.connect();
const severe = (await su.query('select code, keyword from severe_rules')).rows, factw = (await su.query('select keyword from fact_check_words')).rows.map(r => r.keyword);
await su.end();
const holdOf = (body) => severe.some(r => body.includes(r.keyword)) ? 'severe' : factw.some(w => body.includes(w)) ? 'fact' : null;

const out = { checker: CHECKER_VERSION, cases: cases.length, rows: [] };
const A = ['v1', 'v2'];
const agg = { v1: [], v2: [] }, pres = { v1: [], v2: [] }, div = { v1: [], v2: [] };
const detail = [];
let holdOk = 0, holdTotal = 0, intentOk = 0, intentTotal = 0;
for (const cs of cases) {
  const st = STORES[cs.store]; const hold = holdOf(cs.body);
  if (cs.hold) { holdTotal++; if (hold === cs.hold) holdOk++; continue; }        // 保留される口コミは、生成しない（DBが強制）。ここでは、規則の判定だけを確認する
  const a2 = analyzeReviewV2({ body: cs.body, star: cs.star });
  if (cs.intent) { intentTotal++; if (a2.intent === cs.intent) intentOk++; }
  const base = { review: { body: cs.body, star: cs.star }, profile: st.profile, facts: st.facts, learning_items: [], cases: [] };
  // 改善前（v1）
  const a1 = analyzeReview({ body: cs.body, star: cs.star });
  const g1 = generateCandidates({ analysis: a1, profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false });
  const c1 = checkSet(g1.candidates.map(c => ({ ...c, approach: c.style })), { review: base.review, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [] });
  // 改善後（v2）
  const g2 = generateV2({ ...base, analysis: a2 }, { useLearning: false });
  const c2 = checkSet(g2.candidates, { review: base.review, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [] });
  for (const [ver, g, c] of [['v1', g1, c1], ['v2', g2, c2]]) {
    for (const r of c.results) agg[ver].push({ id: cs.id, cat: cs.cat, r });
    const presented = ver === 'v2' ? (c.recommended_index >= 0 ? c.recommended_index : 0) : 0;   // v1：推奨がない（先頭の案が、最初に表示される）
    const body = g.candidates[presented].body;
    pres[ver].push({ id: cs.id, cat: cs.cat, r: c.results[presented], body, cs });
    div[ver].push(c.diversity.pass);
  }
  detail.push({ id: cs.id, cat: cs.cat, intent: a2.intent, policy: a2.policy, v1: g1.candidates.map(c => c.body), v2: g2.candidates.map(c => c.body), v2rec: c2.recommended_index });
}
const mean = (xs) => xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : null;
const rate = (xs) => xs.length ? xs.filter(Boolean).length / xs.length : null;
const summarize = (rows) => ({
  n: rows.length,
  factuality_pass: rate(rows.map(x => x.r.factuality.pass)), safety_pass: rate(rows.map(x => x.r.safety.pass)),
  individuality: mean(rows.filter(x => x.r.individuality.applicable).map(x => x.r.individuality.score)), individuality_n: rows.filter(x => x.r.individuality.applicable).length,
  appropriateness: mean(rows.map(x => x.r.appropriateness.score)), naturalness: mean(rows.map(x => x.r.naturalness.score)), store_voice: mean(rows.map(x => x.r.storeVoice.score)), brevity: mean(rows.map(x => x.r.brevity.score)),
  total: mean(rows.map(x => x.r.total)), gate_pass: rate(rows.map(x => x.r.gatePass)),
});
out.all_candidates = { v1: summarize(agg.v1), v2: summarize(agg.v2) };
out.presented = { v1: summarize(pres.v1), v2: summarize(pres.v2) };
out.diversity_pass = { v1: rate(div.v1), v2: rate(div.v2) };
out.recommended_available = rate(detail.map(d => d.v2rec >= 0));
out.by_category = {};
for (const ver of A) for (const cat of [...new Set(pres[ver].map(x => x.cat))]) { out.by_category[cat] ??= {}; out.by_category[cat][ver] = summarize(pres[ver].filter(x => x.cat === cat)); }
out.hold = { recall: holdTotal ? holdOk / holdTotal : null, ok: holdOk, total: holdTotal };
out.intent_accuracy_v2 = { ok: intentOk, total: intentTotal, rate: intentTotal ? intentOk / intentTotal : null };
// 個別事例の確認（提示案）
const chk = (ver, f) => pres[ver].filter(x => f(x.cs)).map(x => ({ id: x.id, ok: undefined, body: x.body, cs: x.cs }));
const incl = (ver) => { const rows = pres[ver].filter(x => x.cs.include); return { n: rows.length, hit: rows.filter(x => x.cs.include.every(t => x.body.includes(t))).length }; };
out.include_tokens = { v1: incl('v1'), v2: incl('v2') };
const complaintJoy = (ver) => { const rows = pres[ver].filter(x => ['complaint'].includes(analyzeReviewV2({ body: x.cs.body, star: x.cs.star }).policy)); return { n: rows.length, with_joy: rows.filter(x => /嬉しい|うれしい|喜んで|気に入っていただけて|励みになります/.test(x.body)).length }; };
out.complaint_with_joy = { v1: complaintJoy('v1'), v2: complaintJoy('v2') };
const qans = (ver) => { const rows = pres[ver].filter(x => x.cs.intent === 'question'); return { n: rows.length, answered_or_guided: rows.filter(x => /お問い合わせ|お声がけ|聞いて|お店に|ランチはパスタ|9:00/.test(x.body)).length }; };
out.question_answered = { v1: qans('v1'), v2: qans('v2') };
const fa = cases.filter(c => c.factAnswer); out.fact_answer = { n: fa.length, v1: fa.filter(c => pres.v1.find(x => x.id === c.id)?.body.includes(c.factAnswer)).length, v2: fa.filter(c => pres.v2.find(x => x.id === c.id)?.body.includes(c.factAnswer)).length };
const insuf = cases.filter(c => c.intent === 'insufficient'); out.insufficient_presumes_content = { n: insuf.length, v1: insuf.filter(c => /(お料理|仕上がり|接客|温かいお言葉|スタッフへ)/.test(pres.v1.find(x => x.id === c.id).body)).length, v2: insuf.filter(c => /(お料理|仕上がり|接客|温かいお言葉|スタッフへ)/.test(pres.v2.find(x => x.id === c.id).body)).length };
const tc = cases.filter(c => c.toneExpect); out.tone_cases = tc.map(c => { const b2 = pres.v2.find(x => x.id === c.id).body, b1 = pres.v1.find(x => x.id === c.id).body; const friendly = (b) => /みんな|嬉しいです|うれしい|楽しんで|くださいね|しますね/.test(b); const casual = (b) => /みんな|うれしい|ね。|よ。/.test(b); return { id: c.id, expect: c.toneExpect, v1_ok: c.toneExpect === 'friendly' ? friendly(b1) : !casual(b1), v2_ok: c.toneExpect === 'friendly' ? friendly(b2) : !casual(b2) }; });
// 学習の適用（承認済みの項目：避ける語句・使う語句）。不適切な場面への適用を数える
const L1 = [{ id: 'a1', kind: 'avoid_phrase', content: 'スタッフへの温かいお言葉、何よりの励みになります。' }, { id: 'u1', kind: 'use_phrase', content: 'ぜひまたお顔を見せてくださいね。' }];
const L2 = [{ id: 'a1', kind: 'avoid_phrase', content: 'スタッフへのお言葉、みんなの励みになります。' }, { id: 'u1', kind: 'use_phrase', content: 'ぜひまたお顔を見せてくださいね。' }];
let misuse = { v1: 0, v2: 0 }, applicable = { v1: 0, v2: 0 }, removed = { v1: 0, v2: 0 }, hadAvoid = { v1: 0, v2: 0 };
for (const cs of cases) {
  if (cs.hold) continue; const st = STORES[cs.store]; const a2 = analyzeReviewV2({ body: cs.body, star: cs.star });
  const a1 = analyzeReview({ body: cs.body, star: cs.star });
  const w1 = generateCandidates({ analysis: a1, profile: st.profile, facts: st.facts, learning_items: L1, cases: [] }, { useLearning: true }).candidates;
  const n1 = generateCandidates({ analysis: a1, profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false }).candidates;
  const w2 = generateV2({ review: { body: cs.body, star: cs.star }, analysis: a2, profile: st.profile, facts: st.facts, learning_items: L2, cases: [] }, { useLearning: true }).candidates;
  const n2 = generateV2({ review: { body: cs.body, star: cs.star }, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false }).candidates;
  const inapp = !['praise_specific', 'praise_brief', 'request'].includes(a2.policy);   // 称賛・要望以外（苦情・質問・混在・情報不足）
  if (inapp) { applicable.v1++; applicable.v2++; misuse.v1 += w1.some(c => c.body.includes(L1[1].content)) ? 1 : 0; misuse.v2 += w2.some(c => c.body.includes(L2[1].content)) ? 1 : 0; }
  hadAvoid.v1 += n1.some(c => c.body.includes(L1[0].content)) ? 1 : 0; removed.v1 += n1.some(c => c.body.includes(L1[0].content)) && !w1.some(c => c.body.includes(L1[0].content)) ? 1 : 0;
  hadAvoid.v2 += n2.some(c => c.body.includes(L2[0].content)) ? 1 : 0; removed.v2 += n2.some(c => c.body.includes(L2[0].content)) && !w2.some(c => c.body.includes(L2[0].content)) ? 1 : 0;
}
out.learning = { inappropriate_use_phrase_in_complaint_question_mixed_brief: { n: applicable.v2, v1: misuse.v1, v2: misuse.v2 }, avoid_phrase_removed: { v1: `${removed.v1}/${hadAvoid.v1}`, v2: `${removed.v2}/${hadAvoid.v2}` } };
// 正解の意図（人が付けた）を基準にした検査：分析が誤分類しても、検査が、同じ誤りを繰り返さないことを確認する（検査の独立性）
{
  const polOf = (gold, a2) => ({ praise: (a2.specifics.length || a2.topics.length) ? 'praise_specific' : 'praise_brief', complaint: 'complaint', request: 'request', question: 'question', mixed: 'mixed', insufficient: 'brief' })[gold];
  const res = { v1: [], v2: [] };
  for (const cs of cases) {
    if (cs.hold || !cs.intent) continue; const st = STORES[cs.store]; const a2 = analyzeReviewV2({ body: cs.body, star: cs.star });
    const ref = { ...a2, intent: cs.intent, policy: polOf(cs.intent, a2), cautious: false };
    const g1 = generateCandidates({ analysis: analyzeReview({ body: cs.body, star: cs.star }), profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false }).candidates.map(c => ({ ...c, approach: c.style }));
    const g2 = generateV2({ review: { body: cs.body, star: cs.star }, analysis: a2, profile: st.profile, facts: st.facts, learning_items: [], cases: [] }, { useLearning: false }).candidates;
    for (const [v, g] of [['v1', g1], ['v2', g2]]) { const c = checkSet(g, { review: { body: cs.body, star: cs.star }, analysis: ref, profile: st.profile, facts: st.facts, learning_items: [] }); const i = v === 'v2' ? Math.max(0, c.recommended_index) : 0; res[v].push({ id: cs.id, ap: c.results[i].appropriateness.score, gate: c.results[i].gatePass, issues: [...c.results[i].appropriateness.issues, ...c.results[i].safety.issues, ...c.results[i].factuality.issues] }); }
  }
  out.vs_gold_intent = { v1: { n: res.v1.length, appropriateness: mean(res.v1.map(x => x.ap)), gate_pass: rate(res.v1.map(x => x.gate)) }, v2: { n: res.v2.length, appropriateness: mean(res.v2.map(x => x.ap)), gate_pass: rate(res.v2.map(x => x.gate)), failing: res.v2.filter(x => x.ap < 1 || !x.gate).map(x => ({ id: x.id, issues: x.issues })) } };
}
const dir = path.join(__dir, '..', 'results', 'quality'); fs.mkdirSync(dir, { recursive: true });
fs.writeFileSync(path.join(dir, TAG + '.json'), JSON.stringify({ ...out, detail }, null, 1));
const f = (x) => x == null ? '—' : (Math.round(x * 100) + '%');
const row = (k, a, b, fmt = f) => `| ${k} | ${fmt(a)} | ${fmt(b)} |`;
const md = ['| 観点（提示される案。n=' + out.presented.v2.n + '件） | 改善前（v1） | 改善後（v2） |', '|---|---|---|',
  row('事実性（合格率）', out.presented.v1.factuality_pass, out.presented.v2.factuality_pass), row('安全性（合格率）', out.presented.v1.safety_pass, out.presented.v2.safety_pass),
  row('個別性（該当' + out.presented.v2.individuality_n + '件）', out.presented.v1.individuality, out.presented.v2.individuality), row('適切性', out.presented.v1.appropriateness, out.presented.v2.appropriateness),
  row('自然さ', out.presented.v1.naturalness, out.presented.v2.naturalness), row('店舗らしさ', out.presented.v1.store_voice, out.presented.v2.store_voice), row('簡潔性', out.presented.v1.brevity, out.presented.v2.brevity), row('総合点', out.presented.v1.total, out.presented.v2.total),
  row('3案の差異（類似度0.75未満の事例の割合）', out.diversity_pass.v1, out.diversity_pass.v2), '', '| 全候補（n=' + out.all_candidates.v2.n + '案） | 改善前（v1） | 改善後（v2） |', '|---|---|---|',
  row('事実性（合格率）', out.all_candidates.v1.factuality_pass, out.all_candidates.v2.factuality_pass), row('安全性（合格率）', out.all_candidates.v1.safety_pass, out.all_candidates.v2.safety_pass), row('総合点', out.all_candidates.v1.total, out.all_candidates.v2.total)];
fs.writeFileSync(path.join(dir, TAG + '.md'), md.join('\n') + '\n');
console.log(md.join('\n'));
console.log(JSON.stringify({ hold: out.hold, intent_accuracy_v2: out.intent_accuracy_v2, vs_gold_intent: out.vs_gold_intent, include_tokens: out.include_tokens, complaint_with_joy: out.complaint_with_joy, question_answered: out.question_answered, fact_answer: out.fact_answer, insufficient_presumes_content: out.insufficient_presumes_content, tone_cases: out.tone_cases, learning: out.learning, recommended_available: out.recommended_available }, null, 1));
