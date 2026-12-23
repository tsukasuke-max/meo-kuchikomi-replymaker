// お手本の画面の動作（site/js/app.js）：返信案・履歴からの登録と解除／設定の一覧・貼り付け追加／上限20件／店舗ごとの分離／返信づくりへの受け渡し／店舗の完全な削除。jsdom。通信・AIは、仮のもの。架空のデータのみ
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const appjs = fs.readFileSync(new URL('../site/js/sync.js', import.meta.url), 'utf8') + '\n' + fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const KEY = 'meo-reply-maker.v1';
const S = (id, name, c) => ({ id, name, intro: '紹介', kwArea: ['地'], kwMeo: ['メ'], sign: '', mood: 0, createdAt: c, updatedAt: 1 });
const EXA = (id, storeId, reply, c = 1) => ({ id, storeId, rating: 5, review: '口コミ' + id, reply, createdAt: c });
async function boot({ examples = [], history = [], hash = '#/reply' } = {}) {
  const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
  w.fetch = async (u, o = {}) => { if (String(u).includes('auth.php')) return { status: 200, json: async () => ({ ok: true, user: 'tester' }) }; throw new Error('offline'); };
  w.HTMLDialogElement.prototype.showModal = function () { if (this.id !== 'confirm') { this.setAttribute('open', ''); return; } setTimeout(() => { this.returnValue = 'ok'; this.dispatchEvent(new w.Event('close')); }, 10); };
  w.localStorage.setItem(KEY, JSON.stringify({ user: null, currentStoreId: 's1', stores: [S('s1', '店1', 1), S('s2', '店2', 2)], history, deleted: {}, histDeleted: {}, examples, exDeleted: {} }));
  w.localStorage.setItem('meo-reply-maker.user', 'tester');
  const calls = []; w.generateReplies = async (a) => { calls.push(a); const out = [{ tag: 'A', title: '個別', text: '返信A', recommended: true, warn: '' }, { tag: 'B', title: '簡潔', text: '返信B', recommended: false, warn: '' }, { tag: 'C', title: '店舗', text: '返信C', recommended: false, warn: '' }]; out.refs = { examples: 1, history: 2 }; return out; };
  w.location.hash = hash; w.eval(appjs); await wait(500);
  return { w, d: w.document, calls, st: () => JSON.parse(w.localStorage.getItem(KEY)) };
}
const gen = async ({ w, d }) => { d.querySelector('#stars .star[data-n="5"]').click(); d.querySelector('#review').value = '美味しかったです。'; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true })); d.querySelector('#gen-btn').click(); await wait(300); };

{ const c = await boot({ examples: [EXA('e1', 's2', 'S2のお手本'), EXA('e2', 's1', 'S1のお手本')] }); const { d, calls } = c;
  await gen(c);
  rec('返信づくりに、この店舗（店1）のお手本だけが、渡る。別の店舗（店2）のお手本は、混ざらない', calls.length === 1 && calls[0].examples.length === 1 && calls[0].examples[0].reply === 'S1のお手本', JSON.stringify(calls[0] && calls[0].examples));
  const btn = d.querySelector('[data-action=example][data-i="0"]');
  rec('返信案のカードに、「お手本にする」ボタンが、ある（3案とも）', d.querySelectorAll('[data-action=example]').length === 3 && /お手本にする/.test(btn.textContent) && btn.getAttribute('aria-pressed') === 'false');
  btn.click(); await wait(100); let st = c.st();
  const added = st.examples.find(e => e.reply === '返信A');
  rec('押すと、この店舗・星・口コミ・返信が、お手本に入る。ボタンは「お手本に登録済み」。登録の案内（AIに見せる・個人名に注意）が、出る', !!added && added.storeId === 's1' && added.rating === 5 && added.review === '美味しかったです。' && btn.getAttribute('aria-pressed') === 'true' && /登録済み/.test(btn.textContent) && /個人名・連絡先/.test(d.querySelector('#toast').textContent));
  btn.click(); await wait(100); st = c.st();
  rec('もう一度押すと、外れる（削除の記録 exDeleted に、入る＝他の端末からも、外れる）', !st.examples.some(e => e.reply === '返信A') && !!st.exDeleted[added.id] && /お手本にする/.test(btn.textContent));
  d.querySelector('[data-action=edit][data-i="1"]').click(); await wait(100);
  d.querySelector('.reply[data-idx="1"] textarea').value = '直した返信B';
  d.querySelector('[data-action=example][data-i="1"]').click(); await wait(100);
  rec('「編集して使う」で直した文を、お手本にすると、直したあとの文で、登録される', c.st().examples.some(e => e.reply === '直した返信B' && e.storeId === 's1'));
  d.querySelector('#stars .star[data-n="5"]').click(); d.querySelector('#gen-btn').click(); await wait(300);
  rec('登録したお手本は、次の返信づくりから、AIに渡る（件数が、2件に）', calls.at(-1).examples.length === 2 && calls.at(-1).examples.some(e => e.reply === '直した返信B')); }

