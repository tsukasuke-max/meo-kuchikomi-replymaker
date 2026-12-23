// AIプロバイダー（共通インターフェース）。アプリ本体は、ここだけを通して、AIを使う。将来、Claudeなどに切り替えるときは、同じインターフェースの実装を、足す。
//   analyzeReview(ctx)   → { value: 分析, meta }      ① 口コミ分析
//   planReply(ctx, a)    → { value: 方針, meta }      ② 返信方針の整理
//   generateReplies(ctx, a, plan, { feedback }) → { value: { candidates:[{style,body}] x3 }, meta }   ③ 返信文の生成
//   （④ 品質検査は、AIを使わない規則：quality_check.mjs。AIが、自分の出力を、自分で検査しない）
//   meta：{ task, provider, model, ok, calls, retries, errors, usage:{input_tokens,output_tokens,thought_tokens}, error_kind }
import { analyzeReviewV2 } from '../analysis_v2.js?v=1cb19096ae';
import { generateV2 } from '../generator_v2.js?v=1cb19096ae';
import { createGeminiClient, AiError } from './gemini_client.js?v=1cb19096ae';
import { ANALYSIS_SCHEMA, PLAN_SCHEMA, REPLIES_SCHEMA, validate, validateReplies } from './schemas.js?v=1cb19096ae';
import { SYSTEM_ANALYZE, SYSTEM_PLAN, SYSTEM_GENERATE, buildInput } from './prompts.js?v=1cb19096ae';

const NO_RISK = { severe: false, severe_reasons: [], fact_check_needed: false, fact_check_reasons: [] };

// 事実確認が必要な口コミ：その旨を、方針の整理・生成に、伝える（risk のうち、この2つだけ。重大案件は、ここへ来る前に、保留される）
const factFlag = (a) => (a.risk && a.risk.fact_check_needed) ? { fact_check_needed: true, fact_check_reasons: (a.risk.fact_check_reasons || []).slice(0, 5) } : {};

// ---- 現行の雛形（外部に接続しない）。重大案件・事実確認の判定は、DBが独立に行うため、risk は、常に「なし」 ----
export function createLocalProvider() {
  const meta = (task) => ({ task, provider: 'local-stub', model: null, ok: true, calls: 0, retries: 0, errors: 0, usage: {}, error_kind: null });
  return {
    name: 'local-stub', model: null,
    async analyzeReview(ctx) { return { value: { ...analyzeReviewV2({ body: ctx.review.body, star: ctx.review.star }), risk: NO_RISK }, meta: meta('analyze') }; },
    async planReply(ctx, a) { return { value: { stance: '', must_cover: [], must_avoid: [], needs_confirmation: [], length_hint: 'medium' }, meta: meta('plan') }; },
    async generateReplies(ctx, a, plan, { attempt = 0 } = {}) {
      const g = generateV2({ review: ctx.review, store: ctx.store, analysis: a, profile: { ...ctx.profile, keywords: ctx.keywords || {} }, facts: ctx.facts, learning_items: ctx.learning_items, cases: ctx.cases }, { useLearning: true, attempt });
      return { value: { candidates: g.candidates.map(c => ({ style: c.style, body: c.body })), refs: g.refs, generator: g.generator }, meta: meta('generate') };
    },
  };
}

// ---- Gemini ----
// AIの出力（分析）を、既存の分析の形（analysis_v2）にそろえる。下流（品質検査・DB記録）は、この形を前提にしている
export function normalizeAnalysis(ai, review) {
  const specifics = ai.specifics.map(t => ({ type: 'other', text: t }));
  return {
    sentiment: ai.sentiment, intent: ai.intent, policy: ai.policy, summary: ai.summary, topics: ai.topics, specifics,
    questions: ai.questions, requests: ai.requests, issues: ai.issues, complaint_sentences: [],
    insufficient: ai.intent === 'insufficient', cautious: !!ai.cautious || (ai.intent === 'insufficient' && review.star <= 3),
    analyzer: 'gemini', risk: ai.risk,
  };
}

