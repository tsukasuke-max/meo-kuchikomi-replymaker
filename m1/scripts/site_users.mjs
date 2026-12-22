// サイトのユーザー（サーバーの api/_data/users.json）を、手元から、管理する（FTPS）。パスワードは、手元の端末で、画面に出ないように、入力する（チャットには、書かない）。
//   使い方：
//     node scripts/site_users.mjs list                              ← ユーザーの一覧（ID・保存先・無効かどうか）。パスワード・ハッシュは、表示しない
//     node scripts/site_users.mjs add <ID> [--workspace <保存先>]    ← ユーザーを追加（パスワードを、2回、入力）。保存先を、省略すると、IDと同じ。
//                                                                      既存の店舗データを、使うときは、その保存先（例：Basic認証時代のID）を、指定する
//     node scripts/site_users.mjs passwd <ID>                       ← パスワードの再設定（パスワードを忘れたとき）。その利用者の、ログイン状態は、すべて、無効
//     node scripts/site_users.mjs disable <ID> / enable <ID>        ← 無効にする（すぐ、ログアウト・ログイン不可）／有効に戻す
//     node scripts/site_users.mjs logout-all <ID>                   ← その利用者の、すべての端末を、ログアウト
//     node scripts/site_users.mjs workspace <ID> <保存先>            ← 保存先（店舗データの、置き場）を、変える
//     node scripts/site_users.mjs remove <ID> --yes                 ← ユーザーを、削除（店舗データは、残る）
//     共通：--config <ファイル>（既定：<M1_HOME>/deploy_site.json）／--password-file <ファイル>（自動実行用。1行目が、パスワード。普段は、使わない）
//   守ること：書く前に、いまの users.json を、手元（<M1_HOME>/backups。ハッシュを含むので、Gitに入れない）に、バックアップ／書く直前に、もう一度、読んで、変わっていなければ、書く／
//            一時ファイルに、書いて、名前を変えて、置き換える／パスワードは、画面・記録に、出さない。ハッシュ（PBKDF2）にして、送る。
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { Writable, Readable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';
import { hashPassword, checkPassword, validId, addUser, setPassword, setDisabled, logoutAll, removeUser, setWorkspace } from './site_users_lib.mjs';

const argv = process.argv.slice(2);
const opt = (n) => { const i = argv.indexOf('--' + n); return i >= 0 ? argv[i + 1] : null; };
const pos = argv.filter((a, i) => !a.startsWith('--') && !(i > 0 && /^--(config|workspace|password-file)$/.test(argv[i - 1])));
const [cmd, id, arg2] = pos;
const die = (m) => { console.error(m); process.exit(1); };
const CMDS = ['list', 'add', 'passwd', 'disable', 'enable', 'logout-all', 'workspace', 'remove'];
if (!CMDS.includes(cmd)) die('使い方：node scripts/site_users.mjs <list|add|passwd|disable|enable|logout-all|workspace|remove> [ID] …（先頭の説明を、見てください）');
if (cmd !== 'list' && !id) die('ID を、指定してください');
if (id && !validId(id)) die('IDには、英数字と _ . @ - だけが、使えます（60字まで）');

const CONFIG = opt('config') || path.join(M1_HOME, 'deploy_site.json');
if (!fs.existsSync(CONFIG)) die(`FTPの設定のファイルが、ありません：${CONFIG}`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
const ftpPassword = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
if (!ftpPassword) die('FTPのパスワードのファイルが、空です');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';
const BASE = cfg.remoteDir.replace(/\/$/, '');
const DATA_DIR = `${BASE}/api/_data`, USERS = `${DATA_DIR}/users.json`;

// パスワードの入力（画面に、出さない）
function askHidden(prompt) {
  return new Promise((resolve, reject) => {
    if (!process.stdin.isTTY) return reject(new Error('パスワードの入力には、端末（PowerShell など）が、必要です（自動実行では、--password-file）'));
    process.stdout.write(prompt);
    const stdin = process.stdin; stdin.setRawMode(true); stdin.resume(); stdin.setEncoding('utf8');
    let buf = '';
    const done = (fn, v) => { stdin.setRawMode(false); stdin.pause(); stdin.removeListener('data', onData); process.stdout.write('\n'); fn(v); };
    const onData = (chunk) => {
      for (const c of chunk) {
        if (c === '\r' || c === '\n') return done(resolve, buf);
        if (c === '\u0003') { stdin.setRawMode(false); process.stdout.write('\n中止しました\n'); process.exit(130); }
        if (c === '\u007f' || c === '\b') buf = [...buf].slice(0, -1).join(''); else if (c >= ' ') buf += c;
      }
    };
    stdin.on('data', onData);
  });
}
async function readNewPassword(userId) {
  const pf = opt('password-file');
  if (pf) { const p = fs.readFileSync(pf, 'utf8').split(/\r?\n/)[0]; const m = checkPassword(p, userId); if (m) die(m); return p; }
  const p1 = await askHidden(`${userId} の、新しいパスワード（10文字以上。画面には、出ません）：`);
  const m = checkPassword(p1, userId); if (m) die(m);
  const p2 = await askHidden('もう一度、入力してください：');
  if (p1 !== p2) die('2回の入力が、一致しません。何も、変更していません');
  return p1;
}

const readRemote = async (c, p) => { const ch = []; await c.downloadTo(new Writable({ write(x, _e, cb) { ch.push(x); cb(); } }), p); return Buffer.concat(ch); };
const c = new Client(60000);
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password: ftpPassword, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  let raw = null;
  try { raw = await readRemote(c, USERS); } catch { raw = null; }   // まだ、ないとき
  const parse = (b) => { if (b === null) return {}; const j = JSON.parse(b.toString('utf8').replace(/^\uFEFF/, '')); return (j && j.users && typeof j.users === 'object' && !Array.isArray(j.users)) ? j.users : {}; };
  const users = parse(raw);

  if (cmd === 'list') {
    const ids = Object.keys(users);
    console.log(ids.length ? `ユーザー（${ids.length}件）：` : 'ユーザーは、まだ、いません（add で、追加）');
    for (const k of ids) { const u = users[k]; console.log(`  ${k.padEnd(20)} 保存先：${(u.workspace || k).padEnd(16)} ${u.disabled ? '【無効】' : '有効'}  作成：${u.created ? new Date(u.created * 1000).toISOString().slice(0, 10) : '-'}`); }
    process.exit(0);
  }

  let next, message;
  if (cmd === 'add') {
    const ws = opt('workspace') || undefined;
    if (users[id]) die(`そのIDは、すでにあります：${id}（パスワードを変えるには passwd）`);
    const pw = await readNewPassword(id);
    next = addUser(users, id, hashPassword(pw), { workspace: ws }); message = `追加しました：${id}（保存先：${ws || id}）`;
  } else if (cmd === 'passwd') {
    if (!users[id]) die(`そのIDは、ありません：${id}`);
    const pw = await readNewPassword(id);
    next = setPassword(users, id, hashPassword(pw)); message = `パスワードを、変更しました：${id}（その利用者の、ログイン状態は、すべて、無効になりました）`;
  } else if (cmd === 'disable') { next = setDisabled(users, id, true); message = `無効にしました：${id}（ログイン中の端末も、すぐ、ログアウトされます）`; }
  else if (cmd === 'enable') { next = setDisabled(users, id, false); message = `有効に戻しました：${id}`; }
  else if (cmd === 'logout-all') { next = logoutAll(users, id); message = `すべての端末を、ログアウトしました：${id}`; }
  else if (cmd === 'workspace') { if (!arg2) die('保存先を、指定してください'); next = setWorkspace(users, id, arg2); message = `保存先を、変更しました：${id} → ${arg2}`; }
  else if (cmd === 'remove') { if (!argv.includes('--yes')) die('削除するには、--yes を、付けてください（店舗データは、残ります）'); next = removeUser(users, id); message = `削除しました：${id}`; }

  // バックアップ（手元）→ 直前の再確認 → 一時ファイル → 置き換え → 確認
  const bdir = path.join(M1_HOME, 'backups'); fs.mkdirSync(bdir, { recursive: true });
  if (raw !== null) fs.writeFileSync(path.join(bdir, `users-${new Date().toISOString().replace(/[:.]/g, '-')}.json`), raw, { mode: 0o600 });
  let again = null; try { again = await readRemote(c, USERS); } catch { again = null; }
  const h = (b) => (b === null ? 'none' : crypto.createHash('sha256').update(b).digest('hex'));
  if (h(again) !== h(raw)) die('読んでから、書くまでの間に、ユーザーの情報が、変わりました（別の操作が、ありました）。何も、書かずに、中止します。もう一度、実行してください');
  const out = Buffer.from(JSON.stringify({ users: next }, null, 2), 'utf8');
  await c.ensureDir(DATA_DIR); await c.cd('/');
  const tmp = `${USERS}.tmp-${process.pid}`;
  await c.uploadFrom(Readable.from([out]), tmp);
  if ((await c.size(tmp)) !== out.length) { try { await c.remove(tmp); } catch { /* ignore */ } die('一時ファイルの大きさが、一致しません。何も、置き換えずに、中止します'); }
  try { await c.send(`SITE CHMOD 600 ${tmp}`); } catch { /* サーバーによっては、使えない */ }
  await c.rename(tmp, USERS);
  const chk = parse(await readRemote(c, USERS));
  const ok = JSON.stringify(chk) === JSON.stringify(next);
  console.log(ok ? message : '【警告】書いた後の確認で、想定と違いました。手元のバックアップから、戻してください');
  process.exit(ok ? 0 : 2);
} catch (e) { console.error('失敗：' + e.message); process.exit(1); }
finally { c.close(); }
