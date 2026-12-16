// M1 画面（架空データ専用）。依存なし。DB・権限は、サーバー／DBが強制する（ここは表示と操作の入口）。
const $ = (s, r = document) => r.querySelector(s);
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
let me = null;
const MODE = location.pathname.startsWith('/s') ? 'code' : 'admin';   // /s/ ＝通常利用（店舗専用URL＋担当者コード）／それ以外＝管理（ログイン）
if (MODE === 'code') document.body.classList.add('code');
const ui = { editFact: null, step: {}, setTab: {}, learningStore: '', queue: false, skipped: new Set() };   // queue：承認の連続処理中

async function api(path, method = 'GET', body) {
  const r = await fetch(path, { method, headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined, credentials: 'same-origin' });
  const j = await r.json().catch(() => ({}));
  if (r.status === 401 && path !== '/api/login' && path !== '/api/code-entry') { me = null; location.hash = MODE === 'code' ? '#/home' : '#/login'; throw new Error(j.error || 'ログインしてください'); }
  if (!r.ok) throw new Error(j.error || '処理に失敗しました');
  return j;
}
function toast(msg, kind = 'err') { const d = document.createElement('div'); d.className = kind; d.innerHTML = ico(kind === 'err' ? 'alert' : 'check') + '<span>' + esc(msg) + '</span>'; $('#toast').appendChild(d); setTimeout(() => d.remove(), kind === 'err' ? 9000 : 3500); }
const can = (cap) => !!me && me.caps.includes(cap);
const JL = { unclassified: ['b-warn', '❓ 未分類（保留）'], normal_reply: ['b-mute', '✔ 通常'], quality_review: ['b-danger', '⛔ 品質責任者確認（保留）'], insufficient_base_info: ['b-warn', '❓ 基礎情報不足（保留）'] };
const DL = { drafting: ['b-mute', '✏ 作成中'], needs_fix: ['b-warn', '⚠ 要修正'], awaiting_approval: ['b-warn', '⏳ 承認待ち'], approved: ['b-warn', '✔ 承認済み（投稿待ち）'], posted: ['b-ok', '✅ 投稿済み'], needs_check: ['b-danger', '⚠ 要確認（不一致）'] };
const badge = (map, k) => map[k] ? `<span class="badge ${map[k][0]}">${map[k][1]}</span>` : '';
const ROLE = { admin: '統括管理者', quality_lead: '品質責任者', operator: '運用担当者' };
const KW_CATS = [['地域', '例：渋谷、恵比寿'], ['商品・メニュー', '例：パスタ、ランチ'], ['利用シーン', '例：女子会、記念日'], ['特徴・強み', '例：個室あり、駅近']];
const EC = { 'EC-1': '口コミ理解の誤り', 'EC-2': '事実関係の誤り', 'EC-3': '店舗情報の不足', 'EC-4': '店舗固有の表現', 'EC-5': '文章の自然さ', 'EC-6': '文章量の調整', 'EC-7': 'キーワードの調整', 'EC-8': '返信方針の修正', 'EC-9': 'その他' };
const SEV = { minor: '軽微', moderate: '中', major: '大幅' };
const LSTAT = { recorded: '記録', pending_analysis: '分析待ち', candidate: '候補（確認待ち）', reviewed: '確認済み（承認待ち）', active: '適用中', rejected: '却下', retired: '廃止' };
const LCLS = { recorded: 'b-mute', pending_analysis: 'b-mute', candidate: 'b-warn', reviewed: 'b-warn', active: 'b-ok', rejected: 'b-mute', retired: 'b-mute' };
const CSTAT = { candidate: '候補（確認待ち）', active: '適用中', retired: '廃止' };
const FSTAT = { confirmed: '確定' };
const LKIND = { avoid_phrase: '避ける語句', use_phrase: '使う語句', signoff: '結びの文', length: '文量' };
const APPROACH = { specific: '個別対応型', concise: '簡潔型', voice: '店舗らしさ型', standard: '丁寧', warm: '親しみ' };
const POLICY = { praise_specific: '称賛（具体的な内容に応える）', praise_brief: '称賛（簡潔に感謝）', brief: '情報が少ない口コミ（感謝のみ。内容を前提にしない）', complaint: '苦情（謝罪と受け止め。補償・約束・称賛を含めない）', request: '要望（受け止め。実現を約束しない）', question: '質問（登録された事実で答える／無ければ案内）', mixed: '称賛と苦情の混在（苦情の対象に触れる）' };
const INTENT = { praise: '称賛', complaint: '苦情', request: '要望・改善', question: '質問', mixed: '称賛と苦情の混在', insufficient: '情報不足' };
const ICON = {
  home: '<path d="M4 11l8-7 8 7v9h-5v-6H9v6H4z"/>', reply: '<path d="M4 5h16v11H9l-5 4z"/>', qc: '<circle cx="12" cy="12" r="8.5"/><path d="M8.5 12.5l2.5 2.5 4.5-5"/>',
  gbp: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.5 2.5 3.500 5.500 3.500 8.500S14.500 18 12 20.500C9.500 18 8.500 15 8.500 12S9.500 6 12 3.500z"/>',
  learning: '<path d="M5 4h11a3 3 0 0 1 3 3v13H8a3 3 0 0 1-3-3z"/><path d="M5 17a3 3 0 0 1 3-3h11"/>', admin: '<path d="M4 20V9l8-5 8 5v11"/><path d="M9 20v-6h6v6"/>', settings: '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>',
  stop: '<circle cx="12" cy="12" r="8.5"/><path d="M8.5 12h7"/>', check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>', edit: '<path d="M4 20h4l11-11-4-4L4 16z"/>', done: '<circle cx="12" cy="12" r="8.5"/><path d="M8.5 12.5l2.5 2.5 4.5-5"/>', pin: '<path d="M12 21s6-5.5 6-11a6 6 0 0 0-12 0c0 5.5 6 11 6 11z"/><circle cx="12" cy="10" r="2"/>',
  alert: '<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17v.5"/>', question: '<circle cx="12" cy="12" r="8.5"/><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 .9-1 1.7M12 17v.5"/>',
  wait: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>', post: '<path d="M4 6h16v12H4z"/><path d="M4 7l8 6 8-6"/>', bulb: '<path d="M9 18h6M10 21h4M12 3a6 6 0 0 0-3.5 10.9c.6.5 1 1.2 1 2.1h5c0-.9.4-1.6 1-2.1A6 6 0 0 0 12 3z"/>',
};
const ico = (n) => `<svg class="ico" viewBox="0 0 24 24" width="20" height="20" aria-hidden="true" focusable="false">${ICON[n]}</svg>`;
const EMO = { '⛔': 'stop', '❓': 'question', '⏳': 'wait', '✔': 'check', '✏': 'edit', '✅': 'done', '⚠': 'alert', '📮': 'post', '🧠': 'bulb', '📌': 'pin' };
const iconize = (html) => html.replace(/[⛔❓⏳✔✏✅⚠📮🧠📌]/gu, (c) => ico(EMO[c]));   // 絵文字は、端末で見た目が変わるため、線画のアイコンにそろえる
const pct = (x) => x == null ? '—' : Math.round(x * 100) + '点';
function qcHtml(c, set) {   // 独立した品質検査（規則）の結果。推奨は提示であり、選ぶのは人
  if (!c || c.total == null) return '<p class="sub">この案の品質検査の結果は、ありません。</p>';
  const sc = c.scores || {};
  const row = (k, v) => `<tr><th scope="row">${k}</th><td>${v}</td></tr>`;
  return `<details ${c.gate_pass === false || (c.issues || []).length ? 'open' : ''}><summary>品質検査（${esc(c.checker_version)}）：総合 ${Math.round(c.total * 100)}点 ${c.gate_pass ? '<span class="badge b-ok">✔ 事実性・安全性</span>' : '<span class="badge b-danger">⛔ 事実性または安全性に問題（推奨しません）</span>'}${c.recommended ? ' <span class="badge b-brand">★推奨</span>' : ''}</summary>
    <table><tbody>${row('事実性（合否）', sc.factuality ? '✔ 合格' : '⛔ 不合格')}${row('安全性（合否）', sc.safety ? '✔ 合格' : '⛔ 不合格')}${row('個別性', sc.individuality == null ? '該当なし（引用できる具体的な言及がない）' : pct(sc.individuality))}${row('適切性', pct(sc.appropriateness))}${row('自然さ', pct(sc.naturalness))}${row('店舗らしさ', pct(sc.store_voice))}${row('簡潔性', pct(sc.brevity))}${row('3案の差異', sc.diversity_pass ? '✔ 十分（最大の類似度 ' + Math.round((c.max_similarity || 0) * 100) + '%）' : '⚠ 3案が似ています（類似度 ' + Math.round((c.max_similarity || 0) * 100) + '%）')}</tbody></table>
    ${(c.issues || []).map(x => `<div>・${esc(x)}</div>`).join('')}
    <p class="sub">規則による検査です。AIの文章の質や、人が感じる自然さ・店舗らしさは、測れません。推奨は提示で、選ぶのは人です。</p></details>`;
}
const sentences = (s) => (s.match(/[^。]+。?/g) || []).map(x => x.trim()).filter(Boolean);
function diffHtml(base, cur) {
  const a = sentences(base), b = sentences(cur);
  return a.filter(s => !b.includes(s)).map(s => `<div class="del">− ${esc(s)}</div>`).join('') + b.filter(s => !a.includes(s)).map(s => `<div class="add">＋ ${esc(s)}</div>`).join('') || '<div class="sub">変更なし</div>';
}
const fmt = (t) => new Date(t).toLocaleString('ja-JP', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });

// ---------- ナビ・ルーター ----------
function nav() {
  const n = $('#nav'), who = $('#who'); if (!me) { n.innerHTML = ''; who.innerHTML = ''; return; }
  n.style.removeProperty('--n');
  if (MODE === 'code') {
    n.innerHTML = '';   // 通常利用は、画面が1つ（ホーム）と、口コミの詳細だけ。メニューは、出さない
    who.innerHTML = `<span class="who-name" title="担当者">${esc(me.name)}<span class="sub">（${esc(me.access?.store_name || '')}）</span></span><button class="sec" data-act="logout">担当者を切り替える</button>`; return; }
  const raw = (location.hash.split('?')[0].split('/')[1]) || 'home';
  const cur = { reply: 'home', reviews: 'home', new: 'home', review: 'home', store: 'settings' }[raw] ?? raw;   // 初期リリースの5画面（品質測定・盲検は、画面の導線から外した。URLでは開ける）
  const items = [['home', 'ホーム'], ['qc', '品質確認'], ['learning', '店舗学習'], ['settings', '店舗情報'], ...(can('view_gbp') && me.gbp_configured ? [['gbp', 'Google連携']] : []), ...(me.role === 'admin' ? [['admin', '顧客・店舗']] : [])];
  n.innerHTML = items.map(([k, l]) => `<a href="#/${k}" class="${cur === k ? 'on' : ''}" ${cur === k ? 'aria-current="page"' : ''}>${ico(k)}<span>${l}</span></a>`).join('');
  who.innerHTML = `<span class="who-name" title="${esc(ROLE[me.role])}">${esc(me.name)}</span><a class="btn sec" href="#/account">パスワード変更</a><button class="sec" data-act="logout">ログアウト</button>`;
}
let lastView = '', forceTop = false;   // 同じ画面の再描画（案のタブの切り替えなど）では、スクロール位置を保つ
async function render() {
  const h = location.hash || '#/home'; const parts = h.slice(2).split('?')[0].split('/');
  const main = $('#main');
  const same = h === lastView && !forceTop; const y = window.scrollY || 0; lastView = h; forceTop = false;
  try {
    if (parts[0] !== 'review') ui.queue = false;
    if (!me) { try { me = await api('/api/me'); } catch { me = null; } }
    if (MODE === 'code' && me && me.access?.mode !== 'code') me = null;   // ログインのセッションは、通常利用では使わない
    if (!me) { main.innerHTML = MODE === 'code' ? await codeView() : loginView(await fetch('/api/dev-state').then(r => r.json()).catch(() => ({}))); nav(); return; }
    if (parts[0] === 'login') { location.hash = '#/home'; return; }
    nav();
    const pages = MODE === 'code' ? { home: opHome, reply: opHome, reviews: opHome, new: opHome, review } : { home, reply, reviews: reply, new: reply, review, qc, learning, settings, store: settings, gbp: gbpPage, account: accountPage, admin: adminPage };
    if (MODE === 'code' && !pages[parts[0]]) { location.hash = '#/home'; return; }
    if (!same) main.innerHTML = '<p class="sub">読み込み中…</p>';   // 同じ画面では、表示を消さない（ページが縮んで、上へ飛ぶため）
    main.innerHTML = iconize(await (pages[parts[0]] || home)(parts[1]));
  } catch (e) { main.innerHTML = iconize(`<div class="banner hold" role="alert">⚠ ${esc(e.message)}</div>`); }
  const to = same ? y : 0; if (Math.abs((window.scrollY || 0) - to) > 1) window.scrollTo(0, to);
  main.focus({ preventScroll: true });
}
window.addEventListener('hashchange', render);

async function codeView() {
  const st = await fetch('/api/code-state', { credentials: 'same-origin' }).then(r => r.json()).catch(() => ({}));
  if (!st.pending) return `<div class="card"><h1>このURLは、使えません</h1><p>URLが失効しているか、期限が切れています。管理者に連絡してください。</p></div>`;
  return `<div class="card"><h1>担当者コードを入力してください</h1><p class="sub">管理者から受け取った、あなた専用のコード（英字1文字＋数字3桁。例：A123）です。他の人に教えないでください。</p>
  <form data-form="code-entry"><label for="cd">担当者コード</label><input type="text" id="cd" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="4" size="6" required style="letter-spacing:.2em;text-transform:uppercase;max-width:10em;font-size:1.4rem">
  <p><button type="submit">入る</button></p></form></div>`;
}
function loginView(dev = {}) {
  const devBox = dev.noauth ? `<div class="banner warn"><b>開発用：パスワードなしで入れます（このサーバーだけ）</b><div class="row" style="margin-top:8px">${dev.accounts.map(l => `<button class="sec" data-act="dev-login" data-l="${esc(l)}">${esc(l)}${l === 'admin' ? '（統括管理者）' : l.startsWith('ql') ? '（品質責任者）' : ''}</button>`).join('')}</div></div>` : '';
  return `<div class="card"><h1>ログイン</h1>${devBox}<p class="sub">M1（架空データ専用・ローカル）。品質責任者・統括管理者のログインです（架空のアカウント：admin／ql1／ql2／qlb）。運用担当者は、ログイン不要です。店舗専用URLと担当者コードで使います。</p>
  <form data-form="login"><label for="lg">ログイン名</label><input type="text" id="lg" autocomplete="username" required><label for="pw">パスワード</label><input type="password" id="pw" autocomplete="current-password" required>
  <p><button type="submit">ログイン</button></p></form></div>`;
}

