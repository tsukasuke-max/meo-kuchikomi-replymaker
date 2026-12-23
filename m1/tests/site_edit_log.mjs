// 返信案を直した事実の記録：コピーしたとき、直したか・AIの元の案・選んだ案・つくり直した回数を、履歴に残す／履歴の「編集あり」の札と比較／差分の計算。jsdom。通信・AIは、仮のもの。架空のデータのみ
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

// ---- 差分の計算 ----
{ const { w } = await boot(); const D = w.M1Diff;
  const join = (segs, ex) => segs.filter(s => s[0] !== ex).map(s => s[1]).join('');
  const a = 'この度は、ご来店ありがとうございます。\nまたお待ちしております。', b = 'この度は、ご来店いただき、ありがとうございます！\nまたお待ちしてます。';
  const d = D.diffSegments(a, b);
  rec('差分：削った部分・足した部分が、分かる。「=」と「−」をつなぐと元の文、「=」と「＋」をつなぐと直した文に、戻る（改行も、含む）', join(d.segs, '+') === a && join(d.segs, '-') === b && d.segs.some(s => s[0] === '-') && d.segs.some(s => s[0] === '+'));
  rec('変更の割合：同じ文は 0%。まったく違う文は 100%。一部を直すと、その間', D.editPercent('同じ', '同じ') === 0 && D.editPercent('あいう', 'かきく') === 100 && D.editPercent('返信B', '直した返信B') === 50 && D.editPercent('返信B2', '直した返信B2') === 43 && D.editPercent('', '') === 0);
  rec('長すぎる比較（約400万セルを超える）は、計算せず、null（画面は、固まらない）', D.diffSegments('あ'.repeat(3000), 'い'.repeat(3000)) === null && D.editPercent('あ'.repeat(3000), 'い'.repeat(3000)) === 100);
  const t0 = Date.now(); D.diffSegments('あいうえお'.repeat(200), 'あいうかお'.repeat(200));
  rec('1,000字どうしの比較は、0.5秒以内', Date.now() - t0 < 500, Date.now() - t0 + 'ms'); }

// ---- コピーしたときの記録 ----
{ const c = await boot(); const { d } = c; await gen(c);
  d.querySelector('[data-action=copy][data-i="0"]').click(); await wait(150);
  let h = c.st().history[0];
  rec('そのまま、コピー：選んだ案（A）・おすすめか・つくり直し0回を記録。「編集あり」の印と、元の文は、残さない（最終の文と、同じため）', h.cand === 'A' && h.rec === true && h.regen === 0 && !h.edited && !('orig' in h) && h.reply === '返信A1', JSON.stringify(h));
  d.querySelector('[data-action=regen]').click(); await wait(300);
  d.querySelector('[data-action=edit][data-i="1"]').click(); await wait(100);
  d.querySelector('.reply[data-idx="1"] textarea').value = '直した返信B2';
  d.querySelector('[data-action=copy][data-i="1"]').click(); await wait(150);
  h = c.st().history[0];
  rec('直して、コピー：直した（edited）・AIの元の案（orig）・変更の割合・選んだ案（B）・おすすめでない・つくり直し1回を記録。履歴の返信は、直した文', h.edited === true && h.orig === '返信B2' && h.reply === '直した返信B2' && h.editPct === 43 && h.cand === 'B' && h.rec === false && h.regen === 1, JSON.stringify(h));
  d.querySelector('[data-action=edit][data-i="2"]').click(); await wait(100);
  d.querySelector('.reply[data-idx="2"] textarea').value = '返信C2';
  d.querySelector('[data-action=copy][data-i="2"]').click(); await wait(150);
  rec('「編集して使う」を開いても、文を、変えなければ、直した扱いには、ならない', !c.st().history[0].edited && c.st().history[0].reply === '返信C2');
  d.querySelector('#stars .star[data-n="5"]').click(); d.querySelector('#gen-btn').click(); await wait(300);
  d.querySelector('[data-action=copy][data-i="0"]').click(); await wait(150);
  rec('「返信を3件つくる」を押し直すと、つくり直しの回数は、0に戻る', c.st().history[0].regen === 0 && c.st().history[0].reply === '返信A3'); }

// ---- 履歴の表示 ----
{ const c0 = await boot(); await gen(c0);
  c0.d.querySelector('[data-action=copy][data-i="0"]').click(); await wait(100);
  c0.d.querySelector('[data-action=regen]').click(); await wait(300);
  c0.d.querySelector('[data-action=edit][data-i="1"]').click(); await wait(100);
  c0.d.querySelector('.reply[data-idx="1"] textarea').value = '直した返信B2';
  c0.d.querySelector('[data-action=copy][data-i="1"]').click(); await wait(100);
  const hist = c0.st().history;
  const c = await boot('#/history', hist); const { d } = c;
  const arts = [...d.querySelectorAll('#hlist article')];
  const edited = arts.find(a => a.textContent.includes('直した返信B2')), plain = arts.find(a => !a.textContent.includes('直した返信B2'));
  rec('履歴：直した返信にだけ、「編集あり」の札が、ある。そのまま使った返信には、ない。比較は、最初は、閉じている', !!edited.querySelector('[data-action=hdiff]') && /編集あり/.test(edited.querySelector('.meta').textContent) && !plain.querySelector('[data-action=hdiff]') && edited.querySelector('.diff-box').hidden === true && edited.querySelector('[data-action=hdiff]').getAttribute('aria-expanded') === 'false');
  edited.querySelector('[data-action=hdiff]').click(); await wait(50);
  const box = edited.querySelector('.diff-box');
  rec('札を押すと、比較が、開く：AIの元の案（削った部分は、取り消し線）と、直した文（足した部分は、下線）。選んだ案・変更の割合・つくり直しも、小さく表示', !box.hidden && edited.querySelector('[data-action=hdiff]').getAttribute('aria-expanded') === 'true' && /AIの元の案/.test(box.textContent) && /直した文/.test(box.textContent) && box.querySelector('ins') && /B案を選択/.test(box.textContent) && /変更 約43%/.test(box.textContent) && /つくり直し 1回/.test(box.textContent), box.innerHTML);
  rec('比較の中の、削った部分（del）は、元の案の側に、足した部分（ins）は、直した文の側に、ある', box.querySelector('.diff-cols > div:first-child ins') === null && box.querySelector('.diff-cols > div:last-child del') === null && box.querySelector('.diff-cols > div:last-child ins').textContent === '直した');
  edited.querySelector('[data-action=hdiff]').click(); await wait(50);
  rec('もう一度押すと、閉じる', box.hidden === true); }

// ---- 本文が、HTMLとして、解釈されない ----
{ const hist = [{ id: 'x', storeId: 's1', date: '2026-12-20T00:00:00Z', rating: 5, review: 'r', reply: '<img src=x onerror=alert(1)>直し', mood: 0, edited: true, orig: '<script>alert(1)</script>元', editPct: 40, cand: 'A', rec: true, regen: 0 }];
  const c = await boot('#/history', hist); const bx = c.d.querySelector('.diff-box'); const left = bx.querySelector('.diff-cols > div:first-child .reply-text').textContent, right = bx.querySelector('.diff-cols > div:last-child .reply-text').textContent;
  rec('比較の中の本文は、HTMLとして、解釈されない（スクリプトも、画像も、実行されない）', !bx.querySelector('script') && !bx.querySelector('img') && left === '<script>alert(1)</script>元' && right === '<img src=x onerror=alert(1)>直し', left + ' | ' + right); }

const ok = results.filter(Boolean).length; console.log(`\n直した事実の記録：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
