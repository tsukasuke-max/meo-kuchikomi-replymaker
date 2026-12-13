// 【改善前の生成器（比較用に保存。M1の初版）。本番では使わない】
// M1のローカル・スタブ（外部AIには接続しない）。口コミの分析と返信文の生成を、固定の規則・雛形で行う。
// 目的：生成の「入口」（記録・保留の強制・参照した学習項目の記録）と、学習の仕組みを、動かして確かめること。
// 限界：AIの品質は測れない（雛形の出力）。学習あり／なしの差は、承認済みの学習項目を適用した結果であり、AIの改善ではない。
// 入力は、DBが返す文脈（保留でない口コミ・active の学習項目・確定した店舗情報）だけ。

export const ANALYZER_VERSION = 'stub-rules-0.1';
export const GENERATOR_VERSION = 'stub-gen-0.1';

const TOPICS = [
  ['接客', ['接客', 'スタッフ', '店員', '笑顔', '対応', '親切']],
  ['味・品質', ['おいしい', '美味', '味', '香り', 'パスタ', 'コーヒー', 'ケーキ', '料理', 'カット', '仕上がり']],
  ['雰囲気', ['雰囲気', '落ち着', '居心地', 'おしゃれ', '静か', 'ゆっくり']],
  ['価格', ['価格', '値段', '料金', '高い', '安い', 'コスパ']],
  ['待ち時間', ['待ち', '遅', '時間がかか', '提供']],
  ['清潔感', ['清潔', 'きれい', '汚', '掃除']],
];

export function analyzeReview({ body, star }) {
  const topics = TOPICS.filter(([, ws]) => ws.some(w => body.includes(w))).map(([t]) => t);
  const negWords = ['残念', 'がっかり', '遅', '冷め', '悪', '不満', '高い', '汚', '二度と'];
  const posWords = ['おいしい', '美味', '良かった', '素敵', '満足', '親切', '丁寧', 'また来'];
  let score = star - 3 + posWords.filter(w => body.includes(w)).length * 0.5 - negWords.filter(w => body.includes(w)).length * 0.5;
  const sentiment = score >= 1 ? 'positive' : score <= -1 ? 'negative' : 'neutral';
  const summary = `星${star}。${{ positive: '好意的', neutral: '中立', negative: '否定的' }[sentiment]}な口コミ。` + (topics.length ? `言及：${topics.join('・')}。` : '言及された話題は検出されませんでした。') + '（スタブの規則による要約。人が内容を確認すること）';
  return { sentiment, topics, summary, analyzer: ANALYZER_VERSION };
}

const TOPIC_LINE = {
  '接客': 'スタッフへの温かいお言葉、何よりの励みになります。',
  '味・品質': 'お料理や仕上がりを気に入っていただけて、嬉しく思います。',
  '雰囲気': '店内でゆっくりお過ごしいただけたとのこと、ありがたく存じます。',
  '価格': 'お値段についてのお声も、今後の参考にさせていただきます。',
  '待ち時間': 'お待たせしてしまった点は、真摯に受け止めております。',
  '清潔感': '清潔感についてのお声を、あらためて大切にいたします。',
};

const splitSentences = (s) => (s.match(/[^。]+。?/g) || []).map(x => x.trim()).filter(Boolean);
export const sentences = splitSentences;

function opening(sentiment, style, tone) {
  const warm = tone === 'friendly' || style === 'warm';
  if (sentiment === 'negative') return 'このたびは、ご来店いただきながら、ご不快な思いをおかけしてしまい、申し訳ございません。';
  if (sentiment === 'neutral') return warm ? 'ご来店ありがとうございました。率直なご感想をお寄せいただき、感謝しています。' : 'ご来店いただき、誠にありがとうございました。貴重なご意見をお寄せいただき、感謝申し上げます。';
  return warm ? 'ご来店ありがとうございます。そう言っていただけて、スタッフみんなで喜んでいます。' : 'ご来店いただき、誠にありがとうございます。温かいお言葉を頂戴し、スタッフ一同、大変嬉しく存じます。';
}
function middle(sentiment) {
  if (sentiment === 'negative') return 'いただいたご指摘は、真摯に受け止め、今後の改善に活かしてまいります。';
  if (sentiment === 'neutral') return 'いただいたご意見は、今後の運営の参考にさせていただきます。';
  return '';
}

