// サイト自身のログイン・ログアウト（api/auth.php・_lib.php）と、保護されたAPI（state.php・gemini.php）。PHP（php -S）が必要。Geminiは、使わない。架空のユーザーのみ
import { spawn, spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { hashPassword, verifyPassword, checkPassword, addUser, setPassword, setDisabled, logoutAll, removeUser, setWorkspace } from '../scripts/site_users_lib.mjs';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const PORT = 8841, BASE = `http://127.0.0.1:${PORT}`;
if (spawnSync('php', ['-v']).status !== 0) { console.log('php が見つかりません'); process.exit(2); }

// ---- ① 手元の関数 ----
{ const h = hashPassword('correct-horse-9', { iter: 100000 });
  rec('パスワードのハッシュ：正しいパスワードだけが、通る。形式は、pbkdf2-sha256$回数$…。毎回、ソルトが、違う', verifyPassword('correct-horse-9', h) && !verifyPassword('wrong-horse-99', h) && /^pbkdf2-sha256\$100000\$/.test(h) && hashPassword('a', { iter: 100000 }) !== hashPassword('a', { iter: 100000 }));
  rec('パスワードの確認：8文字未満・IDと同じ・同じ文字だけ・長すぎる、は、不可', !!checkPassword('short', 'u') && !!checkPassword('Alice-Alice', 'alice-alice') && !!checkPassword('aaaaaaaaaaaa', 'u') && !!checkPassword('x'.repeat(201), 'u') && checkPassword('long-enough-1', 'u') === '');
  rec('パスワードの長さ：7文字は、不可。8文字は、可（最小は8文字）', !!checkPassword('abcdefg', 'u') && checkPassword('abcdefgh', 'u') === '' && /8文字以上/.test(checkPassword('abcdefg', 'u')));
  const t0 = {}; const u1 = addUser(t0, 'alice', 'H', { now: 5 });
  rec('ユーザー一覧の操作：追加（保存先は、既定でID）・重複は、拒否・元は、変えない', u1.alice.workspace === 'alice' && u1.alice.valid_after === 0 && Object.keys(t0).length === 0 && (() => { try { addUser(u1, 'alice', 'H'); return false; } catch { return true; } })() && (() => { try { addUser(u1, 'a b', 'H'); return false; } catch { return true; } })());
  const u2 = setPassword(u1, 'alice', 'H2', 100), u3 = setDisabled(u2, 'alice', true, 200), u4 = logoutAll(u3, 'alice', 300), u5 = setWorkspace(u4, 'alice', 'shared');
  rec('パスワード変更・無効化・全端末ログアウトで、valid_after が進む（それまでのログイン状態は、無効）。保存先の変更。削除', u2.alice.hash === 'H2' && u2.alice.valid_after === 100 && u3.alice.disabled === true && u3.alice.valid_after === 200 && u4.alice.valid_after === 300 && u5.alice.workspace === 'shared' && !('alice' in removeUser(u5, 'alice'))); }

// ---- ② サーバー ----
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'm1auth-')); fs.cpSync(path.join(M1, 'site'), T, { recursive: true });
const secrets = (o = {}) => fs.writeFileSync(path.join(T, 'api', 'secrets.php'), '<?php return ' + JSON.stringify({ api_key: 'x', ...o }).replace(/^\{/, '[').replace(/\}$/, ']').replace(/"([a-z_0-9]+)":/g, '"$1" =>') + ';');
secrets();
const phpExt = path.join(path.dirname(spawnSync(process.platform === 'win32' ? 'where' : 'which', ['php'], { encoding: 'utf8' }).stdout.split(/\r?\n/)[0] || ''), 'ext');
const phpArgs = fs.existsSync(phpExt) ? ['-d', `extension_dir=${phpExt}`, '-d', 'extension=curl', '-d', 'extension=mbstring', '-d', 'extension=openssl'] : [];
const php = spawn('php', [...phpArgs, '-S', `127.0.0.1:${PORT}`, '-t', T], { stdio: 'ignore' });
for (let i = 0; i < 30; i++) { try { await fetch(BASE + '/index.html'); break; } catch { await wait(200); } }
const DATA = path.join(T, 'api', '_data'); fs.mkdirSync(DATA, { recursive: true });
const PW = 'correct-horse-9';
const writeUsers = (u) => fs.writeFileSync(path.join(DATA, 'users.json'), JSON.stringify({ users: u }));
const H = hashPassword(PW, { iter: 100000 });
let users = addUser(addUser(addUser({}, 'alice', H), 'bob', H), 'carol', H);
writeUsers(users);
const J = { 'Content-Type': 'application/json', 'X-M1': '1' };
const post = (body, cookie, headers = {}) => fetch(BASE + '/api/auth.php', { method: 'POST', headers: { ...J, ...(cookie ? { Cookie: cookie } : {}), ...headers }, body: JSON.stringify(body) });
const getMe = (cookie, headers = {}) => fetch(BASE + '/api/auth.php', { headers: { ...(cookie ? { Cookie: cookie } : {}), ...headers } });
const cookieOf = (res) => { const c = (res.headers.getSetCookie ? res.headers.getSetCookie() : []).filter(x => x.startsWith('m1s=')).pop(); return c ? c.split(';')[0] : ''; };
const login = async (u, p = PW) => { const r = await post({ action: 'login', user: u, password: p }); return { r, cookie: cookieOf(r), j: await r.json() }; };
try {
  const me0 = await getMe(null);
  rec('ログインしていない：GET は、401', me0.status === 401);
  rec('Basic認証のヘッダーだけでは、ログインに、ならない（Authorization は、見ない）', (await getMe(null, { Authorization: 'Basic ' + Buffer.from('alice:' + PW).toString('base64') })).status === 401 && (await fetch(BASE + '/api/state.php', { headers: { Authorization: 'Basic ' + Buffer.from('alice:x').toString('base64') } })).status === 401);
  const a = await login('alice');
  const sc = a.r.headers.getSetCookie().find(x => x.startsWith('m1s=')) || '';
  rec('ログイン成功：200・利用者名。Cookie は、64桁の、推測できないコード。HttpOnly・SameSite=Lax・Path=/・有効期限あり（開発の、localhost では、Secure なし）', a.r.status === 200 && a.j.user === 'alice' && /^m1s=[a-f0-9]{64};/.test(sc) && /HttpOnly/i.test(sc) && /SameSite=Lax/i.test(sc) && /path=\//i.test(sc) && /expires=/i.test(sc), sc);
  const me1 = await getMe(a.cookie);
  rec('ログイン中：GET で、利用者名が、返る', me1.status === 200 && (await me1.json()).user === 'alice');
  const sess = fs.readdirSync(path.join(DATA, 'sessions'));
  const token = a.cookie.split('=')[1];
  rec('サーバーには、コードそのものを、残さない（ファイル名は、SHA-256。中身にも、コードは、ない）', sess.length === 1 && !sess[0].includes(token) && !fs.readFileSync(path.join(DATA, 'sessions', sess[0]), 'utf8').includes(token) && /^[a-f0-9]{64}\.json$/.test(sess[0]));
  secrets({ cookie_secure: true });
  const sc2 = (await login('bob')).r.headers.getSetCookie().find(x => x.startsWith('m1s=')) || '';
  rec('設定 cookie_secure で、Secure が、付く（本番は、https）', /;\s*Secure/i.test(sc2), sc2); secrets();

  const f1 = await login('alice', 'wrong-password-1'), f2 = await login('nobody', 'wrong-password-1'), f3 = await login('alice', '');
  rec('ログイン失敗：401。「IDが、ない」と「パスワードが、違う」で、同じ文言（利用者の有無を、教えない）。Cookie は、設定されない', f1.r.status === 401 && f2.r.status === 401 && f3.r.status === 401 && f1.j.error.message === f2.j.error.message && !f1.cookie && !f2.cookie, JSON.stringify([f1.j, f2.j]));
  rec('不正なID（記号・長すぎる）・パスワードが長すぎる：401（処理せずに、拒否）', (await login('a;b')).r.status === 401 && (await login('x'.repeat(100))).r.status === 401 && (await login('alice', 'p'.repeat(300))).r.status === 401);
  rec('POST は、JSON＋X-M1 ヘッダーが、ないと、拒否（400）／別のサイトからの要求は、403', (await fetch(BASE + '/api/auth.php', { method: 'POST', headers: { 'Content-Type': 'text/plain' }, body: JSON.stringify({ action: 'login', user: 'alice', password: PW }) })).status === 400 && (await post({ action: 'login', user: 'alice', password: PW }, null, { Origin: 'https://evil.example.invalid' })).status === 403);

  // 回数制限
  for (let i = 0; i < 6; i++) await login('carol', 'wrong-password-1');   // 失敗は、すでに、これまでの分を、含む
  const blocked = []; for (let i = 0; i < 4; i++) blocked.push((await login('carol', 'wrong-password-1')).r.status);
  const rightButBlocked = await login('carol');
  rec('失敗が続く（8回）と、その利用者は、429（正しいパスワードでも、しばらく、入れない）。ほかの利用者は、入れる', blocked.includes(429) && rightButBlocked.r.status === 429 && (await login('bob')).r.status === 200, JSON.stringify(blocked));
  rec('429 の文言は、待つ時間を、案内する', /待って/.test((await login('carol')).j.error.message));
  rec('試行の記録（auth.log）：成功・失敗・ブロックが、残る。パスワードは、残らない', (() => { const l = fs.readFileSync(path.join(DATA, 'auth.log'), 'utf8'); return /\tlogin\n/.test(l) && /fail_password/.test(l) && /fail_unknown/.test(l) && /blocked/.test(l) && !l.includes(PW) && !l.includes('wrong-password-1'); })());
  fs.rmSync(path.join(DATA, 'login-rate.json'), { force: true });

  // 保護されたAPI
  const st = (cookie, method = 'GET', body) => fetch(BASE + '/api/state.php', { method, headers: { ...(cookie ? { Cookie: cookie } : {}), ...(method === 'POST' ? J : {}) }, body: body ? JSON.stringify(body) : undefined });
  rec('state.php：ログインなし→401。ログイン後→200', (await st(null)).status === 401 && (await st(a.cookie)).status === 200);
  const gm = (cookie) => fetch(BASE + '/api/gemini.php', { method: 'POST', headers: { ...J, ...(cookie ? { Cookie: cookie } : {}) }, body: JSON.stringify({ task: 'analyze', input: 'x' }) });
  rec('gemini.php：ログインなし→401（Geminiには、つながない）。ログイン後は、認証を、通る（設定のAPIキーが、偽なので、401以外）', (await gm(null)).status === 401 && (await gm(a.cookie)).status !== 401);
  rec('不正な形のコード（短い・記号）の Cookie は、401', (await getMe('m1s=abc')).status === 401 && (await getMe('m1s=' + '../'.repeat(20))).status === 401 && (await getMe('m1s=' + 'a'.repeat(64))).status === 401);

  // 保存先の共有
  users = setWorkspace(users, 'bob', 'alice'); writeUsers(users);
  const ca = (await login('alice')).cookie, cb = (await login('bob')).cookie;
  const put = await st(ca, 'POST', { base_rev: (await (await st(ca)).json()).rev, state: { stores: [{ id: 's1', name: '共有の店' }], history: [], deleted: {}, histDeleted: {} } });
  const seen = await (await st(cb)).json();
  rec('保存先を共有する利用者（bob→alice）は、同じ店舗・履歴が、見える。保存の衝突（rev）も、共有', put.status === 200 && seen.state && seen.state.stores[0].name === '共有の店' && fs.existsSync(path.join(DATA, 'state-alice.json')) && !fs.existsSync(path.join(DATA, 'state-bob.json')));
  const carolSeen = await (await st((await login('carol')).cookie)).json();
  rec('保存先を共有していない利用者（carol）には、見えない', carolSeen.state === null);

  // ログアウト
  const out = await post({ action: 'logout' }, ca);
  rec('ログアウト：200。Cookie は、消される。同じコードで、もう一度アクセスしても、401（サーバー側で、無効）', out.status === 200 && /m1s=;|m1s=deleted|expires=Thu, 01 Jan 1970|Max-Age=0|expires=/i.test((out.headers.getSetCookie().find(x => x.startsWith('m1s=')) || '')) && (await getMe(ca)).status === 401 && (await st(ca)).status === 401);
  rec('ログアウトしても、ほかの端末（別のコード）の、ログインは、続く', (await getMe(cb)).status === 200);

  // 無効化・全端末ログアウト・変更
  const c3 = (await login('bob')).cookie; const c4 = (await login('bob')).cookie;
  users = logoutAll(users, 'bob', Math.floor(Date.now() / 1000) + 1); writeUsers(users);
  rec('valid_after が進むと（全端末ログアウト）、それ以前の、ログイン状態は、すべて、無効', (await getMe(c3)).status === 401 && (await getMe(c4)).status === 401);
  fs.rmSync(path.join(DATA, 'login-rate.json'), { force: true });
  const c5 = await login('bob'); users = setDisabled(users, 'bob', true); writeUsers(users);
  rec('無効化すると、ログイン中でも、すぐ、401。新しく、ログインも、できない', (await getMe(c5.cookie)).status === 401 && (await login('bob')).r.status === 401);
  users = setDisabled(users, 'bob', false); users = setPassword(users, 'bob', H, 0); writeUsers(users);
  rec('有効に戻すと、また、ログインできる', (await login('bob')).r.status === 200);

  // 期限（ログイン状態の記録の時刻を、書き換えて、確かめる）
  const sfile = (cookie) => path.join(DATA, 'sessions', crypto.createHash('sha256').update(cookie.split('=')[1]).digest('hex') + '.json');
  const touchSess = (cookie, fn) => { const p = sfile(cookie); const j = JSON.parse(fs.readFileSync(p, 'utf8')); fn(j); fs.writeFileSync(p, JSON.stringify(j)); };
  const now = () => Math.floor(Date.now() / 1000);
  fs.rmSync(path.join(DATA, 'login-rate.json'), { force: true });
  const e1 = (await login('alice')).cookie; touchSess(e1, j => { j.last = now() - 13 * 86400; j.created = now() - 13 * 86400; });
  const e2 = (await login('alice')).cookie; touchSess(e2, j => { j.last = now() - 15 * 86400; j.created = now() - 15 * 86400; });
  const e3 = (await login('alice')).cookie; touchSess(e3, j => { j.last = now() - 86400; j.created = now() - 31 * 86400; });
  rec('有効期限：操作がなくて13日→有効／15日→失効（14日）。使い続けても、31日→失効（30日）。失効した記録は、消える', (await getMe(e1)).status === 200 && (await getMe(e2)).status === 401 && (await getMe(e3)).status === 401 && !fs.existsSync(sfile(e2)) && !fs.existsSync(sfile(e3)));
  rec('操作すると、最後の操作の時刻が、更新される（1時間以上、たっていれば）', JSON.parse(fs.readFileSync(sfile(e1), 'utf8')).last > now() - 120);

  // パスワードの変更
  const cp = (body, cookie) => post({ action: 'change_password', ...body }, cookie);
  fs.rmSync(path.join(DATA, 'login-rate.json'), { force: true });
  const p1 = (await login('alice')).cookie, p2 = (await login('alice')).cookie;
  rec('パスワード変更：ログインしていないと、401', (await cp({ current: PW, next: 'new-password-77' }, null)).status === 401);
  rec('パスワード変更：現在のパスワードが、違う→401。8文字未満→400。同じ→400。IDと同じ→400', (await cp({ current: 'wrong-wrong-1', next: 'new-password-77' }, p1)).status === 401 && (await cp({ current: PW, next: 'short' }, p1)).status === 400 && (await cp({ current: PW, next: PW }, p1)).status === 400 && (await cp({ current: PW, next: 'alice' }, p1)).status === 400);
  { const r7 = await cp({ current: PW, next: 'abcdefg' }, p1); rec('パスワード変更：7文字は、400（8文字以上にしてください）', r7.status === 400 && /8文字以上/.test((await r7.json()).error.message), r7.status); }
  const ch = await cp({ current: PW, next: 'new-password-77' }, p1); const p1b = cookieOf(ch);
  rec('パスワード変更：成功（200）。この端末は、新しい Cookie で、続く', ch.status === 200 && !!p1b && p1b !== p1 && (await getMe(p1b)).status === 200);
  rec('パスワード変更：ほかの端末（別のコード）は、ログアウトされる。古いコードも、無効', (await getMe(p2)).status === 401 && (await getMe(p1)).status === 401);
  rec('パスワード変更：古いパスワードは、使えない。新しいパスワードで、ログインできる', (await login('alice', PW)).r.status === 401 && (await login('alice', 'new-password-77')).r.status === 200);
  rec('パスワード変更：ファイルには、ハッシュだけ（パスワードは、残らない）', (() => { const t = fs.readFileSync(path.join(DATA, 'users.json'), 'utf8'); return !t.includes('new-password-77') && !t.includes(PW) && /pbkdf2-sha256\$600000\$/.test(t); })());
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { php.kill(); try { fs.rmSync(T, { recursive: true, force: true }); } catch {} }
const ng = results.filter(x => !x).length; console.log(`\nログイン・ログアウト：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
