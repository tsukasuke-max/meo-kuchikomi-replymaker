// M1 返信生成 v2（ローカルの雛形。外部AIではない）。返信方針（意図）に沿って、アプローチの違う3案を作る。
// 入力：口コミ全文・分析v2・店舗の方針・確定した店舗情報・active の学習項目／事例（DBが返したものだけ）。
// 守ること：口コミと登録された事実にない事実を書かない／苦情に、称賛・喜びの文を書かない／補償・約束をしない／質問は、事実で答えるか、案内する／苦情・混在では、丁寧な語調に固定する。
import { splitSentences } from './analysis_v2.mjs';
export const GENERATOR_VERSION = 'stub-gen-0.2';

const hash = (s) => [...s].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, 7);
const pick = (arr, seed) => arr[seed % arr.length];
const stripEnd = (s) => s.replace(/[。！？!?\s]+$/g, '');
const MEAL = ['ランチ', 'モーニング', 'ディナー'];

// 指摘・要望の対象を、口コミの言葉から作る（口コミにない原因・事情は、書かない）
function issueItem(a, kind) {   // 「〜の件」
  const sp = a.specifics || [];
  const time = sp.find(x => x.type === 'time'), staff = sp.find(x => x.type === 'staff');
  switch (kind) {
    case 'wait': return time ? `${time.text}お待たせしてしまった件` : 'お待たせしてしまった件';
    case 'service': return staff && !['スタッフ', '店員'].includes(staff.text) ? `${staff.text}でのご対応の件` : 'スタッフの対応の件';
    case 'food': return 'お料理についての件';
    case 'price': return 'お値段についての件';
    case 'space': return 'お席・店内の環境の件';
    case 'clean': return '清潔面の件';
    default: return 'いただいたご指摘の件';
  }
}
const issueShort = (a, kind) => issueItem(a, kind).replace(/の件$/, '').replace(/してしまった件$/, 'してしまったこと');
const REQUEST_ITEM = { space: 'お席・店内の広さについてのご要望', food: 'お料理についてのご要望', service: '接客についてのご要望', price: 'お値段についてのご要望', wait: 'ご提供の時間についてのご要望', clean: '清潔面についてのご要望' };
const firstIssue = (a) => (a.issues || [])[0] || null;
const requestItem = (a) => { const k = (a.issues || []).find(x => REQUEST_ITEM[x]); return k ? REQUEST_ITEM[k] : 'いただいたご要望'; };

function echoes(a, F) {   // 口コミにある具体的な内容への応答（口コミにあるものだけ）
  const sp = a.specifics || [], out = {};
  let foods = sp.filter(x => x.type === 'food').map(x => x.text);
  if (foods.some(f => !MEAL.includes(f))) foods = foods.filter(f => !MEAL.includes(f));
  foods = foods.slice(0, 2);
  const person = sp.find(x => x.type === 'person'), staff = sp.find(x => x.type === 'staff');
  const praise = a.intent === 'praise' || a.intent === 'question' || a.intent === 'request';
  if (foods.length) { out.food = F(`${foods.join('・')}をお楽しみいただけたとのこと、嬉しく存じます。`, `${foods.join('・')}を楽しんでいただけて、とても嬉しいです。`); out.foodShort = `${foods[0]}へのお言葉、ありがとうございます。`; out.foodAgain = F(`${foods[0]}を、またぜひお召し上がりください。`, `${foods[0]}、またぜひ食べに来てくださいね。`); out.foodName = foods; }
  if (praise) {
    if (person) out.person = F(`${person.text}へのお言葉は、本人にも伝えさせていただきます。`, `${person.text}にも、お言葉をしっかり伝えますね。`);
    else if (staff && (a.topics || []).includes('接客') && a.intent === 'praise') out.staff = F('スタッフへのお言葉、何よりの励みになります。', 'スタッフへのお言葉、みんなの励みになります。');
    if ((a.topics || []).includes('雰囲気') && a.intent === 'praise') out.atmos = F('店内でゆっくりお過ごしいただけたとのこと、ありがたく存じます。', '店内でゆっくり過ごしていただけて、うれしいです。');
  }
  return out;
}

