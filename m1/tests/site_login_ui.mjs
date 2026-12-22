// サイトのログイン画面・ログアウト・セッション切れ・利用者の切り替え・パスワード変更（site/js/app.js）。jsdom。通信は、仮のもの。架空データのみ
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const appjs = fs.readFileSync(new URL('../site/js/sync.js', import.meta.url), 'utf8') + '\n' + fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const J = (status, body) => ({ status, json: async () => body });
const KEY = 'meo-reply-maker.v1', UKEY = 'meo-reply-maker.user', RKEY = 'meo-reply-maker.rev';
const store = (name) => ({ id: 's1', name, intro: '紹介', kwArea: ['地'], kwMeo: ['メ'], sign: '', mood: 0, createdAt: 1, updatedAt: 1 });

// handlers: { authGet, authPost(body), state } を、仮の通信にする
async function boot({ preset = {}, authGet = () => J(401, { error: { message: 'x' } }), authPost = () => J(200, { ok: true }), stateGet = () => J(200, { rev: 1, state: null }), statePost = () => J(200, { rev: 2 }), hash = '#/settings' } = {}) {
  const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
  const calls = [];
  w.fetch = async (u, o = {}) => {
    const url = String(u), m = o.method || 'GET', body = o.body ? JSON.parse(o.body) : null; calls.push({ url, m, body });
    if (url.includes('auth.php')) { if (m === 'GET') { const r = await authGet(); if (r instanceof Error) throw r; return r; } return authPost(body); }
    if (url.includes('state.php')) return m === 'GET' ? stateGet() : statePost(body);
    throw new Error('offline');
  };
  w.HTMLDialogElement.prototype.showModal = function () { if (this.id !== 'confirm') { this.setAttribute('open', ''); return; } setTimeout(() => { this.returnValue = w.__dialogAnswer || 'ok'; this.dispatchEvent(new w.Event('close')); }, 10); };
  for (const [k, v] of Object.entries(preset)) w.localStorage.setItem(k, v);
  w.generateReplies = async () => []; w.location.hash = hash; w.eval(appjs); await wait(500);
  return { w, d: w.document, calls };
}
const withData = (name) => ({ [KEY]: JSON.stringify({ user: null, currentStoreId: 's1', stores: [store(name)], history: [], deleted: {}, histDeleted: {} }) });

{ const { d } = await boot({});
  const img = d.querySelector('.auth-hero .auth-owner img.auth-logo'); const png = fs.readFileSync(new URL('../site/img/ponchan-logo.png', import.meta.url));
  rec('ログイン画面：左側（説明文の下）に、「powered by」と、ぽんちゃ株式会社のロゴ。代替テキストあり・大きさの指定あり（ずれ防止）', !!img && img.getAttribute('alt') === 'ぽんちゃ株式会社' && img.getAttribute('src') === 'img/ponchan-logo.png' && img.getAttribute('width') === '130' && img.getAttribute('height') === '21' && !!d.querySelector('.auth-hero ul + .auth-owner') && /powered by/.test(d.querySelector('.auth-owner .auth-powered').textContent) && d.querySelector('.auth-owner .auth-powered').nextElementSibling === img);
  rec('ロゴの画像ファイル：PNG・横720×縦118・50KB未満（透明背景。余白は、切り取り済み）', png.slice(1, 4).toString() === 'PNG' && png.readUInt32BE(16) === 720 && png.readUInt32BE(20) === 118 && png.length < 50000 && png[25] === 6); }
{ const { d, calls } = await boot({ preset: withData('この端末の店A') });
  rec('ログインしていない：ログイン画面（ID・パスワード）。メール・Google・新規登録・「デモ版」は、ない。アプリの画面（左のメニュー・店舗）は、出ない', !!d.querySelector('#login-id') && !!d.querySelector('#pw') && !d.querySelector('#email') && !/Google|新規登録|デモ版/.test(d.body.textContent) && !d.querySelector('.sidebar') && !/この端末の店A/.test(d.body.textContent));
  rec('ログインしていない：同期（state.php）は、始めない', !calls.some(c => c.url.includes('state.php'))); }

