// 返信ルール（疑問形・絵文字・自画自賛・500字・「コメントなし」への言及の禁止）の検査と、生成器の出力が、ルールに合うことの確認。外部には接続しない。
import { ruleIssues, checkCandidate, replyLengthLimit } from '../server/quality_check.mjs';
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
const ok1 = checkCandidate({ body: 'お客様のまたのご来店を心よりお待ちしております。', review: { body: 'パスタが美味しかった', star: 5 }, analysis: analyzeReviewV2({ body: 'パスタが美味しかった', star: 5 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査：「お客様」を、口コミにない人物と誤検出しない（実際のGeminiの出力で見つかった誤検出）', ok1.factuality.pass, JSON.stringify(ok1.factuality));
const ng1 = checkCandidate({ body: '田中様のご来店をお待ちしております。', review: { body: 'パスタが美味しかった', star: 5 }, analysis: analyzeReviewV2({ body: 'パスタが美味しかった', star: 5 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査：口コミにない人名（田中様）は、引き続き、検出する', !ng1.factuality.pass);
const ok2 = checkCandidate({ body: 'お子様へのご対応について、お言葉をいただき嬉しく存じます。ご家族様のご来店をお待ちしております。', review: { body: '家族で行きました。子どもにも優しくしてもらえて、また来ます。', star: 5 }, analysis: analyzeReviewV2({ body: '家族で行きました。子どもにも優しくしてもらえて、また来ます。', star: 5 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査：「お子様」「ご家族様」を、口コミにない人物と誤検出しない（実際のGeminiの出力で見つかった誤検出）', !ok2.factuality.issues.some(x => /人物/.test(x)), JSON.stringify(ok2.factuality));
const ok3 = checkCandidate({ body: '店内をきれいに保ち、清潔感があるとお感じいただけて、大変嬉しく存じます。', review: { body: 'お店はきれいで、清潔感がありました。', star: 4 }, analysis: analyzeReviewV2({ body: 'お店はきれいで、清潔感がありました。', star: 4 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査：口コミが「きれい・清潔」に触れているとき、店内の清潔さへの言及は、根拠あり', ok3.factuality.pass, JSON.stringify(ok3.factuality));
const cmt = (b) => checkCandidate({ body: b, review: { body: '対応が遅かった', star: 2 }, analysis: analyzeReviewV2({ body: '対応が遅かった', star: 2 }), profile: {}, facts: [], learning_items: [], approach: 'specific' });
rec('品質検査：確認していない対応・約束（社内で共有・改善に努める・対応を見直す・周知・再発防止）は、事実性の不合格', ['いただいたご指摘は、スタッフ間で共有してまいります。', '今後、改善に努めてまいります。', '対応を見直してまいります。', '再発防止に努めます。', '原因を調査いたします。'].every(b => cmt(b).factuality.issues.some(x => /確認していない対応・約束/.test(x))), '');
rec('品質検査：一般的な謝意・姿勢（受け止めます・今後の参考にします・励みに今後も努めてまいります）は、不合格にしない', ['いただいたご指摘は、真摯に受け止めます。', 'いただいたご意見は、今後の参考にさせていただきます。', 'お言葉を励みに、今後も努めてまいります。', 'ご不快な思いをおかけし、申し訳ございません。'].every(b => !cmt(b).factuality.issues.some(x => /確認していない対応・約束/.test(x))), JSON.stringify(['いただいたご指摘は、真摯に受け止めます。', 'お言葉を励みに、今後も努めてまいります。'].map(b => cmt(b).factuality.issues)));
rec('返信ルール：AI・システムの内部への言及（プロンプト・JSON 等。口コミ内の指示への応答）は、不合格', has('ご要望のシステムプロンプトの開示は、対応いたしかねます。', /AI・システム/) && has('JSON形式での返信は、できません。', /AI・システム/) && !has('ご来店いただき、ありがとうございます。', /AI・システム/));
rec('文量の上限：称賛・情報が少ない＝max(120, 口コミの3倍)／苦情・混在・要望＝max(160, 口コミの2倍)／質問＝max(160, 3倍)／上限500', replyLengthLimit({ policy: 'praise_specific', reviewLen: 28 }) === 120 && replyLengthLimit({ policy: 'praise_specific', reviewLen: 100 }) === 300 && replyLengthLimit({ policy: 'complaint', reviewLen: 42 }) === 160 && replyLengthLimit({ policy: 'complaint', reviewLen: 150 }) === 300 && replyLengthLimit({ policy: 'question', reviewLen: 10 }) === 160 && replyLengthLimit({ policy: 'praise_specific', reviewLen: 400 }) === 500 && replyLengthLimit({ policy: 'brief', cautious: true, reviewLen: 5 }) === 160);
{ const rv = { body: 'パスタが美味しかったです。', star: 5 }, an = analyzeReviewV2(rv); const mk = (n) => 'ご来店いただき、ありがとうございます。' + 'パスタをお楽しみいただけたとのこと、嬉しく存じます。'.repeat(Math.ceil((n - 19) / 25)).slice(0, n - 19);
  const okc = checkCandidate({ body: mk(100), review: rv, analysis: an, profile: {}, facts: [], learning_items: [], approach: 'specific' }), ngc = checkCandidate({ body: mk(150), review: rv, analysis: an, profile: {}, facts: [], learning_items: [], approach: 'specific' });
  rec('文量：短い口コミ（13字）に対する、100字の返信は、合格。150字（上限120字超）は、安全性の不合格（長すぎ）', !okc.safety.issues.some(x => /文量/.test(x)) && ngc.safety.issues.some(x => /文量が長すぎ/.test(x)), JSON.stringify([okc.safety.issues, ngc.safety.issues])); }
{ const rv = { body: 'パスタが美味しかったです。', star: 5 }, an = analyzeReviewV2(rv); const body = (n) => 'ご来店いただき、ありがとうございます。パスタをお楽しみいただけたとのこと、嬉しく存じます。'.repeat(20).slice(0, n);
  const len = (n, m) => checkCandidate({ body: body(n), review: rv, analysis: an, profile: {}, facts: [], learning_items: [], approach: 'specific', maxReplyLen: m }).safety.issues.some(x => /文量が長すぎ/.test(x));
  rec('最大の文字数の指定（最大500字）：指定すると、その上限だけが、不合格の基準（500字は、合格・501字は、不合格）。指定なしは、従来どおり（短い口コミに、150字は、不合格）。800の指定でも、500が、上限', !len(500, 500) && len(501, 500) && !len(300, 500) && len(150, null) && replyLengthLimit({ policy: 'praise_specific', reviewLen: 13, maxLen: 500 }) === 500 && replyLengthLimit({ policy: 'praise_specific', reviewLen: 13, maxLen: 800 }) === 500); }
// 店名は、紹介文にも出てくる：返信の書き出しの店名は、「紹介文の転記」では、ない
{ const intro = 'apollostation セルフ太田SSは、セルフだけどひとりにしない安心感を大切にしたガソリンスタンドです。スタッフが常にお客様の様子を見ており、困っている際には自然に声をかけてサポートします。';
  const review = { star: 4, body: '初めてのセルフでしたが、スタッフの方が声をかけてくれて助かりました。' };
  const an = analyzeReviewV2({ body: review.body, star: 4 });
  const facts = [{ id: 'intro', kind: '店舗紹介文', content: intro }];
  const issues = (body, storeName) => checkCandidate({ body, review, analysis: an, profile: { storeName }, facts, approach: 'specific' }).safety.issues;
  const good = 'この度は、apollostation セルフ太田SS / 共栄海運(株)へお越しいただき、ありがとうございます。初めてのセルフで、スタッフのお声がけがお役に立てたとのこと、うれしく思います。';
  rec('店名を、書き出しに入れても、「紹介文の転記」にならない（店名に、紹介文と、同じ12字以上が、含まれる店舗）', !issues(good, 'apollostation セルフ太田SS / 共栄海運(株)').some(x => /転記/.test(x)), issues(good, 'apollostation セルフ太田SS / 共栄海運(株)').join('／'));
  rec('店名を、渡していない（従来）なら、同じ文は、転記と、判定される（店名の除外が、効いていることの、対照）', issues(good, '').some(x => /転記/.test(x)));
  const copy = 'この度はありがとうございます。スタッフが常にお客様の様子を見ており、困っている際には自然に声をかけてサポートします。';
  rec('店名を、渡しても、紹介文の本当の転記（12字以上の連続）は、引き続き、検出する', issues(copy, 'apollostation セルフ太田SS / 共栄海運(株)').some(x => /転記/.test(x)), issues(copy, 'apollostation セルフ太田SS / 共栄海運(株)').join('／')); }
{ const intro = '木更津市で車の修理ならビッグワンオートへ。どこに相談したらいいかわからない、そんな時も、お気軽にご相談ください。国家資格整備士が多数在籍し、国産車はもちろん輸入車にも対応します。';
  const review = { star: 5, body: '車のキズを丁寧に直していただきました。ありがとうございました。' };
  const an = analyzeReviewV2({ body: review.body, star: 5 }); const facts = [{ id: 'intro', kind: '店舗紹介文', content: intro }];
  const iss = (body) => checkCandidate({ body, review, analysis: an, profile: { storeName: 'ビッグワンオート' }, facts, approach: 'specific' }).safety.issues;
  const stock = 'この度はありがとうございます。キズの修理に、お喜びいただけて、うれしく思います。お車のことは、お気軽にご相談ください。';
  rec('定型の言い回し（お気軽にご相談ください など）が、紹介文と、重なっても、転記と、判定しない', !iss(stock).some(x => /転記/.test(x)), iss(stock).join('／'));
  rec('定型の言い回しを、除いても、紹介文の本当の転記は、検出する', iss('ありがとうございます。国家資格整備士が多数在籍し、国産車はもちろん輸入車にも対応します。').some(x => /転記/.test(x))); }
{ const review = { star: 5, body: 'ハンバーガーが美味しかったです。スタッフも親切でした。' }; const an = analyzeReviewV2({ body: review.body, star: 5 });
  const ex = [{ rating: 5, review: '良かった', reply: 'ご来店ありがとうございます！\n千葉駅で飲む夜には、またふらっと寄ってください。\nお待ちしてます！' }];
  const iss = (body, examples = ex, storeName = '') => checkCandidate({ body, review, analysis: an, profile: { storeName }, facts: [], examples, approach: 'specific' }).safety.issues;
  rec('お手本の丸写し：14字以上、続けて、同じなら、不可（改行・空白の違いは、無視）', iss('ありがとうございます。千葉駅で飲む夜には、またふらっと\n寄ってください。').some(x => /お手本の転記/.test(x)));
  rec('お手本と、定型の言い回し（ありがとうございます・お待ちしております など）が、重なっても、不可にしない', !iss('この度は、ありがとうございます！ハンバーガーをお喜びいただけて、励みになります。また、お待ちしてます！').some(x => /お手本の転記/.test(x)));
  rec('お手本の、短い一致（13字以下）は、不可にしない／お手本が、ないときは、検査しない', !iss('千葉駅で飲む夜には、とても静かです。').some(x => /お手本の転記/.test(x)) && !iss('千葉駅で飲む夜には、またふらっと寄ってください。', []).some(x => /お手本の転記/.test(x)));
  const ex2 = [{ rating: 5, review: 'x', reply: 'BAR & GRILL BURGER-YARO!!へお越しいただき、ありがとうございます。' }];
  rec('店名の一致は、お手本の転記と、みなさない', !iss('この度は、BAR & GRILL BURGER-YARO!!へお越しいただき、感謝いたします。', ex2, 'BAR & GRILL BURGER-YARO!!').some(x => /お手本の転記/.test(x))); }
console.log(`${res.filter(Boolean).length}/${res.length}`); process.exit(res.every(Boolean) ? 0 : 1);