// ---------- ホーム：役割別の作業一覧（品質責任者は、重大案件・事実確認・検査不合格を先頭に） ----------
const item = (r, extra = '') => `<a class="item" href="#/review/${r.id}"><span class="row"><b>${esc(r.store_name)}</b> ${'★'.repeat(r.star || 0)} ${extra}</span><div class="sub">${esc(r.excerpt || '')}</div></a>`;
function section(title, list, render, empty) {
  return `<h2>${title} <span class="badge b-mute">${list.length}件</span></h2>` + (list.length ? `<div class="list">${list.map(render).join('')}</div>` : `<p class="sub">${empty || 'ありません'}</p>`);
}
// 運用担当者の作業の分け方（一覧の状態から算出。通常利用でも使える。APIは /api/reviews のみ）
const OP_ORDER = ['needs_fix', 'approved', 'drafting', 'none'];   // 次の口コミの優先順：差し戻し→投稿の記録→作成中→新規
function opGroups(list) {
  const todo = list.filter(r => r.judgment === 'normal_reply' && (!r.draft_status || ['drafting', 'needs_fix'].includes(r.draft_status)));
  const key = (r) => r.draft_status === 'needs_fix' ? 'needs_fix' : r.draft_status === 'drafting' ? 'drafting' : 'none';
  const mine = [...todo.map(r => ({ ...r, k: key(r) })), ...list.filter(r => r.draft_status === 'approved').map(r => ({ ...r, k: 'approved' }))].sort((a, b) => OP_ORDER.indexOf(a.k) - OP_ORDER.indexOf(b.k));
  return { mine, hold: list.filter(r => r.judgment !== 'normal_reply'), wait: list.filter(r => r.draft_status === 'awaiting_approval') };
}
const OP_LABEL = { needs_fix: ['b-warn', 'alert', '差し戻し・要修正'], approved: ['b-warn', 'post', '投稿の記録'], drafting: ['b-mute', 'edit', '作成中'], none: ['b-mute', 'reply', '返信案を作る'] };
async function nextReview(excludeId) {   // 「次の口コミへ」：自分の作業のうち、優先度の高いもの（いま開いているものを除く）
  const list = await api('/api/reviews' + (MODE === 'code' ? '' : '')); const g = opGroups(list);
  if (me.role === 'quality_lead') return list.find(r => r.id !== excludeId && (r.draft_status === 'awaiting_approval' || r.judgment === 'unclassified')) || null;
  return g.mine.find(r => r.id !== excludeId) || null;
}
// 承認の連続処理：承認待ち（自分が作成したものを除く）を、順に確認する。スキップしたものは、その回の連続処理では、戻らない
async function approveCurrent(rid) {   // 提出が通ったあと、現在の版を承認する（品質責任者。承認の検査は、DBが行う）
  const d2 = await api('/api/reviews/' + rid); const cur = d2.draft.versions.find(v => v.id === d2.draft.current_version_id);
  await api(`/api/drafts/${d2.draft.id}/approve`, 'POST', { version_id: cur.id, fingerprint: cur.fingerprint, stars: null, aspects: {} });
}
async function nextApproval(excludeId) {
  const d = await api('/api/home');
  const left = d.awaiting.filter(r => r.id !== excludeId && !ui.skipped.has(r.id));
  return { next: left[0] || null, left: left.length };
}
async function goNextApproval(currentId) {
  const { next } = await nextApproval(currentId);
  if (next) { ui.step[next.id] = 3; location.hash = '#/review/' + next.id; }
  else { ui.queue = false; ui.skipped = new Set(); location.hash = '#/qc'; toast('承認待ちは、すべて確認しました', 'okm'); }
}
const opItem = (r) => `<a class="item" href="#/review/${r.id}"><span class="row"><b>${esc(r.store_name)}</b> ${'★'.repeat(r.star || 0)} ${r.k ? `<span class="badge ${OP_LABEL[r.k][0]}">${ico(OP_LABEL[r.k][1])}${OP_LABEL[r.k][2]}</span>` : badge(JL, r.judgment) + (r.draft_status ? ' ' + badge(DL, r.draft_status) : '')}</span><div class="sub">${esc(r.excerpt || '')}</div></a>`;
async function opHome() {
  const list = await api('/api/reviews'); const g = opGroups(list); const first = g.mine[0];
  const store = MODE === 'code' && me.access?.store_name ? `<span class="sub">${esc(me.access.store_name)}</span>` : '';
  const tile = (ic, l, n) => `<div class="tile"><span class="lab">${ico(ic)}${l}</span><b>${n}<small>件</small></b></div>`;
  const sec = (t, arr, empty) => `<h2>${t} <span class="badge b-mute">${arr.length}件</span></h2>${arr.length ? `<div class="list">${arr.map(opItem).join('')}</div>` : `<p class="sub">${empty}</p>`}`;
  return `<h1>口コミ入力 ${store}</h1>
  ${newReviewCard()}
  <div class="row">${first ? `<a class="btn sec" href="#/review/${first.id}">次の口コミへ（${OP_LABEL[first.k][2]}）</a>` : ''}</div>
  <!-- 件数は、各見出しに出す -->
  ${sec('あなたの作業', g.mine, 'いま、あなたが対応する口コミは、ありません。')}
  ${sec('品質責任者の確認待ち（保留）', g.hold, '保留中の口コミは、ありません。')}
  ${sec('承認待ち', g.wait, '承認待ちの返信は、ありません。')}`;
}
async function home() {
  if (me.role === 'operator') return opHome();
  const d = await api('/api/home'); const ql = can('release_hold');
  const isSev = (r) => (r.reason_code || '').startsWith('sensitive:') || r.reason_code === 'fact_check_needed';
  const sevList = d.holds.filter(isSev);
  const tiles = ql
    ? [['alert', '重大案件', sevList.length, '#/qc', true], ['alert', '要修正', d.needs_fix.length, '#/qc'], ['wait', '承認待ち', d.awaiting.length, '#/qc'], ['post', '投稿記録待ち', d.mine.filter(r => r.status === 'approved').length, '#/qc'], ['bulb', '学習候補', d.learning.length, '#/learning']]
    : [['reply', '作成中・投稿待ち', d.mine.length, '#/qc'], ['alert', '差し戻し・要修正', d.needs_fix.length, '#/qc'], ['wait', '保留中', d.holds.length, '#/qc'], ['question', '分類確認待ち', d.unclassified.length, '#/qc']];
  const urgent = ql ? [...sevList, ...d.needs_fix, ...d.unclassified.filter(r => r.judgment === 'unclassified'), ...d.awaiting].slice(0, 5) : [...d.needs_fix, ...d.mine].slice(0, 5);
  return `<h1>ホーム <span class="sub">${ROLE[me.role]}</span></h1>
  ${can('register_review') ? newReviewCard() : ''}
  <div class="tiles">${tiles.map(([ic, l, n, href, sev]) => `<a class="tile ${sev && n ? 'alert' : ''}" href="${href}"><span class="lab">${ico(ic)}${l}</span><b>${n}<small>件</small></b></a>`).join('')}</div>
  ${ql && can('approve_reply') && d.awaiting.length > 0 ? `<div class="row"><button data-act="queue-start">承認待ちを順に確認する（${d.awaiting.length}件）</button></div>` : ''}
  <h2>いま対応が必要な口コミ</h2>
  ${urgent.length ? `<div class="list">${urgent.map(r => `<a class="item" href="#/review/${r.id}"><span class="row"><b>${esc(r.store_name)}</b> ${r.judgment ? badge(JL, r.judgment) : ''}${r.status ? ' ' + badge(DL, r.status) : ''}</span><div class="sub">${esc(r.excerpt || '')}</div></a>`).join('')}</div><p><a href="#/qc">品質確認で、すべて見る</a></p>` : '<p class="sub">いま対応が必要な口コミは、ありません。</p>'}
  <p><a href="#/reply">すべての口コミ（履歴）を見る</a></p>`;
}

async function qc() {
  const d = await api('/api/home');
  const sev = d.holds.filter(r => (r.reason_code || '').startsWith('sensitive:')), fact = d.holds.filter(r => r.reason_code === 'fact_check_needed'), other = d.holds.filter(r => !(r.reason_code || '').startsWith('sensitive:') && r.reason_code !== 'fact_check_needed');
  const ql = can('release_hold');
  const fixItem = (r) => `<a class="item" href="#/review/${r.id}"><b>${esc(r.store_name)}</b> <span class="badge b-warn">⚠ 要修正</span><div class="sub">${esc(r.excerpt)}</div>${(r.findings || []).map(f => `<div class="sub">・${esc(f.detail)}（${esc(f.code)}）</div>`).join('')}</a>`;
  const out = [`<h1>品質確認 <span class="sub">${ROLE[me.role]}の作業一覧</span></h1>`];
  if (ql) {
    out.push(section('⛔ 重大案件（品質責任者の確認待ち）', sev, r => item(r, badge(JL, r.judgment)), '重大案件の保留はありません'));
    out.push(section('⛔ 事実確認が必要', fact, r => item(r, badge(JL, r.judgment))));
    out.push(section('⚠ 検査不合格・差し戻し', d.needs_fix, fixItem));
    out.push(section('❓ 分類確認待ち（未分類）', d.unclassified.filter(r => r.judgment === 'unclassified'), r => item(r, badge(JL, r.judgment)), '分類確認待ちはありません'));
    out.push(section('⏳ 承認待ち', d.awaiting, r => item(r)));
    if (can('approve_reply') && d.awaiting.length > 0) out.push(`<p><button data-act="queue-start">承認待ちを順に確認する（${d.awaiting.length}件）</button></p>`);
    out.push(section('📮 承認済み（手動投稿の記録待ち）', d.mine.filter(r => r.status === 'approved'), r => item(r, badge(DL, r.status))));
    out.push(section('その他の保留', other, r => item(r, badge(JL, r.judgment))));
    out.push(section('❓ 基礎情報不足', d.unclassified.filter(r => r.judgment === 'insufficient_base_info'), r => item(r, badge(JL, r.judgment))));
    out.push(section('🧠 学習候補の確認・承認', d.learning, l => `<a class="item" href="#/learning"><b>${esc(l.store_name)}</b> ${LKIND[l.kind]}：「${esc(l.content)}」 <span class="badge ${LCLS[l.status]}">${LSTAT[l.status]}</span></a>`));
  } else {
    out.push(section('✏ 作成中・投稿待ち', d.mine, r => item(r, badge(DL, r.status))));
    out.push(section('⚠ 差し戻し・検査不合格', d.needs_fix, fixItem));
    out.push(section('⛔ 保留中（品質責任者の確認待ち）', d.holds, r => item(r, badge(JL, r.judgment))));
    out.push(section('❓ 分類確認待ち・基礎情報不足', d.unclassified, r => item(r, badge(JL, r.judgment))));
    if (can('approve_learning')) out.push(section('🧠 学習候補', d.learning, l => `<a class="item" href="#/learning"><b>${esc(l.store_name)}</b> ${LKIND[l.kind]}：「${esc(l.content)}」</a>`));
  }
  return out.join('');
}

async function reply() {
  const st = new URLSearchParams(location.hash.split('?')[1] || '').get('store') || '';
  const fl = new URLSearchParams(location.hash.split('?')[1] || '').get('filter') || '';
  const list = await api('/api/reviews?' + new URLSearchParams({ ...(st ? { store: st } : {}), ...(fl ? { filter: fl } : {}) }));
  return `<h1>口コミ返信</h1>` + newReviewCard() + `<h2>口コミ一覧</h2><div class="tabs" role="group" aria-label="絞り込み">${[['', 'すべて'], ['new', '新着'], ['unreplied', '未返信'], ['replied', '返信済み']].map(([k, l]) => `<button class="${fl === k ? 'on' : ''}" data-act="filter-chip" data-f="${k}" aria-pressed="${fl === k}">${l}</button>`).join('')}</div><div class="row"><label class="grow" for="fs" style="margin:0">店舗</label><select id="fs" data-act="filter-store" class="grow">${storeOptions(st, true)}</select></div><div class="list">` +
    list.map(r => `<a class="item" href="#/review/${r.id}"><span class="row"><b>${esc(r.store_name)}</b> ${'★'.repeat(r.star)} ${badge(JL, r.judgment)} ${r.draft_status ? badge(DL, r.draft_status) : ''} ${listGbp(r)}</span><div class="sub">${esc(r.excerpt)}</div></a>`).join('') + (list.length ? '' : '<p class="sub">該当する口コミは、ありません。</p>') + '</div>';
}
const storeOptions = (sel, all) => (all ? `<option value="">すべての店舗</option>` : '') + me.stores.map(s => `<option value="${s.id}" ${s.id === sel ? 'selected' : ''}>${esc(s.client_name)} / ${esc(s.name)}</option>`).join('');

function newReviewCard() {
  if (!can('register_review')) return '<div class="banner warn">口コミを登録する権限がありません。</div>';
  return `<div class="card"><h2 style="margin-top:0">口コミを入力する</h2><p class="sub">口コミを入れて「登録して、返信案を出す」を押すと、すぐに返信案が3つ出ます。重大案件・事実確認の疑いがあるときは、保留になり、品質責任者が確認します。架空の口コミだけを入力してください。</p>
  <form data-form="new-review"><label for="ns">店舗</label><select id="ns">${storeOptions('')}</select><label for="nst">星</label><select id="nst">${[5, 4, 3, 2, 1].map(n => `<option>${n}</option>`).join('')}</select>
  <label class="opt"><input type="checkbox" id="nro" data-act="toggle-ro">コメントなし（星の評価のみ）</label>
  <label for="nb">口コミ本文</label><textarea id="nb" required maxlength="2000"></textarea><p class="sub" id="nro-note" hidden>星の評価だけの口コミです。書かれていない理由や内容は、補いません。星に応じた、短い返信案（100〜200字）が出ます。</p><p><button type="submit">登録して、返信案を出す</button></p></form></div>`;
}

