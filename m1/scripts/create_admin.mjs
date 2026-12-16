// 公開（本番）用：最初の統括管理者を、作る。架空のデータ（seed）は、使わない。
//   使い方：node scripts/create_admin.mjs --db m1_prod --login <ログイン名> --name <表示名> --person-ref <職員の識別（例：担当者の社内ID）> --password-file <パスワードを書いたファイル>
//   パスワードは、ファイルで渡す（コマンド履歴・画面に、残さない）。12文字以上。作成後、ファイルを、削除すること。最初のログインの後、画面の「パスワード変更」で、変更すること
import fs from 'node:fs';
import crypto from 'node:crypto';
import pg from 'pg';
import { PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
const arg = (n) => { const i = process.argv.indexOf('--' + n); return i > 0 ? process.argv[i + 1] : null; };
const db = arg('db'), login = arg('login'), name = arg('name'), ref = arg('person-ref'), pwFile = arg('password-file');
const die = (m) => { console.error(m); process.exit(1); };
if (!db || !login || !name || !ref || !pwFile) die('必要な指定：--db --login --name --person-ref --password-file');
if (!/^[a-z0-9_]{2,30}$/.test(login)) die('ログイン名は、英小文字・数字・_ の、2〜30文字');
const password = fs.readFileSync(pwFile, 'utf8').replace(/[\r\n]+$/, '');
if (password.length < 12 || password.length > 200 || new Set(password).size < 6 || password.toLowerCase().includes(login)) die('パスワードは、12文字以上（200文字まで）。ログイン名を含めず、同じ文字の繰り返しを避けてください');
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: db }); await su.connect();
try {
  const n = (await su.query('select count(*)::int as n from staff')).rows[0].n;
  if (n > 0) die(`職員が、すでに ${n} 件あります。このスクリプトは、最初の統括管理者を作るためのものです（空のDBでのみ）`);
  const id = crypto.randomUUID(); const salt = crypto.randomBytes(16), hash = crypto.scryptSync(password, salt, 32);
  await su.query('begin');
  await su.query('insert into auth.users(id) values ($1)', [id]);
  await su.query("select set_config('app.audit_reason', 'bootstrap first admin', true)");
  await su.query("insert into staff(id, display_name, role, person_ref) values ($1, $2, 'admin', $3)", [id, name, ref]);
  await su.query('insert into m1_login(staff_id, login_name, salt, hash) values ($1, $2, $3, $4)', [id, login, salt.toString('hex'), hash.toString('hex')]);
  await su.query('commit');
  console.log(`統括管理者を作成しました：ログイン名 ${login}（パスワードは、表示しません）。パスワードのファイルを、削除し、最初のログインの後に、パスワードを変更してください`);
} catch (e) { try { await su.query('rollback'); } catch {} die('失敗：' + (e.code || e.message)); }
finally { await su.end(); }
