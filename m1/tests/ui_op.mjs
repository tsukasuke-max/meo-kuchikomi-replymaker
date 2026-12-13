// 運用担当者向けのホームと「次の口コミへ」（通常利用 /s/ の画面）の確認。jsdom。架空データ。専用のDB（m1_access_test）・専用ポート（8793）でサーバーを起動して行う。
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile, M1_HOME } from '../config.mjs';
const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8793, BASE = `http://127.0.0.1:${PORT}`;
const root = new URL('..', import.meta.url);
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const html = fs.readFileSync(new URL('web/index.html', root), 'utf8').replace(/<script[^>]*><\/script>/, '');
const appjs = fs.readFileSync(new URL('web/app.js', root), 'utf8');
const srv = spawn(process.execPath, ['server/server.mjs'], { cwd: root.pathname.replace(/^\//, ''), env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key` }, stdio: ['ignore', 'pipe', 'pipe'] });
let log = ''; srv.stdout.on('data', d => log += d); srv.stderr.on('data', d => log += d);
const wait = (ms) => new Promise(r => setTimeout(r, ms));
for (let i = 0; i < 30 && !log.includes('http://'); i++) await wait(200);
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const jar = () => ({ c: {}, set(r) { for (const x of r.headers.getSetCookie?.() || []) { const [k, v] = x.split(';')[0].split('='); this.c[k] = v; } }, get h() { return Object.entries(this.c).map(([k, v]) => `${k}=${v}`).join('; '); } });
async function call(j, m, p, b) { const r = await fetch(BASE + p, { method: m, redirect: 'manual', headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: j.h }, body: m === 'POST' ? JSON.stringify(b || {}) : undefined }); j.set(r); let x; const t = await r.text(); try { x = JSON.parse(t); } catch { x = t; } return { status: r.status, json: x }; }
async function login(n) { const j = jar(); await call(j, 'POST', '/api/login', { login: n, password: PW[n] }); return j; }
async function open(j, path, hash, act) {
  const dom = new JSDOM(html, { url: BASE + path, runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window; const errors = [];
  w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: j.h } }); w.addEventListener('error', (e) => errors.push(String(e.error || e.message)));
  w.location.hash = hash; w.eval(appjs); await wait(1000); if (act) await act(w); return { w, d: w.document, errors };
}
try {
  const adm = await login('admin'), ql = await login('ql1');
  const me = (await call(ql, 'GET', '/api/me')).json; const sA = me.stores.find(s => /ひだまり/.test(s.name));
  const acc = (await call(adm, 'GET', '/api/admin/access')).json; const op = acc.operators[0];
  const u = (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: '画面試験' })).json;
  const cd = (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: op.staff_id, days: 30, reason: '画面試験' })).json;
  const dev = jar(); await call(dev, 'GET', u.path); await call(dev, 'POST', '/api/code-entry', { code: cd.code });
  // 新しい口コミを2件（通常利用で登録）→ 品質責任者が1件を通常に確定
  const r1 = (await call(dev, 'POST', '/api/reviews', { store_id: sA.id, star: 5, body: '次の口コミの試験その1です。接客が丁寧でした。' })).json.id;
  const r2 = (await call(dev, 'POST', '/api/reviews', { store_id: sA.id, star: 4, body: '次の口コミの試験その2です。パスタが美味しかったです。' })).json.id;
  for (const r of [r1, r2]) { const det = (await call(ql, 'GET', '/api/reviews/' + r)).json; await call(ql, 'POST', `/api/reviews/${r}/confirm-normal`, { revision_id: det.revisions[0].id }); }

  // ① ホーム（通常利用）
  const h = await open(dev, '/s/', '#/home');
  const t = h.d.querySelector('#main').textContent;
  rec('通常利用のホーム：口コミの入力欄が先頭にあり、「あなたの作業」が続く', !!h.d.querySelector('#nb') && /あなたの作業/.test(t) && t.indexOf('口コミを入力する') < t.indexOf('あなたの作業'), t.slice(0, 150));
  rec('通常利用のホーム：「次の口コミへ」がある', [...h.d.querySelectorAll('#main a.btn')].some(a => /次の口コミへ/.test(a.textContent) && /^#\/review\//.test(a.getAttribute('href'))));
  rec('通常利用に、メニューはない（画面は、ホームと口コミの詳細だけ）', h.d.querySelectorAll('#nav a').length === 0);
  rec('通常利用のホーム：他の店舗・別顧客の口コミがない', [...h.d.querySelectorAll('#main .item b')].every(b => /ひだまり/.test(b.textContent)));
  rec('通常利用のホーム：実行時エラーがない', h.errors.length === 0, h.errors[0]);
  // ② 返信案を作って提出 → 「次の口コミへ」
  await call(dev, 'POST', `/api/reviews/${r1}/generate`, {});
  const g = (await call(dev, 'GET', '/api/reviews/' + r1)).json; await call(dev, 'POST', '/api/drafts/select', { set_id: g.sets[0].id, idx: 1 });
  const dr = (await call(dev, 'GET', '/api/reviews/' + r1)).json.draft;
  const sub = await call(dev, 'POST', `/api/drafts/${dr.id}/submit`, { categories: [], severity: null, reason: '' });
  rec('提出できる（無修正）', sub.status === 200, JSON.stringify(sub.json));
  const v = await open(dev, '/s/', '#/review/' + r1, async (w) => { w.document.querySelector('[data-act=step][data-n="3"]')?.click(); await wait(900); });
  const tv = v.d.querySelector('#main').textContent;
  rec('提出後：「提出しました。品質責任者の承認を待っています」が出る', /提出しました。品質責任者の承認を待っています/.test(tv), tv.slice(0, 200));
  const nb = [...v.d.querySelectorAll('#main a.btn')].find(a => /次の口コミへ/.test(a.textContent));
  rec('提出後：「次の口コミへ」で、別の口コミへ進める（優先度の高い作業。いま開いている口コミではない）', !!nb && /^#\/review\//.test(nb.getAttribute('href')) && nb.getAttribute('href') !== '#/review/' + r1, nb?.getAttribute('href'));
  rec('詳細の上部にも、「次の口コミへ」がある', [...v.d.querySelectorAll('#main a.btn.sec')].some(a => /次の口コミへ/.test(a.textContent)));
  // ③ ホーム：提出した口コミは「承認待ち」に移る
  const h2 = await open(dev, '/s/', '#/home');
  const sections = [...h2.d.querySelectorAll('#main h2')].map(x => x.textContent.replace(/\s+/g, ' '));
  rec('提出後のホーム：承認待ちに1件以上', sections.some(x => /承認待ち/.test(x) && !/ 0件/.test(x)), sections.join('|'));
  // ④ 運用担当者は、ID・パスワードでログインできない（通常利用のみ）
  { const j = jar(); const r = await call(j, 'POST', '/api/login', { login: 'op1', password: PW.op1 }); rec('運用担当者は、ID・パスワードでログインできない', r.status === 403, JSON.stringify(r)); }
  // ⑤ 品質責任者の詳細：次の口コミ（承認待ち or 未分類）
  const q = await open(ql, '/', '#/review/' + r1);
  rec('品質責任者の詳細：実行時エラーがない', q.errors.length === 0, q.errors[0]);
} catch (e) { rec('試験の実行', false, e.stack); }
finally { srv.kill(); }
const ng = results.filter(x => !x).length; console.log(`運用担当者のホーム・次の口コミ：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
