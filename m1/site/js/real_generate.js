// 返信の生成（本物）：M1の返信生成（口コミ分析 → 保留の判定 → 返信方針 → 返信文の生成 → 独立した品質検査）を、ブラウザで、動かす。
//   AIの呼び出しは、サーバーの中継（api/gemini.php）を通す（APIキーは、ブラウザに、出ない。AIへの指示・形・モデルは、サーバー側で、固定）。
//   M1のモジュールは、js/m1/ に、そのまま、コピーしたもの（scripts/build_site.mjs で、生成。サーバー（Xserver）が、.mjs を、500にするため、拡張子は .js）。
//   守ること：重大案件・事実確認の語（DBの規則と同じ）を含む口コミは、AIを呼ばず、保留（返信案を作らない）。AIが重大・事実確認と判断したときも、保留。品質検査に通らないときは、1回、作り直し、それでも通らなければ、人の対応。
import { analyzeReviewV2 } from './m1/analysis_v2.js?v=51db8447cf';
import { createGeminiClient } from './m1/ai/gemini_client.js?v=51db8447cf';
import { createGeminiProvider } from './m1/ai/providers.js?v=51db8447cf';
import { runReplyPipeline } from './m1/ai/pipeline.js?v=51db8447cf';
import { createUsageRecorder } from './m1/ai/usage.js?v=51db8447cf';
import { SEVERE_RULES } from './m1/rules_data.js?v=51db8447cf';
import { MODELS, SYSTEM_TEXTS } from './m1/models.js?v=51db8447cf';

const API = 'api/gemini.php';
const taskOf = (system) => Object.keys(SYSTEM_TEXTS).find(t => SYSTEM_TEXTS[t] === system) || null;
// Geminiへの要求を、中継の形（task＋input）に、置き換える。指示・形・モデルは、ここでは、送らない
let CURRENT_STORE = null;   // いま、返信をつくっている店舗（操作ログ用。店舗の識別子と店名だけ）
async function proxyFetch(_url, init) {
  const b = JSON.parse(init.body); const task = taskOf(b.system_instruction);
  if (!task) throw new Error('未知の処理です');
  return fetch(API, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ task, input: b.input, store: CURRENT_STORE }), signal: init.signal, credentials: 'same-origin' });
}
const mkClient = (task) => createGeminiClient({ apiKey: 'proxy', model: MODELS[task], baseUrl: 'http://proxy.invalid', timeoutMs: 60000, maxRetries: 1, fetchImpl: proxyFetch });
const provider = createGeminiProvider({ clients: { analyze: mkClient('analyze'), plan: mkClient('plan'), generate: mkClient('generate') } });
const recorder = createUsageRecorder({ pricing: { models: {} } });

const TONE = { polite: 'polite', friendly: 'friendly', calm: 'polite', lively: 'friendly' };
const TITLE = { specific: '個別対応型', concise: '簡潔型', voice: '店舗らしさ型' };
// 中継・AIからの、エラーを、画面に出せる文言にする（秘密は、含まれない：中継が、日本語の定型文を、返す）
function apiMessage(err) {
  const m = String(err.message || '');
  const http = (/HTTP (\d{3})/.exec(m) || [])[1];
  const body = m.replace(/^Gemini API エラー（[^）]*）：/, '').slice(0, 160);
  if (/上限|停止中|短時間/.test(m)) return body;
  if (http === '401' || /認証が必要/.test(m)) return 'ログインの有効期限が、切れました。もう一度、ログインしてください';
  if (http === '403') return '許可されていません（' + body + '）';
  if (http === '500' && /設定|_data|secrets/.test(m)) return 'サーバーの設定の問題です（' + body + '）。診断ページ diag.html を、確認してください';
  if (http === '502' || err.kind === 'network') return 'サーバーから、AIへ、つながりませんでした。少し、待って、もう一度、お試しください';
  if (http === '400' || http === '404' || http === '413') return 'リクエストが、受け付けられませんでした（HTTP ' + http + '：' + body + '）';
  return 'AIの処理に失敗しました（' + (http ? 'HTTP ' + http + '：' : '') + (body || err.kind || '不明') + '）。もう一度、お試しください';
}
export class HoldError extends Error { constructor(hold) { super('hold'); this.held = hold; } }
export class UserError extends Error { constructor(m) { super(m); this.userMessage = m; } }