{ const full = Array.from({ length: 20 }, (_, i) => EXA('f' + i, 's1', '満杯' + i, i + 1));
  const c = await boot({ examples: full }); const { d } = c; await gen(c);
  d.querySelector('[data-action=example][data-i="0"]').click(); await wait(100);
  rec('1店舗20件の上限：20件あるとき、登録できない。「1店舗20件まで」と、案内', c.st().examples.length === 20 && /20件まで/.test(d.querySelector('#toast').textContent));
  const c2 = await boot({ examples: [EXA('d1', 's1', '返信A')] }); await gen(c2);
  rec('すでにお手本にある返信は、最初から「登録済み」（二重に、登録されない）', c2.d.querySelector('[data-action=example][data-i="0"]').getAttribute('aria-pressed') === 'true'); }

{ const c = await boot({ hash: '#/history', history: [{ id: 'h1', storeId: 's1', date: '2026-12-20T00:00:00Z', rating: 4, review: '履歴の口コミ', reply: '履歴の返信', mood: 0 }] }); const { d } = c;
  const b = d.querySelector('[data-action=hexample]');
  rec('履歴の各行に、「お手本にする」ボタンが、ある', !!b && /お手本にする/.test(b.textContent));
  b.click(); await wait(100);
  rec('押すと、その履歴の（店舗・星・口コミ・返信）が、お手本に入り、ボタンが「登録済み」に変わる', c.st().examples.some(e => e.storeId === 's1' && e.rating === 4 && e.review === '履歴の口コミ' && e.reply === '履歴の返信') && /登録済み/.test(d.querySelector('[data-action=hexample]').textContent));
  d.querySelector('[data-action=hexample]').click(); await wait(100);
  rec('もう一度押すと、外れる', c.st().examples.length === 0 && /お手本にする/.test(d.querySelector('[data-action=hexample]').textContent)); }

{ const c = await boot({ hash: '#/settings', examples: [EXA('e1', 's1', '店1の返信', 2), EXA('e2', 's2', '店2の返信', 1)] }); const { d, w } = c;
  const card = () => d.querySelector('#example-card');
  rec('店舗設定に、「お手本（1／20件）」の欄。いま選んでいる店舗のお手本だけが、並ぶ。説明（AIに見せる・事実や約束は使わない・個人名に注意）がある', !!card() && /お手本（1／20件）/.test(card().textContent) && /店1の返信/.test(card().textContent) && !/店2の返信/.test(card().textContent) && /事実・約束は、使いません/.test(card().textContent) && /個人名・連絡先/.test(card().textContent));
  card().querySelector('[data-action=ex-del]').click(); await wait(100);
  rec('「お手本から外す」で、外れる。「元に戻す」の通知が、出る。一覧は、すぐ、更新される', c.st().examples.every(e => e.storeId !== 's1') && /お手本（0／20件）/.test(card().textContent) && !!d.querySelector('#toast-act'));
  d.querySelector('#toast-act').click(); await wait(100);
  rec('「元に戻す」で、お手本が、戻る', c.st().examples.some(e => e.storeId === 's1' && e.reply === '店1の返信') && /お手本（1／20件）/.test(card().textContent));
  const add = () => card().querySelector('[data-action=ex-add]').click();
  card().querySelector('#ex-review').value = '貼り付けた口コミ'; add(); await wait(50);
  rec('貼り付けで追加：星・返信が、足りないと、エラー（追加しない）', /星・口コミ・返信を、入力/.test(card().querySelector('#ex-msg').textContent) && c.st().examples.filter(e => e.storeId === 's1').length === 1);
  card().querySelector('#ex-rating').value = '4'; card().querySelector('#ex-review').value = '貼り付けた口コミ'; card().querySelector('#ex-reply').value = '貼り付けた返信'; add(); await wait(100);
  const e = c.st().examples.find(x => x.reply === '貼り付けた返信');
  rec('貼り付けで追加：星・口コミ・返信が、そろうと、この店舗のお手本に入る。入力欄は、空になる（一覧が、再描画される）', !!e && e.storeId === 's1' && e.rating === 4 && e.review === '貼り付けた口コミ' && /お手本（2／20件）/.test(card().textContent) && card().querySelector('#ex-review').value === '');
  card().querySelector('#ex-rating').value = '4'; card().querySelector('#ex-review').value = 'x'; card().querySelector('#ex-reply').value = '貼り付けた返信'; add(); await wait(50);
  rec('同じ返信は、二重に、追加できない', /すでに/.test(card().querySelector('#ex-msg').textContent) && c.st().examples.filter(x => x.reply === '貼り付けた返信').length === 1);
  // 店舗の完全な削除
  d.querySelector('[data-action=sel-store][data-id=s2]') ? d.querySelector('[data-action=sel-store][data-id=s2]').click() : (d.querySelector('#store-select').value = 's2', d.querySelector('#store-select').dispatchEvent(new w.Event('change', { bubbles: true }))); await wait(100);
  rec('別の店舗（店2）を選ぶと、その店舗のお手本が、並ぶ（店1のものは、出ない）', /店2の返信/.test(card().textContent) && !/店1の返信/.test(card().textContent));
  d.querySelector('[data-action=del-store]').click(); await wait(200);
  d.querySelector('[data-action=purge-store]').click(); await wait(300);
  const st = c.st();
  rec('店舗を完全に削除すると、その店舗のお手本も、消え、削除の記録（exDeleted）に、入る。ほかの店舗のお手本は、残る', !st.examples.some(x => x.storeId === 's2') && !!st.exDeleted.e2 && st.examples.some(x => x.storeId === 's1')); }

