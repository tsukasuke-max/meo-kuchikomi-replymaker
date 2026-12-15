// Gemini 導入（第1段階）のサーバー統合の試験：サーバーを AI_PROVIDER=gemini で起動し、Geminiの代わりに、ローカルのモックサーバーに接続させる（外部API・課金なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8796／モック 8795）。node scripts/build_db.sh m1_access_test && node scripts/seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import { accountsFile, M1_HOME } from '../config.mjs';
const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8796, MOCK = 8795, BASE = `http://127.0.0.1:${PORT}`, KEY = 'MOCK-KEY-for-test-only';
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));

// ---- Gemini のモック（口コミの本文で、振る舞いを変える）----
const seen = [];
const resp = (obj, u = { total_input_tokens: 120, total_output_tokens: 60, total_thought_tokens: 5, total_tokens: 185 }) => JSON.stringify({ id: 'm', status: 'completed', steps: [{ type: 'model_output', content: [{ type: 'text', text: JSON.stringify(obj) }] }], usage: u });
const analysis = (o = {}) => ({ sentiment: 'positive', intent: 'praise', policy: 'praise_specific', summary: 'パスタへの称賛', topics: ['味・品質'], specifics: ['パスタ'], questions: [], requests: [], issues: [], cautious: false, risk: { severe: false, severe_reasons: [], fact_check_needed: false, fact_check_reasons: [] }, ...o });
const mock = http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    const body = JSON.parse(b); const inp = JSON.parse(body.input.split('\n\n【')[0]); seen.push({ headers: req.headers, body, inp });
    const text = inp.review.body;
    if (req.headers['x-goog-api-key'] !== KEY) { res.writeHead(401, { 'Content-Type': 'application/json' }); return res.end(JSON.stringify({ error: { code: 'authentication', message: 'bad key' } })); }
    if (text.includes('AIFAIL')) { res.writeHead(500, { 'Content-Type': 'application/json' }); return res.end(JSON.stringify({ error: { code: 'api_error', message: 'boom' } })); }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (inp.task === 'analyze') return res.end(resp(text.includes('一言') ? analysis({ intent: 'complaint', policy: 'complaint', risk: { severe: false, severe_reasons: [], fact_check_needed: true, fact_check_reasons: ['従業員の対応の経緯'] } }) : analysis()));
    if (inp.task === 'plan') return res.end(resp({ stance: '感謝を伝える', must_cover: ['パスタ'], must_avoid: ['問いかけ'], needs_confirmation: [], length_hint: 'medium' }));
    return res.end(resp({ candidates: [{ style: 'specific', body: 'パスタをお楽しみいただけたとのこと、嬉しく存じます。ご来店いただき、ありがとうございます。' }, { style: 'concise', body: 'パスタへのお言葉、ありがとうございます。' }, { style: 'voice', body: 'ありがとうございます。お言葉を頂戴し、大変嬉しく存じます。またのご来店をお待ちしております。' }] }));
  });
}).listen(MOCK, '127.0.0.1');

