// M1 口コミ理解 v2（ローカルの規則。外部AIではない）。意図・具体的な言及・質問・要望・指摘・返信方針を、口コミの本文から抽出する。
// 重要：ここで抽出するのは、返信の材料と方針だけ。重大案件・事実確認の判定は、DBが、保管庫の本文から独立に行う（ここでは、行わない）。
export const ANALYZER_VERSION = 'stub-rules-0.2';

const FW = (s) => s.replace(/[０-９]/g, c => String.fromCharCode(c.charCodeAt(0) - 0xFEE0));
export const splitSentences = (s) => (s.match(/[^。！？!?\n]+[。！？!?]?/g) || []).map(x => x.trim()).filter(Boolean);

// 具体的な言及の辞書（料理・施術・サービス・場所）。辞書にない語は、抽出できない（限界）
const FOOD = ['カルボナーラ', 'ケーキセット', 'パスタ', 'ピザ', 'ハンバーグ', 'サンドイッチ', 'モーニング', 'ランチ', 'ディナー', 'コーヒー', '紅茶', 'ケーキ', 'デザート', 'スープ', 'ラーメン', '餃子', 'チャーハン', 'カレー', 'カット', 'カラー', 'パーマ', 'トリートメント', 'シャンプー', 'ヘッドスパ', '仕上がり', 'ドリンク', 'パン'];
const PLACE = ['店内', '席', '座席', '駐車場', 'トイレ', '入口', 'テラス', '個室', 'カウンター'];
const STAFF = ['スタッフ', '店員', '店長', 'オーナー', '接客', 'レジ', '会計', '受付', 'お会計'];
const PRAISE = ['おいしい', '美味', '絶品', '素敵', '満足', '親切', '丁寧', '良かった', '最高', 'ありがとう', 'また来', '楽しめ', '感動', '居心地', 'よかった', '素晴らしい', '気持ちよ'];
const COMPLAINT = ['残念', 'がっかり', '待たされ', '遅', '雑', '悪', '冷め', '不満', '気になり', '汚', 'うるさ', '反応がな', '二度と', '最悪', '不快', '失礼', '高すぎ', 'ひどい', 'まずい', '無視'];
const REQUEST = ['してほしい', 'してください', 'ほしいです', '欲しい', '改善', 'もう少し', 'お願い', 'あると嬉しい', 'だと助かり', 'してもらえ'];
const ISSUES = [
  ['wait', ['待たされ', '待ち時間', '時間がかか', '遅', '待ち', '待っ']],
  ['service', ['対応', '接客', '態度', '雑', '無視', '反応がな', '会計']],
  ['food', ['冷め', 'まずい', '味が', '量が']],
  ['price', ['高い', '高すぎ', '値段', '料金', '価格']],
  ['space', ['狭', '席', '間隔', 'うるさ', '騒']],
  ['clean', ['汚', '不衛生', '清潔']],
];
const TOPIC_DEFS = [['接客', ['接客', 'スタッフ', '店員', '笑顔', '対応', '親切', '会計']], ['味・品質', ['おいしい', '美味', '味', '香り', '料理', 'カット', '仕上がり', ...FOOD]], ['雰囲気', ['雰囲気', '落ち着', '居心地', 'おしゃれ', '静か', 'ゆっくり', '席', '店内']], ['価格', ['価格', '値段', '料金', '高い', '安い', 'コスパ']], ['待ち時間', ['待ち', '遅', '待たされ', '時間がかか', '待っ']], ['清潔感', ['清潔', 'きれい', '汚', '掃除']]];

