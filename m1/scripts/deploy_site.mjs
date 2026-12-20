// サイト（site/）を、Xserver に、自動で、アップロードする（FTPS＝暗号化したFTP）。変わったファイルだけを、送る。
//   使い方：
//     node scripts/deploy_site.mjs              ← 何を送るかの、確認だけ（送らない）
//     node scripts/deploy_site.mjs --go         ← 変わったファイルだけを、アップロード
//     node scripts/deploy_site.mjs --go --force ← すべてのファイルを、アップロード
//     node scripts/deploy_site.mjs --go --prune ← さらに、使わなくなったファイル（以前に送ったもの・旧い .mjs）を、サーバーから削除
//     node scripts/deploy_site.mjs --go --secrets ← さらに、api/secrets.php（APIキーの設定）を、作って、置く。キーは、<M1_HOME>/gemini_api_key.txt（または、設定の geminiKeyFile）から、読む。画面・記録には、出さない。普段の送信では、secrets.php には、触れない
//   設定：<M1_HOME>/deploy_site.json（リポジトリの外。Gitに入れない）
//     { "host": "svXXXX.xserver.jp", "port": 21, "user": "FTPアカウント名", "passwordFile": "C:/Users/info/m1dev/deploy_ftp_password.txt", "remoteDir": "/poncha-yumikuri.com/public_html/kuchikomi-reply.poncha-yumikuri.com" }
//   パスワードは、別のファイル（passwordFile）に、1行で、書く。表示・ログには、出さない。
//   守ること：①送らない：ルートの .htaccess（Xserverの「アクセス制限」が、認証の設定を、書き込むため。上書きすると、ID・パスワードの保護が、外れる）・api/secrets.php・api/_data/（.htaccess を除く）・README・package.json・.gitignore ②remoteDir の外には、触れない ③削除は、--prune のときだけ、既知のファイルだけ ④暗号化（FTPS）できないときは、接続しない
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { Readable } from 'node:stream';
import { Client } from 'basic-ftp';
import { M1_HOME } from '../config.mjs';

const D = path.dirname(fileURLToPath(import.meta.url));
const arg = (n) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : null; };
const flag = (n) => process.argv.includes('--' + n);
const SITE = arg('site') ? path.resolve(arg('site')) : path.join(D, '..', 'site');
const CONFIG = arg('config') || path.join(M1_HOME, 'deploy_site.json');
const MANIFEST = arg('manifest') || path.join(M1_HOME, 'deploy_site_manifest.json');
const GO = flag('go'), FORCE = flag('force'), PRUNE = flag('prune'), SECRETS = flag('secrets');
const die = (m) => { console.error(m); process.exit(1); };

// 送らないもの
const PROTECTED = ['.htaccess'];   // ルートの .htaccess：送らない・削除しない（サーバーパネルの「アクセス制限」が、認証の設定を、書き込む）
const EXCLUDE = (rel) => PROTECTED.includes(rel) || /^README/.test(rel) || rel === 'package.json' || rel === '.gitignore' || rel === 'api/secrets.php' || /\.zip$/.test(rel) || (rel.startsWith('api/_data/') && rel !== 'api/_data/.htaccess') || rel.startsWith('node_modules/');
// 以前に、サーバーに、置いた、使わなくなったファイル（.mjs は、Xserver で、500になるため、.js に、変更した）
const LEGACY = ['js/real_generate.mjs', ...['analysis_v2', 'generator_v2', 'quality_check', 'rating_only', 'rules_data', 'models'].map(n => `js/m1/${n}.mjs`), ...['gemini_client', 'pipeline', 'prompts', 'providers', 'schemas', 'usage'].map(n => `js/m1/ai/${n}.mjs`)];

function walk(dir, base = '') {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const rel = base ? `${base}/${e.name}` : e.name;
    if (e.isDirectory()) out.push(...walk(path.join(dir, e.name), rel)); else out.push(rel);
  }
  return out;
}
const sha = (f) => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
// 送る順番：部品 → 画面の本体 → 最後に、index.html と、ルートの .htaccess（途中で、画面が、壊れないように）
const rank = (rel) => rel === 'index.html' ? 3 : rel === '.htaccess' ? 4 : rel.startsWith('api/') ? 1 : 0;

