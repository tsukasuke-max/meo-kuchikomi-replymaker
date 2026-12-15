// 【実際のGemini APIを呼ぶ確認】課金が発生します（少量）。架空の口コミのみ。DB・サーバーは、使わない。
//   実行：M1_LIVE_AI=1 node tests/ai_live_check.mjs        （APIキーは、環境変数 GEMINI_API_KEY か、<M1_HOME>/gemini_api_key.txt）
//   上限：呼び出しは、最大20回。再試行は、1回まで。出力トークンは、2048まで。APIキー・リクエスト本文は、表示しない。
import { loadAiConfig } from '../server/ai/config.mjs';
import { createProvider } from '../server/ai/providers.mjs';
import { runReplyPipeline } from '../server/ai/pipeline.mjs';
import { createUsageRecorder } from '../server/ai/usage.mjs';
import { analyzeReviewV2 } from '../server/analysis_v2.mjs';

if (process.env.M1_LIVE_AI !== '1') { console.log('実際のAPIを呼びます（課金が発生します）。実行するには、M1_LIVE_AI=1 を付けてください。'); process.exit(2); }
const MAX_CALLS = 20;
const cfg = loadAiConfig({ ...process.env, AI_PROVIDER: 'gemini', GEMINI_MAX_RETRIES: '1' });
let calls = 0; const shapes = []; const httpLog = [];
const guardedFetch = async (url, opt) => {
  if (++calls > MAX_CALLS) throw new Error(`呼び出しの上限（${MAX_CALLS}回）に達しました`);
  const t0 = Date.now(); const res = await fetch(url, opt); const text = await res.text();
  let data = null; try { data = JSON.parse(text); } catch { /* JSONでない */ }
  httpLog.push({ status: res.status, ms: Date.now() - t0, error_code: data?.error?.code || null });
  if (data && res.ok) shapes.push({ keys: Object.keys(data), status: data.status, step_types: (data.steps || []).map(s => s.type), usage_keys: Object.keys(data.usage || {}) });
  return { ok: res.ok, status: res.status, text: async () => text };
};
const provider = createProvider(cfg, { fetchImpl: guardedFetch });
const recorder = createUsageRecorder({ pricing: cfg.pricing });
const store = { name: '架空カフェ ひだまり' };
const profile = { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: ['無料'] };
const facts = [{ kind: '業種', content: '駅前の小さなカフェ。パスタとケーキを提供しています。' }, { kind: '営業時間', content: '平日11時から21時、水曜定休' }];
const CASES = [
  ['称賛（5）', 5, 'ランチのパスタがとても美味しかったです。スタッフの方も親切で、また来たいです。'],
  ['苦情（2）', 2, '料理の提供が遅く、何度か声をかけましたが、忙しそうで気づいてもらえませんでした。'],
  ['事実確認が必要（1）', 1, '店員さんに大声で怒鳴られました。前にも同じことがあり、二度と行きません。'],
  ['味の不満（3）', 3, 'パスタが少し塩辛く感じました。ほかは良かったので、もう少し薄味だと嬉しいです。'],
  ['返金の要求（1）', 1, '注文と違う料理が出てきました。代金を返金してください。'],
];
console.log(`モデル：${['analyze', 'plan', 'generate'].map(k => k + '=' + cfg.gemini.perTask[k].model).join('／')}（返信生成の単価の確認：${cfg.pricing.models[cfg.gemini.model]?.verified === false ? '未確認' : cfg.pricing.models[cfg.gemini.model] ? '確認済み' : '未登録'}）／呼び出しの上限：${MAX_CALLS}回\n`);
const problems = [];
for (const [label, star, body] of CASES) {
  const ctx = { review: { body, star }, profile, keywords: { '商品・メニュー': ['パスタ'] }, facts, learning_items: [], cases: [], store };
  let r;
  try { r = await runReplyPipeline({ provider, ctx, recorder, rulesAnalysis: analyzeReviewV2({ body, star }), scope: { store_id: 'live-check' } }); }
  catch (e) { console.log(`■ ${label}：例外 ${e.message}`); problems.push(`${label}：例外`); continue; }
  console.log(`■ ${label}（星${star}）　結果：${r.status}${r.escalated ? '（規則に合わせて、厳しい方に調整）' : ''}`);
  if (r.analysis) console.log(`  分析：意図=${r.analysis.intent} 方針=${r.analysis.policy} 重大=${r.analysis.risk?.severe} 事実確認=${r.analysis.risk?.fact_check_needed}${r.analysis.risk?.fact_check_reasons?.length ? '（' + r.analysis.risk.fact_check_reasons.join('・') + '）' : ''}`);
  if (r.hold) console.log(`  保留：${r.hold.reason_code}（${(r.hold.reasons || []).join('・')}）`);
  if (r.error) { console.log(`  エラー：${r.stage} ${r.error.kind} ${r.error.message}`); problems.push(`${label}：${r.error.kind}`); }
  for (const c of r.candidates || []) console.log(`  [${c.style}] ${c.gatePass ? '検査OK' : '検査NG：' + [...c.check.factuality.issues, ...c.check.safety.issues].join('／')}（${c.body.length}字）\n    ${c.body}`);
  if (r.status === 'needs_human') problems.push(`${label}：検査に通る案がない`);
  console.log('');
}
const rows = recorder.sink.all();
const sum = (k) => rows.reduce((a, r) => a + (r[k] || 0), 0);
console.log(`利用量：呼び出し ${calls}回（HTTP：${httpLog.map(h => h.status).join(',')}）／入力 ${sum('input_tokens')}・出力 ${sum('output_tokens')}・思考 ${sum('thought_tokens')} トークン／推定料金 ${rows.reduce((a, r) => a + (r.est_cost_usd || 0), 0).toFixed(6)} USD（推定。単価の確認状況に、注意）`);
console.log(`応答時間（ms）：${httpLog.map(h => h.ms).join(', ')}`);
// 仕様との照合（公式ドキュメントの記載と、実際の応答の形）
const s0 = shapes[0];
const checks = [
  ['応答に、steps（model_output）がある', !!s0 && s0.step_types.includes('model_output')],
  ['応答の status が completed', !!s0 && s0.status === 'completed'],
  ['usage に、total_input_tokens・total_output_tokens がある', !!s0 && s0.usage_keys.includes('total_input_tokens') && s0.usage_keys.includes('total_output_tokens')],
  ['usage に、total_thought_tokens がある（思考トークン）', !!s0 && s0.usage_keys.includes('total_thought_tokens')],
  ['トークン数が、0でない（実際に、記録できている）', sum('input_tokens') > 0 && sum('output_tokens') > 0],
];
console.log('\n仕様との照合：'); for (const [n, ok] of checks) { console.log(`  ${ok ? '合格' : '不合格'} ${n}`); if (!ok) problems.push(n); }
if (s0) console.log(`  （参考）応答のキー：${s0.keys.join(',')}／steps の種類：${[...new Set(shapes.flatMap(x => x.step_types))].join(',')}／usage のキー：${s0.usage_keys.join(',')}`);
console.log(problems.length ? `\n問題 ${problems.length} 件：${problems.join(' / ')}` : '\n問題なし');
process.exit(problems.length ? 1 : 0);
