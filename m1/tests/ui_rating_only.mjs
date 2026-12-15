// 手入力の登録画面：コメントなし（星の評価のみ）。jsdom＋起動中のサーバー（既定 8787）。架空データのみ
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile } from '../config.mjs';
const BASE = process.env.M1_BASE || 'http://127.0.0.1:8787';
const html = fs.readFileSync(new URL('../web/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/, '');
const appjs = fs.readFileSync(new URL('../web/app.js', import.meta.url), 'utf8');
const PW = JSON.parse(fs.readFileSync(accountsFile(process.env.M1_DB || 'm1_proto'), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const r0 = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login: 'ql1', password: PW.ql1 }) });
const cookie = r0.headers.get('set-cookie').split(';')[0];
const api = async (p, m = 'GET', b) => { const r = await fetch(BASE + p, { method: m, headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: cookie }, body: b ? JSON.stringify(b) : undefined }); return { status: r.status, json: await r.json().catch(() => ({})) }; };
const me = (await api('/api/me')).json; const store = me.stores.find(s => /ひだまり/.test(s.name)) || me.stores[0];
// API：明示の指定がない空の本文は、受け付けない
const bad = await api('/api/reviews', 'POST', { store_id: store.id, star: 5, body: '' });
rec('本文が空で、コメントなしの指定もない登録は、拒否される', bad.status >= 400, JSON.stringify(bad));
for (const star of [5, 3, 1]) {
  const ok = await api('/api/reviews', 'POST', { store_id: store.id, star, body: '', rating_only: true });
  const d = ok.status === 200 ? (await api('/api/reviews/' + ok.json.id)).json : null;
  const cands = d?.draft || d?.sets;
  const sets = d?.sets || [];
  const bodies = sets.flatMap(s => (s.candidates || []).map(c => c.body));
  rec(`コメントなし（星${star}）：登録でき、判定は「通常」。返信案が、3つ、できる（100〜200字・コメントへの言及なし）`, ok.status === 200 && d.review.judgment === 'normal_reply' && bodies.length === 3 && bodies.every(b => b.length >= 100 && b.length <= 200 && !/コメント|評価のみ|[?？]/.test(b)), JSON.stringify({ st: ok.status, j: d?.review?.judgment, n: bodies.length, len: bodies.map(b => b.length) }).slice(0, 300));
}
// 画面
const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true });
const w = dom.window, d = w.document;
w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookie } });
w.location.hash = '#/reply'; w.eval(appjs); await wait(1800);
const cb = d.querySelector('#nro'), nb = d.querySelector('#nb');
rec('登録画面に、「コメントなし（星の評価のみ）」のチェックがある', !!cb && /コメントなし/.test(cb.closest('label').textContent));
cb.checked = true; cb.dispatchEvent(new w.Event('change', { bubbles: true })); await wait(100);
rec('チェックすると、本文の入力欄が、無効になり、説明が出る', nb.disabled === true && nb.required === false && d.querySelector('#nro-note').hidden === false);
d.querySelector('#nst').value = '4'; d.querySelector('form[data-form=new-review]').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(2500);
rec('画面から登録すると、口コミの詳細に移り、返信案が出る', /#\/review\//.test(w.location.hash) && /ご評価|評価をお寄せ/.test(d.querySelector('#main').textContent), w.location.hash);
const ng = results.filter(x => !x).length; console.log(`手入力・コメントなし：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
