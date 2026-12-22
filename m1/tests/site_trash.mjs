// 店舗の「削除した店舗」（ごみ箱）：30日間は、残り、元に戻せる／完全に削除／期限切れは、起動時に、消える／最後の1店舗は、削除できない／同期の統合。jsdom。架空データのみ
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const syncjs = fs.readFileSync(new URL('../site/js/sync.js', import.meta.url), 'utf8'), appjs = syncjs + '\n' + fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const authOk = (w) => { w.fetch = async (u, o = {}) => { if (String(u).includes('auth.php') && (!o.method || o.method === 'GET')) return { status: 200, json: async () => ({ ok: true, user: 'tester' }) }; throw new Error('offline'); }; };   // ログインの確認だけ、成功する仮の通信
const DAY = 86400000;
const mk = (id, name, o = {}) => ({ id, name, intro: name + 'の紹介文', kwArea: ['地'], kwMeo: ['メ'], sign: '', mood: 0, createdAt: 1, updatedAt: 1, ...o });

async function boot(stores, answer = 'ok') {
  const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
  w.HTMLDialogElement.prototype.showModal = function () { setTimeout(() => { this.returnValue = answer; this.dispatchEvent(new w.Event('close')); }, 10); };
  w.localStorage.setItem('meo-reply-maker.v1', JSON.stringify({ user: null, currentStoreId: stores[0].id, stores, history: [], deleted: {}, histDeleted: {} }));
  authOk(w); w.generateReplies = async () => [];
  w.location.hash = '#/settings'; w.eval(appjs); await wait(500);
  return w;
}
const saved = (w) => JSON.parse(w.localStorage.getItem('meo-reply-maker.v1'));
const tabs = (w) => [...w.document.querySelectorAll('#store-tabs .store-tab')].map(x => x.textContent);

{ const w = await boot([mk('a', '店A'), mk('b', '店B', { createdAt: 2 })]); const d = w.document;
  rec('設定画面：店舗の一覧に、2店舗。「削除した店舗」の欄に、「削除した店舗は、ありません」', tabs(w).length === 2 && /削除した店舗は、ありません/.test(d.body.textContent));
  d.querySelector('[data-action=del-store]').click(); await wait(200);
  const s = saved(w);
  rec('削除：店舗は、一覧から消えるが、データは、残る（trashedAt が付く）。紹介文・キーワードは、そのまま。tombstone（deleted）には、入れない', tabs(w).length === 1 && s.stores.length === 2 && s.stores.find(x => x.id === 'a').trashedAt > 0 && s.stores.find(x => x.id === 'a').intro === '店Aの紹介文' && !s.deleted.a, JSON.stringify(s.deleted));
  rec('「削除した店舗」の欄に、削除した店舗と、「元に戻す」「完全に削除」、残りの日数が、出る', /削除した店舗/.test(d.body.textContent) && /店A/.test(d.querySelector('.trash-list')?.textContent || '') && !!d.querySelector('[data-action=restore-store]') && !!d.querySelector('[data-action=purge-store]') && /あと30日/.test(d.querySelector('.trash-list').textContent));
  rec('削除の直後：「元に戻す」付きの通知が出る', /元に戻す/.test(d.querySelector('#toast').textContent) && !!d.querySelector('#toast-act'));
  d.querySelector('#toast-act').click(); await wait(200);
  rec('通知の「元に戻す」：店舗が、戻る（trashedAt が、なくなる）。内容は、そのまま。更新時刻が、新しくなる（他の端末に、反映される）', tabs(w).length === 2 && !('trashedAt' in saved(w).stores.find(x => x.id === 'a')) && saved(w).stores.find(x => x.id === 'a').updatedAt > 1 && saved(w).stores.find(x => x.id === 'a').intro === '店Aの紹介文');
  d.querySelector('[data-action=sel-store][data-id=b]').click(); await wait(100);
  d.querySelector('[data-action=del-store]').click(); await wait(200);
  d.querySelector('[data-action=restore-store][data-id=b]').click(); await wait(200);
  rec('「削除した店舗」の欄の「元に戻す」でも、戻る', tabs(w).length === 2 && !saved(w).stores.find(x => x.id === 'b').trashedAt);
  // 最後の1店舗
  d.querySelector('[data-action=del-store]').click(); await wait(200);
  rec('削除ボタンは、使える店舗が、1つだけのとき、押せない（最後の1店舗は、削除できない）', tabs(w).length === 1 && d.querySelector('[data-action=del-store]').disabled);
  // 完全に削除
  const trashId = saved(w).stores.find(x => x.trashedAt).id;
  d.querySelector(`[data-action=purge-store][data-id=${trashId}]`).click(); await wait(200);
  const s2 = saved(w);
  rec('「完全に削除」：店舗が、データからも、消え、tombstone に、入る（他の端末からも、消える）', s2.stores.length === 1 && !!s2.deleted[trashId], JSON.stringify(s2.deleted)); }