// ---------- 口コミ詳細（3ステップ：①理解の確認 ②案を選んで編集 ③最終確認して提出） ----------
async function review(id) {
  const d = await api('/api/reviews/' + id);
  const r = d.review, dr = d.draft, j = r.judgment, latest = d.revisions[d.revisions.length - 1];
  const step = ui.step[id] || (dr && ['drafting', 'needs_fix'].includes(dr.status) ? 2 : dr ? 3 : 1);
  const isNormal = j === 'normal_reply';
  const steps = `<div class="steps" role="tablist">${[[1, '① 口コミの理解を確認'], [2, '② 返信案を選んで編集'], [3, '③ 最終確認して提出']].map(([n, l]) => `<button class="${step === n ? 'on' : ''}" data-act="step" data-id="${id}" data-n="${n}" role="tab" aria-selected="${step === n}">${l}</button>`).join('')}</div>`;
  const head = `<h1>${esc(r.store_name)} ${'★'.repeat(r.star)}</h1><div class="row">${badge(JL, j)} ${dr ? badge(DL, dr.status) : (d.sets.length ? '<span class="badge b-mute">提出前</span>' : '<span class="badge b-mute">返信案なし</span>')} <a class="btn sec" href="#/home">ホームへ</a></div>`;
  const nxt = await nextReview(id).catch(() => null);
  d.nxt = nxt;
  const head2 = head.replace('</div>', (nxt && !ui.queue ? `<a class="btn sec" href="#/review/${nxt.id}">次の口コミへ</a>` : '') + '</div>');
  let qbar = '';
  if (ui.queue && can('approve_reply')) {
    const q = await nextApproval(id); ui.step[id] = 3;
    qbar = `<div class="note" role="status"><b>承認の連続処理</b>：この口コミのあと、残り${q.left}件です。承認・差し戻しをすると、次の口コミへ自動で進みます。<div class="row" style="margin-top:8px"><button class="sec" data-act="queue-skip" data-id="${id}">この口コミはスキップして、次へ</button><button class="sec" data-act="queue-end">連続処理を終える</button></div></div>`;
  }
  const editing = !dr || ['drafting', 'needs_fix'].includes(dr.status);   // 返信案の作成・編集・提出が必要な間は、同じ画面に出す。提出後は、承認・投稿の記録の画面
  return head2 + qbar + holdBanner(d) + step1(d, latest) + ((editing && (isNormal || dr)) ? await step2(d) : '') + (dr ? await step3(d, editing) : '') + gbpCard(d, isNormal);
}
function holdBanner(d) {
  const h = d.hold; if (!h) return '';
  const cls = h.kind === 'quality_review' ? 'hold' : 'warn';
  return `<div class="banner ${cls}" role="alert"><b>${esc(h.title)}</b><dl><dt>理由</dt><dd>${esc(h.reason)}</dd><dt>次の行動</dt><dd>${esc(h.next)}</dd><dt>解除・確定できる人</dt><dd>${esc(h.who)}</dd></dl></div>`;
}
function step1(d, latest) {
  const r = d.review, a = d.analysis, j = r.judgment, id = r.id;
  const SEVL = { factual_dispute: '事実関係の争い', money_contract: '金銭・契約', safety_accident_hygiene: '安全・事故・衛生', legal: '法的問題', privacy: '個人情報', discrimination_harassment: '差別・ハラスメント', crime_fraud_allegation: '犯罪・不正の申し立て' };
  let acts = '';
  if (j === 'unclassified' && can('confirm_normal_review')) acts += `<div class="card"><h3>分類確認（品質責任者のみ）</h3><p class="sub">口コミ全文と分析結果を確認し、「通常」に確定するか、品質責任者確認（保留）に引き上げます。どちらも同じ重みの操作です。</p>
    <label for="cn">メモ（任意。個人情報を書かない）</label><input type="text" id="cn" maxlength="200"><div class="row" style="margin-top:8px"><button class="sec" data-act="confirm-normal" data-id="${id}" data-rev="${latest.id}" ${!a || a.severe_codes.length || a.fact_check_needed ? 'disabled' : ''}>通常に確定</button>${can('generate_reply') ? `<button data-act="confirm-generate" data-id="${id}" data-rev="${latest.id}" ${!a || a.severe_codes.length || a.fact_check_needed ? 'disabled' : ''}>通常に確定して、3案を生成</button>` : ''}<button class="sec" data-act="hold" data-id="${id}" data-code="staff_manual">品質責任者確認（保留）に引き上げ</button></div>
    ${!a ? '<p class="sub">⚠ 先に分析を実行してください。</p>' : a.severe_codes.length || a.fact_check_needed ? '<p class="sub">⚠ 規則の判定で重大案件／事実確認が必要と出ているため、「通常に確定」は無効です。</p>' : ''}</div>`;
  else if (j === 'unclassified') acts += `<div class="card"><p>品質責任者の分類確認を待っています。</p>${can('hold_review') ? `<button class="sec" data-act="hold" data-id="${id}" data-code="staff_manual">品質責任者確認（保留）に回す</button>` : ''}</div>`;
  if (j === 'quality_review' && can('release_hold')) acts += `<div class="card"><h3>保留の解除（品質責任者のみ）</h3><label for="rr">解除の理由（必須。個人情報を書かない）</label><p class="sub" style="margin:0 0 4px">Googleの口コミは、30日を超えて保存できません。この欄は、記録として残るため、口コミの文言を引用せず、要点だけを書いてください。</p><input type="text" id="rr" maxlength="250">${(a && a.fact_check_needed) || /営業時間|定休日|値段|料金|アレルギー|予約|メニュー/.test(latest.body) ? `<label for="rf">事実確認の結果（必須。口コミの文言を引用せず、要点だけ）</label><input type="text" id="rf" maxlength="250">` : '<input type="hidden" id="rf" value="">'}<p><button data-act="release" data-id="${id}" data-rev="${latest.id}">保留を解除（通常にする）</button></p></div>`;
  if (j === 'quality_review' && !can('release_hold')) acts += `<div class="card"><p>⛔ この口コミは品質責任者の確認待ちです。あなたの役割（${ROLE[me.role]}）では解除できません。</p></div>`;
  if (j === 'insufficient_base_info') acts += `<div class="card"><p>店舗の返信方針を登録すると、未分類に戻ります。</p>${MODE === 'admin' ? '<a class="btn" href="#/settings">店舗情報を開く</a>' : '<p class="sub">管理者に、店舗情報の登録を依頼してください。</p>'}</div>`;
  if (j === 'normal_reply' && can('hold_review')) acts += `<div class="card"><h3>気になる点がある場合</h3><label for="hn">理由（任意）</label><input type="text" id="hn" maxlength="200"><p><button class="sec" data-act="hold" data-id="${id}" data-code="staff_manual">品質責任者確認（保留）に引き上げ</button></p></div>`;
  return `<div class="card"><h2 style="margin-top:0">口コミ</h2><div class="text">${esc(latest.body)}</div>
    <p class="sub">投稿日：${esc(r.posted_on || '—')}　登録：${fmt(r.created_at)}</p></div>
    ${j === 'normal_reply' ? '' : acts}
    <details class="card"><summary><b>分析結果・判定の履歴・口コミの更新・保留への引き上げ</b>（確認用）</summary>${j === 'normal_reply' ? acts : ''}<h3>分析結果</h3>${a ? `<p>${esc(a.summary)}</p><p>意図：<b>${esc(INTENT[a.intent] || '（旧版の分析）')}</b>　返信方針：<b>${esc(POLICY[a.policy] || '—')}</b></p><p>感情：<b>${{ positive: '好意的', neutral: '中立', negative: '否定的' }[a.sentiment]}</b>　話題：${a.topics.map(t => `<span class="badge b-info">${esc(t)}</span>`).join(' ') || 'なし'}</p>
    <p>重大案件の規則判定（DBが本文から独立に算出）：${a.severe_codes.length ? a.severe_codes.map(c => `<span class="badge b-danger">⛔ ${SEVL[c]}</span>`).join(' ') : '<span class="badge b-ok">該当なし</span>'}　事実確認：${a.fact_check_needed ? '<span class="badge b-danger">⛔ 必要</span>' : '<span class="badge b-ok">不要</span>'}</p>
    <p class="sub">分析器：${esc(a.analyzer_version)}（外部AIではありません。内容は、人が確認してください）</p>` : '<p>まだ分析されていません。</p>'}
    <details><summary>判定の履歴</summary>${d.events.map(e => `<div class="sub">${fmt(e.at)} ${esc(e.from_judgment || '—')} → ${esc(e.to_judgment)}（${esc(e.source)}${e.reason_code ? '／' + esc(e.reason_code) : ''}）${e.note ? ' ' + esc(e.note) : ''}</div>`).join('')}</details></details>`;
}

const REASONS = ['文章を自然にした', '事実関係を直した', '店舗らしい言い回しに直した', '定型文を省いた', '長さを調整した', '口コミの内容に合わせた'];
function fixFields(sevMin) {   // 修正の記録：分類・重さ（既定値なし）・理由
  return `<div class="note"><b>重さは、既定値がありません。必ず選んでください。</b>　直した内容は、学習の元になります。</div>
    <fieldset><legend>① 修正の分類（1つ以上）</legend>${Object.entries(EC).map(([k, l]) => `<label class="opt"><input type="checkbox" name="ec" value="${k}">${l}</label>`).join('')}</fieldset>
    <fieldset><legend>② 重さ（必ず選ぶ）</legend>${Object.entries(SEV).map(([k, l]) => `<label class="opt"><input type="radio" name="sev" value="${k}">${l}${k === sevMin ? ' <span class="badge b-mute">機械の目安：この重さ以上</span>' : ''}</label>`).join('')}</fieldset>
    <label for="er">③ 理由（必須。短く。個人情報・顧客名を書かない）</label><input type="text" id="er" maxlength="200">
    <div class="row" style="margin-top:6px"><span class="sub">理由の例（押すと入力されます）：</span>${REASONS.map(x => `<button type="button" class="sec" data-act="reason-pick" data-t="${x}" style="min-height:36px;padding:2px 10px;font-weight:400">${x}</button>`).join('')}</div>
    <div id="sub-err" class="banner hold" role="alert" hidden></div>`;
}
function precheckFix() {   // 入力の不足を、送信の前に、その場で知らせる（分類・重さ・理由は、すべて必須。重さは、既定値なし）
  const miss = []; const cat = document.querySelector('input[name=ec]:checked'), sev = document.querySelector('input[name=sev]:checked'), why = $('#er').value.trim();
  if (!cat) miss.push('分類'); if (!sev) miss.push('重さ'); if (!why) miss.push('理由');
  if (!miss.length) return true;
  const e = $('#sub-err'); e.hidden = false; e.innerHTML = iconize('⚠ ') + '次の項目を入力してください：' + miss.join('、');
  (!cat ? document.querySelector('input[name=ec]') : !sev ? document.querySelector('input[name=sev]') : $('#er')).focus(); return false;
}
async function step2(d) {
  const r = d.review, id = r.id, dr = d.draft, isNormal = r.judgment === 'normal_reply';
  const sets = d.sets, set = sets[0];
  const recIdx = set ? Math.max(0, set.candidates.findIndex(c => c.recommended)) : 0;   // 推奨案を、最初に開く（選ぶのは人）
  const ti = ui.setTab[id] ?? recIdx;
  let out = '';
  if (!isNormal) out += `<div class="banner hold">⛔ 保留中のため、返信案の生成・候補の選択はできません。${dr ? '作成済みの返信案の編集は続けられます（提出・承認・投稿は、保留の解除後）。' : ''}</div>`;
  let gen = '', cand = '', edit = '';
  if (can('generate_reply')) gen += `<div class="card"><h3 style="margin-top:0">返信案の生成・再生成</h3>${sets.length ? `<label for="gr">再生成の理由（任意）</label><select id="gr"><option value="">（選択しない）</option><option>案が不自然</option><option>店舗の方針に合わない</option><option>事実確認が必要</option><option>その他</option></select>` : ''}<p><button class="${sets.length ? 'sec' : ''}" data-act="generate" data-id="${id}" ${isNormal ? '' : 'disabled'}>${sets.length ? '再生成する' : '3案を生成する'}</button> <span class="sub">1口コミにつき5回まで。</span></p></div>`;
  if (set) {
    const refs = set.references.filter(x => !x.is_case), cs = set.references.filter(x => x.is_case);
    const cur = set.candidates[ti], pol = d.analysis?.policy;
    cand += `<div class="card"><h3 style="margin-top:0">返信案（${fmt(set.created_at)}生成${sets.length > 1 ? `・全${sets.length}回` : ''}）</h3>${pol ? `<p class="sub">返信方針：<b>${esc(POLICY[pol] || pol)}</b>（口コミの意図から決定。3案は、同じ方針で、アプローチを変えています）</p>` : ''}
      ${['complaint', 'mixed', 'question', 'request'].includes(pol) ? '<p class="note">返信案は、口コミと登録済みの情報にある事実だけで作っています。原因・対応・改善の状況など、書かれていない事実は、含めていません。必要なときは、店舗に確認したうえで、追記してください。</p>' : ''}
      <div class="tabs" role="tablist">${set.candidates.map((c, i) => `<button class="${ti === i ? 'on' : ''}" data-act="tab" data-id="${id}" data-n="${i}" role="tab">案${c.idx}：${APPROACH[c.style] || c.style}${c.recommended ? ' ★推奨' : ''}${c.gate_pass === false ? ' ⛔' : ''}</button>`).join('')}</div>
      ${dr ? `<div class="text">${esc(cur.body)}</div>` : `<label for="ed-new">返信文（気になる点は、ここで、そのまま直せます。直さなければ、そのまま提出できます）</label><textarea id="ed-new" ${isNormal && can('edit_reply') ? '' : 'disabled'}>${esc(cur.body)}</textarea><div class="sub" id="cnt2">${cur.body.length}文字（500字以内）</div>`}
      <p class="sub">${dr ? cur.body.length + '文字　' : ''}参照した学習項目：${refs.length ? refs.map(x => `「${esc(x.content)}」`).join('、') : 'なし（承認済みで「適用中」の項目のみ参照されます）'}${cs.length ? `　参照した事例の結び：${cs.length}件` : ''}</p>
      ${qcHtml(cur, set)}
      <div style="margin:14px 0 0">${dr ? `<button class="sec" data-act="select" data-set="${set.id}" data-idx="${cur.idx}" ${isNormal && can('edit_reply') ? '' : 'disabled'}>この案に切り替える</button>` : `<div id="fix-block" hidden><h4 style="margin:.6em 0 .2em">修正の記録（直した内容を、記録します）</h4>${fixFields(null)}</div><p>${can('approve_reply') ? `<button data-act="select-submit" data-approve="1" data-set="${set.id}" data-idx="${cur.idx}" data-rid="${id}" ${isNormal && can('edit_reply') && can('submit_reply') ? '' : 'disabled'}>この返信を承認して完了</button> <button class="sec" data-act="select-submit" data-set="${set.id}" data-idx="${cur.idx}" data-rid="${id}" ${isNormal && can('edit_reply') && can('submit_reply') ? '' : 'disabled'}>提出だけする（承認は後で）</button>` : `<button data-act="select-submit" data-set="${set.id}" data-idx="${cur.idx}" data-rid="${id}" ${isNormal && can('edit_reply') && can('submit_reply') ? '' : 'disabled'}>この返信を提出（品質確認へ）</button>`} <span class="sub">直した場合は、修正の記録（3つ）が必要です。</span></p>`}</div></div>`;
  }
  if (dr) {
    const cur = dr.versions.find(v => v.id === dr.current_version_id), base = [...dr.versions].reverse().find(v => v.origin === 'candidate');
    edit += `<div class="card"><h3 style="margin-top:0">編集</h3>${dr.status === 'approved' ? '<div class="banner warn">承認済みです。編集すると承認は失効します。</div>' : ''}
      <label for="ed">返信文</label><textarea id="ed" ${['posted', 'needs_check'].includes(dr.status) ? 'disabled' : ''}>${esc(cur.body)}</textarea><div class="sub" id="cnt">${cur.body.length}文字（500字以内）</div>
      <p><button class="sec" data-act="save-edit" data-id="${dr.id}" data-rid="${id}" ${['posted', 'needs_check'].includes(dr.status) || !can('edit_reply') ? 'disabled' : ''}>編集を保存</button></p>
      ${base && cur.id !== base.id ? `<h3>AI案との差分（比較）</h3><div>${diffHtml(base.body, cur.body)}</div>` : ''}</div>`;
  }
  // 返信案がまだ選ばれていないとき：返信案（そのまま編集・提出できる）が主役。再生成は、その下。選ばれたあと：編集が主役。別の案への切り替え・再生成は、折りたたみ
  if (!dr) out += cand + (sets.length ? `<details class="card"><summary>再生成する</summary>${gen}</details>` : gen);
  else out += edit + `<details class="card"><summary>別の案に切り替える・再生成する</summary>${cand}${gen}</details>`;
  return out;
}

