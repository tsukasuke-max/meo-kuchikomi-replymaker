// 自動アップロード（scripts/deploy_site.mjs）の試験。ローカルの、試験用FTPサーバー（ftp-srv）に対して実行する。実際のXserverには、接続しない
//   確認：差分だけ送る／送ってはいけないものを、送らない／サーバーの範囲の外に、触れない／削除は、--prune のときだけ／パスワードを、表示しない／失敗の扱い
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import http from 'node:http';
import { FtpSrv } from 'ftp-srv';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const PW = 'S3cret-Pass-ZZtop-9981', USER = 'deployer', PORT = 2121;
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'm1deploy-'));
const SITE = path.join(T, 'site'), ROOT = path.join(T, 'ftproot'), CFG = path.join(T, 'deploy.json'), MAN = path.join(T, 'manifest.json'), PWF = path.join(T, 'pw.txt');
fs.cpSync(path.join(M1, 'site'), SITE, { recursive: true });
// 送ってはいけないものを、サイトに、置く
fs.writeFileSync(path.join(SITE, 'api/secrets.php'), '<?php return ["api_key" => "SHOULD-NOT-UPLOAD"];'); fs.mkdirSync(path.join(SITE, 'api/_data'), { recursive: true }); fs.writeFileSync(path.join(SITE, 'api/_data/rate.json'), '{}'); fs.writeFileSync(path.join(SITE, 'api/_data/state-x.json'), '{}'); fs.writeFileSync(path.join(SITE, 'x.zip'), 'zip');
const REMOTE = '/poncha/public_html/sub'; fs.mkdirSync(path.join(ROOT, REMOTE), { recursive: true });
fs.writeFileSync(path.join(ROOT, '/poncha/public_html/other-site.txt'), 'メインサイト（触れてはいけない）');
// 旧い .mjs（サーバーに、以前に、置いたもの）と、使うファイル
fs.mkdirSync(path.join(ROOT, REMOTE, 'js/m1'), { recursive: true }); fs.writeFileSync(path.join(ROOT, REMOTE, 'js/real_generate.mjs'), 'old'); fs.writeFileSync(path.join(ROOT, REMOTE, 'js/m1/models.mjs'), 'old'); fs.writeFileSync(path.join(ROOT, REMOTE, 'unrelated.txt'), '関係のないファイル');
const AUTH_HTACCESS = 'AuthType Basic\nAuthName "Member Site"\nAuthUserFile /home/x/.htpasswd\nrequire valid-user\n';
fs.writeFileSync(path.join(ROOT, REMOTE, '.htaccess'), AUTH_HTACCESS);   // 認証の設定（上書き・削除されては、いけない）
fs.writeFileSync(PWF, PW + '\n');
fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE }));
const srv = new FtpSrv({ url: `ftp://127.0.0.1:${PORT}`, anonymous: false, pasv_url: '127.0.0.1', pasv_min: 2150, pasv_max: 2170, log: { trace() {}, debug() {}, info() {}, warn() {}, error() {}, fatal() {}, child() { return this; } } });
srv.on('login', ({ username, password }, resolve, reject) => { if (username === USER && password === PW) resolve({ root: ROOT }); else if (username === 'chroot' && password === PW) resolve({ root: path.join(ROOT, REMOTE) }); else reject(new Error('bad login')); });
await srv.listen();
// 同期で、子プロセスを、待つと、同じプロセスの、FTPサーバーが、止まる（デッドロック）ため、非同期で、実行する
const run = (...a) => new Promise((resolve) => { const p = spawn(process.execPath, [path.join(M1, 'scripts/deploy_site.mjs'), '--site', SITE, '--config', CFG, '--manifest', MAN, ...a], { env: { ...process.env, M1_DEPLOY_INSECURE_FOR_TEST: '1' } }); let out = ''; p.stdout.on('data', d => out += d); p.stderr.on('data', d => out += d); const t = setTimeout(() => p.kill(), 120000); p.on('close', (code) => { clearTimeout(t); resolve({ code, out }); }); });
const rexists = (rel) => fs.existsSync(path.join(ROOT, REMOTE, rel));
const hash = (f) => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
try {
  const dry = await run();
  rec('既定は、確認のみ：何を送るかを、表示するだけ。サーバーには、何も、送らない', dry.code === 0 && /確認のみ/.test(dry.out) && !rexists('index.html') && !/SHOULD-NOT-UPLOAD/.test(dry.out), dry.out.slice(0, 200));
  rec('送る一覧に、秘密・利用者のデータ・手順書・zipが、含まれない（api/secrets.php・api/_data の記録・README・package.json・.gitignore・zip）', !/送る\s+api\/secrets\.php/.test(dry.out) && !/送る\s+api\/_data\/(rate|state)/.test(dry.out) && !/送る\s+README/.test(dry.out) && !/送る\s+package\.json/.test(dry.out) && !/送る\s+\.gitignore/.test(dry.out) && !/x\.zip/.test(dry.out) && /送る\s+api\/_data\/\.htaccess/.test(dry.out), dry.out);
  const go = await run('--go');
  rec('--go：全ファイルを、送り、サイズを、確認して、成功（失敗0）', go.code === 0 && /失敗 0件/.test(go.out) && rexists('index.html') && rexists('api/gemini.php') && rexists('js/m1/ai/pipeline.js'), go.out.slice(-300));
  rec('ルートの .htaccess（Xserverの「アクセス制限」の認証の設定）は、送らない・上書きしない（上書きすると、ID・パスワードの保護が、外れる）。送る一覧にも、出ない', fs.readFileSync(path.join(ROOT, REMOTE, '.htaccess'), 'utf8') === AUTH_HTACCESS && !/送る\s+\.htaccess\s*$/m.test(dry.out) && !/送信済み \.htaccess\s*$/m.test(go.out) && /送る\s+api\/\.htaccess/.test(dry.out), dry.out.split('\n').filter(l => /htaccess/.test(l)).join('|'));
  rec('送ったものは、手元と、同じ内容（ハッシュが、一致）', ['index.html', 'js/app.js', 'api/gemini.php', 'js/m1/quality_check.js'].every(f => hash(path.join(SITE, f)) === hash(path.join(ROOT, REMOTE, f))));
  rec('送ってはいけないものは、サーバーに、ない（secrets.php・利用者のデータ・README・package.json・zip）。api/_data/.htaccess は、ある', !rexists('api/secrets.php') && !rexists('api/_data/rate.json') && !rexists('api/_data/state-x.json') && !rexists('README_設置手順.md') && !rexists('package.json') && !rexists('x.zip') && rexists('api/_data/.htaccess'));
  rec('サーバーの範囲の外（メインサイト・関係のないファイル）は、変わらない', fs.readFileSync(path.join(ROOT, '/poncha/public_html/other-site.txt'), 'utf8') === 'メインサイト（触れてはいけない）' && rexists('unrelated.txt'));
  rec('出力に、パスワードが、含まれない', !go.out.includes(PW) && !dry.out.includes(PW));
  // ---- --secrets：APIキーの設定を、作って、置く ----
  const KEYF = path.join(T, 'key.txt'); fs.writeFileSync(KEYF, 'AIzaSyTEST-KEY_abcdefghijklmnopqrstuvwxyz012345\n');
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE, geminiKeyFile: KEYF, secrets: { daily_limit: 77 } }));
  rec('普段の送信（--secrets なし）では、api/secrets.php に、触れない（作らない）', !rexists('api/secrets.php'));
  const sec = await run('--go', '--secrets');
  const sp = rexists('api/secrets.php') ? fs.readFileSync(path.join(ROOT, REMOTE, 'api/secrets.php'), 'utf8') : '';
  rec('--secrets：キーのファイルから、api/secrets.php を、作って、置く（キー・上限の設定が、入る）。出力に、キーを、出さない', sec.code === 0 && /^<\?php/.test(sp) && sp.includes("'api_key' => 'AIzaSyTEST-KEY_abcdefghijklmnopqrstuvwxyz012345'") && sp.includes("'daily_limit' => 77") && !sec.out.includes('AIzaSyTEST') && /送信済み api\/secrets\.php/.test(sec.out), sec.out.slice(-250));
  fs.writeFileSync(KEYF, "bad'key\n");
  const secBad = await run('--go', '--secrets');
  rec('APIキーの形式が、不正（引用符など）：置かない。サーバーの、既存の secrets.php は、変わらない', secBad.code !== 0 && /形式が、想定と違います/.test(secBad.out) && fs.readFileSync(path.join(ROOT, REMOTE, 'api/secrets.php'), 'utf8') === sp);
  fs.rmSync(path.join(ROOT, REMOTE, 'api/secrets.php')); fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE }));
  const again = await run('--go');
  rec('2回目：変更がないので、何も、送らない', again.code === 0 && /送る：0件/.test(again.out) && /送信 0件/.test(again.out), again.out.slice(0, 200));
  fs.appendFileSync(path.join(SITE, 'js/app.js'), '\n// 試験用の変更\n');
  const one = await run('--go');
  rec('1つ変更：そのファイルだけを、送る', /送る：1件/.test(one.out) && /送信済み js\/app\.js/.test(one.out) && hash(path.join(SITE, 'js/app.js')) === hash(path.join(ROOT, REMOTE, 'js/app.js')), one.out.slice(0, 250));
  rec('--prune なし：旧い .mjs は、残る（勝手に、削除しない）', rexists('js/real_generate.mjs') && rexists('js/m1/models.mjs'));
  fs.writeFileSync(MAN, JSON.stringify({ ...JSON.parse(fs.readFileSync(MAN, 'utf8')), '.htaccess': 'old' }));   // 旧い版が、記録していた場合でも
  const pr = await run('--go', '--prune');
  rec('--prune：旧い .mjs（既知のもの）だけを、削除。他のファイル（unrelated.txt・メインサイト）は、残る', !rexists('js/real_generate.mjs') && !rexists('js/m1/models.mjs') && rexists('unrelated.txt') && rexists('index.html') && fs.existsSync(path.join(ROOT, '/poncha/public_html/other-site.txt')) && fs.readFileSync(path.join(ROOT, REMOTE, '.htaccess'), 'utf8') === AUTH_HTACCESS, pr.out.slice(-300));
  rec('--prune でも、ルートの .htaccess（認証の設定）は、削除されない', fs.readFileSync(path.join(ROOT, REMOTE, '.htaccess'), 'utf8') === AUTH_HTACCESS);
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: '/poncha' }));
  const bad1 = await run('--go', '--force');
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: '/poncha/public_html/../x' }));
  const bad2 = await run('--go', '--force');
  rec('サーバーの場所の指定が、浅い（1階層）／「..」を含む：拒否。何も送らない', bad1.code !== 0 && /不正/.test(bad1.out) && bad2.code !== 0 && /不正/.test(bad2.out));
  // 送信の後の、保護の確認（認証なしで、401か）
  let guardStatus = 401; const web = http.createServer((q, r) => { r.writeHead(guardStatus); r.end(); }).listen(8851, '127.0.0.1');
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE, siteUrl: 'http://127.0.0.1:8851' })); fs.appendFileSync(path.join(SITE, 'index.html'), '<!-- 試験 -->');
  const g1 = await run('--go');
  guardStatus = 200; fs.appendFileSync(path.join(SITE, 'index.html'), '<!-- 試験2 -->');
  const g2 = await run('--go'); web.close();
  rec('送信の後の、保護の確認：認証なしで、401なら「保護OK」（終了コード0）。200なら、強く警告して、終了コード2', g1.code === 0 && /保護OK/.test(g1.out) && !/警告/.test(g1.out) && g2.code === 2 && /【警告】保護されていません/.test(g2.out), g1.out.slice(-200) + ' || ' + g2.out.slice(-200));
  // 専用アカウント（サイトのフォルダに、制限）：chrooted
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: 'chroot', passwordFile: PWF, remoteDir: '/', chrooted: true })); fs.rmSync(path.join(ROOT, REMOTE, 'index.html'));
  const ch = await run('--go', '--force');
  rec('専用アカウント（chrooted）：サイトのフォルダの直下に、送れる。メインサイト・関係のないファイルは、変わらない', ch.code === 0 && rexists('index.html') && rexists('api/state.php') && rexists('unrelated.txt') && fs.existsSync(path.join(ROOT, '/poncha/public_html/other-site.txt')), ch.out.slice(-250));
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: 'chroot', passwordFile: PWF, remoteDir: '/' }));
  const chBad = await run('--go', '--force');
  rec('remoteDir が "/" でも、chrooted: true の指定がなければ、拒否（うっかり、サーバーの最上位に、送らない）', chBad.code !== 0 && /不正/.test(chBad.out));
  fs.writeFileSync(CFG, JSON.stringify({ host: '127.0.0.1', port: PORT, user: USER, passwordFile: PWF, remoteDir: REMOTE }));
  fs.writeFileSync(PWF, 'wrong-password-XYZ\n'); const before = fs.readFileSync(MAN, 'utf8'); fs.appendFileSync(path.join(SITE, 'js/sync.js'), '\n// 変更\n');
  const wr = await run('--go');
  rec('パスワードが、違うとき：失敗（終了コード1）。記録は、変わらない。パスワードを、表示しない', wr.code === 1 && fs.readFileSync(MAN, 'utf8') === before && !wr.out.includes('wrong-password-XYZ') && !wr.out.includes(PW), wr.out.slice(0, 250));
  fs.writeFileSync(PWF, PW + '\n');
  const ok2 = await run('--go');
  rec('正しいパスワードに、戻すと、失敗していた分（sync.js）を、送る', ok2.code === 0 && /送信済み js\/sync\.js/.test(ok2.out));
  rec('設定のファイルが、ない：案内を出して、終了（コード1）', await (async () => { fs.rmSync(CFG); const r = await run('--go'); return r.code === 1 && /設定のファイルが、ありません/.test(r.out); })());
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { await srv.close(); try { fs.rmSync(T, { recursive: true, force: true }); } catch {} }
const ng = results.filter(x => !x).length; console.log(`自動アップロード：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
