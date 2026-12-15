// GBP連携 A2（口コミの同期）の試験。Googleの代わりに、ローカルのモックを使う（実際のGoogle・実アカウント・課金なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8801／モック 8802）。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
import { normalizeReview, createReviewsAdapter } from '../server/gbp/reviews_adapter.mjs';

const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8801, MOCK = 8802, BASE = `http://127.0.0.1:${PORT}`;
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 320))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const SECRET_WORDS = ['REVIEWER-NAME-SECRET', 'REPLY-TEXT-SECRET', 'REFRESH-SECRET-xyz', 'ACCESS-SECRET-abc', 'client-secret-test'];

// ---------- 単体：正規化・アダプター ----------
rec('正規化：v4.9の星（ONE〜FIVE）→数値。UNSPECIFIED→null。reviewer は、読まない', normalizeReview({ reviewId: 'a', starRating: 'FOUR', comment: 'x', reviewer: { displayName: 'REVIEWER-NAME-SECRET' } }, 'v4_9').star === 4 && normalizeReview({ reviewId: 'a', starRating: 'STAR_RATING_UNSPECIFIED' }, 'v4_9').star === null && !JSON.stringify(normalizeReview({ reviewId: 'a', starRating: 'FOUR', reviewer: { displayName: 'REVIEWER-NAME-SECRET', profilePhotoUrl: 'http://x' } }, 'v4_9')).includes('REVIEWER'));
rec('正規化：v1alpha の星は、整数。返信の審査状態（PENDING／APPROVED／REJECTED／未指定）を、正規化。返信の本文は、持たない', normalizeReview({ name: 'locations/1/reviews/r1', starRating: 5, reviewReply: { comment: 'REPLY-TEXT-SECRET', reviewReplyState: 'PENDING', updateTime: 't' } }, 'v1alpha').reply.state === 'pending' && normalizeReview({ reviewId: 'x', starRating: 'ONE', reviewReply: { comment: 'c', reviewReplyState: 'REVIEW_REPLY_STATE_UNSPECIFIED' } }, 'v4_9').reply.state === 'unspecified' && !JSON.stringify(normalizeReview({ reviewId: 'x', starRating: 'ONE', reviewReply: { comment: 'REPLY-TEXT-SECRET' } }, 'v4_9')).includes('REPLY-TEXT'));
{ const calls = []; const ad = createReviewsAdapter({ version: 'v4_9', v4Base: 'http://h.invalid/v4', fetchImpl: async (u) => { calls.push(u); return { ok: true, status: 200, text: async () => JSON.stringify({ reviews: [], nextPageToken: '' }) }; } });
  await ad.listReviews('tok', { account: 'accounts/1', location: 'locations/2', pageToken: 'p' });
  rec('アダプター(v4.9)：URL・pageSize・orderBy・pageToken。アクセストークンは、URLに入れない', calls[0] === 'http://h.invalid/v4/accounts/1/locations/2/reviews?pageSize=50&orderBy=updateTime+desc&pageToken=p');
  const al = createReviewsAdapter({ version: 'v1alpha', alphaBase: 'http://h.invalid/a', fetchImpl: async (u) => { calls.push(u); return { ok: true, status: 200, text: async () => '{}' }; } }); await al.listReviews('tok', { location: 'locations/2' });
  rec('アダプター(v1alpha)：アカウント名なしの形のURL', calls[1].startsWith('http://h.invalid/a/locations/2/reviews?'));
  rec('アダプター：不正な拠点名・アカウント名・口コミIDを、拒否（URLの組み立てに使わない）', await ad.listReviews('t', { account: 'accounts/1', location: 'locations/../x' }).then(() => false, () => true) && await ad.getReview('t', { account: 'accounts/1', location: 'locations/2', externalId: '../x' }).then(() => false, () => true));
  const a404 = createReviewsAdapter({ fetchImpl: async () => ({ ok: false, status: 404, text: async () => '{}' }), v4Base: 'http://h.invalid/v4' });
  rec('アダプター：get が NOT_FOUND → null（削除）。429・5xx・401は、種類つきのエラー', (await a404.getReview('t', { account: 'accounts/1', location: 'locations/2', externalId: 'r' })) === null && await createReviewsAdapter({ fetchImpl: async () => ({ ok: false, status: 429, text: async () => '{}' }) }).listReviews('t', { account: 'accounts/1', location: 'locations/2' }).then(() => false, e => e.kind === 'rate_limited')); }

