// Googleの設定（OAuthクライアント）がない環境：「Google連携」のメニューを出さない／設定がある環境：出す（jsdom＋専用ポートのサーバー）
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile, M1_HOME } from '../config.mjs';
const DBN = process.env.M1_DB || 'm1_access_test';
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const html = fs.readFileSync(new URL('../web/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/, '');
const appjs = fs.readFileSync(new URL('../web/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
async function run(port, withGoogle) {
  const env = { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(port), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key`, GBP_SYNC_SCHEDULER: '0', GBP_POST_SCHEDULER: '0' };
  for (const k of ['GBP_OAUTH_CLIENT_ID', 'GBP_OAUTH_CLIENT_SECRET', 'GBP_OAUTH_REDIRECT_URI']) delete env[k];
  if (withGoogle) Object.assign(env, { GBP_OAUTH_CLIENT_ID: 'test-id', GBP_OAUTH_CLIENT_SECRET: 'test-secret', GBP_OAUTH_REDIRECT_URI: `http://127.0.0.1:${port}/oauth/google/callback` });
  const p = spawn(process.execPath, ['server/server.mjs'], { cwd: new URL('..', import.meta.url).pathname.replace(/^\//, ''), env }); let log = ''; p.stdout.on('data', d => log += d); p.stderr.on('data', d => log += d);
  for (let i = 0; i < 40 && !log.includes('http://'); i++) await wait(200);
  try {
    const BASE = `http://127.0.0.1:${port}`;
    const r0 = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login: 'ql1', password: PW.ql1 }) });
    const cookie = r0.headers.get('set-cookie').split(';')[0];
    const me = await (await fetch(BASE + '/api/me', { headers: { Cookie: cookie, 'X-M1': '1' } })).json();
    const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
    w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookie } }); w.location.hash = '#/home'; w.eval(appjs); await wait(1500);
    return { me, nav: [...w.document.querySelectorAll('#nav a')].map(a => a.textContent) };
  } finally { p.kill(); }
}
const off = await run(8809, false), on = await run(8810, true);
rec('Googleの設定がない環境：品質責任者に、「Google連携」のメニューが出ない（未検証の機能を、見せない）', off.me.gbp_configured === false && !off.nav.includes('Google連携') && off.nav.includes('店舗情報'), JSON.stringify(off.nav));
rec('Googleの設定がある環境：メニューが出る', on.me.gbp_configured === true && on.nav.includes('Google連携'), JSON.stringify(on.nav));
const ng = results.filter(x => !x).length; console.log(`Google連携のメニュー：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