async function step3(d, editing) {
  const r = d.review, id = r.id, dr = d.draft;
  if (!dr) return '<div class="card">返信案がありません。②で案を選んでください。</div><button data-act="step" data-id="' + id + '" data-n="2">②へ戻る</button>';
  const cur = dr.versions.find(v => v.id === dr.current_version_id), edited = cur.origin === 'edit', isNormal = r.judgment === 'normal_reply';
  let out = editing ? '' : `<div class="card"><h3 style="margin-top:0">返信案の確認（${cur.body.length}文字）</h3><div class="text">${esc(cur.body)}</div></div>`;
  if (dr.status === 'awaiting_approval' && (can('approve_reply') || can('reject_reply'))) {   // 承認・差し戻しは、返信案の確認の、すぐ下
    const rejectBox = `<details class="reject-box"><summary>差し戻す（理由と分類を入力）</summary>
      <fieldset><legend>差し戻しの分類（1つ以上）</legend>${Object.entries(EC).map(([k, l]) => `<label class="opt"><input type="checkbox" name="rc" value="${k}">${l}</label>`).join('')}</fieldset>
      <label for="rj">差し戻しの理由（必須。短く）</label><input type="text" id="rj" maxlength="200">
      <div id="rej-err" class="banner hold" role="alert" hidden></div>
      <p><button class="dng" data-act="reject" data-id="${dr.id}" data-rid="${id}">差し戻す</button></p></details>`;
    out += `<div class="card"><div class="row">${can('approve_reply') ? `<button data-act="approve" data-id="${dr.id}" data-rid="${id}" data-v="${cur.id}" data-fp="${cur.fingerprint}" ${!isNormal ? 'disabled' : ''}>承認する</button>` : '<span class="sub">統括管理者は、承認できません（差し戻しのみ）。</span>'}</div>${rejectBox}</div>`;
  }
  if (!isNormal) out += '<div class="banner hold">⛔ 保留中のため、提出・承認・投稿はできません。保留の解除（品質責任者）を待ってください。</div>';
  if (dr.inspection) out += `<div class="card"><h3 style="margin-top:0">機械検査（最新の提出）</h3>${dr.inspection.result === 'pass' ? '<span class="badge b-ok">✔ 合格（安全に関わる機械検査）</span>' : '<span class="badge b-warn">⚠ 要修正</span>'}${dr.inspection.findings.map(f => `<div>・${esc(f.detail)} <span class="sub">（${esc(f.code)}）</span></div>`).join('')}<p class="sub">AIによる検査は、スタブには含まれません。</p></div>`;
  if (['drafting', 'needs_fix'].includes(dr.status)) {
    let hint = null; if (edited) hint = await api(`/api/drafts/${dr.id}/machine-hint`);
    const subDis = isNormal && can('submit_reply') ? '' : 'disabled';
    const submitBtn = can('approve_reply')
      ? `<button data-act="submit" data-approve="1" data-id="${dr.id}" data-rid="${id}" data-edited="${edited ? 1 : 0}" ${subDis}>承認して完了</button> <button class="sec" data-act="submit" data-id="${dr.id}" data-rid="${id}" data-edited="${edited ? 1 : 0}" ${subDis}>提出だけする（承認は後で）</button>`
      : `<button data-act="submit" data-id="${dr.id}" data-rid="${id}" data-edited="${edited ? 1 : 0}" ${subDis}>品質確認へ提出</button>`;
    const fixBadge = dr.status === 'needs_fix' ? '<span class="badge b-warn">差し戻し・要修正の返信案です</span>' : '';
    if (!edited) {   // 直していない場合：確認して、そのまま提出する（1操作）
      out += `<div class="card"><div class="row">${submitBtn}<span class="sub">AI案を修正せずに提出します（修正の記録は不要です）。</span>${fixBadge}</div></div>`;
    } else {
      const sevMin = hint && hint.min_severity;
      const REASONS = ['文章を自然にした', '事実関係を直した', '店舗らしい言い回しに直した', '定型文を省いた', '長さを調整した', '口コミの内容に合わせた'];
      out += `<div class="card"><h3 style="margin-top:0">修正の記録（3つを入力）</h3>
      <div class="note"><b>重さは、既定値がありません。必ず選んでください。</b>　直した内容は、学習の元になります。</div>
      <fieldset><legend>① 修正の分類（1つ以上）</legend>${Object.entries(EC).map(([k, l]) => `<label class="opt"><input type="checkbox" name="ec" value="${k}">${l}</label>`).join('')}</fieldset>
      <fieldset><legend>② 重さ（必ず選ぶ）</legend>${Object.entries(SEV).map(([k, l]) => `<label class="opt"><input type="radio" name="sev" value="${k}">${l}${k === sevMin ? ' <span class="badge b-mute">機械の目安：この重さ以上</span>' : ''}</label>`).join('')}</fieldset>
      <label for="er">③ 理由（必須。短く。個人情報・顧客名を書かない）</label><input type="text" id="er" maxlength="200">
      <div class="row" style="margin-top:6px"><span class="sub">理由の例（押すと入力されます）：</span>${REASONS.map(x => `<button type="button" class="sec" data-act="reason-pick" data-t="${x}" style="min-height:36px;padding:2px 10px;font-weight:400">${x}</button>`).join('')}</div>
      <details><summary>機械の概算と、削除・追加した文</summary><p class="sub">変更の割合 ${hint ? Math.round(hint.ratio * 100) : '—'}%。目安の下限：${hint ? SEV[hint.min_severity] : '—'}（これより軽く選ぶ場合は、理由に根拠を書いてください。記録は監視されます）。${hint && (hint.removed.length || hint.added.length) ? `<br>削除した文：${hint.removed.map(x => '「' + esc(x) + '」').join('') || 'なし'}／追加した文：${hint.added.map(x => '「' + esc(x) + '」').join('') || 'なし'}（学習候補の根拠になります）` : ''}</p></details>
      <div id="sub-err" class="banner hold" role="alert" hidden></div>
      <p>${submitBtn} ${fixBadge}</p></div>`;
    }
    if (edited && hint && can('propose_learning') && (hint.removed.length || hint.added.length)) {
      const lf = (list, kind, label) => list.map(x => `<div class="row"><span class="grow">「${esc(x)}」</span><button class="sec" data-act="l-from-edit" data-store="${r.store_id}" data-kind="${kind}" data-c="${esc(x)}">${label}</button></div>`).join('');
      out += `<details class="card"><summary><b>この修正を、学習候補にする（任意）</b></summary><p class="sub">学習候補は、品質責任者が確認し、承認された後に、次回の生成に反映されます（自動では反映されません）。重大な内容・補償・禁止語に関わる語句は、登録されません。</p>${lf(hint.removed, 'avoid_phrase', '避ける語句として提案')}${lf(hint.added, 'use_phrase', '使う語句として提案')}</details>`;
    }
    const lastRej = [...dr.events].reverse().find(e => e.event === 'rejected'); if (lastRej && dr.status === 'needs_fix') out += `<div class="banner warn">差し戻し理由：${esc(lastRej.detail.reason || '')}${(lastRej.detail.categories || []).length ? '（分類：' + lastRej.detail.categories.map(k => esc(EC[k] || k)).join('、') + '）' : ''}</div>`;
  }
  const nextBtn = (txt) => `<div class="card"><h3 style="margin-top:0">${txt}</h3>${d.nxt ? `<p><a class="btn" href="#/review/${d.nxt.id}">次の口コミへ</a> <span class="sub">${esc(d.nxt.excerpt || '')}</span></p>` : '<p class="sub">いま、対応が必要な口コミは、ありません。</p><p><a class="btn sec" href="#/home">ホームへ</a></p>'}</div>`;
  if (dr.status === 'awaiting_approval' && !can('approve_reply')) out += nextBtn('提出しました。品質責任者の承認を待っています');
  if (dr.status === 'posted') out += nextBtn('投稿を記録しました');
  if (dr.status === 'awaiting_approval' && can('approve_reply')) {   // 承認の判断材料（口コミ・AI案との差分・修正の記録）を、この画面に集める
    const baseV = [...dr.versions].reverse().find(v => v.origin === 'candidate'), editV = [...dr.versions].reverse().find(v => v.categories);
    const lat = d.revisions[d.revisions.length - 1];
    out += `<div class="card"><h3 style="margin-top:0">承認の判断材料</h3>
      <h4 style="margin:.6em 0 .2em">元の口コミ（${'★'.repeat(r.star)}）</h4><div class="text">${esc(lat.body)}</div>
      <h4 style="margin:.8em 0 .2em">AI案との差分</h4>${baseV && cur.id !== baseV.id ? `<div>${diffHtml(baseV.body, cur.body)}</div>` : '<p class="sub">AI案のまま、修正なしです。</p>'}
      ${editV ? `<h4 style="margin:.8em 0 .2em">修正の記録</h4><p>分類：${(editV.categories || []).map(k => esc(EC[k] || k)).join('、') || 'なし'}　重さ：<b>${esc(SEV[editV.severity] || editV.severity || '—')}</b>${editV.below_machine_min ? ' <span class="badge b-warn">機械の目安より軽い選択</span>' : ''}</p><p>理由：${esc(editV.reason || '—')}</p>` : ''}</div>`;
  }
  if (dr.status === 'approved') {   // 投稿の記録：承認済みの文章を、コピーして、投稿済みにする（1操作）
    out += `<div class="card"><h3 style="margin-top:0">投稿して、記録する</h3><p class="sub">承認済みの文章を、Googleの画面に貼り付けて投稿してください。</p><div class="text" id="appr">${esc(cur.body)}</div><p><button data-act="post-done" data-id="${dr.id}" data-rid="${id}" ${can('record_post') ? '' : 'disabled'}>コピーして、投稿済みにする</button></p></div>`;
  }
  if (dr.status === 'posted') {   // 投稿後にGoogleで直した場合：承認文との差分を、学習の根拠にする（任意）
    out += dr.post_diff ? '<div class="note">投稿後の修正を記録しました。学習の根拠になります（同じ語句の修正が3件たまると、候補になります）。</div>'
      : `<details class="card"><summary><b>投稿のあと、Googleで文を直した場合（任意）</b></summary><p class="sub">実際に投稿した文を貼り付けると、承認した文との差分を、学習の根拠にします。直していなければ、何もしなくて構いません。</p><label for="pd-text">実際に投稿した文</label><textarea id="pd-text"></textarea><p><button class="sec" data-act="post-diff" data-id="${dr.id}" data-rid="${id}" ${can('record_post') ? '' : 'disabled'}>直した内容を、学習に使う</button></p></details>`;
  }
  if (dr.outcome) out += `<p class="sub">採否の記録：${dr.outcome === 'adopted_as_is' ? '無修正で採用' : '修正して採用'}</p>`;
  out += `<details class="card"><summary>経過</summary>${dr.events.map(e => `<div class="sub">${fmt(e.at)} ${esc(e.event)} ${e.mine ? '（あなた）' : ''}</div>`).join('')}</details>`;
  return out;
}

