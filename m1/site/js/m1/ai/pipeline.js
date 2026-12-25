// 返信生成のパイプライン：①分析 → （重大・事実確認なら、保留して終了）→ ②方針 → ③生成 → ④品質検査（規則）。
// 守ること：
//  ・AIは、重大案件・事実確認の判定を「足せる」だけで、「外せない」（DBの規則による保留は、別に、常に働く）。分析の意図を、規則より、甘くしない。
//  ・生成結果は、必ず、独立した品質検査（quality_check.mjs）を通す。不合格の案は、推奨しない。全案が不合格なら、1回だけ、指摘を添えて、作り直し、それでも不合格なら、人の対応にする。
//  ・AIの失敗（通信・形式）は、握りつぶさず、状態として返す（呼び出し側が、保留・再試行・手入力に、つなぐ）。
import { checkSet } from '../quality_check.js?v=51db8447cf';

const STRICT = new Set(['complaint', 'mixed', 'question', 'request']);
const POLICY_OF = { complaint: 'complaint', mixed: 'mixed', question: 'question', request: 'request' };

// 規則の分析が、苦情・混在・質問・要望と見ているのに、AIが、称賛・情報不足と見たときは、規則（厳しい方）に合わせる
export function escalate(ai, rules) {
  if (!rules || !STRICT.has(rules.intent) || STRICT.has(ai.intent)) return { analysis: ai, escalated: false };
  return { analysis: { ...ai, intent: rules.intent, policy: POLICY_OF[rules.intent], cautious: true, insufficient: false, questions: ai.questions.length ? ai.questions : rules.questions || [], requests: ai.requests.length ? ai.requests : rules.requests || [], issues: ai.issues.length ? ai.issues : rules.issues || [] }, escalated: true };
}

export async function runReplyPipeline({ provider, ctx, recorder, rulesAnalysis = null, scope = {} }) {
  const events = [];
  const rec = (meta, extra = {}) => { const e = recorder.record({ ...meta, ...scope, ...extra }); events.push(e); return e; };
  const fail = (stage, e) => { if (e.meta) rec(e.meta, { ok: false }); return { status: 'ai_error', stage, error: { kind: e.kind || 'unknown', message: e.message }, usage_events: events }; };
  let analysis, escalated;
  try { const r = await provider.analyzeReview(ctx); rec(r.meta); ({ analysis, escalated } = escalate(r.value, rulesAnalysis)); }
  catch (e) { return fail('analyze', e); }

  if (ctx.force_fact_check_reasons && !(analysis.risk || {}).fact_check_needed) analysis = { ...analysis, risk: { ...(analysis.risk || {}), fact_check_needed: true, fact_check_reasons: ctx.force_fact_check_reasons } };   // 規則（語句）が、事実確認と見たとき：AIの判定に、足す（外さない）
  const risk = analysis.risk || {};
  const factOnly = !risk.severe && risk.fact_check_needed && ctx.allow_fact_check_reply === true;   // 静的サイト：事実確認だけなら、事実に踏み込まない返信案を作り、「要確認」を付ける
  if (risk.severe || (risk.fact_check_needed && !factOnly)) {   // 重大・事実確認：返信案を作らず、保留（人の判断）
    const code = risk.severe ? 'ai_flag:severe' : 'ai_flag:fact_check';
    return { status: 'held', hold: { reason_code: code, reasons: risk.severe ? risk.severe_reasons : risk.fact_check_reasons }, analysis, escalated, usage_events: events };
  }

  let plan;
  try { const r = await provider.planReply(ctx, analysis); rec(r.meta); plan = r.value; }
  catch (e) { return fail('plan', e); }

  const qin = { review: ctx.review, analysis, profile: { ...ctx.profile, keywords: ctx.keywords || {}, storeName: (ctx.store && ctx.store.name) || '' }, facts: ctx.facts || [], learning_items: ctx.learning_items || [], examples: ctx.examples || [], maxReplyLen: ctx.max_reply_len || null };
  let feedback = [], attemptResult = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    let gen;
    try { const r = await provider.generateReplies(ctx, analysis, plan, { feedback, attempt }); rec(r.meta); gen = r.value; }
    catch (e) { return fail('generate', e); }
    const chk = checkSet(gen.candidates, qin);
    const candidates = gen.candidates.map((c, i) => ({ style: c.style, approach: c.style, body: c.body, gatePass: chk.results[i].gatePass, check: chk.results[i] }));
    attemptResult = { candidates, check: chk, refs: gen.refs || null, generator: gen.generator || null };
    if (candidates.some(c => c.gatePass)) break;
    feedback = [...new Set(chk.results.flatMap(r => [...r.factuality.issues, ...r.safety.issues]))];   // 全案が不合格：指摘を添えて、1回だけ、作り直す
  }
  const ok = attemptResult.candidates.some(c => c.gatePass);
  return { status: ok ? 'ok' : 'needs_human', analysis, plan, escalated, ...attemptResult, fact_check: factOnly ? { reasons: risk.fact_check_reasons || [] } : null, usage_events: events };
}