const srv = spawn(process.execPath, ['server/server.mjs'], { cwd: new URL('..', import.meta.url).pathname.replace(/^\//, ''), env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key`, AI_PROVIDER: 'gemini', GEMINI_API_KEY: KEY, GEMINI_BASE_URL: `http://127.0.0.1:${MOCK}/v1beta`, GEMINI_MAX_RETRIES: '1', GEMINI_MODEL: 'gemini-3.8-flash' } });
let log = ''; srv.stdout.on('data', d => log += d); srv.stderr.on('data', d => log += d);
for (let i = 0; i < 40 && !log.includes('http://'); i++) await wait(200);
class Jar { constructor() { this.c = {}; } set(r) { for (const x of r.headers.getSetCookie?.() || []) { const [kv] = x.split(';'); const [k, v] = kv.split('='); this.c[k] = v; } } get h() { return Object.entries(this.c).map(([k, v]) => `${k}=${v}`).join('; '); } }
async function call(jar, method, path, body) { const r = await fetch(BASE + path, { method, headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: jar.h }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined }); jar.set(r); const t = await r.text(); let j; try { j = JSON.parse(t); } catch { j = t; } return { status: r.status, json: j }; }
const login = async (n) => { const j = new Jar(); const r = await call(j, 'POST', '/api/login', { login: n, password: PW[n] }); if (r.status !== 200) throw new Error('login ' + n + ' ' + r.status); return j; };
try {
  rec('サーバーが、AI_PROVIDER=gemini で起動し、起動表示に、APIキーの値が出ない', log.includes('http://') && !log.includes(KEY), log.slice(0, 200));
  const ql = await login('ql1'), adm = await login('admin');
  const me = (await call(ql, 'GET', '/api/me')).json; const store = me.stores.find(s => /ひだまり/.test(s.name));
  const reg = (body, star = 5) => call(ql, 'POST', '/api/reviews', { store_id: store.id, star, body });
  // 1) 通常
  const r1 = await reg('ランチのパスタがとても美味しかったです。スタッフの方も親切でした。');
  rec('通常の口コミ：登録すると、Geminiで、返信案3つが、自動生成される', r1.status === 200 && r1.json.generated?.set_id && r1.json.generated.ai?.provider === 'gemini' && r1.json.generated.ai.model === 'gemini-3.8-flash', JSON.stringify(r1.json).slice(0, 300));
  const d1 = (await call(ql, 'GET', '/api/reviews/' + r1.json.id)).json;
  rec('生成された3案が、記録される（生成器の版は、gemini:モデル名）', d1.sets?.[0]?.candidates?.length === 3 && /gemini:gemini-3.8-flash/.test(JSON.stringify(d1.sets[0])), JSON.stringify(d1.sets?.[0]).slice(0, 200));
  rec('モックへの要求：APIキーは、ヘッダー・store=false・投稿者名等は、送らない', seen.length >= 3 && seen.every(s => s.headers['x-goog-api-key'] === KEY && s.body.store === false && !JSON.stringify(s.body).match(/reviewer|displayName|store_id|client_id/)), JSON.stringify(seen[0]?.body).slice(0, 200));
  // 2) AIが、事実確認を要すると判定 → 保留（規則では通常）
  const r2 = await reg('接客について一言あります。また来ます。', 4);
  const d2 = (await call(ql, 'GET', '/api/reviews/' + r2.json.id)).json;
  rec('AIが事実確認を要すると判定した口コミは、保留（品質責任者の確認待ち）になり、返信案は作られない', d2.review.judgment === 'quality_review' && /ai_flag:fact_check/.test(d2.review.reason_code || '') && !(d2.sets || []).length, JSON.stringify([d2.review.judgment, d2.review.reason_code, d2.sets?.length]));
  // 3) AIの失敗：登録は残り、手動の生成は、502
  const r3 = await reg('AIFAIL ランチのパスタが美味しかったです。');
  rec('AIが失敗しても、口コミの登録は、残る（返信案は、なし）', r3.status === 200 && r3.json.id && !r3.json.generated, JSON.stringify(r3.json).slice(0, 200));
  const g3 = await call(ql, 'POST', `/api/reviews/${r3.json.id}/generate`, {});
  rec('AIの失敗は、再生成の操作で、502（原因の種類を表示。キー・入力は、出さない）', g3.status === 502 && /AIの処理に失敗/.test(g3.json.error || '') && !JSON.stringify(g3.json).includes(KEY), JSON.stringify(g3));
  // 4) 利用量
  const u = await call(adm, 'GET', '/api/admin/ai-usage');
  const row = (u.json.rows || [])[0];
  rec('利用量：店舗別・月別の、呼び出し・トークン・推定料金・再試行・エラーが、集計される', u.status === 200 && u.json.config.provider === 'gemini' && u.json.config.api_key_set === true && row && row.input_tokens > 0 && row.est_cost_usd > 0 && row.errors >= 2 && row.retries >= 1 && row.calls >= 7 && !JSON.stringify(u.json).includes(KEY), JSON.stringify(u.json).slice(0, 300));
  rec('利用量の画面用API：品質責任者も、見られる', (await call(ql, 'GET', '/api/admin/ai-usage')).status === 200);
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.kill(); mock.close(); }
const ng = results.filter(x => !x).length; console.log(`AI（Gemini・モック）のサーバー統合：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