// ---------- 学習 ----------
async function learning() {
  const st = ui.learningStore; const d = await api('/api/learning' + (st ? '?store=' + st : ''));
  const byS = (s) => d.items.filter(i => i.status === s);
  const li = (i) => `<div class="card"><div class="row"><b>${LKIND[i.kind]}</b>「${esc(i.content)}」 <span class="badge ${LCLS[i.status]}">${LSTAT[i.status]}</span> <span class="sub">${esc(i.store_name)}／根拠 ${i.evidence}件（うち投稿後の差分 ${i.post_evidence || 0}件）／参照 ${i.used_count}回${i.origin === 'manual' ? '／手動の提案' : '／編集履歴の集計（機械）'}</span></div>${i.reasons && i.reasons.length ? `<div class="sub">修正の理由の例：${i.reasons.map(esc).join('／')}</div>` : ''}${i.reject_reasons && i.reject_reasons.length ? `<div class="sub">品質責任者が差し戻した理由：${i.reject_reasons.map(esc).join('／')}</div>` : ''}${i.note ? `<div class="sub">${esc(i.note)}</div>` : ''}
    <div class="row" style="margin-top:6px">${i.status === 'candidate' ? reviewUi(i) : ''}
    ${i.status === 'reviewed' ? approveUi(i) : ''}
    ${i.status === 'active' && can('review_learning') ? `<button class="sec" data-act="l-retire" data-id="${i.id}">廃止する</button>` : ''}</div></div>`;
  const stt = d.stats || { edits: 0, post_diffs: 0, categories: [], severities: [] };
  const maxN = Math.max(1, ...stt.categories.map(c => c.n));
  const stats = `<div class="card"><h3 style="margin-top:0">よく直される点（修正の記録 ${stt.edits}件・投稿後の差分 ${stt.post_diffs}件）</h3>${stt.categories.length ? stt.categories.map(c => `<div class="row" style="gap:10px"><span style="flex:0 0 12em">${esc(EC[c.cat] || c.cat)}</span><span style="flex:1 1 auto;background:var(--brand-soft);border-radius:4px;height:14px;position:relative"><span style="position:absolute;left:0;top:0;bottom:0;width:${Math.round(c.n / maxN * 100)}%;background:var(--brand);border-radius:4px"></span></span><b>${c.n}件</b></div>`).join('') : '<p class="sub">まだ修正の記録がありません。返信案を直して提出すると、ここに集まります。</p>'}${stt.rejects ? `<h4 style="margin:.8em 0 .2em">差し戻しの傾向（${stt.rejects}件）</h4>${stt.reject_categories.map(c => `<div class="row" style="gap:10px"><span style="flex:0 0 12em">${esc(EC[c.cat] || c.cat)}</span><b>${c.n}件</b></div>`).join('')}` : ''}<p class="sub">同じ語句の修正が3件たまると、学習の候補になります（差し戻された返信の修正を含む場合は、2件で候補になります）。「文章量の調整」で短くする修正が3件たまると、「文量：短め」の候補になります。投稿後にGoogleで直した内容も、同じように集まります。</p></div>`;
  return `<h1>店舗学習</h1><div class="note">学習項目は、<b>承認されて「適用中」になったものだけ</b>が、生成時に参照されます。修正履歴から自動で「適用中」になることはありません。学習の効果は未検証です。共通ルールは、M1には含まれません。</div>
    <div class="row"><label for="ls" class="grow" style="margin:0">店舗</label><select id="ls" data-act="learning-store" class="grow">${storeOptions(st, true)}</select></div>
    ${stats}
    ${can('propose_learning') ? `<div class="card"><h3 style="margin-top:0">候補を作る（AI案との差分・投稿後の差分・文量の機械の集計）</h3><p class="sub">同じ語句が、異なる返信で3回以上、削除／追加された場合に、候補になります（重大な事実誤認の修正は1件で候補）。禁止語・補償・重大案件の規則を緩める内容は、登録されません。</p>
      <div class="row"><select id="ps" class="grow">${storeOptions(st)}</select><button data-act="l-propose-edits">候補を作る</button></div>
      <details style="margin-top:8px"><summary>手動で提案する</summary><label for="pk">種類</label><select id="pk">${Object.entries(LKIND).map(([k, l]) => `<option value="${k}">${l}</option>`).join('')}</select><label for="pc">内容</label><input type="text" id="pc" maxlength="200"><p><button class="sec" data-act="l-propose">提案する</button></p></details></div>` : ''}
    <h2>確認待ち（候補）</h2>${byS('candidate').map(li).join('') || '<p class="sub">ありません</p>'}
    <h2>承認待ち（確認済み）</h2>${byS('reviewed').map(li).join('') || '<p class="sub">ありません</p>'}
    <h2>適用中</h2>${byS('active').map(li).join('') || '<p class="sub">ありません</p>'}
    <h2>却下・廃止</h2>${[...byS('rejected'), ...byS('retired')].map(li).join('') || '<p class="sub">ありません</p>'}
    <h2>成功事例（結びの文）</h2><p class="sub">★4以上で承認された返信の結びの文が、候補になります。品質責任者が確認（自分が書いた返信は確認できません）して適用します。</p>
    ${d.cases.map(c => `<div class="card"><div class="row"><b>${esc(c.store_name)}</b> <span class="badge ${LCLS[c.status] || 'b-mute'}">${esc(CSTAT[c.status] || c.status)}</span> ${c.tags.map(t => `<span class="badge b-mute">${esc(t)}</span>`).join(' ')}</div><div class="text">${esc(c.closing)}</div>
      ${c.status === 'candidate' && can('review_learning') ? `<button data-act="c-status" data-id="${c.id}" data-s="active">事例として適用</button> ` : ''}${c.status !== 'retired' && can('review_learning') ? `<button class="sec" data-act="c-status" data-id="${c.id}" data-s="retired">廃止</button>` : ''}</div>`).join('') || '<p class="sub">ありません</p>'}
    <details class="card"><summary>状態遷移の記録（追記専用）</summary>${d.events.slice(0, 60).map(e => `<div class="sub">${fmt(e.at)} ${esc(e.from_status || '—')} → ${esc(e.to_status)}（${esc(e.source)}）${e.note ? ' ' + esc(e.note) : ''}</div>`).join('')}</details>`;
}

function reviewUi(i) {   // 確認できる人：品質責任者（提案・根拠の修正に関与していない人）。統括管理者は、品質責任者が提案・修正に関わった項目のみ（独立した品質責任者がいない場合。DBの規則と同じ）
  const ok = can('review_learning') || (can('review_ql_learning') && i.involves_ql);
  if (!ok) return '<span class="sub">' + (can('review_ql_learning') ? '統括管理者が確認できるのは、品質責任者が提案・修正に関わった項目のみです' : '確認できるのは、品質責任者です') + '</span>';
  if (i.involved_me) return '<span class="sub">⚠ あなたは、この項目の提案、または根拠となる修正（作成・選択・編集・提出・分類）に関わったため、確認できません</span>';
  return `<button data-act="l-review" data-id="${i.id}" data-d="accept">確認済みにする</button><button class="dng" data-act="l-review" data-id="${i.id}" data-d="reject">却下</button>`;
}
function approveUi(i) {   // 承認できる人：品質責任者が提案した項目→統括管理者のみ／統括管理者は、品質責任者が関わった項目か、品質責任者が確認した項目／それ以外→品質責任者。提案・根拠の修正に関与した人は、不可（DBが強制）。却下は、DBの規則（review_learning、または統括管理者の review_ql_learning＋品質責任者が関わった項目）と同じ条件で、常に出す（止まった項目を、却下できる）
  const needAdmin = i.proposer_role === 'quality_lead';
  const adminOk = needAdmin || i.involves_ql || i.reviewer_role === 'quality_lead';
  const mayRole = me.role === 'admin' ? adminOk : (me.role === 'quality_lead' && !needAdmin);
  const rej = (can('review_learning') || (can('review_ql_learning') && i.involves_ql)) ? `<button class="dng" data-act="l-review" data-id="${i.id}" data-d="reject">却下</button>` : '';
  if (!can('approve_learning') || !mayRole) return `<span class="sub">⚠ ${needAdmin ? '品質責任者が提案した項目は、統括管理者が承認します（D-5）' : '承認できるのは、品質責任者、または（品質責任者が関わった・確認した項目のみ）統括管理者です'}</span>${rej}`;
  if (i.involved_me) return `<span class="sub">⚠ あなたは、この項目の提案、または根拠となる修正に関わったため、承認できません</span>${rej}`;
  if (i.evidence_drafts < 3 && i.reviewed_by_me) return `<span class="sub">⚠ 根拠の修正が3件未満の項目は、確認した人とは別の人が承認します（DBが強制）</span>${rej}`;
  return `<button data-act="l-approve" data-id="${i.id}">承認して適用</button>${rej}`;
}
// ---------- 設定・管理（店舗情報。顧客・店舗・スタッフの登録は、A-H1の判断後） ----------
const FACT_KINDS = [['業種', '業種'], ['店舗の特徴', '店舗の特徴'], ['提供', '商品・サービス'], ['接客方針', '接客方針'], ['営業時間', '営業時間'], ['その他の返信方針', 'その他の返信方針']];
// 顧客・店舗の登録と、通常利用のアクセス管理（統括管理者のみ）。店舗情報の入力とは、画面を分ける
async function adminPage() {
  if (me.role !== 'admin') return '<h1>顧客・店舗</h1><p class="sub">顧客・店舗の登録は、統括管理者のみです。</p>';
  const ov = await api('/api/admin/overview'), ac = await api('/api/admin/access'), ev = await api('/api/admin/access/events');
  const issued = ui.issued; ui.issued = null;   // 発行した URL・コードは、1回だけ表示する
  const ai = await api('/api/admin/ai-usage').catch(() => null);
  return `<h1>顧客・店舗の登録</h1>${adminCard(ov)}${accessCard(ac, ev, issued)}${aiCard(ai, ov)}`;
}
// 店舗情報の入力（返信の方針・店舗紹介文・キーワードなど）
async function settings() {
  if (!me.stores.length) return `<h1>店舗情報</h1><p class="sub">登録された店舗がありません。${me.role === 'admin' ? '<a href="#/admin">顧客・店舗の登録</a>から、店舗を追加してください。' : '統括管理者が、店舗を登録します。'}</p>`;
  const sid = ui.storeSel || me.stores[0]?.id; ui.storeSel = sid; const d = await api(`/api/stores/${sid}/info`);
  const edit = can('manage_store_info'); const p = d.profile;
  const label = (k) => k;
  return `<h1>店舗情報</h1><div class="row"><label for="ss" class="grow" style="margin:0">店舗</label><select id="ss" data-act="store-sel" class="grow">${storeOptions(sid)}</select></div>
  <div class="card"><h2 style="margin-top:0">返信の文体・語調・方針${p ? '' : ' <span class="badge b-warn">❓ 未登録（この店舗の口コミは、基礎情報不足で保留になります）</span>'}</h2>
  <label for="pt1">語調</label><select id="pt1" ${edit ? '' : 'disabled'}>${[['polite', '丁寧'], ['friendly', '親しみ'], ['concise', '簡潔']].map(([k, l]) => `<option value="${k}" ${p?.tone === k ? 'selected' : ''}>${l}</option>`).join('')}</select>
  <label for="pt2">結びの文（店舗の標準。必須）</label><input type="text" id="pt2" value="${esc(p?.signoff || '')}" ${edit ? '' : 'disabled'} maxlength="100">
  <label for="pt3">避けたい表現（禁止語。カンマ区切り。返信に含まれる文は除かれ、機械検査で要修正になります）</label><input type="text" id="pt3" value="${esc((p?.ng_words || []).join(','))}" ${edit ? '' : 'disabled'}>
  ${edit ? '<p><button data-act="save-profile">保存</button></p>' : '<p class="sub">登録・変更は、品質責任者・統括管理者のみです。</p>'}</div>
  <div class="card"><h2 style="margin-top:0">店舗紹介文（カテゴリ別）</h2>
  <p class="sub">カテゴリと店舗紹介文は、返信を作るときの背景として参考にします（業態に合う言葉選び。質問への回答。口コミが営業時間に触れたときの営業時間の案内）。紹介文の文面は、返信に書き写しません。口コミに書かれていない内容は、足しません。登録した内容は、「修正」「削除」ができます（変更の履歴は、残ります。反映されるのは、これからの返信です）。</p>
  ${d.facts.map(f => ui.editFact === f.id && edit ? `<div class="card" style="margin:8px 0"><label for="efk">カテゴリ</label><input type="text" id="efk" maxlength="50" value="${esc(f.kind)}" autocomplete="off"><label for="efc">店舗紹介文（750字まで）</label><textarea id="efc" maxlength="750" rows="6" style="min-height:140px">${esc(f.content)}</textarea><p class="row"><button data-act="save-fact" data-id="${f.id}">保存</button><button class="sec" data-act="cancel-fact">キャンセル</button></p></div>` : `<div class="row" style="align-items:flex-start;flex-wrap:nowrap"><div class="grow" style="min-width:0;overflow-wrap:anywhere">・<b>${esc(label(f.kind))}</b>：${esc(f.content)}${f.status === 'confirmed' ? '' : ` <span class="badge b-mute">${esc(FSTAT[f.status] || f.status)}</span>`}</div>${edit ? `<span class="row" style="flex-wrap:nowrap;flex:0 0 auto"><button class="sec" data-act="edit-fact" data-id="${f.id}" aria-label="${esc(label(f.kind))}を修正">修正</button><button class="sec" data-act="remove-fact" data-id="${f.id}" aria-label="${esc(label(f.kind))}を削除">削除</button></span>` : ''}</div>`).join('') || '<p class="sub">ありません</p>'}
  ${edit ? `<details open><summary>追加</summary><label for="fk">カテゴリ</label><input type="text" id="fk" maxlength="50" placeholder="例：業種、店舗の特徴、営業時間、接客方針" autocomplete="off"><p class="sub" style="margin:4px 0 0">「営業時間」と入れると、口コミが営業時間に触れたときの案内に使われます。「業種」に、カフェ・美容室などと入れると、言葉選びの参考になります。</p><label for="fc">店舗紹介文（750字まで）</label><textarea id="fc" maxlength="750" rows="6" style="min-height:140px" placeholder="お店の特徴・商品・サービス・接客の方針などを書いてください。返信を作るときの背景として参考にします（書いた文は、そのまま返信には使いません）。"></textarea><p><button class="sec" data-act="add-fact">追加</button></p></details>` : ''}</div>
  <div class="card"><h2 style="margin-top:0">キーワード</h2><p class="sub">MEO対策で、返信に自然に入れたい言葉を、分類ごとに登録します（各分類10個まで・各30字まで）。称賛・要望への返信に、1文だけ、添えられます（苦情・質問・混在には、入れません）。口コミに出てくる語が、優先されます。</p>
    <div id="kw-list">${KW_CATS.map(([cat, hint]) => `<div style="margin:8px 0"><b>${cat}</b> <span class="sub">${hint}</span><div class="row" role="list" aria-label="${cat}のキーワード">${((p?.keywords || {})[cat] || []).map((k, i) => `<span class="badge b-brand" role="listitem" data-kw="${esc(k)}" data-c="${esc(cat)}" style="padding-right:2px">${esc(k)}${edit ? `<button type="button" class="sec" data-act="del-kw" data-c="${esc(cat)}" data-i="${i}" aria-label="${esc(k)}を削除" style="min-height:32px;padding:0 10px;border:0;background:transparent">×</button>` : ''}</span>`).join('') || '<span class="sub">まだありません</span>'}</div></div>`).join('')}</div>
    ${edit && p ? `<div class="row" style="margin-top:8px;flex-wrap:nowrap"><label class="sr-only" for="kwc">分類</label><select id="kwc" style="flex:0 0 auto;width:auto">${KW_CATS.map(([cat]) => `<option value="${cat}">${cat}</option>`).join('')}</select><label class="sr-only" for="kwn">キーワードを追加</label><input type="text" id="kwn" placeholder="例）渋谷、恵比寿（カンマで、まとめて追加）" style="flex:1;min-width:0" autocomplete="off"><button class="sec" data-act="add-kw">追加</button></div>` : ''}
    ${!p ? '<p class="sub">先に、「返信の文体・語調・方針」を保存してください。</p>' : !edit ? '<p class="sub">登録・変更は、品質責任者・統括管理者のみです。</p>' : ''}</div>
  ${can('propose_learning') ? `<div class="card"><h2 style="margin-top:0">使いたい表現</h2><p class="sub">店舗として使いたい表現は、学習候補として提出します。品質責任者の確認・承認の後に、称賛・要望の返信に使われます（店舗学習の画面で確認できます）。</p><label for="up">使いたい表現（1文）</label><input type="text" id="up" maxlength="200"><p><button class="sec" data-act="l-use-phrase">学習候補として提出</button></p></div>` : ''}
  ${me.role === 'admin' ? '<p class="sub">スタッフの登録・役割の変更は、この画面からは行えません（管理者の手順）。</p>' : '<p class="sub">顧客・店舗の登録は、統括管理者が行います。</p>'}`;
}
const ASTAT = { active: '有効', revoked: '失効', expired: '期限切れ', none: '未発行' };
const EVL = { url_ok: 'URLを開いた', url_rejected: 'URLの拒否（失効・無効）', code_ok: 'コード入力に成功', code_fail: 'コード入力に失敗', scope_rejected: '範囲外の拒否', session_revoked: '途中で終了（失効など）', logout: '担当者の切り替え' };
const fdt = (t) => t ? new Date(t).toLocaleDateString('ja-JP') : '—';
function accessCard(ac, ev, issued) {
  if (!ac) return '';
  const banner = !issued ? '' : issued.kind === 'url'
    ? `<div class="banner ok" role="status"><b>店舗専用URLを発行しました（この画面でだけ表示されます）</b><p class="text" id="issued">${esc(location.origin + issued.value)}</p><button class="sec" data-act="copy-issued">URLをコピー</button></div>`
    : `<div class="banner ok" role="status"><b>${esc(issued.name)} の担当者コードを発行しました（この画面でだけ表示されます）</b><p class="text" id="issued" style="font-size:1.4rem;letter-spacing:.2em">${esc(issued.value)}</p><button class="sec" data-act="copy-issued">コードをコピー</button><p class="sub">本人にだけ渡してください。共有しないでください。</p></div>`;
  return `<div class="card"><h2 style="margin-top:0">通常利用のアクセス管理（統括管理者のみ）</h2>
    <p class="sub">通常利用は、ログインなしで、店舗専用URLを開き、担当者コードを入力して使います。承認・学習の確認／承認・管理は、ログインした人だけです。</p>${banner}
    <label for="ar">理由（必須。発行・失効の記録に残ります。個人情報を書かない）</label><input type="text" id="ar" maxlength="200">
    <h3>店舗専用URL</h3>
    ${ac.urls.map(u => `<div class="row"><span class="grow"><b>${esc(u.store_name)}</b>${u.label ? '（' + esc(u.label) + '）' : ''} <span class="badge ${u.status === 'active' ? 'b-ok' : 'b-mute'}">${ASTAT[u.status]}</span> <span class="sub">期限 ${fdt(u.expires_at)}／最終使用 ${fdt(u.last_used_at)}</span></span>${u.status === 'active' ? `<button class="dng" data-act="url-revoke" data-id="${u.id}">失効</button>` : ''}</div>`).join('') || '<p class="sub">まだありません</p>'}
    <details><summary>URLを発行する</summary><label for="us">店舗</label><select id="us">${me.stores.map(x => `<option value="${x.id}">${esc(x.client_name)} / ${esc(x.name)}</option>`).join('')}</select>
      <label for="ul">メモ（任意。例：レジ横のタブレット）</label><input type="text" id="ul" maxlength="100"><label for="ud">有効日数（1〜365）</label><input type="text" id="ud" value="90" inputmode="numeric"><p><button data-act="url-issue">発行する</button></p></details>
    <h3>担当者コード（運用担当者）</h3>
    ${ac.operators.map(o => `<div class="row"><span class="grow"><b>${esc(o.display_name)}</b> <span class="sub">担当：${o.clients.map(esc).join('、') || 'なし'}</span> <span class="badge ${o.code_status === 'active' ? 'b-ok' : 'b-mute'}">${ASTAT[o.code_status]}</span> <span class="sub">${o.code_status === 'none' ? '' : '期限 ' + fdt(o.code_expires_at)}</span></span>
      <button class="sec" data-act="code-issue" data-id="${o.staff_id}" data-name="${esc(o.display_name)}">${o.code_status === 'none' ? '発行' : '再発行'}</button>${o.code_status === 'active' ? `<button class="dng" data-act="code-revoke" data-id="${o.staff_id}">失効</button>` : ''}</div>`).join('') || '<p class="sub">運用担当者がいません</p>'}
    <details><summary>最近のアクセスの記録</summary>${ev.slice(0, 30).map(e => `<div class="sub">${fmt(e.at)} ${esc(EVL[e.event] || e.event)} ${e.staff ? '：' + esc(e.staff) : ''} ${e.store_name ? '（' + esc(e.store_name) + '）' : ''}</div>`).join('') || '<p class="sub">まだありません</p>'}</details></div>`;
}
// AIの利用量・推定料金（店舗別・月別）。サーバー起動後の分（メモリ）。請求額は、Googleの請求画面で確認する
function aiCard(ai, ov) {
  if (!ai) return '';
  const nm = (k) => { const [sid, mon] = String(k).split('|'); const s = (ov?.clients || []).flatMap(c => c.stores).find(x => x.id === sid); return `${esc(s?.name || '（店舗なし）')}・${esc(mon || '')}`; };
  return `<div class="card"><h2 style="margin-top:0">AIの利用量・料金</h2><p class="sub">使用中：<b>${esc(ai.config.provider === 'gemini' ? 'Gemini（分析：' + esc(ai.config.models?.analyze || ai.config.model) + '／方針：' + esc(ai.config.models?.plan || ai.config.model) + '／返信生成：' + esc(ai.config.models?.generate || ai.config.model) + '）' : 'ローカルの雛形（外部AIは、使っていません）')}</b>　APIキー：${ai.config.api_key_set ? '設定済み' : '未設定'}</p>
    ${ai.rows.length ? `<table><thead><tr><th>店舗・月</th><th>モデル</th><th>呼び出し</th><th>再試行</th><th>エラー</th><th>入力トークン</th><th>出力＋思考トークン</th><th>推定料金（USD）</th></tr></thead><tbody>${ai.rows.map(r => `<tr><td>${nm(r.key)}</td><td>${esc(r.model || '-')}</td><td>${r.calls}</td><td>${r.retries}</td><td>${r.errors}</td><td>${r.input_tokens}</td><td>${r.output_tokens + r.thought_tokens}</td><td>${r.est_cost_usd}</td></tr>`).join('')}</tbody></table>` : '<p class="sub">まだ、記録がありません。</p>'}
    <p class="sub">${esc(ai.note)}</p></div>`;
}
function adminCard(ov) {
  if (!ov) return '';
  return `<div class="card"><h2 style="margin-top:0">顧客・店舗の登録（統括管理者のみ）</h2>
    ${ov.clients.map(c => `<div>・<b>${esc(c.name)}</b>：${c.stores.map(x => esc(x.name)).join('、') || '店舗なし'}</div>`).join('') || '<p class="sub">顧客がありません</p>'}
    <details ${ov.clients.length ? '' : 'open'}><summary>顧客を追加</summary><label for="ac">顧客名</label><input type="text" id="ac" maxlength="100"><p><button class="sec" data-act="add-client">顧客を追加</button></p></details>
    <details ${ov.clients.length ? 'open' : ''}><summary>店舗を追加</summary><label for="asc">顧客</label><select id="asc">${ov.clients.map(c => `<option value="${c.id}">${esc(c.name)}</option>`).join('')}</select><label for="asn">店舗名</label><input type="text" id="asn" maxlength="100"><p><button data-act="add-store">店舗を追加</button> <span class="sub">追加後、下の店舗情報（語調・方針など）を登録してください。登録するまでは、口コミは基礎情報不足で保留になります。</span></p></details></div>`;
}

