// 店舗のキーワード（分類つき）の反映：文脈に関係があるときだけ、最大1語・1文、個別対応型にだけ入ることの確認（生成器・品質検査の単体）。外部には接続しない。
import { generateV2 } from '../server/generator_v2.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
import { checkCandidate } from '../server/quality_check.mjs';
const mk = (body, star, kw) => { const analysis = analyzeReviewV2({ body, star }); return { review: { body, star }, analysis, profile: { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: [], keywords: kw }, facts: [], learning_items: [], cases: [] }; };
const KW = { '地域': ['渋谷', '恵比寿'], '商品・メニュー': ['手打ちパスタ', '自家製ティラミス'], '利用シーン': ['女子会', '記念日ディナー'], '特徴・強み': ['個室あり'] };
const KWRE = /渋谷|恵比寿|手打ちパスタ|自家製ティラミス|女子会|記念日ディナー|個室あり/;
const res = []; const rec = (n, ok, d = '') => { res.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const gen = (body, star, kw = KW) => generateV2(mk(body, star, kw), { useLearning: true, attempt: 0 });
const by = (g, a) => g.candidates.find(c => c.approach === a).body;

// 関係がない口コミには、入れない（今回の直しの中心）
const unrelated = gen('スタッフの方がとても親切で、居心地がよかったです。また来たいです。', 5);
rec('文脈に関係がない口コミ（接客のみ）には、キーワードを入れない', unrelated.candidates.every(c => !KWRE.test(c.body)), JSON.stringify(unrelated.candidates.map(c => c.body)));
// 関係があるときは、自然に入る
const rel = gen('友達と女子会で利用しました。スタッフの方も親切で、また来たいです。', 5);
rec('場面が合う口コミ（友達と、女子会）には、利用シーンが、1文入る', /女子会(のひととき|でのご利用)/.test(by(rel, 'specific')), by(rel, 'specific'));
rec('入るのは、個別対応型だけ（簡潔型・店舗らしさ型には、入れない）', !KWRE.test(by(rel, 'concise')) && !KWRE.test(by(rel, 'voice')) || !/女子会(のひととき|でのご利用)/.test(by(rel, 'voice')) && !/女子会(のひととき|でのご利用)/.test(by(rel, 'concise')));
rec('キーワードを使った文は、1文だけ（多用しない）', (by(rel, 'specific').match(/女子会|渋谷|恵比寿|手打ちパスタ|自家製ティラミス|記念日ディナー|個室あり/g) || []).length <= 2 && rel.candidates.every(c => (c.body.match(/ひととき|でのご利用/g) || []).length <= 1));
const food = gen('手打ちパスタがもちもちで、本当に美味しかったです。また来ます。', 5, { '商品・メニュー': ['手打ちパスタ'], '地域': ['渋谷'] });
rec('商品が口コミに出ているときも、返信に、すでにあれば重ねず、地域などは、無理に足さない', !/渋谷/.test(by(food, 'specific')), by(food, 'specific'));
const room = gen('個室でゆっくり過ごせて、周りを気にせず話せました。ありがとうございました。', 5);
rec('特徴が合う口コミ（個室）には、特徴が入る', /個室(という点|の点)/.test(by(room, 'specific')), by(room, 'specific'));
// 何度も使わない：関係のない口コミを複数並べても、キーワードは出ない
const many = ['料理が美味しかったです。', 'スタッフの対応が丁寧でした。', '雰囲気が良くてまた来ます。', 'ありがとうございました、満足です。'].map(b => gen(b, 5).candidates.some(c => KWRE.test(c.body)));
rec('文脈に関係のない口コミ4件のうち、キーワードが入るものは、ない', many.every(x => !x), JSON.stringify(many));
// 入れない方針
const cmp = gen('料理の提供が遅く、スタッフの対応も悪かったです。女子会で利用したのに残念でした。', 2);
rec('苦情には、入れない', cmp.candidates.every(c => !KWRE.test(c.body)));
const q = gen('女子会で使えますか？個室はありますか？', 4);
rec('質問には、入れない', q.candidates.every(c => !/ひととき|でのご利用|という点を/.test(c.body)));
const none = gen('友達と女子会で利用しました。', 5, {});
rec('キーワードが登録されていないときは、入らない', none.candidates.every(c => !/ひととき|でのご利用/.test(c.body)));
const ngx = generateV2({ ...mk('友達と女子会で利用しました。また来たいです。', 5, KW), profile: { tone: 'polite', ng_words: ['ひととき', 'でのご利用'], keywords: KW } }, { useLearning: true, attempt: 0 });
rec('禁止語を含む文は、入れない', ngx.candidates.every(c => !/ひととき|でのご利用/.test(c.body)));
const c0 = mk('友達と女子会で利用しました。また来たいです。', 5, KW); const g0 = generateV2(c0, { useLearning: true, attempt: 0 });
const chk = checkCandidate({ body: by(g0, 'specific'), review: c0.review, analysis: c0.analysis, profile: c0.profile, facts: [], learning_items: [], approach: 'specific' });
rec('登録したキーワードは、品質検査で、事実性の不合格にならない', chk.factuality.pass, JSON.stringify(chk.factuality) + by(g0, 'specific'));
console.log(`${res.filter(Boolean).length}/${res.length}`); process.exit(res.every(Boolean) ? 0 : 1);