// 返信方針ごとに、3つのアプローチ（specific＝個別対応／concise＝簡潔／voice＝店舗らしさ）の文を作る
function sentencesFor(ctx, approach, tone, seed) {
  const a = ctx.analysis, P = a.policy, T = tone;
  const F = (polite, friendly) => (T === 'friendly' ? friendly : polite);
  const thanks = F(pick(['ご来店いただき、誠にありがとうございます。', 'このたびはご来店いただき、ありがとうございます。'], seed), pick(['ご来店ありがとうございます。', 'お越しいただき、ありがとうございます。'], seed));
  const voice = F('ありがとうございます。お言葉を頂戴し、大変嬉しく存じます。', 'ありがとうございます。そう言っていただけて、みんなで喜んでいます。');
  const e = echoes(a, F);
  const S = [];
  if (P === 'praise_specific') {
    if (approach === 'specific') S.push(thanks, ...[e.food, e.person || e.staff, e.atmos].filter(Boolean).slice(0, 2));
    else if (approach === 'concise') S.push(e.foodName ? F(`${e.foodName[0]}へのお言葉、ありがとうございます。`, `${e.foodName[0]}の感想、うれしいです。ありがとうございます。`) : F('ご感想をありがとうございます。', 'ご感想、うれしいです。ありがとうございます。'));
    else S.push(voice, ...(e.foodAgain ? [e.foodAgain] : e.atmos ? [e.atmos] : e.person ? [e.person] : e.staff ? [e.staff] : []));
  } else if (P === 'brief' && a.cautious) {   // 情報が少なく、評価が高くない口コミ：感謝と、ご意見の受け止めのみ（喜び・称賛・具体的な内容を、前提にしない）
    if (approach === 'specific') S.push(thanks, 'いただいたご感想は、今後の参考にさせていただきます。');
    else if (approach === 'concise') S.push(F('ご感想をありがとうございます。', 'ご感想、ありがとうございます。'));
    else S.push(F('ご来店いただき、誠にありがとうございます。', 'ご来店ありがとうございます。'), 'ご意見として、大切に受け止めます。');
  } else if (P === 'praise_brief' || P === 'brief') {
    if (approach === 'specific') S.push(thanks, F('お声をお寄せいただき、励みになります。', 'お声をいただけて、うれしいです。'));
    else if (approach === 'concise') S.push(F('ご来店ありがとうございました。', 'ご来店、ありがとうございました。また会えるのを楽しみにしていますね。'));
    else S.push(thanks, F('大変嬉しく存じます。', 'とても嬉しいです。'));
  } else if (P === 'complaint') {
    const k = firstIssue(a), item = issueItem(a, k);
    if (approach === 'specific') S.push(`${item}について、ご不快な思いをおかけしてしまい、申し訳ございません。`, 'いただいたご指摘は、真摯に受け止め、スタッフ間で共有いたします。');
    else if (approach === 'concise') S.push(`${issueShort(a, k)}につきまして、ご不快な思いをおかけし、申し訳ございません。`);
    else S.push('このたびは、貴重なご意見をお寄せいただき、ありがとうございます。', `${item}について、お詫び申し上げます。`, '今後の参考にさせていただきます。');
  } else if (P === 'request') {
    const rp = requestItem(a);
    if (approach === 'specific') S.push(thanks, `${rp}、ありがとうございます。`, F('いただいたご意見は、今後の運営の参考にさせていただきます。', 'いただいたご意見は、今後の参考にさせてくださいね。'));
    else if (approach === 'concise') S.push(`${rp}、ありがとうございます。`, F('今後の参考にいたします。', '今後の参考にしますね。'));
    else S.push(F('ご来店いただき、誠にありがとうございます。', 'ご来店ありがとうございます。'), `${rp}、確かにお預かりしました。`, F('スタッフ一同で、共有いたします。', 'スタッフみんなで共有しますね。'));
  } else if (P === 'question') {
    const q = stripEnd((a.questions || [])[0] || '');
    const f = ctx.matchedFact;
    const factAns = f ? `${f.kind}は、${f.content}です。` : null;
    const ans = factAns || F('お手数ですが、詳細は店舗へ直接お問い合わせください。', 'お手数ですが、くわしくは店舗へ直接お問い合わせくださいね。');
    const ansShort = factAns || F('詳細は、店舗へお問い合わせください。', 'くわしくは、お店にお問い合わせくださいね。');
    const ansVoice = factAns || F('ご不明な点は、お問い合わせの際に、お気軽にお声がけください。', 'わからないことは、お気軽にお店で聞いてくださいね。');
    const qp = q ? `「${q}」とのご質問、ありがとうございます。` : 'ご質問をありがとうございます。';
    if (approach === 'specific') S.push(thanks, qp, ans);
    else if (approach === 'concise') S.push(F('ご質問ありがとうございます。', 'ご質問、ありがとうございます。'), ansShort);
    else S.push(F('お問い合わせいただき、ありがとうございます。', 'ご質問、うれしいです。ありがとうございます。'), ansVoice, ...(e.foodShort ? [e.foodShort] : []));
  } else if (P === 'mixed') {
    const k = firstIssue(a), item = issueItem(a, k);
    const food = (a.specifics || []).filter(x => x.type === 'food' && !MEAL.includes(x.text)).map(x => x.text).slice(0, 2);
    const good = food.length ? `${food.join('・')}をお楽しみいただけたとのこと、ありがとうございます。` : 'ご来店ありがとうございます。';
    if (approach === 'specific') S.push(good, `一方で、${item}について、ご不快な思いをおかけしてしまい、申し訳ございません。`, '真摯に受け止め、スタッフ間で共有いたします。');
    else if (approach === 'concise') S.push(`${issueShort(a, k)}につきまして、申し訳ございません。`, food.length ? `${food[0]}へのお言葉も、ありがとうございます。` : 'ご意見をありがとうございます。');
    else S.push('このたびは、貴重なご意見をお寄せいただき、ありがとうございます。', `${item}について、お詫び申し上げます。`, food.length ? `${food.join('・')}へのお言葉も、励みになります。` : '今後の参考にさせていただきます。');
  }
  return S;
}