// ---------- Google連携（A4）：状態の表示・投稿の入口。可否の判断は、サーバー・DBが行う（画面は、補助）。本文・トークンは、この画面に出さない ----------
const GPOST = { queued: ['b-warn', '⏳ 投稿待ち'], sending: ['b-warn', '⏳ 送信中（結果を確認しています）'], unknown: ['b-warn', '⏳ 送信中（結果を確認しています）'], conflict: ['b-danger', '⚠ 要確認（Googleに別の返信があります）'], failed: ['b-danger', '⚠ 投稿に失敗'], cancelled: ['b-mute', '取り消し'] };
const GDONE = { pending: ['b-warn', '✔ 投稿済み（Googleで審査中）'], approved: ['b-ok', '✔ 公開済み'], rejected: ['b-danger', '⚠ Googleが却下'] };
const GREPLY = { pending: '審査中', approved: '公開済み', rejected: '却下', unspecified: '状態不明' };
const GERR = { reauth_required: 'Googleとの連携の再認証が必要です。', unauthorized: 'Googleの認証が切れています。連携を確認してください。', location_unverified: 'この拠点は、Googleで確認が済んでいないか、権限がありません。', review_deleted: 'Google上で、口コミが削除されています。', approval_invalid: '承認が無効になりました。もう一度、承認を確認してください。', review_on_hold: '口コミが保留中です。', not_connected: 'Googleとの連携が解除されています。', consent_missing: '顧客の同意が確認できません。', integrity: '承認した文との不一致を検出したため、送りませんでした。', reply_exists: 'Googleに既存の返信があります。上書きはしません。', reply_differs: 'Googleに、別の内容の返信があります。上書きはしません。', rate_limited: 'Googleの利用制限のため、しばらく後に、再試行されます。', api_error: 'Google側のエラーのため、投稿できませんでした。' };
function postBadge(send, google) {
  if (!send) return '';
  const m = send === 'succeeded' ? (GDONE[google] || ['b-warn', '✔ 投稿済み（公開の確認ができていません）']) : GPOST[send];
  return m ? `<span class="badge ${m[0]}">${m[1]}</span>` : '';
}
function listGbp(r) {   // 一覧の行：Google由来の印と、Googleの返信・投稿の状態（本文なし）
  if (!r.gbp_linked) return '';
  const po = postBadge(r.gbp_post_state, r.gbp_google_state);
  return '<span class="badge b-mute">Google</span> ' + (po || (r.gbp_reply_present ? `<span class="badge b-mute">Googleの返信：${GREPLY[r.gbp_reply_state] || '状態不明'}</span>` : ''));
}
function gbpCard(d, isNormal) {
  const g = d.gbp; if (!g || !g.linked) return '';
  const dr = d.draft, p = g.post, id = d.review.id;
  const cur = dr && dr.versions.find(v => v.id === dr.current_version_id);
  const open = p && ['queued', 'sending', 'unknown'].includes(p.send_state), done = p && p.send_state === 'succeeded';
  let why = '';
  if (g.deleted) why = 'Google上で、この口コミは削除されています。';
  else if (done) why = 'この返信は、すでに、Googleへ投稿済みです。';
  else if (open) why = '投稿の処理中です。完了まで、返信文の編集はできません。';
  else if (p && p.send_state === 'conflict') why = 'Googleに、すでに、返信があります。上書きはしません。Googleの画面で確認し、口コミを同期してください（同期で、返信の有無が反映されます）。';
  else if (g.reply_present) why = 'Googleに既存の返信があります。上書きはしません。Googleの画面で確認してください。';
  else if (!dr || dr.status !== 'approved') why = '返信案が承認されると、投稿できます。';
  else if (!isNormal) why = '保留中のため、投稿できません。';
  const canPost = can('post_gbp') && !why;
  const cause = p && ['failed', 'conflict'].includes(p.send_state) && p.error_kind ? `<p class="sub">${esc(GERR[p.error_kind] || '理由：' + p.error_kind)}</p>` : '';
  const viol = p && p.policy_violation ? `<p class="sub">Googleの指摘：${esc(p.policy_violation)}</p>` : '';
  const confirm = ui.gp?.[id] && canPost && cur ? `<div class="banner warn" role="alertdialog" aria-labelledby="gp-t"><b id="gp-t">この内容で、Googleに投稿します</b>
    <p class="sub">投稿先：${esc(d.review.store_name)}${g.location_title ? ' ／ Googleの拠点：' + esc(g.location_title) : ''}</p>
    <div class="text" id="gp-text">${esc(cur.body)}</div>
    <p class="sub">投稿すると、Google上で、公開される場合があります（Googleの審査があります）。承認した文が、そのまま、送られます。</p>
    <div class="row"><button data-act="gbp-post-go" data-id="${dr.id}" data-rid="${id}">投稿する</button> <button class="sec" data-act="gbp-post-close" data-rid="${id}">やめる</button></div></div>` : '';
  return `<div class="card" id="gbp-card"><h3 style="margin-top:0">Googleへの投稿</h3>
    <div class="row">${g.reply_present ? `<span class="badge b-mute">Googleの返信：あり（${GREPLY[g.reply_state] || '状態不明'}）</span>` : '<span class="badge b-mute">Googleの返信：なし</span>'} ${p ? postBadge(p.send_state, p.google_state) : ''}</div>
    ${cause}${viol}${why ? `<p class="sub">${esc(why)}</p>` : ''}
    <div class="row">${canPost ? `<button data-act="gbp-post-open" data-rid="${id}">Googleへ投稿…</button>` : ''}${p && p.send_state === 'queued' && can('post_gbp') ? ` <button class="sec" data-act="gbp-post-cancel" data-id="${p.id}">投稿を取り消す</button>` : ''}</div>${confirm}</div>`;
}
async function accountPage() {
  return `<h1>パスワードの変更</h1><div class="card"><form data-form="pw-change" autocomplete="off">
    <p class="sub">12文字以上。ログイン名を含めないでください。変更すると、他の端末のログインは、すべて、無効になります。</p>
    <label for="pw0">現在のパスワード</label><input type="password" id="pw0" autocomplete="current-password" required>
    <label for="pw1">新しいパスワード（12文字以上）</label><input type="password" id="pw1" autocomplete="new-password" minlength="12" maxlength="200" required>
    <label for="pw2">新しいパスワード（確認）</label><input type="password" id="pw2" autocomplete="new-password" minlength="12" maxlength="200" required>
    <p><button type="submit">パスワードを変更する</button></p></form></div>`;
}
async function gbpPage() {
  if (!can('view_gbp')) return '<h1>Google連携</h1><p class="sub">この画面は、統括管理者・品質責任者のみです。</p>';
  const o = await api('/api/admin/gbp'), manage = can('manage_gbp');
  const CST = { pending: '接続の途中（Googleでの同意が、終わっていません）', connected: '接続中', not_connected: '未接続', reauth_required: '再認証が必要', disconnected: '解除済み', revoke_pending: '解除済み（Google側の失効は未完了）' };
  const RST = { succeeded: '成功', partial: '一部のみ成功', failed: '失敗', running: '実行中' };
  const setup = o.setup && o.setup.configured === false ? '<div class="banner warn">Googleの連携は、申請・設定待ちです（Business Profile APIの利用申請と、OAuthクライアントの設定が必要です）。接続は、まだ、できません。</div>' : '';
  const cards = o.clients.map(cl => {
    const cn = cl.connection || { status: 'not_connected' }, cs = cl.consent, st = cl.sync_settings, last = cl.sync_runs?.[0], rc = cl.review_counts || {};
    const consent = cs && cs.kind === 'granted' ? `同意済み（${esc(cs.consent_version)}／${(cs.scopes || []).map(esc).join('・')}）` : '未同意（Google連携の前に、顧客の同意の記録が必要です）';
    const locs = cl.locations.length ? cl.locations.map(l => `<div class="row" data-loc="${l.id}"><b>${esc(l.title || l.gbp_location)}</b>${l.verified === false ? ' <span class="badge b-warn">未確認の拠点</span>' : ''}
      ${manage ? `<select name="store" aria-label="紐付ける店舗"><option value="">店舗を選ぶ</option>${cl.stores.map(s => `<option value="${s.id}" ${s.id === l.store_id ? 'selected' : ''}>${esc(s.name)}</option>`).join('')}</select><button class="sec" data-act="gbp-link" data-id="${l.id}">紐付ける</button>${l.store_id ? `<button class="sec" data-act="gbp-unlink" data-id="${l.id}">紐付けを外す</button>` : ''}` : `<span class="sub">${l.store_name ? '店舗：' + esc(l.store_name) : '店舗：未紐付け'}</span>`}</div>`).join('') : '<p class="sub">拠点は、まだ、取得されていません。</p>';
    const runs = (cl.sync_runs || []).map(r => `<tr><td>${fmt(r.started_at)}</td><td>${r.trigger === 'auto' ? '自動' : '手動'}</td><td>${RST[r.status] || esc(r.status)}</td><td>${r.fetched}／${r.created}／${r.updated}／${r.deleted}</td><td>${r.error_kind ? esc(r.error_kind) : ''}</td></tr>`).join('');
    return `<div class="card" data-gc="${cl.id}"><h2 style="margin-top:0">${esc(cl.name)}</h2>
      <div class="row"><span class="badge ${cn.status === 'connected' ? 'b-ok' : cn.status === 'reauth_required' ? 'b-danger' : 'b-mute'}">連携：${CST[cn.status] || esc(cn.status)}</span><span class="sub">${consent}</span></div>
      ${cn.status === 'reauth_required' ? '<div class="banner hold">Googleとの連携の再認証が必要です。統括管理者が、もう一度、接続してください。</div>' : ''}
      ${cn.status === 'revoke_pending' ? '<div class="banner warn" role="alert">⚠ このアプリに保存したトークンと本文は、削除済みです。ただし、Google側の失効が、完了していません。顧客（または、接続に使ったGoogleアカウントの持ち主）が、Googleアカウントの「セキュリティ」→「サードパーティのアクセス」（または「アカウントにアクセスできるアプリ」）で、このアプリのアクセスを削除してください。</div>' : ''}
      ${manage ? `<details><summary>同意の記録</summary><label>版<input name="ver" value="v1" maxlength="20"></label>
        <label class="opt"><input type="checkbox" name="s_read" checked>口コミの取得</label><label class="opt"><input type="checkbox" name="s_post" checked>返信の投稿</label>
        <label>根拠のメモ（契約書の番号など）<input name="ev" maxlength="200"></label>
        <div class="row"><button class="sec" data-act="gbp-consent">同意を記録する</button>${cs && cs.kind === 'granted' ? '<button class="sec" data-act="gbp-consent-revoke">同意の取り消しを記録する</button>' : ''}</div></details>
        <div class="row" style="margin:8px 0"><button data-act="gbp-connect" ${cn.status === 'connected' ? 'class="sec"' : ''}>${cn.status === 'connected' ? 'Googleへ再接続' : 'Googleに接続'}</button>
        ${cn.status === 'connected' ? '<button class="sec" data-act="gbp-locsync">拠点を再取得</button><button class="dng" data-act="gbp-disconnect">連携を解除</button>' : ''}</div>` : ''}
      <h3>拠点と店舗の紐付け</h3>${locs}
      <h3>口コミの同期</h3>
      <p class="sub">${last ? `最終：${fmt(last.started_at)}（${RST[last.status] || esc(last.status)}${last.error_kind ? '／' + esc(last.error_kind) : ''}）` : 'まだ、同期していません'}${st && st.enabled && st.next_run_at ? `／次回予定：${fmt(st.next_run_at)}` : ''}｜Google由来の未返信 ${rc.unreplied ?? 0}件・返信あり ${rc.replied ?? 0}件</p>
      <div class="row"><button data-act="gbp-reviews-sync" ${cn.status === 'connected' ? '' : 'disabled'}>今すぐ同期</button></div>
      ${cl.sync_state && cl.sync_state.enabled && !cl.sync_state.responsible_ok ? '<div class="banner hold" role="alert">⚠ 自動同期は、止まっています。同期の責任者が、有効な統括管理者ではなくなりました。統括管理者が、自動同期の設定を、あらためて、有効にしてください（有効にした人が、責任者になります）。</div>' : ''}
      ${manage ? `<details><summary>自動同期の設定${st && st.enabled ? '（有効）' : '（無効）'}</summary><p class="sub">有効にした人が、同期の責任者として記録されます。</p>
        <label class="opt"><input type="checkbox" name="en" ${st && st.enabled ? 'checked' : ''}>自動で同期する</label>
        <label>間隔（分）<select name="iv">${[30, 60, 180, 720].map(n => `<option ${st && st.interval_minutes === n ? 'selected' : ''}>${n}</option>`).join('')}</select></label>
        <label>初回に取り込む期間（日）<input name="lb" type="number" min="1" max="365" value="${st ? st.lookback_days : 90}"></label>
        <label class="opt"><input type="checkbox" name="ag" ${!st || st.auto_generate ? 'checked' : ''}>返信案を自動で生成する（通常の口コミのみ）</label>
        <label>1日の自動生成の上限（件）<input name="dl" type="number" min="0" max="500" value="${st ? st.daily_generate_limit : 50}"></label>
        <button data-act="gbp-settings-save">設定を保存</button></details>` : ''}
      ${runs ? `<details><summary>同期の履歴（直近${cl.sync_runs.length}件）</summary><table><thead><tr><th>開始</th><th>種別</th><th>結果</th><th>取得／新規／更新／削除</th><th>エラー</th></tr></thead><tbody>${runs}</tbody></table></details>` : ''}</div>`;
  }).join('');
  const gc = await api('/api/admin/gbp-content').catch(() => null);
  return `<h1>Google連携</h1><p class="sub">Googleの口コミの取得・返信の投稿の状態です。口コミの本文は、Googleの規約により、期限つきで保管され、期限が来ると削除されます。</p>${setup}${cards || '<p class="sub">顧客が、登録されていません。</p>'}
    ${gc ? `<div class="card"><h3 style="margin-top:0">期限つき本文の保管状況</h3><p class="sub">保管中 ${gc.rows ?? 0}件${gc.expired_pending ? `／期限切れで未削除 ${gc.expired_pending}件` : ''}${gc.next_expiry ? `／次の期限：${fmt(gc.next_expiry)}` : ''}</p></div>` : ''}`;
}