if (!fs.existsSync(SITE)) die(`サイトのフォルダが、ありません：${SITE}`);
const local = walk(SITE).filter(r => !EXCLUDE(r)).sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
const old = fs.existsSync(MANIFEST) ? JSON.parse(fs.readFileSync(MANIFEST, 'utf8')) : {};
const hashes = Object.fromEntries(local.map(r => [r, sha(path.join(SITE, r))]));
const toSend = local.filter(r => FORCE || old[r] !== hashes[r]);
for (const p of PROTECTED) delete old[p];   // 以前の版が、記録していても、扱わない
const stale = Object.keys(old).filter(r => !(r in hashes) && !PROTECTED.includes(r));   // 以前に送って、いま、サイトにない

console.log(`サイト：${SITE}`);
console.log(`送る：${toSend.length}件／変更なし：${local.length - toSend.length}件／使わなくなった（削除の候補）：${stale.length}件` + (PRUNE ? '' : '（--prune で、削除）'));
toSend.forEach(r => console.log('  送る   ' + r));
stale.forEach(r => console.log('  削除候補 ' + r));
if (!GO) { console.log('\n（確認のみ。送るには --go を付けて、実行）'); process.exit(0); }

// 設定
if (!fs.existsSync(CONFIG)) die(`設定のファイルが、ありません：${CONFIG}\n  docs/自動アップロード_設定.md を、見て、作成してください`);
const cfg = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
for (const k of ['host', 'user', 'passwordFile', 'remoteDir']) if (!cfg[k]) die(`設定に、${k} が、ありません`);
// FTPアカウントの、ホーム（接続したときの、最上位）が、サイトのフォルダに、制限されている場合は、"chrooted": true と、"remoteDir": "/"（推奨：サイト以外に、触れない、専用アカウント）。そうでない場合は、2階層以上の絶対パス
const chrooted = cfg.chrooted === true && cfg.remoteDir === '/';
if (!chrooted && (!/^\/[\w.\-\/]+$/.test(cfg.remoteDir) || cfg.remoteDir.split('/').filter(Boolean).length < 2 || cfg.remoteDir.includes('..'))) die('remoteDir が、不正です（例：/ドメイン/public_html/サブドメイン。2階層以上の絶対パス。.. は、不可。専用アカウントなら、chrooted: true と remoteDir: "/"）');
const password = fs.readFileSync(cfg.passwordFile, 'utf8').replace(/[\r\n]+$/, '');
if (!password) die('パスワードのファイルが、空です');
const insecure = process.env.M1_DEPLOY_INSECURE_FOR_TEST === '1';   // 試験用（ローカルの、試験サーバーのみ）。本番では、使わない
const BASE_DIR = cfg.remoteDir.replace(/\/$/, '');   // chrooted のときは、空
const remote = (rel) => { const p = `${BASE_DIR}/${rel}`; if (!p.startsWith(BASE_DIR + '/') || rel.includes('..') || rel.startsWith('/')) die('サーバーの、範囲の外です：' + rel); return p; };

