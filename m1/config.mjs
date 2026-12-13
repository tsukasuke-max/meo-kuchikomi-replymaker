// M1 の場所の設定（環境変数で変えられる）。サーバー・スクリプト・試験が、共通で使う。
// 既定：ホームフォルダの下の m1dev（パスワード・鍵・アカウントのファイル・DBのデータ）。リポジトリの外に置く（コミットしない）。
//   M1_HOME            … 上の置き場所（既定：<ホーム>/m1dev）
//   M1_PGPORT          … M1専用PostgreSQLのポート（既定：54330）
//   M1_PGPASS_FILE     … PostgreSQL管理者のパスワードのファイル（既定：<M1_HOME>/pgpass.txt）
//   M1_APP_PASS_FILE   … アプリ用ロール（m1_app）のパスワードのファイル（既定：<M1_HOME>/apppass.txt）。M1_APP_PASS で値を直接渡すこともできる
//   M1_CODE_KEY_FILE   … 担当者コードのHMAC鍵のファイル（既定：<M1_HOME>/code_hmac.key）
//   M1_ACCOUNTS_DIR    … 架空アカウントのパスワードのファイルの置き場所（既定：<M1_HOME>）
//   M1_PG_BIN          … PostgreSQLの bin フォルダ（psql・pg_ctl がある場所。未設定なら、PATH の psql を使う）
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs';
const norm = (p) => String(p).replace(/\\/g, '/');
export const M1_HOME = norm(process.env.M1_HOME || path.join(os.homedir(), 'm1dev'));
export const PG_PORT = Number(process.env.M1_PGPORT || 54330);
export const PGPASS_FILE = norm(process.env.M1_PGPASS_FILE || `${M1_HOME}/pgpass.txt`);
export const APPPASS_FILE = norm(process.env.M1_APP_PASS_FILE || `${M1_HOME}/apppass.txt`);
export const CODE_KEY_FILE = norm(process.env.M1_CODE_KEY_FILE || `${M1_HOME}/code_hmac.key`);
export const ACCOUNTS_DIR = norm(process.env.M1_ACCOUNTS_DIR || M1_HOME);
export const accountsFile = (db) => `${ACCOUNTS_DIR}/accounts_${db}.json`;
export const PG_BIN = process.env.M1_PG_BIN ? norm(process.env.M1_PG_BIN) : '';
export const psqlPath = () => (PG_BIN ? `${PG_BIN}/psql${process.platform === 'win32' ? '.exe' : ''}` : 'psql');
export const readSecret = (file) => fs.readFileSync(file, 'utf8').trim();
