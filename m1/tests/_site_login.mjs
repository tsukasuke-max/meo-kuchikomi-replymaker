// 試験用：架空のユーザーを作り（_data/users.json）、ログインして、Cookie を返す。本番の認証を、迂回する仕組みではない（本物の auth.php に、ログインする）
import fs from 'node:fs';
import path from 'node:path';
import { hashPassword } from '../scripts/site_users_lib.mjs';
export const TEST_PW = 'test-password-12';
export async function setupUsers(T, BASE, names, { workspaces = {} } = {}) {
  const dir = path.join(T, 'api', '_data'); fs.mkdirSync(dir, { recursive: true });
  const h = hashPassword(TEST_PW, { iter: 100000 });
  const users = Object.fromEntries(names.map(n => [n, { hash: h, workspace: workspaces[n] || n, disabled: false, valid_after: 0, created: 1 }]));
  fs.writeFileSync(path.join(dir, 'users.json'), JSON.stringify({ users }));
  const cookies = {};
  for (const n of names) {
    const r = await fetch(BASE + '/api/auth.php', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ action: 'login', user: n, password: TEST_PW }) });
    const c = (r.headers.getSetCookie ? r.headers.getSetCookie() : []).find(x => x.startsWith('m1s='));
    if (!c) throw new Error('試験用ユーザーの、ログインに、失敗：' + n + ' ' + r.status);
    cookies[n] = c.split(';')[0];
  }
  return cookies;
}
