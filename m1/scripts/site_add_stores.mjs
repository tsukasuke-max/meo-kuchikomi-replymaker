// サイトの保存ファイル（サーバー上の api/_data/state-<利用者>.json）に、新しい店舗を足す（FTPS）。
//   使い方：
//     node scripts/site_add_stores.mjs              ← 確認だけ（読み取りのみ。サーバーに、書かない）
//     node scripts/site_add_stores.mjs --go         ← 足して、書き戻す（書き戻す前に、元のファイルを、手元に、バックアップ）
//     --update-keywords     すでにある店舗の、キーワード（地域・MEO）だけを、ファイルの内容に、更新する（紹介文など、ほかは、変えない。店舗の追加は、しない）
//     --stores <ファイル>   追加する店舗のJSON（既定：<M1_HOME>/stores_to_add.json。リポジトリの外に、置く。お客様の情報を、Gitに入れない）
//     --user <利用者名>     保存ファイルの利用者名（保存ファイルが、1つだけなら、省略できる）
//     --config <ファイル>   FTPの設定（既定：<M1_HOME>/deploy_site.json。deploy_site.mjs と、同じ）
//   守ること：既存の店舗・履歴は、変えない／同じ店名は、追加しない／書き込む直前に、もう一度、読んで、変わっていないことを、確認（変わっていたら、中止）／
//            一時ファイルに、書いてから、名前を変えて、置き換える／書いた後に、読み直して、確認。履歴の内容は、表示しない。
import fs from 'node:fs';
import path from 'node:path';
import { Writable, Readable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';
import { validate, mergeStores, updateKeywords, MAX_STATE_BYTES } from './site_add_stores_lib.mjs';

const arg = (n) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : null; };
const GO = process.argv.includes('--go');
const UPD = process.argv.includes('--update-keywords');   // 既存の店舗の、キーワードだけを、更新（ほかは、変えない）
const die = (m) => { console.error(m); process.exit(1); };
const STORES = arg('stores') || path.join(M1_HOME, 'stores_to_add.json');
const CONFIG = arg('config') || path.join(M1_HOME, 'deploy_site.json');

if (!fs.existsSync(STORES)) die(`追加する店舗のファイルが、ありません：${STORES}`);
let list; try { list = JSON.parse(fs.readFileSync(STORES, 'utf8').replace(/^\uFEFF/, '')); } catch (e) { die(`店舗のファイルが、JSONとして、読めません：${e.message}`); }
const errs = validate(list);
if (errs.length) { console.error('店舗のファイルに、問題があります：'); errs.forEach(e => console.error('  ・' + e)); process.exit(1); }

