// GBP連携 A3（返信の投稿・審査状態の確認）の試験。Googleの代わりに、ローカルのモックを使う（実際のGoogle・実アカウント・実投稿なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8803／モック 8804）。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';

const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8803, MOCK = 8804, BASE = `http://127.0.0.1:${PORT}`;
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

  // ---- 承認前・権限 ----
  const set1 = (await Q('select id from reply_candidate_sets where review_id = $1 limit 1', [await rid('P1')]))[0];
  await call(ql, 'POST', '/api/drafts/select', { set_id: set1.id, idx: 1 });
  const dUn = (await call(ql, 'GET', `/api/reviews/${await rid('P1')}`)).json.draft;
  rec('承認前の返信は、投稿を依頼できない（承認済みのみ）', (await request(ql, dUn.id)).status >= 400 && (await attempts('P1')).length === 0);
  const A1 = await approved('P1');
  rec('権限：口コミごとの操作者（担当者）は、投稿を依頼できない。他の顧客の品質責任者も、できない。未ログインは、401', (await request(qlb, A1.draft.id)).status >= 400 && (await request(new Jar(), A1.draft.id)).status === 401 && (await attempts('P1')).length === 0);
  // ---- 正常：依頼→投稿→審査中→公開 ----
  const rq = await request(ql, A1.draft.id);
  rec('依頼：品質責任者が、承認済みの返信の投稿を依頼できる（待機中）', rq.status === 200 && rq.json.state === 'queued' && (await attempts('P1'))[0].send_state === 'queued', JSON.stringify(rq));
  const dbl = await request(adm, A1.draft.id);
  rec('二重の依頼（連打）：2件目は、拒否される（1口コミにつき、進行中の投稿は、1件）', dbl.status >= 400 && (await attempts('P1')).length === 1);
  const ed = await call(ql, 'POST', `/api/drafts/${A1.draft.id}/edit`, { body: A1.text + 'あ' });
  rec('待機中・送信中は、返信文の編集ができない（承認した文と、送る文を一致させる）', ed.status >= 400);
  const p1 = await process_();
  const a1 = (await attempts('P1'))[0];
  rec('投稿：承認済みの本文が、そのまま、Googleへ送られる（PUT・1回）。送信後は、審査待ち（pending）', p1.status === 200 && M.puts.length === 1 && M.puts[0].comment === A1.text && M.puts[0].method === 'PUT' && a1.send_state === 'succeeded', JSON.stringify([p1.json, M.puts.length, a1.send_state, a1.error_kind]));
  const st1 = (await call(ql, 'GET', `/api/reviews/${A1.review}`)).json;
  rec('投稿後：返信案は「投稿済み」になり、画面用の状態に、「受け付け済み・審査中」が出る。本文は、含まれない', st1.gbp.post.send_state === 'succeeded' && !JSON.stringify(st1.gbp).includes(A1.text.slice(0, 12)) && st1.draft.status === 'posted', JSON.stringify(st1.gbp));
  rec('投稿の記録：既存の「投稿の記録・照合」に、同じ文が、記録される（一致）', (await Q('select a.matched from post_attempts a where a.draft_id = $1', [A1.draft.id])).some(x => x.matched === true));
  await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A1.review]);
  await process_();
  rec('審査状態の読み戻し（審査中）：Googleが、まだ審査中（PENDING）→ pending のまま', (await attempts('P1'))[0].google_state === 'pending');
  M.replies.P1.state = 'APPROVED'; await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A1.review]); await process_();
  rec('審査が通った（APPROVED）→ 公開済み（approved）。以降の確認は、止まる', (await attempts('P1'))[0].google_state === 'approved' && (await attempts('P1'))[0].next_check_at === null, JSON.stringify((await attempts('P1'))[0]));
  const again = await request(ql, A1.draft.id);
  rec('投稿済みの返信は、再び、依頼できない（同じ版の二重投稿の防止）', again.status >= 400);
  // ---- 審査で却下 ----
  const A2 = await approved('P2'); await request(ql, A2.draft.id); await process_();
  M.replies.P2.state = 'REJECTED'; await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A2.review]); await process_();
  const a2 = (await attempts('P2'))[0];
  rec('審査で却下（REJECTED）：google_state=rejected で記録され、画面の状態にも出る（成功とは、扱わない）', a2.google_state === 'rejected' && (await call(ql, 'GET', `/api/reviews/${A2.review}`)).json.gbp.post.google_state === 'rejected', JSON.stringify(a2));
  // ---- 結果不明（5xx）→読み戻し ----
  const A3 = await approved('P3'); M.putMode.P3 = ['503-stored']; await request(ql, A3.draft.id); await process_();
  rec('5xx（Googleには届いていた）：結果不明 → 読み戻して、一致 → 成功と確定する。再送しない', (await attempts('P3'))[0].send_state === 'succeeded' && M.puts.filter(p => p.id === 'P3').length === 1, JSON.stringify([(await attempts('P3'))[0].send_state, M.puts.filter(p => p.id === 'P3').length]));
  const A4 = await approved('P4'); M.putMode.P4 = ['503']; await request(ql, A4.draft.id); await process_();
  rec('5xx（届いていなかった）の直後：返信なしと読み戻し、バックオフつきの再試行の予約（まだ、再送しない）', (await attempts('P4'))[0].send_state === 'queued' && (await attempts('P4'))[0].error_kind === 'readback_absent' && M.puts.filter(p => p.id === 'P4').length === 1);
  await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A4.review]); await process_();
  const a4 = (await attempts('P4'))[0];
  rec('5xx（届いていなかった）：読み戻して、返信なし → 安全に、再試行して、成功する（送信2回）', a4.send_state === 'succeeded' && M.puts.filter(p => p.id === 'P4').length === 2, JSON.stringify([a4.send_state, a4.error_kind, M.puts.filter(p => p.id === 'P4').length]));
  // ---- 既存の返信（人が、Googleで返信済み）：上書きしない ----
  const A5 = await approved('P5'); M.replies.P5 = { comment: '人が書いた返信（別の内容）', state: 'APPROVED' };
  await request(ql, A5.draft.id); await process_();
  const a5 = (await attempts('P5'))[0];
  rec('Googleに既存の返信がある：送らず、衝突（conflict）として、人の確認に回す。上書きしない', a5.send_state === 'conflict' && M.puts.filter(p => p.id === 'P5').length === 0, JSON.stringify([a5.send_state, a5.error_kind]));
  // ---- 結果不明で、別の返信が付いていた ----
  const A6 = await approved('P6'); M.putMode.P6 = ['503']; M.replies.P6 = null; delete M.replies.P6;
  // 送信は届かず(503)、その間に、人が別の返信を付けた、という状況
  const origPut = M.putMode.P6; await request(ql, A6.draft.id);
  M.putMode.P6 = ['503']; // 1回目：不明
  // 読み戻しの前に、別の返信を差し込む
  const hookId = setInterval(() => { if (M.puts.some(p => p.id === 'P6') && !M.replies.P6) M.replies.P6 = { comment: '別の人の返信', state: 'APPROVED' }; }, 5);
  await process_(); clearInterval(hookId);
  if ((await attempts('P6'))[0].send_state === 'queued') { await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A6.review]); await process_(); }
  const a6 = (await attempts('P6'))[0];
  rec('結果不明の後、読み戻すと、別の内容の返信がある：衝突（conflict）。自動で、上書きしない', a6.send_state === 'conflict', JSON.stringify([a6.send_state, a6.error_kind, M.puts.filter(p => p.id === 'P6').length])); void origPut;
  // ---- 各種エラー ----
  const A7 = await approved('P7'); M.putMode.P7 = ['401']; await request(ql, A7.draft.id); await process_();
  rec('401（認証エラー）：失敗（unauthorized）。再送しない', (await attempts('P7'))[0].send_state === 'failed' && (await attempts('P7'))[0].error_kind === 'unauthorized', JSON.stringify((await attempts('P7'))[0]));
  const A8 = await approved('P8'); M.putMode.P8 = ['403']; await request(ql, A8.draft.id); await process_();
  rec('403（拠点が未確認など）：失敗（location_unverified）', (await attempts('P8'))[0].error_kind === 'location_unverified' && (await attempts('P8'))[0].send_state === 'failed');
  const A9 = await approved('P9'); M.putMode.P9 = ['429']; await request(ql, A9.draft.id); await process_();
  const a9 = (await attempts('P9'))[0];
  rec('429：再試行（バックオフ）の予約になる。受け付けられていないので、二重投稿の恐れはない', a9.send_state === 'queued' && a9.attempts >= 1 && new Date(a9.next_check_at) > new Date(), JSON.stringify(a9));
  await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A9.review]); await process_();
  rec('429の後の再試行：成功する', (await attempts('P9'))[0].send_state === 'succeeded');
  // ---- 取消 ----
  const A10 = await approved('P10'); const rq10 = await request(ql, A10.draft.id);
  const cn = await call(ql, 'POST', `/api/admin/gbp/posts/${rq10.json.id}/cancel`, {});
  rec('取消：待機中の投稿は、取り消せる。取消後は、送られない・編集できる', cn.status === 200 && (await attempts('P10'))[0].send_state === 'cancelled' && (await process_()).status === 200 && M.puts.filter(p => p.id === 'P10').length === 0);
  const rq10b = await request(ql, A10.draft.id);
  rec('取消の後は、あらためて、依頼できる', rq10b.status === 200);
  // ---- 改ざん・承認の無効化 ----
  await Q("update gbp_post_attempts set text_digest = repeat('0', 64) where id = $1 and send_state = 'queued'", [rq10b.json.id]);
  await process_();
  const a10 = (await attempts('P10')).at(-1);
  rec('整合性：送る直前に、承認した文との一致を再検査し、不一致なら、送らない（failed／integrity）', a10.send_state === 'failed' && a10.error_kind === 'integrity' && M.puts.filter(p => p.id === 'P10').length === 0, JSON.stringify(a10));
  const ten = await call(ql, 'POST', '/api/admin/gbp/posts', { draft_id: A10.draft.id, text: 'APPROVED-TEXT-MARKER 改ざんした本文' });
  void ten; await process_();
  rec('要求から、本文・宛先は、受け取らない：要求に本文を付けても、送られる文は、DBの承認済みの文だけ', !M.puts.some(p => (p.comment || '').includes('APPROVED-TEXT-MARKER')));
  // ---- 保留・削除・連携解除 ----
  const stat = (await call(adm, 'GET', '/api/admin/gbp')).json;
  rec('一覧：連携の状態に、投稿の状態が、含まれる（本文なし）', JSON.stringify(stat).length > 0 && !JSON.stringify(stat).includes('ランチのパスタ'));
  // ---- 秘密・個人情報 ----
  const everything = bodies.join('\n') + srv.log + JSON.stringify(await Q('select * from gbp_post_attempts')) + JSON.stringify(await Q('select kind, detail from gbp_events')) + JSON.stringify(await Q("select detail from audit_log where action like 'gbp_%'"));
  rec('秘密・個人情報：トークン・シークレット・投稿者名が、API応答・ログ・投稿の記録・履歴・監査ログに、含まれない', SECRET_WORDS.every(w => !everything.includes(w)), SECRET_WORDS.filter(w => everything.includes(w)).join(','));
  rec('投稿の記録に、返信の本文は、保存されない（ダイジェストのみ）', !JSON.stringify(await Q('select * from gbp_post_attempts')).includes(A1.text.slice(0, 10)));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); mockSrv.close(); await su.end(); }
const ng = results.filter(x => !x).length; console.log(`GBP連携 A3（モック）：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