async function gbpAct(a, t, id, rid) {
  const box = t.closest('[data-gc]'), cid = box?.dataset.gc, f = (n) => box?.querySelector('[name=' + n + ']');
  if (a === 'gbp-post-open') { (ui.gp ||= {})[rid] = true; return render(); }
  if (a === 'gbp-post-close') { (ui.gp ||= {})[rid] = false; return render(); }
  if (a === 'gbp-post-go') { (ui.gp ||= {})[rid] = false; return run(() => api('/api/admin/gbp/posts', 'POST', { draft_id: id }), 'Googleへの投稿を依頼しました。結果は、この画面に表示されます'); }
  if (a === 'gbp-post-cancel') return run(() => api('/api/admin/gbp/posts/' + id + '/cancel', 'POST'), '投稿を取り消しました');
  if (a === 'gbp-consent') return run(() => api('/api/admin/gbp/consent', 'POST', { client_id: cid, version: f('ver').value, scopes: [f('s_read').checked ? 'review_read' : null, f('s_post').checked ? 'reply_post' : null].filter(Boolean), evidence: f('ev').value }), '同意を記録しました');
  if (a === 'gbp-consent-revoke') { if (!confirm('この顧客の同意の取り消しを記録します。以降、Googleからの取得・投稿は、できなくなります。保存している口コミの本文も、削除されます。よろしいですか？')) return; return run(() => api('/api/admin/gbp/consent', 'POST', { client_id: cid, version: f('ver').value, scopes: [], evidence: f('ev').value || '取り消し', kind: 'revoked' }), '同意の取り消しを記録しました'); }
  if (a === 'gbp-connect') { try { const r = await api('/api/admin/gbp/connect', 'POST', { client_id: cid }); if (r.status === 'redirect') { location.href = r.auth_url; return; } toast(r.message || '接続できません'); } catch (e) { toast(e.message); } return; }
  if (a === 'gbp-locsync') return run(() => api('/api/admin/gbp/sync', 'POST', { client_id: cid }), '拠点を再取得しました');
  if (a === 'gbp-link') { const sid = t.closest('[data-loc]').querySelector('[name=store]').value; if (!sid) return toast('店舗を選んでください'); return run(() => api('/api/admin/gbp/locations/' + id + '/link', 'POST', { store_id: sid }), '店舗に紐付けました');
  }
  if (a === 'gbp-unlink') { if (!confirm('紐付けを外します。以降、この拠点の口コミは、取り込まれません。よろしいですか？')) return; return run(() => api('/api/admin/gbp/locations/' + id + '/unlink', 'POST'), '紐付けを外しました'); }
  if (a === 'gbp-disconnect') { if (!confirm('Googleとの連携を解除します。保存しているトークンと、期限つきの口コミ本文を、削除します。よろしいですか？')) return; return run(async () => { const r = await api('/api/admin/gbp/disconnect', 'POST', { client_id: cid }); toast(r.status === 'revoke_pending' ? '連携は解除し、保存したトークンと本文は削除しました。ただし、Google側の失効は完了していません。画面の案内に従って、Googleアカウント側で、アクセスを削除してください' : '連携を解除しました', r.status === 'revoke_pending' ? 'err' : 'okm'); return r; }); }
  if (a === 'gbp-reviews-sync') return run(async () => { const r = await api('/api/admin/gbp/reviews/sync', 'POST', { client_id: cid }); if (r.status && r.status !== 'succeeded') throw new Error('同期は、完全には、成功しませんでした（' + r.status + '）。履歴を確認してください'); return r; }, '同期しました');
  if (a === 'gbp-settings-save') return run(() => api('/api/admin/gbp/sync-settings', 'POST', { client_id: cid, enabled: f('en').checked, interval_minutes: Number(f('iv').value), lookback_days: Number(f('lb').value), auto_generate: f('ag').checked, daily_generate_limit: Number(f('dl').value) }), '自動同期の設定を保存しました');
}

