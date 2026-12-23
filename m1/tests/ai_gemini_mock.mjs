// Gemini API 導入（第1段階）のモック試験。外部API・課金・実アカウントは、一切使わない（fetch を、差し替える）。
import { loadAiConfig, loadPricing, describeConfig } from '../server/ai/config.mjs';
import { createGeminiClient, AiError, stripUnenforced } from '../server/ai/gemini_client.mjs';
import { createGeminiProvider, createLocalProvider, createProvider } from '../server/ai/providers.mjs';
import { SYSTEM_GENERATE } from '../server/ai/prompts.mjs';
import { runReplyPipeline, escalate } from '../server/ai/pipeline.mjs';
import { createUsageRecorder, summarize, estimateCostUsd } from '../server/ai/usage.mjs';
import { ANALYSIS_SCHEMA, validate, validateReplies } from '../server/ai/schemas.mjs';

const res = []; const rec = (n, ok, d = '') => { res.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const pricing = loadPricing();
const KEY = 'TEST-KEY-do-not-leak-123';
const usage = (i = 100, o = 50, t = 10) => ({ total_input_tokens: i, total_output_tokens: o, total_thought_tokens: t, total_tokens: i + o + t });
const okResp = (obj, u = usage()) => ({ status: 200, body: { id: 'x', status: 'completed', steps: [{ type: 'thought', signature: 's' }, { type: 'model_output', content: [{ type: 'text', text: typeof obj === 'string' ? obj : JSON.stringify(obj) }] }], usage: u } });
const errResp = (status, code, message = 'err') => ({ status, body: { error: { code, message: message + ' ' + KEY } } });
// 台本どおりに応答する fetch。呼び出しの記録つき
function mockFetch(script) { const calls = []; const f = async (url, opt) => { calls.push({ url, opt, body: JSON.parse(opt.body) }); const s = script.shift(); if (!s) throw new Error('script exhausted'); if (s.hang) return new Promise((_, rej) => opt.signal.addEventListener('abort', () => rej(Object.assign(new Error('aborted'), { name: 'AbortError' })))); if (s.throw) throw new Error(s.throw); return { ok: s.status >= 200 && s.status < 300, status: s.status, text: async () => typeof s.body === 'string' ? s.body : JSON.stringify(s.body) }; }; f.calls = calls; return f; }
const sleeps = []; const sleep = async (ms) => { sleeps.push(ms); };
const mkClient = (fetchImpl, o = {}) => createGeminiClient({ apiKey: KEY, model: 'gemini-3.8-flash', baseUrl: 'https://example.invalid/v1beta', fetchImpl, sleep, ...o });

const A_OK = (o = {}) => ({ sentiment: 'positive', intent: 'praise', policy: 'praise_specific', summary: 'パスタとスタッフ対応への称賛', topics: ['味・品質', '接客'], specifics: ['パスタ', 'スタッフ'], questions: [], requests: [], issues: [], cautious: false, risk: { severe: false, severe_reasons: [], fact_check_needed: false, fact_check_reasons: [] }, ...o });
const PLAN = { stance: '感謝を伝え、具体的な言及を受け止める', must_cover: ['パスタ'], must_avoid: ['問いかけ'], needs_confirmation: [], length_hint: 'medium' };
const REPLIES = (b = {}) => ({ candidates: [{ style: 'specific', body: b.specific ?? 'パスタをお楽しみいただけたとのこと、嬉しく存じます。スタッフへのお言葉も、励みになります。ご来店いただき、ありがとうございます。' }, { style: 'concise', body: b.concise ?? 'ご来店ありがとうございます。パスタへのお言葉、嬉しく存じます。' }, { style: 'voice', body: b.voice ?? 'ありがとうございます。お言葉を頂戴し、大変嬉しく存じます。またのご来店をお待ちしております。' }] });
const CTX = (body = 'ランチのパスタがとても美味しかったです。スタッフの方も親切でした。', star = 5) => ({ review: { body, star }, profile: { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: [] }, keywords: {}, facts: [], learning_items: [], cases: [], store: { name: '架空店' } });
const mkRec = () => createUsageRecorder({ pricing, now: () => '2026-12-14T10:00:00.000Z' });
const mkProv = (f, o = {}) => createGeminiProvider({ client: mkClient(f, o) });

// ---- 設定 ----
rec('設定：既定は、local-stub（外部に接続しない）', loadAiConfig({}, pricing).provider === 'local-stub');
rec('設定：gemini でキーがないと、起動時に、明確なエラー', (() => { try { loadAiConfig({ AI_PROVIDER: 'gemini', GEMINI_API_KEY_FILE: 'C:/nonexistent/none.txt' }, pricing); return false; } catch (e) { return /GEMINI_API_KEY/.test(e.message); } })());
rec('設定：不正なプロバイダーは、拒否', (() => { try { loadAiConfig({ AI_PROVIDER: 'x' }, pricing); return false; } catch { return true; } })());
const cfgG = loadAiConfig({ AI_PROVIDER: 'gemini', GEMINI_API_KEY: KEY, GEMINI_MODEL: 'gemini-3.8-flash' }, pricing);
rec('設定：モデルは、環境変数で切り替わる（未設定なら、設定ファイルの既定）', cfgG.gemini.model === 'gemini-3.8-flash' && loadAiConfig({ AI_PROVIDER: 'gemini', GEMINI_API_KEY: KEY }, pricing).gemini.model === pricing.task_models.generate);
rec('設定：表示用の設定に、APIキーの値が出ない', !JSON.stringify(describeConfig(cfgG)).includes(KEY));

// ---- クライアントの要求の形 ----
{ const f = mockFetch([okResp(A_OK())]); const p = mkProv(f); await p.analyzeReview(CTX('友達と来ました。パスタが美味しかったです。'));
  const c = f.calls[0];
  rec('要求：POST /interactions、APIキーは、ヘッダーのみ', c.url.endsWith('/interactions') && c.opt.headers['x-goog-api-key'] === KEY && !c.opt.body.includes(KEY));
  rec('要求：store=false・構造化出力（response_format）・system_instruction・モデル名', c.body.store === false && c.body.response_format?.mime_type === 'application/json' && !!c.body.response_format.schema && !!c.body.system_instruction && c.body.model === 'gemini-3.8-flash');
  rec('要求：temperature は、送らない（確認できた仕様にないため）', !('temperature' in c.body) && !('temperature' in c.body.generation_config));
  rec('要求：スキーマから、Geminiが強制しない maxLength を除いて送る', !JSON.stringify(c.body.response_format.schema).includes('maxLength') && JSON.stringify(stripUnenforced(ANALYSIS_SCHEMA)).includes('"enum"'));
  rec('要求：投稿者名・店舗ID・顧客IDを、AIに渡さない', !/reviewer|store_id|client_id|displayName/.test(c.opt.body)); }

// ---- ① 分析 ----
{ const f = mockFetch([okResp(A_OK())]); const r = await mkProv(f).analyzeReview(CTX());
  rec('分析：正常な口コミが、既存の分析の形に、そろう（specifics は text を持つ）', r.value.policy === 'praise_specific' && r.value.specifics[0].text === 'パスタ' && r.value.risk.severe === false && r.meta.usage.input_tokens === 100); }
{ const f = mockFetch([okResp(A_OK({ sentiment: 'negative', intent: 'complaint', policy: 'complaint', summary: '提供の遅れへの苦情', topics: ['接客'], specifics: [], issues: ['wait'], cautious: false }))]);
  const r = await mkProv(f).analyzeReview(CTX('料理の提供が遅く、対応も悪かったです。', 2));
  rec('分析：低評価の口コミ（苦情）の分析', r.value.intent === 'complaint' && r.value.issues.includes('wait')); }

// ---- パイプライン：通常 ----
{ const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]); const rc = mkRec();
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: rc, scope: { store_id: 's1', client_id: 'c1' } });
  rec('パイプライン：通常の口コミで、3案が、品質検査を通って返る', r.status === 'ok' && r.candidates.length === 3 && r.candidates.every(c => c.gatePass && c.check), JSON.stringify(r.candidates?.map(c => c.check.safety.issues.concat(c.check.factuality.issues))));
  rec('パイプライン：AI呼び出しは、分析・方針・生成の3回', f.calls.length === 3 && ['analyze', 'plan', 'generate'].join() === r.usage_events.map(e => e.task).join());
  rec('費用：トークン・呼び出し回数・推定料金が、記録される（思考トークンは、出力として課金）', (() => { const e = r.usage_events[0]; return e.input_tokens === 100 && e.output_tokens === 50 && e.thought_tokens === 10 && e.calls === 1 && e.est_cost_usd === (100 * 0.75 + 60 * 3.75) / 1e6 && e.store_id === 's1' && e.model === 'gemini-3.8-flash'; })(), JSON.stringify(r.usage_events[0])); }