// 候補3案を作る。useLearning が真のときだけ、active の学習項目・事例を適用する（適用したものを refs に記録する）
export function generateCandidates(ctx, { useLearning, attempt = 0 }) {
  const { analysis, profile, facts } = ctx;
  const sentiment = analysis?.sentiment || 'neutral';
  const topics = analysis?.topics || [];
  const tone = profile?.tone || 'polite';
  const refs = { learning_items: [], cases: [], facts: [], profile: !!profile };
  const items = useLearning ? (ctx.learning_items || []) : [];
  const cases = useLearning ? (ctx.cases || []) : [];
  const closingDefault = profile?.signoff || 'またのご来店を心よりお待ちしております。';
  const ngWords = profile?.ng_words || [];

  const build = (style) => {
    let parts = [opening(sentiment, style, tone)];
    const rot = topics.slice(attempt % Math.max(topics.length, 1)).concat(topics.slice(0, attempt % Math.max(topics.length, 1)));
    const nLines = style === 'concise' ? 1 : 2;
    for (const t of rot.slice(0, nLines)) parts.push(TOPIC_LINE[t]);
    const mid = middle(sentiment); if (mid && style !== 'concise') parts.push(mid);
    if (style === 'standard' && sentiment === 'positive') parts.push('これからも、ご期待に沿えるよう、スタッフ一同、努めてまいります。');
    let sents = parts.flatMap(splitSentences);
    const used = [];
    // 学習項目の適用（activeのみ）
    for (const it of items) {
      if (it.kind === 'avoid_phrase') {
        const before = sents.length;
        sents = sents.filter(s => !s.includes(it.content) && !it.content.includes(s));
        if (sents.length !== before) used.push(it.id);
      }
    }
    let closing = closingDefault;
    for (const c of cases) { // 事例：タグが重なる事例の結びを使う
      if (c.tags?.some(t => topics.includes(t)) || !c.tags?.length) { closing = c.closing; used.push({ case: c.id }); break; }
    }
    for (const it of items) {
      if (it.kind === 'use_phrase' && !sents.some(s => s.includes(it.content)) && style !== 'concise') { sents.push(it.content.endsWith('。') ? it.content : it.content + '。'); used.push(it.id); }
    }
    sents.push(closing);
    sents = sents.filter(s => !ngWords.some(w => s.includes(w)));   // 店舗の禁止語を含む文は、出力しない
    return { body: sents.join(''), used };
  };

  const styles = ['standard', 'concise', 'warm'];
  const candidates = styles.map(style => { const r = build(style); return { style, body: r.body, used: r.used }; });
  if (useLearning) {
    for (const c of candidates) for (const u of c.used) {
      if (typeof u === 'string' && !refs.learning_items.includes(u)) refs.learning_items.push(u);
      else if (u && u.case && !refs.cases.includes(u.case)) refs.cases.push(u.case);
    }
  }
  return { candidates: candidates.map(({ style, body }) => ({ style, body })), refs, generator: GENERATOR_VERSION };
}

// 差分（文単位）：修正前の文のうち、修正後に無いもの＝削除、修正後の文のうち、修正前に無いもの＝追加
export function diffSentences(baseText, finalText) {
  const a = splitSentences(baseText), b = splitSentences(finalText);
  const removed = a.filter(s => !b.includes(s) && s.length >= 4);
  const added = b.filter(s => !a.includes(s) && s.length >= 4);
  return { removed, added };
}

// DBの _m1_diff_ratio と同じ：共通の前後を除いた変更の割合（概算）
export function diffRatio(a, b) {
  const A = [...a], B = [...b]; const m = Math.max(A.length, B.length); if (!m) return 0;
  let p = 0, s = 0; while (p < A.length && p < B.length && A[p] === B[p]) p++;
  while (s < A.length - p && s < B.length - p && A[A.length - 1 - s] === B[B.length - 1 - s]) s++;
  return Math.round((Math.max(A.length - p - s, B.length - p - s) / m) * 1000) / 1000;
}
