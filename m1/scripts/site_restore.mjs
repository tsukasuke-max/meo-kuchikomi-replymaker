// サーバーの自動バックアップ（api/_data/backups/<利用者>/）から、店舗を戻す（FTPS）。
//   使い方：
//     node scripts/site_restore.mjs                                   ← バックアップの一覧（新しい順。日時・店舗の数・店名）。書かない
//     node scripts/site_restore.mjs --file <名前>                     ← そのバックアップの店舗が、いまと、どう違うかを、表示。書かない
//     node scripts/site_restore.mjs --file <名前> --only "店名1,店名2" ← 戻す内容の、確認だけ（書かない）
//     node scripts/site_restore.mjs --file <名前> --only "店名1" --go  ← 実際に、戻す（--all で、バックアップの全店舗）
//     --user <利用者名> ／ --config <ファイル>（site_add_stores.mjs と、同じ）
//   守ること：戻すのは、店舗だけ（履歴・ほかの店舗は、変えない）／書く前に、いまの保存ファイルを、手元（<M1_HOME>/backups）に、バックアップ／書く直前に、もう一度、読んで、変わっていなければ、書く／
//            一時ファイルに、書いて、名前を変えて、置き換える／書いた後に、読み直して、確認。履歴の内容は、表示しない。
import fs from 'node:fs';
import path from 'node:path';
import { Writable, Readable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';
import { parseBackupName, restoreStores, compareStores, MAX_STATE_BYTES } from './site_add_stores_lib.mjs';

const arg = (n) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : null; };
const flag = (n) => process.argv.includes('--' + n);
const die = (m) => { console.error(m); process.exit(1); };
const GO = flag('go'), ALL = flag('all');
const CONFIG = arg('config') || path.join(M1_HOME, 'deploy_site.json');
if (!fs.existsSync(CONFIG)) die(`FTPの設定のファイルが、ありません：${CONFIG}`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
const password = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
if (!password) die('パスワードのファイルが、空です');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';
const BASE = cfg.remoteDir.replace(/\/$/, '');
const DATA_DIR = `${BASE}/api/_data`;
const FILE = arg('file'), ONLY = arg('only');
if (FILE && !/^[0-9]{8}-[0-9]{6}-rev[0-9]+(-[0-9]+)?\.json$/.test(FILE)) die('--file は、一覧に出た名前を、そのまま、指定してください');
if (GO && !FILE) die('--go には、--file が、必要です');
if (GO && !ONLY && !ALL) die('戻す店舗を、--only "店名1,店名2" で、指定してください（バックアップの全店舗を、戻すときは、--all）。誤って、新しい内容を、古い内容で、上書きしないための、確認です');

const readRemote = async (c, p) => { const ch = []; await c.downloadTo(new Writable({ write(x, _e, cb) { ch.push(x); cb(); } }), p); return Buffer.concat(ch); };
const parseState = (buf) => { const j = JSON.parse(buf.toString('utf8').replace(/^\uFEFF/, '')); if (!j || typeof j !== 'object' || !j.state || !Array.isArray(j.state.stores)) throw new Error('保存ファイルの形が、想定と違います'); return j; };

const c = new Client(60000);
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  const states = (await c.list(DATA_DIR)).map(f => f.name).filter(n => /^state-[A-Za-z0-9_.@-]+\.json$/.test(n));
  let sname;
  if (arg('user')) { sname = `state-${arg('user')}.json`; if (!states.includes(sname)) die(`その利用者の保存ファイルが、ありません（ある物：${states.join('、') || 'なし'}）`); }
  else if (states.length === 1) sname = states[0]; else die(states.length ? `保存ファイルが、複数あります（${states.join('、')}）。--user で、指定してください` : '保存ファイルが、ありません');
  const user = sname.replace(/^state-/, '').replace(/\.json$/, '');
  const spath = `${DATA_DIR}/${sname}`, bdir = `${DATA_DIR}/backups/${user}`;
  const buf0 = await readRemote(c, spath); const cur = parseState(buf0);
  let names = []; try { names = (await c.list(bdir)).map(f => f.name).filter(n => parseBackupName(n)).sort().reverse(); } catch { /* ない */ }
  console.log(`保存ファイル：${sname}（rev ${cur.rev}）／いまの店舗：${cur.state.stores.filter(s => !s.trashedAt).length}件（削除した店舗：${cur.state.stores.filter(s => s.trashedAt).length}件）／バックアップ：${names.length}件`);
  if (!names.length) { console.log('バックアップが、まだ、ありません（店舗の内容が、変わる保存のたびに、自動で、作られます）'); process.exit(0); }

  if (!FILE) {
    for (const n of names.slice(0, 40)) {
      const p = parseBackupName(n); let sum = '';
      try { const b = parseState(await readRemote(c, `${bdir}/${n}`)); sum = `店舗${b.state.stores.length}件：${b.state.stores.map(s => (s.name || '（名前なし）') + (s.trashedAt ? '[削除済]' : '')).join('／')}`.slice(0, 150); } catch (e) { sum = '（読めません）'; }
      console.log(`  ${n}   ${p.at}  rev${p.rev}  ${sum}`);
    }
    console.log('\n戻すには：node scripts/site_restore.mjs --file <名前>（違いを確認）→ --only "店名" を付けて確認 → --go を付けて、実行');
    process.exit(0);
  }
  if (!names.includes(FILE)) die(`そのバックアップが、ありません：${FILE}`);
  const bk = parseState(await readRemote(c, `${bdir}/${FILE}`));
  console.log(`\nバックアップ：${FILE}（${parseBackupName(FILE).at}）`);
  console.log('バックアップの店舗と、いまの違い：');
  compareStores(cur.state, bk.state).forEach(x => console.log(`  ${x.state.padEnd(10, '　')} ${x.name}`));
  if (!ONLY && !ALL) { console.log('\n戻す店舗を、--only "店名1,店名2" で、指定してください（確認のみ。書いていません）'); process.exit(0); }

  const r = restoreStores(cur.state, bk.state, ONLY ? ONLY.split(',').map(x => x.trim()).filter(Boolean) : null);
  console.log(`\n戻す店舗（${r.restored.length}件）：${r.restored.map(x => `${x.name}（${x.how}）`).join(' ／ ') || 'なし'}`);
  if (r.skipped.length) console.log(`戻さない（${r.skipped.length}件）：${r.skipped.join(' ／ ')}`);
  if (r.missing.length) console.log(`バックアップに、ない店名（${r.missing.length}件）：${r.missing.join(' ／ ')}`);
  if (!r.restored.length) { console.log('\n戻す店舗が、ありません。終了します'); process.exit(0); }
  const next = { rev: cur.rev + 1, updated_at: new Date(Date.now() + 9 * 3600e3).toISOString().replace(/\.\d+Z$/, '+09:00'), state: r.state };
  const out = Buffer.from(JSON.stringify(next), 'utf8');
  if (out.length > MAX_STATE_BYTES) die(`保存のデータが、大きすぎます（${out.length}バイト）`);
  if (!GO) { console.log('\n（確認のみ。サーバーには、書いていません。書くには --go を付けて、実行）'); process.exit(0); }

  const ldir = path.join(M1_HOME, 'backups'); fs.mkdirSync(ldir, { recursive: true });
  const lfile = path.join(ldir, `${sname.replace(/\.json$/, '')}-before-restore-rev${cur.rev}-${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(lfile, buf0); console.log(`いまの保存ファイルを、手元に、バックアップしました：${lfile}`);
  const again = parseState(await readRemote(c, spath));
  if (again.rev !== cur.rev) die(`読んでから、書くまでの間に、別の端末が、保存しました（rev ${cur.rev} → ${again.rev}）。何も、書かずに、中止します。もう一度、実行してください`);
  const tmp = `${spath}.tmp-${process.pid}`;
  await c.uploadFrom(Readable.from([out]), tmp);
  const sz = await c.size(tmp); if (sz !== out.length) { try { await c.remove(tmp); } catch { /* ignore */ } die(`一時ファイルの大きさが、一致しません。何も、置き換えずに、中止します`); }
  await c.rename(tmp, spath);
  const chk = parseState(await readRemote(c, spath));
  const ok = chk.rev === next.rev && (chk.state.history || []).length === (cur.state.history || []).length && r.restored.every(x => chk.state.stores.some(s => s.name === x.name)) && chk.state.stores.length === cur.state.stores.length + r.restored.filter(x => x.how === '追加').length;
  console.log(ok ? `\n完了：${r.restored.length}店舗を戻しました（rev ${chk.rev}）。ブラウザは、20秒ほどで、自動で、反映します（すぐ見るには、再読み込み）` : `\n【警告】書いた後の確認で、想定と違いました。手元のバックアップから、戻せます：${lfile}`);
  process.exit(ok ? 0 : 2);
} catch (e) { console.error('失敗：' + e.message); process.exit(1); }
finally { c.close(); }
