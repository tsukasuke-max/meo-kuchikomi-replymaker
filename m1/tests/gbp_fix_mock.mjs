// 独立確認（Opus）の指摘への修正の試験。Googleの代わりに、ローカルのモックを使う（実際のGoogle・実アカウント・実投稿なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8803／モック 8804）。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';

const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8807, MOCK = 8808, BASE = `http://127.0.0.1:${PORT}`;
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
  const idOf = async (jar) => (await call(jar, 'GET', '/api/me')).json.id;
  const admId = await idOf(adm), qlId = await idOf(ql);
  async function asUser(id, sql, params = []) {   // サーバーと同じ流れ：権限のあるロールに切り替え、利用者を指定して、1つのトランザクションで実行
    await su.query('begin');
    try { await su.query('set local role authenticated'); await su.query("select set_config('request.jwt.claim.sub', $1, true)", [id]); const r = await su.query(sql, params); await su.query('commit'); return r.rows; }
    catch (e) { await su.query('rollback'); throw e; }
  }
  const fails = async (p) => p.then(() => false, () => true);
  const nContent = async () => (await Q('select count(*)::int n from gbp_review_content where client_id = $1', [cA.id]))[0].n;
  const consent = (kind) => call(adm, 'POST', '/api/admin/gbp/consent', { client_id: cA.id, version: 'v2', scopes: kind === 'revoked' ? [] : ['review_read', 'reply_post'], evidence: 'fix-test', kind });
  const sync = () => call(adm, 'POST', '/api/admin/gbp/reviews/sync', { client_id: cA.id });

  // ---- L1：審査状態の読み戻しで、内容が違う返信を、この投稿の審査状態にしない ----
  const A4 = await approved('P4'); await request(ql, A4.draft.id); await process_();
  M.replies.P4 = { comment: '人が差し替えた別の返信', state: 'APPROVED' };
  await Q("update gbp_post_attempts set next_check_at = now() where review_id = $1", [A4.review]); await process_();
  rec('L1：Google上の返信が、投稿した文と違うとき、その審査状態（公開済み）を、この投稿のものとして、記録しない', (await attempts('P4'))[0].google_state === 'unspecified', JSON.stringify((await attempts('P4'))[0].google_state));

  // ---- H3：同意の取り消しの後は、同期できない ----
  M.reviews.P11 = rv('P11', 'FIVE', '同意の取り消し後の同期の試験です。');
  const before = (await Q('select count(*)::int n from gbp_review_links where client_id = $1', [cA.id]))[0].n;
  await consent('revoked');
  const s1 = await sync();
  rec('H3：同意の取り消しの後は、手動の同期が、拒否される。口コミは、取り込まれない', s1.status >= 400 && (await Q('select count(*)::int n from gbp_review_links where client_id = $1', [cA.id]))[0].n === before, JSON.stringify(s1));
  rec('H3：自動同期の対象にも、ならない（実行待ちの一覧に出ない）', !(await Q('select client_id from m1_gbp_due_syncs()')).some(x => x.client_id === cA.id));
  rec('H3：同期の開始・取り込みを、直接、呼んでも、拒否される', await fails(asUser(admId, "select rpc_gbp_run_begin($1, 'manual')", [cA.id])));
  await consent('granted');
  rec('H3：同意を、あらためて、記録すれば、同期できる', (await sync()).status === 200 && (await Q('select count(*)::int n from gbp_review_links where client_id = $1', [cA.id]))[0].n === before + 1);

  // ---- L6：内容のダイジェストは、鍵つき（塩なしのハッシュと、一致しない）----
  { const dg = (await Q("select content_digest d from gbp_review_links where client_id = $1 and external_review_id = 'P11'", [cA.id]))[0]?.d; const plain = crypto.createHash('sha256').update('同意の取り消し後の同期の試験です。', 'utf8').digest('hex');
    rec('L6：内容のダイジェストは、鍵つきHMAC（64桁）。同じ本文の、塩なしSHA-256とは、一致しない（辞書による推測を防ぐ）', /^[0-9a-f]{64}$/.test(dg || '') && dg !== plain, dg); }
  // ---- 再確認 #1：同意の取り消しは、取り込み（for share）と、直列になる（並行）----
  const su2 = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBN }); await su2.connect();
  async function asUser2(id, sql, params = []) { await su2.query('begin'); try { await su2.query('set local role authenticated'); await su2.query("select set_config('request.jwt.claim.sub', $1, true)", [id]); const r = await su2.query(sql, params); await su2.query('commit'); return r.rows; } catch (e) { await su2.query('rollback'); throw e; } }
  await su.query('begin'); await su.query('select 1 from gbp_connections where client_id = $1 for share', [cA.id]);   // 取り込みの最中（共有ロックを保持）
  let revoked = false; const pRev = asUser2(admId, "select rpc_gbp_record_consent($1, 'v3', array['review_read'], 'race-test', 'revoked')", [cA.id]).then(() => { revoked = true; });
  await wait(700); const blocked = !revoked; await su.query('commit'); await pRev;
  rec('再確認#1：取り込みが、接続の行を保持している間、同意の取り消しは、待たされる（取り消しの後に、本文が保存されない）', blocked && revoked);
  rec('再確認#1：口コミの取得の同意の取り消しと同時に、保存している期限つきの本文が、削除される（削除の記録が残る）', (await nContent()) === 0 && (await Q("select count(*)::int n from gbp_content_purges where client_id = $1 and reason = 'manual'", [cA.id]))[0].n >= 1);
  await consent('granted');
  // ---- 再確認 #2：接続の並行の開始は、1つだけ成功する（接続の行が、まだ、ないときも）----
  const cB = ov.clients.find(c => c.id !== cA.id);
  await call(adm, 'POST', '/api/admin/gbp/consent', { client_id: cB.id, version: 'v1', scopes: ['review_read'], evidence: 'race-test' });
  const rs = await Promise.allSettled([asUser(admId, "select rpc_gbp_begin($1, repeat('a', 64))", [cB.id]), asUser2(admId, "select rpc_gbp_begin($1, repeat('b', 64))", [cB.id])]);
  rec('再確認#2：同じ顧客の接続の並行の開始は、1つだけ成功し、有効な state は、1つだけ残る', rs.filter(r => r.status === 'fulfilled').length === 1 && (await Q('select count(*)::int n from gbp_oauth_states where client_id = $1 and used_at is null and expires_at > now()', [cB.id]))[0].n === 1, JSON.stringify(rs.map(r => r.status)));
  await su2.end();
  // ---- 再確認 #4：要確認として閉じた後に、実際には送られていたと分かったとき、記録する ----
  const A10 = await approved('P10'); const rq10 = await request(ql, A10.draft.id);
  await Q("update gbp_post_attempts set send_state = 'sending', attempts = 1 where id = $1", [rq10.json.id]);
  await Q("select _m1_gbp_close_open_posts($1)", [cA.id]);
  const closed = (await attempts('P10'))[0].send_state;
  await Q("select m1_gbp_post_result($1, 'sent')", [rq10.json.id]);
  rec('再確認#4：解除で閉じた後に「送信成功」が報告されても、拒否されず、投稿済みとして記録される（送られた事実を残す）', closed === 'conflict' && (await attempts('P10'))[0].send_state === 'succeeded');
  // ---- 再確認 #6：同じトランザクションの中で「付与→取り消し」を記録しても、最新は、取り消し ----
  { let ok = 0; for (let k = 0; k < 8; k++) { await su.query('begin'); await su.query('set local role authenticated'); await su.query("select set_config('request.jwt.claim.sub', $1, true)", [admId]);
      await su.query("select rpc_gbp_record_consent($1, 'v9', array['review_read'], 'order-test', 'granted')", [cA.id]); await su.query("select rpc_gbp_record_consent($1, 'v9', array['review_read'], 'order-test', 'revoked')", [cA.id]);
      await su.query('reset role'); ok += (await su.query('select _m1_gbp_read_ok($1) as v', [cA.id])).rows[0].v === false ? 1 : 0; await su.query('rollback'); }
    rec('再確認#6：同じトランザクションの中で「付与→取り消し」を記録しても、最新は、常に「取り消し」（8回）', ok === 8, String(ok)); }
  // ---- 再確認 #7：ダイジェストの鍵がないとき、既存の口コミがあれば、同期は、停止して、知らせる ----
  const keyF = `${keyDir}/digest.key`; fs.renameSync(keyF, keyF + '.bak');
  const sk = await sync(); const runK = (await Q("select error_kind, status from gbp_sync_runs where client_id = $1 order by started_at desc limit 1", [cA.id]))[0];
  fs.renameSync(keyF + '.bak', keyF);
  rec('再確認#7：ダイジェストの鍵がなく、既存の口コミがあるとき、同期は、黙って新しい鍵を作らず、停止する（digest_key_missing）', runK.error_kind === 'digest_key_missing' && runK.status === 'failed', JSON.stringify([sk.json, runK]));
  // ---- H2：期限切れの本文では、「通常」にできない（保留の規則を、すり抜けない）----
  const rev5 = await rid('P5');
  await Q("update review_judgments set judgment = 'unclassified', reason_code = null where review_id = $1", [rev5]);
  await Q("update gbp_review_content set fetched_at = now() - interval '31 days', expires_at = now() - interval '1 day' where blob_id in (select body_blob from review_revisions where review_id = $1)", [rev5]);
  await asUser(qlId, "select rpc_record_analysis($1, 'fix-test', 'positive', '{}', '試験', null, null)", [rev5]).catch(() => {});
  rec('H2：本文が期限切れのとき、分析を記録しても、自動で「通常」にならない（未分類のまま）', (await Q('select judgment from review_judgments where review_id = $1', [rev5]))[0].judgment === 'unclassified');
  const revId5 = (await Q('select id from review_revisions where review_id = $1 order by version_no desc limit 1', [rev5]))[0].id;
  rec('H2：本文が期限切れのとき、「通常」の確定も、拒否される', await fails(asUser(qlId, "select rpc_confirm_normal($1, null, $2)", [rev5, revId5])) && (await Q('select judgment from review_judgments where review_id = $1', [rev5]))[0].judgment === 'unclassified');
  await sync();

  // ---- M1：確認が進まない投稿は、閉じられる ----
  const A6 = await approved('P6'); const rq6 = await request(ql, A6.draft.id);
  await Q("update gbp_post_attempts set send_state = 'unknown', next_check_at = now(), updated_at = now() - interval '73 hours' where id = $1", [rq6.json.id]);
  await Q('select m1_gbp_claim_post()');
  const a6 = (await attempts('P6'))[0];
  rec('M1：結果不明が72時間を超えたら、要確認（conflict／unconfirmed_timeout）として、閉じる。編集・新しい依頼が、永久にできなくなることを、防ぐ', a6.send_state === 'conflict' && a6.error_kind === 'unconfirmed_timeout', JSON.stringify(a6));
  const A7 = await approved('P7'); await request(ql, A7.draft.id); await process_();
  await Q("update gbp_post_attempts set sent_at = now() - interval '73 hours' where review_id = $1", [A7.review]); await Q('select m1_gbp_claim_post()');
  rec('M1：審査中が72時間を超えたら、確認できず（stale）として、確認を止める', (await attempts('P7'))[0].google_state === 'stale' && (await attempts('P7'))[0].next_check_at === null);

  // ---- H1・M1：同期の途中で解除されたとき、その後の取り込みで、本文を保存しない。開いている投稿は、閉じる ----
  const A8 = await approved('P8'); await request(ql, A8.draft.id);                 // 待機中（送られない：GBP_POST_KICK=0）
  const A9 = await approved('P9'); const rq9 = await request(ql, A9.draft.id);
  await Q("update gbp_post_attempts set send_state = 'unknown', updated_at = now() where id = $1", [rq9.json.id]);   // 結果不明（解除の時点で、確認できない）
  const run = (await asUser(admId, "select rpc_gbp_run_begin($1, 'manual') as v", [cA.id]))[0].v;   // 同期の開始（実行中のまま）
  M.reviews.P1.comment = '解除の後に、内容が変わった口コミ'; M.reviews.P1.updateTime = new Date().toISOString();
  const dis = await call(adm, 'POST', '/api/admin/gbp/disconnect', { client_id: cA.id });
  rec('H1：解除は、成功し、期限つきの本文が、すべて消える', dis.status === 200 && (await nContent()) === 0);
  const ing = await asUser(admId, "select rpc_gbp_ingest($1, $2, $3::jsonb, 'auto') as v", [run.run_id, loc.id, JSON.stringify([{ external_id: 'P1', star: 5, comment: '解除の後に、内容が変わった口コミ', update_time: new Date().toISOString(), create_time: new Date(Date.now() - 86400e3).toISOString(), reply: { present: false } }])]).then(() => 'ok', e => 'err');
  rec('H1：解除の後、実行中だった同期の取り込みは、拒否される。本文は、再び保存されない', ing === 'err' && (await nContent()) === 0, ing + ' content=' + await nContent());
  rec('H1：解除のとき、実行中の同期は、「失敗（disconnected）」として、止められる', (await Q('select status, error_kind from gbp_sync_runs where id = $1', [run.run_id]))[0].error_kind === 'disconnected');
  const a8 = (await attempts('P8'))[0], a9 = (await attempts('P9'))[0];
  rec('M1：解除のとき、待機中の投稿は失敗（not_connected）、結果不明の投稿は要確認（conflict）として、閉じられる', a8.send_state === 'failed' && a8.error_kind === 'not_connected' && a9.send_state === 'conflict' && a9.error_kind === 'disconnected_unconfirmed', JSON.stringify([a8.send_state, a9.send_state]));
  rec('M1：閉じた後は、返信文の編集ができる（編集の拒否が、続かない）', (await call(ql, 'POST', `/api/drafts/${A8.draft.id}/edit`, { body: A8.text + 'あ' })).status === 200);
  // ---- L2：接続の二重の開始は、拒否される ----
  const cn1 = await call(adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id }), cn2 = await call(adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id });
  rec('L2：同じ顧客の接続を、続けて、2回開始すると、2回目は、拒否される（案内つき）', cn1.json.status === 'redirect' && cn2.status === 409 && /途中/.test(JSON.stringify(cn2.json)), JSON.stringify([cn1.status, cn2.status, cn2.json]));
  // ---- L4：自動同期の責任者が、統括管理者でなくなったとき、状態に出る ----
  await Q("insert into gbp_sync_settings(client_id, enabled, responsible, next_run_at) values ($1, true, $2, now()) on conflict (client_id) do update set enabled = true, responsible = $2", [cA.id, qlId]);
  const ov4 = (await call(adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id);
  rec('L4：責任者が、統括管理者ではないとき、状態に出る（画面が、止まっている旨を表示）。自動同期の実行待ちにも、出ない', ov4.sync_state.enabled === true && ov4.sync_state.responsible_ok === false && !(await Q('select client_id from m1_gbp_due_syncs()')).some(x => x.client_id === cA.id), JSON.stringify(ov4.sync_state));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); mockSrv.close(); await su.end(); }
const ng = results.filter(x => !x).length; console.log(`修正の試験（モック）：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
