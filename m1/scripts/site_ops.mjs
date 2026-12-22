// サイトの操作ログを、表示する（FTPS。読み取りのみ。サーバーには、何も、書かない）。
//   誰が・いつ・どの店舗の返信を作ったか（返信の作成・コピー）、店舗の追加・変更・削除、ログイン・ログアウトを、1つの一覧に、まとめる。
//   使い方：
//     node scripts/site_ops.mjs                      ← 新しい順に、50件
//     node scripts/site_ops.mjs --op reply           ← 返信の作成・コピーだけ（--op store：店舗・履歴の操作／--op auth：ログイン／--op all：すべて）
//     node scripts/site_ops.mjs --user miki_meo      ← 人ごと
//     node scripts/site_ops.mjs --store 蓮花          ← 店舗ごと（店名の一部でよい）
//     node scripts/site_ops.mjs --days 7 --limit 200 ← 期間・件数
//     node scripts/site_ops.mjs --asc                ← 古い順
//     node scripts/site_ops.mjs --json               ← JSONで出力
//     node scripts/site_ops.mjs --ip                 ← ログインの行に、接続元（IPアドレス）も表示
//   記録しているのは、日時・ユーザー・操作の種類・店舗名だけ。口コミ・返信・紹介文の本文は、記録していない。操作ログの保管期間は、既定180日（secrets.php の ops_log_days）。
import fs from 'node:fs';
import path from 'node:path';
import { Writable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';
import { parseOps, parseAuth, select, formatLine } from './site_ops_lib.mjs';

const argv = process.argv.slice(2);
const opt = (n) => { const i = argv.indexOf('--' + n); return i >= 0 ? argv[i + 1] : null; };
const flag = (n) => argv.includes('--' + n);
const die = (m) => { console.error(m); process.exit(1); };
const CONFIG = opt('config') || path.join(M1_HOME, 'deploy_site.json');
if (!fs.existsSync(CONFIG)) die(`FTPの設定のファイルが、ありません：${CONFIG}`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
const pw = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';
const DATA = `${cfg.remoteDir.replace(/\/$/, '')}/api/_data`;
const read = async (c, p) => { try { const ch = []; await c.downloadTo(new Writable({ write(x, _e, cb) { ch.push(x); cb(); } }), p); return Buffer.concat(ch).toString('utf8'); } catch { return ''; } };
const c = new Client(60000);
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password: pw, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  const events = [...parseOps(await read(c, `${DATA}/ops.log`)), ...parseAuth(await read(c, `${DATA}/auth.log`))];
  const rows = select(events, { user: opt('user'), store: opt('store'), group: opt('op') || 'all', days: opt('days') ? Number(opt('days')) : null, limit: Number(opt('limit') || 50), asc: flag('asc') });
  if (flag('json')) { console.log(JSON.stringify(rows.map(({ ip, ...e }) => (flag('ip') ? { ...e, ip } : e)), null, 2)); process.exit(0); }
  console.log(`操作ログ：${rows.length}件（全${events.length}件から。${flag('asc') ? '古い' : '新しい'}順）`);
  if (!rows.length) console.log('  該当する記録は、ありません');
  for (const e of rows) console.log('  ' + formatLine(e, { ip: flag('ip') }));
  if (!events.some(e => e.kind === 'ops')) console.log('\n（操作ログ ops.log は、まだ、ありません。返信の作成・店舗の変更・返信のコピーが、行われると、記録が、始まります）');
} catch (e) { die('失敗：' + e.message); } finally { c.close(); }
