// GBP連携 A1（同意・OAuth・暗号化トークン・解除・拠点）の試験。Googleの代わりに、ローカルのモックを使う（実際のGoogle・実アカウント・課金なし）。
//   専用のDB（m1_access_test）・ポート（サーバー 8797／モック 8798／設定なしのサーバー 8799）。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
import { createTokenCipher } from '../server/gbp/crypto.mjs';
import { createOAuth, loadOAuthConfig, describeOAuth, newStatePkce } from '../server/gbp/oauth.mjs';
import { createGbpAdapter } from '../server/gbp/adapter.mjs';
import { createGbpService } from '../server/gbp/service.mjs';

const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8797, MOCK = 8798, PORT2 = 8799, BASE = `http://127.0.0.1:${PORT}`;
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const SECRETS = ['REFRESH-SECRET-xyz', 'ACCESS-SECRET-abc', 'good-code', 'client-secret-test'];

// ---------- 単体：暗号化 ----------
const keyDir = `${M1_HOME}/gbp_keys_test`;
const cipher = createTokenCipher({ keyDir, activeKeyId: 'kt1' });
const e1 = cipher.encrypt('REFRESH-SECRET-xyz', 'client-A');
rec('暗号化：往復できる。暗号文に、平文が含まれない', cipher.decrypt(e1, 'client-A') === 'REFRESH-SECRET-xyz' && !JSON.stringify(e1).includes('REFRESH-SECRET'));
rec('暗号化：他の顧客の暗号文は、復号できない（顧客IDを認証データに結合）', (() => { try { cipher.decrypt(e1, 'client-B'); return false; } catch (e) { return /復号できません/.test(e.message) && !e.message.includes('REFRESH'); } })());
rec('暗号化：改ざんされた暗号文は、復号できない', (() => { const t = { ...e1, ciphertext: Buffer.from(e1.ciphertext, 'base64').map((b, i) => i === 0 ? b ^ 1 : b).toString('base64') }; try { cipher.decrypt(t, 'client-A'); return false; } catch { return true; } })());
rec('暗号化：同じ平文でも、毎回、別のnonce・暗号文', cipher.encrypt('x', 'client-A').ciphertext !== cipher.encrypt('x', 'client-A').ciphertext);
rec('暗号化：存在しない鍵IDは、復号できない', (() => { try { cipher.decrypt({ ...e1, key_id: 'nokey' }, 'client-A'); return false; } catch { return true; } })());
rec('暗号化：鍵ファイルは、DBの外（M1_HOME）。鍵の値が、暗号文に含まれない', fs.existsSync(`${keyDir}/kt1.key`) && !e1.ciphertext.includes(fs.readFileSync(`${keyDir}/kt1.key`, 'utf8').trim()));

// ---------- 単体：OAuth ----------
const cfgU = { clientId: 'cid', clientSecret: 'client-secret-test', redirectUri: 'http://localhost:8787/oauth/google/callback', authUrl: 'https://accounts.google.com/o/oauth2/v2/auth', tokenUrl: 'http://t.invalid/token', revokeUrl: 'http://t.invalid/revoke', timeoutMs: 500 };
{ const sp = newStatePkce(); const u = new URL(createOAuth(cfgU).authUrl({ state: sp.state, challenge: sp.challenge })); const p = u.searchParams;
  rec('OAuth：認可URLは、最小のスコープ・offline・consent・PKCE（S256）・state・固定のリダイレクト先', u.origin + u.pathname === 'https://accounts.google.com/o/oauth2/v2/auth' && p.get('scope') === 'https://www.googleapis.com/auth/business.manage' && p.get('access_type') === 'offline' && p.get('prompt') === 'consent' && p.get('include_granted_scopes') === 'false' && p.get('code_challenge_method') === 'S256' && p.get('code_challenge') === sp.challenge && p.get('state') === sp.state && p.get('redirect_uri') === cfgU.redirectUri && p.get('response_type') === 'code');
  rec('OAuth：stateとPKCEの verifier は、十分に長い乱数。ハッシュは、64桁', sp.state.length >= 40 && sp.verifier.length >= 60 && /^[0-9a-f]{64}$/.test(sp.stateHash) && crypto.createHash('sha256').update(sp.verifier).digest('base64url') === sp.challenge); }
