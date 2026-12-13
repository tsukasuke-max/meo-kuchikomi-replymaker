// 返信ルール（疑問形・絵文字・自画自賛・500字・「コメントなし」への言及の禁止）の検査と、生成器の出力が、ルールに合うことの確認。外部には接続しない。
import { ruleIssues, checkCandidate } from '../server/quality_check.mjs';
import { generateV2 } from '../server/generator_v2.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';
const res = []; const rec = (n, ok, d = '') => { res.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const has = (t, re) => ruleIssues(t).some(x => re.test(x));
rec('疑問形（いかがでしたでしょうか）を検出する', has('ご来店ありがとうございます。いかがでしたでしょうか。', /問いかけ/));
rec('「？」を検出する', has('お味はどうでしたか？', /問いかけ/));
rec('引用の中の「？」は、問わない（質問への返信で、質問を引用する場合）', !has('「予約はできますか？」とのご質問、ありがとうございます。', /問いかけ/));
rec('絵文字を検出する', has('ありがとうございます😊', /絵文字/));
rec('店舗側の自画自賛（こだわり・厳選・自慢）を検出する', has('こだわりの食材を厳選しております。', /自画自賛/));
rec('お客様の言葉を受け止める形（美味しくお召し上がりいただけて）は、よい', !has('美味しくお召し上がりいただけて、何よりです。', /自画自賛/));
rec('500字超を検出する', has('あ'.repeat(501), /500/));
rec('「コメントはありませんが」への言及を検出する', has('コメントはありませんが、評価をありがとうございます。', /コメント/));
// 生成器の出力が、ルールに合う（多様な口コミ）
const reviews = [['ランチのパスタがとても美味しかったです。スタッフの方も親切でした。', 5], ['友達と女子会で利用しました。また来たいです。', 5], ['料理の提供が遅く、対応も悪かったです。', 2], ['駐車場はありますか？予約はできますか？', 4], ['普通でした。', 3], ['個室でゆっくり過ごせました。ありがとうございました。', 5], ['営業時間を教えてください。', 4], ['料理は美味しかったが、接客が残念でした。', 3]];
const KW = { '地域': ['渋谷'], '商品・メニュー': ['パスタ'], '利用シーン': ['女子会'], '特徴・強み': ['個室あり'] };
let bad = [];
for (const [body, star] of reviews) {
  const analysis = analyzeReviewV2({ body, star });
  const ctx = { review: { body, star }, analysis, profile: { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: [], keywords: KW }, facts: [], learning_items: [], cases: [] };
  for (const c of generateV2(ctx, { useLearning: true, attempt: 0 }).candidates) { const r = ruleIssues(c.body); if (r.length) bad.push(body.slice(0, 12) + ':' + c.approach + ':' + r.join('/')); }
}
rec('生成器の出力（8種の口コミ×3案）が、返信ルールに合う', bad.length === 0, bad.join(' | '));
const t = checkCandidate({ body: '心を込めてお料理を仕上げております。', review: { body: 'よかった', star: 5 }, analysis: analyzeReviewV2({ body: 'よかった', star: 5 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査の安全性（合否）に、返信ルールの違反が、反映される', !t.safety.pass && t.safety.issues.some(x => x.startsWith('返信ルール')), JSON.stringify(t.safety));
const tf = checkCandidate({ body: 'ご不快な思いをおかけし、申し訳ございません。いただいたご指摘は、スタッフ間で共有いたします。', review: { body: '対応が遅かった', star: 2 }, analysis: analyzeReviewV2({ body: '対応が遅かった', star: 2 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('確認していない対応の断定（共有いたします）は、事実性の不合格になる', !tf.factuality.pass, JSON.stringify(tf.factuality));
const bad2 = []; for (const [body, star] of [['料理の提供が遅く、対応も悪かったです。', 2], ['料理は美味しかったが、接客が残念でした。', 3], ['もっと席を増やしてほしいです。', 4]]) { const an = analyzeReviewV2({ body, star }); for (const c of generateV2({ review: { body, star }, analysis: an, profile: { tone: 'polite', ng_words: [] }, facts: [], learning_items: [], cases: [] }, { useLearning: true, attempt: 0 }).candidates) if (/共有|周知|指導|徹底|再発防止|改善いたし|改善しま/.test(c.body)) bad2.push(c.body); }
rec('生成：苦情・混在・要望の返信に、確認していない対応を、書かない', bad2.length === 0, bad2.join('|'));
console.log(`${res.filter(Boolean).length}/${res.length}`); process.exit(res.every(Boolean) ? 0 : 1);