// ---- お手本（書き方の参考）：生成にだけ、渡す。最大3件・長さを切る。丸写しは、不可 ----
{ const EX = (n, rep) => ({ rating: 5, review: '口コミ' + n + 'です。'.repeat(1) + 'あ'.repeat(500), reply: rep || ('返信' + n + 'です。' + 'い'.repeat(900)) });
  const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: { ...CTX(), examples: [EX(1), EX(2), EX(3), EX(4)] }, recorder: mkRec(), scope: { store_id: 's1' } });
  const bodies = f.calls.map(c => JSON.stringify(c.body));
  rec('お手本：分析・方針の入力には、入れない。生成の入力にだけ、入れる', r.status === 'ok' && !/\\"examples\\":\[/.test(bodies[0]) && !/\\"examples\\":\[/.test(bodies[1]) && /\\"examples\\":\[/.test(bodies[2]));
  const gi = JSON.stringify(f.calls[2].body); const exs = (gi.match(/返信\d+です/g) || []);
  rec('お手本：最大3件（4件渡しても、3件）。長さを切る（口コミ400字・返信700字まで）', exs.length === 3 && !gi.includes('あ'.repeat(401)) && !gi.includes('い'.repeat(701)));
  const g0 = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]);
  await runReplyPipeline({ provider: mkProv(g0), ctx: CTX(), recorder: mkRec(), scope: { store_id: 's1' } });
  rec('お手本がないとき：生成の入力に、examples は、含まれない（従来どおり）', !/\\"examples\\":\[/.test(JSON.stringify(g0.calls[2].body)));
  const COPY = '千葉駅で飲む夜には、またふらっと寄ってください。';
  const h = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES({ specific: 'パスタをお楽しみいただけたとのこと、嬉しく存じます。' + COPY }))]);
  const r2 = await runReplyPipeline({ provider: mkProv(h), ctx: { ...CTX(), examples: [{ rating: 5, review: '良かった', reply: 'ご来店ありがとうございます！\n' + COPY + '\nお待ちしてます！' }] }, recorder: mkRec(), scope: { store_id: 's1' } });
  const c0 = r2.candidates.find(c => c.style === 'specific');
  rec('お手本の丸写し（14字以上、続けて、同じ）は、品質検査で不合格。ほかの案は、通る', !c0.gatePass && c0.check.safety.issues.some(x => /お手本の転記/.test(x)) && r2.candidates.filter(c => c.gatePass).length === 2, JSON.stringify(c0.check.safety.issues)); }