{ const { d, w, calls } = await boot({ authPost: () => J(401, { error: { code: 'invalid_credentials', message: 'IDまたはパスワードが、違います' } }) });
  const btn0 = d.querySelector('#login-btn');
  d.querySelector('#login-id').value = '  alice '; d.querySelector('#pw').value = 'bad-password-1'; d.querySelector('#login-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(300);
  const p = calls.find(c => c.m === 'POST');
  rec('ログイン失敗：サーバーの文言が、表示される。パスワードの欄は、空になる。ボタンは、また、押せる。IDの前後の空白は、除いて、送る', p && p.body.action === 'login' && p.body.user === 'alice' && p.body.password === 'bad-password-1' && /違います/.test(d.querySelector('#login-msg').textContent) && !d.querySelector('#login-msg').hidden && d.querySelector('#pw').value === '' && !d.querySelector('#login-btn').disabled && d.querySelector('#login-btn').textContent === 'ログイン');
  d.querySelector('#login-id').value = ''; d.querySelector('#login-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(100);
  rec('入力が空：「IDを入力してください」「パスワードを入力してください」。送信しない', /IDを入力/.test(d.querySelector('#id-err').textContent) && /パスワードを入力/.test(d.querySelector('#pw-err').textContent) && calls.filter(c => c.m === 'POST').length === 1); }

{ const { d, w, calls } = await boot({ authPost: () => J(200, { ok: true, user: 'alice' }) });
  d.querySelector('#login-id').value = 'alice'; d.querySelector('#pw').value = 'good-password-1'; d.querySelector('#login-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(300);
  rec('ログイン成功：送信後、返信の作成画面（#/reply）へ。パスワードの欄は、消す', w.location.hash === '#/reply' && d.querySelector('#pw').value === '' && calls.some(c => c.m === 'POST' && c.body.password === 'good-password-1')); }

{ const { d, calls } = await boot({ authGet: () => J(200, { ok: true, user: 'alice' }), preset: { ...withData('店A'), [UKEY]: 'alice' }, hash: '#/settings' });
  rec('ログイン済み：アプリの画面。左の欄に、ログイン中のIDと、ログアウト。同期が、始まる', !!d.querySelector('.sidebar') && /ログイン中：alice/.test(d.querySelector('.side-foot').textContent) && !!d.querySelector('.side-foot [data-action=logout]') && calls.some(c => c.url.includes('state.php')));
  rec('パソコンの左下：「パスワードを変更」と「ログアウト」のボタン。店舗設定の「アカウント」：IDと、ログアウトと、パスワード変更のボタン（入力欄は、ウィンドウの中だけ）', !!d.querySelector('.side-foot [data-action=open-pw]') && !!d.querySelector('.side-foot [data-action=logout]') && /ログイン中のID：alice/.test(d.body.textContent) && !!d.querySelector('#view [data-action=logout]') && !!d.querySelector('#view [data-action=open-pw]') && !d.querySelector('#pwc-cur') && !d.querySelector('#pw-dialog')); }

// セッション切れ（同期が、401）
{ let expired = false;
  const { d, w, calls } = await boot({ authGet: () => J(200, { ok: true, user: 'alice' }), preset: { ...withData('店A'), [UKEY]: 'alice' }, stateGet: () => (expired ? J(401, { error: { code: 'unauthorized' } }) : J(200, { rev: 1, state: null })) });
  expired = true; await w.M1Sync.sync(); await wait(300);
  rec('ログインの期限が、切れた（同期が401）：ログイン画面に、戻る。「有効期限が、切れました」を、表示', !!d.querySelector('#login-id') && /有効期限/.test(d.querySelector('#login-msg').textContent) && !d.querySelector('.sidebar'));
  rec('そのとき、この端末の、保存していない変更は、消さない（同じ利用者が、再ログインすれば、同期される）', !!w.localStorage.getItem(KEY) && w.localStorage.getItem(UKEY) === 'alice');
  const n = calls.filter(c => c.url.includes('state.php')).length; await wait(300);
  rec('期限が切れたら、同期を、止める（無駄に、アクセスし続けない）', calls.filter(c => c.url.includes('state.php')).length === n); }

// ログアウト
{ const { d, w, calls } = await boot({ authGet: () => J(200, { ok: true, user: 'alice' }), preset: { ...withData('店A'), [UKEY]: 'alice', [RKEY]: '5' } });
  await w.M1Sync.sync(); await wait(200);
  d.querySelector('.side-foot [data-action=logout]').click(); await wait(800);
  rec('ログアウト：サーバーに、ログアウトを、送る。この端末の、店舗・履歴・版・利用者の記録を、消す（次の人に、見えない）', calls.some(c => c.m === 'POST' && c.body && c.body.action === 'logout') && w.localStorage.getItem(KEY) === null && w.localStorage.getItem(UKEY) === null && w.localStorage.getItem(RKEY) === null, JSON.stringify([...Array(w.localStorage.length).keys()].map(i => w.localStorage.key(i)))); }

// ログアウト：保存できていない変更がある → 確認 → キャンセル
{ const { d, w, calls } = await boot({ authGet: () => J(200, { ok: true, user: 'alice' }), preset: { ...withData('店A'), [UKEY]: 'alice' }, stateGet: () => { throw new Error('network'); } });
  w.__dialogAnswer = 'cancel';
  d.querySelector('.side-foot [data-action=logout]').click(); await wait(1500);
  rec('保存できていない変更がある：確認が出る。キャンセルすれば、ログアウトしない（データも、消さない）', !calls.some(c => c.m === 'POST' && c.body && c.body.action === 'logout') && !!w.localStorage.getItem(KEY) && /保存できていない/.test(d.querySelector('#confirm-title').textContent)); }

// 利用者の切り替え・オフライン
{ const { w } = await boot({ authGet: () => J(200, { ok: true, user: 'bob' }), preset: { ...withData('aliceの店'), [UKEY]: 'alice', [RKEY]: '9' } });
  rec('別の利用者（bob）が、同じ端末で、ログイン：前の利用者（alice）の、店舗・履歴・版は、消える。利用者の記録は、bob に', w.localStorage.getItem(KEY) === null && w.localStorage.getItem(RKEY) === null && w.localStorage.getItem(UKEY) === 'bob'); }
{ const { d, calls } = await boot({ authGet: () => new Error('network down'), preset: { ...withData('店A'), [UKEY]: 'alice' } });
  rec('オフライン（以前に、ログイン済みの端末）：ログイン画面にせず、この端末の、データで、使える', !!d.querySelector('.sidebar') && !d.querySelector('#login-id')); }
{ const { d } = await boot({ authGet: () => new Error('network down'), preset: withData('店A') });
  rec('オフラインで、以前の、ログイン記録もない：ログイン画面。「サーバーに、つながりません」を、表示。端末の、データは、見せない', !!d.querySelector('#login-id') && /つながりません/.test(d.querySelector('#login-msg').textContent) && !/店A/.test(d.body.textContent)); }

// パスワード変更
{ const { d, w, calls } = await boot({ authGet: () => J(200, { ok: true, user: 'alice' }), preset: { ...withData('店A'), [UKEY]: 'alice' }, authPost: (b) => (b.action === 'change_password' ? (b.current === 'old-password-1' ? J(200, { ok: true }) : J(401, { error: { message: '現在のパスワードが、違います' } })) : J(200, { ok: true })) });
  d.querySelector('.side-foot [data-action=open-pw]').click(); await wait(100);
  rec('左下の「パスワードを変更」を押すと、ウィンドウ（ダイアログ）が開き、現在・新しい・確認の3つの入力欄と、「閉じる」がある', !!d.querySelector('#pw-dialog') && !!d.querySelector('#pw-dialog #pwc-cur') && !!d.querySelector('#pw-dialog #pwc-new') && !!d.querySelector('#pw-dialog #pwc-cf') && !!d.querySelector('#pw-dialog [data-action=close-pw]') && /ログイン中のID：alice/.test(d.querySelector('#pw-dialog').textContent));
  const submit = async (cur, nx, cf) => { d.querySelector('#pwc-cur').value = cur; d.querySelector('#pwc-new').value = nx; d.querySelector('#pwc-cf').value = cf; d.querySelector('#pw-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(250); };
  const posts = () => calls.filter(c => c.m === 'POST' && c.body && c.body.action === 'change_password').length;
  await submit('', 'new-password-77', 'new-password-77'); const e1 = d.querySelector('#pwc-msg').textContent;
  await submit('old-password-1', 'short', 'short'); const e2 = d.querySelector('#pwc-msg').textContent;
  await submit('old-password-1', 'new-password-77', 'new-password-78'); const e3 = d.querySelector('#pwc-msg').textContent;
  rec('パスワード変更：入力の確認（現在が空・8文字未満・確認と不一致）は、送信せずに、メッセージ', /現在のパスワード/.test(e1) && /8文字以上/.test(e2) && /一致しません/.test(e3) && posts() === 0, [e1, e2, e3].join('|'));
  await submit('wrong-password-1', 'new-password-77', 'new-password-77');
  rec('パスワード変更：サーバーの拒否（現在のパスワードが違う）は、そのまま、表示', posts() === 1 && /現在のパスワードが、違います/.test(d.querySelector('#pwc-msg').textContent) && d.querySelector('#pwc-msg').className === 'error');
  await submit('old-password-1', 'new-password-77', 'new-password-77');
  rec('パスワード変更：成功すると、欄を空にして、「変更しました」。ほかの端末が、ログアウトされる旨を、案内', posts() === 2 && /変更しました/.test(d.querySelector('#pwc-msg').textContent) && d.querySelector('#pwc-cur').value === '' && d.querySelector('#pwc-new').value === '' && /ほかの端末/.test(d.querySelector('#pwc-msg').textContent));
  await wait(2200);
  rec('変更に成功すると、少しして、ウィンドウが、閉じる', !d.querySelector('#pw-dialog'));
  d.querySelector('#view [data-action=open-pw]').click(); await wait(100);
  d.querySelector('#pw-dialog [data-action=close-pw]').click(); await wait(100);
  rec('店舗設定の「アカウント」のボタンからも、同じウィンドウが、開く。「閉じる」で、閉じる', !d.querySelector('#pw-dialog')); }

const ok = results.filter(Boolean).length;
console.log(`\nログイン画面：合格 ${ok}／不合格 ${results.length - ok}`);
process.exit(ok === results.length ? 0 : 1);