if (!fs.existsSync(CONFIG)) die(`FTPの設定のファイルが、ありません：${CONFIG}`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
const chrooted = cfg.chrooted === true && cfg.remoteDir === '/';
const password = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
if (!password) die('パスワードのファイルが、空です');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';   // 試験用（ローカルの、試験サーバーのみ）
const BASE = cfg.remoteDir.replace(/\/$/, '');
const DATA_DIR = `${BASE}/api/_data`;

const readRemote = async (c, p) => {
  const chunks = [];
  await c.downloadTo(new Writable({ write(ch, _e, cb) { chunks.push(ch); cb(); } }), p);
  return Buffer.concat(chunks);
};
const parseState = (buf) => { const j = JSON.parse(buf.toString('utf8').replace(/^\uFEFF/, '')); if (!j || typeof j !== 'object' || !j.state || !Array.isArray(j.state.stores)) throw new Error('保存ファイルの形が、想定と違います'); return j; };

const c = new Client(60000);
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  console.log('接続しました（' + (insecure ? '試験用：暗号化なし' : '暗号化：FTPS') + '）');
  const files = (await c.list(DATA_DIR || '/')).map(f => f.name).filter(n => /^state-[A-Za-z0-9_.@-]+\.json$/.test(n));
  let name;
  if (arg('user')) { name = `state-${arg('user')}.json`; if (!files.includes(name)) die(`その利用者の保存ファイルが、ありません：${name}（ある物：${files.join('、') || 'なし'}）`); }
  else if (files.length === 1) name = files[0];
  else die(files.length ? `保存ファイルが、複数あります（${files.join('、')}）。--user で、利用者名を、指定してください` : '保存ファイルが、ありません（まだ、1度も、保存されていません）');
  const path0 = `${DATA_DIR}/${name}`;
  const buf0 = await readRemote(c, path0);
  const cur = parseState(buf0);
  const r = UPD ? updateKeywords(cur.state, list) : mergeStores(cur.state, list);
  const changed = UPD ? r.updated : r.added;
  console.log(`\n保存ファイル：${name}（rev ${cur.rev}）`);
  console.log(`いまの店舗（${cur.state.stores.length}件）：${cur.state.stores.map(s => s.name || '（名前なし）').join(' ／ ') || 'なし'}／履歴：${(cur.state.history || []).length}件`);
  if (UPD) {
    console.log(`キーワードを更新する店舗（${r.updated.length}件）：${r.updated.join(' ／ ') || 'なし'}`);
    if (r.unchanged.length) console.log(`すでに同じため、変えない（${r.unchanged.length}件）：${r.unchanged.join(' ／ ')}`);
    if (r.missing.length) console.log(`サーバーに、ない店舗（${r.missing.length}件）：${r.missing.join(' ／ ')}（追加は、--update-keywords なしで）`);
  } else {
    console.log(`追加する店舗（${r.added.length}件）：${r.added.join(' ／ ') || 'なし'}`);
    if (r.skipped.length) console.log(`すでにあるため、追加しない（${r.skipped.length}件）：${r.skipped.join(' ／ ')}`);
  }
  if (!changed.length) { console.log('\n変更する店舗が、ありません。終了します'); process.exit(0); }
  const next = { rev: cur.rev + 1, updated_at: new Date(Date.now() + 9 * 3600e3).toISOString().replace(/\.\d+Z$/, '+09:00'), state: r.state };
  const out = Buffer.from(JSON.stringify(next), 'utf8');
  if (out.length > MAX_STATE_BYTES) die(`保存のデータが、大きすぎます（${out.length}バイト／上限 ${MAX_STATE_BYTES}）。履歴を、減らして、ください`);
  console.log(`書き戻す大きさ：${out.length}バイト（上限 ${MAX_STATE_BYTES}）`);
  if (!GO) { console.log('\n（確認のみ。サーバーには、書いていません。書くには --go を付けて、実行）'); process.exit(0); }

  // バックアップ（手元。リポジトリの外）
  const bdir = path.join(M1_HOME, 'backups'); fs.mkdirSync(bdir, { recursive: true });
  const bfile = path.join(bdir, `${name.replace(/\.json$/, '')}-rev${cur.rev}-${new Date().toISOString().replace(/[:.]/g, '-')}.json`);
  fs.writeFileSync(bfile, buf0);
  console.log(`元のファイルを、バックアップしました：${bfile}`);
  // 直前に、もう一度、読む（別の端末が、保存していたら、中止）
  const again = parseState(await readRemote(c, path0));
  if (again.rev !== cur.rev) die(`読んでから、書くまでの間に、別の端末が、保存しました（rev ${cur.rev} → ${again.rev}）。何も、書かずに、中止します。もう一度、実行してください`);
  const tmp = `${path0}.tmp-${process.pid}`;
  await c.uploadFrom(Readable.from([out]), tmp);
  const sz = await c.size(tmp);
  if (sz !== out.length) { try { await c.remove(tmp); } catch { /* ignore */ } die(`一時ファイルの大きさが、一致しません（送信 ${out.length}／サーバー ${sz}）。何も、置き換えずに、中止します`); }
  await c.rename(tmp, path0);
  const chk = parseState(await readRemote(c, path0));
  const names = chk.state.stores.map(s => s.name);
  const ok = UPD
    ? chk.rev === next.rev && chk.state.stores.length === cur.state.stores.length && (chk.state.history || []).length === (cur.state.history || []).length && cur.state.stores.every((o, i) => { const n = chk.state.stores[i]; return r.updated.includes(o.name) ? JSON.stringify({ ...o, kwArea: 0, kwMeo: 0, h: 0, updatedAt: 0 }) === JSON.stringify({ ...n, kwArea: 0, kwMeo: 0, h: 0, updatedAt: 0 }) : JSON.stringify(o) === JSON.stringify(n); })
    : chk.rev === next.rev && r.added.every(n => names.includes(n)) && chk.state.stores.length === cur.state.stores.length + r.added.length && (chk.state.history || []).length === (cur.state.history || []).length;
  const verbatim = UPD || list.filter(x => r.added.includes(x.name.trim())).every(x => (chk.state.stores.find(s => s.name === x.name.trim()) || {}).intro === String(x.intro || ''));   // 紹介文が、元のファイルと、完全に、一致するか
  if (!verbatim) console.log('\n【警告】紹介文が、元のファイルと、一致しない店舗が、あります');
  console.log(ok && verbatim ? `\n完了：${changed.length}店舗${UPD ? 'のキーワードを更新しました' : 'を追加しました'}（rev ${chk.rev}）。${UPD ? 'キーワード以外は、変わっていません。' : `紹介文は、元のファイルと、完全に一致（${r.added.length}店舗）。`}ブラウザは、20秒ほどで、自動で、反映します（すぐ見るには、再読み込み）` : '\n【警告】書いた後の確認で、想定と違いました。バックアップから、戻せます：' + bfile);
  process.exit(ok && verbatim ? 0 : 2);
} catch (e) {
  console.error('失敗：' + e.message);
  process.exit(1);
} finally { c.close(); }