// ---- 返信の雰囲気（4つ別々）・優先順位 ----
{ const f1 = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]);
  await runReplyPipeline({ provider: mkProv(f1), ctx: { ...CTX(), mood: 'calm' }, recorder: mkRec(), scope: { store_id: 's1' } });
  const b = f1.calls.map(c => JSON.stringify(c.body)); const pat = /\\"reply_mood\\":\\"calm\\"/;
  rec('雰囲気：選ばれた雰囲気（4つのうち、落ち着いた＝calm）が、生成の入力に、そのまま渡る。分析・方針には、渡さない', pat.test(b[2]) && !/reply_mood/.test(b[0]) && !/reply_mood/.test(b[1]));
  const f2 = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]);
  await runReplyPipeline({ provider: mkProv(f2), ctx: CTX(), recorder: mkRec(), scope: { store_id: 's1' } });
  rec('雰囲気が、選ばれていないとき（本体アプリ）：reply_mood は、入力に、ない（store.tone に従う）', !/\\"reply_mood\\"/.test(JSON.stringify(f2.calls[2].body)));
  const sg = SYSTEM_GENERATE;
  rec('指示文：4つの雰囲気（丁寧・フレンドリー・落ち着いた・元気）が、別々に、定義されている。「！」の扱いも、書かれている', ['polite（丁寧）', 'friendly（フレンドリー）', 'calm（落ち着いた）', 'lively（元気）'].every(x => sg.includes(x)) && /polite（丁寧）[^／]*「！」は、使わない/.test(sg) && /calm（落ち着いた）[^／]*「！」は、使わない/.test(sg) && /friendly（フレンドリー）[^／]*「！」は、使ってよい/.test(sg));
  rec('指示文：優先順位（規則 ＞ 今回の雰囲気 ＞ お手本）が、明記され、口調は、お手本ではなく、今回の雰囲気に、合わせる', /優先順位：規則 ＞ 今回選ばれた雰囲気（reply_mood） ＞ お手本/.test(sg) && /口調[^。]*お手本ではなく[^。]*今回の雰囲気/.test(sg));
  rec('指示文：お手本の口調が、今回の雰囲気と違うときは、構成・つなぎ方・結びだけを参考にする', /お手本の口調が、今回の雰囲気と違うとき/.test(sg) && /苦情・混在・事実確認が必要な口コミでは、friendly・lively が選ばれていても/.test(sg)); }

