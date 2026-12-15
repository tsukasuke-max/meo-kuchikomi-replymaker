// AIの設定（環境変数と、config/ai_models.json）。モデル名・料金は、コードに固定しない。APIキーは、サーバー側だけ（画面・ログ・DBには出さない）。
//   AI_PROVIDER          local-stub（既定。外部に接続しない現行の雛形）｜gemini
//   GEMINI_API_KEY       Gemini APIキー（サーバー側のみ。リポジトリに入れない）
//   GEMINI_API_KEY_FILE  APIキーを書いたファイル（既定：<M1_HOME>/gemini_api_key.txt があれば、それを使う。環境変数が、優先）
//   GEMINI_API_REVISION  Api-Revision ヘッダー（任意。未設定なら、送らない）
//   GEMINI_MODEL         全処理に使うモデルID（未設定なら、処理ごとの既定）
//   GEMINI_MODEL_ANALYZE / GEMINI_MODEL_PLAN / GEMINI_MODEL_GENERATE  処理ごとのモデルID（口コミ分析／返信方針／返信生成）。優先順：処理ごとの指定 → GEMINI_MODEL → config/ai_models.json の task_models → default_model
//   GEMINI_BASE_URL      既定：https://generativelanguage.googleapis.com/v1beta
//   GEMINI_TIMEOUT_MS    1回の呼び出しの上限（既定 30000）
//   GEMINI_MAX_RETRIES   再試行の回数（既定 2。429・500・503・通信エラー・タイムアウトのみ）
//   GEMINI_THINKING_LEVEL  minimal｜low｜medium｜high（未設定なら、モデルごとの既定（ai_models.json）。それもなければ、送らない）
//   GEMINI_MAX_OUTPUT_TOKENS  未設定なら、モデルごとの既定（ai_models.json）、なければ 2048（思考トークンを含む）
//   AI_MODELS_FILE       モデル・料金の設定ファイル（既定：m1/config/ai_models.json）
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { M1_HOME } from '../../config.mjs';
const here = path.dirname(fileURLToPath(import.meta.url));

export function loadPricing(file) {
  const f = file || process.env.AI_MODELS_FILE || path.join(here, '..', '..', 'config', 'ai_models.json');
  return JSON.parse(fs.readFileSync(f, 'utf8'));
}

// APIキー：環境変数 → キーのファイル（リポジトリの外）。値は、返すだけで、表示・ログには、出さない
export function readApiKey(env = process.env) {
  if (env.GEMINI_API_KEY) return env.GEMINI_API_KEY.trim();
  const f = env.GEMINI_API_KEY_FILE || path.join(M1_HOME, 'gemini_api_key.txt');
  try { return fs.readFileSync(f, 'utf8').trim(); } catch { return ''; }
}

const TASKS = ['analyze', 'plan', 'generate'];
export { TASKS };
export function loadAiConfig(env = process.env, pricing = loadPricing(env.AI_MODELS_FILE)) {
  const provider = (env.AI_PROVIDER || 'local-stub').trim();
  if (!['local-stub', 'gemini'].includes(provider)) throw new Error(`AI_PROVIDER が不正です：${provider}（local-stub または gemini）`);
  // 処理ごとのモデルと設定（モデルごとの既定は、ai_models.json）
  const tm = pricing.task_models || {}; const perTask = {};
  for (const t of TASKS) {
    const model = env[`GEMINI_MODEL_${t.toUpperCase()}`] || env.GEMINI_MODEL || tm[t] || pricing.default_model;
    const ms = pricing.models?.[model] || {};
    perTask[t] = { model, thinkingLevel: env.GEMINI_THINKING_LEVEL || ms.thinking_level || '', maxOutputTokens: Number(env.GEMINI_MAX_OUTPUT_TOKENS || ms.max_output_tokens || 2048) };
  }
  const cfg = {
    provider, pricing,
    gemini: {
      apiKey: readApiKey(env),
      apiRevision: env.GEMINI_API_REVISION || '',
      model: perTask.generate.model, perTask,   // model は、返信生成のモデル（互換のため）
      baseUrl: (env.GEMINI_BASE_URL || 'https://generativelanguage.googleapis.com/v1beta').replace(/\/$/, ''),
      timeoutMs: Number(env.GEMINI_TIMEOUT_MS || 30000),
      maxRetries: Number(env.GEMINI_MAX_RETRIES ?? 2),
      thinkingLevel: env.GEMINI_THINKING_LEVEL || '',
      maxOutputTokens: Number(env.GEMINI_MAX_OUTPUT_TOKENS || 2048),
    },
  };
  if (provider === 'gemini' && !cfg.gemini.apiKey) throw new Error('AI_PROVIDER=gemini には、APIキー（GEMINI_API_KEY の環境変数、または、<M1_HOME>/gemini_api_key.txt）が必要です');
  return cfg;
}

// 秘密情報を、ログ・画面に出さない形（キーは、有無だけ）
export const describeConfig = (cfg) => ({ provider: cfg.provider, model: cfg.provider === 'gemini' ? cfg.gemini.model : null, models: cfg.provider === 'gemini' ? Object.fromEntries(TASKS.map(t => [t, cfg.gemini.perTask[t].model])) : null, api_key_set: !!cfg.gemini.apiKey, timeout_ms: cfg.gemini.timeoutMs, max_retries: cfg.gemini.maxRetries });
