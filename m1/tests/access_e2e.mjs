// 通常利用（店舗専用URL＋担当者コード）の通し試験。架空データのみ。専用のDB（m1_access_test）・専用のポート（8791）で、サーバーを起動して行う。
//   node scripts/build_db.sh m1_access_test && node scripts/seed.mjs m1_access_test の後に、実行する
import { spawn } from 'node:child_process';
import fs from 'node:fs';
const DBN = process.env.M1_DB || 'm1_access_test', PORT = Number(process.env.M1_TEST_PORT || 8791), BASE = `http://127.0.0.1:${PORT}`;
const PW = JSON.parse(fs.readFileSync(`C:/Users/info/m1dev/accounts_${DBN}.json`, 'utf8'));
const srv = spawn(process.execPath, ['server/server.mjs'], { cwd: new URL('..', import.meta.url).pathname.replace(/^\//, ''), env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_CODE_KEY_FILE: 'C:/Users/info/m1dev/code_hmac_test.key' }, stdio: ['ignore', 'pipe', 'pipe'] });
let log = ''; srv.stdout.on('data', d => log += d); srv.stderr.on('data', d => log += d);
const wait = (ms) => new Promise(r => setTimeout(r, ms));
for (let i = 0; i < 30 && !log.includes('http://'); i++) await wait(200);
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
class Jar { constructor() { this.c = {}; } set(r) { for (const x of r.headers.getSetCookie?.() || []) { const [kv] = x.split(';'); const [k, v] = kv.split('='); if (/Max-Age=0/.test(x)) delete this.c[k]; else this.c[k] = v; } } get h() { return Object.entries(this.c).map(([k, v]) => `${k}=${v}`).join('; '); } }
async function call(jar, method, path, body, extra = {}) {
  const r = await fetch(BASE + path, { method, redirect: 'manual', headers: { 'Content-Type': 'application/json', 'X-M1': '1', Cookie: jar.h, ...extra }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined });
  jar.set(r); let j = null; const t = await r.text(); try { j = JSON.parse(t); } catch { j = t; } return { status: r.status, json: j, headers: r.headers };
}
const login = async (n) => { const j = new Jar(); const r = await call(j, 'POST', '/api/login', { login: n, password: PW[n] }); if (r.status !== 200) throw new Error('login ' + n + ' ' + r.status); return j; };
try {
  const adm = await login('admin'), ql = await login('ql1'), ql2 = await login('ql2'), opb = await login('qlb');   // 別顧客の確認は、顧客Bの品質責任者で行う（運用担当者は、ID・パスワードでログインできない）
  const me = (await call(ql, 'GET', '/api/me')).json; const sA = me.stores.find(s => /ひだまり/.test(s.name)), sA2 = me.stores.find(s => /つむぎ/.test(s.name));
  const meB = (await call(opb, 'GET', '/api/me')).json; const sB = meB.stores[0];
  const acc = (await call(adm, 'GET', '/api/admin/access')).json; const op1 = acc.operators.find(o => /運用/.test(o.display_name) && /A/.test(o.display_name)) || acc.operators[0];
  { const j = new Jar(); const r = await call(j, 'POST', '/api/login', { login: 'op1', password: PW.op1 }); rec('運用担当者は、ID・パスワードでログインできない（403）', r.status === 403 && /店舗専用URL/.test(r.json.error || ''), JSON.stringify(r));
    const r2 = await call(new Jar(), 'POST', '/api/login', { login: 'op1', password: 'wrong-password' }); rec('パスワードが違うときは、役割を明かさず、通常の誤りとして扱う（401）', r2.status === 401, JSON.stringify(r2));
    rec('品質責任者は、ログインできる', (await call(new Jar(), 'POST', '/api/login', { login: 'ql1', password: PW.ql1 })).status === 200); }
  rec('開発用のパスワードなしログインは、既定で無効（404）', (await call(new Jar(), 'POST', '/api/dev-login', { login: 'ql1' })).status === 404 && (await call(new Jar(), 'GET', '/api/dev-state')).json.noauth === false);
  rec('管理：運用担当者の一覧が見える', acc.operators.length >= 2, JSON.stringify(acc.operators.map(o => o.display_name)));

  // ---- 発行（管理のみ）----
  rec('品質責任者は、URL・コードを発行できない', (await call(ql, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: 'x' })).status === 403 && (await call(ql, 'GET', '/api/admin/access')).status === 403);
  rec('理由のない発行は、拒否される', (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: '' })).status === 400);
  const u1 = (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, label: '試験端末', days: 30, reason: '試験' })).json;
  rec('URLを発行（43文字の文字列・1回だけ返る）', /^\/s\/[A-Za-z0-9_-]{43}$/.test(u1.path), JSON.stringify(u1));
  const acc2 = (await call(adm, 'GET', '/api/admin/access')).json;
  rec('一覧には、URLの文字列が含まれない（ハッシュのみ保存）', !JSON.stringify(acc2).includes(u1.path.slice(3)));
  const cd = (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: op1.staff_id, days: 30, reason: '試験' })).json;
  rec('コードを発行（英字1文字＋数字3桁・1回だけ返る）', /^[A-HJKMNP-Z][0-9]{3}$/.test(cd.code), JSON.stringify(cd));
  rec('品質責任者のコードは、発行できない', (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: me.id, days: 30, reason: '試験' })).status >= 400);

  // ---- 入室：URL → コード ----
  const dev = new Jar();
  rec('URL単独では、データは返らない（401）', (await call(dev, 'GET', '/api/reviews')).status === 401);
  const o = await call(dev, 'GET', u1.path);
  rec('URLを開くと、文字列のないURLへ移る（302 /s/）＋参照元を送らない', o.status === 302 && o.headers.get('location') === '/s/' && o.headers.get('referrer-policy') === 'no-referrer', o.status + ' ' + JSON.stringify([...o.headers.entries()]) + ' ' + JSON.stringify(o.json));
  rec('URLを開いただけでは、データは返らない', (await call(dev, 'GET', '/api/reviews')).status === 401);
  rec('コード入力の画面の状態：待機中', (await call(dev, 'GET', '/api/code-state')).json.pending === true);
  rec('誤ったコードは、拒否される', (await call(dev, 'POST', '/api/code-entry', { code: 'Z999' })).status === 401);
  const bad = new Jar(); rec('URLを開いていない端末は、コードを入れられない', (await call(bad, 'POST', '/api/code-entry', { code: cd.code })).status === 401);
  const ok = await call(dev, 'POST', '/api/code-entry', { code: cd.code.toLowerCase() });
  rec('正しいコードで、入室できる（小文字でも可）', ok.status === 200, JSON.stringify(ok.json));
  const me2 = (await call(dev, 'GET', '/api/me')).json;
  rec('入室後：担当者本人として識別され、店舗は、URLの1店舗だけ', me2.role === 'operator' && me2.stores.length === 1 && me2.stores[0].id === sA.id && me2.access.mode === 'code', JSON.stringify(me2.stores));

  // ---- 範囲：許可するAPI・店舗・顧客 ----
  const list = (await call(dev, 'GET', '/api/reviews')).json;
  rec('一覧は、URLの店舗だけ（別店舗・別顧客の口コミがない）', Array.isArray(list) && list.length > 0 && list.every(r => r.store_id === sA.id), JSON.stringify(list.map(r => r.store_name)));
  for (const [m, p] of [['GET', '/api/home'], ['GET', '/api/learning'], ['GET', '/api/admin/access'], ['GET', '/api/admin/overview'], ['POST', '/api/admin/access/urls']])
    rec(`許可外のAPIは拒否（${m} ${p}）`, (await call(dev, m, p, {})).status === 403);
  const rev = (await call(ql, 'GET', '/api/reviews')).json; const other = rev.find(r => r.store_id === sA2.id), hold = rev.find(r => r.store_id === sA.id && r.judgment === 'unclassified');
  if (other) rec('同じ顧客の別店舗の口コミは、開けない（404）', (await call(dev, 'GET', '/api/reviews/' + other.id)).status === 404);
  rec('別店舗への口コミ登録は、拒否される', (await call(dev, 'POST', '/api/reviews', { store_id: sA2.id, star: 5, body: '範囲外の登録' })).status === 404);
  const bRev = (await call(opb, 'GET', '/api/reviews')).json[0]; rec('別顧客の口コミは、開けない', (await call(dev, 'GET', '/api/reviews/' + bRev.id)).status === 404);
  for (const [p, b] of [['/api/reviews/' + (hold?.id || bRev.id) + '/confirm-normal', { revision_id: '00000000-0000-0000-0000-000000000000' }], ['/api/drafts/00000000-0000-0000-0000-000000000000/approve', {}], ['/api/learning/00000000-0000-0000-0000-000000000000/approve', {}]])
    rec('承認・通常の確定・学習の承認は、拒否（' + p.split('/').slice(3, 5).join('/') + '）', (await call(dev, 'POST', p, b)).status === 403);

  // ---- 通常利用の流れ：登録 → 品質責任者が確定（管理）→ 生成・編集・提出（通常）→ 承認は、ログインのみ ----
  const reg = await call(dev, 'POST', '/api/reviews', { store_id: sA.id, star: 5, body: '通常利用の試験です。パスタが美味しく、スタッフも親切でした。' });
  rec('通常利用で、口コミを登録できる', reg.status === 200 && reg.json.id, JSON.stringify(reg.json));
  const rid = reg.json.id;
  rec('通常利用：登録すると、すぐに返信案が3つ出る（分類確認なし）', reg.json.analysis.judgment === 'normal_reply' && !!reg.json.generated && (await call(dev, 'GET', '/api/reviews/' + rid)).json.sets[0].candidates.length === 3, JSON.stringify(reg.json.analysis));
  { const sv = await call(dev, 'POST', '/api/reviews', { store_id: sA.id, star: 1, body: 'ここで食べてから腹痛と下痢が続いています。食中毒だと思います。返金してください。' });
    rec('通常利用：重大案件の疑いは、保留になり、返信案は出ない（生成も拒否される）', sv.json.analysis.judgment === 'quality_review' && !sv.json.generated && (await call(dev, 'POST', `/api/reviews/${sv.json.id}/generate`, {})).status >= 400); }
  const det = (await call(ql, 'GET', '/api/reviews/' + rid)).json;
  rec('品質責任者の手動の確定は、すでに通常のため、何も起きず成功する', (await call(ql, 'POST', `/api/reviews/${rid}/confirm-normal`, { revision_id: det.revisions[0].id })).status === 200);
  rec('通常利用で、返信案を再生成できる', (await call(dev, 'POST', `/api/reviews/${rid}/generate`, {})).status === 200);
  const d2 = (await call(dev, 'GET', '/api/reviews/' + rid)).json; const set = d2.sets[0];
  rec('案を選び、編集・提出できる（担当者本人の記録）', (await call(dev, 'POST', '/api/drafts/select', { set_id: set.id, idx: 1 })).status === 200);
  const d3 = (await call(dev, 'GET', '/api/reviews/' + rid)).json;
  await call(dev, 'POST', `/api/drafts/${d3.draft.id}/edit`, { body: d3.draft.versions.at(-1).body.replace(/^[^。]+。/, '') + '' });
  const sub = await call(dev, 'POST', `/api/drafts/${d3.draft.id}/submit`, { categories: ['EC-5'], severity: 'minor', reason: '試験' });
  rec('提出できる', sub.status === 200, JSON.stringify(sub.json));
  const d4 = (await call(ql, 'GET', '/api/reviews/' + rid)).json;
  rec('作成者は、運用担当者の個人（管理画面側で、同じ担当者として見える）', d4.draft.status === 'awaiting_approval' && d4.draft.involved === false);
  const ap = await call(ql2, 'POST', `/api/drafts/${d4.draft.id}/approve`, { version_id: d4.draft.current_version_id, fingerprint: d4.draft.versions.at(-1).fingerprint });
  rec('承認は、ログインした品質責任者だけが行える', ap.status === 200, JSON.stringify(ap.json));
  rec('学習候補の提案（通常利用）は、できる（確認・承認は、できない）', (await call(dev, 'POST', '/api/learning/propose', { store_id: sA.id, kind: 'avoid_phrase', content: '試験の語句' })).status === 200);

  // ---- 記録・失効・期限 ----
  const ev = (await call(adm, 'GET', '/api/admin/access/events')).json; const kinds = new Set(ev.map(e => e.event));
  rec('アクセスの記録：URL・コードの成功・失敗・拒否が残る', ['url_ok', 'code_ok', 'code_fail'].every(k => kinds.has(k)), [...kinds].join(','));
  rec('記録に、URLの文字列・コードの平文が含まれない', !JSON.stringify(ev).includes(u1.path.slice(3)) && !JSON.stringify(ev).includes(cd.code));
  const re = (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: op1.staff_id, days: 30, reason: '再発行の試験' })).json;
  rec('コードの再発行で、旧コードの端末が、すぐ使えなくなる', (await call(dev, 'GET', '/api/reviews')).status === 401);
  const dev2 = new Jar(); await call(dev2, 'GET', u1.path);
  rec('旧コードは、入力できない／新コードは入力できる', (await call(dev2, 'POST', '/api/code-entry', { code: cd.code })).status === 401 && (await call(dev2, 'POST', '/api/code-entry', { code: re.code })).status === 200);
  const urls = (await call(adm, 'GET', '/api/admin/access')).json.urls; const uid1 = urls.find(u => u.label === '試験端末').id;
  rec('URLを失効すると、入室中の端末が、すぐ使えなくなる', (await call(adm, 'POST', `/api/admin/access/urls/${uid1}/revoke`, { reason: '試験' })).status === 200 && (await call(dev2, 'GET', '/api/reviews')).status === 401);
  const dev3 = new Jar(); const r3 = await call(dev3, 'GET', u1.path);
  rec('失効したURLは、開けない（404）', r3.status === 404);
  rec('文字列を変えたURLは、開けない', (await call(new Jar(), 'GET', '/s/' + 'A'.repeat(43))).status === 404);
  rec('旧URLの文字列が、失効後に、アクセスの記録へ（拒否）', ((await call(adm, 'GET', '/api/admin/access/events')).json).some(e => e.event === 'url_rejected'));
  // ---- 運用担当者が複数の顧客を担当する場合：URLの店舗の範囲を、サーバーが強制する（DBでは強制できない部分の試験）----
  const { execFileSync } = await import('node:child_process');
  const PGBIN = 'C:/Users/info/pgverify/pg_extract/pgsql/bin/psql.exe';
  execFileSync(PGBIN, ['-h', 'localhost', '-p', '54330', '-U', 'postgres', '-d', DBN, '-q', '-c', "select set_config('app.audit_reason','test multi-client',false); insert into staff_assignments(staff_id, client_id) values ('" + op1.staff_id + "'::uuid, '" + sB.client_id + "'::uuid)"], { env: { ...process.env, PGPASSWORD: fs.readFileSync('C:/Users/info/m1dev/pgpass.txt', 'utf8').trim(), PGCLIENTENCODING: 'UTF8' } });
  const uM = (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: '複数顧客の試験' })).json;
  const cM = (await call(adm, 'POST', '/api/admin/access/codes', { staff_id: op1.staff_id, days: 30, reason: '複数顧客の試験' })).json;
  const dm = new Jar(); await call(dm, 'GET', uM.path); const em = await call(dm, 'POST', '/api/code-entry', { code: cM.code });
  rec('複数顧客の担当者：URLの店舗で入室できる', em.status === 200, JSON.stringify(em.json));
  const dmMe = (await call(dm, 'GET', '/api/me')).json;
  rec('複数顧客の担当者：画面に出る店舗は、URLの1店舗だけ', dmMe.stores.length === 1 && dmMe.stores[0].id === sA.id, JSON.stringify(dmMe.stores));
  const dmList = (await call(dm, 'GET', '/api/reviews')).json;
  rec('複数顧客の担当者：一覧に、別顧客の口コミが出ない', dmList.every(r => r.store_id === sA.id));
  rec('複数顧客の担当者：別顧客の口コミは、開けない', (await call(dm, 'GET', '/api/reviews/' + bRev.id)).status === 404);
  rec('複数顧客の担当者：別顧客の店舗へ、口コミを登録できない', (await call(dm, 'POST', '/api/reviews', { store_id: sB.id, star: 5, body: '範囲外' })).status === 404);
  const bDraftId = (await call(opb, 'GET', '/api/reviews')).json.find(r => r.draft_status)?.id;
  if (bDraftId) { const bd = (await call(opb, 'GET', '/api/reviews/' + bDraftId)).json.draft; rec('複数顧客の担当者：別顧客の返信案は、編集・提出できない', (await call(dm, 'POST', '/api/drafts/' + bd.id + '/edit', { body: '範囲外の編集' })).status === 404 && (await call(dm, 'POST', '/api/drafts/' + bd.id + '/submit', { categories: [], severity: null, reason: '' })).status === 404); }
  for (let i = 0; i < 6; i++) await call(new Jar(), 'POST', '/api/code-entry', { code: 'A000' });
  const u2 = (await call(adm, 'POST', '/api/admin/access/urls', { store_id: sA.id, days: 30, reason: '試験' })).json; const p2 = new Jar(); await call(p2, 'GET', u2.path);
  const many = []; for (let i = 0; i < 30; i++) many.push((await call(p2, 'POST', '/api/code-entry', { code: 'B000' })).status);
  rec('コードの入力に、回数・時間の制限はない（30回失敗しても、ロックされない）', many.every(x => x === 401), many.join(','));
  rec('失敗が続いたあとでも、正しいコードで入室できる', (await call(p2, 'POST', '/api/code-entry', { code: cM.code })).status === 200);
  // 期限切れ（DBの期限を過去にして確認：検査用の直接操作）
} catch (e) { rec('試験の実行', false, e.stack); }
finally { srv.kill(); }
const ng = results.filter(x => !x).length; console.log(`通常利用の通し試験：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