// ---- 履歴の返信も、参考にする（店舗ごとのスイッチ。初期値は、オン）----
{ const H = (id, storeId, i, mood = 0) => ({ id, storeId, date: new Date(Date.UTC(2026, 0, 1) + i * 86400000).toISOString(), rating: 5, review: '口コミ' + i, reply: '履歴の返信その' + i + 'です。ありがとうございます。', mood });
  const hist = [...Array.from({ length: 60 }, (_, i) => H('a' + i, 's1', i, i % 4)), ...Array.from({ length: 5 }, (_, i) => H('b' + i, 's2', 100 + i))];
  const c = await boot({ history: hist }); const { d, calls } = c; await gen(c);
  const h = calls[0].history;
  rec('履歴の参考（初期値：オン）：この店舗（店1）の履歴だけが、渡る。別の店舗（店2）の履歴は、混ざらない。新しい50件まで', h.length === 50 && h.every(x => /^履歴の返信その/.test(x.reply)) && !h.some(x => /^口コミ10\d$/.test(x.review)) && h[0].review === '口コミ59' && h.at(-1).review === '口コミ10', JSON.stringify([h.length, h[0] && h[0].review, h.at(-1) && h.at(-1).review]));
  rec('履歴の「雰囲気」は、AIに渡る名前（polite・friendly・calm・lively）に、直して、渡す', ['polite', 'friendly', 'calm', 'lively'].every(m => h.some(x => x.mood === m)) && h.every(x => x.rating && x.review && x.reply && x.date));
  rec('返信案の上の説明に、「参考：お手本1件・履歴2件」が、出る', /参考：お手本1件・履歴2件/.test(d.querySelector('#results-wrap').textContent));
  // 設定のスイッチ
  const c2 = await boot({ history: hist, hash: '#/settings' }); const sw = c2.d.querySelector('#ex-usehist');
  rec('店舗設定の「お手本」の欄に、「履歴の返信も、参考にする」の、スイッチが、ある。初期値は、オン（保存された設定に、項目がなくても、オン）', !!sw && sw.checked === true && /新しい50件/.test(c2.d.querySelector('#example-card').textContent) && !('useHistory' in c2.st().stores[0]));
  sw.checked = false; sw.dispatchEvent(new c2.w.Event('change', { bubbles: true })); await wait(100);
  rec('オフにすると、この店舗の設定に、保存される（他の店舗は、変わらない）', c2.st().stores.find(s => s.id === 's1').useHistory === false && !('useHistory' in c2.st().stores.find(s => s.id === 's2')));
  c2.w.location.hash = '#/reply'; await wait(300); await gen(c2);
  rec('オフの店舗では、履歴は、渡らない（お手本は、渡る）', c2.calls[0].history.length === 0 && Array.isArray(c2.calls[0].examples));
  const c3 = await boot({ history: [H('z', 's1', 1)], hash: '#/settings' }); const sw3 = c3.d.querySelector('#ex-usehist');
  sw3.checked = false; sw3.dispatchEvent(new c3.w.Event('change', { bubbles: true })); await wait(50); sw3.checked = true; sw3.dispatchEvent(new c3.w.Event('change', { bubbles: true })); await wait(50);
  rec('オフからオンに、戻せる', c3.st().stores.find(s => s.id === 's1').useHistory === true); }

const ok = results.filter(Boolean).length; console.log(`\nお手本の画面：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
