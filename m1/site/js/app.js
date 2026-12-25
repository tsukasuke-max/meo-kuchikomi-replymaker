(function () {
  'use strict';

  /* ---------- helpers ---------- */
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const uid = () => Math.random().toString(36).slice(2, 9);
  const IC = {
    msg: '<path d="M4 5h16v11H9l-5 4z"/>',
    clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
    sliders: '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>',
    out: '<path d="M9 4H5v16h4M16 8l4 4-4 4M20 12H9"/>',
    spark: '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 17v4M17 19h4"/>',
    copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V6a2 2 0 0 1 2-2h8"/>',
    check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
    chev: '<path d="M6 9l6 6 6-6"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
    edit: '<path d="M4 20h4l11-11-4-4L4 16z"/>',
    clear: '<circle cx="12" cy="12" r="9"/><path d="M9 9l6 6M15 9l-6 6"/>',
    paste: '<rect x="6" y="5" width="12" height="16" rx="2"/><path d="M9 5V3h6v2M9 12h6M9 16h4"/>',
    star: '<polygon points="12,2.5 14.9,8.6 21.5,9.4 16.6,14 17.9,20.6 12,17.3 6.1,20.6 7.4,14 2.5,9.4 9.1,8.6" stroke-linejoin="round"/>',
    alert: '<circle cx="12" cy="12" r="9"/><path d="M12 7v6M12 16.5v.5"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 7.5v.5"/>',
  };
  const icon = (n, cls = '') => `<svg class="icon ${cls}" viewBox="0 0 24 24" aria-hidden="true" focusable="false">${IC[n]}</svg>`;
  const LOGO = '<svg viewBox="0 0 32 32" aria-hidden="true"><rect width="32" height="32" rx="8" fill="#0B6B58"/><path d="M8 9h16a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-7l-5 4v-4H8a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z" fill="#fff"/><path d="M11 14h10M11 17h6" stroke="#0B6B58" stroke-width="1.6" stroke-linecap="round"/></svg>';

  const MOODS = [
    { id: 'polite', label: '丁寧' }, { id: 'friendly', label: 'フレンドリー' },
    { id: 'calm', label: '落ち着いた' }, { id: 'lively', label: '元気' },
  ];
  const MAX_REPLY_LEN = 500;   // 返信の最大の文字数（口コミの内容に合わせて、自然な長さにする。引き延ばさない）
  const RATING_HINT = ['とても不満', '不満', 'ふつう', '満足', 'とても満足'];

  /* ---------- state (localStorage) ---------- */
  const KEY = 'meo-reply-maker.v1';
  const newStore = (o = {}) => ({ id: uid(), name: '', intro: '', kwArea: [], kwMeo: [], sign: '', mood: 0, createdAt: Date.now(), ...o });
  // 旧い形式（地域名・キーワード・長さ）の保存データを、新しい形式（地域キーワード・MEOキーワード）へ、移す
  function migrateStore(x) { if (!Array.isArray(x.kwArea)) x.kwArea = x.area ? [x.area] : []; if (!Array.isArray(x.kwMeo)) x.kwMeo = Array.isArray(x.kw) ? x.kw : []; delete x.area; delete x.kw; delete x.len; }
  function seed() {
    const s = newStore({ id: 's1', createdAt: 0, name: '駅前ビストロ', kwArea: ['渋谷'], kwMeo: ['ランチ', 'パスタ', '個室'], intro: '渋谷駅から徒歩3分。旬の食材を使ったランチと、個室でゆっくり楽しめるディナーが自慢のビストロです。', sign: '駅前ビストロ スタッフ一同' });
    return { user: null, currentStoreId: 's1', stores: [s], history: [], deleted: {}, histDeleted: {}, examples: [], exDeleted: {} };
  }
  function load() {
    try { const s = JSON.parse(localStorage.getItem(KEY)); if (s && Array.isArray(s.stores) && s.stores.length) { s.stores.forEach(migrateStore); return s; } } catch (e) { /* ignore */ }
    return seed();
  }
  let state = load();
  state.user = null;   // ログインの確認（サーバー）が、済むまで、画面は、出さない
  const USER_KEY = 'meo-reply-maker.user', REV_KEY = 'meo-reply-maker.rev';
  { const seedKey = window.M1Sync.storeKey(seed().stores[0]); for (const s of state.stores) { if (s.createdAt === undefined) s.createdAt = 0; if (s.h === undefined) { const k = window.M1Sync.storeKey(s); s.h = k; s.updatedAt = k === seedKey ? 0 : Date.now(); } } }   // 同期の導入前のデータ：サンプルのままの店舗は、更新時刻0（どの端末でも、同じ）。手を入れた店舗は、今の時刻（古いサンプルで、上書きされない）
  if (!state.deleted || Array.isArray(state.deleted)) state.deleted = {};
  if (!state.histDeleted || Array.isArray(state.histDeleted)) state.histDeleted = {};
  if (!Array.isArray(state.examples)) state.examples = [];   // お手本（店舗ごとに、20件まで。返信をつくるとき、AIに、書き方の参考として、見せる）
  if (!state.exDeleted || Array.isArray(state.exDeleted)) state.exDeleted = {};
  const saveLocal = () => { try { localStorage.setItem(KEY, JSON.stringify(state)); } catch (e) { /* storage full or blocked */ } };
  // 変更を保存：この端末に保存し、変わった店舗に、更新時刻を付け、サーバーへ送る（他の端末に、すぐ、反映される）
  const save = () => { window.M1Sync.touch(state); saveLocal(); window.M1Sync.schedule(); };
  // 削除した店舗は、30日間、「削除した店舗」に残す（trashedAt を付けるだけ。同期の仕組みに、そのまま、乗る）。30日を過ぎたら、完全に消す
  const TRASH_DAYS = 30, DAY_MS = 86400000;
  const live = () => state.stores.filter((s) => !s.trashedAt);
  const trashed = () => state.stores.filter((s) => s.trashedAt).sort((a, b) => b.trashedAt - a.trashedAt);
  function normalizeTrash() {   // 期限切れを、完全に消す／使える店舗が、1つもないときは、いちばん新しく削除した店舗を、戻す（なければ、新しく作る）。変えたら true
    let changed = false;
    const now = Date.now();
    for (const t of trashed()) if (now - t.trashedAt > TRASH_DAYS * DAY_MS) { state.stores = state.stores.filter((x) => x.id !== t.id); state.deleted[t.id] = now; dropExamplesOf(t.id); changed = true; }
    if (!live().length) { const t = trashed()[0]; if (t) delete t.trashedAt; else state.stores.push(newStore({ createdAt: now })); changed = true; }
    if (!live().some((x) => x.id === state.currentStoreId)) { state.currentStoreId = live()[0].id; changed = true; }
    return changed;
  }
  function restoreStore(id) {
    const t = state.stores.find((x) => x.id === id); if (!t || !t.trashedAt) return;
    delete t.trashedAt; ui.sel = t.id; save(); render(false); toast('店舗を、元に戻しました。');
  }
  /* ---------- お手本（返信をつくるとき、AIに、書き方の参考として、見せる。店舗ごとに20件まで） ---------- */
  /* ---------- 直した文の比較（AIの元の案 ↔ 直した文）。文字ごとの、差分（最長共通部分列） ---------- */
  function diffSegments(a, b) {   // 戻り値：{ segs: [['=' | '-' | '+', 文字列]...], lcs } ／ 長すぎるとき（約4,000字×1,000字を超える）は null
    const A = [...String(a || '')], B = [...String(b || '')]; const n = A.length, m = B.length;
    if (n * m > 4000000) return null;
    const W = m + 1; const L = new Uint16Array((n + 1) * W);
    for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i * W + j] = A[i] === B[j] ? L[(i + 1) * W + j + 1] + 1 : Math.max(L[(i + 1) * W + j], L[i * W + j + 1]);
    const segs = []; const push = (t, c) => { const last = segs[segs.length - 1]; if (last && last[0] === t) last[1] += c; else segs.push([t, c]); };
    let i = 0, j = 0;
    while (i < n && j < m) { if (A[i] === B[j]) { push('=', A[i]); i++; j++; } else if (L[(i + 1) * W + j] >= L[i * W + j + 1]) { push('-', A[i]); i++; } else { push('+', B[j]); j++; } }
    while (i < n) push('-', A[i++]); while (j < m) push('+', B[j++]);
    return { segs, lcs: L[0] };
  }
  function editPercent(a, b) { const mx = Math.max([...String(a || '')].length, [...String(b || '')].length); if (!mx) return 0; const d = diffSegments(a, b); return d ? Math.round(100 * (1 - d.lcs / mx)) : 100; }
  window.M1Diff = { diffSegments, editPercent };
  function diffBoxHtml(h) {
    const d = diffSegments(h.orig, h.reply);
    const left = d ? d.segs.filter((s) => s[0] !== '+').map((s) => (s[0] === '-' ? `<del>${esc(s[1])}</del>` : esc(s[1]))).join('') : esc(h.orig);
    const right = d ? d.segs.filter((s) => s[0] !== '-').map((s) => (s[0] === '+' ? `<ins>${esc(s[1])}</ins>` : esc(s[1]))).join('') : esc(h.reply);
    const meta = [h.cand ? `${esc(h.cand)}案${h.rec ? '（おすすめ）' : ''}を選択` : '', h.editPct != null ? `変更 約${Number(h.editPct) || 0}%` : '', h.regen ? `つくり直し ${Number(h.regen) || 0}回` : ''].filter(Boolean).join(' ／ ');
    return `<div class="diff-box" hidden><p class="muted small">${meta}</p><div class="diff-cols"><div><strong class="small">AIの元の案</strong><p class="reply-text">${left}</p></div><div><strong class="small">直した文（コピーした返信）</strong><p class="reply-text">${right}</p></div></div></div>`;
  }
  const EX_MAX = 20;
  const clip = (t, n) => { const a = [...String(t || '').replace(/\s+/g, ' ')]; return a.length > n ? a.slice(0, n).join('') + '…' : a.join(''); };
  const examplesOf = (storeId) => state.examples.filter((e) => e.storeId === storeId).sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
  const findExample = (storeId, reply) => state.examples.find((e) => e.storeId === storeId && e.reply === String(reply || '').trim());
  function addExample({ storeId, rating, review, reply }) {   // 'ok'｜'dup'（すでに登録）｜'full'（20件）｜'empty'（入力が、足りない）
    review = String(review || '').trim(); reply = String(reply || '').trim(); rating = Number(rating);
    if (!review || !reply || !(rating >= 1 && rating <= 5)) return 'empty';
    if (findExample(storeId, reply)) return 'dup';
    if (examplesOf(storeId).length >= EX_MAX) return 'full';
    state.examples.unshift({ id: uid(), storeId, rating, review: review.slice(0, 1000), reply: reply.slice(0, 1000), createdAt: Date.now() });
    save(); return 'ok';
  }
  function removeExample(id) { const i = state.examples.findIndex((e) => e.id === id); if (i < 0) return null; const [e] = state.examples.splice(i, 1); state.exDeleted[e.id] = Date.now(); save(); return e; }
  function dropExamplesOf(storeId) { const now = Date.now(); for (const e of state.examples) if (e.storeId === storeId) state.exDeleted[e.id] = now; state.examples = state.examples.filter((e) => e.storeId !== storeId); }
  // 履歴の返信も、参考にする（店舗ごとのスイッチ。既定は、オン＝項目がないときも、オン）。この店舗の、新しい50件
  const HIST_REF_MAX = 50;
  const useHistory = (s) => !s || s.useHistory !== false;
  function historyRefs(store) {
    if (!useHistory(store)) return [];
    return state.history.filter((h) => h.storeId === store.id && h.review && h.reply).slice().sort((a, b) => String(b.date).localeCompare(String(a.date))).slice(0, HIST_REF_MAX)
      .map((h) => ({ rating: h.rating, review: h.review, reply: h.reply, mood: (MOODS[h.mood] || {}).id || null, date: h.date }));
  }
  const refsText = (r) => { if (!r || !(r.examples || r.history)) return 'なし'; return [r.examples ? `お手本${r.examples}件` : '', r.history ? `履歴${r.history}件` : ''].filter(Boolean).join('・'); };
  const EX_NOTE = 'お手本は、返信をつくるとき、この店舗の、似た口コミのものを、最大3件、AIに見せて、書き方（長さ・段落・結び・店名の入れ方など）の参考にします。お手本の中の事実・約束は、使いません。お客様の個人名・連絡先が入っていないものを、登録してください。';
  const EX_MSG = { full: 'お手本は、1店舗20件までです。店舗設定で、不要なものを、外してください。', dup: 'この返信は、すでに、お手本に、登録されています。', empty: '星・口コミ・返信を、入力してください。' };
  const curStore = () => live().find((s) => s.id === state.currentStoreId) || live()[0];
  const trashFixed = normalizeTrash();   // 画面の準備より、先に、整える（使える店舗が、1つもない状態で、開いても、止まらない）

  // 画面だけの一時状態
  const ui = { draft: null, results: null, status: 'idle', hf: { q: '', store: 'all', stars: 'all' }, sel: null, copiedIdx: -1, menu: false };
  function resetDraft(keepReview) {
    const s = curStore();
    ui.draft = { review: keepReview ? ui.draft.review : '', rating: keepReview ? ui.draft.rating : 0, mood: s.mood, useKw: true };
  }
  resetDraft(false);

  /* ---------- toast / confirm ---------- */
  let toastTimer;
  function toast(msg, action) {
    const t = $('#toast');
    t.innerHTML = `<span>${esc(msg)}</span>${action ? `<button type="button" id="toast-act">${esc(action.label)}</button>` : ''}`;
    t.classList.add('show');
    if (action) $('#toast-act').addEventListener('click', () => { action.fn(); t.classList.remove('show'); });
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => t.classList.remove('show'), action ? 6000 : 3500);
  }
  function confirmDialog(title, body, okLabel) {
    return new Promise((resolve) => {
      const d = $('#confirm');
      $('#confirm-title').textContent = title;
      $('#confirm-body').textContent = body;
      $('#confirm-ok').textContent = okLabel || '削除する';
      d.addEventListener('close', () => resolve(d.returnValue === 'ok'), { once: true });
      d.showModal();
    });
  }

  /* ---------- routing ---------- */
  const ROUTES = {
    login: { title: 'ログイン', render: viewLogin },
    reply: { title: '返信をつくる', render: viewReply },
    history: { title: '履歴', render: viewHistory },
    settings: { title: '店舗設定', render: viewSettings },
  };
  const go = (name) => { location.hash = '#/' + name; };
  function currentRoute() {
    const r = (location.hash.replace(/^#\/?/, '') || '').split('?')[0];
    if (!state.user) return 'login';
    if (r === 'login' || !ROUTES[r]) return 'reply';
    return r;
  }
  function render(focusTitle = true) {
    const name = currentRoute();
    const app = $('#app');
    ui.menu = false;
    if (name === 'login') {
      app.innerHTML = viewLogin();
    } else {
      app.innerHTML = shell(name);
      $('#view').innerHTML = ROUTES[name].render();
      afterRender(name);
    }
    document.title = `${ROUTES[name].title} | 口コミ返信メーカー`;
    if (focusTitle) { const h = $('h1', app); if (h) { h.tabIndex = -1; h.focus({ preventScroll: true }); window.scrollTo(0, 0); } }
  }
  window.addEventListener('hashchange', () => render());

  /* ---------- shell ---------- */
  function shell(active) {
    const link = (r, ic, label) => `<a href="#/${r}" ${active === r ? 'aria-current="page"' : ''}>${icon(ic)}<span>${label}</span></a>`;
    return `
    <div class="shell">
      <aside class="sidebar">
        <a class="brand" href="#/reply">${LOGO}<span>口コミ返信メーカー</span></a>
        <nav class="nav" aria-label="メインメニュー">${link('reply', 'msg', '返信をつくる')}${link('history', 'clock', '履歴')}${link('settings', 'sliders', '店舗設定')}</nav>
        <div class="side-foot"><span class="muted small">ログイン中：${esc(state.user ? state.user.id : '')}</span><button type="button" class="btn btn-outline side-btn" data-action="open-pw">パスワードを変更</button><button type="button" class="btn btn-outline side-btn" data-action="logout">ログアウト</button><span class="muted small" id="sync-status" role="status" aria-live="polite">${syncText(window.M1Sync.status())}</span></div>
      </aside>
      <div class="content">
        <div class="topbar">
          <a class="brand" href="#/reply">${LOGO}<span>口コミ返信メーカー</span></a>
          <div class="switcher" id="switcher">${switcherHtml()}</div>
        </div>
        <main id="main"><div id="view" style="display:contents"></div></main>
      </div>
    </div>`;
  }
  function switcherHtml() {
    const s = curStore();
    const items = live().map((x) => `<button type="button" data-action="pick-store" data-id="${esc(x.id)}" aria-current="${x.id === s.id}"><strong class="small">${esc(x.name || '（店舗名未入力）')}</strong><span class="muted small">${x.kwArea && x.kwArea[0] ? esc(x.kwArea[0]) : '地域未設定'}</span></button>`).join('');
    return `<button type="button" class="btn btn-secondary switcher-btn" data-action="toggle-menu" aria-expanded="${ui.menu}" aria-controls="store-menu" aria-label="店舗を切り替える。現在：${esc(s.name || '未入力')}"><span class="muted" style="font-weight:500">店舗</span><span>${esc(s.name || '（未入力）')}</span>${icon('chev')}</button>
      <div class="menu" id="store-menu" ${ui.menu ? '' : 'hidden'}>${items}<a href="#/settings">${icon('plus')}&nbsp;店舗を追加・設定</a></div>`;
  }
  function refreshSwitcher() { const el = $('#switcher'); if (el) el.innerHTML = switcherHtml(); }

  /* ---------- Login ---------- */
  /* ---------- ログイン・ログアウト（サイト自身のログイン。api/auth.php） ---------- */
  async function authApi(method, body) {
    const r = await fetch('api/auth.php', { method, credentials: 'same-origin', headers: method === 'POST' ? { 'Content-Type': 'application/json', 'X-M1': '1' } : { 'X-M1': '1' }, body: body ? JSON.stringify(body) : undefined });
    let j = null; try { j = await r.json(); } catch (e) { /* ignore */ }
    return { status: r.status, json: j };
  }
  async function checkAuth() {   // ok（ログイン中）／none（ログインしていない）／offline（サーバーに、つながらない）
    try { const r = await authApi('GET'); if (r.status === 200 && r.json && r.json.user) return { status: 'ok', user: r.json.user }; return { status: r.status === 401 ? 'none' : 'offline' }; }
    catch (e) { return { status: 'offline' }; }
  }
  function viewLogin() {
    const msg = ui.loginMsg || '';
    return `
    <div class="auth">
      <section class="auth-hero" aria-label="サービス紹介">
        <div class="brand" style="font-size:22px"><span style="display:contents">${LOGO}</span>口コミ返信メーカー</div>
        <h1>クチコミ返信を、<br>1分で終わらせる。</h1>
        <ul>
          <li>${icon('check')}クチコミを貼ると、返信文を3件自動で作成</li>
          <li>${icon('check')}店舗の紹介文・キーワードを、自然に反映</li>
          <li>${icon('check')}複数店舗をワンタップで切り替え</li>
        </ul>
        <div class="auth-owner"><span class="auth-powered">powered by</span><img class="auth-logo" src="img/ponchan-logo.png" alt="ぽんちゃ株式会社" width="130" height="21"></div>
      </section>
      <section class="card auth-card stack" aria-labelledby="login-h">
        <h2 id="login-h" style="font-size:20px">ログイン</h2>
        <p class="notice" id="login-msg" role="alert" ${msg ? '' : 'hidden'}>${icon('alert')}<span>${esc(msg)}</span></p>
        <form id="login-form" class="stack" novalidate style="gap:16px">
          <div class="field"><label for="login-id">ID</label>
            <input class="input" id="login-id" type="text" inputmode="text" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false" aria-describedby="id-err">
            <p class="error" id="id-err" hidden></p></div>
          <div class="field"><label for="pw">パスワード</label>
            <div class="pw"><input class="input" id="pw" type="password" autocomplete="current-password" aria-describedby="pw-err">
              <button type="button" data-action="toggle-pw" aria-controls="pw" aria-pressed="false">表示</button></div>
            <p class="error" id="pw-err" hidden></p></div>
          <button class="btn btn-primary btn-lg" type="submit" id="login-btn">ログイン</button>
        </form>
        <p class="small muted">ログイン状態は、最長30日間、保たれます。共用のパソコン・スマホでは、使い終わったら、必ず、ログアウトしてください。</p>
        <p class="small muted">IDやパスワードが、分からないときは、管理者（代表）に、連絡してください。</p>
      </section>
    </div>`;
  }
  function showLogin(msg = '') { state.user = null; ui.loginMsg = msg; if (location.hash !== '#/login') location.hash = '#/login'; render(false); }
  function onSessionLost() {   // ログインの有効期限が、切れた（別の端末で、パスワードが、変えられた場合も）。この端末の、保存していない変更は、残す
    if (!state.user) return;
    window.M1Sync.stop(); showLogin('ログインの有効期限が、切れました。もう一度、ログインしてください。');
  }
  window.addEventListener('m1-auth-lost', onSessionLost);
  async function submitLogin() {
    const idEl = $('#login-id'), pw = $('#pw'), msg = $('#login-msg'), btn = $('#login-btn');
    const setErr = (input, errEl, m) => { input.setAttribute('aria-invalid', m ? 'true' : 'false'); errEl.hidden = !m; errEl.innerHTML = m ? icon('alert') + esc(m) : ''; return !!m; };
    const bad = [setErr(idEl, $('#id-err'), !idEl.value.trim() ? 'IDを入力してください。' : ''), setErr(pw, $('#pw-err'), !pw.value ? 'パスワードを入力してください。' : '')];
    if (bad.some(Boolean)) { (bad[0] ? idEl : pw).focus(); return; }
    btn.disabled = true; btn.textContent = 'ログイン中…'; msg.hidden = true;
    try {
      const r = await authApi('POST', { action: 'login', user: idEl.value.trim(), password: pw.value });
      if (r.status === 200) { pw.value = ''; location.hash = '#/reply'; location.reload(); return; }   // ログイン後は、読み直して、最初から、始める（別の利用者の、データが、混ざらない）
      msg.hidden = false; msg.innerHTML = icon('alert') + '<span>' + esc((r.json && r.json.error && r.json.error.message) || 'ログインできませんでした') + '</span>';
      pw.value = ''; pw.focus();
    } catch (e) { msg.hidden = false; msg.innerHTML = icon('alert') + '<span>サーバーに、つながりません。通信の状態を、確認して、もう一度、お試しください。</span>'; }
    btn.disabled = false; btn.textContent = 'ログイン';
  }
  async function doLogout() {
    let ok = true;   // サーバーに、保存できていない変更が、あれば、確認する
    try { await window.M1Sync.sync(); for (let i = 0; i < 25 && window.M1Sync.status() === 'syncing'; i++) await new Promise(r => setTimeout(r, 200)); ok = window.M1Sync.status() === 'synced'; } catch (e) { ok = false; }
    if (!ok && !(await confirmDialog('保存できていない変更があります', 'いま、ログアウトすると、この端末の、まだサーバーに保存できていない変更は、失われます。', 'ログアウトする'))) return;
    try { await authApi('POST', { action: 'logout' }); } catch (e) { /* サーバーに、つながらなくても、この端末の、データは、消す */ }
    localStorage.removeItem(KEY); localStorage.removeItem(REV_KEY); localStorage.removeItem(USER_KEY);   // 共用の端末で、次の人に、前の人の、店舗・履歴が、見えないように
    location.hash = '#/login'; location.reload();
  }
  function openPwDialog() {   // パスワード変更の入力（小さなウィンドウ）。パソコンは、左下のボタン。スマホは、店舗設定の「アカウント」のボタン
    const old = $('#pw-dialog'); if (old) old.remove();
    const d = document.createElement('dialog'); d.id = 'pw-dialog'; d.className = 'dialog'; d.setAttribute('aria-labelledby', 'pwd-title');
    d.innerHTML = `<form id="pw-form" class="stack" novalidate autocomplete="off" style="gap:12px">
      <h2 id="pwd-title" class="dialog-title">パスワードを変更する</h2>
      <p class="muted small">ログイン中のID：<strong>${esc(state.user ? state.user.id : '')}</strong>。変更すると、ほかの端末は、ログアウトされます。</p>
      <div class="field"><label for="pwc-cur">現在のパスワード</label><input class="input" id="pwc-cur" type="password" autocomplete="current-password"></div>
      <div class="field"><label for="pwc-new">新しいパスワード（8文字以上）</label><input class="input" id="pwc-new" type="password" autocomplete="new-password"></div>
      <div class="field"><label for="pwc-cf">新しいパスワード（確認）</label><input class="input" id="pwc-cf" type="password" autocomplete="new-password"></div>
      <p id="pwc-msg" role="alert" hidden></p>
      <div class="dialog-actions" style="margin-top:4px"><button type="button" class="btn btn-secondary" data-action="close-pw">閉じる</button><button class="btn btn-primary" type="submit" id="pwc-btn">パスワードを変更する</button></div>
    </form>`;
    document.body.appendChild(d); d.addEventListener('close', () => d.remove());
    d.showModal(); const c = $('#pwc-cur'); if (c) c.focus();
  }
  function closePwDialog() { const d = $('#pw-dialog'); if (!d) return; try { d.close(); } catch (e) { /* ignore */ } d.remove(); }
  async function submitPwChange() {
    const cur = $('#pwc-cur'), nx = $('#pwc-new'), cf = $('#pwc-cf'), out = $('#pwc-msg'), btn = $('#pwc-btn');
    const say = (m, ok) => { out.hidden = false; out.className = ok ? 'small' : 'error'; out.style.color = ok ? 'var(--brand)' : ''; out.innerHTML = (ok ? '' : icon('alert')) + esc(m); };
    if (!cur.value) { say('現在のパスワードを入力してください。'); cur.focus(); return; }
    if ([...nx.value].length < 8) { say('新しいパスワードは、8文字以上にしてください。'); nx.focus(); return; }
    if (nx.value !== cf.value) { say('新しいパスワードと、確認用が、一致しません。'); cf.focus(); return; }
    btn.disabled = true; btn.textContent = '変更中…';
    try {
      const r = await authApi('POST', { action: 'change_password', current: cur.value, next: nx.value });
      if (r.status === 200) { cur.value = nx.value = cf.value = ''; say('パスワードを変更しました。ほかの端末は、ログアウトされます。', true); toast('パスワードを変更しました。ほかの端末は、ログアウトされます。'); setTimeout(closePwDialog, 1800); }
      else say((r.json && r.json.error && r.json.error.message) || '変更できませんでした');
    } catch (e) { say('サーバーに、つながりません。通信の状態を、確認して、もう一度、お試しください。'); }
    btn.disabled = false; btn.textContent = 'パスワードを変更する';
  }

  /* ---------- Reply ---------- */
  function viewReply() {
    const s = curStore();
    const d = ui.draft;
    const tagsOf = (arr) => (arr || []).filter(Boolean).map((k) => `<span class="tag">${esc(k)}</span>`).join('') || '<span class="muted small">未設定</span>';
    return `
    <div class="page-head"><h1>クチコミを貼るだけで、返信文を3件つくります</h1>
      <p class="muted">${esc(s.name || '（店舗名未入力）')}の返信をつくります。店舗は右上で切り替えられます。</p></div>
    <div class="grid-2">
      <form class="card stack" id="reply-form" novalidate aria-labelledby="in-h">
        <h2 id="in-h">クチコミの内容と返信の仕上がり</h2>
        <fieldset class="field rating-field"><legend>星評価（お客様がつけた評価）</legend>
          <div class="rating-row">
            <div class="stars" id="stars" role="group" aria-label="星評価を選ぶ">${[1, 2, 3, 4, 5].map((n) => `<button type="button" class="star" data-action="rate" data-n="${n}" aria-label="星${n}つ" aria-pressed="false">${icon('star')}</button>`).join('')}</div>
            <div class="rating-val" id="rating-hint" aria-live="polite"></div>
          </div>
          <p class="error" id="rating-err" role="alert" hidden></p>
        </fieldset>
        <div class="field">
          <div class="label-row"><label for="review">クチコミ本文</label><span class="row label-actions"><button type="button" class="btn btn-outline" data-action="clear-form">${icon('clear')}クリア</button><button type="button" class="btn btn-outline" data-action="paste">${icon('paste')}貼り付け</button></span></div>
          <textarea class="textarea" id="review" rows="6" placeholder="ここにお客様のクチコミを貼り付けてください" aria-describedby="review-help review-err">${esc(d.review)}</textarea>
          <p class="help" id="review-help">Googleビジネスプロフィールのクチコミをそのまま貼り付けられます。口コミの内容と店舗設定は、返信案の作成のため、AI（Google Gemini）に送信されます。個人名・連絡先などは、入れないでください。</p>
          <p class="error" id="review-err" hidden></p>
        </div>
        <div class="form-sep"><fieldset class="field"><legend>返信の雰囲気</legend>
          <div class="chips">${MOODS.map((m, i) => `<button type="button" class="chip" data-action="mood" data-i="${i}" aria-pressed="false">${m.label}</button>`).join('')}</div>
          <p class="help" id="mood-note" hidden>星3以下のクチコミには、明るすぎる表現を落ち着いた表現に調整します。</p>
        </fieldset></div>
        <p class="help">返信の長さ：<strong>最大${MAX_REPLY_LEN}文字</strong>。口コミの内容に合わせて、自然な長さになります（不自然に、引き延ばしません）。</p>
        <div class="box" id="kw-box">
          <div class="row" style="gap:6px;align-items:center"><strong class="small" style="min-width:8.5em">地域キーワード</strong>${tagsOf(s.kwArea)}</div>
          <div class="row" style="gap:6px;align-items:center"><strong class="small" style="min-width:8.5em">MEOキーワード</strong>${tagsOf(s.kwMeo)}</div>
          <p class="help">店舗設定のキーワードを、返信に、自然に入れます（低評価のクチコミでは、お詫びのあとの最後に、控えめに）。<a href="#/settings">編集</a></p>
        </div>
      </form>
      <div class="stack" style="gap:16px">
        <div class="gen-bar"><button class="btn btn-primary btn-lg" type="submit" form="reply-form" id="gen-btn">${icon('spark')}返信を3件つくる</button></div>
        <section aria-labelledby="out-h" aria-live="polite" class="stack" style="gap:16px" id="results-wrap">${resultsHtml()}</section>
      </div>
    </div>`;
  }
  function resultsHtml() {
    const head = (extra) => `<div class="row row-between"><h2 id="out-h">返信案を選んでコピー</h2>${extra || ''}</div>`;
    if (ui.status === 'loading') return head() + `<div class="replies" aria-busy="true"><span class="sr-only">返信案を作成しています</span><div class="skeleton"></div><div class="skeleton"></div><div class="skeleton" style="height:110px"></div></div>`;
    if (ui.status === 'held' && ui.hold) {
      return head() + `<div class="empty" role="alert"><strong>${icon('alert')}返信案は、作りません（人の確認が必要です）</strong><span class="muted">${esc(ui.hold.reason)}</span><span class="muted">この口コミには、店舗の責任者が、事実を確認したうえで、ご自身で、返信してください。誤った返信は、トラブルの原因になります。</span></div>`;
    }
    if (ui.status === 'done' && ui.results) {
      const d = ui.resultMeta;
      return head(`<button type="button" class="btn btn-outline" data-action="regen">もう一度つくり直す</button>`) +
        (ui.factCheck ? `<div class="empty" role="alert" style="text-align:left"><strong>${icon('alert')}事実の確認が必要な口コミです</strong><span class="muted">${esc((ui.factCheck.reasons || []).join('、') || '店舗にしか分からない事実が、関わっています')}</span><span class="muted">下の返信案は、事実に踏み込まず、お詫びと受け止めだけにしています。投稿の前に、事実を確認し、必要なら、書き直してください。返金・補償・原因などは、書かないでください。</span></div>` : '') +
        `<p class="muted small">雰囲気：${MOODS[d.mood].label} ／ 長さ：最大${MAX_REPLY_LEN}文字 ／ キーワード：${d.kwApplied ? 'あり' : 'なし'} ／ 参考：${refsText(d.refs)}</p>
        <div class="replies">${ui.results.map((r, i) => `
          <article class="reply${r.recommended ? ' is-rec' : ''}${r.warn ? ' has-warn' : ''}" data-idx="${i}">
            <div class="row row-between" style="gap:8px"><div class="row" style="gap:10px"><span class="badge" aria-hidden="true">${r.tag}</span><strong>${esc(r.title)}</strong>${r.recommended ? '<span class="tag">おすすめ</span>' : ''}</div><span class="muted small" data-count>${r.text.replace(/\n/g, '').length}文字</span></div>
            <div data-body><p class="reply-text">${esc(r.text)}</p></div>
            ${r.warn ? `<p class="reply-warn" role="note">${icon('alert')}<span>${esc(r.warn)}</span></p>` : ''}
            <div class="row" style="gap:8px">
              <button type="button" class="btn btn-primary" data-action="copy" data-i="${i}">${icon('copy')}<span>この返信をコピー</span></button>
              <button type="button" class="btn btn-secondary" data-action="edit" data-i="${i}" aria-pressed="false">${icon('edit')}編集して使う</button>
              <button type="button" class="btn btn-outline" data-action="example" data-i="${i}" aria-pressed="${findExample(d.storeId, r.text) ? 'true' : 'false'}"><span>${findExample(d.storeId, r.text) ? 'お手本に登録済み' : 'お手本にする'}</span></button>
            </div>
          </article>`).join('')}</div>
        <p class="muted small">コピーした文章は、Googleビジネスプロフィールの返信欄に貼り付けて投稿してください。コピーした返信は「履歴」に保存されます。</p>`;
    }
    return head() + `<div class="empty"><strong>ここに返信案が3件表示されます</strong><span class="muted">左のフォームにクチコミを入れて「返信を3件つくる」を押してください。</span></div>`;
  }
  function syncForm() {
    const d = ui.draft;
    $$('#stars .star').forEach((b) => { const on = +b.dataset.n <= d.rating; b.classList.toggle('on', on); b.setAttribute('aria-pressed', String(+b.dataset.n === d.rating)); });
    const h = $('#rating-hint'); if (h) h.innerHTML = d.rating ? `<strong>星${d.rating}</strong><span class="muted">／5　${RATING_HINT[d.rating - 1]}</span>` : '<span class="muted">星を選んでください</span>';
    $$('[data-action="mood"]').forEach((b) => b.setAttribute('aria-pressed', String(+b.dataset.i === d.mood)));
    const low = d.rating > 0 && d.rating <= 3;
    const mn = $('#mood-note'); if (mn) mn.hidden = !(low && (d.mood === 1 || d.mood === 3));
  }
  function refreshResults() { const el = $('#results-wrap'); if (el) el.innerHTML = resultsHtml(); }

  async function runGenerate() {
    const d = ui.draft;
    const err = $('#review-err'), ta = $('#review');
    const rerr = $('#rating-err'); let first = null;   // 星の未選択・本文の未入力：両方、示して、ページの上にある方へ、移る
    if (!d.rating) { rerr.hidden = false; rerr.innerHTML = icon('alert') + '星評価（お客様がつけた評価）を選んでください。'; first = $('#stars .star'); } else rerr.hidden = true;
    if (!d.review.trim()) { ta.setAttribute('aria-invalid', 'true'); err.hidden = false; err.innerHTML = icon('alert') + 'クチコミ本文を入力してください。'; first = first || ta; } else { ta.setAttribute('aria-invalid', 'false'); err.hidden = true; }
    if (first) { first.focus(); return; }
    const btn = $('#gen-btn'); btn.disabled = true; btn.innerHTML = '作成中…';
    ui.status = 'loading'; ui.copiedIdx = -1; refreshResults();
    try {
      const store = curStore();
      const res = await window.generateReplies({ store, examples: examplesOf(store.id), history: historyRefs(store), review: d.review, rating: d.rating, mood: MOODS[d.mood].id, maxLen: MAX_REPLY_LEN, useKw: d.useKw });
      ui.results = res; ui.status = 'done'; ui.factCheck = res.factCheck || null;
      ui.resultMeta = { regen: ui.regen || 0, refs: res.refs || null, mood: d.mood, kwApplied: d.useKw && !!(store.kwArea[0] || store.kwMeo[0]), rating: d.rating, review: d.review, storeId: store.id };
    } catch (e) {
      if (e && e.held) { ui.status = 'held'; ui.hold = e.held; }
      else { ui.status = 'idle'; if (!(e && e.userMessage)) console.error('返信の作成で、予期しないエラー：', e); toast((e && e.userMessage) || ('返信案を作成できませんでした（原因：' + String((e && (e.name + '：' + e.message)) || '不明').slice(0, 140) + '）。もう一度お試しください。')); }
    }
    btn.disabled = false; btn.innerHTML = icon('spark') + '返信を3件つくる';
    refreshResults();
    if (ui.status === 'done' && window.matchMedia('(max-width: 1023px)').matches) $('#results-wrap').scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  async function copyReply(i, btn) {
    const card = btn.closest('.reply');
    const ta = $('textarea', card);
    const text = ta ? ta.value : ui.results[i].text;
    try { await navigator.clipboard.writeText(text); } catch (e) {
      const t = document.createElement('textarea'); t.value = text; document.body.appendChild(t); t.select();
      try { document.execCommand('copy'); } catch (e2) { /* ignore */ } t.remove();
    }
    const m = ui.resultMeta;
    if (!state.history.some((h) => h.reply === text && h.review === m.review)) {
      const r0 = ui.results[i] || {}; const orig = String(r0.text || ''); const edited = !!orig && text.trim() !== orig.trim();   // 直したか（AIの元の案と、コピーした文が、違うか）
      state.history.unshift({ id: uid(), storeId: m.storeId, date: new Date().toISOString(), rating: m.rating, review: m.review, reply: text, mood: m.mood, cand: r0.tag || null, rec: !!r0.recommended, regen: m.regen || 0, ...(edited ? { edited: true, orig: orig.slice(0, 1000), editPct: editPercent(orig, text) } : {}) });
      state.history = state.history.slice(0, 200); save();
    }
    $$('[data-action="copy"]').forEach((b) => { b.classList.remove('is-done'); $('span', b).textContent = 'この返信をコピー'; });
    btn.classList.add('is-done'); $('span', btn).textContent = 'コピーしました'; btn.querySelector('svg').innerHTML = IC.check;
    toast('コピーしました。Googleビジネスプロフィールの返信欄に貼り付けてください。');
  }
  function toggleEdit(i, btn) {
    const card = btn.closest('.reply'); const body = $('[data-body]', card);
    const editing = btn.getAttribute('aria-pressed') === 'true';
    if (!editing) {
      body.innerHTML = `<label class="sr-only" for="edit-${i}">返信文を編集</label><textarea class="textarea" id="edit-${i}">${esc(ui.results[i].text)}</textarea>`;
      const ta = $('textarea', body); ta.focus();
      ta.addEventListener('input', () => { $('[data-count]', card).textContent = ta.value.replace(/\n/g, '').length + '文字'; });
      btn.setAttribute('aria-pressed', 'true'); btn.lastChild.textContent = '編集を終える';
    } else {
      const ta = $('textarea', body); ui.results[i].text = ta.value;
      body.innerHTML = `<p class="reply-text">${esc(ta.value)}</p>`;
      btn.setAttribute('aria-pressed', 'false'); btn.lastChild.textContent = '編集して使う';
    }
  }

  /* ---------- History ---------- */
  const fmtDate = (iso) => { const d = new Date(iso); return `${d.getMonth() + 1}月${d.getDate()}日`; };
  const storeName = (id) => (state.stores.find((s) => s.id === id) || { name: '（削除した店舗）' }).name || '（店舗名未入力）';
  function viewHistory() {
    const f = ui.hf;
    return `
    <div class="page-head"><h1>返信履歴</h1><p class="muted">コピーした返信が保存されます。あとから探してもう一度使えます。</p></div>
    <div class="row" style="align-items:stretch">
      <div class="field" style="flex:1 1 240px"><label class="sr-only" for="hq">キーワードで検索</label><input class="input" id="hq" type="search" placeholder="クチコミや返信の言葉で検索" value="${esc(f.q)}"></div>
      <div class="field"><label class="sr-only" for="hs">店舗で絞り込み</label><select class="select" id="hs"><option value="all">すべての店舗</option>${live().map((s) => `<option value="${esc(s.id)}" ${f.store === s.id ? 'selected' : ''}>${esc(s.name || '（店舗名未入力）')}</option>`).join('')}</select></div>
      <div class="seg" role="group" aria-label="星評価で絞り込み" style="min-width:260px">${[['all', 'すべて'], ['high', '星4〜5'], ['low', '星1〜3']].map(([v, l]) => `<button type="button" data-action="hstars" data-v="${v}" aria-pressed="${f.stars === v}">${l}</button>`).join('')}</div>
    </div>
    <p class="muted small" id="hcount" aria-live="polite"></p>
    <div class="list" id="hlist"></div>`;
  }
  function historyRows() {
    const f = ui.hf; const q = f.q.trim();
    const rows = state.history.filter((h) => (f.store === 'all' || h.storeId === f.store) && (f.stars === 'all' || (f.stars === 'high' ? h.rating >= 4 : h.rating <= 3)) && (!q || (h.review + h.reply).includes(q)));
    $('#hcount').textContent = `${rows.length}件`;
    $('#hlist').innerHTML = rows.length ? rows.map((h) => `
      <article class="item" data-id="${esc(h.id)}">
        <div class="meta"><span class="stars-n"><svg viewBox="0 0 24 24" aria-hidden="true">${IC.star}</svg>星${h.rating}</span><span>${esc(storeName(h.storeId))}</span><span>${fmtDate(h.date)}</span><span class="tag tag-soft">${MOODS[h.mood].label}</span>${h.edited && h.orig ? '<button type="button" class="tag tag-soft tag-btn" data-action="hdiff" aria-expanded="false">編集あり</button>' : ''}</div>
        <p class="muted small" style="overflow-wrap:anywhere">クチコミ：${esc(h.review)}</p>
        <p class="reply-text">${esc(h.reply)}</p>
        ${h.edited && h.orig ? diffBoxHtml(h) : ''}
        <div class="row" style="gap:8px">
          <button type="button" class="btn btn-primary" data-action="hcopy" data-id="${esc(h.id)}">${icon('copy')}<span>返信をコピー</span></button>
          <button type="button" class="btn btn-secondary" data-action="hredo" data-id="${esc(h.id)}">この内容でつくり直す</button>
          <button type="button" class="btn btn-outline" data-action="hexample" data-id="${esc(h.id)}" aria-pressed="${findExample(h.storeId, h.reply) ? 'true' : 'false'}">${findExample(h.storeId, h.reply) ? 'お手本に登録済み' : 'お手本にする'}</button>
          <button type="button" class="btn btn-text" data-action="hdel" data-id="${esc(h.id)}" aria-label="この履歴を削除">${icon('trash')}削除</button>
        </div>
      </article>`).join('')
      : state.history.length
        ? `<div class="empty"><strong>条件に合う履歴がありません</strong><span class="muted">検索や絞り込みを変えてみてください。</span></div>`
        : `<div class="empty"><strong>まだ履歴がありません</strong><span class="muted">返信をコピーすると、ここに保存されます。</span><a class="btn btn-outline" href="#/reply" style="margin-top:10px">返信をつくる</a></div>`;
  }

  /* ---------- Settings ---------- */
  function viewSettings() {
    if (!live().some((s) => s.id === ui.sel)) ui.sel = state.currentStoreId;
    return `
    <div class="page-head"><h1>店舗設定</h1><p class="muted">ここで登録した情報が、返信文に自然に反映されます。変更は自動で保存されます。</p></div>
    <div class="grid-2 grid-settings">
      <div class="store-tabs" id="store-tabs" role="group" aria-label="店舗一覧"></div>
      <div class="stack" id="store-form-wrap"></div>
    </div>`;
  }
  function storeTabs() {
    const L = live();
    const list = L.map((s) => `<button type="button" class="store-tab" data-action="sel-store" data-id="${esc(s.id)}" aria-pressed="${s.id === ui.sel}"><strong class="small">${esc(s.name || '（店舗名未入力）')}</strong><small>${esc((s.kwArea && s.kwArea[0]) || '地域未設定')}</small></button>`).join('')
      + `<button type="button" class="btn btn-outline" data-action="add-store" style="min-height:56px;flex:none">${icon('plus')}店舗を追加</button>`;
    // スマホ：店舗が増えても、プルダウンで選べる（タブが、横に、長く、並ばない）
    const sel = `<div class="store-select-row"><label class="sr-only" for="store-select">店舗を選ぶ</label><select class="select" id="store-select">${L.map((s) => `<option value="${esc(s.id)}" ${s.id === ui.sel ? 'selected' : ''}>${esc(s.name || '（店舗名未入力）')}${s.kwArea && s.kwArea[0] ? '（' + esc(s.kwArea[0]) + '）' : ''}</option>`).join('')}</select><button type="button" class="btn btn-outline" data-action="add-store">${icon('plus')}追加</button></div>`;
    $('#store-tabs').innerHTML = `<div class="store-tab-list">${list}</div>${sel}`;
  }
  function examplesCardHtml(s) {
    const list = examplesOf(s.id);
    const rows = list.map((e) => `<li class="ex-item"><div class="meta"><span class="stars-n"><svg viewBox="0 0 24 24" aria-hidden="true">${IC.star}</svg>星${e.rating}</span><span>${fmtDate(new Date(e.createdAt || 0).toISOString())}</span></div>
      <details><summary class="ex-sum"><span class="muted small">口コミ：</span>${esc(clip(e.review, 50))}<br><span class="muted small">返信：</span>${esc(clip(e.reply, 70))}</summary><p class="muted small" style="overflow-wrap:anywhere">口コミ：${esc(e.review)}</p><p class="reply-text">${esc(e.reply)}</p></details>
      <div class="row"><button type="button" class="btn btn-text" data-action="ex-del" data-id="${esc(e.id)}" style="color:var(--danger)">${icon('trash')}お手本から外す</button></div></li>`).join('');
    return `<section class="card stack" id="example-card" aria-labelledby="ex-h"><h2 id="ex-h">お手本（${list.length}／${EX_MAX}件）</h2>
      <p class="muted small">${EX_NOTE}</p>
      <label class="check" style="align-items:flex-start"><input type="checkbox" id="ex-usehist" ${useHistory(s) ? 'checked' : ''}><span>履歴の返信も、参考にする（この店舗の、新しい${HIST_REF_MAX}件。コピーした返信）</span></label>
      <p class="muted small" style="margin-top:-6px">登録したお手本が、先に選ばれます。履歴の口コミ・返信の本文も、AIへ送られます。不要な履歴・個人名の入った履歴は、「履歴」の画面で、削除してください。</p>
      ${list.length ? `<ul class="ex-list">${rows}</ul>` : '<p class="muted small">まだ、ありません。返信案の「お手本にする」ボタン、履歴の「お手本にする」ボタン、または、下の「貼り付けて追加」から、登録できます。</p>'}
      <details class="ex-add"><summary class="btn btn-outline">過去の口コミと返信を、貼り付けて追加</summary>
        <div class="stack" style="gap:12px;margin-top:12px">
          <div class="field"><label for="ex-rating">星の数（お客様がつけた評価）</label><select class="select" id="ex-rating"><option value="">選んでください</option><option value="5">星5</option><option value="4">星4</option><option value="3">星3</option><option value="2">星2</option><option value="1">星1</option></select></div>
          <div class="field"><label for="ex-review">口コミ</label><textarea class="textarea" id="ex-review" rows="4" maxlength="1000" placeholder="お客様の口コミを貼り付け"></textarea></div>
          <div class="field"><label for="ex-reply">店舗の返信（お手本にしたい返信）</label><textarea class="textarea" id="ex-reply" rows="5" maxlength="1000" placeholder="Googleビジネスプロフィールに、すでに返信した文を貼り付け"></textarea></div>
          <p id="ex-msg" role="alert" hidden></p>
          <div class="row"><button type="button" class="btn btn-primary" data-action="ex-add">お手本に追加する</button></div>
        </div></details></section>`;
  }
  function refreshExamples() { const el = $('#example-card'); const st = state.stores.find((x) => x.id === ui.sel); if (el && st) el.outerHTML = examplesCardHtml(st); }
  function trashHtml() {
    const tr = trashed(); const now = Date.now();
    const rows = tr.map((t) => { const left = Math.max(0, Math.ceil((t.trashedAt + TRASH_DAYS * DAY_MS - now) / DAY_MS)); const d = new Date(t.trashedAt); return `<li><div><strong class="small">${esc(t.name || '（店舗名未入力）')}</strong><br><span class="muted small">${d.getMonth() + 1}月${d.getDate()}日に削除／あと${left}日で、完全に消えます</span></div><div class="row" style="gap:8px"><button type="button" class="btn btn-secondary" data-action="restore-store" data-id="${esc(t.id)}">元に戻す</button><button type="button" class="btn btn-text" data-action="purge-store" data-id="${esc(t.id)}" style="color:var(--danger)">完全に削除</button></div></li>`; }).join('');
    return `<section class="card stack" aria-labelledby="trash-h"><h2 id="trash-h">削除した店舗</h2>${tr.length ? `<p class="muted small">削除から${TRASH_DAYS}日間は、ここに残り、元に戻せます。</p><ul class="trash-list">${rows}</ul>` : '<p class="muted small">削除した店舗は、ありません。</p>'}</section>`;
  }
  const INTRO_MAX = 1500;
  const introCount = (t) => { const n = [...String(t || '')].length; return `${n}／${INTRO_MAX}字（AIが、参考にするのは、${INTRO_MAX}字まで）`; };
  function fitIntro() {   // 書いた内容が、すべて見える高さに、自動で、広げる（スクロールしなくて済む）
    const t = $('#f-intro'); if (!t) return;
    t.style.height = 'auto'; if (t.scrollHeight > 0) t.style.height = (t.scrollHeight + 2) + 'px';
    const c = $('#intro-count'); if (c) c.textContent = introCount(t.value);
  }
  window.addEventListener('resize', fitIntro);
  function storeForm() {
    const s = state.stores.find((x) => x.id === ui.sel);
    $('#store-form-wrap').innerHTML = `
    <section class="card stack" aria-labelledby="sf-h">
      <div class="row row-between"><h2 id="sf-h">${esc(s.name || '新しい店舗')} の設定</h2><span class="small" style="color:var(--brand);font-weight:700" id="saved" aria-live="polite"></span></div>
      <div class="field"><label for="f-name">店舗名</label><input class="input" id="f-name" data-f="name" value="${esc(s.name)}" placeholder="例）駅前ビストロ" autocomplete="off"></div>
      <div class="field"><label for="f-intro">紹介文（お店の特徴・強み）</label><textarea class="textarea intro-area" id="f-intro" data-f="intro" rows="10" maxlength="1500" placeholder="お店の特徴や大切にしていることを書いてください" aria-describedby="intro-h intro-count">${esc(s.intro)}</textarea><p class="help" id="intro-count" aria-live="polite">${introCount(s.intro)}</p><p class="help" id="intro-h">返信をつくるとき、AIが参考にします。お客様が触れた話題とつながる語を選んで使います（文は、そのまま写しません）。事実だけを、書いてください。</p></div>
      ${kwBlock('area', '地域キーワード', '例）渋谷、渋谷駅、道玄坂', '地域を表す言葉（複数）。')}
      ${kwBlock('meo', 'MEOキーワード', '例）寿司、ランチ、個室', '検索されたい言葉（複数）。')}
      <p class="help">キーワードは、返信の結びなどに、<strong>自然に入れます</strong>（苦情・お詫びの返信では、最後に、控えめに）。口コミにない事実（受賞・人気など）は、足しません。</p>
      <div class="field"><label for="f-sign">署名（返信の末尾）</label><input class="input" id="f-sign" data-f="sign" value="${esc(s.sign)}" placeholder="例）駅前ビストロ スタッフ一同" autocomplete="off"></div>
      <div class="box" style="gap:16px">
        <fieldset class="field"><legend>返信の雰囲気（初期値）</legend><div class="chips">${MOODS.map((m, i) => `<button type="button" class="chip" data-action="def-mood" data-i="${i}" aria-pressed="${s.mood === i}">${m.label}</button>`).join('')}</div></fieldset>
      </div>
      <div class="row row-between"><button type="button" class="btn btn-text" data-action="del-store" style="color:var(--danger)" ${live().length < 2 ? 'disabled' : ''}>${icon('trash')}この店舗を削除</button></div>
    </section>
    ${examplesCardHtml(s)}
    ${trashHtml()}
    <section class="card stack account-card" aria-labelledby="acc-h"><h2 id="acc-h">アカウント</h2>
      <p>ログイン中のID：<strong>${esc(state.user ? state.user.id : '')}</strong></p>
      <p class="muted small">店舗の設定・履歴は、サーバーに保存され、同じIDでログインした、ほかの端末にも、反映されます。共用の端末では、使い終わったら、ログアウトしてください。</p>
      <div class="row" style="gap:8px"><button type="button" class="btn btn-secondary" data-action="logout">ログアウト</button></div>
      <div class="row"><button type="button" class="btn btn-outline" data-action="open-pw">パスワードを変更する</button></div>
    </section>`;
    kwList(); fitIntro(); setTimeout(fitIntro, 80);   // 描画の後（フォントの読み込み後も）、もう一度
  }
  const KW_KINDS = { area: { key: 'kwArea', max: 20 }, meo: { key: 'kwMeo', max: 20 } };
  function kwBlock(kind, label, ph, help) {
    return `<div class="field"><span class="label" id="kw-l-${kind}">${label}</span>
        <div class="chips" id="kw-list-${kind}" role="list" aria-labelledby="kw-l-${kind}"></div>
        <div class="row" style="gap:8px;flex-wrap:nowrap"><label class="sr-only" for="kw-new-${kind}">${label}を追加</label><input class="input" id="kw-new-${kind}" placeholder="${ph}（Enterで追加）" style="flex:1;min-width:0" autocomplete="off"><button type="button" class="btn btn-outline" data-action="add-kw" data-kind="${kind}">追加</button></div>
        <p class="help">${help}20個まで。「、」「,」で区切ると、まとめて追加できます。</p></div>`;
  }
  function kwList() {
    const s = state.stores.find((x) => x.id === ui.sel);
    for (const kind of Object.keys(KW_KINDS)) {
      const arr = s[KW_KINDS[kind].key];
      $('#kw-list-' + kind).innerHTML = arr.length ? arr.map((k, i) => `<span class="kw" role="listitem">${esc(k)}<button type="button" data-action="del-kw" data-kind="${kind}" data-i="${i}" aria-label="${esc(k)}を削除">${icon('plus').replace('M12 5v14M5 12h14', 'M6 6l12 12M18 6L6 18')}</button></span>`).join('') : '<span class="muted small">まだありません</span>';
    }
  }
  let savedTimer;
  function saved() {
    save(); const el = $('#saved'); if (!el) return;
    el.textContent = '保存しました'; clearTimeout(savedTimer); savedTimer = setTimeout(() => { el.textContent = ''; }, 1800);
  }
  function addKw(kind) {
    const k = KW_KINDS[kind]; if (!k) return;
    const inp = $('#kw-new-' + kind); const s = state.stores.find((x) => x.id === ui.sel);
    const items = [...new Set(inp.value.split(/[、，,\n]/).map((x) => x.trim()).filter(Boolean))];   // 区切りで、まとめて、追加できる
    if (!items.length) return;
    let added = 0, dup = 0, over = 0;
    for (const v of items) { if (s[k.key].includes(v)) dup++; else if (s[k.key].length >= k.max) over++; else { s[k.key].push(v); added++; } }
    inp.value = ''; kwList(); if (added) saved();
    if (dup) toast('同じキーワードは、追加しませんでした（' + dup + '件）。');
    if (over) toast('キーワードは' + k.max + '個までです（' + over + '件は、追加できませんでした）。');
    inp.focus();
  }

  function afterRender(name) {
    if (name === 'reply') syncForm();
    if (name === 'history') historyRows();
    if (name === 'settings') { storeTabs(); storeForm(); }
  }

  /* ---------- events ---------- */
  document.addEventListener('click', async (e) => {
    const t = e.target.closest('[data-action]');
    if (!t) { if (ui.menu && !e.target.closest('#switcher')) { ui.menu = false; refreshSwitcher(); } return; }
    const a = t.dataset.action; const d = ui.draft;
    switch (a) {
      case 'soon': toast('この機能は準備中です。'); break;
      case 'toggle-pw': { const p = $('#pw'); const show = p.type === 'password'; p.type = show ? 'text' : 'password'; t.textContent = show ? '隠す' : '表示'; t.setAttribute('aria-pressed', String(show)); break; }
      case 'logout': await doLogout(); break;
      case 'example': { const card = t.closest('.reply'); const ta = $('textarea', card); const text = (ta ? ta.value : ui.results[+t.dataset.i].text).trim(); const m = ui.resultMeta; const ex = findExample(m.storeId, text);
        if (ex) { removeExample(ex.id); t.setAttribute('aria-pressed', 'false'); $('span', t).textContent = 'お手本にする'; toast('お手本から、外しました。'); break; }
        const r = addExample({ storeId: m.storeId, rating: m.rating, review: m.review, reply: text });
        if (r === 'ok') { t.setAttribute('aria-pressed', 'true'); $('span', t).textContent = 'お手本に登録済み'; toast('お手本に登録しました。次の返信から、書き方の参考として、AIに見せます。個人名・連絡先が入っていないか、確認してください。'); } else toast(EX_MSG[r]);
        break; }
      case 'hexample': { const h = state.history.find((x) => x.id === t.dataset.id); if (!h) break; const ex = findExample(h.storeId, h.reply);
        if (ex) { removeExample(ex.id); toast('お手本から、外しました。'); } else { const r = addExample({ storeId: h.storeId, rating: h.rating, review: h.review, reply: h.reply }); toast(r === 'ok' ? 'お手本に登録しました。次の返信から、書き方の参考として、AIに見せます。個人名・連絡先が入っていないか、確認してください。' : EX_MSG[r]); }
        historyRows(); break; }
      case 'ex-add': { const msg = $('#ex-msg'); const r = addExample({ storeId: ui.sel, rating: $('#ex-rating').value, review: $('#ex-review').value, reply: $('#ex-reply').value });
        if (r === 'ok') { refreshExamples(); toast('お手本に追加しました。'); } else { msg.hidden = false; msg.className = 'error'; msg.innerHTML = icon('alert') + esc(EX_MSG[r]); }
        break; }
      case 'ex-del': { const e = removeExample(t.dataset.id); if (e) { refreshExamples(); toast('お手本から、外しました。', { label: '元に戻す', fn: () => { const r = addExample({ storeId: e.storeId, rating: e.rating, review: e.review, reply: e.reply }); if (r === 'ok') refreshExamples(); } }); } break; }
      case 'open-pw': openPwDialog(); break;
      case 'close-pw': closePwDialog(); break;
      case 'toggle-menu': ui.menu = !ui.menu; refreshSwitcher(); if (ui.menu) $('#store-menu button[aria-current="true"]').focus(); else $('.switcher-btn').focus(); break;
      case 'pick-store': {
        state.currentStoreId = t.dataset.id; save(); ui.menu = false;
        ui.results = null; ui.status = 'idle'; resetDraft(true); render(false);
        $('.switcher-btn').focus(); toast(`${curStore().name || '店舗'}に切り替えました。`); break;
      }
      case 'paste':
        try { const txt = await navigator.clipboard.readText(); if (txt) { $('#review').value = txt; d.review = txt; $('#review').focus(); } else toast('クリップボードが空です。'); }
        catch (err) { toast('貼り付けできませんでした。入力欄を長押し（または Ctrl+V）で貼り付けてください。'); }
        break;
      case 'clear-form': {
        const prev = { draft: Object.assign({}, d), results: ui.results, status: ui.status, hold: ui.hold, factCheck: ui.factCheck, meta: ui.resultMeta, regen: ui.regen };
        resetDraft(false); ui.results = null; ui.status = 'idle'; ui.hold = null; ui.factCheck = null; ui.regen = 0;
        const ta = $('#review'); ta.value = ''; ta.setAttribute('aria-invalid', 'false');
        const re = $('#review-err'); if (re) re.hidden = true; const ra = $('#rating-err'); if (ra) ra.hidden = true;
        syncForm(); refreshResults(); window.scrollTo({ top: 0, behavior: 'smooth' }); ta.focus({ preventScroll: true });
        toast('入力を消しました。', { label: '元に戻す', fn: () => { ui.draft = prev.draft; ui.results = prev.results; ui.status = prev.status; ui.hold = prev.hold; ui.factCheck = prev.factCheck; ui.resultMeta = prev.meta; ui.regen = prev.regen; const t2 = $('#review'); if (t2) t2.value = ui.draft.review; syncForm(); refreshResults(); } });
        break; }
      case 'rate': { d.rating = +t.dataset.n; syncForm(); const re = $('#rating-err'); if (re) re.hidden = true; break; }
      case 'mood': d.mood = +t.dataset.i; syncForm(); break;
      case 'regen': ui.regen = (ui.regen || 0) + 1; runGenerate(); break;   // つくり直した回数（コピーしたときに、履歴に残す）
      case 'hdiff': { const art = t.closest('article'); const box = art && $('.diff-box', art); if (box) { box.hidden = !box.hidden; t.setAttribute('aria-expanded', String(!box.hidden)); } break; }
      case 'copy': copyReply(+t.dataset.i, t); break;
      case 'edit': toggleEdit(+t.dataset.i, t); break;
      case 'hstars': ui.hf.stars = t.dataset.v; $$('[data-action="hstars"]').forEach((b) => b.setAttribute('aria-pressed', String(b === t))); historyRows(); break;
      case 'hcopy': { const h = state.history.find((x) => x.id === t.dataset.id); try { await navigator.clipboard.writeText(h.reply); } catch (err) { /* ignore */ } toast('コピーしました。'); break; }
      case 'hredo': {
        const h = state.history.find((x) => x.id === t.dataset.id);
        if (live().some((s) => s.id === h.storeId)) state.currentStoreId = h.storeId;
        resetDraft(false); ui.draft.review = h.review; ui.draft.rating = h.rating; ui.draft.mood = h.mood;
        ui.results = null; ui.status = 'idle'; save(); go('reply'); break;
      }
      case 'hdel': {
        const idx = state.history.findIndex((x) => x.id === t.dataset.id); const [removed] = state.history.splice(idx, 1); state.histDeleted[removed.id] = Date.now(); save(); historyRows();
        toast('履歴を削除しました。', { label: '元に戻す', fn: () => { state.history.splice(idx, 0, removed); delete state.histDeleted[removed.id]; save(); historyRows(); } }); break;
      }
      case 'sel-store': ui.sel = t.dataset.id; storeTabs(); storeForm(); break;
      case 'add-store': { const s = newStore(); state.stores.push(s); ui.sel = s.id; save(); storeTabs(); storeForm(); $('#f-name').focus(); break; }
      case 'del-store': {
        const s = state.stores.find((x) => x.id === ui.sel);
        if (!s || live().length < 2) break;
        if (await confirmDialog(`「${s.name || '新しい店舗'}」を削除しますか？`, '削除した店舗は、30日間、「削除した店舗」に残り、元に戻せます。履歴は残ります。', '削除する')) {
          s.trashedAt = Date.now();
          if (state.currentStoreId === s.id) { state.currentStoreId = live()[0].id; resetDraft(true); }
          ui.sel = state.currentStoreId; save(); render(false);
          toast('店舗を削除しました。', { label: '元に戻す', fn: () => restoreStore(s.id) });
        } break;
      }
      case 'restore-store': restoreStore(t.dataset.id); break;
      case 'purge-store': {
        const s = state.stores.find((x) => x.id === t.dataset.id); if (!s || !s.trashedAt) break;
        if (await confirmDialog(`「${s.name || '名前のない店舗'}」を、完全に削除しますか？`, 'この店舗の設定（紹介文・キーワードなど）は、元に戻せなくなります。', '完全に削除する')) {
          state.stores = state.stores.filter((x) => x.id !== s.id); state.deleted[s.id] = Date.now(); dropExamplesOf(s.id); save(); render(false); toast('完全に削除しました。');
        } break;
      }
      case 'add-kw': addKw(t.dataset.kind); break;
      case 'del-kw': { const s = state.stores.find((x) => x.id === ui.sel); const k = KW_KINDS[t.dataset.kind]; if (k) { s[k.key].splice(+t.dataset.i, 1); kwList(); saved(); } break; }
      case 'def-mood': { const s = state.stores.find((x) => x.id === ui.sel); s.mood = +t.dataset.i; $$('[data-action="def-mood"]').forEach((b) => b.setAttribute('aria-pressed', String(b === t))); saved(); break; }
    }
  });

  document.addEventListener('submit', (e) => {
    if (e.target.id === 'login-form') { e.preventDefault(); submitLogin(); }
    if (e.target.id === 'pw-form') { e.preventDefault(); submitPwChange(); }
    if (e.target.id === 'reply-form') { e.preventDefault(); ui.regen = 0; runGenerate(); }
  });

  document.addEventListener('input', (e) => {
    const t = e.target;
    if (t.id === 'review') { ui.draft.review = t.value; if (t.value.trim()) { t.setAttribute('aria-invalid', 'false'); $('#review-err').hidden = true; } }
    else if (t.id === 'hq') { ui.hf.q = t.value; historyRows(); }
    else if (t.dataset && t.dataset.f) {
      const s = state.stores.find((x) => x.id === ui.sel); s[t.dataset.f] = t.value; if (t.id === 'f-intro') fitIntro();
      clearTimeout(t._tm); t._tm = setTimeout(() => { saved(); if (t.dataset.f !== 'sign' && t.dataset.f !== 'intro') storeTabs(); refreshSwitcher(); }, 400);
    }
  });
  document.addEventListener('change', (e) => {
    const t = e.target;
    if (t.id === 'hs') { ui.hf.store = t.value; historyRows(); }
    else if (t.id === 'ex-usehist') { const st = state.stores.find((x) => x.id === ui.sel); if (st) { st.useHistory = t.checked; saved(); } }
    else if (t.id === 'store-select') { ui.sel = t.value; storeTabs(); storeForm(); const el = $('#store-select'); if (el) el.focus(); }
  });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && /^kw-new-(area|meo)$/.test(e.target.id)) { e.preventDefault(); addKw(e.target.id.slice(7)); }
    if (e.key === 'Escape' && ui.menu) { ui.menu = false; refreshSwitcher(); $('.switcher-btn').focus(); }
  });

  /* ---------- 端末間の同期 ---------- */
  const SYNC_TEXT = { '': '', syncing: '同期中…', synced: '同期済み（他の端末にも反映されます）', offline: 'オフライン（この端末だけに、保存。つながると、同期）', error: '同期できませんでした（この端末には、保存済み。自動で、再試行します）', auth: '同期できません（ログインが、必要です）', toolarge: '保存の上限を、超えました（履歴を、減らしてください）' };
  function syncText(s) { return SYNC_TEXT[s] ?? ''; }
  let pendingRender = false;
  const typing = () => { const a = document.activeElement; return !!a && /^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName); };
  document.addEventListener('focusout', () => { setTimeout(() => { if (pendingRender && !typing()) { pendingRender = false; render(false); } }, 50); });
  function applyRemote(m) {   // 他の端末の変更を、この端末に、反映
    state.stores = m.stores.length ? m.stores : state.stores; state.history = m.history; state.deleted = m.deleted; state.histDeleted = m.histDeleted; state.examples = m.examples || []; state.exDeleted = m.exDeleted || {};
    normalizeTrash();
    if (!live().some((x) => x.id === ui.sel)) ui.sel = state.currentStoreId;
    saveLocal();
  }
  function afterRemote() { if (typing()) pendingRender = true; else render(false); toast('他の端末の変更を、反映しました。'); }
  if (trashFixed || normalizeTrash()) save();   // 起動時：期限切れの、削除した店舗を、完全に消す
  function startSync() { window.M1Sync.start({ get: () => state, set: applyRemote, onRemote: afterRemote, onStatus: (s) => { const el = $('#sync-status'); if (el) el.textContent = syncText(s); if (s === 'auth') onSessionLost(); } }); }

  /* ---------- start ---------- */
  function enterApp(user) {
    const last = localStorage.getItem(USER_KEY);
    if (last && last !== user) { localStorage.removeItem(KEY); localStorage.removeItem(REV_KEY); localStorage.setItem(USER_KEY, user); location.reload(); return; }   // この端末の、前の利用者の、データは、見せない・混ぜない
    localStorage.setItem(USER_KEY, user);
    state.user = { id: user };
    if (!location.hash || location.hash === '#/login') location.hash = '#/reply';
    startSync(); render(false);
  }
  (async function boot() {
    $('#app').innerHTML = '<p class="muted" style="padding:32px" role="status">読み込み中…</p>';
    const a = await checkAuth();
    if (a.status === 'ok') enterApp(a.user);
    else if (a.status === 'offline' && localStorage.getItem(USER_KEY)) enterApp(localStorage.getItem(USER_KEY));   // オフライン：この端末の、データを、そのまま、使える（つながると、同期。ログインが、切れていれば、そこで、ログイン画面）
    else showLogin(a.status === 'offline' ? 'サーバーに、つながりません。通信の状態を、確認してください。' : '');
  })();
})();
