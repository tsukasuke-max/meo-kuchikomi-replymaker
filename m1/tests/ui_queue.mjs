// 運用担当者向けのホームと「次の口コミへ」（通常利用 /s/ の画面）の確認。jsdom。架空データ。専用のDB（m1_access_test）・専用ポート（8793）でサーバーを起動して行う。
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile, M1_HOME } from '../config.mjs';
const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8794, BASE = `http://127.0.0.1:${PORT}`;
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
  const adm = await login('admin'), ql = await login('ql1'), ql2 = await login('ql2');
  const me = (await call(ql, 'GET', '/api/me')).json; const sA = me.stores.find(s => /ひだまり/.test(s.name));
  const acc = (await call(adm, 'GET', '/api/admin/access')).json; const op = acc.operators[0];
  const u = (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: '連続承認の試験' })).json;
  const cd = (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: op.staff_id, days: 30, reason: '連続承認の試験' })).json;
  const dev = jar(); await call(dev, 'GET', u.path); await call(dev, 'POST', '/api/code-entry', { code: cd.code });
  const ids = [];
  for (const [i, b] of ['連続承認の試験Aです。接客が丁寧で、料理も美味しかったです。', '連続承認の試験Bです。パスタが美味しかったです。', '連続承認の試験Cです。雰囲気が良かったです。'].entries()) {
    const id = (await call(dev, 'POST', '/api/reviews', { store_id: sA.id, star: 5, body: b })).json.id; ids.push(id);
    const det = (await call(ql, 'GET', '/api/reviews/' + id)).json; await call(ql, 'POST', `/api/reviews/${id}/confirm-normal`, { revision_id: det.revisions[0].id });
    await call(dev, 'POST', `/api/reviews/${id}/generate`, {}); const g = (await call(dev, 'GET', '/api/reviews/' + id)).json;
    await call(dev, 'POST', '/api/drafts/select', { set_id: g.sets[0].id, idx: 1 });
    const dr = (await call(dev, 'GET', '/api/reviews/' + id)).json.draft;
    if (i === 0) { await call(dev, 'POST', `/api/drafts/${dr.id}/edit`, { body: dr.versions.at(-1).body.replace(/^[^。]+。/, '') }); await call(dev, 'POST', `/api/drafts/${dr.id}/submit`, { categories: ['EC-5'], severity: 'minor', reason: '冒頭の定型文を省いた' }); }
    else await call(dev, 'POST', `/api/drafts/${dr.id}/submit`, { categories: [], severity: null, reason: '' });
  }
  const state = async () => { const o = {}; for (const id of ids) o[id] = (await call(ql2, 'GET', '/api/reviews/' + id)).json.draft.status; return o; };
  rec('準備：3件とも、承認待ち', Object.values(await state()).every(x => x === 'awaiting_approval'));
  // ホーム → 連続処理を始める
  const h = await open(ql2, '/', '#/home');
  const qs = h.d.querySelector('[data-act=queue-start]');
  rec('品質責任者のホーム：「承認待ちを順に確認する」がある', !!qs && /3件/.test(qs.textContent), h.d.querySelector('#main').textContent.slice(0, 100));
  qs.click(); await wait(1500);
  const w = h.w, d = h.d; const first = w.location.hash.split('/')[2];
  rec('連続処理を始めると、承認待ちの1件目の詳細（③）が開く', ids.includes(first) && /承認の連続処理/.test(d.querySelector('#main').textContent), w.location.hash);
  rec('「承認の連続処理」：残り件数が出る', /残り2件/.test(d.querySelector('#main').textContent), d.querySelector('#main').textContent.slice(0, 160));
  rec('承認の判断材料：元の口コミ・AI案との差分が、同じ画面にある', /承認の判断材料/.test(d.querySelector('#main').textContent) && /元の口コミ/.test(d.querySelector('#main').textContent) && /AI案/.test(d.querySelector('#main').textContent));
  // 1件目をスキップ → 2件目
  d.querySelector('[data-act=queue-skip]').click(); await wait(1500);
  const second = w.location.hash.split('/')[2];
  rec('スキップすると、別の口コミ（2件目）へ進む', ids.includes(second) && second !== first, w.location.hash);
  // 2件目を承認 → 自動で3件目
  d.querySelector('[data-act=approve]').click(); await wait(2000);
  const third = w.location.hash.split('/')[2];
  rec('承認すると、自動で次の口コミ（3件目）へ進む', ids.includes(third) && third !== first && third !== second, w.location.hash);
  // 3件目を差し戻す（理由必須）→ 残りはスキップしたものだけ → 品質確認へ
  d.querySelector('input[name=rc][value="EC-4"]').checked = true; d.querySelector('#rj').value = '連続承認の試験：差し戻し'; d.querySelector('[data-act=reject]').click(); await wait(2000);
  rec('最後まで終えると、品質確認へ戻る（スキップしたものは、その回では戻らない）', /#\/qc/.test(w.location.hash) && /承認待ち/.test(d.querySelector('#main').textContent), w.location.hash);
  const st = await state();
  rec('結果：承認1・差し戻し1・スキップした1件は承認待ちのまま', st[second] === 'approved' && st[third] === 'needs_fix' && st[first] === 'awaiting_approval', JSON.stringify(st));
  rec('実行時エラーがない', h.errors.length === 0, h.errors[0]);
  // 自分が作成した返信は、連続処理の対象外（自己承認の禁止）：運用担当者側のQL（ql1が作成者の場合）は、既存の試験で確認済み
} catch (e) { rec('試験の実行', false, e.stack); }
finally { srv.kill(); }
const ng = results.filter(x => !x).length; console.log(`承認の連続処理：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