// DBと同じ規則（語句の一致）。AIを呼ぶ前に、保留にする
export function ruleHold(body) {
  const codes = [...new Set(SEVERE_RULES.filter(r => body.includes(r.keyword)).map(r => r.code))];
  if (codes.length) return { kind: 'severe', reason: '重大な内容（健康被害・法的な問題・個人への攻撃など）に当たる語句が、含まれています' };
  return null;
}

const MSG = { timeout: 'AIの応答が、時間内に返りませんでした。もう一度、お試しください', network: 'AIに、接続できませんでした。通信の状態を、確認して、もう一度、お試しください', bad_response: '応答が、正しく読めませんでした（認証の期限切れの可能性があります。ページを、再読み込みしてください）', invalid_output: 'AIの出力が、指定の形式になりませんでした。もう一度、お試しください', config: 'サーバーの設定が、不足しています。管理者に、連絡してください' };

// お手本の選び方：この店舗の、お手本から、今回の口コミに、近いものを、最大3件。
//   近さ＝評価の区分（称賛・ふつう・苦情）が、同じ（＋2）／星が、同じ（＋0.5）／口コミの文字の、重なり（最大＋3）／新しさ（わずか）。AIに渡すのは、星・口コミ・返信だけ（長さを、切る）
const bucket = (r) => (r >= 4 ? 'p' : r === 3 ? 'm' : 'c');
const bigrams = (t) => { const s = String(t || '').replace(/\s+/g, ''); const set = new Set(); for (let i = 0; i < s.length - 1; i++) set.add(s.slice(i, i + 2)); return set; };
const jaccard = (a, b) => { if (!a.size || !b.size) return 0; let n = 0; for (const x of a) if (b.has(x)) n++; return n / (a.size + b.size - n); };
// 参考にするもの＝登録したお手本（examples）＋その店舗の、履歴（history。コピーした返信）。
//   お手本は、人が「見本にする」と選んだものなので、履歴より、優先する（＋1.5）。履歴は、いまの雰囲気と、同じ雰囲気のものを、優先する（＋1）。
//   履歴は、短すぎる返信（20字未満）・お手本と、同じ返信は、使わない。戻り値：{ picked（AIに渡す。星・口コミ・返信だけ）, nEx, nHist }
const tsOf = (x) => Number(x.createdAt) || Date.parse(x.date) || 0;
export function pickReferences({ examples, history, review, rating, mood, max = 3 }) {
  const rv = bigrams(review);
  const ex = (Array.isArray(examples) ? examples : []).filter((e) => e && e.review && e.reply);
  const seen = new Set(ex.map((e) => String(e.reply).trim()));
  const hi = (Array.isArray(history) ? history : []).filter((h) => h && h.review && h.reply && String(h.reply).trim().length >= 20 && !seen.has(String(h.reply).trim()));
  const sc = (e, src) => (bucket(e.rating) === bucket(rating) ? 2 : 0) + (e.rating === rating ? 0.5 : 0) + 3 * jaccard(rv, bigrams(e.review)) + tsOf(e) / 1e15 + (src === 'ex' ? 1.5 : 0) + (src === 'hist' && mood && e.mood === mood ? 1 : 0);
  const top = [...ex.map((e) => ({ e, src: 'ex', sc: sc(e, 'ex') })), ...hi.map((e) => ({ e, src: 'hist', sc: sc(e, 'hist') }))].sort((a, b) => b.sc - a.sc).slice(0, max);
  return { picked: top.map(({ e }) => ({ rating: e.rating, review: String(e.review).slice(0, 400), reply: String(e.reply).slice(0, 700) })), nEx: top.filter((x) => x.src === 'ex').length, nHist: top.filter((x) => x.src === 'hist').length };
}
export function pickExamples(examples, review, rating, max = 3) { return pickReferences({ examples, history: [], review, rating, max }).picked; }

