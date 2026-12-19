// AIの利用量・料金の記録（モデル・入力/出力/思考トークン・呼び出し回数・再試行・エラー・店舗別・月別）。料金は、config/ai_models.json の単価からの「推定」。
// 保存先（sink）は、差し替え式。DBへの保存（利用量の表）は、構造の変更を伴うため、承認後に実装する（現時点は、メモリ）。
export function priceAt(model, atIso, pricing) {
  const m = pricing.models?.[model]; if (!m) return null;
  const day = String(atIso).slice(0, 10);
  const list = [...m.prices].sort((a, b) => a.from.localeCompare(b.from));
  let cur = null; for (const p of list) if (p.from <= day) cur = p;
  return cur ? { ...cur, verified: m.verified !== false } : null;
}

// 思考トークンは、出力として課金される（公式：response pricing is the sum of output tokens and thinking tokens）
export function estimateCostUsd({ model, input_tokens = 0, output_tokens = 0, thought_tokens = 0 }, atIso, pricing) {
  const p = priceAt(model, atIso, pricing); if (!p) return { usd: null, price_known: false, verified: false };
  const usd = (input_tokens * p.input_per_m + (output_tokens + thought_tokens) * p.output_per_m) / 1e6;
  return { usd: Math.round(usd * 1e8) / 1e8, price_known: true, verified: p.verified };
}

export function createUsageRecorder({ pricing, sink = createMemorySink(), now = () => new Date().toISOString() }) {
  return {
    sink,
    // event：{ task, provider, model, store_id, client_id, ok, calls, retries, errors, usage:{input_tokens,output_tokens,thought_tokens}, error_kind }
    record(ev) {
      const at = ev.at || now();
      const usage = { input_tokens: 0, output_tokens: 0, thought_tokens: 0, ...(ev.usage || {}) };
      const cost = ev.provider === 'gemini' ? estimateCostUsd({ model: ev.model, ...usage }, at, pricing) : { usd: 0, price_known: true, verified: true };
      const rec = { at, task: ev.task, provider: ev.provider, model: ev.model || null, store_id: ev.store_id || null, client_id: ev.client_id || null, ok: !!ev.ok, calls: ev.calls ?? 0, retries: ev.retries ?? 0, errors: ev.errors ?? 0, error_kind: ev.error_kind || null, ...usage, est_cost_usd: cost.usd, price_known: cost.price_known, price_verified: cost.verified };
      sink.add(rec); return rec;
    },
  };
}
export function createMemorySink() { const rows = []; return { add: (r) => rows.push(r), all: () => rows.slice() }; }

// 店舗別・月別の集計（by：'store' | 'month' | 'store_month'）
export function summarize(rows, by = 'store_month') {
  const key = (r) => by === 'store' ? (r.store_id || '-') : by === 'month' ? r.at.slice(0, 7) : `${r.store_id || '-'}|${r.at.slice(0, 7)}`;
  const out = new Map();
  for (const r of rows) {
    const k = key(r); const a = out.get(k) || { key: k, calls: 0, retries: 0, errors: 0, tasks: 0, input_tokens: 0, output_tokens: 0, thought_tokens: 0, est_cost_usd: 0, unpriced: 0 };
    a.calls += r.calls; a.retries += r.retries; a.errors += r.errors; a.tasks++; a.input_tokens += r.input_tokens; a.output_tokens += r.output_tokens; a.thought_tokens += r.thought_tokens;
    if (r.est_cost_usd == null) a.unpriced++; else a.est_cost_usd += r.est_cost_usd;
    out.set(k, a);
  }
  return [...out.values()].map(a => ({ ...a, est_cost_usd: Math.round(a.est_cost_usd * 1e8) / 1e8 }));
}
