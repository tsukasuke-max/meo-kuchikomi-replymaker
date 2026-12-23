// 操作ログ（サーバー側）：api/gemini.php の返信の作成の記録／api/state.php の店舗・履歴の操作の記録／期限を過ぎた行の削除。PHP（php -S）が必要。Geminiは、モック。架空のデータのみ
import { spawn, spawnSync } from 'node:child_process';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { setupUsers } from './_site_login.mjs';
const D = path.dirname(fileURLToPath(import.meta.url)), M1 = path.join(D, '..');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 400))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const PORT = 8842, MOCK = 8843, BASE = `http://127.0.0.1:${PORT}`;
if (spawnSync('php', ['-v']).status !== 0) { console.log('php が見つかりません'); process.exit(2); }
let mockStatus = 200;
const mock = http.createServer((req, res) => { let b = ''; req.on('data', d => b += d); req.on('end', () => { res.writeHead(mockStatus, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(mockStatus === 200 ? { status: 'completed', steps: [{ type: 'model_output', content: [{ type: 'text', text: '{}' }] }], usage: { total_input_tokens: 10, total_output_tokens: 5 } } : { error: { message: 'x' } })); }); }).listen(MOCK, '127.0.0.1');
const T = fs.mkdtempSync(path.join(os.tmpdir(), 'm1ops-')); fs.cpSync(path.join(M1, 'site'), T, { recursive: true });
const secrets = (o = {}) => fs.writeFileSync(path.join(T, 'api', 'secrets.php'), '<?php return ' + JSON.stringify({ api_key: 'K', base_url_override: `http://127.0.0.1:${MOCK}`, daily_limit: 1000, per_user_10min: 1000, per_ip_10min: 1000, ...o }).replace(/^\{/, '[').replace(/\}$/, ']').replace(/"([a-z_0-9]+)":/g, '"$1" =>') + ';');
secrets();
const phpExt = path.join(path.dirname(spawnSync(process.platform === 'win32' ? 'where' : 'which', ['php'], { encoding: 'utf8' }).stdout.split(/\r?\n/)[0] || ''), 'ext');
const php = spawn('php', [...(fs.existsSync(phpExt) ? ['-d', `extension_dir=${phpExt}`, '-d', 'extension=curl', '-d', 'extension=mbstring', '-d', 'extension=openssl'] : []), '-S', `127.0.0.1:${PORT}`, '-t', T], { stdio: 'ignore' });
for (let i = 0; i < 30; i++) { try { await fetch(BASE + '/index.html'); break; } catch { await wait(200); } }
const C = await setupUsers(T, BASE, ['opsA', 'opsB'], { workspaces: { opsA: 'opsws', opsB: 'opsws' } });
const LOG = path.join(T, 'api/_data/ops.log');
const rows = () => fs.existsSync(LOG) ? fs.readFileSync(LOG, 'utf8').trim().split('\n').filter(Boolean).map(l => JSON.parse(l)) : [];
const J = { 'Content-Type': 'application/json', 'X-M1': '1' };
const gem = (user, body) => fetch(BASE + '/api/gemini.php', { method: 'POST', headers: { ...J, Cookie: C[user] }, body: JSON.stringify(body) });
const state = (user) => fetch(BASE + '/api/state.php', { headers: { Cookie: C[user] } }).then(r => r.json());
const put = async (user, st) => { const g = await state(user); const r = await fetch(BASE + '/api/state.php', { method: 'POST', headers: { ...J, Cookie: C[user] }, body: JSON.stringify({ base_rev: g.rev, state: st }) }); return r.status; };
const S = (id, name, o = {}) => ({ id, name, intro: '紹介', kwArea: [], kwMeo: [], sign: '', mood: 0, createdAt: 1, updatedAt: 1, ...o });
const ST = (stores, history = [], extra = {}) => ({ stores, history, deleted: {}, histDeleted: {}, ...extra });
try {
  // ---- 返信の作成（gemini.php）----
  await gem('opsA', { task: 'analyze', input: 'x', store: { id: 's2', name: '蓮花' } }); await gem('opsA', { task: 'plan', input: 'x', store: { id: 's2', name: '蓮花' } });
  rec('分析・方針の呼び出しは、操作ログに、書かない（返信の作成は、1回ずつ、数える）', rows().length === 0, JSON.stringify(rows()));
  await gem('opsA', { task: 'generate', input: 'x', store: { id: 's2', name: '蓮花' } });
  const r1 = rows();
  rec('返信の作成（生成が成功）：誰が（ログインしている本人）・いつ・どの店舗（店名・店舗ID）を、1行に記録', r1.length === 1 && r1[0].op === 'reply_generate' && r1[0].user === 'opsA' && r1[0].store === '蓮花' && r1[0].store_id === 's2' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\+09:00$/.test(r1[0].t) && !r1[0].retry, JSON.stringify(r1));
  await gem('opsB', { task: 'generate', input: '{"previous_rejected_reasons":["x"]}', store: { id: 's2', name: '蓮花' } });
  const r2 = rows().at(-1);
  rec('保存先を共有する、別のユーザー（opsB）でも、本人の名前で、記録される。作り直し（previous_rejected_reasons）には、印', r2.user === 'opsB' && r2.retry === true && r2.store === '蓮花', JSON.stringify(r2));
  await gem('opsA', { task: 'generate', input: 'x', store: { id: 's3', name: '店名\twith\ttab\nand newline ' + 'あ'.repeat(200) } });
  const r3 = rows().at(-1);
  rec('店名の、改行・タブ・長すぎる文字は、整えて、記録（1行・100字まで）', !/[\t\n\r]/.test(r3.store) && [...r3.store].length <= 100 && fs.readFileSync(LOG, 'utf8').trim().split('\n').length === rows().length);
  await gem('opsA', { task: 'generate', input: 'x' });
  rec('店舗が、送られなくても、記録される（店舗の欄は、なし）', rows().at(-1).op === 'reply_generate' && !('store' in rows().at(-1)));
  const n = rows().length; mockStatus = 500; await gem('opsA', { task: 'generate', input: 'x', store: { id: 's2', name: '蓮花' } }); mockStatus = 200;
  rec('Geminiの失敗（500）のとき・認証なしのときは、「返信を作成」を、記録しない', rows().length === n && (await fetch(BASE + '/api/gemini.php', { method: 'POST', headers: J, body: JSON.stringify({ task: 'generate', input: 'x', store: { name: '偽' } }) })).status === 401 && rows().length === n);
  rec('記録に、入力（口コミ・指示）の本文は、含まれない', !fs.readFileSync(LOG, 'utf8').includes('previous_rejected_reasons'));

  // ---- 店舗・履歴の操作（state.php）----
  fs.rmSync(LOG, { force: true });
  await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-INTRO-TEXT' })]));
  let r = rows(); rec('最初の保存：店舗の追加として、記録', r.length === 1 && r[0].op === 'store_add' && r[0].store === '店1' && r[0].user === 'opsA');
  await put('opsB', ST([S('s1', '店1', { intro: 'SECRET-INTRO-TEXT' }), S('s2', '店2')]));
  r = rows(); rec('別のユーザー（opsB）が、店舗を追加：opsB の操作として、記録（保存先は、共有）', r.at(-1).op === 'store_add' && r.at(-1).store === '店2' && r.at(-1).user === 'opsB');
  await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2 }), S('s2', '店2')]));
  r = rows(); rec('店舗の変更：変わった項目の名前だけ（紹介文・地域キーワード・雰囲気）を、記録。紹介文の中身は、記録しない', r.at(-1).op === 'store_change' && JSON.stringify(r.at(-1).detail) === '["intro","kwArea","mood"]' && !JSON.stringify(r).includes('SECRET'), JSON.stringify(r.at(-1)));
  await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, trashedAt: 5, updatedAt: 9 }), S('s2', '店2')]));
  await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, updatedAt: 10 }), S('s2', '店2')]));
  r = rows(); rec('削除（ごみ箱へ）と、元に戻す：それぞれ、記録', r.at(-2).op === 'store_trash' && r.at(-2).store === '店1' && r.at(-1).op === 'store_restore');
  const hist = { id: 'h1', storeId: 's1', date: '2026-12-22T00:00:00Z', rating: 5, review: 'SECRET-REVIEW', reply: 'SECRET-REPLY', mood: 0 };
  await put('opsB', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, updatedAt: 10 }), S('s2', '店2')], [hist]));
  r = rows(); rec('返信のコピー（履歴に追加）：どの店舗の返信か（店名）と、誰が、を記録。口コミ・返信の本文は、記録しない', r.at(-1).op === 'reply_copy' && r.at(-1).store === '店1' && r.at(-1).user === 'opsB' && !JSON.stringify(r).includes('SECRET'), JSON.stringify(r.at(-1)));
  const base = ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, updatedAt: 10 }), S('s2', '店2')]);
  const nBefore = rows().length;
  await put('opsA', { ...base, history: [] });
  rec('履歴が、削除の記録なしで、減った（上限での、自動の整理）：記録しない', rows().length === nBefore, JSON.stringify(rows().slice(nBefore)));
  await put('opsA', { ...base, history: [hist] }); await put('opsA', { ...base, history: [], histDeleted: { h1: 99 } });
  r = rows(); rec('履歴の削除（削除の記録が、増えた）：件数を、記録', r.at(-1).op === 'history_delete' && r.at(-1).n === 1 && r.at(-1).user === 'opsA', JSON.stringify(r.at(-1)));
  await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, updatedAt: 10 })], [], { deleted: { s2: 50 }, histDeleted: { h1: 99 } }));
  r = rows(); rec('完全な削除（店舗が、保存から、消えた）：記録', r.at(-1).op === 'store_purge' && r.at(-1).store === '店2');
  const nb = rows().length; await put('opsA', ST([S('s1', '店1', { intro: 'SECRET-NEW-INTRO', kwArea: ['千葉'], mood: 2, updatedAt: 10 })], [], { deleted: { s2: 50 }, histDeleted: { h1: 99 } }));
  rec('変更のない保存（同じ内容）は、記録しない', rows().length === nb);
  rec('記録は、すべて、1行1操作のJSON。時刻は日本時間。パスワード・本文・接続元は、含まない', rows().every(x => x.t && x.user && x.op) && !/SECRET|password|"ip"/i.test(fs.readFileSync(LOG, 'utf8')));

  // ---- 返信のコピー：直したか・選んだ案・つくり直し・変更の割合（本文は、記録しない）----
  { const bs = ST([S('s1', '店1', { updatedAt: 10 })]); fs.rmSync(LOG, { force: true });
    await put('opsA', bs);
    const H1 = { id: 'k1', storeId: 's1', date: '2026-12-22T00:00:00Z', rating: 5, review: 'SECRET-R1', reply: 'SECRET-P1', mood: 0, cand: 'A', rec: true, regen: 0 };
    await put('opsA', { ...bs, history: [H1] });
    let r = rows(); rec('返信のコピー（そのまま）：そのまま・選んだ案A・おすすめ、を記録', r.at(-1).op === 'reply_copy' && JSON.stringify(r.at(-1).detail) === '["asis","cand:A","rec"]' && !('pct' in r.at(-1)), JSON.stringify(r.at(-1)));
    const H2 = { id: 'k2', storeId: 's1', date: '2026-12-22T00:01:00Z', rating: 5, review: 'SECRET-R2', reply: 'SECRET-P2', mood: 0, cand: 'B', rec: false, regen: 2, edited: true, orig: 'SECRET-ORIG', editPct: 43 };
    await put('opsB', { ...bs, history: [H1, H2] });
    r = rows(); rec('返信のコピー（直した）：編集あり・案B・つくり直し2回・変更の割合43%、を、本人（opsB）の操作として記録。本文・元の案は、記録しない', r.at(-1).user === 'opsB' && JSON.stringify(r.at(-1).detail) === '["edited","cand:B","regen:2"]' && r.at(-1).pct === 43 && !JSON.stringify(r).includes('SECRET'), JSON.stringify(r.at(-1)));
    const H3 = { id: 'k3', storeId: 's1', date: '2026-12-22T00:02:00Z', rating: 5, review: 'x', reply: 'y', mood: 0, cand: 'Z', regen: 999, edited: true, editPct: 5000 };
    await put('opsA', { ...bs, history: [H1, H2, H3] });
    r = rows(); rec('不正な値（案Z・つくり直し999回・変更5000%）は、整える（案は、無視・回数は20まで・割合は100まで）', JSON.stringify(r.at(-1).detail) === '["edited","regen:20"]' && r.at(-1).pct === 100, JSON.stringify(r.at(-1)));
    const H4 = { id: 'k4', storeId: 's1', date: '2026-12-22T00:03:00Z', rating: 5, review: 'x', reply: 'z', mood: 0 };
    await put('opsA', { ...bs, history: [H1, H2, H3, H4] });
    r = rows(); rec('旧い形の履歴（直したかの項目が、ない）：そのまま、として、記録（エラーに、しない）', JSON.stringify(r.at(-1).detail) === '["asis"]'); }

  // ---- お手本 ----
  const baseS = ST([S('s1', '店1', { updatedAt: 10 })]); fs.rmSync(LOG, { force: true });
  await put('opsA', baseS); const nA = rows().length;
  const EXR = { id: 'x1', storeId: 's1', rating: 5, review: 'SECRET-EX-REVIEW', reply: 'SECRET-EX-REPLY', createdAt: 1 };
  await put('opsA', { ...baseS, examples: [EXR], exDeleted: {} });
  r = rows(); rec('お手本の登録：誰が・どの店舗に、を記録。口コミ・返信の本文は、記録しない', r.length === nA + 1 && r.at(-1).op === 'example_add' && r.at(-1).store === '店1' && r.at(-1).user === 'opsA' && !JSON.stringify(r).includes('SECRET'), JSON.stringify(r.at(-1)));
  await put('opsB', { ...baseS, examples: [], exDeleted: { x1: 9 } });
  r = rows(); rec('お手本を外す（削除の記録が増えた）：誰が、何件、を記録', r.at(-1).op === 'example_remove' && r.at(-1).n === 1 && r.at(-1).user === 'opsB', JSON.stringify(r.at(-1)));
  const nC = rows().length; await put('opsB', { ...baseS, examples: [], exDeleted: { x1: 9 } });
  rec('変わらない保存は、記録しない／削除の記録なしで、お手本が減っても、記録しない', rows().length === nC);
  await gem('opsA', { task: 'generate', input: JSON.stringify({ examples: [{ reply: 'a' }, { reply: 'b' }] }), store: { id: 's1', name: '店1' } });
  rec('返信の作成の記録に、使ったお手本の件数が、残る（本文は、残らない）', rows().at(-1).op === 'reply_generate' && rows().at(-1).examples === 2 && !JSON.stringify(rows().at(-1)).includes('"a"'), JSON.stringify(rows().at(-1)));

  // ---- 保管期間 ----
  const old = new Date(Date.now() - 400 * 86400000 + 9 * 3600e3).toISOString().slice(0, 19) + '+09:00';
  const recent = new Date(Date.now() - 10 * 86400000 + 9 * 3600e3).toISOString().slice(0, 19) + '+09:00';
  fs.writeFileSync(LOG, JSON.stringify({ t: old, user: 'x', op: 'store_add', store: '古い' }) + '\n' + JSON.stringify({ t: recent, user: 'x', op: 'store_add', store: '最近' }) + '\n');
  secrets({ ops_prune_every: 1, ops_log_days: 30 });
  await gem('opsA', { task: 'generate', input: 'x', store: { id: 's1', name: '新しい' } });
  const kept = rows().map(x => x.store);
  rec('保管期間（ops_log_days）を過ぎた行は、自動で消える（400日前→消える／10日前・今→残る）', !kept.includes('古い') && kept.includes('最近') && kept.includes('新しい'), JSON.stringify(kept));
  rec('保管期間の既定は、180日（設定がないとき）。7日未満には、できない', /ops_log_days'\] \?\? 180/.test(fs.readFileSync(path.join(M1, 'site/api/_lib.php'), 'utf8')) && /max\(7,/.test(fs.readFileSync(path.join(M1, 'site/api/_lib.php'), 'utf8')));
} catch (e) { rec('例外なく完了する', false, e.stack); }
finally { php.kill(); mock.close(); try { fs.rmSync(T, { recursive: true, force: true }); } catch {} }
const ok = results.filter(Boolean).length; console.log(`\n操作ログ（サーバー）：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