// 店舗のキーワード（分類：地域／商品・メニュー／利用シーン／特徴・強み）から、返信に添える1文を作る。
// 方針：口コミの文脈に関係があるときだけ入れる（口コミに、その語、または、その場面を表す言葉が出ているとき）。関係がなければ、入れない。
//   入れるのは、最大1語・1文。事実を作らない（店舗が登録した語を、口コミの話題に結びつけて使うだけ）。
const SCENE_HINT = [
  [/女子会|女子|友達|友人|ママ友|仲間/, ['女子会', '友達', '友人']],
  [/記念日|誕生日|お祝い|アニバーサリー|プロポーズ|結婚/, ['記念日', '誕生日', 'お祝い', 'アニバーサリー']],
  [/デート|彼氏|彼女|夫婦|カップル/, ['デート', 'カップル', '夫婦']],
  [/家族|子供|子ども|お子様|赤ちゃん/, ['家族', 'ファミリー', '子連れ', 'お子様']],
  [/接待|会食|打ち上げ|歓迎会|送別会|宴会|会社/, ['接待', '会食', '宴会', '歓送迎会']],
];
const FEATURE_HINT = [[/個室|プライベート|周りを気にせず/, ['個室']], [/駅近|駅から|近くて|アクセス/, ['駅近', 'アクセス']], [/落ち着|静か|ゆっくり|くつろ/, ['落ち着', '静か', 'ゆっくり', '隠れ家']], [/テラス|景色|眺め|夜景/, ['テラス', '景色', '眺め', '夜景']]];
function related(list, body, hints) {
  for (const w of list) if (body.includes(w.replace(/(あり|有り|完備)$/, ''))) return w;                                  // 口コミに、そのままある
  for (const [re, keys] of hints) if (re.test(body)) { const w = list.find(x => keys.some(k => x.includes(k))); if (w) return w; }   // 口コミの場面と、関係がある
  return null;
}
function keywordSentence(kw, body, seed, a, already = '') {
  if (!kw || typeof kw !== 'object' || a.sentiment === 'negative') return null;
  const ok = (cat) => (kw[cat] || []).filter(w => w && !already.includes(w));
  const p = related(ok('商品・メニュー'), body, []), s = related(ok('利用シーン'), body, []);
  const f = related(ok('特徴・強み'), body, []), r = related(ok('地域'), body, []);
  const V = (arr) => arr[seed % arr.length];
  if (p) return { hit: p, text: V([`${p}を気に入っていただけて、何よりです。`, `${p}をお楽しみいただけて、嬉しいです。`]) };
  if (s) return { hit: s, text: V([`${s}のひとときに、ご利用いただけて嬉しいです。`, `${s}でのご利用、嬉しく思います。`]) };
  if (f) { const g = f.replace(/(あり|有り|完備|あります)$/, ''); return { hit: f, text: V([`${g}という点を、気に入っていただけて嬉しいです。`, `${g}の点を、お楽しみいただけて何よりです。`]) }; }
  if (r) return { hit: r, text: V([`${r}での時間を、お楽しみいただけて嬉しいです。`, `${r}まで足をお運びいただき、ありがとうございます。`]) };
  return null;
}