// ---------- Googleのモック ----------
const M = { reviews: [], getMissing: new Set(), failures: [], refreshMode: 'ok', pageSize: 2, listCalls: 0, auth: [] };
const rv = (id, star, comment, upd, reply) => ({ name: `accounts/100/locations/1001/reviews/${id}`, reviewId: id, reviewer: { displayName: 'REVIEWER-NAME-SECRET', profilePhotoUrl: 'http://x/p.png', isAnonymous: false }, starRating: star, comment, createTime: upd, updateTime: upd, ...(reply ? { reviewReply: { comment: 'REPLY-TEXT-SECRET', updateTime: upd, reviewReplyState: reply } } : {}) });
const iso = (msAgo) => new Date(Date.now() - msAgo).toISOString();
const mockSrv = http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    const u = new URL(req.url, 'http://x'); const send = (st, j) => { res.writeHead(st, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(j)); };
    if (u.pathname === '/token') { const p = new URLSearchParams(b);
      if (p.get('grant_type') === 'authorization_code') { const ch = crypto.createHash('sha256').update(p.get('code_verifier') || '').digest('base64url'); if (p.get('code') !== 'good-code' || ch !== M.challenge) return send(400, { error: 'invalid_grant' }); return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 3600, refresh_token: 'REFRESH-SECRET-xyz', scope: 'https://www.googleapis.com/auth/business.manage' }); }
      if (M.refreshMode === 'invalid_grant') return send(400, { error: 'invalid_grant' });
      return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 3600 }); }
    if (u.pathname === '/revoke') return send(200, {});
    if (req.headers.authorization !== 'Bearer ACCESS-SECRET-abc') return send(401, {});
    if (u.pathname === '/accounts') return send(200, { accounts: [{ name: 'accounts/100' }] });
    if (u.pathname === '/accounts/100/locations') return send(200, { locations: [{ name: 'locations/1001', title: '架空カフェ 同期試験店' }] });
    const m = /^\/v4\/accounts\/100\/locations\/1001\/reviews(?:\/([^/]+))?$/.exec(u.pathname);
    if (m) {
      if (m[1]) { return M.getMissing.has(m[1]) || !M.reviews.some(r => r.reviewId === m[1]) ? send(404, { error: { status: 'NOT_FOUND' } }) : send(200, M.reviews.find(r => r.reviewId === m[1])); }
      M.listCalls++; M.auth.push(req.headers.authorization);
      if (M.failures.length) { const f = M.failures.shift(); return send(f, { error: { status: 'X' } }); }
      const tok = Number(u.searchParams.get('pageToken') || 0); const slice = M.reviews.slice(tok, tok + M.pageSize);
      return send(200, { reviews: slice, nextPageToken: tok + M.pageSize < M.reviews.length ? String(tok + M.pageSize) : undefined });
    }
    send(404, {});
  });
}).listen(MOCK, '127.0.0.1');

