// 文量の学習（承認済みの「文量：短め」）が、生成に反映されることの確認（生成器の単体）。外部には接続しない。
import { generateV2 } from '../server/generator_v2.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
const body = 'ランチのパスタがとても美味しかったです。スタッフの方も親切で、店内の雰囲気も落ち着いていて、また来たいです。';
const analysis = analyzeReviewV2({ body, star: 5 });
const ctx = (items) => ({ review: { body, star: 5 }, analysis, profile: { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: [] }, facts: [], learning_items: items, cases: [] });
const count = (t) => (t.match(/[。！？]/g) || []).length;
const base = generateV2(ctx([]), { useLearning: true, attempt: 0 });
const withLen = generateV2(ctx([{ id: 'len-1', kind: 'length', content: '短め' }]), { useLearning: true, attempt: 0 });
const res = []; const rec = (n, ok, d = '') => { res.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
rec('文量：短めが適用中でないとき、文数は、そのまま', base.candidates.some((c) => count(c.body) >= 4), JSON.stringify(base.candidates.map(c => count(c.body))));
rec('文量：短めが適用中のとき、個別対応型・店舗らしさ型は、結びを含めて3文以内', withLen.candidates.filter(c => c.approach !== 'concise').every((c) => count(c.body) <= 3), JSON.stringify(withLen.candidates.map(c => count(c.body))));
rec('文量：短めを適用した項目が、参照として記録される', withLen.refs.learning_items.includes('len-1'), JSON.stringify(withLen.refs));
rec('文量：短めの適用で、文が短くなる', withLen.candidates.some((c, i) => c.body.length < base.candidates[i].body.length));
const ng = res.filter(x => !x).length; console.log(`文量の学習（生成器）：合格 ${res.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
