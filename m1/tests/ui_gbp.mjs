// GBP連携 A4（画面）の試験（jsdom）。Googleの代わりに、ローカルのモックを使う（実際のGoogle・実アカウント・実投稿なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8803／モック 8804）。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { JSDOM } from 'jsdom';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';

const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8805, MOCK = 8806, BASE = `http://127.0.0.1:${PORT}`;
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 400))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const SECRET_WORDS = ['REVIEWER-NAME-SECRET', 'REFRESH-SECRET-xyz', 'ACCESS-SECRET-abc', 'client-secret-test'];
const sha = (s) => crypto.createHash('sha256').update(String(s).trim(), 'utf8').digest('hex');

// ---------- Googleのモック ----------
const M = { reviews: {}, replies: {}, putMode: {}, puts: [], challenge: null, humanReply: new Set() };
const rv = (id, star, comment) => ({ name: `accounts/100/locations/1001/reviews/${id}`, reviewId: id, reviewer: { displayName: 'REVIEWER-NAME-SECRET' }, starRating: star, comment, createTime: new Date(Date.now() - 3600e3).toISOString(), updateTime: new Date(Date.now() - 3600e3).toISOString() });
const withReply = (r) => (M.replies[r.reviewId] ? { ...r, reviewReply: { comment: M.replies[r.reviewId].comment, updateTime: new Date().toISOString(), reviewReplyState: M.replies[r.reviewId].state } } : r);
const mockSrv = http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    const u = new URL(req.url, 'http://x'); const send = (st, j) => { res.writeHead(st, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(j || {})); };
    if (u.pathname === '/token') { const p = new URLSearchParams(b);
      if (p.get('grant_type') === 'authorization_code') { const ch = crypto.createHash('sha256').update(p.get('code_verifier') || '').digest('base64url'); if (p.get('code') !== 'good-code' || ch !== M.challenge) return send(400, { error: 'invalid_grant' }); return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 3600, refresh_token: 'REFRESH-SECRET-xyz', scope: 'https://www.googleapis.com/auth/business.manage' }); }
      return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 3600 }); }
    if (u.pathname === '/revoke') return send(200, {});
    if (req.headers.authorization !== 'Bearer ACCESS-SECRET-abc') return send(401, {});
    if (u.pathname === '/accounts') return send(200, { accounts: [{ name: 'accounts/100' }] });
    if (u.pathname === '/accounts/100/locations') return send(200, { locations: [{ name: 'locations/1001', title: '架空カフェ 投稿試験店' }] });
    const m = /^\/v4\/accounts\/100\/locations\/1001\/reviews(?:\/([^/]+)(\/reply)?)?$/.exec(u.pathname);
    if (m) {
      const id = m[1];
      if (id && m[2]) {   // PUT .../reply
        const body = b ? JSON.parse(b) : {}; M.puts.push({ id, comment: body.comment, method: req.method });
        const mode = (M.putMode[id] || []).shift() || 'ok';
        if (mode === 'ok') { M.replies[id] = { comment: body.comment, state: 'PENDING' }; return send(200, { comment: body.comment }); }
        if (mode === '503-stored') { M.replies[id] = { comment: body.comment, state: 'PENDING' }; return send(503); }
        if (mode === '503') return send(503);
        if (mode === '429') return send(429);
        if (mode === '401') return send(401);
        if (mode === '403') return send(403);
        if (mode === '404') return send(404);
        return send(500);
      }
      if (id) { const r = M.reviews[id]; if (!r) return send(404, { error: { status: 'NOT_FOUND' } }); const o = withReply(r); return send(200, o); }
      const list = Object.values(M.reviews).map(withReply);
      return send(200, { reviews: list });
    }
    send(404, {});
  });
}).listen(MOCK, '127.0.0.1');