// ---- 重大・事実確認の保留 ----
{ const f = mockFetch([okResp(A_OK({ intent: 'complaint', policy: 'complaint', risk: { severe: false, severe_reasons: [], fact_check_needed: true, fact_check_reasons: ['従業員の言動の経緯'] } }))]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX('店員に暴言を吐かれました', 1), recorder: mkRec() });
  rec('事実確認が必要な案件は、保留（返信案を作らない・生成の呼び出しなし）', r.status === 'held' && r.hold.reason_code === 'ai_flag:fact_check' && f.calls.length === 1 && !r.candidates); }
{ const f = mockFetch([okResp(A_OK({ risk: { severe: true, severe_reasons: ['食中毒の訴え'], fact_check_needed: false, fact_check_reasons: [] } }))]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX('食べた後に食中毒になりました', 1), recorder: mkRec() });
  rec('重大案件は、保留（ai_flag:severe）', r.status === 'held' && r.hold.reason_code === 'ai_flag:severe'); }
{ const rules = { intent: 'complaint', policy: 'complaint', questions: [], requests: [], issues: ['wait'] };
  const e = escalate({ ...A_OK(), questions: [], requests: [], issues: [] }, rules);
  rec('AIは、規則より甘く判定できない（規則が苦情なら、苦情として扱う）', e.escalated && e.analysis.policy === 'complaint'); }

// ---- 不正な構造化出力 ----
{ const f = mockFetch([okResp('これはJSONではありません'), okResp(A_OK())]); const rc = mkRec();
  const r = await mkProv(f).analyzeReview(CTX());
  rec('不正な出力（JSONでない）は、指摘を添えて、やり直す', r.meta.ok && r.meta.calls === 2 && r.meta.errors === 1 && f.calls[1].body.input.includes('受け付けられませんでした') && !f.calls[0].body.input.includes('受け付けられませんでした')); }
{ const f = mockFetch([okResp(A_OK({ sentiment: 'happy' })), okResp(A_OK({ policy: 'x' }))]); const rc = mkRec();
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: rc });
  rec('型に合わない出力が続くと、ai_error（握りつぶさない）。失敗も、利用量に記録される', r.status === 'ai_error' && r.stage === 'analyze' && r.error.kind === 'invalid_output' && r.usage_events[0].ok === false && r.usage_events[0].calls === 2); }
rec('検証：返信3案のスタイルの重複・不足を、検出', validateReplies({ candidates: [{ style: 'specific', body: 'a' }, { style: 'specific', body: 'b' }, { style: 'voice', body: 'c' }] }).length > 0 && validateReplies(REPLIES()).length === 0);