// 文量の調整（返信ルール）：肯定的な口コミ＝本文の約2倍、否定的な口コミ（苦情・混在・評価が高くない）＝本文と同程度、上限500字。
// 足りないときだけ、事実を作らない・自画自賛しない・問いかけない・約束しない文を、順に足す（口コミの内容に、新しい要素を足さない）。簡潔型は、短い案として、そのまま。
const FILL = {
  pos: { polite: ['いただいたお言葉は、スタッフ全員で共有いたします。', '日々の営業に励むうえで、大きな支えとなります。', 'お寄せいただいたご感想を、今後の運営の参考にしてまいります。', '次回のご来店でも、お役に立てるよう努めてまいります。'],
         friendly: ['いただいたお言葉は、スタッフみんなで共有しますね。', '日々の営業を続けるうえで、大きな支えになります。', 'お寄せいただいたご感想を、これからの運営の参考にしますね。', '次に来ていただくときも、お役に立てるよう努めますね。'] },
  neg: { polite: ['いただいたご指摘は、スタッフ間で共有いたします。', 'ご不便をおかけした点は、運営の見直しの材料として受け止めております。', '同じことを繰り返さないよう、日々の業務の中で、確認を重ねてまいります。', 'お寄せいただいた内容は、今後の対応を考える際の大切な手がかりといたします。'],
         friendly: [] },
};
function fillSentences(grp, tone, seed, sents, biz) {
  const l = [...(grp === 'pos' && tone !== 'friendly' && FILL_BIZ[biz] ? [FILL_BIZ[biz]] : []), ...(FILL[grp][tone === 'friendly' && grp === 'pos' ? 'friendly' : 'polite'] || [])];
  const k = seed % Math.max(1, l.length);
  return [...l.slice(k), ...l.slice(0, k)].filter(x => !sents.some(s => s.includes(x.slice(0, 8))));
}

// 店舗情報（カテゴリ・店舗紹介文）と店舗名から、業態を読み取る。返信の言葉選びの背景にだけ使い、紹介文の文面は、返信に書き写さない（返信ルール）。
export function businessType(ctx) {
  const t = (ctx.facts || []).map(f => f.kind + f.content).join('') + (ctx.store?.name || '');
  if (/美容|ヘア|サロン|カット|カラー|ネイル|エステ|理容|まつげ|マッサージ|整体/.test(t)) return 'beauty';
  if (/カフェ|レストラン|食堂|居酒屋|バー|ラーメン|パスタ|ランチ|ディナー|飲食|料理|メニュー|パン|ケーキ|焼肉|寿司|スイーツ|コーヒー|定食/.test(t)) return 'food';
  return 'other';
}
const FILL_BIZ = { food: 'お食事のひとときを、これからも支えられるよう努めてまいります。', beauty: '施術を通じて、日々の暮らしのお役に立てるよう努めてまいります。' };