export function createGeminiProvider({ client, clients = {}, structureRetries = 1 }) {
  const clientFor = (task) => clients[task] || client;   // 処理ごとのクライアント（モデル・思考レベル）。指定がなければ、共通のもの
  const models = Object.fromEntries(['analyze', 'plan', 'generate'].map(t => [t, clientFor(t).model]));
  const model = [...new Set(Object.values(models))].join('+');
  // 1つの処理：呼び出し→JSONの解析→型の検証。不正な構造化出力は、指摘を添えて、structureRetries 回まで、やり直す
  async function run(task, { system, input, schema, check }) {
    const cl = clientFor(task); const meta = { task, provider: 'gemini', model: cl.model, ok: false, calls: 0, retries: 0, errors: 0, usage: { input_tokens: 0, output_tokens: 0, thought_tokens: 0 }, error_kind: null };
    let hint = '';
    for (let n = 0; n <= structureRetries; n++) {
      let r;
      try { r = await cl.interact({ system, input: input + hint, schema }); }
      catch (e) {
        meta.calls += e.calls ?? 1; meta.retries += e.retries ?? 0; meta.errors += e.errors ?? 1; meta.error_kind = e instanceof AiError ? e.kind : 'unknown';
        const err = new AiError(e.message, { kind: meta.error_kind, status: e.status, code: e.code }); err.meta = meta; throw err;
      }
      meta.calls += r.calls; meta.retries += r.retries; meta.errors += r.errors;
      for (const k of ['input_tokens', 'output_tokens', 'thought_tokens']) meta.usage[k] += r.usage[k];
      let obj = null, errs = [];
      try { obj = JSON.parse(r.text); errs = check ? check(obj) : validate(schema, obj); } catch { errs = ['出力が、JSONとして読めません']; }
      if (!errs.length) { meta.ok = true; return { value: obj, meta }; }
      meta.errors++; meta.error_kind = 'invalid_output'; hint = `\n\n【前回の出力は、次の理由で受け付けられませんでした。指定のJSON形式に、直して出力してください】\n${errs.slice(0, 5).join('\n')}`;
    }
    const err = new AiError('AIの出力が、指定の形式になりませんでした（再試行しても、不正）', { kind: 'invalid_output' }); err.meta = meta; throw err;
  }
  return {
    name: 'gemini', model, models,
    async analyzeReview(ctx) {
      const { value, meta } = await run('analyze', { system: SYSTEM_ANALYZE, input: buildInput('analyze', ctx), schema: ANALYSIS_SCHEMA });
      return { value: normalizeAnalysis(value, ctx.review), meta };
    },
    async planReply(ctx, a) {
      return run('plan', { system: SYSTEM_PLAN, input: buildInput('plan', ctx, { analysis: { intent: a.intent, policy: a.policy, summary: a.summary, specifics: a.specifics.map(s => s.text), questions: a.questions, requests: a.requests, issues: a.issues, ...factFlag(a) } }), schema: PLAN_SCHEMA });
    },
    async generateReplies(ctx, a, plan, { feedback = [] } = {}) {
      const extra = { analysis: { policy: a.policy, intent: a.intent, summary: a.summary, specifics: a.specifics.map(s => s.text), questions: a.questions, requests: a.requests, issues: a.issues, ...factFlag(a) }, plan, ...(ctx.mood ? { reply_mood: String(ctx.mood) } : {}), ...(Array.isArray(ctx.examples) && ctx.examples.length ? { examples: ctx.examples.slice(0, 3).map(e => ({ rating: e.rating, review: String(e.review || '').slice(0, 400), reply: String(e.reply || '').slice(0, 700) })) } : {}), ...(feedback.length ? { previous_rejected_reasons: feedback.slice(0, 8) } : {}) };
      return run('generate', { system: SYSTEM_GENERATE, input: buildInput('generate', ctx, extra), schema: REPLIES_SCHEMA, check: validateReplies });
    },
  };
}

export function createProvider(cfg, { fetchImpl, sleep } = {}) {
  if (cfg.provider === 'local-stub') return createLocalProvider();
  const g = cfg.gemini;
  const cache = new Map(); const mk = (t) => { const s = g.perTask[t]; const k = JSON.stringify(s); if (!cache.has(k)) cache.set(k, createGeminiClient({ ...g, ...s, fetchImpl, sleep })); return cache.get(k); };
  return createGeminiProvider({ clients: Object.fromEntries(['analyze', 'plan', 'generate'].map(t => [t, mk(t)])) });
}
