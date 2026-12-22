// サイトのユーザー（_data/users.json）の、純粋な関数。試験できる。パスワードは、PBKDF2-HMAC-SHA256（PHP側 api/_lib.php と、同じ形式）。
import crypto from 'node:crypto';
export const HASH_ITER = 600000, PW_MIN = 10, PW_MAX = 200;
export const validId = (u) => /^[A-Za-z0-9_.@-]{1,60}$/.test(String(u || ''));
// 形式：pbkdf2-sha256$回数$ソルト(base64)$ハッシュ(base64)
export function hashPassword(pw, { iter = HASH_ITER, salt = crypto.randomBytes(16) } = {}) {
  const h = crypto.pbkdf2Sync(pw, salt, iter, 32, 'sha256');
  return `pbkdf2-sha256$${iter}$${salt.toString('base64')}$${h.toString('base64')}`;
}
export function verifyPassword(pw, stored) {
  const p = String(stored || '').split('$'); if (p.length !== 4 || p[0] !== 'pbkdf2-sha256') return false;
  const iter = Number(p[1]); const salt = Buffer.from(p[2], 'base64'), want = Buffer.from(p[3], 'base64');
  if (!Number.isInteger(iter) || iter < 100000 || !want.length) return false;
  const got = crypto.pbkdf2Sync(pw, salt, iter, want.length, 'sha256');
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}
// パスワードの強さの確認（問題があれば、メッセージ）
export function checkPassword(pw, id) {
  if (typeof pw !== 'string' || [...pw].length < PW_MIN) return `パスワードは、${PW_MIN}文字以上にしてください`;
  if (pw.length > PW_MAX) return `パスワードは、${PW_MAX}文字以内にしてください`;
  if (pw.toLowerCase() === String(id || '').toLowerCase()) return 'IDと同じパスワードは、使えません';
  if (/^(.)\1+$/.test(pw)) return '同じ文字だけの、パスワードは、使えません';
  return '';
}
// ユーザー一覧の操作（元を変えない）。戻り値：{ users, message }
export function addUser(users, id, hash, { workspace, now = Math.floor(Date.now() / 1000) } = {}) {
  if (!validId(id)) throw new Error('IDには、英数字と _ . @ - だけが、使えます（60字まで）');
  if (users[id]) throw new Error(`そのIDは、すでにあります：${id}（パスワードを変えるには passwd）`);
  const ws = workspace || id; if (!validId(ws)) throw new Error('保存先（workspace）の名前が、不正です');
  return { ...users, [id]: { hash, workspace: ws, disabled: false, valid_after: 0, created: now } };
}
export function setPassword(users, id, hash, now = Math.floor(Date.now() / 1000)) {
  if (!users[id]) throw new Error(`そのIDは、ありません：${id}`);
  return { ...users, [id]: { ...users[id], hash, valid_after: now } };   // いままでの、ログイン状態は、すべて、無効
}
export function setDisabled(users, id, disabled, now = Math.floor(Date.now() / 1000)) {
  if (!users[id]) throw new Error(`そのIDは、ありません：${id}`);
  return { ...users, [id]: { ...users[id], disabled: !!disabled, valid_after: disabled ? now : users[id].valid_after || 0 } };
}
export function logoutAll(users, id, now = Math.floor(Date.now() / 1000)) {
  if (!users[id]) throw new Error(`そのIDは、ありません：${id}`);
  return { ...users, [id]: { ...users[id], valid_after: now } };
}
export function removeUser(users, id) {
  if (!users[id]) throw new Error(`そのIDは、ありません：${id}`);
  const { [id]: _, ...rest } = users; return rest;
}
export function setWorkspace(users, id, ws) {
  if (!users[id]) throw new Error(`そのIDは、ありません：${id}`);
  if (!validId(ws)) throw new Error('保存先（workspace）の名前が、不正です');
  return { ...users, [id]: { ...users[id], workspace: ws } };
}