// api/secrets.php の内容を、メモリの中で、作る（ファイルに、書き出さない）。キーの形式を、確認する（引用符・改行などの混入で、PHPが、壊れるのを防ぐ）
function buildSecrets() {
  const kf = cfg.geminiKeyFile || path.join(M1_HOME, 'gemini_api_key.txt');
  if (!fs.existsSync(kf)) die(`APIキーのファイルが、ありません：${kf}`);
  const key = fs.readFileSync(kf, 'utf8').trim();
  if (!/^[A-Za-z0-9_.\-]{20,100}$/.test(key)) die('APIキーの形式が、想定と違います（英数字・- ・_ ・. のみ、20〜100文字）。ファイルの中身を、確認してください');
  const o = { daily_limit: 150, per_user_10min: 60, per_ip_10min: 60, max_input_chars: 9000, require_user: true, ...(cfg.secrets || {}) };
  const num = (v, d) => (Number.isInteger(v) && v >= 0 && v < 100000 ? v : d);
  return `<?php\n// 自動生成（scripts/deploy_site.mjs --secrets）。手で、編集しても、次の --secrets で、上書きされる\nreturn [\n    'api_key' => '${key}',\n    'daily_limit' => ${num(o.daily_limit, 150)},\n    'per_user_10min' => ${num(o.per_user_10min, 60)},\n    'per_ip_10min' => ${num(o.per_ip_10min, 60)},\n    'max_input_chars' => ${num(o.max_input_chars, 9000)},\n    'require_user' => ${o.require_user === false ? 'false' : 'true'},\n];\n`;
}
const secretsPhp = SECRETS ? buildSecrets() : null;
const c = new Client(60000);
let sent = 0, failed = 0, removed = 0;
try {
  await c.access({ host: cfg.host, port: Number(cfg.port || 21), user: cfg.user, password, secure: insecure ? false : true, secureOptions: insecure ? undefined : { servername: cfg.host, rejectUnauthorized: true } });
  console.log('\n接続しました（' + (insecure ? '試験用：暗号化なし' : '暗号化：FTPS') + '）');
  try { await c.cd(cfg.remoteDir); } catch { die(`サーバーに、そのフォルダが、ありません：${cfg.remoteDir}（remoteDir を、確認）`); }
  for (const rel of toSend) {
    const dest = remote(rel);
    try {
      await c.ensureDir(path.posix.dirname(dest));
      await c.cd('/');
      await c.uploadFrom(path.join(SITE, rel), dest);
      const size = await c.size(dest);
      if (size !== fs.statSync(path.join(SITE, rel)).size) throw new Error(`サイズが、一致しません（送信 ${fs.statSync(path.join(SITE, rel)).size}／サーバー ${size}）`);
      old[rel] = hashes[rel]; sent++; console.log('  送信済み ' + rel);
    } catch (e) { failed++; console.error(`  失敗 ${rel}：${e.message}`); }
  }
  if (SECRETS) {
    const dest = remote('api/secrets.php');
    try {
      await c.ensureDir(path.posix.dirname(dest)); await c.cd('/');
      await c.uploadFrom(Readable.from([Buffer.from(secretsPhp, 'utf8')]), dest);
      const size = await c.size(dest); if (size !== Buffer.byteLength(secretsPhp)) throw new Error('サイズが、一致しません');
      try { await c.send('SITE CHMOD 600 ' + dest); } catch { /* 権限の変更ができないサーバーも、ある */ }
      sent++; console.log('  送信済み api/secrets.php（APIキーの設定。内容は、表示しません）');
    } catch (e) { failed++; console.error('  失敗 api/secrets.php：' + String(e.message).split(secretsPhp.match(/'api_key' => '([^']+)'/)[1]).join('[key]')); }
  }
  if (PRUNE) {
    for (const rel of [...new Set([...stale, ...LEGACY])].filter(r => !PROTECTED.includes(r))) {
      const dest = remote(rel);
      try { await c.remove(dest); delete old[rel]; removed++; console.log('  削除 ' + rel); } catch (e) { if (/550|not found|No such/i.test(e.message)) { delete old[rel]; } else console.error(`  削除できません ${rel}：${e.message}`); }
    }
  }
} catch (e) { failed++; console.error('接続・転送に、失敗しました：' + String(e.message).replace(password, '[password]')); }
finally { c.close(); }
fs.mkdirSync(path.dirname(MANIFEST), { recursive: true }); fs.writeFileSync(MANIFEST, JSON.stringify(old, null, 1));
// 送信の後の確認：認証なしで、画面と中継が、401で、守られているか（守られていなければ、強く、警告して、終了コード2）
let guard = 0;
if (cfg.siteUrl) {
  const U = cfg.siteUrl.replace(/\/$/, '');
  const chk = async (label, url, init) => { try { const r = await fetch(url, { ...init, redirect: 'manual' }); const ok = r.status === 401; console.log(`  ${ok ? '保護OK' : '【警告】保護されていません'}  ${label}：HTTP ${r.status}（認証なしで、401が、正しい）`); if (!ok) guard++; } catch (e) { console.log(`  確認できません ${label}：${e.message}`); } };
  console.log('\n保護の確認（認証なしの、アクセス）：');
  await chk('画面（/）', U + '/'); await chk('設定の保存（api/state.php）', U + '/api/state.php'); await chk('返信の中継（api/gemini.php）', U + '/api/gemini.php', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' });
  if (guard) console.error('\n【警告】ID・パスワードの保護が、外れている可能性があります。サーバーパネルの「アクセス制限」を、確認してください（.htaccess に、認証の設定が、必要です）。');
} else console.log('\n（設定に siteUrl がないため、保護の確認は、省略しました。siteUrl に、サイトのURLを、書くと、送信の後に、自動で、確認します）');
console.log(`\n結果：送信 ${sent}件／削除 ${removed}件／失敗 ${failed}件`);
process.exit(failed ? 1 : guard ? 2 : 0);