// ---------- 操作（クリック・フォーム） ----------
async function run(fn, okMsg) { try { const r = await fn(); if (okMsg) toast(okMsg, 'okm'); await render(); return r; } catch (e) { toast(e.message); await render(); } }
document.addEventListener('submit', async (ev) => {
  const f = ev.target.dataset.form; if (!f) return; ev.preventDefault();
  if (f === 'code-entry') { try { await api('/api/code-entry', 'POST', { code: $('#cd').value }); me = null; location.hash = '#/home'; await render(); } catch (e) { toast(e.message); } }
  if (f === 'login') { try { await api('/api/login', 'POST', { login: $('#lg').value, password: $('#pw').value }); me = null; location.hash = '#/home'; await render(); } catch (e) { toast(e.message); } }
  if (f === 'pw-change') { const n = $('#pw1').value; if (n !== $('#pw2').value) return toast('新しいパスワードが、一致しません'); try { await api('/api/account/password', 'POST', { current: $('#pw0').value, next: n }); toast('パスワードを変更しました。他の端末のログインは、無効になりました', 'okm'); $('#pw0').value = $('#pw1').value = $('#pw2').value = ''; } catch (e) { toast(e.message); } return; }
  if (f === 'new-review') run(async () => { const r = await api('/api/reviews', 'POST', { store_id: $('#ns').value, star: Number($('#nst').value), body: $('#nro').checked ? '' : $('#nb').value, rating_only: $('#nro').checked }); location.hash = '#/review/' + r.id; toast(r.generated ? '登録しました。返信案ができました' : '登録しました。重大案件・事実確認の可能性があるため、保留になりました（品質責任者が確認します）', r.generated ? 'okm' : 'err'); });
});
document.addEventListener('change', (ev) => {
  const a = ev.target.dataset.act;
  if (a === 'toggle-ro') { const on = ev.target.checked, nb = $('#nb'); nb.disabled = on; nb.required = !on; if (on) nb.value = ''; $('#nro-note').hidden = !on; return; }
  if (a === 'filter-store') { const f = new URLSearchParams(location.hash.split('?')[1] || '').get('filter'); location.hash = '#/reply' + (ev.target.value || f ? '?' + new URLSearchParams({ ...(ev.target.value ? { store: ev.target.value } : {}), ...(f ? { filter: f } : {}) }) : ''); }
  if (a === 'learning-store') { ui.learningStore = ev.target.value; render(); }
  if (a === 'store-sel') { ui.storeSel = ev.target.value; render(); }
});
document.addEventListener('keydown', (ev) => { if (ev.key === 'Enter' && ev.target.id === 'kwn') { ev.preventDefault(); const b = $('[data-act=add-kw]'); if (b) b.click(); } });
document.addEventListener('input', (ev) => { if (ev.target.id === 'ed-new') { const fb = $('#fix-block'); if (fb) fb.hidden = ev.target.value === ev.target.defaultValue; } if (ev.target.id === 'ed') $('#cnt').textContent = `${ev.target.value.length}文字（500字以内）`; if (ev.target.id === 'ed-new') $('#cnt2').textContent = `${ev.target.value.length}文字（500字以内）`; });
document.addEventListener('click', async (ev) => {
  const t = ev.target.closest('[data-act]'); if (!t || t.tagName === 'SELECT') return;
  const a = t.dataset.act, id = t.dataset.id, rid = t.dataset.rid; const val = (s) => { const e = $(s); return e ? e.value : ''; };
  if (a === 'dev-login') { try { await api('/api/dev-login', 'POST', { login: t.dataset.l }); me = null; location.hash = '#/home'; await render(); } catch (e) { toast(e.message); } return; }
  if (a === 'logout') { await api('/api/logout', 'POST'); me = null; location.hash = MODE === 'code' ? '#/home' : '#/login'; return render(); }
  if (a === 'post-diff') return run(async () => { await api(`/api/drafts/${id}/post-diff`, 'POST', { text: val('#pd-text') }); }, '投稿後の修正を記録しました。学習の根拠になります');
  if (a === 'post-done') { const txt = $('#appr').textContent; try { await navigator.clipboard.writeText(txt); } catch { /* コピーできなくても、記録は続ける */ } return run(async () => { await api(`/api/drafts/${id}/post`, 'POST', { text: txt }); }, 'コピーして、投稿済みにしました'); }
  if (a === 'filter-chip') { const st = new URLSearchParams(location.hash.split('?')[1] || '').get('store') || ''; const f = t.dataset.f; location.hash = '#/reply' + (st || f ? '?' + new URLSearchParams({ ...(st ? { store: st } : {}), ...(f ? { filter: f } : {}) }) : ''); return; }
  if (a.startsWith('gbp-')) return gbpAct(a, t, id, rid);
  if (a === 'step') { ui.step[id] = Number(t.dataset.n); forceTop = true; return render(); }
  if (a === 'tab') { ui.setTab[id] = Number(t.dataset.n); return render(); }
  if (a === 'hold') return run(() => api(`/api/reviews/${id}/hold`, 'POST', { reason_code: t.dataset.code, note: val('#cn') || val('#hn') }), '品質責任者確認（保留）に引き上げました');
  if (a === 'confirm-normal') return run(() => api(`/api/reviews/${id}/confirm-normal`, 'POST', { note: val('#cn'), revision_id: t.dataset.rev }), '「通常」に確定しました');
  if (a === 'release') return run(() => api(`/api/reviews/${id}/release-hold`, 'POST', { reason: val('#rr'), fact_note: val('#rf'), revision_id: t.dataset.rev }), '保留を解除しました');
  if (a === 'confirm-generate') return run(async () => { await api(`/api/reviews/${id}/confirm-normal`, 'POST', { note: val('#cn'), revision_id: t.dataset.rev }); await api(`/api/reviews/${id}/generate`, 'POST', { reason: '' }); ui.step[id] = 2; ui.setTab[id] = 0; }, '通常に確定し、3案を生成しました');
  if (a === 'l-from-edit') return run(() => api('/api/learning/propose', 'POST', { store_id: t.dataset.store, kind: t.dataset.kind, content: t.dataset.c.slice(0, 200) }), '学習候補として提案しました（品質責任者が確認し、承認されると、次回の生成に反映されます）');
  if (a === 'l-use-phrase') return run(() => api('/api/learning/propose', 'POST', { store_id: ui.storeSel, kind: 'use_phrase', content: val('#up').slice(0, 200) }), '学習候補として提案しました（承認されると、称賛・要望の返信に使われます）');
  if (a === 'generate') return run(async () => { const r = await api(`/api/reviews/${id}/generate`, 'POST', { reason: val('#gr') }); ui.setTab[id] = 0; return r; }, '3案を生成しました');
  if (a === 'select-submit') {   // 返信案の選択・編集・提出を、1回の操作で行う（選択・編集・提出は、それぞれ従来どおり記録される）
    const ta = $('#ed-new'); const body = ta.value; const changed = body !== ta.defaultValue;
    if (!body.trim()) return toast('返信文が空です。本文を入れてください');
    if (body.length > 500) return toast('返信文は、500字以内にしてください');
    if (changed && !precheckFix()) return;
    const categories = [...document.querySelectorAll('input[name=ec]:checked')].map(x => x.value), severity = (document.querySelector('input[name=sev]:checked') || {}).value || null, reason = ($('#er') || {}).value || '';
    return run(async () => {
      await api('/api/drafts/select', 'POST', { set_id: t.dataset.set, idx: Number(t.dataset.idx) });
      const d2 = await api('/api/reviews/' + rid);
      if (changed) await api(`/api/drafts/${d2.draft.id}/edit`, 'POST', { body });
      const r = await api(`/api/drafts/${d2.draft.id}/submit`, 'POST', changed ? { categories, severity, reason } : {});
      if (r.result !== 'pass') { toast('機械検査で要修正です：' + r.findings.map(f => f.detail).join(' / ')); return r; }
      if (t.dataset.approve === '1') { await approveCurrent(rid); toast('承認しました。投稿の記録へ進めます', 'okm'); }
      return r;
    }, t.dataset.approve === '1' ? '' : '提出しました。品質責任者の承認を待ちます');
  }
  if (a === 'select-edit') return run(async () => {   // 案を選ぶ操作と、編集の保存を、1回の操作にする（選択は、従来どおり記録され、直した内容は、AI案との差分として残る）
    const ta = $('#ed-new'); const body = ta.value;
    if (!body.trim()) throw new Error('返信文が空です。本文を入れてください');
    if (body.length > 500) throw new Error('返信文は、500字以内にしてください');
    await api('/api/drafts/select', 'POST', { set_id: t.dataset.set, idx: Number(t.dataset.idx) });
    if (body !== ta.defaultValue) { const d2 = await api('/api/reviews/' + rid); await api(`/api/drafts/${d2.draft.id}/edit`, 'POST', { body }); }
    ui.step[rid] = 3;
  }, '最終確認へ進みます');
  if (a === 'select') return run(async () => { await api('/api/drafts/select', 'POST', { set_id: t.dataset.set, idx: Number(t.dataset.idx) }); }, '案を選びました');
  if (a === 'save-edit') return run(() => api(`/api/drafts/${id}/edit`, 'POST', { body: val('#ed') }), '編集を保存しました');
  if (a === 'reason-pick') { const er = $('#er'); er.value = er.value.trim() ? er.value.trim() + '／' + t.dataset.t : t.dataset.t; er.focus(); return; }
  if (a === 'submit' && t.dataset.edited === '1' && !precheckFix()) return;
  if (a === 'submit') return run(async () => {
    const body = { categories: [...document.querySelectorAll('input[name=ec]:checked')].map(x => x.value), severity: (document.querySelector('input[name=sev]:checked') || {}).value || null, reason: val('#er') };
    const r = await api(`/api/drafts/${id}/submit`, 'POST', body); ui.step[rid] = 3;
    if (r.result !== 'pass') { toast('機械検査で要修正です：' + r.findings.map(f => f.detail).join(' / ')); return r; }
    if (t.dataset.approve === '1') { await approveCurrent(rid); toast('承認しました。投稿の記録へ進めます', 'okm'); return r; }
    return r;
  }, t.dataset.approve === '1' ? '' : '提出しました');
  if (a === 'approve') return run(async () => {
    await api(`/api/drafts/${id}/approve`, 'POST', { version_id: t.dataset.v, fingerprint: t.dataset.fp, stars: null, aspects: {} });
    if (ui.queue) await goNextApproval(rid);
  }, '承認しました');
  if (a === 'reject') {   // 差し戻し：理由と分類（1つ以上）を、必ず記録する（学習の入力になる）
    const cats = [...document.querySelectorAll('input[name=rc]:checked')].map(x => x.value), why = val('#rj').trim(); const miss = [];
    if (!cats.length) miss.push('分類'); if (!why) miss.push('理由');
    if (miss.length) { const e = $('#rej-err'); e.hidden = false; e.innerHTML = iconize('⚠ ') + '次の項目を入力してください：' + miss.join('、'); (!cats.length ? document.querySelector('input[name=rc]') : $('#rj')).focus(); return; }
    return run(async () => {
      await api(`/api/drafts/${id}/reject`, 'POST', { reason: why, categories: cats });
      if (ui.queue) await goNextApproval(rid);
    }, '差し戻しました');
  }
  if (a === 'queue-start') { ui.queue = true; ui.skipped = new Set(); const { next } = await nextApproval(null); if (!next) { ui.queue = false; return toast('承認できる返信は、ありません'); } ui.step[next.id] = 3; location.hash = '#/review/' + next.id; return; }
  if (a === 'queue-skip') { ui.skipped.add(id); return goNextApproval(id); }
  if (a === 'queue-end') { ui.queue = false; ui.skipped = new Set(); location.hash = '#/qc'; return; }
  if (a === 'l-propose-edits') return run(async () => { const r = await api('/api/learning/propose-from-edits', 'POST', { store_id: val('#ps') }); toast(`候補 ${r.created}件を作成（既存・安全上登録できないもの ${r.skipped}件）`, 'okm'); });
  if (a === 'l-propose') return run(() => api('/api/learning/propose', 'POST', { store_id: val('#ps'), kind: val('#pk'), content: val('#pc') }), '提案しました');
  if (a === 'l-review') return run(() => api(`/api/learning/${id}/review`, 'POST', { decision: t.dataset.d }), '記録しました');
  if (a === 'l-approve') return run(() => api(`/api/learning/${id}/approve`, 'POST', {}), '承認しました（適用中）');
  if (a === 'l-retire') return run(() => api(`/api/learning/${id}/retire`, 'POST', {}), '廃止しました');
  if (a === 'c-status') return run(() => api(`/api/cases/${id}/status`, 'POST', { status: t.dataset.s }), '記録しました');
  if (a === 'save-profile') { if (!val('#pt2').trim()) { toast('結びの文を入力してください（必須です）'); return; } }
  if (a === 'save-profile') return run(() => api(`/api/stores/${ui.storeSel}/profile`, 'POST', { tone: val('#pt1'), signoff: val('#pt2'), ng_words: val('#pt3').split(/[,、]/).map(s => s.trim()) }), '保存しました');
  if (a === 'copy-issued') { try { await navigator.clipboard.writeText($('#issued').textContent); toast('コピーしました', 'okm'); } catch { toast('コピーできませんでした。表示を選択してコピーしてください'); } return; }
  if (a === 'url-issue') return run(async () => { const r = await api('/api/admin/access/urls', 'POST', { store_id: val('#us'), label: val('#ul'), days: Number(val('#ud')), reason: val('#ar') }); ui.issued = { kind: 'url', value: r.path }; }, '店舗専用URLを発行しました');
  if (a === 'url-revoke') return run(() => api(`/api/admin/access/urls/${id}/revoke`, 'POST', { reason: val('#ar') }), '失効しました');
  if (a === 'code-issue') return run(async () => { const r = await api('/api/admin/access/codes', 'POST', { staff_id: id, reason: val('#ar') }); ui.issued = { kind: 'code', value: r.code, name: t.dataset.name }; }, '担当者コードを発行しました');
  if (a === 'code-revoke') return run(() => api('/api/admin/access/codes/revoke', 'POST', { staff_id: id, reason: val('#ar') }), '失効しました');
  if (a === 'add-client') return run(async () => { await api('/api/admin/clients', 'POST', { name: val('#ac') }); me = null; }, '顧客を追加しました');
  if (a === 'add-store') return run(async () => { const r = await api('/api/admin/stores', 'POST', { client_id: val('#asc'), name: val('#asn') }); me = null; ui.storeSel = r.id; location.hash = '#/settings'; }, '店舗を追加しました。店舗情報を登録してください');
  if (a === 'add-kw' || a === 'del-kw') {   // キーワード：全体を置き換えて保存する
    const next = Object.fromEntries(KW_CATS.map(([c]) => [c, [...document.querySelectorAll('#kw-list [data-kw]')].filter(x => x.dataset.c === c).map(x => x.dataset.kw)]));
    const total = () => Object.values(next).reduce((n, l) => n + l.length, 0), n0 = total();
    if (a === 'del-kw') next[t.dataset.c] = next[t.dataset.c].filter((_, i) => i !== Number(t.dataset.i));
    else { const c = val('#kwc'); next[c] = [...new Set([...next[c], ...String(val('#kwn')).split(/[,、，\n]+/).map(x => x.trim()).filter(Boolean)])]; }
    if (a === 'add-kw' && total() === n0) return toast('追加するキーワードを入力してください（すでにあるものは、追加されません）');
    return run(() => api(`/api/stores/${ui.storeSel}/keywords`, 'POST', { keywords: next }), a === 'add-kw' ? 'キーワードを追加しました' : 'キーワードを削除しました');
  }
  if (a === 'edit-fact') { ui.editFact = t.dataset.id; return render(); }
  if (a === 'cancel-fact') { ui.editFact = null; return render(); }
  if (a === 'save-fact') { if (!val('#efk').trim() || !val('#efc').trim()) return toast('カテゴリと店舗紹介文を、入力してください'); } if (a === 'save-fact') return run(async () => { await api(`/api/facts/${t.dataset.id}/update`, 'POST', { kind: val('#efk'), content: val('#efc') }); ui.editFact = null; }, '店舗情報を修正しました。これからの返信から、反映されます');
  if (a === 'remove-fact') { if (!window.confirm('この店舗情報を削除します。これからの返信には、使われなくなります（履歴は、残ります）。よろしいですか？')) return; return run(() => api(`/api/facts/${t.dataset.id}/remove`, 'POST', {}), '店舗情報を削除しました'); }
  if (a === 'add-fact') { if (!val('#fk').trim() || !val('#fc').trim()) return toast('カテゴリと店舗紹介文を、入力してください'); return run(() => api(`/api/stores/${ui.storeSel}/facts`, 'POST', { kind: val('#fk').trim(), content: val('#fc').trim() }), '追加しました'); }
});
render();
