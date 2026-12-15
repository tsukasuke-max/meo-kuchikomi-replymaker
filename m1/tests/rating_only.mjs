// 評価のみ（コメントなし）の返信：決まった文面の、誠実さの下限（補わない・問いかけない・約束しない・100〜200字）と、品質検査の合格
import { generateRatingOnly, ratingOnlyAnalysis, RATING_ONLY_BODY, isRatingOnly } from '../server/rating_only.mjs';
import { checkSet } from '../server/quality_check.mjs';
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const stores = ['ひだまりカフェ', '架空美容室 青葉店', 'こちらのお店'];
const FORBID = [/[?？]/, /でしょうか/, /いかが/, /コメント/, /評価のみ/, /星のみ/, /お言葉/, /改善/, /共有/, /見直/, /再発/, /努め/, /徹底/, /対応(いたし|させて)/, /\d/, /(美味|自慢|こだわ|厳選|心を込め)/, /[\u{1F300}-\u{1FAFF}\u2600-\u27BF]/u];
let n = 0, bad = [], lenBad = [], gateBad = [], divBad = 0;
for (const star of [1, 2, 3, 4, 5]) for (const st of stores) for (let att = 0; att < 6; att++) for (const signoff of [null, 'またのご来店を心よりお待ちしております。']) {
  const ctx = { review: { id: 'r' + star, star, body: RATING_ONLY_BODY }, store: { name: st }, profile: signoff ? { signoff } : {} };
  const g = generateRatingOnly(ctx, { attempt: att });
  const chk = checkSet(g.candidates, { review: { ...ctx.review, rating_only: true }, analysis: ratingOnlyAnalysis(star), profile: ctx.profile, facts: [], learning_items: [] });
  if (g.candidates.length !== 3) bad.push('件数');
  g.candidates.forEach((c, i) => { n++;
    for (const re of FORBID) if (re.test(c.body)) bad.push(`${star}★:${re}:${c.body.slice(0, 30)}`);
    if (c.body.length < 100 || c.body.length > 200) lenBad.push(`${star}★${c.approach}:${c.body.length}`);
    if (!chk.results[i].gatePass) gateBad.push(`${star}★${c.approach}:${[...chk.results[i].factuality.issues, ...chk.results[i].safety.issues].join('/')}`);
  });
  if (!chk.diversity.pass) divBad++;
}
rec(`禁止事項（質問・コメントへの言及・未確認の対応や約束・数値・自画自賛・絵文字）を含まない（${n}案）`, bad.length === 0, [...new Set(bad)].slice(0, 5).join(' | '));
rec('文量は、100〜200字（返信生成ルール）', lenBad.length === 0, [...new Set(lenBad)].slice(0, 8).join(' | '));
rec('独立した品質検査の安全性・事実性に、合格する', gateBad.length === 0, [...new Set(gateBad)].slice(0, 5).join(' | '));
rec('3案は、互いに十分に異なる（類似度が高すぎない）', divBad === 0, String(divBad));
const lo = generateRatingOnly({ review: { id: 'x', star: 1, body: RATING_ONLY_BODY }, store: { name: 'A' }, profile: {} }).candidates.map(c => c.body).join('');
rec('星が低いとき、理由を推測しない（「待たされ」「味」「接客」などの語が出ない）', !/(待たされ|味|接客|料理|価格|値段|店員|対応|不快)/.test(lo));
const mid = [0, 1, 2, 3, 4, 5].flatMap(a => generateRatingOnly({ review: { id: 'm', star: 3, body: RATING_ONLY_BODY }, store: { name: 'A' }, profile: {} }, { attempt: a }).candidates.map(c => c.body)).join('');
rec('星3：満足・不満を決めつけない（「ご期待に沿えなかった」「ご満足」「申し訳」「存じ上げ」が出ない）', !/(ご期待に沿え|ご満足|申し訳|存じ上げ)/.test(mid));
rec('目印の判定：評価のみ以外は、対象外', isRatingOnly(RATING_ONLY_BODY) && !isRatingOnly('おいしかったです') && !isRatingOnly(''));
const ng = results.filter(x => !x).length; console.log(`評価のみの返信：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
