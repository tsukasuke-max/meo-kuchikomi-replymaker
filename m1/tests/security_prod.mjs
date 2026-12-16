// 公開（本番）モードの安全性：起動の拒否・Hostの検査・ヘッダー・Cookie・ログイン回数の制限（IP）・パスワードの変更（設計：docs/ネット公開_設計案.md）
//   専用のDB（m1_access_test）・ポート 8811。build_db.sh m1_access_test && seed.mjs m1_access_test の後に、実行する（架空データのみ）
import { spawn, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import pg from 'pg';
import { accountsFile, M1_HOME, PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
const DBN = process.env.M1_DB || 'm1_access_test', PORT = 8811, PUB = 'reply.test.invalid';
const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const cwd = new URL('..', import.meta.url).pathname.replace(/^\//, '');
const baseEnv = { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_CODE_KEY_FILE: `${M1_HOME}/code_hmac_test.key`, GBP_SYNC_SCHEDULER: '0', GBP_POST_SCHEDULER: '0' };
for (const k of ['M1_ENV', 'M1_DEV_NOAUTH', 'M1_ALLOW_OPERATOR_LOGIN', 'M1_PUBLIC_HOST', 'M1_TRUST_PROXY']) delete baseEnv[k];
const boot = (extra) => spawnSync(process.execPath, ['server/server.mjs'], { cwd, env: { ...baseEnv, ...extra }, timeout: 8000, encoding: 'utf8' });
// 起動の拒否
const a = boot({ M1_ENV: 'production', M1_PUBLIC_HOST: PUB, M1_DEV_NOAUTH: '1' }), b = boot({ M1_ENV: 'production' }), c = boot({ M1_ENV: 'production', M1_PUBLIC_HOST: PUB, M1_ALLOW_OPERATOR_LOGIN: '1' }), d = boot({ M1_ENV: 'production', M1_PUBLIC_HOST: PUB, M1_HOST: '0.0.0.0' });
rec('本番モード：開発用ログイン（M1_DEV_NOAUTH）が有効なら、起動を拒否する', a.status === 1 && /M1_DEV_NOAUTH/.test(a.stderr), a.stderr);
rec('本番モード：公開のホスト名（M1_PUBLIC_HOST）がなければ、起動を拒否する', b.status === 1 && /M1_PUBLIC_HOST/.test(b.stderr), b.stderr);
rec('本番モード：運用担当者のID・パスワードのログインが有効なら、起動を拒否する', c.status === 1, c.stderr);
rec('本番モード：全アドレスでの待ち受け（0.0.0.0）は、明示の許可がなければ、拒否する', d.status === 1 && /127\.0\.0\.1/.test(d.stderr), d.stderr);

const srv = { log: '' };
async function startSrv() { srv.log = ''; srv.p = spawn(process.execPath, ['server/server.mjs'], { cwd, env: { ...baseEnv, M1_ENV: 'production', M1_PUBLIC_HOST: PUB, M1_TRUST_PROXY: '1' } }); srv.p.stdout.on('data', x => srv.log += x); srv.p.stderr.on('data', x => srv.log += x); for (let i = 0; i < 40 && !srv.log.includes('http://'); i++) await wait(200); }
async function stopSrv() { const p = srv.p; await new Promise(r => { p.once('exit', r); p.kill(); }); }
await startSrv();
function req(method, path, { host = PUB, headers = {}, body, cookie, ip = '10.0.0.1' } = {}) {
  return new Promise((resolve, reject) => {
    const h = { Host: host, 'X-Forwarded-For': ip, 'X-M1': '1', ...headers }; if (cookie) h.Cookie = cookie; let data; if (body) { data = JSON.stringify(body); h['Content-Type'] = 'application/json'; h['Content-Length'] = Buffer.byteLength(data); }
    const r = http.request({ host: '127.0.0.1', port: PORT, method, path, headers: h }, (res) => { let t = ''; res.on('data', x => t += x); res.on('end', () => { let j; try { j = JSON.parse(t); } catch { j = t; } resolve({ status: res.statusCode, headers: res.headers, json: j }); }); });
    r.on('error', reject); if (data) r.write(data); r.end();
  });
}
const login = (name, pass, ip) => req('POST', '/api/login', { body: { login: name, password: pass }, ip });
const ck = (r) => (r.headers['set-cookie'] || []).map(x => x.split(';')[0]).join('; ');
try {
  const hz = await req('GET', '/healthz');
  rec('稼働の確認（/healthz）：公開のホスト名で、200。内部の情報は、返さない', hz.status === 200 && JSON.stringify(hz.json) === '{"ok":true}', JSON.stringify(hz));
  rec('Host の検査：公開のホスト名以外（127.0.0.1・別のホスト）は、拒否する（DNSリバインディングの防止）', (await req('GET', '/healthz', { host: `127.0.0.1:${PORT}` })).status === 403 && (await req('GET', '/healthz', { host: 'evil.example.invalid' })).status === 403);
  rec('Origin の検査：別のサイトからの POST は、拒否する', (await req('POST', '/api/login', { headers: { Origin: 'https://evil.example.invalid' }, body: { login: 'ql1', password: PW.ql1 } })).status === 403);
  const idx = await req('GET', '/');
  const H = idx.headers;
  rec('セキュリティヘッダー：CSP（外部の読み込み・インラインスクリプトの禁止）・X-Frame-Options・HSTS・nosniff・Referrer-Policy', /script-src 'self'/.test(H['content-security-policy'] || '') && /frame-ancestors 'none'/.test(H['content-security-policy'] || '') && H['x-frame-options'] === 'DENY' && /max-age=\d+/.test(H['strict-transport-security'] || '') && H['x-content-type-options'] === 'nosniff' && H['referrer-policy'] === 'no-referrer', JSON.stringify(H));
  rec('開発用のログイン（/api/dev-login）は、使えない', (await req('POST', '/api/dev-login', { body: { login: 'admin' } })).status === 404);
  const ok1 = await login('ql2', PW.ql2, '10.0.0.2');
  const sc = (ok1.headers['set-cookie'] || []).join(';');
  rec('ログイン：Cookie に HttpOnly・Secure・SameSite=Strict', ok1.status === 200 && /HttpOnly/.test(sc) && /Secure/.test(sc) && /SameSite=Strict/.test(sc), sc);
  // IPごとの回数の制限（ログイン名を変えても、同じIPからの失敗は、数える。先頭に、偽のIPを足しても、無効）
  let blocked = 0; for (let i = 0; i < 25; i++) { const r = await login('nouser' + i, 'x' + i, `${i}.1.1.1, 10.9.9.9`); if (r.status === 429) blocked++; }
  rec('IPごとのログイン失敗の制限：同じIP（プロキシが追加した末尾）からの失敗が、一定数を超えると、429。先頭に、偽のIPを足しても、逃れられない', blocked >= 4, 'blocked=' + blocked);
  rec('制限されたIPからは、正しいパスワードでも、一時的に、ログインできない。別のIPは、影響を受けない', (await login('ql1', PW.ql1, '1.1.1.1, 10.9.9.9')).status === 429 && (await login('ql1', PW.ql1, '10.0.0.3')).status === 200);
  // パスワードの変更
  const s1 = await login('ql2', PW.ql2, '10.0.0.4'), s2 = await login('ql2', PW.ql2, '10.0.0.5');
  const c1 = ck(s1), c2 = ck(s2);
  const chg = (cur, nxt, cookie = c1) => req('POST', '/api/account/password', { cookie, body: { current: cur, next: nxt } });
  rec('パスワードの変更：現在のパスワードが違うと、拒否する', (await chg('wrong-password-xx', 'Tomato-Garden-2027-ok')).status === 401);
  rec('パスワードの変更：短い（12文字未満）・ログイン名を含む・同じ文字の繰り返し・現在と同じ、は、拒否する', (await chg(PW.ql2, 'Short1!')).status === 400 && (await chg(PW.ql2, 'xxql2xxxxxxxxxx-Ab9')).status === 400 && (await chg(PW.ql2, 'aaaaaaaaaaaaaaaa')).status === 400 && (await chg(PW.ql2, PW.ql2)).status === 400);
  rec('パスワードの変更：ログインしていないと、拒否する', (await req('POST', '/api/account/password', { body: { current: PW.ql2, next: 'Tomato-Garden-2027-ok' } })).status === 401);
  const NEW = 'Tomato-Garden-2027-ok';
  const done = await chg(PW.ql2, NEW);
  rec('パスワードの変更：正しい現在のパスワードと、方針に合う新しいパスワードで、成功する', done.status === 200, JSON.stringify(done));
  rec('変更後：他の端末（別のセッション）のログインは、無効になる。変更した端末は、続けて使える', (await req('GET', '/api/me', { cookie: c2 })).status === 401 && (await req('GET', '/api/me', { cookie: c1 })).status === 200);
  rec('変更後：古いパスワードでは、ログインできない。新しいパスワードで、ログインできる', (await login('ql2', PW.ql2, '10.0.0.6')).status === 401 && (await login('ql2', NEW, '10.0.0.7')).status === 200);
  const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBN }); await su.connect();
  const au = (await su.query("select detail::text d from audit_log where action = 'password_changed' order by id desc limit 1")).rows[0];
  const ch = (await su.query("select hash from m1_login where login_name = 'ql2'")).rows[0].hash;
  rec('パスワードの変更は、監査ログに記録される。パスワード・ハッシュ・塩は、記録しない', !!au && !au.d.includes(ch) && !au.d.includes(NEW) && !au.d.includes('salt'), au && au.d);
  // ---- セッションのDB保存 ----
  const sx = await login('ql2', NEW, '10.0.1.1'), cx = ck(sx), tokx = cx.split('=')[1];
  const cnt = async (sql, p = []) => (await su.query(sql, p)).rows[0].n;
  rec('セッション：DBに保存される。保存されるのは、トークンのハッシュのみ（トークンの平文は、保存しない）', await cnt('select count(*)::int n from m1_sessions where token_hash = $1', [tokx]) === 0 && await cnt("select count(*)::int n from m1_sessions where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')", [tokx]) === 1);
  await stopSrv(); await startSrv();
  rec('サーバーを再起動しても、ログインは、維持される（セッションが、DBにある）', (await req('GET', '/api/me', { cookie: cx })).status === 200);
  await su.query("update m1_sessions set expires_at = now() - interval '1 minute' where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')", [tokx]);
  rec('期限切れのセッションは、使えない', (await req('GET', '/api/me', { cookie: cx })).status === 401);
  rec('期限切れのセッションは、定期処理（m1_session_purge）で、削除される', await cnt('select m1_session_purge() as n') >= 1 && await cnt("select count(*)::int n from m1_sessions where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')", [tokx]) === 0);
  const sy = await login('ql2', NEW, '10.0.1.2'), cy = ck(sy), toky = cy.split('=')[1];
  await req('POST', '/api/logout', { cookie: cy });
  rec('ログアウトで、セッションが、DBから、削除され、そのトークンは、使えなくなる', (await req('GET', '/api/me', { cookie: cy })).status === 401 && await cnt("select count(*)::int n from m1_sessions where token_hash = encode(sha256(convert_to($1, 'UTF8')), 'hex')", [toky]) === 0);
  rec('利用者ロール（authenticated・anon）は、セッションの表を、読めない・関数を、呼べない', await (async () => { const r = await su.query("select has_table_privilege('authenticated', 'm1_sessions', 'select') a, has_table_privilege('anon', 'm1_sessions', 'select') b, has_function_privilege('authenticated', 'm1_session_get(text)', 'execute') c, has_function_privilege('authenticated', 'm1_session_create(text, uuid, text, uuid, jsonb, int)', 'execute') d").catch(() => null); return !!r && !r.rows[0].a && !r.rows[0].b && !r.rows[0].c && !r.rows[0].d; })());
  await su.end();
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { srv.p.kill(); }
const ng = results.filter(x => !x).length; console.log(`公開モードの安全性：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
