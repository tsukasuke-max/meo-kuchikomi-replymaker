// AI処理の入出力の型（構造化データ）。AIの出力は、必ず、ここで検証する（Geminiは、maxLength 等を強制しないため、サーバー側で再検査する）。
// 処理は、4つに分ける：①口コミ分析 ②返信方針の整理 ③返信文の生成 ④生成結果の品質検査（④は、AIを使わない規則の検査：quality_check.mjs）。
export const SENTIMENT = ['positive', 'neutral', 'negative', 'mixed'];
export const INTENT = ['praise', 'complaint', 'request', 'question', 'mixed', 'insufficient'];   // 既存の口コミ分析（analysis_v2）と同じ値
export const POLICY = ['praise_specific', 'praise_brief', 'brief', 'complaint', 'request', 'question', 'mixed'];
export const STYLE = ['specific', 'concise', 'voice'];

const S = (maxLength, description) => ({ type: 'string', maxLength, description });
const SA = (maxItems, maxLength) => ({ type: 'array', maxItems, items: { type: 'string', maxLength } });

// ① 口コミ分析の出力
export const ANALYSIS_SCHEMA = {
  type: 'object',
  properties: {
    sentiment: { type: 'string', enum: SENTIMENT },
    intent: { type: 'string', enum: INTENT, description: '口コミの主な意図' },
    policy: { type: 'string', enum: POLICY, description: '返信の方針（称賛・苦情・要望・質問・混在・情報が少ない）' },
    summary: S(200, '口コミの要点（個人名を含めない）'),
    topics: SA(8, 30), specifics: SA(8, 40), questions: SA(5, 100), requests: SA(5, 100), issues: SA(6, 30),
    cautious: { type: 'boolean', description: '評価が高くない／情報が少なく、称賛を前提にできない' },
    risk: {
      type: 'object',
      properties: {
        severe: { type: 'boolean', description: '健康被害・差別・法的な問題・脅し・個人への攻撃など、重大な内容を含む' },
        severe_reasons: SA(5, 60),
        fact_check_needed: { type: 'boolean', description: '店舗側の事実確認なしには、返信で触れられない内容（対応の経緯・原因・返金・従業員の言動など）を含む' },
        fact_check_reasons: SA(5, 60),
      },
      required: ['severe', 'severe_reasons', 'fact_check_needed', 'fact_check_reasons'],
    },
  },
  required: ['sentiment', 'intent', 'policy', 'summary', 'topics', 'specifics', 'questions', 'requests', 'issues', 'cautious', 'risk'],
};

// ② 返信方針の整理の出力
export const PLAN_SCHEMA = {
  type: 'object',
  properties: {
    stance: S(200, '返信の基本姿勢（例：感謝を伝え、ご指摘は受け止める）'),
    must_cover: SA(6, 80), must_avoid: SA(8, 80),
    needs_confirmation: SA(5, 100),
    length_hint: { type: 'string', enum: ['short', 'medium', 'long'] },
  },
  required: ['stance', 'must_cover', 'must_avoid', 'needs_confirmation', 'length_hint'],
};

// ③ 返信文の生成の出力（3案）
export const REPLIES_SCHEMA = {
  type: 'object',
  properties: {
    candidates: {
      type: 'array', minItems: 3, maxItems: 3,
      items: { type: 'object', properties: { style: { type: 'string', enum: STYLE }, body: { type: 'string', maxLength: 500 } }, required: ['style', 'body'] },
    },
  },
  required: ['candidates'],
};

// ---- 検証（JSON Schemaの、必要な範囲）----
export function validate(schema, value, at = '$') {
  const errs = [];
  const t = schema.type;
  const typeOk = t === 'object' ? (value && typeof value === 'object' && !Array.isArray(value)) : t === 'array' ? Array.isArray(value) : t === 'string' ? typeof value === 'string' : t === 'boolean' ? typeof value === 'boolean' : t === 'integer' ? Number.isInteger(value) : t === 'number' ? typeof value === 'number' : true;
  if (!typeOk) return [`${at}: 型が違います（${t}）`];
  if (schema.enum && !schema.enum.includes(value)) errs.push(`${at}: 許可されていない値`);
  if (t === 'string') { if (schema.maxLength != null && value.length > schema.maxLength) errs.push(`${at}: ${schema.maxLength}字を超えています`); if (schema.minLength != null && value.length < schema.minLength) errs.push(`${at}: 短すぎます`); }
  if (t === 'array') {
    if (schema.minItems != null && value.length < schema.minItems) errs.push(`${at}: ${schema.minItems}件以上が必要`);
    if (schema.maxItems != null && value.length > schema.maxItems) errs.push(`${at}: ${schema.maxItems}件までです`);
    if (schema.items) value.forEach((v, i) => errs.push(...validate(schema.items, v, `${at}[${i}]`)));
  }
  if (t === 'object') {
    for (const k of schema.required || []) if (!(k in value)) errs.push(`${at}.${k}: 必須項目がありません`);
    for (const [k, sub] of Object.entries(schema.properties || {})) if (k in value) errs.push(...validate(sub, value[k], `${at}.${k}`));
  }
  return errs;
}

// 返信3案の追加の検査：3つのスタイルが、1つずつ／本文が空でない
export function validateReplies(obj) {
  const errs = validate(REPLIES_SCHEMA, obj);
  if (!errs.length) {
    const styles = obj.candidates.map(c => c.style).sort().join(',');
    if (styles !== [...STYLE].sort().join(',')) errs.push('$.candidates: スタイルは、specific・concise・voice を1つずつ');
    obj.candidates.forEach((c, i) => { if (!c.body.trim()) errs.push(`$.candidates[${i}].body: 空です`); });
  }
  return errs;
}