rec('OAuth：未設定のときは、「申請・設定待ち」（not_configured）。設定の表示に、秘密の値が出ない', (() => { const o = createOAuth({ ...cfgU, clientId: '', clientSecret: '' }); let k = ''; try { o.authUrl({ state: 'a', challenge: 'b' }); } catch (e) { k = e.kind; } return k === 'not_configured' && !JSON.stringify(describeOAuth(cfgU)).includes('client-secret-test') && describeOAuth({ ...cfgU, clientSecret: '' }).configured === false; })());
rec('OAuth：invalid_grant を、種類として返す。エラー文に、秘密が含まれない', await (async () => { const o = createOAuth(cfgU, { fetchImpl: async () => ({ ok: false, status: 400, text: async () => JSON.stringify({ error: 'invalid_grant', error_description: 'Token has been expired REFRESH-SECRET-xyz' }) }) }); try { await o.refresh('REFRESH-SECRET-xyz'); return false; } catch (e) { return e.kind === 'invalid_grant' && !e.message.includes('REFRESH') && !e.message.includes('client-secret'); } })());
rec('OAuth：通信エラー・タイムアウトを、種類として返す', await (async () => { const a = createOAuth(cfgU, { fetchImpl: async () => { throw new Error('ECONNRESET client-secret-test'); } }); const b = createOAuth(cfgU, { fetchImpl: (u, o) => new Promise((_, rej) => o.signal.addEventListener('abort', () => rej(Object.assign(new Error('x'), { name: 'AbortError' })))) }); let k1, k2; try { await a.revoke('t'); } catch (e) { k1 = e.kind + (e.message.includes('secret') ? '!' : ''); } try { await b.revoke('t'); } catch (e) { k2 = e.kind; } return k1 === 'network' && k2 === 'timeout'; })());
// アダプター：ページネーション
{ const calls = []; const f = async (url) => { calls.push(url); const u = new URL(url); const tok = u.searchParams.get('pageToken');
    const body = u.pathname.endsWith('/accounts') ? (tok ? { accounts: [{ name: 'accounts/2' }] } : { accounts: [{ name: 'accounts/1', accountName: 'A' }], nextPageToken: 'p2' }) : (tok ? { locations: [{ name: 'locations/3', title: 'C' }] } : { locations: [{ name: 'locations/1', title: 'A' }, { name: 'locations/2', title: 'B' }], nextPageToken: 'p2' });
    return { ok: true, status: 200, text: async () => JSON.stringify(body) }; };
  const ad = createGbpAdapter({ fetchImpl: f }); const ac = await ad.listAccounts('tok'); const lc = await ad.listLocations('tok', 'accounts/1');
  rec('拠点の取得：アカウント・拠点の、ページネーション（nextPageToken）に対応。readMask を付ける。認証済みは、不明（null）', ac.length === 2 && lc.length === 3 && lc.every(l => l.verified === null) && calls.some(u => u.includes('readMask=name%2Ctitle')) && calls.every(u => !u.includes('tok')));
  rec('拠点の取得：不正なアカウント名は、拒否する（URLの組み立てに使わない）', await ad.listLocations('t', 'accounts/../x').then(() => false, () => true)); }
