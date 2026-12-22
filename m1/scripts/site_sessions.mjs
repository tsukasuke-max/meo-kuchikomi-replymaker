// サイトの、いま、ログイン中の状態と、ログインの操作の履歴を、表示する（FTPS。読み取りのみ。サーバーには、何も、書かない）。
//   使い方：
//     node scripts/site_sessions.mjs               ← ログイン中の状態（ユーザー・ログイン時刻・最後の操作・失効の予定）と、直近のログインの履歴
//     node scripts/site_sessions.mjs --log 100     ← 履歴の表示件数（既定 30）
//     node scripts/site_sessions.mjs --ip          ← 履歴に、接続元（IPアドレス）も、表示する（既定：表示しない）
//     --config <ファイル>（既定：<M1_HOME>/deploy_site.json）
//   ログイン状態の記録には、ユーザー・ログインした時刻・最後に操作した時刻だけが、あります（Cookie のコードは、サーバーに、残っていません）。
//   失効の予定：最後の操作から14日、または、ログインから30日の、早い方。
import fs from 'node:fs';
import path from 'node:path';
import { Writable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';

const argv = process.argv.slice(2);
const opt = (n) => { const i = argv.indexOf('--' + n); return i >= 0 ? argv[i + 1] : null; };
const die = (m) => { console.error(m); process.exit(1); };
const CONFIG = opt('config') || path.join(M1_HOME, 'deploy_site.json');
if (!fs.existsSync(CONFIG)) die(`FTPの設定のファイルが、ありません：${CONFIG}`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
const pw = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';
const DATA = `${cfg.remoteDir.replace(/\/$/, '')}/api/_data`;
const LOGN = Number(opt('log') || 30), SHOW_IP = argv.includes('--ip');
const IDLE = 14 * 86400, MAX = 30 * 86400;
const jst = (sec) => new Date(sec * 1000 + 9 * 3600e3).toISOString().replace('T', ' ').slice(0, 16);
const read = async (c, p) => { const ch = []; await c.downloadTo(new Writable({ write(x, _e, cb) { ch.push(x); cb(); } }), p); return Buffer.concat(ch); };

const c = new Client(60000);
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password: pw, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  const now = Math.floor(Date.now() / 1000);
  console.log(`いま：${jst(now)}（日本時間）\n`);

  // ユーザー
  let users = {}; try { users = JSON.parse((await read(c, `${DATA}/users.json`)).toString('utf8')).users || {}; } catch { /* なし */ }
  // ログイン状態
  let files = []; try { files = (await c.list(`${DATA}/sessions`)).filter(f => f.name.endsWith('.json')); } catch { /* なし */ }
  const live = [], expired = [];
  for (const f of files) {
    try {
      const s = JSON.parse((await read(c, `${DATA}/sessions/${f.name}`)).toString('utf8'));
      const u = users[s.user]; const va = (u && u.valid_after) || 0;
      const until = Math.min(s.created + MAX, s.last + IDLE);
      const valid = !!u && !u.disabled && s.created >= va && until > now;
      (valid ? live : expired).push({ user: s.user, created: s.created, last: s.last, until });
    } catch { /* 読めない記録は、飛ばす */ }
  }
  live.sort((a, b) => b.last - a.last);
  console.log(`■ ログイン中（有効）：${live.length}件`);
  if (!live.length) console.log('  なし');
  for (const s of live) {
    const left = Math.max(0, s.until - now), d = Math.floor(left / 86400), h = Math.floor((left % 86400) / 3600);
    console.log(`  ${s.user.padEnd(12)} ログイン：${jst(s.created)}／最後の操作：${jst(s.last)}／失効の予定：${jst(s.until)}（あと${d}日${h}時間）`);
  }
  const byUser = {}; for (const s of live) byUser[s.user] = (byUser[s.user] || 0) + 1;
  if (live.length) console.log('  端末（ブラウザ）の数：' + Object.entries(byUser).map(([u, n]) => `${u} ${n}`).join('／'));
  if (expired.length) console.log(`  （期限切れ・無効で、まだ片付けられていない記録：${expired.length}件。次のログイン時に、自動で、片付きます）`);

  // 履歴
  let lines = []; try { lines = (await read(c, `${DATA}/auth.log`)).toString('utf8').trim().split('\n').filter(Boolean); } catch { /* なし */ }
  const LABEL = { login: 'ログイン', logout: 'ログアウト', fail_password: '失敗（パスワード違い）', fail_unknown: '失敗（IDなし）', fail_disabled: '失敗（無効なID）', blocked: 'ブロック（失敗が続いた）', change_password: 'パスワード変更', fail_change_password: '失敗（パスワード変更）' };
  const ev = lines.map(l => { const [t, ip, user, e] = l.split('\t'); return { t, ip, user, e }; });
  console.log(`\n■ ログインの履歴（全${ev.length}件のうち、新しい順に${Math.min(LOGN, ev.length)}件）`);
  for (const x of ev.slice(-LOGN).reverse()) console.log(`  ${x.t.slice(0, 16).replace('T', ' ')}  ${(x.user || '-').padEnd(12)} ${LABEL[x.e] || x.e}${SHOW_IP ? '  ' + x.ip : ''}`);
  const cnt = {}; for (const x of ev) cnt[x.e] = (cnt[x.e] || 0) + 1;
  console.log('\n■ 件数（全期間）：' + (Object.entries(cnt).map(([e, n]) => `${LABEL[e] || e} ${n}`).join('／') || 'なし'));
  const fails = ev.filter(x => /^fail_|^blocked$/.test(x.e));
  if (fails.length) console.log(`  失敗・ブロックの、最後の記録：${fails[fails.length - 1].t.slice(0, 16).replace('T', ' ')}（${fails[fails.length - 1].user}）`);
} catch (e) { die('失敗：' + e.message); } finally { c.close(); }