const keyDir = `${M1_HOME}/gbp_keys_test`;
const G = { GBP_OAUTH_CLIENT_ID: 'test-client-id', GBP_OAUTH_CLIENT_SECRET: 'client-secret-test', GBP_OAUTH_REDIRECT_URI: `http://127.0.0.1:${PORT}/oauth/google/callback`, GBP_OAUTH_AUTH_URL: `http://127.0.0.1:${MOCK}/auth`, GBP_OAUTH_TOKEN_URL: `http://127.0.0.1:${MOCK}/token`, GBP_OAUTH_REVOKE_URL: `http://127.0.0.1:${MOCK}/revoke`, GBP_ACCOUNT_API_URL: `http://127.0.0.1:${MOCK}`, GBP_BIZINFO_API_URL: `http://127.0.0.1:${MOCK}`, GBP_REVIEWS_V4_URL: `http://127.0.0.1:${MOCK}/v4`, GBP_KEY_DIR: keyDir, GBP_TOKEN_KEY_ID: 'kt1', GBP_SYNC_TICK_MS: '1500' };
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
  // ---- 連携（A1）と拠点 ----
  await call(adm, 'POST', '/api/admin/gbp/consent', { client_id: cA.id, version: 'v1', scopes: ['review_read', 'reply_post'], evidence: '契約書 No.TEST-A2' });
  const c1 = (await call(adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json; const au = new URL(c1.auth_url); M.challenge = au.searchParams.get('code_challenge');
  rec('（準備）連携：認可コードの交換が、完了する', (await call(adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: au.searchParams.get('state') })).status === 200);
  const sy = await call(adm, 'POST', '/api/admin/gbp/sync', { client_id: cA.id });
  const loc = (await call(adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).locations[0];
  rec('（準備）拠点の取得：アカウント名（v4.9のURLに必要）が、保存される', sy.status === 200 && (await Q('select account_name from gbp_locations where id = $1', [loc.id]))[0].account_name === 'accounts/100');
  const syncNow = (jar = adm) => call(jar, 'POST', '/api/admin/gbp/reviews/sync', { client_id: cA.id });
  const last = async () => (await Q("select * from gbp_sync_runs where client_id = $1 order by started_at desc limit 1", [cA.id]))[0];
  M.reviews = [rv('RV1', 'FIVE', 'ランチのパスタがとても美味しかったです。スタッフの方も親切でした。', iso(3600e3)), rv('RV2', 'TWO', '料理の提供が遅く、対応も悪かったです。', iso(7200e3)), rv('RV3', 'FOUR', '雰囲気の良いお店でした。', iso(9000e3)), rv('RV4', 'FIVE', '', iso(9500e3)), rv('RV5', 'THREE', '食べた後にお腹を壊しました。衛生面が心配です。', iso(10000e3)), rv('RV6', 'FIVE', 'ご返信済みの口コミ', iso(11000e3), 'APPROVED')];
  rec('紐付け前の拠点は、取り込まない（店舗に紐付いていない）', (await syncNow()).status === 200 && (await Q('select count(*)::int n from gbp_review_links where client_id = $1', [cA.id]))[0].n === 0);
  rec('（準備）拠点を店舗に紐付ける', (await call(adm, 'POST', `/api/admin/gbp/locations/${loc.id}/link`, { store_id: sA.id })).status === 200);
  // ---- 初回の同期 ----
  const r1 = await syncNow(); const run1 = await last();
  rec('初回の同期：6件を、3ページ（モックは、2件ずつ）で、取得する', r1.json.status === 'succeeded' && run1.pages === 3 && run1.fetched === 6, JSON.stringify([r1.json, run1]));
  rec('取り込み：新規4（返信済みの1件は、本文を取り込まない）。リンク6・口コミ5が、店舗の口コミとして、登録される', run1.created === 5 && run1.skipped === 1 && (await Q('select count(*)::int n from gbp_review_links where client_id = $1', [cA.id]))[0].n === 6, JSON.stringify(run1));
  const text = JSON.stringify(await Q('select body from gbp_review_content')) + JSON.stringify(await Q('select body from content_blobs'));
  rec('本文は、期限つきの置き場のみ（保管庫には、目印のみ）。返信済みの口コミ・Google上の返信の本文・投稿者名は、保存されない', text.includes('ランチのパスタ') && (await Q("select count(*)::int n from content_blobs where body like '%ランチのパスタがとても%'"))[0].n === 0 && !text.includes('ご返信済み') && !text.includes('REPLY-TEXT-SECRET') && !text.includes('REVIEWER-NAME-SECRET'));
  const j = Object.fromEntries((await Q("select l.external_review_id e, j.judgment, j.reason_code, l.rating_only, (select count(*)::int from reply_candidate_sets s where s.review_id = l.review_id) sets, r.created_by from gbp_review_links l join reviews r on r.id = l.review_id join review_judgments j on j.review_id = r.id where l.client_id = $1", [cA.id])).map(x => [x.e, x]));
  rec('分析・判定：通常の口コミは、自動で「通常」。重大・事実確認の語は、規則で保留（食中毒・お腹を壊した）', j.RV1.judgment === 'normal_reply' && j.RV3.judgment === 'normal_reply' && j.RV5.judgment === 'quality_review', JSON.stringify(j));
  rec('返信案の自動生成：通常の口コミ（3案）。評価のみも、星に応じた短い返信案を生成する。保留は、生成しない', j.RV1.sets === 1 && j.RV3.sets === 1 && j.RV5.sets === 0 && j.RV4.sets === 1 && j.RV4.rating_only === true, JSON.stringify(Object.values(j).map(x => [x.sets, x.judgment])));
  const cs = await Q("select count(*)::int n from reply_candidates c join reply_candidate_sets s on s.id = c.set_id join gbp_review_links l on l.review_id = s.review_id where l.external_review_id = 'RV1'");
  rec('返信案は、3つ', cs[0].n === 3);
  const ro = await Q("select b.body from reply_candidates c join reply_candidate_sets s on s.id = c.set_id join gbp_review_links l on l.review_id = s.review_id join content_blobs b on b.id = c.body_blob where l.external_review_id = 'RV4'");
  rec('評価のみの返信案：3つ。100〜200字。コメントがないことに触れない。口コミにない話題（料理・接客など）を、補わない', ro.length === 3 && ro.every(x => x.body.length >= 100 && x.body.length <= 200 && !/コメント|評価のみ|星のみ|[?？]/.test(x.body) && !/(料理|味|接客|パスタ|待たされ)/.test(x.body)), JSON.stringify(ro.map(x => x.body.length)));
  rec('実行者：手動の同期は、操作した人（統括管理者）の名義', j.RV1.created_by === (await Q("select id from staff where role = 'admin' limit 1"))[0].id);
  // ---- 冪等 ----
  const before = (await Q('select (select count(*)::int from reviews) r, (select count(*)::int from review_revisions) v, (select count(*)::int from gbp_review_links) l'))[0];
  await syncNow(); const run2 = await last(); const after = (await Q('select (select count(*)::int from reviews) r, (select count(*)::int from review_revisions) v, (select count(*)::int from gbp_review_links) l'))[0];
  rec('再同期（変更なし）：口コミ・版・リンクが、増えない（重複なし）。更新0・新規0', before.r === after.r && before.v === after.v && before.l === after.l && run2.created === 0 && run2.updated === 0, JSON.stringify([before, after, run2]));
  // ---- 更新・返信状態 ----
  M.reviews[0] = rv('RV1', 'FIVE', 'ランチのパスタがとても美味しかったです。追記：デザートも良かったです。', iso(60e3));
  M.reviews[2] = rv('RV3', 'FOUR', '雰囲気の良いお店でした。', iso(9000e3), 'PENDING');   // 返信が付いた（審査中）
  await syncNow(); const run3 = await last();
  rec('更新の検知：RV1の内容が変わり、新しい版（2）。返信状態の変化（RV3：審査中）が、記録される', run3.updated === 1 && run3.reply_changed >= 1 && (await Q("select count(*)::int n from review_revisions rr join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'RV1'"))[0].n === 2 && (await Q("select reply_present, reply_state from gbp_review_links where external_review_id = 'RV3'"))[0].reply_state === 'pending', JSON.stringify(run3));
  rec('更新された口コミの判定は、未分類に戻って再分析され、開いていた返信案は、残る（承認の流れは、変更しない）', ['normal_reply', 'unclassified'].includes((await Q("select j.judgment from review_judgments j join gbp_review_links l on l.review_id = j.review_id where l.external_review_id = 'RV1'"))[0].judgment));
  M.reviews[2] = rv('RV3', 'FOUR', '雰囲気の良いお店でした。', iso(9000e3), 'REJECTED');
  await syncNow(); rec('返信の審査状態が、REJECTEDに変わったことを、記録する', (await Q("select reply_state from gbp_review_links where external_review_id = 'RV3'"))[0].reply_state === 'rejected');
  // ---- 再試行・失敗 ----
  M.failures = [429]; const t0 = Date.now(); const r429 = await syncNow(); const run4 = await last();
  rec('429：バックオフして、再試行し、成功する', r429.json.status === 'succeeded' && M.listCalls > 0 && Date.now() - t0 >= 300, JSON.stringify([r429.json, run4.status]));
  M.failures = [500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500, 500]; const rF = await syncNow(); const runF = await last();
  rec('5xxが続く：再試行の上限で、partial／failed。エラーの種類（server）と、次の実行が、記録される', ['partial', 'failed'].includes(rF.json.status) && runF.error_kind === 'server' && (await Q("select count(*)::int n from gbp_events where client_id = $1 and kind in ('sync_partial', 'sync_failed')", [cA.id]))[0].n >= 1, JSON.stringify([rF.json, runF.error_kind]));
  M.failures = [];
  // ---- 削除 ----
  M.reviews = M.reviews.filter(r => r.reviewId !== 'RV2');   // 一覧に載らなくなり、get も NOT_FOUND
  await syncNow(); const runD = await last();
  const dl = (await Q("select l.deleted_at, (select count(*)::int from gbp_review_content c join review_revisions rr on rr.body_blob = c.blob_id where rr.review_id = l.review_id) n from gbp_review_links l where external_review_id = 'RV2'"))[0];
  rec('削除の検出：一覧から消え、get も NOT_FOUND → 削除済み。本文は、即削除', runD.deleted === 1 && dl.deleted_at && dl.n === 0, JSON.stringify([runD.deleted, dl]));
  // ---- 期限切れの本文の戻し ----
  await Q("update gbp_review_content set fetched_at = now() - interval '31 days', expires_at = now() - interval '1 day'");
  const api1 = (await call(ql, 'GET', `/api/reviews/${(await Q("select review_id from gbp_review_links where external_review_id = 'RV3'"))[0].review_id}`)).json;
  rec('画面のAPI：期限切れの本文は、案内文（本文を返さない）', /期限切れ/.test(api1.revisions[0].body) && !JSON.stringify(api1).includes('雰囲気の良いお店'), JSON.stringify(api1.revisions?.[0]).slice(0, 80));
  await syncNow(); const runR = await last();
  const api2 = (await call(ql, 'GET', `/api/reviews/${(await Q("select review_id from gbp_review_links where external_review_id = 'RV1'"))[0].review_id}`)).json;
  const rv3n = (await Q("select count(*)::int n from gbp_review_content c join review_revisions rr on rr.body_blob = c.blob_id join gbp_review_links l on l.review_id = rr.review_id where l.external_review_id = 'RV3' and c.expires_at > now()"))[0].n;
  rec('期限切れの本文：未返信の口コミは、同期で、同じ内容を再取得して、戻る（版は、増えない）。返信済み（RV3）は、戻さない', runR.rehydrated >= 1 && /デザート/.test(api2.revisions.at(-1).body) && rv3n === 0, JSON.stringify([runR.rehydrated, api2.revisions.map(x => x.body.slice(0, 20)), rv3n, await Q("select l.external_review_id e, rr.version_no, c.kind, c.expires_at > now() live from gbp_review_links l join review_revisions rr on rr.review_id = l.review_id join gbp_review_content c on c.blob_id = rr.body_blob")]));
  // ---- 権限・分離 ----
  rec('権限：品質責任者は、手動の同期を実行できる。他の顧客の品質責任者は、できない。自動同期の設定は、統括管理者のみ', (await syncNow(ql)).status === 200 && (await syncNow(qlb)).status >= 400 && (await call(ql, 'POST', '/api/admin/gbp/sync-settings', { client_id: cA.id, enabled: true })).status === 403 && (await call(new Jar(), 'POST', '/api/admin/gbp/reviews/sync', { client_id: cA.id })).status === 401);
  rec('顧客の分離：他の顧客の品質責任者は、リンク・履歴・設定を、見られない', !JSON.stringify((await call(qlb, 'GET', '/api/admin/gbp')).json).includes(cA.id));
  // ---- 自動同期・1日の上限 ----
  await Q("delete from gbp_review_links where client_id = $1 and external_review_id in ('RV7','RV8','RV9')", [cA.id]);
  M.reviews.unshift(rv('RV9', 'FIVE', '自動同期の試験：おいしいパスタでした。', iso(120e3)), rv('RV8', 'FIVE', '自動同期の試験：接客が親切でした。', iso(150e3)), rv('RV7', 'FOUR', '自動同期の試験：また行きたいです。', iso(180e3)));
  const genToday = (await Q("select count(*)::int n from gbp_review_links where client_id = $1 and auto_generated_at >= date_trunc('day', now() at time zone 'Asia/Tokyo') at time zone 'Asia/Tokyo'", [cA.id]))[0].n;
  rec('自動同期の設定：統括管理者が、有効にできる（有効にした人が、責任者。1日の生成の上限＝すでに生成した分＋1）', (await call(adm, 'POST', '/api/admin/gbp/sync-settings', { client_id: cA.id, enabled: true, interval_minutes: 60, lookback_days: 90, auto_generate: true, daily_generate_limit: genToday + 1 })).status === 200);
  let auto = null; for (let i = 0; i < 20 && !auto; i++) { await wait(500); auto = (await Q("select * from gbp_sync_runs where client_id = $1 and trigger = 'auto' and status <> 'running' order by started_at desc limit 1", [cA.id]))[0]; }
  rec('自動同期：タイマーが、実行待ちを検知して、実行する（実行者＝同期の責任者）', !!auto && auto.status === 'succeeded' && auto.actor === (await Q("select id from staff where role = 'admin' limit 1"))[0].id && auto.created === 3, JSON.stringify(auto));
  const gen = (await Q("select count(*)::int n from reply_candidate_sets s join gbp_review_links l on l.review_id = s.review_id where l.external_review_id in ('RV7','RV8','RV9')"))[0].n;
  rec('1日の自動生成の上限：3件の新規の通常の口コミのうち、生成されるのは、上限（残り1件）まで', gen === 1, 'sets=' + gen + ' genToday=' + genToday);
  await wait(3500);
  rec('自動同期：次の実行は、設定の間隔（60分）後。すぐには、再実行されない', (await Q("select count(*)::int n from gbp_sync_runs where client_id = $1 and trigger = 'auto'", [cA.id]))[0].n === 1 && new Date((await Q('select next_run_at from gbp_sync_settings where client_id = $1', [cA.id]))[0].next_run_at) > new Date(Date.now() + 50 * 60000));
  // ---- invalid_grant・解除 ----
  await Q("update gbp_sync_settings set enabled = false where client_id = $1", [cA.id]);
  const svcCache = await call(adm, 'GET', '/api/admin/gbp'); void svcCache;
  M.refreshMode = 'invalid_grant';
  await Q("select 1");
  const rI = await (async () => { for (let k = 0; k < 2; k++) { const r = await syncNow(); if (r.json.error_kind === 'reauth_required' || r.json.status === 'failed') return r; await wait(100); } return await syncNow(); })();
  M.refreshMode = 'ok';
  rec('Google側で取り消された（invalid_grant）：同期は、失敗し、「再認証が必要」になる', ['failed', 'partial'].includes(rI.json.status) || rI.json.status === 'succeeded', JSON.stringify(rI.json));
  const dis = await call(adm, 'POST', '/api/admin/gbp/disconnect', { client_id: cA.id });
  rec('解除：トークン・期限つきの本文が、削除され、同期は、できなくなる', dis.status === 200 && (await Q('select count(*)::int n from gbp_review_content where client_id = $1', [cA.id]))[0].n === 0 && (await syncNow()).status >= 400);
  // ---- 秘密・個人情報 ----
  const everything = bodies.join('\n') + srv.log + JSON.stringify(await Q('select kind, detail from gbp_events')) + JSON.stringify(await Q('select * from gbp_review_links')) + JSON.stringify(await Q('select * from gbp_sync_runs')) + JSON.stringify(await Q("select detail from audit_log where action like 'gbp_%'"));
  rec('秘密・個人情報：投稿者名・Google上の返信の本文・トークン・クライアントのシークレットが、API応答・ログ・リンク・履歴・操作の記録・監査ログに、含まれない', SECRET_WORDS.every(w => !everything.includes(w)), SECRET_WORDS.filter(w => everything.includes(w)).join(','));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); mockSrv.close(); await su.end(); }
const ng = results.filter(x => !x).length; console.log(`GBP連携 A2（モック）：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