// ---- APIエラー・再試行・タイムアウト ----
{ const f = mockFetch([errResp(429, 'rate_limit_exceeded'), errResp(503, 'service_unavailable'), okResp(A_OK())]); sleeps.length = 0;
  const r = await mkProv(f).analyzeReview(CTX());
  rec('429・503は、指数バックオフで再試行し、成功する（呼び出し3・再試行2・エラー2）', r.meta.ok && r.meta.calls === 3 && r.meta.retries === 2 && r.meta.errors === 2 && sleeps.join() === '500,1000', JSON.stringify([r.meta, sleeps])); }
{ const f = mockFetch([errResp(500, 'api_error'), errResp(500, 'api_error'), errResp(500, 'api_error')]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('500が続くと、再試行の上限（2回）で、ai_error', r.status === 'ai_error' && f.calls.length === 3 && r.usage_events[0].retries === 2 && r.usage_events[0].errors === 3); }
for (const [st, code] of [[401, 'authentication'], [402, 'payment_required'], [400, 'invalid_request'], [429, 'quota_exceeded']]) {
  const f = mockFetch([errResp(st, code), okResp(A_OK())]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec(`${st} ${code} は、再試行しない`, r.status === 'ai_error' && f.calls.length === 1); }
{ const f = mockFetch([{ hang: true }, okResp(A_OK())]); const t0 = Date.now();
  const r = await mkProv(f, { timeoutMs: 30 }).analyzeReview(CTX());
  rec('タイムアウト：中断して再試行し、成功する', r.meta.ok && r.meta.calls === 2 && r.meta.errors === 1 && Date.now() - t0 < 2000); }
{ const f = mockFetch([{ throw: 'ECONNRESET ' + KEY }, { throw: 'ECONNRESET' }, { throw: 'ECONNRESET' }]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('通信エラー：再試行の後、ai_error。エラー文に、APIキーが出ない', r.status === 'ai_error' && r.error.kind === 'network' && !JSON.stringify(r).includes(KEY)); }
{ const f = mockFetch([errResp(401, 'authentication', 'bad key')]); const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('APIの応答に、キーが入っていても、エラー文・記録に出ない', !JSON.stringify(r).includes(KEY)); }
{ const f = mockFetch([okResp({ status: 'x' }, usage())]); f.calls; const r0 = { ...okResp(A_OK()) }; r0.body = { ...r0.body, status: 'incomplete' }; const f2 = mockFetch([r0]);
  const r = await runReplyPipeline({ provider: mkProv(f2), ctx: CTX(), recorder: mkRec() });
  rec('処理が完了しなかった（status=incomplete：出力の上限）は、エラー（再試行しない）', r.status === 'ai_error' && r.error.kind === 'incomplete' && f2.calls.length === 1); }

// ---- 生成結果の品質検査 ----
{ const bad = REPLIES({ specific: 'いかがでしたでしょうか？こだわりの味を心を込めてご用意しました😊', concise: 'ありがとうございます。', voice: 'ご来店ありがとうございます。' });
  const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES({ specific: 'いかがでしたでしょうか？こだわりの味を心を込めてご用意しました😊', concise: 'お味はいかがでしたか？', voice: 'こだわりの食材を厳選しています。' })), okResp(REPLIES())]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('全案が、検査で不合格（問いかけ・絵文字・自画自賛）なら、指摘を添えて、1回だけ、作り直す', r.status === 'ok' && f.calls.length === 4 && f.calls[3].body.input.includes('previous_rejected_reasons') && r.candidates.every(c => c.gatePass)); }
{ const badAll = REPLIES({ specific: 'いかがでしたでしょうか？', concise: 'お味はいかがでしたか？😊', voice: 'こだわりの食材を厳選しています。' });
  const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(badAll), okResp(badAll)]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('作り直しても不合格なら、needs_human（不合格の案を、推奨しない）', r.status === 'needs_human' && r.candidates.every(c => !c.gatePass)); }
{ const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES({ specific: '渋谷のカフェで、返金いたします。改善いたしました。共有いたします。' }))]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  const c = r.candidates.find(x => x.style === 'specific');
  rec('事実にない主張・補償・確認していない対応を含む案は、不合格（推奨されない）。他の案は、通る', !c.gatePass && r.candidates.filter(x => x.gatePass).length === 2 && r.status === 'ok' && c.check.safety.issues.some(x => /補償|返金/.test(x)), JSON.stringify(c.check.safety.issues.concat(c.check.factuality.issues))); }

