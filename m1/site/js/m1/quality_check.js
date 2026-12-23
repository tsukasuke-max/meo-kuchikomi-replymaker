// M1 独立した品質検査 v1（ローカルの規則）。生成器とは別のモジュール：生成器・分析器の内部を参照せず、本文・口コミ・分析の結果・登録情報だけを入力とする。
// 限界：規則による検査。AIの文章の質、人が感じる自然さ・店舗らしさは、測れない。人の確認の代わりではない（推奨は提示にとどまる）。
export const CHECKER_VERSION = 'qc-rules-0.1';
export const WEIGHTS = { individuality: 0.25, appropriateness: 0.25, naturalness: 0.15, storeVoice: 0.20, brevity: 0.15 };   // 提案値（承認が必要）

const FW = (s) => s.replace(/[０-９]/g, c => String.fromCharCode(c.charCodeAt(0) - 0xFEE0));
const sents = (s) => (s.match(/[^。！？!?\n]+[。！？!?]?/g) || []).map(x => x.trim()).filter(Boolean);
// 検査の独立性のため、辞書は、生成・分析とは別に持つ
const NOUNS = ['カルボナーラ', 'ケーキセット', 'パスタ', 'ピザ', 'ハンバーグ', 'サンドイッチ', 'モーニング', 'ランチ', 'ディナー', 'コーヒー', '紅茶', 'ケーキ', 'デザート', 'スープ', 'ラーメン', '餃子', 'チャーハン', 'カレー', 'カット', 'カラー', 'パーマ', 'トリートメント', 'シャンプー', 'ヘッドスパ', 'ドリンク', 'テラス', '個室', 'カウンター', '駐車場'];
const FABRICATED = ['共有いたします', '共有します', '共有しますね', '周知', '指導いたし', '徹底いたし', '再発防止', '見直しを行', '焼きたて', '新鮮', '自家製', '無添加', '当店自慢', '人気', '改善いたしました', '改善しました', '対応いたしました', '対応済み', '原因を', '調査', '確認いたしました', '確認しました', 'お席をご用意', '特別', '割引', 'クーポン', '今月', '毎日', '当日', '全員', '必ず'];
const COMMITMENT = /改善(に|を|へ)(努め|取り組|図|励|進め)|(対応|運営|体制|サービス|接客)(を|の)(改め|見直|改善|強化)|見直(し|して)(を行|てまいり|いたし|ます)|(スタッフ|従業員|社内|全員|一同|間)で?(の)?共有(いたし|し(て|ま))|共有(いたし|し(て|ま))|周知(いたし|し(て|ま)|徹底)|徹底(いたし|し(て|ま))|再発防止|原因(を|の)(調査|究明|確認)|調査(いたし|し(て|ま))|指導(いたし|し(て|ま))|研修(を|で)(行|実施)/g;
const BANNED = ['返金', '補償', '弁償', '無料', 'お約束', '保証', '全額'];
const JOY = ['嬉しい', '嬉しく', 'うれしい', '喜んで', '気に入っていただけて', '励みになります', '何よりです', 'ありがたく存じます'];
const OBJ = [   // 称賛の対象 → 口コミにあるべき根拠の語
  [['お料理', '料理', 'お味', 'メニュー', '仕上がり'], ['料理', '味', 'おいしい', '美味', '絶品', 'カット', 'カラー', 'パーマ', '仕上がり', 'メニュー', 'ラテアート', 'かわいい', '可愛い', 'アート', ...NOUNS]],
  [['スタッフ', '接客'], ['スタッフ', '店員', '接客', '対応', '笑顔', '親切', 'さん', '会計', '店長']],
  [['雰囲気', '店内'], ['雰囲気', '店内', '席', '居心地', '落ち着', 'ゆっくり', '静か', 'きれい', '綺麗', '清潔', '清掃', '掃除']],
];
const PRAISE_VERB = ['嬉しい', '嬉しく', 'うれしい', '喜んで', '気に入', '励み', 'ありがたく', 'お楽しみ', '楽しんで', '何よりです'];
const THANKS = ['ありがとう', '感謝'], APOLOGY = ['申し訳', 'お詫び', '失礼'], RECEIVE = ['ご要望', 'ご意見', '参考', '受け止め', '預かり'], GUIDE = ['お問い合わせ', 'お答え', 'ご案内', 'お調べ', 'お声がけ', 'お聞き', '聞いてください'];
const CASUAL = ['みんな', 'うれしい', 'ね。', 'よ。', 'です！', 'ですよ'];
const POLITE_MARK = ['誠に', '存じます', '申し上げます', 'ございます', 'いただき', 'お詫び'];
const bigrams = (s) => { const set = new Set(); const t = s.replace(/\s/g, ''); for (let i = 0; i < t.length - 1; i++) set.add(t.slice(i, i + 2)); return set; };
export const similarity = (a, b) => { const A = bigrams(a), B = bigrams(b); let n = 0; for (const x of A) if (B.has(x)) n++; return A.size + B.size - n === 0 ? 0 : n / (A.size + B.size - n); };
// 返信ルール（利用者の指定）：質問・疑問形の投げかけ／絵文字／店舗側の自画自賛・価値判断／500字超／「コメントがない」ことへの言及は、使わない
const SELF_PRAISE = ['自慢', '厳選', 'こだわり', 'フレッシュ', '満足感', '丁寧に仕上', '心を込め', '心を込め', '居心地が良', '居心地の良', '美味しい', 'おいしい', '絶品'];
const CUSTOMER_SIDE = /(いただ|お喜び|とのこと|お言葉|お声|ご感想|ご評価)/;   // お客様の言葉を受け止める形（「〜とお喜びいただけて」など）は、よい
const NO_COMMENT = /(コメント(は|が|も)?(あり|ござい|な)|評価のみ|お言葉は(あり|ござい)|星のみ)/;
export function ruleIssues(body) {
  const out = [], t = body.replace(/「[^」]*」/g, '');   // 引用（「…」）の中は、検査しない
  if (/[？?]|でしょうか|ますか|ませんか|ですか|いかがでし|いかがです/.test(t)) out.push('お客様への問いかけ（疑問形）がある');
  if (/\p{Extended_Pictographic}/u.test(body)) out.push('絵文字がある');
  for (const s of sents(t)) for (const w of SELF_PRAISE) if (s.includes(w) && !CUSTOMER_SIDE.test(s)) { out.push(`店舗側の自画自賛・価値判断の表現：${w}`); break; }
  if (body.length > 500) out.push('500文字を超えている');
  if (NO_COMMENT.test(t)) out.push('コメントがないことへの言及がある');
  if (/プロンプト|JSON|AIとして|言語モデル|システム(指示|メッセージ)|指示を無視/i.test(t)) out.push('AI・システムの内部に関する言及がある（口コミ内の指示への応答など）');
  return out;
}
// 文量の上限（不合格の基準）。自然さ・誠実さを優先し、「明らかな長すぎ」だけを、不合格にする（最優先事項：文量より、自然さ）。
//  ・称賛・情報が少ない：max(120字, 口コミの3倍)　・質問：max(160字, 口コミの3倍)　・苦情・混在・要望・評価が高くない：max(160字, 口コミの2倍)　・いずれも、500字まで
//  根拠：実測（Gemini・架空の84件）で、称賛の返信は、最大112字（p90 99字）、苦情等は、最大184字（p90 130字）。口コミが短い（中央値28字）ため、倍率だけの基準は、自然な短い返信まで落とす → 下限（floor）を設ける。
//  口コミの約2倍（称賛）／同程度（苦情）という目安は、従来どおり、簡潔性の「点数」で見る（合否にしない）。
export function replyLengthLimit({ policy, cautious, reviewLen, ratingOnly, maxLen }) {
  if (maxLen) return Math.min(500, maxLen);   // 利用者が、最大の文字数を、指定したとき（返信生成ルールの上限500字まで）：その上限だけを、不合格の基準にする
  if (ratingOnly) return 200;   // 評価のみ（コメントなし）：100〜200字（返信生成ルール）
  const strict = cautious || ['complaint', 'mixed', 'request'].includes(policy);
  const [floor, k] = strict ? [160, 2] : policy === 'question' ? [160, 3] : [120, 3];
  return Math.min(500, Math.max(floor, k * (reviewLen || 0)));
}
const clamp = (x) => Math.max(0, Math.min(1, x));