{ const w = await boot([mk('a', '店A'), mk('b', '店B', { createdAt: 2 }), mk('c', '店C', { createdAt: 3, trashedAt: Date.now() - DAY })]); const d = w.document;
  const sel = d.querySelector('#store-select');
  rec('スマホ用：店舗を選ぶプルダウンがある。使える店舗だけが、並ぶ（削除した店舗は、並ばない）。選択中の店舗が、選ばれている', !!sel && [...sel.options].map(o => o.value).join() === 'a,b' && sel.value === 'a' && !!d.querySelector('.store-select-row [data-action=add-store]'));
  sel.value = 'b'; sel.dispatchEvent(new w.Event('change', { bubbles: true })); await wait(150);
  rec('プルダウンで選ぶと、その店舗の設定が、開く', d.querySelector('#f-name').value === '店B' && d.querySelector('#store-select').value === 'b'); }

{ const w = await boot([mk('a', '店A'), mk('b', '店B', { createdAt: 2 })], 'cancel'); const d = w.document;
  d.querySelector('[data-action=del-store]').click(); await wait(200);
  rec('確認で、キャンセル：何も、変わらない', tabs(w).length === 2 && !saved(w).stores.some(x => x.trashedAt)); }

{ const now = Date.now();
  const w = await boot([mk('a', '店A'), mk('old', '古い削除', { createdAt: 2, trashedAt: now - 31 * DAY }), mk('new', '新しい削除', { createdAt: 3, trashedAt: now - 29 * DAY })]); const s = saved(w);
  rec('起動時：30日を過ぎた「削除した店舗」は、完全に消える（tombstone に入る）。29日のものは、残る', !s.stores.some(x => x.id === 'old') && s.stores.some(x => x.id === 'new') && !!s.deleted.old, JSON.stringify(s.stores.map(x => x.id)) + JSON.stringify(s.deleted)); }

{ const now = Date.now();
  const w = await boot([mk('a', '店A', { trashedAt: now - DAY }), mk('b', '店B', { createdAt: 2, trashedAt: now - 2 * DAY })]); const s = saved(w);
  rec('起動時：使える店舗が、1つも、ないとき（別の端末で、削除された）は、いちばん新しく削除した店舗を、戻す', s.stores.filter(x => !x.trashedAt).length === 1 && !s.stores.find(x => x.id === 'a').trashedAt && tabs(w).length === 1); }

// 同期：統合
{ const w = await boot([mk('a', '店A')]); const M = w.M1Sync;
  const A = { stores: [mk('a', '店A', { updatedAt: 100, trashedAt: 90 })], history: [], deleted: {}, histDeleted: {} };
  const B = { stores: [mk('a', '店A', { updatedAt: 50 })], history: [], deleted: {}, histDeleted: {} };
  const m1 = M.merge(A, B);
  rec('同期：端末Aで、削除（新しい更新）→ 端末Bの、古い内容に、負けない（削除済みのまま）', m1.stores.length === 1 && !!m1.stores[0].trashedAt);
  const A2 = { stores: [mk('a', '店A', { updatedAt: 100, trashedAt: 90 })], history: [], deleted: {}, histDeleted: {} };
  const B2 = { stores: [mk('a', '店A', { updatedAt: 200 })], history: [], deleted: {}, histDeleted: {} };
  const m2 = M.merge(A2, B2);
  rec('同期：端末Bで、元に戻した（より新しい更新）→ 戻ったまま', m2.stores.length === 1 && !m2.stores[0].trashedAt); }

const ok = results.filter(Boolean).length;
console.log(`\n削除した店舗：合格 ${ok}／不合格 ${results.length - ok}`);
process.exit(ok === results.length ? 0 : 1);