{ const long = 'ご来店いただき、誠にありがとうございます。' + 'パスタをお楽しみいただけたとのこと、嬉しく存じます。'.repeat(8);
  const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES({ specific: long, concise: long, voice: long })), okResp(REPLIES())]);
  const r = await runReplyPipeline({ provider: mkProv(f), ctx: CTX(), recorder: mkRec() });
  rec('文量：全案が、上限（この口コミ：120字）を超えたら、「長すぎ」の指摘を添えて、作り直す', r.status === 'ok' && f.calls.length === 4 && f.calls[3].body.input.includes('文量が長すぎます') && r.candidates.every(c => c.gatePass && c.body.length <= 120), JSON.stringify(r.candidates?.map(c => c.body.length))); }

// ---- インターフェースの交換可能性・既存の雛形 ----
{ const r = await runReplyPipeline({ provider: createLocalProvider(), ctx: CTX(), recorder: mkRec() });
  rec('同じパイプラインを、local-stub（現行）でも、そのまま使える（プロバイダーの交換）', r.status === 'ok' && r.candidates.length === 3 && r.usage_events.every(e => e.provider === 'local-stub' && e.est_cost_usd === 0)); }
rec('ファクトリー：設定から、プロバイダーを作れる', createProvider(loadAiConfig({}, pricing)).name === 'local-stub' && createProvider(cfgG, { fetchImpl: mockFetch([]) }).name === 'gemini');

// ---- 料金・集計 ----
rec('料金：2027-01-01 からの価格改定（gemini-3.8-flash は、倍額）に、日付で対応', estimateCostUsd({ model: 'gemini-3.8-flash', input_tokens: 1e6, output_tokens: 1e6 }, '2026-12-31T23:00:00Z', pricing).usd === 4.5 && estimateCostUsd({ model: 'gemini-3.8-flash', input_tokens: 1e6, output_tokens: 1e6 }, '2027-01-01T00:00:00Z', pricing).usd === 9);
rec('料金：単価が未登録のモデルは、推定料金を null とし、未確認の単価は、verified=false', estimateCostUsd({ model: 'unknown', input_tokens: 1 }, '2026-12-14', pricing).usd === null && estimateCostUsd({ model: 'gemini-3.5-flash-lite', input_tokens: 1 }, '2026-12-14', pricing).verified === false);
{ const rc = createUsageRecorder({ pricing });
  const mk = (store, at, i, o) => rc.record({ task: 'generate', provider: 'gemini', model: 'gemini-3.8-flash', store_id: store, ok: true, calls: 1, usage: { input_tokens: i, output_tokens: o }, at });
  mk('s1', '2026-11-30T10:00:00Z', 1000, 500); mk('s1', '2026-12-02T10:00:00Z', 2000, 1000); mk('s2', '2026-12-03T10:00:00Z', 1000, 1000);
  const m = summarize(rc.sink.all(), 'store_month'), s = summarize(rc.sink.all(), 'store'), mo = summarize(rc.sink.all(), 'month');
  rec('集計：店舗別・月別（店舗×月）の、トークン・料金', m.length === 3 && s.find(x => x.key === 's1').input_tokens === 3000 && mo.find(x => x.key === '2026-12').tasks === 2 && s.find(x => x.key === 's2').est_cost_usd === (1000 * 0.75 + 1000 * 3.75) / 1e6); }