// 候補3案を作る。useLearning が真のときだけ、active の学習項目・事例を、方針に適合する範囲で適用する（適用したものを refs に記録する）
export function generateV2(ctx, { useLearning, attempt = 0 }) {
  const a = ctx.analysis, profile = ctx.profile || {}, P = a.policy;
  const seed = hash(ctx.review.body) + attempt * 7;
  const sensitive = P === 'complaint' || P === 'mixed';   // 苦情・混在では、店舗の語調に関わらず、丁寧に固定する
  const tone = sensitive ? 'polite' : (profile.tone || 'polite');
  const items = useLearning ? (ctx.learning_items || []) : [];
  const cases = useLearning ? (ctx.cases || []) : [];
  const refs = { learning_items: [], cases: [], facts: [], profile: !!profile.tone };
  let matchedFact = null;   // 質問に答える事実（確定した店舗情報から、質問の語に合うもの）
  if (P === 'question') {
    const q = (a.questions || []).join('');
    matchedFact = (ctx.facts || []).find(f => q.includes(f.kind) || (f.kind === '営業時間' && /営業|何時|時間|休み|定休/.test(q)) || (f.kind === '提供' && /メニュー|ランチ|ケーキ|提供|ある/.test(q))) || null;
    if (matchedFact) refs.facts.push(matchedFact.id);
  }
  const ngWords = profile.ng_words || [];
  const biz = businessType(ctx);   // 店舗情報から読み取った業態（言葉選びの背景）
  const signoff = profile.signoff || 'またのご来店を心よりお待ちしております。';
  const C = { ...ctx, matchedFact };
  const out = [];
  for (const approach of ['specific', 'concise', 'voice']) {
    let sents = sentencesFor(C, approach, tone, seed).flatMap(s => splitSentences(s));
    const used = [];
    for (const it of items) if (it.kind === 'avoid_phrase') {   // 避ける語句：すべての方針で適用
      const before = sents.length; sents = sents.filter(s => !s.includes(it.content) && !it.content.includes(s)); if (sents.length !== before) used.push(it.id);
    }
    const lenShort = items.find(it => it.kind === 'length' && it.content === '短め');   // 文量の学習（承認済み）：修正で、短くされることが多い店舗は、2文までに絞る（簡潔型を除く）
    if (lenShort && approach !== 'concise' && sents.length > 2) { sents = sents.slice(0, 2); used.push(lenShort.id); }
    let closing = sensitive ? '何卒、よろしくお願い申し上げます。' : signoff;
    if (!sensitive && ['praise_specific', 'praise_brief', 'brief'].includes(P)) {
      for (const c of cases) { if (!c.tags?.length || c.tags.some(t => (a.topics || []).includes(t))) { closing = c.closing; used.push({ case: c.id }); break; } }
    }
    if (['praise_specific', 'praise_brief', 'request'].includes(P) && approach !== 'concise') {   // 使う語句：称賛・要望の返信にだけ追加（苦情・質問・混在・情報不足には追加しない）
      for (const it of items) if (it.kind === 'use_phrase' && !sents.some(s => s.includes(it.content))) { sents.push(it.content.endsWith('。') ? it.content : it.content + '。'); used.push(it.id); }
    }
    if (approach === 'specific' && !sensitive && !(lenShort && used.includes(lenShort.id)) && !(P === 'brief' && a.cautious) && ['praise_specific', 'praise_brief', 'brief'].includes(P)) {
      const ks = keywordSentence(profile.keywords, ctx.review.body, seed, a, sents.join(''));   // 店舗のキーワード：称賛・要望の返信にだけ、1文、自然に織り込む（苦情・質問・混在には入れない）
      if (ks) sents.push(ks.text);
    }
    const hoursFact = (ctx.facts || []).find(x => x.kind === '営業時間' && x.content.length <= 60);
    if (approach === 'specific' && hoursFact && ['praise_specific', 'praise_brief', 'brief', 'request'].includes(P) && /営業時間|閉店|開店|定休|何時まで|何時から|休みの日/.test(ctx.review.body) && !sents.some(s => s.includes(hoursFact.content))) {
      sents.push(`営業時間は、${hoursFact.content}です。`); if (!refs.facts.includes(hoursFact.id)) refs.facts.push(hoursFact.id);   // 口コミの話題に直結する案内のみ
    }
    {   // 文量の調整：口コミ本文があるときだけ。簡潔型・質問・情報不足は、対象外
      const rl = (ctx.review.body || '').trim().length;
      const grp = (P === 'complaint' || P === 'mixed' || a.cautious) ? 'neg' : ['praise_specific', 'praise_brief', 'brief', 'request'].includes(P) ? 'pos' : null;
      if (grp && approach !== 'concise' && rl > 0 && !(lenShort && used.includes(lenShort.id))) {   // 承認済みの学習「文量：短め」があるときは、学習を優先し、足さない
        const target = Math.min(480, grp === 'pos' ? rl * 2 : rl);
        let cur = sents.join('').length + closing.length;
        const bz = grp === 'pos' && tone !== 'friendly' && approach === 'specific' ? FILL_BIZ[biz] : null;   // 店舗情報から読み取った業態に合う言葉選び（背景知識。紹介文の文面ではない）
        if (bz && !ngWords.some(w => bz.includes(w)) && cur + bz.length <= Math.max(target * 1.7, target + 45)) { sents.push(bz); cur += bz.length; }
        for (const fl of fillSentences(grp, tone, seed, sents, biz)) {
          if (cur >= target * 0.9 || cur + fl.length > Math.max(target * 1.25, target + 30)) break;
          if (ngWords.some(w => fl.includes(w))) continue;
          sents.push(fl); cur += fl.length;
        }
      }
    }
    if (!(approach === 'concise' && P === 'question')) sents.push(closing);   // 質問への簡潔型は、結びを省く
    sents = sents.filter(s => !ngWords.some(w => s.includes(w)));
    out.push({ approach, style: approach, body: sents.join(''), used });
  }
  if (useLearning) for (const c of out) for (const u of c.used) {
    if (typeof u === 'string' && !refs.learning_items.includes(u)) refs.learning_items.push(u);
    else if (u && u.case && !refs.cases.includes(u.case)) refs.cases.push(u.case);
  }
  return { candidates: out.map(({ style, body, approach }) => ({ style, body, approach })), refs, generator: GENERATOR_VERSION, policy: P };
}