window.generateReplies = async function ({ store, examples, history, review, rating, mood, maxLen, useKw }) {
  const moodId = ['polite', 'friendly', 'calm', 'lively'].includes(mood) ? mood : null;
  const refs = pickReferences({ examples, history, review: String(review || ''), rating, mood: moodId });
  CURRENT_STORE = store && (store.id || store.name) ? { id: String(store.id || ''), name: String(store.name || '') } : null;
  const body = String(review || '').trim();
  const hold = ruleHold(body);
  if (hold) throw new HoldError({ ...hold, by: 'rule' });
  const ctx = {
    review: { star: rating, body },
    store: { name: store.name || '' },
    profile: { tone: TONE[mood] || 'polite', signoff: store.sign || null, ng_words: [] },
    keywords: useKw ? { '地域キーワード': (store.kwArea || []).slice(0, 20), 'MEOキーワード': (store.kwMeo || []).slice(0, 20) } : {},
    facts: store.intro ? [{ id: 'intro', kind: '店舗紹介文', content: String(store.intro).slice(0, 1500) }] : [],
    learning_items: [],
    cases: [],
    mood: moodId,   // 今回選ばれた雰囲気（4つ別々に、AIへ伝える）
    examples: refs.picked,   // お手本・履歴（書き方の参考。事実・約束は、持ち込まない）
    max_reply_len: Math.min(500, Number(maxLen) || 500),   // 返信の最大の文字数（既定・上限とも500）。この長さを超えた案だけを、品質検査で、不合格にする
  };
  ctx.allow_fact_check_reply = true;   // 事実確認が必要とAIが判断したときも、保留にせず、事実に踏み込まない返信案を作る。語句（予約・価格など）だけでは、判断しない（口コミに、普通に出てくる語のため）
  const rulesAnalysis = analyzeReviewV2({ body, star: rating });
  const r = await runReplyPipeline({ provider, ctx, recorder, rulesAnalysis });
  if (r.status === 'held') throw new HoldError({ kind: r.hold.reason_code.includes('severe') ? 'severe' : 'fact', reason: (r.hold.reasons || []).join('、') || 'AIが、重大・事実確認が必要な内容と判断しました', by: 'ai' });
  if (r.status === 'ai_error' && /HTTP 401|認証が必要/.test(String(r.error.message || ''))) { try { window.dispatchEvent(new window.CustomEvent('m1-auth-lost')); } catch (e) { /* ignore */ } }
  if (r.status === 'ai_error') { const e = new UserError(MSG[r.error.kind] || (apiMessage(r.error))); e.detail = r.error; throw e; }
  if (r.status === 'needs_human') throw new UserError('AIが作った返信案が、品質検査に通りませんでした。もう一度、お試しください（通らないときは、返信を、直接、書いてください）');
  const factCheck = r.fact_check ? { reasons: r.fact_check.reasons || [] } : null;
  const order = r.candidates.map((c, i) => ({ c, i })).sort((a, b) => (b.c.gatePass - a.c.gatePass) || (a.i - b.i));
  const out = order.map(({ c, i }, k) => ({
    tag: 'ABC'[k], title: TITLE[c.style] || c.style, text: c.body,
    recommended: r.check.recommended_index === i,
    warn: c.gatePass ? '' : '品質検査で、注意が必要です：' + [...c.check.factuality.issues, ...c.check.safety.issues].slice(0, 2).join('／'),
  }));
  out.factCheck = factCheck; out.refs = { examples: refs.nEx, history: refs.nHist };   // 画面に、「参考にしたもの」を、出す
  return out;
};
window.M1_REAL_GENERATE = true;