// ---- 処理ごとのモデル ----
{ const base = { AI_PROVIDER: 'gemini', GEMINI_API_KEY: KEY };
  const d = loadAiConfig(base, pricing).gemini.perTask;
  rec('処理ごとのモデル：既定は、分析・方針＝3.5-flash-lite／返信生成＝3.8-flash（設定ファイルの task_models）', d.analyze.model === 'gemini-3.5-flash-lite' && d.plan.model === 'gemini-3.5-flash-lite' && d.generate.model === 'gemini-3.8-flash');
  rec('モデルごとの既定の設定：3.8-flash は、思考 low・出力上限4096。flash-lite は、思考を指定せず・2048', d.generate.thinkingLevel === 'low' && d.generate.maxOutputTokens === 4096 && d.analyze.thinkingLevel === '' && d.analyze.maxOutputTokens === 2048);
  const all = loadAiConfig({ ...base, GEMINI_MODEL: 'gemini-3.5-flash-lite' }, pricing).gemini.perTask;
  rec('GEMINI_MODEL を設定すると、全処理が、そのモデルになる', ['analyze', 'plan', 'generate'].every(k => all[k].model === 'gemini-3.5-flash-lite'));
  const mix = loadAiConfig({ ...base, GEMINI_MODEL: 'gemini-3.5-flash-lite', GEMINI_MODEL_GENERATE: 'gemini-3.8-flash', GEMINI_MODEL_ANALYZE: 'gemini-3.8-flash' }, pricing).gemini.perTask;
  rec('処理ごとの指定は、GEMINI_MODEL より優先される', mix.analyze.model === 'gemini-3.8-flash' && mix.plan.model === 'gemini-3.5-flash-lite' && mix.generate.model === 'gemini-3.8-flash');
  const ov = loadAiConfig({ ...base, GEMINI_THINKING_LEVEL: 'minimal', GEMINI_MAX_OUTPUT_TOKENS: '1000' }, pricing).gemini.perTask;
  rec('環境変数の思考レベル・出力上限は、モデルごとの既定より優先される', ov.generate.thinkingLevel === 'minimal' && ov.generate.maxOutputTokens === 1000 && ov.analyze.maxOutputTokens === 1000);
  const f = mockFetch([okResp(A_OK()), okResp(PLAN), okResp(REPLIES())]); const rc = mkRec();
  const r = await runReplyPipeline({ provider: createProvider(loadAiConfig(base, pricing), { fetchImpl: f, sleep }), ctx: CTX(), recorder: rc, scope: { store_id: 's1' } });
  rec('ルーティング：分析・方針は flash-lite、返信生成は 3.8-flash に、送られる', r.status === 'ok' && f.calls.map(c => c.body.model).join() === 'gemini-3.5-flash-lite,gemini-3.5-flash-lite,gemini-3.8-flash', f.calls.map(c => c.body.model).join());
  rec('呼び出しごとの設定：3.8-flash の呼び出しだけ、thinking_level=low・出力上限4096', f.calls[2].body.generation_config.thinking_level === 'low' && f.calls[2].body.generation_config.max_output_tokens === 4096 && !('thinking_level' in f.calls[0].body.generation_config) && f.calls[0].body.generation_config.max_output_tokens === 2048);
  const ev = r.usage_events; const lite = estimateCostUsd({ model: 'gemini-3.5-flash-lite', input_tokens: 100, output_tokens: 50, thought_tokens: 10 }, ev[0].at, pricing).usd, f38 = estimateCostUsd({ model: 'gemini-3.8-flash', input_tokens: 100, output_tokens: 50, thought_tokens: 10 }, ev[2].at, pricing).usd;
  rec('利用量：処理ごとに、使ったモデルが記録され、料金は、そのモデルの単価で推定される', ev.map(e => e.model).join() === 'gemini-3.5-flash-lite,gemini-3.5-flash-lite,gemini-3.8-flash' && ev[0].est_cost_usd === lite && ev[2].est_cost_usd === f38 && lite !== f38, JSON.stringify(ev.map(e => [e.model, e.est_cost_usd])));
  rec('provider.models が、処理ごとのモデルを返す（画面・記録用）', createProvider(loadAiConfig(base, pricing), { fetchImpl: f }).models.generate === 'gemini-3.8-flash'); }

console.log(`${res.filter(Boolean).length}/${res.length}`); process.exit(res.every(Boolean) ? 0 : 1);
