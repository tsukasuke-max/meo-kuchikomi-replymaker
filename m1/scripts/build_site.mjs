// 静的サイト（site/）の、生成物を作る：①M1の返信生成のモジュールを、ブラウザ用にコピー ②DBの保留規則（重大案件の語・事実確認の語）を、書き出す ③PHP中継（api/gemini.php）が使う、AIへの指示・出力の形・モデルの設定（api/tasks.json）
//   使い方：node scripts/build_site.mjs [--check]   （--check：生成物が、最新かだけを確認し、違えば、終了コード1。DBへの接続は、保留規則の確認に、使う）
//   コピー元の変更が、サイトに、反映されないことを、防ぐ（M1の規則・品質検査・指示を、そのまま、ブラウザで使う）。
import fs from 'node:fs';
import crypto from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
import { loadAiConfig, loadPricing } from '../server/ai/config.mjs';
import { SYSTEM_ANALYZE, SYSTEM_PLAN, SYSTEM_GENERATE } from '../server/ai/prompts.mjs';
import { ANALYSIS_SCHEMA, PLAN_SCHEMA, REPLIES_SCHEMA } from '../server/ai/schemas.mjs';
import { stripUnenforced } from '../server/ai/gemini_client.mjs';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..'), OUT = path.join(M1, 'site');
const CHECK = process.argv.includes('--check');
const stale = [];
function put(file, content) {
  const f = path.join(OUT, file); const buf = Buffer.isBuffer(content) ? content : Buffer.from(content, 'utf8');
  const cur = fs.existsSync(f) ? fs.readFileSync(f) : null;
  const unv = (b) => Buffer.from(b.toString('utf8').replace(/\?v=[0-9a-f]{10}/g, ''), 'utf8');   // 版の印（④）は、除いて、比べる
  if (cur && Buffer.compare(unv(cur), unv(buf)) === 0) return;
  if (CHECK) { stale.push(file); return; }
  fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, buf);
}
// ① ブラウザで使う、M1のモジュール（そのまま、コピー）
const COPY = ['analysis_v2.mjs', 'generator_v2.mjs', 'quality_check.mjs', 'rating_only.mjs', 'ai/gemini_client.mjs', 'ai/providers.mjs', 'ai/schemas.mjs', 'ai/prompts.mjs', 'ai/pipeline.mjs', 'ai/usage.mjs'];
// サーバー（Xserver）が、.mjs を、500にするため、サイトでは、拡張子を .js にする（import の指定も、書き換える）
const toJs = (code) => code.replace(/(from\s+'[^']+)\.mjs'/g, "$1.js'").replace(/(import\('[^']+)\.mjs'\)/g, "$1.js')");
for (const f of COPY) put('js/m1/' + f.replace(/\.mjs$/, '.js'), Buffer.from(toJs(fs.readFileSync(path.join(M1, 'server', f), 'utf8')), 'utf8'));
// ② DBの保留規則
const c = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: process.env.M1_DB || 'm1_proto' }); await c.connect();
const sev = (await c.query('select code, keyword from severe_rules order by code, keyword')).rows, fw = (await c.query('select keyword from fact_check_words order by keyword')).rows.map(r => r.keyword); await c.end();
put('js/m1/rules_data.js', `// 自動生成（scripts/build_site.mjs）。DBの保留規則（重大案件の語・事実確認の語）。手で、直さない。\nexport const SEVERE_RULES = ${JSON.stringify(sev)};\nexport const FACT_CHECK_WORDS = ${JSON.stringify(fw)};\n`);
// ③ モデル・指示・形
const cfg = loadAiConfig({ AI_PROVIDER: 'gemini', GEMINI_API_KEY: 'build-only' }, loadPricing());
const pt = cfg.gemini.perTask;
const tasks = Object.fromEntries([['analyze', SYSTEM_ANALYZE, ANALYSIS_SCHEMA], ['plan', SYSTEM_PLAN, PLAN_SCHEMA], ['generate', SYSTEM_GENERATE, REPLIES_SCHEMA]].map(([t, sys, sc]) => [t, { system: sys, schema: stripUnenforced(sc), model: pt[t].model, thinking_level: pt[t].thinkingLevel, max_output_tokens: pt[t].maxOutputTokens }]));
put('api/tasks.json', JSON.stringify({ _note: '自動生成（scripts/build_site.mjs）。手で、直さない。AIへの指示・出力の形・モデルは、サーバー側で固定する（ブラウザからは、変えられない）', base_url: cfg.gemini.baseUrl, tasks }, null, 1));
put('js/m1/models.js', `// 自動生成（scripts/build_site.mjs）。画面の表示用（モデル名）。\nexport const MODELS = ${JSON.stringify(Object.fromEntries(Object.entries(pt).map(([t, v]) => [t, v.model])))};\nexport const SYSTEM_TEXTS = ${JSON.stringify({ analyze: SYSTEM_ANALYZE, plan: SYSTEM_PLAN, generate: SYSTEM_GENERATE })};\n`);
// ④ キャッシュ対策：画面のプログラム・CSSを読み込む指定に、内容から作った版（?v=…）を付ける。内容が変わると、版が変わり、古い物が、キャッシュから、出なくなる
//    （Xserverのキャッシュ・ブラウザが、更新前の app.js などを、返し続けて、新しい画面が、出ないことが、あったため）
{
  const walk = (dir, base = '') => fs.readdirSync(dir, { withFileTypes: true }).flatMap(e => e.isDirectory() ? walk(path.join(dir, e.name), base + e.name + '/') : [base + e.name]);
  const unv = (t) => t.replace(/\?v=[0-9a-f]{10}/g, '');
  const jsFiles = walk(path.join(OUT, 'js')).map(x => 'js/' + x).sort();
  const hash = crypto.createHash('sha256');
  for (const r of [...jsFiles, 'css/styles.css']) hash.update(r + '\0' + unv(fs.readFileSync(path.join(OUT, r), 'utf8')) + '\0');
  const V = hash.digest('hex').slice(0, 10);
  const stampJs = (t) => t.replace(/(from\s+'\.{1,2}\/[^'?]+\.js)(\?v=[0-9a-f]{10})?'/g, `$1?v=${V}'`).replace(/(import\('\.{1,2}\/[^'?]+\.js)(\?v=[0-9a-f]{10})?'\)/g, `$1?v=${V}')`);
  const stampHtml = (t) => t.replace(/(src="js\/[A-Za-z0-9_]+\.js)(\?v=[0-9a-f]{10})?"/g, `$1?v=${V}"`).replace(/(href="css\/styles\.css)(\?v=[0-9a-f]{10})?"/g, `$1?v=${V}"`);
  const targets = [...jsFiles.filter(r => r === 'js/real_generate.js' || r.startsWith('js/m1/')).map(r => [r, stampJs]), ['index.html', stampHtml]];
  for (const [r, fn] of targets) {
    const file = path.join(OUT, r); const cur = fs.readFileSync(file, 'utf8'); const next = fn(cur);
    if (next === cur) continue;
    if (CHECK) stale.push(r); else fs.writeFileSync(file, next);
  }
  if (!CHECK) console.log('版（キャッシュ対策）：' + V);
}
if (CHECK) { if (stale.length) { console.error('サイトの生成物が、古くなっています：' + stale.join(', ') + '\n  node scripts/build_site.mjs を実行してください'); process.exit(1); } console.log('サイトの生成物は、最新です'); }
else console.log('サイトの生成物を、更新しました（' + COPY.length + ' モジュール＋規則＋設定）');