export function analyzeReviewV2({ body, star }) {
  const text = FW(body);
  const sents = splitSentences(text);
  const has = (list, s = text) => list.filter(w => s.includes(w));
  // 具体的な言及
  const foods = [...new Set(has(FOOD))];
  const foodsTop = foods.filter(f => !foods.some(g => g !== f && g.includes(f)));   // 「ケーキセット」があれば「ケーキ」は出さない
  const persons = [...new Set([...text.matchAll(/([一-龥]{1,4}|[ァ-ン]{2,6})(さん|様)/g)].map(m => m[0]).filter(x => !/^(お客|皆|みな|スタッフ|店員|女性|男性)/.test(x) && x.length >= 3))];
  const times = [...new Set([...text.matchAll(/(\d+)\s*(分|時間|円|人|名|個|品|日|回)/g)].map(m => m[0].replace(/\s/g, '')))];
  const staffMention = has(STAFF);
  const places = [...new Set(has(PLACE))];
  const specifics = [
    ...foodsTop.map(t => ({ type: 'food', text: t })), ...persons.map(t => ({ type: 'person', text: t })), ...times.map(t => ({ type: 'time', text: t })),
    ...places.map(t => ({ type: 'place', text: t })), ...(staffMention.length ? [{ type: 'staff', text: staffMention[0] }] : []),
  ];
  // 質問・要望・指摘
  const questions = sents.filter(s => /[?？]/.test(s) || /(ですか|ますか|でしょうか|ありますか|できますか|入れますか|いますか)[。？?]?$/.test(s));
  const praiseWords = has(PRAISE), complaintWords = has(COMPLAINT), requestWords = has(REQUEST);
  const requests = sents.filter(s => REQUEST.some(w => s.includes(w)) && !questions.includes(s));
  const complaintSents = sents.filter(s => COMPLAINT.some(w => s.includes(w)));
  const issues = ISSUES.filter(([, ws]) => ws.some(w => (complaintSents.join('') + requests.join('')).includes(w))).map(([k]) => k);
  const hasQ = questions.length > 0, hasR = requests.length > 0, hasC = complaintWords.length > 0 || (star <= 2 && !praiseWords.length), hasP = praiseWords.length > 0 || (star >= 4 && !hasC);
  const topics = TOPIC_DEFS.filter(([, ws]) => ws.some(w => text.includes(w))).map(([t]) => t);
  // 情報不足：短く、具体的な言及も、話題も、質問・要望もない
  const insufficient = !hasQ && !hasR && specifics.length === 0 && topics.length === 0 && text.replace(/\s/g, '').length < 25 && !complaintWords.length && star > 2;   // 星1〜2の短い口コミは、情報不足にしない（苦情として扱う：喜びの返信を防ぐ安全策）
  let intent;
  if (insufficient) intent = 'insufficient';
  else if (hasC && hasP && (praiseWords.length > 0)) intent = 'mixed';
  else if (hasC) intent = 'complaint';
  else if (hasQ) intent = 'question';
  else if (hasR) intent = 'request';
  else if (hasP) intent = 'praise';
  else intent = star >= 4 ? 'praise' : star <= 2 ? 'complaint' : 'insufficient';
  const sentiment = intent === 'praise' ? 'positive' : intent === 'complaint' ? 'negative' : intent === 'insufficient' ? (star >= 4 ? 'positive' : star <= 2 ? 'negative' : 'neutral') : star >= 4 ? 'positive' : 'neutral';
  const policy = { praise: specifics.length || topics.length ? 'praise_specific' : 'praise_brief', insufficient: 'brief', complaint: 'complaint', request: 'request', question: 'question', mixed: 'mixed' }[intent];
  const INTENT_JA = { praise: '称賛', complaint: '苦情', request: '要望・改善', question: '質問', mixed: '称賛と苦情の混在', insufficient: '情報不足' };
  const summary = `星${star}。意図：${INTENT_JA[intent]}。` + (specifics.length ? `具体的な言及：${specifics.map(s => s.text).join('・')}。` : '具体的な言及は、検出されませんでした。') + (questions.length ? `質問：${questions.length}件。` : '') + (requests.length ? `要望：${requests.length}件。` : '') + (issues.length ? `指摘の種類：${issues.join('・')}。` : '') + '（スタブの規則による要約。人が内容を確認すること）';
  const cautious = intent === 'insufficient' && star <= 3;   // 最終の意図で判定（V-01：フォールバックで情報不足になった星3も対象）
  //   // 情報が少なく、評価が高くない口コミ：喜び・称賛の文を使わない（語彙にない苦情の見逃しへの安全策）
  return { sentiment, intent, topics, specifics, questions, requests, issues, complaint_sentences: complaintSents, insufficient, cautious, policy, summary, analyzer: ANALYZER_VERSION };
}