// トークンの管理：同時の更新は、1つ／invalid_grant → 記録
{ const touches = []; const secret = cipher.encrypt('RT1', 'cl1'); let refreshCalls = 0;
  const pool = { query: async (sql, p) => sql.includes('m1_gbp_secret_get') ? { rows: [{ v: secret }] } : sql.includes('m1_gbp_touch') ? (touches.push(p.slice(1)), { rows: [] }) : { rows: [] } };
  const oa = { refresh: async () => { refreshCalls++; await wait(20); return { accessToken: 'AT', expiresIn: 3600, refreshToken: null }; }, revoke: async () => true };
  const svc = createGbpService({ pool, oauth: oa, cipher });
  const [a, b, c] = await Promise.all([svc.accessToken('cl1'), svc.accessToken('cl1'), svc.accessToken('cl1')]);
  rec('トークン管理：同時の3要求でも、更新は、1回（直列化）。以後は、メモリのキャッシュ', a === 'AT' && b === 'AT' && c === 'AT' && refreshCalls === 1 && (await svc.accessToken('cl1')) === 'AT' && refreshCalls === 1);
  const svc2 = createGbpService({ pool, oauth: { refresh: async () => { const e = new Error('x'); e.kind = 'invalid_grant'; throw e; } }, cipher });
  rec('トークン管理：invalid_grant は、記録され（再認証が必要）、エラーとして返る', await svc2.accessToken('cl1').then(() => false, e => e.kind === 'invalid_grant') && touches.some(t => t[0] === false && t[1] === 'invalid_grant'));
  const svc3 = createGbpService({ pool: { query: async (s) => s.includes('secret_get') ? { rows: [{ v: cipher.encrypt('RT', 'other-client') }] } : { rows: [] } }, oauth: oa, cipher });
  rec('トークン管理：他の顧客の暗号文が、差し込まれたら、使えない（復号の失敗）', await svc3.accessToken('cl1').then(() => false, e => e.kind === 'decrypt_failed')); }

// ---------- Googleのモック（サーバー統合）----------
const mockState = { codeChallenge: null, revokeOk: true, refreshMode: 'ok', revoked: [], tokenCalls: 0, auth: [] };
const mockSrv = http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    const u = new URL(req.url, 'http://x'); const send = (st, j) => { res.writeHead(st, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(j)); };
    if (u.pathname === '/token') {
      mockState.tokenCalls++; const p = new URLSearchParams(b);
      if (p.get('grant_type') === 'authorization_code') {
        if (p.get('code') !== 'good-code' || p.get('client_secret') !== 'client-secret-test') return send(400, { error: 'invalid_grant' });
        const ch = crypto.createHash('sha256').update(p.get('code_verifier') || '').digest('base64url');
        if (ch !== mockState.codeChallenge) return send(400, { error: 'invalid_grant', error_description: 'PKCE mismatch' });
        return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 60, refresh_token: 'REFRESH-SECRET-xyz', scope: 'https://www.googleapis.com/auth/business.manage', token_type: 'Bearer' });
      }
      if (p.get('grant_type') === 'refresh_token') { if (mockState.refreshMode === 'invalid_grant') return send(400, { error: 'invalid_grant' }); if (p.get('refresh_token') !== 'REFRESH-SECRET-xyz') return send(400, { error: 'invalid_grant' }); return send(200, { access_token: 'ACCESS-SECRET-abc', expires_in: 60, token_type: 'Bearer' }); }
    }
    if (u.pathname === '/revoke') { mockState.revoked.push(new URLSearchParams(b).get('token')); return mockState.revokeOk ? send(200, {}) : send(500, { error: 'server_error' }); }
    if (req.headers.authorization !== 'Bearer ACCESS-SECRET-abc') return send(401, { error: { status: 'UNAUTHENTICATED' } });
    if (u.pathname === '/accounts') return send(200, { accounts: [{ name: 'accounts/100', accountName: '架空の事業者' }] });
    if (u.pathname === '/accounts/100/locations') return u.searchParams.get('pageToken') ? send(200, { locations: [{ name: 'locations/2002', title: '架空カフェ 支店' }] }) : send(200, { locations: [{ name: 'locations/1001', title: '架空カフェ 本店' }], nextPageToken: 'n2' });
    send(404, {});
  });
}).listen(MOCK, '127.0.0.1');

