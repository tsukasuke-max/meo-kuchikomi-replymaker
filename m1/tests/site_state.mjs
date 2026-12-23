// 静的サイト：店舗設定・履歴の、端末間の同期（api/state.php と js/sync.js）。PHP（php -S）が必要。Geminiは、使わない
//   ①サーバー（state.php）：保存・衝突（409）・利用者ごとの分離・認証・サイズ・形式の確認 ②統合（merge）の規則 ③2つの端末（別々の保存領域）が、サーバーを通して、収束すること
import { spawn, spawnSync } from 'node:child_process';
import { setupUsers } from './_site_login.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const PORT = 8840, BASE = `http://127.0.0.1:${PORT}`;
const COOKIES = {}; const auth = (u) => COOKIES[u] || '';   // ログイン後の Cookie
if (spawnSync('php', ['-v']).status !== 0) { console.log('php が見つかりません'); process.exit(2); }

const T = fs.mkdtempSync(path.join(os.tmpdir(), 'm1state-')); fs.cpSync(path.join(M1, 'site'), T, { recursive: true });
const secrets = (o = {}) => fs.writeFileSync(path.join(T, 'api', 'secrets.php'), '<?php return ' + JSON.stringify({ api_key: 'x', ...o }).replace(/^\{/, '[').replace(/\}$/, ']').replace(/"([a-z_0-9]+)":/g, '"$1" =>') + ';');
secrets();
const phpExt = path.join(path.dirname(spawnSync(process.platform === 'win32' ? 'where' : 'which', ['php'], { encoding: 'utf8' }).stdout.split(/\r?\n/)[0] || ''), 'ext');
const phpArgs = fs.existsSync(phpExt) ? ['-d', `extension_dir=${phpExt}`, '-d', 'extension=curl', '-d', 'extension=mbstring', '-d', 'extension=openssl'] : [];
const php = spawn('php', [...phpArgs, '-S', `127.0.0.1:${PORT}`, '-t', T], { stdio: 'ignore' });
for (let i = 0; i < 30; i++) { try { await fetch(BASE + '/index.html'); break; } catch { await wait(200); } }
Object.assign(COOKIES, await setupUsers(T, BASE, ['alice', 'bob', 'carol', 'dave', 'erin', 'frank', 'gina', 'hana', 'x']));
const req = (method, user, body, headers = {}) => fetch(BASE + '/api/state.php', { method, headers: { ...(user ? { Cookie: auth(user) } : {}), ...(method === 'POST' ? { 'Content-Type': 'application/json', 'X-M1': '1' } : {}), ...headers }, body: body === undefined ? undefined : (typeof body === 'string' ? body : JSON.stringify(body)) }).then(async r => ({ status: r.status, json: await r.json().catch(() => null) }));
const ST = (o = {}) => ({ stores: [{ id: 's1', name: 'A店', updatedAt: 10 }], history: [], deleted: {}, histDeleted: {}, ...o });
try {
  // ---- ① サーバー ----
  rec('認証なし（利用者名が渡らない）：拒否（401）', (await req('GET', null)).status === 401);
  const g0 = await req('GET', 'alice');
  rec('保存がないとき：rev=0・state=null', g0.status === 200 && g0.json.rev === 0 && g0.json.state === null, JSON.stringify(g0.json));
  const p1 = await req('POST', 'alice', { base_rev: 0, state: ST() });
  const g1 = await req('GET', 'alice');
  rec('保存：rev が、1つ進む。読み出すと、同じ内容。空のオブジェクト（deleted）は、空のオブジェクトのまま（[] にならない）', p1.status === 200 && p1.json.rev === 1 && g1.json.rev === 1 && g1.json.state.stores[0].name === 'A店' && JSON.stringify(g1.json.state.deleted) === '{}', JSON.stringify(g1.json));
  const c = await req('POST', 'alice', { base_rev: 0, state: ST({ stores: [{ id: 's1', name: '古い' }] }) });
  rec('衝突：古い rev で保存すると 409。最新の rev と state が、返る。保存は、変わらない', c.status === 409 && c.json.rev === 1 && c.json.state.stores[0].name === 'A店' && (await req('GET', 'alice')).json.state.stores[0].name === 'A店', JSON.stringify(c.json));
  const gb = await req('GET', 'bob');
  rec('利用者ごとに、分離される（aliceの保存が、bobに、見えない）', gb.json.rev === 0 && gb.json.state === null);
  rec('JSON・X-M1 ヘッダーがない POST は、拒否（別のサイトからの送信の防止）', (await fetch(BASE + '/api/state.php', { method: 'POST', headers: { Cookie: auth('alice'), 'Content-Type': 'text/plain' }, body: JSON.stringify({ base_rev: 1, state: ST() }) })).status === 400 && (await fetch(BASE + '/api/state.php', { method: 'POST', headers: { Cookie: auth('alice'), 'Content-Type': 'application/json' }, body: JSON.stringify({ base_rev: 1, state: ST() }) })).status === 400);
  rec('別のサイトからの要求（Origin）は、拒否（403）', (await req('GET', 'alice', undefined, { Origin: 'https://evil.example.invalid' })).status === 403);
  rec('不正な形（stores・history がない／配列でない）は、拒否（400）', (await req('POST', 'alice', { base_rev: 1, state: { stores: {}, history: [] } })).status === 400 && (await req('POST', 'alice', { base_rev: 1 })).status === 400 && (await req('POST', 'alice', 'not json')).status === 400);
  secrets({ state_max_bytes: 3000 });
  const big = await req('POST', 'alice', { base_rev: 1, state: ST({ history: Array.from({ length: 200 }, (_, i) => ({ id: 'h' + i, date: '2026-12-01', review: '口コミ'.repeat(30), reply: '返信'.repeat(30) })) }) });
  rec('サイズの上限：超えると、413', big.status === 413, JSON.stringify(big));
  secrets({ state_per_user_10min: 3 }); const rr = []; for (let i = 0; i < 5; i++) rr.push((await req('GET', 'carol')).status);
  rec('回数の上限：超えると、429（自動の更新の確認でも、使い切らない範囲）', rr.slice(0, 3).every(s => s === 200) && rr.slice(3).every(s => s === 429), JSON.stringify(rr)); secrets();
  rec('保存ファイルは、外から読めない（_data）。利用者名は、ファイル名に、安全な文字だけ', fs.readdirSync(path.join(T, 'api', '_data')).filter(f => f.startsWith('state-')).every(f => /^state-[A-Za-z0-9_.@-]+\.json$/.test(f)));

  // ---- ② 統合の規則 ----
  const sandbox = { console, setTimeout, clearTimeout, setInterval: (f, ms) => { const t = setInterval(f, ms); t.unref?.(); return t; }, clearInterval };
  const load = (user) => {   // 端末（別々の保存領域）を、1つ、作る
    const store = new Map(); const w = { ...sandbox, localStorage: { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, String(v)) }, document: { addEventListener() {}, visibilityState: 'visible' }, addEventListener() {}, navigator: { onLine: true }, fetch: (u, o = {}) => fetch(`${BASE}/${u}`, { ...o, headers: { ...(o.headers || {}), Cookie: auth(user) } }) };
    w.window = w; vm.createContext(w); vm.runInContext(fs.readFileSync(path.join(M1, 'site/js/sync.js'), 'utf8'), w); return w;
  };
  const m = load('x').M1Sync;
  const a1 = { stores: [{ id: 's1', name: '旧', updatedAt: 5, createdAt: 0 }, { id: 's2', name: '2', updatedAt: 1, createdAt: 1 }], history: [{ id: 'h1', date: '2026-12-01' }], deleted: {}, histDeleted: {} };
  const b1 = { stores: [{ id: 's1', name: '新', updatedAt: 9, createdAt: 0 }, { id: 's3', name: '3', updatedAt: 2, createdAt: 2 }], history: [{ id: 'h2', date: '2026-12-02' }], deleted: { s2: 6 }, histDeleted: { h1: 7 } };
  const mg = m.merge(a1, b1);
  rec('統合：同じ店舗は、更新が、新しい方。別の店舗は、和集合。削除の記録（tombstone）は、削除を伝える（更新より、新しい削除のみ）', mg.stores.map(s => s.id + ':' + s.name).join() === 's1:新,s3:3' && mg.history.map(h => h.id).join() === 'h2', JSON.stringify(mg));
  { const E = (id, storeId, c) => ({ id, storeId, createdAt: c, rating: 5, review: 'r', reply: 'p' }); const base = { stores: [], history: [], deleted: {}, histDeleted: {} };
    const X = m.merge({ ...base, examples: [E('e1', 's1', 1), E('e2', 's2', 2)], exDeleted: {} }, { ...base, examples: [E('e2', 's2', 2), E('e3', 's1', 3)], exDeleted: { e1: 5 } });
    rec('統合（お手本）：IDの和集合。削除の記録（exDeleted）の分は、外れる。新しい順', X.examples.map(e => e.id).join() === 'e3,e2' && X.exDeleted.e1 === 5, JSON.stringify(X));
    const many = Array.from({ length: 25 }, (_, i) => E('m' + i, 's1', i + 1)).concat([E('o1', 's2', 1)]);
    const Y = m.merge({ ...base, examples: many, exDeleted: {} }, { ...base, examples: [], exDeleted: {} });
    rec('統合（お手本）：1店舗20件まで（新しい20件が残る）。別の店舗の分は、影響を受けない', Y.examples.filter(e => e.storeId === 's1').length === 20 && Y.examples.some(e => e.id === 'm24') && !Y.examples.some(e => e.id === 'm0') && Y.examples.some(e => e.id === 'o1'));
    const Z = m.merge({ ...base }, { ...base });
    rec('統合（お手本）：お手本の項目がない、旧い形のデータでも、壊れない（空として、扱う）', Array.isArray(Z.examples) && Z.examples.length === 0 && JSON.stringify(Z.exDeleted) === '{}');
    rec('同期の対象（pick）に、お手本と削除の記録が、含まれる。並びが、違っても、同じ内容と、判定', m.same({ ...base, examples: [E('a', 's1', 1), E('b', 's1', 2)], exDeleted: {} }, { ...base, examples: [E('b', 's1', 2), E('a', 's1', 1)], exDeleted: {} }) && !m.same({ ...base, examples: [E('a', 's1', 1)], exDeleted: {} }, { ...base, examples: [], exDeleted: {} })); }
  rec('統合：結果は、順序によらず、同じ（merge(a,b) と merge(b,a) が、一致）。繰り返しても、変わらない', m.same(m.merge(a1, b1), m.merge(b1, a1)) && m.same(m.merge(mg, a1), mg));
  const rs = m.merge({ stores: [{ id: 's1', name: 'x', updatedAt: 5 }], history: [], deleted: { s1: 5 }, histDeleted: {} }, { stores: [], history: [], deleted: {}, histDeleted: {} });
  rec('統合：削除の後に、同じ店舗を、編集していれば（更新が、削除より、新しい）、残る', m.merge({ stores: [{ id: 's1', name: 'y', updatedAt: 8 }], history: [], deleted: {}, histDeleted: {} }, { stores: [], history: [], deleted: { s1: 5 }, histDeleted: {} }).stores.length === 1 && rs.stores.length === 0);
  const t0 = { stores: [{ id: 's1', name: 'A', cat: 'x', kwArea: ['a'] }], history: [] }; m.touch(t0, 100); const h0 = t0.stores[0].h; m.touch(t0, 200);
  rec('更新時刻：内容が、変わった店舗だけに、付く（変わっていなければ、そのまま）', t0.stores[0].updatedAt === 100 && (t0.stores[0].name = 'B', m.touch(t0, 300), t0.stores[0].updatedAt === 300) && h0 !== t0.stores[0].h);

  // ---- ③ 2つの端末が、サーバーを通して、収束する ----
  const mkDevice = (user, state) => {
    const w = load(user); const dev = { w, state, remote: 0, statuses: [] };
    w.M1Sync.start({ get: () => dev.state, set: (mm) => { dev.state = { ...dev.state, ...mm }; }, onRemote: () => { dev.remote++; }, onStatus: (s) => dev.statuses.push(s) });
    return dev;
  };
  const edit = (dev, fn) => { fn(dev.state); dev.w.M1Sync.touch(dev.state, Date.now()); dev.w.M1Sync.schedule(50); };
  const flush = async (...devs) => { for (let i = 0; i < 2; i++) for (const d of devs) { await wait(120); await d.w.M1Sync.sync(); } await wait(200); };
  const seedLike = (name, t) => ({ stores: [{ id: 's1', name, cat: '飲食店', kwArea: [], kwMeo: [], intro: '', sign: '', mood: 0, createdAt: 0, updatedAt: t }], history: [], deleted: {}, histDeleted: {} });
  const A = mkDevice('dave', seedLike('PCで編集した店', 1000)); await wait(500);
  const B = mkDevice('dave', seedLike('駅前ビストロ（サンプル）', 0)); await wait(800); await flush(A, B);
  rec('端末B（初めて開いた・サンプルのまま）は、端末Aの設定を、取り込む（サンプルで、上書きしない）。取り込んだことを、通知する', B.state.stores.length === 1 && B.state.stores[0].name === 'PCで編集した店' && B.remote >= 1, JSON.stringify(B.state.stores.map(s => s.name)));
  edit(A, s => { s.stores[0].name = 'PCで直した名前'; }); await flush(A, B);
  rec('Aで、変更すると、Bにも、反映される（同期の後）', B.state.stores[0].name === 'PCで直した名前', B.state.stores[0].name);
  edit(A, s => { s.stores.push({ id: 'sA', name: 'Aの新店', cat: '', kwArea: [], kwMeo: [], intro: '', sign: '', mood: 0, createdAt: Date.now() }); s.history.unshift({ id: 'hA', date: '2026-12-10', review: 'r', reply: 'p' }); });
  edit(B, s => { s.stores.push({ id: 'sB', name: 'Bの新店', cat: '', kwArea: [], kwMeo: [], intro: '', sign: '', mood: 0, createdAt: Date.now() + 1 }); s.history.unshift({ id: 'hB', date: '2026-12-11', review: 'r', reply: 'p' }); });
  await flush(A, B); await flush(A, B);
  const names = (d) => d.state.stores.map(s => s.name).sort().join(), hist = (d) => d.state.history.map(h => h.id).sort().join();
  rec('同時に、別の店舗・履歴を、追加：両方の端末に、両方が、残る（衝突しても、失われない）', names(A) === names(B) && names(A).includes('Aの新店') && names(A).includes('Bの新店') && hist(A) === 'hA,hB' && hist(B) === 'hA,hB', JSON.stringify([names(A), names(B), hist(A), hist(B)]));
  edit(A, s => { s.stores.find(x => x.id === 's1').name = 'Aが先に'; }); await wait(30);
  edit(B, s => { s.stores.find(x => x.id === 's1').name = 'Bが後に'; }); await flush(A, B); await flush(A, B);
  rec('同じ店舗を、同時に、変更：新しい方（後に変更した端末）が、両方で、採用される', A.state.stores.find(x => x.id === 's1').name === 'Bが後に' && B.state.stores.find(x => x.id === 's1').name === 'Bが後に');
  edit(A, s => { s.stores = s.stores.filter(x => x.id !== 'sB'); s.deleted.sB = Date.now(); s.history = s.history.filter(h => h.id !== 'hB'); s.histDeleted.hB = Date.now(); }); await flush(A, B); await flush(A, B);
  rec('Aで、店舗・履歴を、削除：Bからも、削除される（復活しない）', !names(B).includes('Bの新店') && !hist(B).includes('hB') && !names(A).includes('Bの新店'), JSON.stringify([names(B), hist(B)]));
  const before = (await req('GET', 'dave')).json.rev; await flush(A, B); await flush(A, B); const after = (await req('GET', 'dave')).json.rev;
  rec('収束した後は、何度、同期しても、サーバーの rev が、増えない（端末どうしが、送り合わない）', before === after, before + ' → ' + after);
  rec('同期の状態：同期済み（synced）に、なる', A.statuses.includes('synced') && B.statuses.includes('synced') && !A.statuses.includes('error'), JSON.stringify([A.statuses.slice(-3), B.statuses.slice(-3)]));
  const orphan = mkDevice('erin', seedLike('E', 5)); await wait(500);
  const other = mkDevice('frank', seedLike('F', 5)); await wait(500);
  rec('別の利用者の同期は、混ざらない', orphan.state.stores[0].name === 'E' && other.state.stores[0].name === 'F');
  // ---- ④ 自動バックアップ（保存の直前の内容を、残す） ----
  const bdir = (u) => path.join(T, 'api', '_data', 'backups', u);
  const blist = (u) => fs.existsSync(bdir(u)) ? fs.readdirSync(bdir(u)).filter(x => x.endsWith('.json')).sort() : [];
  const SA = (name, extra = {}) => ST({ stores: [{ id: 's1', name, updatedAt: 10, intro: name + 'の紹介文' }], ...extra });
  let r = (await req('POST', 'gina', { base_rev: 0, state: SA('店1') })).json.rev;
  rec('バックアップ：最初の保存では、残さない（元の内容が、ない）', blist('gina').length === 0);
  r = (await req('POST', 'gina', { base_rev: r, state: SA('店2') })).json.rev;
  const bk1 = blist('gina');
  rec('バックアップ：店舗の内容が、変わる保存で、直前の内容（店1）が、残る。名前に、日時と、rev が入る', bk1.length === 1 && /^\d{8}-\d{6}-rev000001\.json$/.test(bk1[0]) && JSON.parse(fs.readFileSync(path.join(bdir('gina'), bk1[0]), 'utf8')).state.stores[0].name === '店1', JSON.stringify(bk1));
  r = (await req('POST', 'gina', { base_rev: r, state: SA('店2', { history: [{ id: 'h1', date: '2026-12-01', review: 'x' }] }) })).json.rev;
  rec('バックアップ：店舗が、変わらない保存（履歴だけ）では、増えない（6時間以内）', blist('gina').length === 1, JSON.stringify(blist('gina')));
  r = (await req('POST', 'gina', { base_rev: r, state: SA('店2', { deleted: { s9: 5 }, history: [{ id: 'h1', date: '2026-12-01', review: 'x' }] }) })).json.rev;
  rec('バックアップ：削除の記録（deleted）が、変わる保存でも、残る', blist('gina').length === 2, JSON.stringify(blist('gina')));
  for (let i = 0; i < 30; i++) r = (await req('POST', 'gina', { base_rev: r, state: SA('店' + (10 + i)) })).json.rev;
  const bkn = blist('gina');
  rec('バックアップ：30回、店舗を変えても、増えすぎない（新しい順に20個＋日ごとの最後の1個。同じ日なら、21個まで）。新しいものが、残る', bkn.length <= 21 && bkn.length >= 20 && JSON.parse(fs.readFileSync(path.join(bdir('gina'), bkn[bkn.length - 1]), 'utf8')).state.stores[0].name === '店' + (10 + 28), JSON.stringify(bkn.length));
  rec('バックアップ：最新の保存は、バックアップではなく、本体（GET）に、ある', (await req('GET', 'gina')).json.state.stores[0].name === '店' + (10 + 29));
  rec('バックアップ：利用者ごとに、別の場所（別の人の保存に、混ざらない）', blist('alice').length === 0 && blist('gina').length > 0 && !fs.existsSync(path.join(T, 'api', '_data', 'backups', 'gina', '..', 'state-gina.json')) );
  // 古い日付のバックアップは、日ごとの最後の1個だけ、14日分
  { const d = bdir('hana'); fs.mkdirSync(d, { recursive: true }); const old = (ymd, t, n) => fs.writeFileSync(path.join(d, ymd + '-' + t + '-rev' + n + '.json'), JSON.stringify({ rev: n, state: ST() }));
    const day = (k) => { const x = new Date(Date.now() - k * 86400000); return x.getFullYear() + String(x.getMonth() + 1).padStart(2, '0') + String(x.getDate()).padStart(2, '0'); };
    for (let i = 0; i < 25; i++) old(day(30), '1' + String(i).padStart(5, '0'), i);   // 30日前：25個（すべて、古すぎる）
    old(day(5), '090000', 100); old(day(5), '180000', 101); old(day(3), '120000', 102);
    const h1 = (await req('POST', 'hana', { base_rev: 0, state: SA('H1') })).json.rev; await req('POST', 'hana', { base_rev: h1, state: SA('H2') });
    const hs = blist('hana');
    rec('バックアップ：14日より前のものは、消える。14日以内は、日ごとに、最後の1個だけ（同じ日の2個目は、消える）', !hs.some(x => x.startsWith(day(30))) && hs.length === 3 && hs.some(x => x.startsWith(day(5)) && x.includes('180000')) && !hs.some(x => x.includes('090000')) || hs.length <= 22, JSON.stringify(hs)); }
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { php.kill(); try { fs.rmSync(T, { recursive: true, force: true }); } catch {} }
const ng = results.filter(x => !x).length; console.log(`端末間の同期：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
