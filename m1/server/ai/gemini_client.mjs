// Gemini Interactions API のクライアント（POST {baseUrl}/interactions）。仕様の出典：aistudio.google.com/docs（2026-12-14に確認）。
// ・構造化出力：response_format {type:'text', mime_type:'application/json', schema}　・利用量：usage.total_input_tokens / total_output_tokens / total_thought_tokens
// ・store=false を、常に送る（入力・出力を、Google側に保存させない。既定は、有料で55日保持）　・temperature は、確認できた項目にないため、送らない
// ・再試行：429（rate_limit_exceeded・too_many_requests）・500・503・409(aborted)・通信エラー・タイムアウトのみ。402・400・401・403・404・quota_exceeded は、再試行しない
// ・APIキーは、ヘッダーにだけ。エラー・ログに、キー・入力本文を含めない。
const RETRY_CODES = new Set(['rate_limit_exceeded', 'too_many_requests', 'service_unavailable', 'api_error', 'aborted']);
const RETRY_STATUS = new Set([429, 500, 503, 409]);
const NO_RETRY_CODES = new Set(['quota_exceeded', 'payment_required']);

export class AiError extends Error {
  constructor(message, { kind = 'api', status = null, code = null, retryable = false } = {}) { super(message); this.name = 'AiError'; this.kind = kind; this.status = status; this.code = code; this.retryable = retryable; }
}

// Geminiが強制しないキーワードは、送らない（検証は、サーバー側）
export function stripUnenforced(schema) {
  if (Array.isArray(schema)) return schema.map(stripUnenforced);
  if (schema && typeof schema === 'object') { const o = {}; for (const [k, v] of Object.entries(schema)) { if (['maxLength', 'minLength', 'uniqueItems'].includes(k)) continue; o[k] = stripUnenforced(v); } return o; }
  return schema;
}

const clean = (s, key) => String(s ?? '').replace(key ? new RegExp(key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'g') : /$^/, '[key]').slice(0, 200);

export function createGeminiClient({ apiKey, model, baseUrl, timeoutMs = 30000, maxRetries = 2, thinkingLevel = '', maxOutputTokens = 2048, fetchImpl = globalThis.fetch, sleep = (ms) => new Promise(r => setTimeout(r, ms)), apiRevision = '' }) {
  if (!apiKey) throw new AiError('APIキーが未設定です', { kind: 'config' });
  async function once(body) {
    const ctl = new AbortController(); const timer = setTimeout(() => ctl.abort(), timeoutMs);
    try {
      const headers = { 'Content-Type': 'application/json', 'x-goog-api-key': apiKey }; if (apiRevision) headers['Api-Revision'] = apiRevision;
      const res = await fetchImpl(`${baseUrl}/interactions`, { method: 'POST', headers, body: JSON.stringify(body), signal: ctl.signal });
      const text = await res.text(); let data = null; try { data = JSON.parse(text); } catch { /* 本文が、JSONでない */ }
      if (!res.ok) {
        const code = data?.error?.code || null;
        throw new AiError(`Gemini API エラー（HTTP ${res.status}${code ? ' ' + code : ''}）：${clean(data?.error?.message, apiKey)}`, { kind: 'api', status: res.status, code, retryable: !NO_RETRY_CODES.has(code) && (RETRY_CODES.has(code) || RETRY_STATUS.has(res.status)) });
      }
      if (!data) throw new AiError('Gemini API の応答が、JSONではありません', { kind: 'bad_response' });
      return data;
    } catch (e) {
      if (e instanceof AiError) throw e;
      if (e?.name === 'AbortError') throw new AiError(`Gemini API がタイムアウトしました（${timeoutMs}ms）`, { kind: 'timeout', retryable: true });
      throw new AiError(`Gemini API に接続できません：${clean(e?.message, apiKey)}`, { kind: 'network', retryable: true });
    } finally { clearTimeout(timer); }
  }
  return {
    model,
    // 1回の処理：{ system, input, schema } → { text, usage, calls, retries, errors }。失敗は、AiError（calls・retries・errors を持つ）
    async interact({ system, input, schema }) {
      const body = { model, input, store: false, generation_config: { max_output_tokens: maxOutputTokens, ...(thinkingLevel ? { thinking_level: thinkingLevel } : {}) } };
      if (system) body.system_instruction = system;
      if (schema) body.response_format = { type: 'text', mime_type: 'application/json', schema: stripUnenforced(schema) };
      let calls = 0, errors = 0, last = null;
      for (let attempt = 0; attempt <= maxRetries; attempt++) {
        calls++;
        try {
          const data = await once(body);
          if (data.status && data.status !== 'completed') throw new AiError(`Gemini API の処理が完了しませんでした（status=${data.status}）`, { kind: 'incomplete', retryable: false });
          const text = (data.steps || []).filter(s => s.type === 'model_output').flatMap(s => s.content || []).filter(p => p.type === 'text').map(p => p.text).join('');
          if (!text) throw new AiError('Gemini API の応答に、出力がありません', { kind: 'empty', retryable: false });
          const u = data.usage || {};
          return { text, calls, retries: calls - 1, errors, usage: { input_tokens: u.total_input_tokens || 0, output_tokens: u.total_output_tokens || 0, thought_tokens: u.total_thought_tokens || 0, total_tokens: u.total_tokens || 0 } };
        } catch (e) {
          last = e; errors++;
          if (!(e instanceof AiError) || !e.retryable || attempt === maxRetries) break;
          await sleep(Math.min(8000, 500 * 2 ** attempt));   // 指数バックオフ
        }
      }
      last.calls = calls; last.retries = calls - 1; last.errors = errors; throw last;
    },
  };
}