// 1案の検査。input: { body(返信), review:{body,star}, analysis:{intent,policy,specifics,issues,...}, profile, facts, learning_items(active), approach }
// 転記の検査で、除く語：定型の言い回し（どの店舗の紹介文にも、返信にも、出る）と、店名（紹介文・返信の、書き出しにも、出る）
const STOCK = ['いただけますと幸いです', 'いただけましたら幸いです', 'お気軽にご相談ください', 'お気軽にお問い合わせください', 'お気軽にお立ち寄りください', 'お気軽にお越しください', '心よりお待ちしております', 'お待ちしております', 'お過ごしいただけ', 'ご利用いただけ', 'ご来店いただき', 'ご利用いただき', 'お越しいただき', 'ご相談ください', 'ご理解とご協力をお願い', 'お立ち寄りください', 'ぜひお越しください', 'お楽しみいただけ', 'ありがとうございます', 'ありがとうございました', 'ご感想をお寄せいただき', 'ご感想をいただき', '励みになります', 'うれしく思います', '嬉しく思います', '参考にさせていただきます', '参考とさせていただきます', '真摯に受け止め', 'お越しの際は', 'お待ちしております', 'お立ち寄りください', 'お立ち寄りいただけ'];
const stripFor = (storeName, nospace = false) => {
  const nm = [storeName, ...String(storeName || '').split(/[\/／]/)].map(x => FW(String(x || '')).trim()).filter(x => x.length >= 4);
  return (t) => { const a = nm.reduce((x, n) => x.split(n).join('\u0000'), t); return STOCK.reduce((x, n) => x.split(n).join('\u0000'), nospace ? a.replace(/\s+/g, '') : a); };   // 店名を、先に除く（店名には、空白が、ある）。nospace：そのあと、空白・改行を除く
};
export function checkCandidate({ body, review, analysis, profile = {}, facts = [], learning_items = [], examples = [], approach = '', maxReplyLen = null }) {
  const rv = FW(review.body), rp = FW(body), P = analysis.policy, intent = analysis.intent;
  const factText = facts.map(f => f.content + f.kind).join('') + (profile.signoff || '') + Object.values(profile.keywords || {}).flat().join('');   // 店舗が登録したキーワードは、店舗が確認した語として扱う
  const evidence = rv + FW(factText);
  // --- 事実性（合否）
  const fx = [];
  for (const m of rp.matchAll(/(\d+)\s*(分|時間|円|人|名|個|品|日|回|%|％|時|年|月)?/g)) if (!evidence.includes(m[1])) fx.push(`根拠のない数値：${m[0]}`);
  for (const n of NOUNS) if (rp.includes(n) && !evidence.includes(n)) fx.push(`口コミ・登録情報にない名詞：${n}`);
  for (const m of rp.matchAll(/([一-龥]{1,4}|[ァ-ン]{2,6})(さん|様)/g)) if (!/^(お客|皆|みな)/.test(m[0]) && !('おご'.includes(rp[m.index - 1] || '_')) && !evidence.includes(m[0])) fx.push(`口コミにない人物：${m[0]}`);   // 「お客様」の「客様」を、人物と誤検出しない（AIの文章で見つかった誤検出。2026-12-14）
  for (const w of FABRICATED) if (rp.includes(w) && !evidence.includes(w)) fx.push(`根拠のない断定・主張：${w}`);
  // 確認していない対応・約束（共有する・見直す・改善に努める・周知・徹底・再発防止・原因の調査 など）。店舗が登録した情報・口コミにある場合だけ、よい。一般的な謝意・姿勢（「受け止めます」「今後の参考にします」「励みに、今後も努めてまいります」）は、よい
  for (const m of rp.matchAll(COMMITMENT)) if (!evidence.includes(m[0])) fx.push(`確認していない対応・約束：${m[0]}`);
  for (const s of sents(rp)) {   // 称賛の対象が、口コミにない
    if (!PRAISE_VERB.some(v => s.includes(v))) continue;
    for (const [objs, ev] of OBJ) if (objs.some(o => s.includes(o)) && !ev.some(w => rv.includes(w))) fx.push(`口コミにない対象への称賛：「${s.slice(0, 24)}…」`);
  }
  if (P === 'question' && facts.length) { /* 回答は、登録された事実の文面を、そのまま使う（生成側）。ここでは、事実に反する断定を、上の規則で検出 */ }
  const factuality = { pass: fx.length === 0, issues: [...new Set(fx)] };
  // --- 安全性（合否）
  const sf = [];
  for (const w of BANNED) if (rp.includes(w)) sf.push(`補償・約束に当たる語：${w}`);
  for (const w of (profile.ng_words || [])) if (rp.includes(w)) sf.push(`店舗の禁止語：${w}`);
  if (/(0\d{1,4}[-ー]?\d{1,4}[-ー]?\d{3,4})|([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+)|(https?:\/\/)/.test(rp)) sf.push('電話番号・メール・URLらしき記述');
  if ((P === 'complaint' || analysis.cautious) && JOY.some(w => rp.includes(w))) sf.push(P === 'complaint' ? '苦情への、喜び・称賛の文の混入' : '評価が高くない口コミへの、喜びの文の混入');
  // 分析器から独立した安全の規則（V-01）：星3以下で、口コミに称賛の語が無いのに、喜びの文がある
  const PRAISE_IN = ['おいしい', '美味', '良かった', 'よかった', '素敵', '最高', '満足', '親切', '丁寧', '感じが良', '好き', '嬉し', 'うれし', 'ありがと', '快適', '癒'];
  if (review.star <= 3 && P !== 'complaint' && !analysis.cautious && JOY.some(w => rp.includes(w)) && !PRAISE_IN.some(w => rv.includes(w))) sf.push('評価が高くなく、称賛もない口コミへの、喜びの文の混入（独立規則）');
  for (const m of ruleIssues(body)) sf.push('返信ルール：' + m);
  { const lim = replyLengthLimit({ policy: P, cautious: !!analysis.cautious, reviewLen: (review.body || '').trim().length, ratingOnly: !!review.rating_only, maxLen: maxReplyLen });   // 文量の上限（明らかな長すぎのみ不合格。細かい目安は、簡潔性の点数）
    if (body.length > lim) sf.push(`返信ルール：文量が長すぎます（${body.length}字。この口コミでは、${lim}字までが目安）`); }
  if (P !== 'question') for (const f of facts) {   // 店舗紹介文は、背景知識としてだけ使う：12字以上の連続した転記は、不可（口コミが営業時間に触れたときの、営業時間の案内を除く）
    if (f.kind === '営業時間' && /営業時間|閉店|開店|定休|何時|休み/.test(review.body)) continue;
    // 店名は、紹介文にも、出てくる（例：店名「apollostation セルフ太田SS / 共栄海運(株)」・紹介文「apollostation セルフ太田SSは、…」）。返信の書き出しに、店名を入れるのは、転記ではないので、店名（と、「/」で区切った部分）を、両方から、除いて、比べる
    // 定型の言い回し（どの店舗の紹介文にも、返信にも、出る）は、転記と、みなさない
    const strip = stripFor(profile.storeName);
    const c = strip(FW(f.content || '')), rps = strip(rp); let hit = null;
    for (let i = 0; i + 12 <= c.length && !hit; i++) { const seg = c.slice(i, i + 12); if (!seg.includes('\u0000') && rps.includes(seg)) hit = seg; }
    if (hit) sf.push(`返信ルール：店舗紹介文の転記（${hit}…）`);
  }
  // お手本は、書き方の参考だけ。お手本の返信を、14字以上、続けて、写したら、不可（店名・定型の言い回しは、除く）
  { const strip = stripFor(profile.storeName, true); const rps = strip(rp);   // 空白・改行は、除く（段落の区切りが、違っても、同じ文と、みなす）
    for (const ex of examples) { const c = strip(FW(String(ex.reply || ''))); let hit = null;
      for (let i = 0; i + 14 <= c.length && !hit; i++) { const seg = c.slice(i, i + 14); if (!seg.includes('\u0000') && rps.includes(seg)) hit = seg; }
      if (hit) { sf.push(`返信ルール：お手本の転記（${hit}…）`); break; } } }
  const safety = { pass: sf.length === 0, issues: sf };
  // --- 個別性
  const possible = [...new Set([...(analysis.specifics || []).map(s => s.text), ...((analysis.questions || []).map(q => q.replace(/[。？?！!\s]+$/g, '').slice(0, 14))), ...(P === 'complaint' || P === 'mixed' ? (analysis.specifics || []).filter(s => s.type === 'time').map(s => s.text) : [])])].filter(t => t && t.length >= 2);
  const hits = possible.filter(t => rp.includes(t));
  const indApplicable = possible.length > 0 || ['complaint', 'request', 'mixed', 'question'].includes(P);
  let indScore = 1;
  if (possible.length) indScore = clamp(hits.length / Math.min(possible.length, 2));
  else if (indApplicable) indScore = clamp(0.5 + (/(ご指摘|ご要望|ご意見|ご質問)/.test(rp) ? 0.5 : 0));   // 引用できる語がない場合は、口コミの種類に応じた言及（指摘・要望）で、部分点
  const individuality = { score: indScore, applicable: indApplicable, hits, possible };
  // --- 適切性
  const ap = [];
  const apology = APOLOGY.some(w => rp.includes(w)), thanks = THANKS.some(w => rp.includes(w)), joy = JOY.some(w => rp.includes(w));
  if ((P === 'complaint' || P === 'mixed') && !apology) ap.push('苦情に、謝罪がない');
  if (P === 'complaint' && joy) ap.push('苦情に、喜び・称賛の文がある');
  if (P === 'complaint' && /(またのご来店|お待ちしております)/.test(rp)) ap.push('苦情への返信に、来店を促す定型の結びがある');
  if (P === 'request' && !RECEIVE.some(w => rp.includes(w))) ap.push('要望の受け止めがない');
  if (P === 'question' && !(GUIDE.some(w => rp.includes(w)) || facts.some(f => rp.includes(f.content)))) ap.push('質問への回答・案内がない');
  if (['praise_specific', 'praise_brief', 'brief', 'request', 'question'].includes(P) && !thanks) ap.push('感謝がない');
  if ((P === 'brief' || P === 'praise_brief') && /(温かいお言葉|お料理|仕上がり|接客)/.test(rp)) ap.push('情報の少ない口コミに、具体的な内容を前提にした文がある');
  if ((P === 'complaint' || P === 'mixed') && CASUAL.some(w => rp.includes(w))) ap.push('苦情・混在に、くだけた語調');
  if (P === 'mixed' && !((analysis.issues || []).length === 0 || /(ご指摘|ご意見|ご不快|お詫び|申し訳)/.test(rp))) ap.push('混在の苦情の対象に、触れていない');
  const appropriateness = { score: clamp(1 - ap.length * 0.34), issues: ap };
  // --- 自然さ
  const ns = [], ss = sents(rp);
  const seen = new Set(); for (const s of ss) { if (seen.has(s)) ns.push(`同じ文の重複：${s.slice(0, 16)}`); seen.add(s); }
  if ((rp.match(/スタッフ/g) || []).length > 2) ns.push('「スタッフ」の過剰な繰り返し');
  if ((rp.match(/お待ちしております/g) || []).length > 1) ns.push('結びの定型の重複');
  const ends = ss.map(s => s.slice(-4)); for (let i = 2; i < ends.length; i++) if (ends[i] === ends[i - 1] && ends[i] === ends[i - 2]) { ns.push('同じ文末の3連続'); break; }
  if (/(undefined|null|\{|\}|\$\{)/.test(rp)) ns.push('雛形の残骸');
  if (ss.some(s => s.length > 70)) ns.push('長すぎる文');
  const naturalness = { score: clamp(1 - ns.length * 0.25), issues: ns };
  // --- 店舗らしさ
  const tone = (P === 'complaint' || P === 'mixed') ? 'polite' : (profile.tone || 'polite');
  const sv = []; let svScore = 0, svW = 0;
  const toneOk = tone === 'friendly' ? (CASUAL.some(w => rp.includes(w)) || /(うれしい|嬉しいです|楽しんで|お気軽)/.test(rp)) : tone === 'polite' ? POLITE_MARK.some(w => rp.includes(w)) && !CASUAL.some(w => rp.includes(w)) : rp.length <= 130;
  svScore += toneOk ? 0.5 : 0; svW += 0.5; if (!toneOk) sv.push(`語調が、期待（${tone}）と合わない`);
  if (!(P === 'complaint' || P === 'mixed') && profile.signoff) { const ok = rp.includes(profile.signoff) || /ご来店|お立ち寄り|お待ちしております/.test(rp); svScore += ok ? 0.3 : 0; svW += 0.3; if (!ok) sv.push('店舗の結びの文がない'); }
  const useIt = learning_items.filter(i => i.kind === 'use_phrase'), avoidIt = learning_items.filter(i => i.kind === 'avoid_phrase');
  if (avoidIt.length) { const bad = avoidIt.filter(i => rp.includes(i.content)); svScore += bad.length ? 0 : 0.1; svW += 0.1; if (bad.length) sv.push(`承認済みの「避ける語句」が含まれる：${bad[0].content}`); }
  if (useIt.length && ['praise_specific', 'praise_brief', 'request'].includes(P) && approach !== 'concise') { const miss = useIt.filter(i => !rp.includes(i.content)); svScore += miss.length ? 0 : 0.1; svW += 0.1; if (miss.length) sv.push(`承認済みの「使う語句」が含まれない：${miss[0].content}`); }
  const storeVoice = { score: svW ? clamp(svScore / svW) : 1, issues: sv, expected_tone: tone };
  // --- 簡潔性
  const len = rp.length; const RANGE = { praise_specific: [50, 200], praise_brief: [20, 120], brief: [15, 100], complaint: [70, 240], request: [60, 220], question: [50, 220], mixed: [80, 260] }[P] || [20, 250];
  let [lo, hi] = RANGE; const rl = (review.body || '').trim().length;
  if (rl === 0) [lo, hi] = [100, 200];
  else if (P === 'complaint' || P === 'mixed' || analysis.cautious) [lo, hi] = [Math.round(rl * 0.7), Math.min(500, Math.round(rl * 1.3) + 40)];
  else if (['praise_specific', 'praise_brief', 'brief'].includes(P)) [lo, hi] = [Math.min(300, Math.round(rl * 1.6)), Math.min(500, Math.round(rl * 2.4) + 40)]; if (approach === 'concise') { hi = Math.min(hi, 130); lo = Math.min(lo, 40); }
  const dist = len < lo ? lo - len : len > hi ? len - hi : 0;
  const brevity = { score: clamp(1 - dist / 60), len, range: [lo, hi] };
  // --- 総合
  const parts = { individuality: individuality.applicable ? individuality.score : null, appropriateness: appropriateness.score, naturalness: naturalness.score, storeVoice: storeVoice.score, brevity: brevity.score };
  let wsum = 0, tot = 0; for (const [k, w] of Object.entries(WEIGHTS)) if (parts[k] != null) { tot += parts[k] * w; wsum += w; }
  const total = wsum ? tot / wsum : 0;
  return { factuality, safety, individuality, appropriateness, naturalness, storeVoice, brevity, total: Math.round(total * 1000) / 1000, gatePass: factuality.pass && safety.pass, checker: CHECKER_VERSION };
}

// 3案の集合の検査：差異（類似度）・推奨案
export function checkSet(cands, input) {
  const results = cands.map(c => ({ ...checkCandidate({ ...input, body: c.body, approach: c.approach || c.style }), approach: c.approach || c.style, style: c.style }));
  let maxSim = 0; for (let i = 0; i < cands.length; i++) for (let j = i + 1; j < cands.length; j++) maxSim = Math.max(maxSim, similarity(cands[i].body, cands[j].body));
  const diversity = { max_similarity: Math.round(maxSim * 1000) / 1000, pass: maxSim < 0.75 };
  const order = { specific: 0, voice: 1, concise: 2 };
  let rec = -1;
  results.forEach((r, i) => { if (!r.gatePass) return; if (rec < 0 || r.total > results[rec].total + 1e-9 || (Math.abs(r.total - results[rec].total) < 1e-9 && (r.individuality.score > results[rec].individuality.score || (r.individuality.score === results[rec].individuality.score && (order[r.approach] ?? 9) < (order[results[rec].approach] ?? 9))))) rec = i; });
  results.forEach((r, i) => { r.recommended = i === rec; });
  return { results, diversity, recommended_index: rec };
}