const G = { GBP_OAUTH_CLIENT_ID: 'test-client-id', GBP_OAUTH_CLIENT_SECRET: 'client-secret-test', GBP_OAUTH_REDIRECT_URI: `http://127.0.0.1:${PORT}/oauth/google/callback`, GBP_OAUTH_AUTH_URL: `http://127.0.0.1:${MOCK}/auth`, GBP_OAUTH_TOKEN_URL: `http://127.0.0.1:${MOCK}/token`, GBP_OAUTH_REVOKE_URL: `http://127.0.0.1:${MOCK}/revoke`, GBP_ACCOUNT_API_URL: `http://127.0.0.1:${MOCK}`, GBP_BIZINFO_API_URL: `http://127.0.0.1:${MOCK}`, GBP_KEY_DIR: keyDir, GBP_TOKEN_KEY_ID: 'kt1' };
const spawnSrv = (port, extra) => { const p = spawn(process.execPath, ['server/server.mjs'], { cwd: new URL('..', import.meta.url).pathname.replace(/^\//, ''), env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(port), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key`, ...extra } }); const o = { p, log: '' }; p.stdout.on('data', d => o.log += d); p.stderr.on('data', d => o.log += d); return o; };
const srv = spawnSrv(PORT, G);
const srv2 = spawnSrv(PORT2, { GBP_OAUTH_CLIENT_ID: '', GBP_OAUTH_CLIENT_SECRET: '', GBP_OAUTH_CLIENT_SECRET_FILE: 'C:/nonexistent/none.txt' });
for (let i = 0; i < 40 && !(srv.log.includes('http://') && srv2.log.includes('http://')); i++) await wait(200);
class Jar { constructor() { this.c = {}; } set(r) { for (const x of r.headers.getSetCookie?.() || []) { const [kv] = x.split(';'); const [k, v] = kv.split('='); this.c[k] = v; } } get h() { return Object.entries(this.c).map(([k, v]) => `${k}=${v}`).join('; '); } }
const bodies = [];   // すべての応答の本文（秘密が出ていないことの検査用）
async function call(base, jar, method, path, body) { const r = await fetch(base + path, { method, headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: jar.h }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined }); jar.set(r); const t = await r.text(); bodies.push(t); let j; try { j = JSON.parse(t); } catch { j = t; } return { status: r.status, json: j, text: t }; }
const login = async (base, n) => { const j = new Jar(); const r = await call(base, j, 'POST', '/api/login', { login: n, password: PW[n] }); if (r.status !== 200) throw new Error('login ' + n + ' ' + r.status); return j; };
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBN }); await su.connect();
try {
  const adm = await login(BASE, 'admin'), ql = await login(BASE, 'ql1'), qlb = await login(BASE, 'qlb');
  const ov = (await call(BASE, adm, 'GET', '/api/admin/gbp')).json; const cA = ov.clients.find(c => c.stores.some(s => /ひだまり/.test(s.name))); const sA = cA.stores.find(s => /ひだまり/.test(s.name)), sA2 = cA.stores.find(s => /つむぎ/.test(s.name));
  const cB = ov.clients.find(c => c.id !== cA.id); const sB = cB?.stores[0];
  rec('状態：設定済みで、秘密の値が、応答に含まれない', ov.setup.configured === true && ov.setup.client_id_set && !JSON.stringify(ov).includes('client-secret-test') && cA.connection.status === 'not_connected', JSON.stringify(ov.setup));
  rec('権限：運用担当者・未ログインは、管理APIを使えない。品質責任者は、閲覧のみ（連携の操作は、拒否）', (await call(BASE, new Jar(), 'GET', '/api/admin/gbp')).status === 401 && (await call(BASE, ql, 'GET', '/api/admin/gbp')).status === 200 && (await call(BASE, ql, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).status === 403 && (await call(BASE, ql, 'POST', '/api/admin/gbp/consent', { client_id: cA.id, version: 'v1', scopes: ['review_read'], evidence: 'x' })).status === 403);
  const c0 = await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id });
  rec('同意がないと、連携を開始できない（DBが強制）', c0.status >= 400 && /consent/.test(c0.json.error || ''), JSON.stringify(c0.json));
  rec('同意を記録できる（統括管理者）', (await call(BASE, adm, 'POST', '/api/admin/gbp/consent', { client_id: cA.id, version: 'v1', scopes: ['review_read', 'reply_post'], evidence: '契約書 No.TEST-9' })).status === 200);
  const c1 = (await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json; const au = new URL(c1.auth_url); mockState.codeChallenge = au.searchParams.get('code_challenge'); const state1 = au.searchParams.get('state');
  rec('連携の開始：認可URL（PKCE・state・最小のスコープ・offline）が返る', c1.status === 'redirect' && au.searchParams.get('code_challenge_method') === 'S256' && au.searchParams.get('scope').endsWith('business.manage') && au.searchParams.get('access_type') === 'offline' && state1.length >= 40 && au.searchParams.get('redirect_uri') === G.GBP_OAUTH_REDIRECT_URI, c1.auth_url);
  rec('stateの平文は、DBに保存されない（ハッシュのみ）', !JSON.stringify((await su.query('select * from gbp_oauth_states')).rows).includes(state1));
  rec('Googleからの戻り先のページが、配信される（認可コードは、ページが、アドレスから外す）', await fetch(BASE + '/oauth/google/callback?code=x&state=y').then(async r => r.status === 200 && /oauth_callback\.js/.test(await r.text())));
  // 正常な連携
  const cb1 = await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: state1 });
  rec('コールバック：認可コードを、トークンに交換（PKCE検証つき）し、連携済みになる', cb1.status === 200 && cb1.json.ok === true && cb1.json.accounts === 1, JSON.stringify(cb1.json));
  const ov2 = (await call(BASE, adm, 'GET', '/api/admin/gbp')).json; const cA2 = ov2.clients.find(c => c.id === cA.id);
  rec('状態：connected。GBPのアカウントのリソース名（ID）が、記録される。メール・名前は、ない', cA2.connection.status === 'connected' && cA2.connection.account_name === 'accounts/100' && !/@/.test(JSON.stringify(cA2.connection)), JSON.stringify(cA2.connection));
  const sec = (await su.query('select * from gbp_secrets where client_id = $1', [cA.id])).rows;
  rec('DB：トークンは、暗号文のみ（平文・アクセストークンが、含まれない）。鍵IDが、記録される', sec.length === 1 && !JSON.stringify(sec).includes('REFRESH-SECRET') && !JSON.stringify(sec).includes('ACCESS-SECRET') && sec[0].key_id === 'kt1' && cipher.decrypt({ ciphertext: sec[0].ciphertext, nonce: sec[0].nonce, key_id: sec[0].key_id }, cA.id) === 'REFRESH-SECRET-xyz');
  rec('DB：他の顧客の暗号文として、復号できない（AAD）', await Promise.resolve().then(() => { try { cipher.decrypt({ ciphertext: sec[0].ciphertext, nonce: sec[0].nonce, key_id: sec[0].key_id }, cB?.id || 'other'); return false; } catch { return true; } }));
  // state の不正
  const cbR = await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: state1 });
  rec('stateの再利用は、拒否される（1回限り）', cbR.status === 400, JSON.stringify(cbR.json));
  const cbW = await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: 'x'.repeat(43) });
  rec('知らないstateは、拒否される', cbW.status === 400);
  rec('品質責任者は、コールバックを実行できない', (await call(BASE, ql, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: state1 })).status === 403);
  rec('失敗の記録（state_invalid）が、残る', (await su.query("select count(*)::int n from gbp_events where kind = 'state_invalid'")).rows[0].n >= 2);
  // 拠点
  const sy = await call(BASE, adm, 'POST', '/api/admin/gbp/sync', { client_id: cA.id });
  rec('拠点の取得：アクセストークンを更新して、2ページ分の拠点（2件）を取り込む', sy.status === 200 && sy.json.locations === 2, JSON.stringify(sy.json));
  const locs = (await call(BASE, adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).locations;
  const l1 = locs.find(l => l.gbp_location === 'locations/1001'), l2 = locs.find(l => l.gbp_location === 'locations/2002');
  rec('拠点：認証済みかは、不明（null）として保存される', locs.length === 2 && locs.every(l => l.verified === null));
  rec('紐付け：同じ顧客の店舗に、紐付けられる', (await call(BASE, adm, 'POST', `/api/admin/gbp/locations/${l1.id}/link`, { store_id: sA.id })).status === 200);
  rec('紐付け：他の顧客の店舗には、紐付けられない', !sB || (await call(BASE, adm, 'POST', `/api/admin/gbp/locations/${l2.id}/link`, { store_id: sB.id })).status >= 400);
  rec('紐付け：1つの店舗に、拠点は、1つだけ', (await call(BASE, adm, 'POST', `/api/admin/gbp/locations/${l2.id}/link`, { store_id: sA.id })).status >= 400);
  rec('紐付け：品質責任者は、紐付けられない', (await call(BASE, ql, 'POST', `/api/admin/gbp/locations/${l2.id}/link`, { store_id: sA2.id })).status === 403);
  // 顧客の分離
  const ovB = (await call(BASE, qlb, 'GET', '/api/admin/gbp')).json;
  rec('顧客の分離：他の顧客の品質責任者は、顧客Aの連携・同意・拠点を、見られない', !JSON.stringify(ovB).includes(cA.id) && !JSON.stringify(ovB).includes('locations/1001'), JSON.stringify(ovB).slice(0, 200));
  // 更新の失敗 → 再認証
  mockState.refreshMode = 'invalid_grant';
  const sy2 = await call(BASE, adm, 'POST', '/api/admin/gbp/sync', { client_id: cA.id });
  const st2 = (await call(BASE, adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).connection;
  rec('Google側で取り消された（invalid_grant）：拠点の取得は、失敗し、「再認証が必要」と案内。状態は、reauth_required', sy2.status === 502 && /再認証/.test(sy2.json.error || '') && st2.status === 'reauth_required' && st2.last_error_kind === 'invalid_grant', JSON.stringify([sy2.json, st2]));
  // 再認証
  mockState.refreshMode = 'ok';
  const c2 = (await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json; const au2 = new URL(c2.auth_url); mockState.codeChallenge = au2.searchParams.get('code_challenge');
  rec('再認証：再度、連携を開始でき、新しいstateになる', c2.status === 'redirect' && au2.searchParams.get('state') !== state1);
  rec('再認証：完了して、connectedに戻る（トークンは、置き換え）', (await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: au2.searchParams.get('state') })).status === 200 && (await su.query('select count(*)::int n from gbp_secrets where client_id = $1', [cA.id])).rows[0].n === 1 && (await call(BASE, adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).connection.status === 'connected');
  rec('連携済みの顧客は、再度、連携を開始できない（先に、解除）', await (async () => { const c3 = (await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })); return c3.status >= 400 && /already connected/.test(c3.json.error || ''); })());
  // 解除
  mockState.revokeOk = false; mockState.revoked = [];
  const d1 = await call(BASE, adm, 'POST', '/api/admin/gbp/disconnect', { client_id: cA.id });
  rec('解除（Googleの失効が失敗）：ローカルのトークンは、削除され、状態は revoke_pending（要確認）', d1.status === 200 && d1.json.status === 'revoke_pending' && mockState.revoked[0] === 'REFRESH-SECRET-xyz' && (await su.query('select count(*)::int n from gbp_secrets where client_id = $1', [cA.id])).rows[0].n === 0, JSON.stringify(d1.json));
  rec('解除：拠点の紐付けが、外れる', (await su.query('select count(*)::int n from gbp_locations where client_id = $1 and store_id is not null', [cA.id])).rows[0].n === 0);
  mockState.revokeOk = true;
  const d2 = await call(BASE, adm, 'POST', '/api/admin/gbp/disconnect', { client_id: cA.id });
  rec('解除（トークンがない状態からの再実行）：disconnected になる', d2.status === 200 && d2.json.status === 'disconnected' && d2.json.revoked === true, JSON.stringify(d2.json));
  rec('解除済みで、拠点の取得は、できない（トークンなし）', (await call(BASE, adm, 'POST', '/api/admin/gbp/sync', { client_id: cA.id })).status >= 400);
  // 失敗の経路
  const c4 = (await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json; mockState.codeChallenge = 'wrong-challenge';
  const f1 = await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { code: 'good-code', state: new URL(c4.auth_url).searchParams.get('state') });
  const st4 = (await call(BASE, adm, 'GET', '/api/admin/gbp')).json.clients.find(c => c.id === cA.id).connection;
  rec('PKCEの検証に失敗（交換が、拒否された）：連携されない（not_connected）・トークンは、残らない・失敗が、記録される', f1.status === 502 && st4.status === 'not_connected' && st4.last_error_kind === 'connect_failed' && (await su.query('select count(*)::int n from gbp_secrets where client_id = $1', [cA.id])).rows[0].n === 0, JSON.stringify([f1.json, st4]));
  const c5 = (await call(BASE, adm, 'POST', '/api/admin/gbp/connect', { client_id: cA.id })).json;
  const f2 = await call(BASE, adm, 'POST', '/api/admin/gbp/callback', { error: 'access_denied', state: new URL(c5.auth_url).searchParams.get('state') });
  rec('Google側で、許可されなかった（access_denied）：連携されず、案内が返る', f2.status === 400 && /許可されなかった/.test(f2.json.error || '') && (await su.query("select count(*)::int n from gbp_events where kind = 'connect_failed' and detail like '%access_denied%'")).rows[0].n === 1);
  // 秘密が出ていない
  const evs = JSON.stringify((await su.query('select kind, detail from gbp_events')).rows);
  const aud = JSON.stringify((await su.query("select action, detail from audit_log where action like 'gbp_%'")).rows);
  rec('秘密の非漏洩：API応答・サーバーのログ・操作の記録・監査ログに、トークン・認可コード・クライアントのシークレットが、含まれない', SECRETS.every(s => !bodies.join('\n').includes(s) && !srv.log.includes(s) && !evs.includes(s) && !aud.includes(s)), SECRETS.filter(s => bodies.join('').includes(s) || srv.log.includes(s) || evs.includes(s) || aud.includes(s)).join(','));
  rec('操作の記録：同意・開始・接続・失敗・再認証・解除が、残る', (await su.query('select count(distinct kind)::int n from gbp_events where client_id = $1', [cA.id])).rows[0].n >= 9);
  // 設定なしのサーバー
  const adm2 = await login(`http://127.0.0.1:${PORT2}`, 'admin');
  const cs = await call(`http://127.0.0.1:${PORT2}`, adm2, 'POST', '/api/admin/gbp/connect', { client_id: cA.id });
  rec('Googleの設定（OAuthクライアント）がないときは、「申請・設定待ち」と返す（取得済みと偽装しない・接続しない）', cs.status === 200 && cs.json.status === 'setup_pending' && /申請・設定待ち/.test(cs.json.message) && !cs.json.auth_url, JSON.stringify(cs.json));
  rec('設定なし：状態の表示でも、configured=false', (await call(`http://127.0.0.1:${PORT2}`, adm2, 'GET', '/api/admin/gbp')).json.setup.configured === false);
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); srv2.p.kill(); mockSrv.close(); await su.end(); }
const ng = results.filter(x => !x).length; console.log(`GBP連携 A1（モック）：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
