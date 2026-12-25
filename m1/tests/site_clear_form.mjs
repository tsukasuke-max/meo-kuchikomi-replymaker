// 「入力を消す」ボタン：口コミ・星・返信案を、一度に消す／元に戻す。jsdom。架空のデータのみ
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const appjs = fs.readFileSync(new URL('../site/js/sync.js', import.meta.url), 'utf8') + '\n' + fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const KEY = 'meo-reply-maker.v1';
async function boot(hash = '#/reply', history = []) {
  const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
  w.fetch = async (u) => { if (String(u).includes('auth.php')) return { status: 200, json: async () => ({ ok: true, user: 'tester' }) }; throw new Error('offline'); };
  w.localStorage.setItem(KEY, JSON.stringify({ user: null, currentStoreId: 's1', stores: [{ id: 's1', name: '店1', intro: '紹介', kwArea: [], kwMeo: [], sign: '', mood: 0, createdAt: 1, updatedAt: 1 }], history, deleted: {}, histDeleted: {}, examples: [], exDeleted: {} }));
  w.localStorage.setItem('meo-reply-maker.user', 'tester');
  let n = 0; w.generateReplies = async () => { n++; return [{ tag: 'A', title: '個別', text: '返信A' + n, recommended: true, warn: '' }, { tag: 'B', title: '簡潔', text: '返信B' + n, recommended: false, warn: '' }, { tag: 'C', title: '店舗', text: '返信C' + n, recommended: false, warn: '' }]; };
  w.location.hash = hash; w.eval(appjs); await wait(500);
  return { w, d: w.document, st: () => JSON.parse(w.localStorage.getItem(KEY)) };
}
const gen = async ({ w, d }) => { if (!d.querySelector('#stars .star.on')) d.querySelector('#stars .star[data-n="5"]').click(); d.querySelector('#review').value = '美味しかったです。'; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true })); d.querySelector('#gen-btn').click(); await wait(300); };
const c = await boot(); const d = c.d, win = c.w; await gen(c);
const rv = () => d.querySelector('#review');
rec('作成後：口コミ・星・返信案が、ある', rv().value !== '' && !!d.querySelector('#stars .star.on') && d.querySelectorAll('.reply').length === 3);
d.querySelector('[data-action=clear-form]').click(); await wait(100);
rec('「入力を消す」：口コミが空、星が未選択、返信案が消える', rv().value === '' && !d.querySelector('#stars .star.on') && d.querySelectorAll('.reply').length === 0 && /星を選んでください/.test(d.querySelector('#rating-hint').textContent));
rec('エラー表示は出ない。「元に戻す」が出る', d.querySelector('#review-err').hidden && d.querySelector('#rating-err').hidden && !!d.querySelector('#toast-act'));
d.querySelector('#toast-act').click(); await wait(100);
rec('「元に戻す」：口コミ・星・返信案が、戻る', rv().value === '美味しかったです。' && !!d.querySelector('#stars .star.on') && d.querySelectorAll('.reply').length === 3);
d.querySelector('[data-action=clear-form]').click(); await wait(50);
rv().value = '2件目'; rv().dispatchEvent(new win.Event('input', { bubbles: true }));
d.querySelector('#stars .star[data-n="4"]').click(); d.querySelector('#gen-btn').click(); await wait(300);
rec('消したあと、2件目を、続けて作れる（前の入力は、混ざらない）', d.querySelectorAll('.reply').length === 3 && /星4/.test(d.querySelector('#rating-hint').textContent));
console.log(results.every(Boolean) ? `\n全${results.length}件 合格` : `\n不合格あり`); process.exit(results.every(Boolean) ? 0 : 1);