const keyDir = `${M1_HOME}/gbp_keys_test`;
const G = { GBP_OAUTH_CLIENT_ID: 'test-client-id', GBP_OAUTH_CLIENT_SECRET: 'client-secret-test', GBP_OAUTH_REDIRECT_URI: `http://127.0.0.1:${PORT}/oauth/google/callback`, GBP_OAUTH_AUTH_URL: `http://127.0.0.1:${MOCK}/auth`, GBP_OAUTH_TOKEN_URL: `http://127.0.0.1:${MOCK}/token`, GBP_OAUTH_REVOKE_URL: `http://127.0.0.1:${MOCK}/revoke`, GBP_ACCOUNT_API_URL: `http://127.0.0.1:${MOCK}`, GBP_BIZINFO_API_URL: `http://127.0.0.1:${MOCK}`, GBP_REVIEWS_V4_URL: `http://127.0.0.1:${MOCK}/v4`, GBP_KEY_DIR: keyDir, GBP_TOKEN_KEY_ID: 'kt1', GBP_SYNC_TICK_MS: '3600000', GBP_POST_KICK: '0', GBP_POST_SCHEDULER: '0' };
const srv = { log: '' }; srv.p = spawn(process.execPath, ['server/server.mjs'], { cwd: new URL('..', import.meta.url).pathname.replace(/^\//, ''), env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key`, ...G } });
srv.p.stdout.on('data', d => srv.log += d); srv.p.stderr.on('data', d => srv.log += d);
for (let i = 0; i < 40 && !srv.log.includes('http://'); i++) await wait(200);
class Jar { constructor() { this.c = {}; } set(r) { for (const x of r.headers.getSetCookie?.() || []) { const [kv] = x.split(';'); const [k, v] = kv.split('='); this.c[k] = v; } } get h() { return Object.entries(this.c).map(([k, v]) => `${k}=${v}`).join('; '); } }
const bodies = [];
async function call(jar, method, path, body) { const r = await fetch(BASE + path, { method, headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: jar.h }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined }); jar.set(r); const t = await r.text(); bodies.push(t); let j; try { j = JSON.parse(t); } catch { j = t; } return { status: r.status, json: j }; }
const login = async (n) => { const j = new Jar(); const r = await call(j, 'POST', '/api/login', { login: n, password: PW[n] }); if (r.status !== 200) throw new Error('login ' + n + ' ' + r.status); return j; };
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBN }); await su.connect();
const Q = async (sql, p = []) => (await su.query(sql, p)).rows;
try {
  const adm = await login('admin'), ql = await login('ql1'), qlb = await login('qlb');
  const ov = (await call(adm, 'GET', '/api/admin/gbp')).json; const cA = ov.clients.find(c => c.stores.some(s => /ひだまり/.test(s.name))); const sA = cA.stores.find(s => /ひだまり/.test(s.name));
  // ---- 準備：同意（返信の投稿を含む）→連携→拠点→紐付け→同期（口コミの取り込み） ----
  await call(adm, 'POST', '/api/admin/gbp/consent', { client_id: cA.id, version: 'v1', scopes: ['review_read', 'reply_post'], evidence: '契約書 No.TEST-A3' });
  const c1 = (await call(adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json; const au = new URL(c1.auth_url); M.challenge = au.searchParams.get('code_challenge');
  await call(adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: au.searchParams.get('state') });
  await call(adm, 'POST', '/api/admin/gbp/sync', { client_id: cA.id });
  const loc = (await call(adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).locations[0];
  await call(adm, 'POST', `/api/admin/gbp/locations/${loc.id}/link`, { store_id: sA.id });
  const IDS = ['P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7', 'P8', 'P9', 'P10'];
  const TEXTS = ['ランチのパスタがとても美味しかったです。', '雰囲気の良いお店でした。また行きます。', 'スタッフの方が親切で、居心地が良かったです。', 'コーヒーが美味しく、ゆっくりできました。', 'デザートのケーキが絶品でした。', '友人と楽しい時間を過ごせました。', '駅から近くて便利でした。', 'ランチのサラダが新鮮でした。', 'パンが焼きたてで香りが良かったです。', '落ち着いた店内で、読書がはかどりました。'];
  IDS.forEach((id, i) => { M.reviews[id] = rv(id, 'FIVE', TEXTS[i]); });
  const syncR = await call(adm, 'POST', '/api/admin/gbp/reviews/sync', { client_id: cA.id });
  rec('（準備）口コミ10件が、取り込まれ、返信案が生成される', syncR.json.status === 'succeeded' && (await Q("select count(*)::int n from reply_candidate_sets s join gbp_review_links l on l.review_id = s.review_id where l.client_id = $1", [cA.id]))[0].n >= 8, JSON.stringify(syncR.json));
  const rid = async (ext) => (await Q('select review_id from gbp_review_links where client_id = $1 and external_review_id = $2', [cA.id, ext]))[0].review_id;
  const attempts = async (ext) => Q('select a.* from gbp_post_attempts a join gbp_review_links l on l.id = a.link_id where l.external_review_id = $1 order by a.requested_at', [ext]);
  // 承認までの手順（品質責任者の名義。自己承認は、現行の運用で可）
  async function approved(ext) {
    const review = await rid(ext);
    const set = (await Q('select id from reply_candidate_sets where review_id = $1 order by created_at desc limit 1', [review]))[0];
    if (!set) throw new Error('no candidate set ' + ext);
    await call(ql, 'POST', '/api/drafts/select', { set_id: set.id, idx: 1 });
    let d = (await call(ql, 'GET', `/api/reviews/${review}`)).json.draft;
    const sub = await call(ql, 'POST', `/api/drafts/${d.id}/submit`, { categories: [], severity: null, reason: '' });
    d = (await call(ql, 'GET', `/api/reviews/${review}`)).json.draft;
    const ap = await call(ql, 'POST', `/api/drafts/${d.id}/approve`, { version_id: d.current_version_id, fingerprint: d.versions.at(-1).fingerprint });
    if (sub.status !== 200 || ap.status !== 200) throw new Error('approve failed ' + ext + ' ' + JSON.stringify([sub, ap]).slice(0, 300));
    d = (await call(ql, 'GET', `/api/reviews/${review}`)).json.draft;
    return { review, draft: d, text: d.versions.at(-1).body };
  }
  const request = (jar, draft) => call(jar, 'POST', '/api/admin/gbp/posts', { draft_id: draft });
  const process_ = () => call(adm, 'POST', '/api/admin/gbp/posts/process', {});
  // ---- 画面（jsdom） ----
  const html = fs.readFileSync(new URL('../web/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/, '');
  const appjs = fs.readFileSync(new URL('../web/app.js', import.meta.url), 'utf8');
  async function open(jar, hash) {
    const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true });
    const w = dom.window; w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: jar.h } }); w.confirm = () => true;
    w.location.hash = hash; w.eval(appjs); await wait(1800); return w;
  }
  const txt = (w) => w.document.querySelector('#main').textContent;
  const click = async (w, sel) => { const b = w.document.querySelector(sel); if (!b) throw new Error('no ' + sel); b.click(); await wait(1500); };

  // メニューの出し分け
  const wA = await open(adm, '#/gbp'), wQ = await open(ql, '#/gbp');
  rec('メニュー：統括管理者・品質責任者に「Google連携」が出る', [...wA.document.querySelectorAll('#nav a')].some(a => a.textContent.includes('Google連携')) && [...wQ.document.querySelectorAll('#nav a')].some(a => a.textContent.includes('Google連携')));
  rec('品質責任者の画面：操作（同意・接続・解除・紐付け・設定）は出ず、「今すぐ同期」のみ', !wQ.document.querySelector('[data-act=gbp-connect]') && !wQ.document.querySelector('[data-act=gbp-disconnect]') && !wQ.document.querySelector('[data-act=gbp-settings-save]') && !!wQ.document.querySelector('[data-act=gbp-reviews-sync]'));
  rec('統括管理者の画面：接続中の表示・拠点・店舗の選択・同期ボタンが出る', txt(wA).includes('連携：接続中') && txt(wA).includes('架空カフェ 投稿試験店') && !!wA.document.querySelector('[data-act=gbp-link]') && !!wA.document.querySelector('[data-act=gbp-settings-save]'));
  // 画面から、同期
  await click(wA, '[data-act=gbp-reviews-sync]');
  rec('画面から手動の同期ができ、最終の同期が表示される', /最終：/.test(txt(wA)) && /成功/.test(txt(wA)) && (await Q("select count(*)::int n from gbp_review_links where client_id = $1", [cA.id]))[0].n === 10, txt(wA).slice(0, 300));
  // 自動同期の設定を保存
  const box = wA.document.querySelector('[data-gc]'); box.querySelector('[name=en]').checked = true; box.querySelector('[name=dl]').value = '7'; await click(wA, '[data-act=gbp-settings-save]');
  const ss = (await Q('select enabled, daily_generate_limit from gbp_sync_settings where client_id = $1', [cA.id]))[0];
  rec('画面から自動同期の設定を保存できる（有効・1日の上限）', ss && ss.enabled === true && ss.daily_generate_limit === 7, JSON.stringify(ss));
  // 一覧
  const wL = await open(ql, '#/reply');
  rec('口コミ一覧：Google由来の印が出る。絞り込み（すべて・新着・未返信・返信済み）が出る', wL.document.querySelectorAll('#main .item').length >= 10 && txt(wL).includes('Google') && ['新着', '未返信', '返信済み'].every(x => txt(wL).includes(x)));
  const A1 = await approved('P1'); await call(ql, 'POST', '/api/admin/gbp/posts', { draft_id: A1.draft.id }); await process_();
  M.replies.P1.state = 'PENDING'; M.replies.P2 = { comment: '人の返信', state: 'APPROVED' }; await call(adm, 'POST', '/api/admin/gbp/reviews/sync', { client_id: cA.id });
  const hrefs = (w) => [...w.document.querySelectorAll('#main .item')].map(a => a.getAttribute('href'));
  const wAll = await open(ql, '#/reply'), wRe = await open(ql, '#/reply?filter=replied'), wUn = await open(ql, '#/reply?filter=unreplied'), wNew = await open(ql, '#/reply?filter=new');
  const all = hrefs(wAll), re = hrefs(wRe), un = hrefs(wUn), nw = hrefs(wNew), h1 = '#/review/' + A1.review, h2 = '#/review/' + await rid('P2');
  rec('絞り込み「返信済み」：投稿済み（P1）・Googleに返信あり（P2）が入る。「未返信」とは、重ならず、合わせると、全件', re.includes(h1) && re.includes(h2) && !un.includes(h1) && !un.includes(h2) && re.every(x => !un.includes(x)) && re.length + un.length === all.length, JSON.stringify([re.length, un.length, all.length]));
  rec('絞り込み「新着」：返信案の作成前のもの。「未返信」の一部で、返信済みを含まない', nw.length >= 1 && nw.every(x => un.includes(x)) && !nw.includes(h1), JSON.stringify([nw.length, un.length]));
  rec('一覧の表示：投稿済みの口コミに「投稿済み（Googleで審査中）」、Googleの返信ありに「Googleの返信：公開済み」', txt(wRe).includes('投稿済み（Googleで審査中）') && txt(wRe).includes('Googleの返信：公開済み'));
  // 詳細：投稿の入口
  const wD1 = await open(ql, '#/review/' + A1.review);
  rec('詳細（投稿済み）：「投稿済み（Googleで審査中）」と表示。公開済みとは書かない。投稿ボタンは出ない', txt(wD1).includes('投稿済み（Googleで審査中）') && !txt(wD1).includes('公開済み') && !wD1.document.querySelector('[data-act=gbp-post-open]'));
  const A3 = await approved('P3');
  const wD3 = await open(ql, '#/review/' + A3.review);
  rec('詳細（承認済み・未投稿）：「Googleへ投稿…」ボタンが出る（品質責任者）', !!wD3.document.querySelector('[data-act=gbp-post-open]'));
  await click(wD3, '[data-act=gbp-post-open]');
  rec('確認ダイアログ：投稿先と、送る返信文の全文が出る。まだ、送られていない', txt(wD3).includes('この内容で、Googleに投稿します') && wD3.document.querySelector('#gp-text').textContent === A3.text && txt(wD3).includes('架空カフェ 投稿試験店') && M.puts.filter(p => p.id === 'P3').length === 0);
  await click(wD3, '[data-act=gbp-post-close]');
  rec('「やめる」：ダイアログが閉じ、送られない', !wD3.document.querySelector('#gp-text') && M.puts.filter(p => p.id === 'P3').length === 0 && (await attempts('P3')).length === 0);
  await click(wD3, '[data-act=gbp-post-open]'); await click(wD3, '[data-act=gbp-post-go]');
  rec('「投稿する」：依頼され、「投稿待ち」と、取り消しボタンが出る（まだ送られない）', txt(wD3).includes('投稿待ち') && !!wD3.document.querySelector('[data-act=gbp-post-cancel]') && M.puts.filter(p => p.id === 'P3').length === 0);
  await click(wD3, '[data-act=gbp-post-cancel]');
  rec('取り消せる', txt(wD3).includes('取り消し') && (await attempts('P3'))[0].send_state === 'cancelled');
  await click(wD3, '[data-act=gbp-post-open]'); await click(wD3, '[data-act=gbp-post-go]'); await process_(); await click(wD3, '#gbp-card') .catch(() => {});
  const wD3b = await open(ql, '#/review/' + A3.review);
  rec('処理後：投稿済み（審査中）。送られた文は、承認済みの文と同じ', txt(wD3b).includes('投稿済み（Googleで審査中）') && M.puts.filter(p => p.id === 'P3').at(-1).comment === A3.text);
  M.replies.P3.state = 'APPROVED'; await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1 and send_state = 'succeeded'", [A3.review]); await process_();
  rec('審査が通る：「公開済み」と表示', txt(await open(ql, '#/review/' + A3.review)).includes('公開済み'));
  const A4 = await approved('P4'); await call(ql, 'POST', '/api/admin/gbp/posts', { draft_id: A4.draft.id }); await process_(); M.replies.P4.state = 'REJECTED'; await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A4.review]); await process_();
  rec('却下：「Googleが却下」と表示（成功とは、扱わない）', txt(await open(ql, '#/review/' + A4.review)).includes('Googleが却下'));
  const A5 = await approved('P5'); M.replies.P5 = { comment: '人の返信', state: 'APPROVED' }; await call(ql, 'POST', '/api/admin/gbp/posts', { draft_id: A5.draft.id }); await process_();
  const t5 = txt(await open(ql, '#/review/' + A5.review));
  rec('既存の返信との衝突：「要確認」と、上書きしない旨が表示される。投稿ボタンは出ない', t5.includes('要確認') && t5.includes('上書きはしません') && !t5.includes('Googleへ投稿…'), t5.slice(-400));
  const A6 = await approved('P6'); M.putMode.P6 = ['403']; await call(ql, 'POST', '/api/admin/gbp/posts', { draft_id: A6.draft.id }); await process_();
  rec('失敗：平易な理由が表示される（拠点が未確認）', txt(await open(ql, '#/review/' + A6.review)).includes('Googleで確認が済んでいない'));
  // 未承認・保留
  const wU = await open(ql, '#/review/' + await rid('P7'));
  rec('承認前：投稿ボタンは出ず、「承認されると、投稿できます」と案内される', !wU.document.querySelector('[data-act=gbp-post-open]') && txt(wU).includes('承認されると、投稿できます'));
  // 秘密・本文
  const pg = txt(wA) + txt(wQ);
  rec('Google連携画面に、口コミ本文・返信文・トークンが、出ない', !pg.includes('ランチのパスタ') && !pg.includes('REFRESH-SECRET') && !pg.includes('ACCESS-SECRET') && !pg.includes('client-secret'));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); mockSrv.close(); await su.end(); }
const ng = results.filter(x => !x).length; console.log(`GBP連携 A4（画面）：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
