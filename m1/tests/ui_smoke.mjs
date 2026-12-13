// 【前提】試験対象のサーバーを、M1_ALLOW_OPERATOR_LOGIN=1 で起動する（運用担当者のアカウントでの画面を確認するため。通常の設定では、運用担当者はログインできない）。
// 画面の表示確認（jsdom）：各役割で、各画面を描画し、実行時エラー・未定義の表示がないことを確認する。ブラウザでの目視確認ではない。
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile } from '../config.mjs';
const BASE = process.env.M1_BASE || 'http://127.0.0.1:8787';
const html = fs.readFileSync(new URL('../web/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/, '');
const appjs = fs.readFileSync(new URL('../web/app.js', import.meta.url), 'utf8');
const PW = JSON.parse(fs.readFileSync(accountsFile(process.env.M1_DB || 'm1_proto'), 'utf8'));
const results = [];
async function session(login) {
  const r = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login, password: PW[login] }) });
  return r.headers.get('set-cookie').split(';')[0];
}
async function open(cookie, hash) {
  const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window; const errors = [];
  w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookie } });
  w.addEventListener('error', (e) => errors.push(String(e.error || e.message)));
  w.location.hash = hash;
  w.eval(appjs);
  await new Promise(r => setTimeout(r, 700));
  return { w, errors, main: w.document.querySelector('#main').innerHTML, text: w.document.querySelector('#main').textContent };
}
const rec = (name, ok, detail = '') => { results.push({ name, ok }); console.log((ok ? '合格 ' : '不合格 ') + name + (ok ? '' : ' :: ' + detail)); };
const cookies = {}; for (const l of ['admin', 'ql1', 'ql2', 'op1', 'op2', 'qlb', 'opb']) cookies[l] = await session(l);
const bad = (s) => /undefined|\[object|NaN|null</.test(s);
for (const [login, pages] of [['ql1', ['#/home', '#/reply', '#/qc', '#/settings', '#/reviews', '#/new', '#/learning', '#/store']], ['op1', ['#/home', '#/reply', '#/qc', '#/settings', '#/reviews', '#/new', '#/learning', '#/store']], ['admin', ['#/home', '#/learning']], ['opb', ['#/home', '#/reviews']]]) {
  for (const p of pages) { const r = await open(cookies[login], p); rec(`${login} ${p}：描画（エラーなし・未定義の表示なし）`, !r.errors.length && r.main.length > 200 && !bad(r.main) && !r.main.includes('role="alert"'), (r.errors[0] || r.text.slice(0, 120))); }
}
// 口コミ詳細（全件×3ステップ）
const list = await (await fetch(BASE + '/api/reviews', { headers: { Cookie: cookies.ql1 } })).json();
let n = 0;
for (const r of list) for (const st of [1, 2, 3]) {
  const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window; const errors = [];
  w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookies.ql1 } }); w.addEventListener('error', (e) => errors.push(String(e.error || e.message)));
  w.location.hash = '#/review/' + r.id; w.eval(appjs); await new Promise(x => setTimeout(x, 250));
  w.document.querySelector(`[data-act=step][data-n="${st}"]`)?.click(); await new Promise(x => setTimeout(x, 500));
  const m = w.document.querySelector('#main'); n++;
  const ok = !errors.length && !m.querySelector('[role=alert].hold:only-child') && !bad(m.innerHTML) && m.innerHTML.length > 300;
  if (!ok) rec(`ql1 口コミ ${r.id.slice(0, 8)} ステップ${st}`, false, errors[0] || m.textContent.slice(0, 150));
}
rec(`ql1：口コミ詳細 ${n}画面（全口コミ×3ステップ）を描画（エラーなし）`, !results.some(x => !x.ok && x.name.startsWith('ql1 口コミ')));
const failed = results.filter(x => !x.ok).length; console.log(`画面の表示確認：合格 ${results.filter(x => x.ok).length}／不合格 ${failed}`); process.exit(failed ? 1 : 0);
