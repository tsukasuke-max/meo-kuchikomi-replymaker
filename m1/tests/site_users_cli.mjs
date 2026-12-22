// サイトのユーザー管理（scripts/site_users.mjs）の試験。ローカルの、試験用FTPサーバー（ftp-srv）に対して実行する。実際のXserverには、接続しない。架空のユーザー・パスワードのみ
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { FtpSrv } from 'ftp-srv';
import { verifyPassword } from '../scripts/site_users_lib.mjs';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const FTPPW = 'S3cret-Ftp-Pass-5521', USER = 'deployer', PORT = 2131;
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'm1users-')), ROOT = path.join(T, 'ftproot'), HOME = path.join(T, 'home'), CFG = path.join(T, 'deploy.json'), PWF = path.join(T, 'ftp.txt');
const REMOTE = '/poncha/public_html/sub'; fs.mkdirSync(path.join(ROOT, REMOTE), { recursive: true }); fs.mkdirSync(HOME, { recursive: true });
fs.writeFileSync(path.join(ROOT, '/poncha/public_html/other-site.txt'), 'メインサイト（触れてはいけない）');
fs.writeFileSync(PWF, FTPPW + '\n'); fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE }));
const srv = new FtpSrv({ url: `ftp://127.0.0.1:${PORT}`, anonymous: false, pasv_url: '127.0.0.1', pasv_min: 2180, pasv_max: 2200, log: { trace() {}, debug() {}, info() {}, warn() {}, error() {}, fatal() {}, child() { return this; } } });
srv.on('login', ({ username, password }, resolve, reject) => { if (username === USER && password === FTPPW) resolve({ root: ROOT }); else reject(new Error('bad login')); });
await srv.listen();
const run = (args, pw) => new Promise((resolve) => {
  const extra = []; let pf = null;
  if (pw !== undefined) { pf = path.join(T, 'newpw-' + Math.random().toString(36).slice(2) + '.txt'); fs.writeFileSync(pf, pw + '\n'); extra.push('--password-file', pf); }
  const p = spawn(process.execPath, [path.join(M1, 'scripts/site_users.mjs'), ...args, '--config', CFG, ...extra], { env: { ...process.env, M1_HOME: HOME, M1_DEPLOY_INSECURE_FOR_TEST: '1' } });
  let out = ''; p.stdout.on('data', d => out += d); p.stderr.on('data', d => out += d); p.on('close', code => resolve({ code, out }));
});
const UF = path.join(ROOT, REMOTE, 'api/_data/users.json');
const users = () => fs.existsSync(UF) ? JSON.parse(fs.readFileSync(UF, 'utf8')).users : null;
const PWA = 'alice-password-77', PWB = 'bob-password-88', PWN = 'alice-new-password-99';
try {
  const l0 = await run(['list']);
  rec('ユーザーが、まだ、いないとき：list は、その旨を表示（エラーにしない）。何も、作らない', l0.code === 0 && /まだ、いません/.test(l0.out) && users() === null, l0.out);
  const a = await run(['add', 'alice'], PWA);
  const u = users();
  rec('add：ユーザーが、できる。パスワードは、ハッシュ（PBKDF2）で保存。平文は、残らない。保存先は、IDと同じ。有効。ログイン状態の基準（valid_after）は、0', a.code === 0 && u && u.alice && verifyPassword(PWA, u.alice.hash) && !verifyPassword('wrong-password-1', u.alice.hash) && !fs.readFileSync(UF, 'utf8').includes(PWA) && u.alice.workspace === 'alice' && u.alice.disabled === false && u.alice.valid_after === 0, a.out);
  rec('画面の出力に、パスワード・ハッシュは、出ない', !a.out.includes(PWA) && !a.out.includes(u.alice.hash) && !a.out.includes(FTPPW));
  const dup = await run(['add', 'alice'], 'another-password-11'); const hashBefore = users().alice.hash;
  rec('すでにあるIDの add は、拒否。変更なし', dup.code !== 0 && /すでにあります/.test(dup.out) && users().alice.hash === hashBefore);
  const weak = await run(['add', 'carol'], 'short');
  rec('弱いパスワード（10文字未満）は、拒否。何も、書かない', weak.code !== 0 && /10文字以上/.test(weak.out) && !users().carol);
  const b = await run(['add', 'bob', '--workspace', 'alice'], PWB);
  rec('add --workspace：保存先を、共有できる（既存の店舗データを、使う）', b.code === 0 && users().bob.workspace === 'alice' && verifyPassword(PWB, users().bob.hash));
  const bad = await run(['add', 'a b'], PWA);
  rec('不正なID（空白・記号）は、拒否', bad.code !== 0 && !users()['a b']);
  const ls = await run(['list']);
  rec('list：ID・保存先・有効／無効を、表示。ハッシュは、出さない', ls.code === 0 && /alice/.test(ls.out) && /bob/.test(ls.out) && /保存先：alice/.test(ls.out) && !ls.out.includes(users().alice.hash));
  const pw = await run(['passwd', 'alice'], PWN); const u2 = users();
  rec('passwd：パスワードが、変わる。古いものは、通らない。valid_after が、進む（いままでの、ログイン状態は、無効）。ほかの利用者は、変わらない', pw.code === 0 && verifyPassword(PWN, u2.alice.hash) && !verifyPassword(PWA, u2.alice.hash) && u2.alice.valid_after > 0 && verifyPassword(PWB, u2.bob.hash) && u2.bob.valid_after === 0, pw.out);
  const bk = fs.readdirSync(path.join(HOME, 'backups')).filter(f => f.startsWith('users-'));
  rec("書く前に、元の users.json が、手元（M1_HOME/backups）に、バックアップされる（最初の追加は、元がないので、なし。bob の追加・alice の変更で、2件）", bk.length === 2, JSON.stringify(bk));
  const dis = await run(['disable', 'bob']); const en = users();
  rec('disable：無効になる。valid_after が進む（ログイン中でも、すぐ、ログアウト）', dis.code === 0 && en.bob.disabled === true && en.bob.valid_after > 0);
  const ena = await run(['enable', 'bob']);
  rec('enable：有効に戻る（valid_after は、そのまま）', ena.code === 0 && users().bob.disabled === false);
  const lo = await run(['logout-all', 'alice']); const va = users().alice.valid_after;
  rec('logout-all：valid_after が、進む', lo.code === 0 && va >= u2.alice.valid_after);
  const ws = await run(['workspace', 'bob', 'bob']);
  rec('workspace：保存先を、変える', ws.code === 0 && users().bob.workspace === 'bob');
  const noyes = await run(['remove', 'bob']);
  rec('remove は、--yes がないと、拒否', noyes.code !== 0 && !!users().bob);
  const rm = await run(['remove', 'bob', '--yes']);
  rec('remove --yes：削除（ほかは、そのまま）', rm.code === 0 && !users().bob && !!users().alice);
  const nf = await run(['passwd', 'nobody'], PWN);
  rec('存在しないIDの、passwd・disable は、エラー（何も、書かない）', nf.code !== 0 && /ありません/.test(nf.out) && (await run(['disable', 'nobody'])).code !== 0);
  rec('サーバーの、ほかのファイル（同じ階層の、別のサイト）には、触れない', fs.readFileSync(path.join(ROOT, '/poncha/public_html/other-site.txt'), 'utf8') === 'メインサイト（触れてはいけない）' && !fs.readdirSync(path.join(ROOT, REMOTE, 'api/_data')).some(f => f.includes('.tmp-')));
  rec('どの出力にも、FTPのパスワード・利用者のパスワードは、出ない', ![l0, a, dup, weak, b, ls, pw, dis, ena, lo, ws, rm, nf].some(r => [PWA, PWB, PWN, FTPPW].some(p => r.out.includes(p))));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { await srv.close(); try { fs.rmSync(T, { recursive: true, force: true }); } catch {} }
const ok = results.filter(Boolean).length; console.log(`\nユーザー管理：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
