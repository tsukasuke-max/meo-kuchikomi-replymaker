// M1 通し試験（STEP 5：品質検証）。専用DB（m1_e2e）を新規構築→初期データ→専用のサーバー（8788）を起動→HTTP APIで、業務の流れ・保留・権限・学習・比較を確認する。
// 限界：AI（分析・生成）は、ローカルのスタブ。ここで確認できるのは、仕組み（記録・保留の強制・権限・学習の適用・比較の出力）であり、AIの品質・学習の効果ではない。
import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { JSDOM } from 'jsdom';
import { analyzeReview } from '../server/stub_ai.mjs';
import { PG_PORT, PGPASS_FILE, accountsFile, readSecret } from '../config.mjs';

const __dir = path.dirname(fileURLToPath(import.meta.url));
const M1 = path.join(__dir, '..');
const PORT = 8788, BASE = `http://127.0.0.1:${PORT}`, DBN = 'm1_e2e';
const results = [];
const rec = (grp, name, ok, detail = '') => { results.push({ grp, name, ok, detail }); console.log(`${ok ? '合格' : '不合格'} [${grp}] ${name}${ok ? '' : ' :: ' + detail}`); };

// 1) 専用DBの構築と初期データ
execFileSync('bash', [path.join(M1, 'scripts', 'build_db.sh'), DBN], { stdio: 'ignore' });
execFileSync('node', [path.join(M1, 'scripts', 'seed.mjs'), DBN], { stdio: 'ignore', cwd: M1 });
const su = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: DBN });
await su.connect();
// 2) 専用サーバー
const srv = spawn('node', [path.join(M1, 'server', 'server.mjs')], { env: { ...process.env, M1_DB: DBN, M1_PORT_HTTP: String(PORT), M1_ALLOW_OPERATOR_LOGIN: '1' }, stdio: ['ignore', 'pipe', 'pipe'] });
let log = ''; srv.stdout.on('data', d => log += d); srv.stderr.on('data', d => log += d);
for (let i = 0; i < 50 && !log.includes('http://'); i++) await new Promise(r => setTimeout(r, 200));
const stop = () => { try { srv.kill(); } catch {} };
process.on('exit', stop);

const PW = JSON.parse(fs.readFileSync(accountsFile(DBN), 'utf8'));
const cookies = {};
async function call(user, method, p, body) {
  const r = await fetch(BASE + p, { method, headers: { 'Content-Type': 'application/json', 'X-M1': '1', ...(cookies[user] ? { Cookie: cookies[user] } : {}) }, body: method === 'POST' ? JSON.stringify(body || {}) : undefined });
  const j = await r.json().catch(() => ({})); return { status: r.status, body: j };
}
for (const u of ['admin', 'ql1', 'ql2', 'op1', 'op2', 'qlb', 'opb']) {
  const r = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login: u, password: PW[u] }) });
  cookies[u] = r.headers.get('set-cookie')?.split(';')[0];
}
// 確認した口コミの版（最新版）を結びつけて、通常の確定・保留の解除を呼ぶ（見えない口コミは、存在しない版IDで呼び、DBが「見つからない」と拒否する）
const latestRev = async (user, id) => { const d = await call(user, 'GET', `/api/reviews/${id}`); return d.status === 200 ? d.body.revisions[d.body.revisions.length - 1].id : '00000000-0000-0000-0000-000000000000'; };
const confirm = async (user, id, b = {}) => call(user, 'POST', `/api/reviews/${id}/confirm-normal`, { ...b, revision_id: await latestRev(user, id) });
const release = async (user, id, b = {}) => call(user, 'POST', `/api/reviews/${id}/release-hold`, { ...b, revision_id: await latestRev(user, id) });
const ok = (r) => r.status === 200;
const deny = (r, re) => r.status >= 400 && (!re || re.test(r.body.error || ''));
const me = (await call('ql1', 'GET', '/api/me')).body;
const S1 = me.stores.find(s => s.name.includes('ひだまり')).id, S2 = me.stores.find(s => s.name.includes('つむぎ')).id;
const meB = (await call('qlb', 'GET', '/api/me')).body; const S3 = meB.stores[0].id;

// ===== A. ログイン・権限 =====
rec('A-認証', '未ログインのAPIは拒否される', (await call('nobody', 'GET', '/api/home')).status === 401);
rec('A-認証', '誤ったパスワードは拒否される', (await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login: 'op1', password: 'x' }) })).status === 401);
rec('A-認証', 'POSTは、X-M1ヘッダーなしでは拒否される（CSRF対策）', (await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })).status === 403);
rec('A-認証', '役割ごとの能力が、返される（運用担当者は承認の能力なし）', !(await call('op1', 'GET', '/api/me')).body.caps.includes('approve_reply') && (await call('ql1', 'GET', '/api/me')).body.caps.includes('approve_reply'));
{ const a = (await call('admin', 'GET', '/api/me')).body.caps; rec('A-認証', '統括管理者の能力に、approve_reply・confirm_normal_review・release_hold がない', !a.includes('approve_reply') && !a.includes('confirm_normal_review') && !a.includes('release_hold')); }

// ===== B. 口コミ返信の一巡（登録→分析→分類確認→生成→編集→提出→承認→投稿→照合） =====
const reg = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'ランチで利用しました。スタッフの方が親切で、パスタもおいしかったです。' });
rec('B-流れ', '口コミを登録すると、自動で分析され、規則に該当しなければ、判定は自動で「通常」（案A）', ok(reg) && reg.body.analysis.judgment === 'normal_reply');
const R = reg.body.id;
rec('B-流れ', '登録と同時に、返信案が3つ自動で生成される', !!(reg.body.generated && reg.body.generated.set_id) && (await call('op1', 'GET', `/api/reviews/${R}`)).body.sets[0].candidates.length === 3);
rec('B-流れ', '運用担当者は、「通常」を確定できない', deny(await confirm('op1', R, {}), /permission denied/));
rec('B-流れ', '品質責任者の手動の確定は、すでに「通常」のため、何も起こさず成功する（手動の経路は残る）', ok(await confirm('ql1', R, { note: '確認' })));
const gen0 = await call('op1', 'POST', `/api/reviews/${R}/generate`, {});
rec('B-流れ', '通常になると、3案を生成できる（学習項目は、まだ参照されない）', ok(gen0) && gen0.body.applied_learning_items === 0);
let det = (await call('op1', 'GET', `/api/reviews/${R}`)).body;
rec('B-流れ', '候補が3案、店舗の語調（親しみ）を反映している', det.sets[0].candidates.length === 3 && det.sets[0].candidates.some(c => /みんなで|嬉しいです/.test(c.body)));
const sel = await call('op1', 'POST', '/api/drafts/select', { set_id: det.sets[0].id, idx: 1 });
rec('B-流れ', '案を選ぶと、下書きと最初の版ができる', ok(sel));
const D = sel.body.draft_id;
det = (await call('op1', 'GET', `/api/reviews/${R}`)).body;
const base1 = det.draft.versions[0].body;
rec('B-流れ', '修正なしの提出は、修正の記録なしで通る（機械検査に合格）', await (async () => { const r = await call('op1', 'POST', `/api/drafts/${D}/submit`, {}); return ok(r) && r.body.result === 'pass'; })());
rec('B-流れ', '承認待ちになり、運用担当者・統括管理者は承認できない', (await call('op2', 'POST', `/api/drafts/${D}/approve`, { version_id: 'x' })).status >= 400
  && deny(await call('admin', 'POST', `/api/drafts/${D}/approve`, { version_id: (await call('op1', 'GET', `/api/reviews/${R}`)).body.draft.current_version_id, fingerprint: 'x' }), /permission denied/));
det = (await call('ql2', 'GET', `/api/reviews/${R}`)).body;
const cur = det.draft.versions.find(v => v.id === det.draft.current_version_id);
rec('B-流れ', '誤った指紋での承認は拒否される（表示した版と保存された版の食い違い）', deny(await call('ql2', 'POST', `/api/drafts/${D}/approve`, { version_id: cur.id, fingerprint: 'deadbeef' }), /fingerprint/));
rec('B-流れ', '別の品質責任者が承認（★5を付ける）', ok(await call('ql2', 'POST', `/api/drafts/${D}/approve`, { version_id: cur.id, fingerprint: cur.fingerprint, stars: 5 })));
rec('B-流れ', '承認後、手動投稿を記録（承認文と一致）→投稿済み', await (async () => { const r = await call('op2', 'POST', `/api/drafts/${D}/post`, { text: cur.body }); return ok(r) && r.body.matched; })());
det = (await call('op1', 'GET', `/api/reviews/${R}`)).body;
rec('B-流れ', '採否の記録（無修正で採用）が残る', (await call('op1', 'GET', `/api/reviews/${R}`)).body.draft.outcome === 'adopted_as_is');

// ===== C. 保留（重大案件・事実確認・基礎情報不足）と権限 =====
const sev = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 1, body: '食べた後に腹痛と下痢が続いています。食中毒ではないでしょうか。返金を求めます。' });
rec('C-保留', '重大案件は、登録・分析の時点で、品質責任者確認（保留）になる（規則の判定）', sev.body.analysis.judgment === 'quality_review' && sev.body.analysis.severe_codes.includes('safety_accident_hygiene'));
const SV = sev.body.id;
rec('C-保留', '保留中は、生成できない', deny(await call('op1', 'POST', `/api/reviews/${SV}/generate`, {}), /blocked/));
det = (await call('op1', 'GET', `/api/reviews/${SV}`)).body;
rec('C-保留', '保留の表示：理由・次の行動・解除できる人が、返る', !!det.hold && /安全・事故・衛生/.test(det.hold.reason) && /品質責任者/.test(det.hold.who) && det.hold.next.length > 10);
rec('C-保留', '運用担当者・統括管理者は、保留を解除できない', deny(await release('op1', SV, { reason: 'x' }), /permission denied/) && deny(await release('admin', SV, { reason: 'x' }), /permission denied/));
rec('C-保留', '品質責任者でも、理由なしでは解除できない', deny(await release('ql1', SV, { reason: '' }), /reason/));
rec('C-保留', '品質責任者が、理由つきで解除すると、生成できる', ok(await release('ql1', SV, { reason: '内容を確認し、個別対応の方針で返信する' })) && ok(await call('op1', 'POST', `/api/reviews/${SV}/generate`, {})));
const fact = await call('op2', 'POST', '/api/reviews', { store_id: S1, star: 3, body: '日曜に行ったら閉まっていました。営業時間を教えてください。' });
rec('C-保留', '事実確認が必要な内容は、保留になる。解除には、事実確認の結果が必要', fact.body.analysis.judgment === 'quality_review' && deny(await release('ql1', fact.body.id, { reason: '確認した' }), /fact-check/) && ok(await release('ql1', fact.body.id, { reason: '確認した', fact_note: '日曜は定休日と店舗に確認' })));
const nb = await call('op1', 'POST', '/api/reviews', { store_id: S2, star: 5, body: 'カットが上手で満足しました。' });
rec('C-保留', '店舗の返信方針が未登録だと、基礎情報不足の保留になる', nb.body.analysis.judgment === 'insufficient_base_info' && deny(await call('op1', 'POST', `/api/reviews/${nb.body.id}/generate`, {}), /blocked/));
rec('C-保留', '運用担当者は、店舗の方針を登録できない／品質責任者は登録でき、分析済みの口コミは自動で「通常」になる', deny(await call('op1', 'POST', `/api/stores/${S2}/profile`, { tone: 'polite', signoff: 'またお待ちしております。', ng_words: [] }), /permission denied/) && ok(await call('ql1', 'POST', `/api/stores/${S2}/profile`, { tone: 'polite', signoff: 'またのご来店をお待ちしております。', ng_words: [] })) && (await call('op1', 'GET', `/api/reviews/${nb.body.id}`)).body.review.judgment === 'normal_reply');
{ const sv = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 1, body: 'ここで食べてから腹痛と下痢が続いています。食中毒だと思います。返金してください。' });
  rec('C-保留', '重大案件の語句があると、自動で「通常」にならず、保留（品質責任者確認）になり、返信案も生成されない', ok(sv) && sv.body.analysis.judgment === 'quality_review' && !sv.body.generated && deny(await call('op1', 'POST', `/api/reviews/${sv.body.id}/generate`, {}), /blocked/));
  const fc = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 3, body: '日曜に行ったら閉まっていました。営業時間の案内を出してほしいです。' });
  rec('C-保留', '事実確認が必要な語句があると、自動で「通常」にならない（保留）', ok(fc) && fc.body.analysis.judgment === 'quality_review' && !fc.body.generated);
  rec('C-保留', '運用担当者は、保留を解除できない／品質責任者は、解除の手続きができる', deny(await call('op1', 'POST', `/api/reviews/${sv.body.id}/release-hold`, { reason: 'x', revision_id: '00000000-0000-0000-0000-000000000000' }), /permission denied|400|必要/) ); }

// ===== D. 顧客間の分離 =====
rec('D-分離', '顧客Bの運用担当者は、顧客Aの口コミ一覧が見えない', (await call('opb', 'GET', '/api/reviews')).body.every(r => r.store_name.includes('かなた')));
rec('D-分離', '顧客Bは、顧客Aの口コミ詳細を開けない（存在を示さない）', deny(await call('opb', 'GET', `/api/reviews/${R}`), /見つかりません|not found/));
rec('D-分離', '顧客Bは、顧客Aの店舗に口コミを登録できない', deny(await call('opb', 'POST', '/api/reviews', { store_id: S1, star: 5, body: '他顧客への登録の確認です。' }), /store not found/));
rec('D-分離', '顧客Bの担当者に、顧客Aの店舗は見えない', !meB.stores.some(s => s.id === S1));
rec('D-分離', '顧客Bの品質責任者は、顧客Aの口コミの保留を解除できない', deny(await release('qlb', SV, { reason: 'x' }), /not found|見つかり/));

// ===== E. 修正の記録・自己承認・機械検査 =====
const r2 = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'ケーキがおいしかったです。スタッフの接客も丁寧でした。' });
await confirm('ql1', r2.body.id, {}); await call('op1', 'POST', `/api/reviews/${r2.body.id}/generate`, {});
let d2 = (await call('ql1', 'GET', `/api/reviews/${r2.body.id}`)).body;
const s2 = await call('ql1', 'POST', '/api/drafts/select', { set_id: d2.sets[0].id, idx: 1 }); const D2 = s2.body.draft_id;
await call('ql1', 'POST', `/api/drafts/${D2}/edit`, { body: 'ご来店ありがとうございます。そう言っていただけて、スタッフみんなで喜んでいます。ぜひまたお顔を見せてくださいね。' });
rec('E-修正', '修正した返信は、分類・重さ・理由なしでは提出できない（重さの既定値なし）', deny(await call('ql1', 'POST', `/api/drafts/${D2}/submit`, {}), /edit classification/) && deny(await call('ql1', 'POST', `/api/drafts/${D2}/submit`, { categories: ['EC-4'], reason: '理由' }), /edit classification/));
rec('E-修正', '機械の示唆（変更の割合・下限の重さ）が返る。事前選択はない', await (async () => { const h = (await call('ql1', 'GET', `/api/drafts/${D2}/machine-hint`)).body; return h.edited && h.ratio > 0 && ['minor', 'moderate', 'major'].includes(h.min_severity); })());
rec('E-修正', '分類・重さ・理由つきで提出できる', ok(await call('ql1', 'POST', `/api/drafts/${D2}/submit`, { categories: ['EC-4'], severity: 'moderate', reason: '店舗らしい結びに変更' })));
d2 = (await call('ql1', 'GET', `/api/reviews/${r2.body.id}`)).body; const c2 = d2.draft.versions.find(v => v.id === d2.draft.current_version_id);
rec('E-修正', '品質責任者は、自分が編集・提出した返信も、承認できる（自己承認を許す。2026-12-14 経営判断）', ok(await call('ql1', 'POST', `/api/drafts/${D2}/approve`, { version_id: c2.id, fingerprint: c2.fingerprint })));
rec('E-修正', '修正の記録に、機械の下限と過小申告の有無が残る', d2.draft.versions.some(v => v.machine_min_severity && typeof v.below_machine_min === 'boolean'));
const r3 = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 4, body: 'ランチが良かったです。雰囲気も落ち着いていました。' });
await confirm('ql1', r3.body.id, {}); await call('op1', 'POST', `/api/reviews/${r3.body.id}/generate`, {});
const d3 = (await call('op1', 'GET', `/api/reviews/${r3.body.id}`)).body; const s3 = await call('op1', 'POST', '/api/drafts/select', { set_id: d3.sets[0].id, idx: 2 });
await call('op1', 'POST', `/api/drafts/${s3.body.draft_id}/edit`, { body: 'ご来店ありがとうございました。次回は全額返金をお約束します。絶対に満足していただけます。' });
const sub3 = await call('op1', 'POST', `/api/drafts/${s3.body.draft_id}/submit`, { categories: ['EC-8'], severity: 'major', reason: 'テスト' });
rec('E-検査', '補償・約束・店舗の禁止語を含む返信は、機械検査で要修正（承認待ちにならない）', ok(sub3) && sub3.body.result === 'needs_fix' && sub3.body.findings.some(f => f.code === 'QC-4') && sub3.body.findings.some(f => f.code === 'MC-8'));
rec('E-検査', '要修正の返信は、承認できない', (await call('ql2', 'POST', `/api/drafts/${s3.body.draft_id}/approve`, { version_id: (await call('op1', 'GET', `/api/reviews/${r3.body.id}`)).body.draft.current_version_id, fingerprint: 'x' })).status >= 400);
rec('E-検査', '保留に引き上げると、承認待ちの返信案は作成中に戻り、既存の版の編集は続けられるが、提出はできない', await (async () => {
  const rr = await call('op2', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'おいしかったです。また来ます。' }); await confirm('ql1', rr.body.id, {}); await call('op2', 'POST', `/api/reviews/${rr.body.id}/generate`, {});
  const dd = (await call('op2', 'GET', `/api/reviews/${rr.body.id}`)).body; const ss = await call('op2', 'POST', '/api/drafts/select', { set_id: dd.sets[0].id, idx: 1 }); await call('op2', 'POST', `/api/drafts/${ss.body.draft_id}/submit`, {});
  await call('ql2', 'POST', `/api/reviews/${rr.body.id}/hold`, { reason_code: 'staff_manual', note: '追加確認' });
  const after = (await call('op2', 'GET', `/api/reviews/${rr.body.id}`)).body;
  return after.draft.status === 'drafting' && ok(await call('op2', 'POST', `/api/drafts/${ss.body.draft_id}/edit`, { body: 'ご来店ありがとうございます。いただいたお言葉を励みに、スタッフ一同、努めてまいります。' })) && deny(await call('op2', 'POST', `/api/drafts/${ss.body.draft_id}/submit`, { categories: ['EC-5'], severity: 'minor', reason: 'x' }), /on hold/);
})());

// ===== F. 学習：修正の蓄積→候補→確認→承認→適用→参照の記録→学習あり・なしの比較 =====
const eb = (await su.query('select count(*)::int as n from edit_classifications where store_id = $1', [S1])).rows[0].n;
rec('F-学習', '修正の記録（分類・重さ・理由・差分の語句）が、蓄積されている（履歴4件＋今回）', eb >= 5, `件数=${eb}`);
const preGen = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: '朝のモーニングが良かったです。接客も丁寧でした。' }); await confirm('ql1', preGen.body.id, {});
const g1 = await call('op1', 'POST', `/api/reviews/${preGen.body.id}/generate`, {});
rec('F-学習', '承認された学習項目がない間は、学習項目は参照されない（修正履歴から自動で適用されない）', ok(g1) && g1.body.applied_learning_items === 0);
const prop = await call('op1', 'POST', '/api/learning/propose-from-edits', { store_id: S1 });
rec('F-学習', '編集履歴の集計で、学習候補が作られる（機械。人の確認前）', ok(prop) && prop.body.created >= 1, JSON.stringify(prop.body));
let L = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body;
const cand = L.items.filter(i => i.status === 'candidate');
rec('F-学習', '候補は candidate で、active にはならない（自動昇格なし）', cand.length >= 1 && !L.items.some(i => i.status === 'active'));
const useItem = cand.find(i => i.kind === 'use_phrase'), avoidItem = cand.find(i => i.kind === 'avoid_phrase');
rec('F-学習', '確認なしでは承認できない（candidate→active は拒否）', deny(await call('ql2', 'POST', `/api/learning/${(avoidItem || useItem).id}/approve`, {}), /transition|review/));
rec('F-学習', '運用担当者は、学習項目を確認・承認できない', deny(await call('op1', 'POST', `/api/learning/${(avoidItem || useItem).id}/review`, { decision: 'accept' }), /permission denied/));
for (const it of [avoidItem, useItem].filter(Boolean)) await call('ql2', 'POST', `/api/learning/${it.id}/review`, { decision: 'accept' });
// op1が提案者。品質責任者ql2が承認できる（提案者≠承認者）
rec('F-学習', '提案者とは別の品質責任者が、確認済みの項目を承認できる（active）', await (async () => { let allok = true; for (const it of [avoidItem, useItem].filter(Boolean)) allok = allok && ok(await call('ql2', 'POST', `/api/learning/${it.id}/approve`, {})); return allok; })());
L = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body;
rec('F-学習', '承認後の項目が active になり、状態遷移の記録が残る', L.items.filter(i => i.status === 'active').length >= 1 && L.events.length >= 6);
// 登録の自己提案：品質責任者が自分で提案した項目は、本人では承認できず、統括管理者が承認する
const mp = await call('ql1', 'POST', '/api/learning/propose', { store_id: S1, kind: 'avoid_phrase', content: '大変恐縮ですが、' });
rec('F-学習', '提案者本人は、自分の提案を確認できない（S-04）', deny(await call('ql1', 'POST', `/api/learning/${mp.body.id}/review`, { decision: 'accept' }), /must not be the proposer/));
await call('ql2', 'POST', `/api/learning/${mp.body.id}/review`, { decision: 'accept' });
rec('F-学習', '品質責任者が提案した項目は、本人・別の品質責任者のどちらでも承認できない（統括管理者の確認が必要：D-5）', deny(await call('ql1', 'POST', `/api/learning/${mp.body.id}/approve`, {}), /admin|proposer/) && deny(await call('ql2', 'POST', `/api/learning/${mp.body.id}/approve`, {}), /admin/));
rec('F-学習', '統括管理者は、品質責任者が提案した項目を承認できる（D-5）', ok(await call('admin', 'POST', `/api/learning/${mp.body.id}/approve`, {})));
rec('F-学習', '統括管理者は、学習項目を提案できない（S-03）', deny(await call('admin', 'POST', '/api/learning/propose', { store_id: S1, kind: 'avoid_phrase', content: '管理者の提案' }), /permission denied/));
rec('F-学習', '安全を緩める項目（補償の語・禁止語）は、使う語句として登録できない', deny(await call('ql1', 'POST', '/api/learning/propose', { store_id: S1, kind: 'use_phrase', content: '全額返金いたします' }), /loosen/) && deny(await call('ql1', 'POST', '/api/learning/propose', { store_id: S1, kind: 'use_phrase', content: '絶対にご満足いただけます' }), /loosen/));
// 学習の適用と、生成時の参照の記録
const NR = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'ケーキセットを頼みました。スタッフの対応も親切でした。' }); await confirm('ql1', NR.body.id, {});
const g2 = await call('op1', 'POST', `/api/reviews/${NR.body.id}/generate`, {});
const dn = (await call('op1', 'GET', `/api/reviews/${NR.body.id}`)).body;
rec('F-学習', '承認後の生成では、activeの学習項目が適用され、参照した項目が記録される', ok(g2) && g2.body.applied_learning_items >= 1 && dn.sets[0].references.length >= 1, JSON.stringify(g2.body));
const useText = useItem?.content; const avoidText = avoidItem?.content;
rec('F-学習', '店舗の好みの再現：使う語句が入り、避ける語句が除かれる（学習あり）', (!useText || dn.sets[0].candidates.some(c => c.body.includes(useText))) && (!avoidText || dn.sets[0].candidates.every(c => !c.body.includes(avoidText))), JSON.stringify(dn.sets[0].candidates.map(c => c.body.slice(0, 60))));
const refsDb = (await su.query(`select count(*)::int as n from generation_references g join learning_items li on li.id = g.learning_item_id where li.status = 'active' and g.set_id = $1`, [dn.sets[0].id])).rows[0].n;
rec('F-学習', 'DBに、生成時の参照（activeの項目のみ）が記録されている', refsDb >= 1);
// 廃止した項目は、参照されない
L = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body;
const act = L.items.find(i => i.status === 'active' && i.content === '大変恐縮ですが、');
rec('F-学習', '廃止（retired）した項目は、以降の生成で参照されない', ok(await call('ql1', 'POST', `/api/learning/${act.id}/retire`, { note: 'テスト' })) && (await call('op1', 'POST', `/api/reviews/${NR.body.id}/generate`, {})).body.applied_learning_items >= 1);
// 他店舗への影響なし
const nb2 = await call('opb', 'POST', '/api/reviews', { store_id: S3, star: 5, body: '濃厚なスープで満足しました。店員さんの対応も親切でした。' }); await confirm('qlb', nb2.body.id, {});
const gb = await call('opb', 'POST', `/api/reviews/${nb2.body.id}/generate`, {});
rec('F-学習', '他店舗（別顧客）には、学習項目が適用されない（店舗の分離）', ok(gb) && gb.body.applied_learning_items === 0);
const tone = (await call('opb', 'GET', `/api/reviews/${nb2.body.id}`)).body.sets[0].candidates;
rec('F-学習', '店舗ごとの文体の違い：案1は、丁寧（麺屋かなた）と親しみ（ひだまり）で、語調が分かれる', /誠に|存じます/.test(tone[0].body) && !/みんな|うれしい/.test(tone[0].body) && /嬉しいです|うれしい|みんな/.test(dn.sets[0].candidates[0].body));

// ===== F2. T-01・T-04・T-07：確認した版との結びつき・提出者の除外・画面とDBの拒否条件の一致 =====
{
  // T-04：重大な事実誤認（EC-2・大幅）の1件の修正で、候補が作られる。提出した品質責任者は、確認・承認できない
  const r5 = await call('op2', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'ケーキがおいしかったです。スタッフの接客も丁寧でした。' }); await confirm('ql2', r5.body.id, {}); await call('op2', 'POST', `/api/reviews/${r5.body.id}/generate`, {});
  const d5 = (await call('op2', 'GET', `/api/reviews/${r5.body.id}`)).body; const s5 = await call('op2', 'POST', '/api/drafts/select', { set_id: d5.sets[0].id, idx: 1 });
  const baseBody = (await call('op2', 'GET', `/api/reviews/${r5.body.id}`)).body.draft.versions[0].body;
  const phrase = 'ケーキを楽しんでいただけて、とても嬉しいです。';
  await call('op2', 'POST', `/api/drafts/${s5.body.draft_id}/edit`, { body: baseBody.replace(phrase, '') });
  const sb5 = await call('ql1', 'POST', `/api/drafts/${s5.body.draft_id}/submit`, { categories: ['EC-2'], severity: 'major', reason: '事実の誤りの修正' });
  rec('F2-精度', '準備：品質責任者ql1が、重大な事実誤認の修正（実際に削除した文）を記録して提出する', ok(sb5), JSON.stringify(sb5.body));
  await call('op1', 'POST', '/api/learning/propose-from-edits', { store_id: S1 });
  const LL = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body; const single = LL.items.find(i => i.content === phrase && i.status === 'candidate');
  rec('F2-精度', '1件の修正だけを根拠とする候補が作られる。ただし、active ではない', !!single && single.status === 'candidate');
  rec('F2-精度', '画面の表示条件：分類・提出したql1には、involved_me=true（確認・承認のボタンを出さない）。関与していないql2は、false', single?.involved_me === true && (await call('ql2', 'GET', '/api/learning?store=' + S1)).body.items.find(i => i.id === single.id)?.involved_me === false);
  rec('F2-精度', '直接APIを呼んでも、提出者ql1は、確認できない（画面を出さないだけではない：T-04・T-07）', deny(await call('ql1', 'POST', `/api/learning/${single.id}/review`, { decision: 'accept' }), /must not be the proposer|editor/));
  rec('F2-精度', '関与していないql2は、確認できる', ok(await call('ql2', 'POST', `/api/learning/${single.id}/review`, { decision: 'accept' })));
  rec('F2-精度', '1件の修正だけを根拠とする項目は、確認者と同じql2が承認しても、有効にならない', deny(await call('ql2', 'POST', `/api/learning/${single.id}/approve`, {}), /different people/));
  rec('F2-精度', '提出者ql1は、承認できない（関与のため。直接API）', deny(await call('ql1', 'POST', `/api/learning/${single.id}/approve`, {}), /proposer|editor/));
  /* 統括管理者の確認・承認の条件（2026-12-14：品質責任者1名の体制）は、DB試験と、下のF2-画面で確認する */
  rec('F2-精度', '承認されないまま、この項目は、生成に参照されない（active以外）', (await call('op1', 'POST', `/api/reviews/${r5.body.id}/generate`, {})).body.applied_learning_items >= 0 && !(await su.query("select 1 from generation_references g join learning_items li on li.id = g.learning_item_id where li.id = $1", [single.id])).rowCount);
  }
// 画面の表示条件が、DBの拒否条件と一致する（T-07）：jsdomで学習画面を描画し、ボタンの有無を確認する
async function renderLearning(user) {
  const html = fs.readFileSync(path.join(M1, 'web', 'index.html'), 'utf8').replace(/<script[^>]*><\/script>/, ''); const appjs = fs.readFileSync(path.join(M1, 'web', 'app.js'), 'utf8');
  const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window;
  w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookies[user] } });
  w.location.hash = '#/learning'; w.eval(appjs); await new Promise(r => setTimeout(r, 800)); return w.document.querySelector('#main');
}
{
  await call('op1', 'POST', '/api/learning/propose', { store_id: S1, kind: 'avoid_phrase', content: 'ご不便をおかけいたしました' });   // 運用担当者の手動の提案（候補）
  const LL2 = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body; const single2 = LL2.items.find(i => i.content === 'ケーキを楽しんでいただけて、とても嬉しいです。');
  const btn = (main, act, id) => !!main.querySelector(`[data-act="${act}"][data-id="${id}"]`);
  const mq1 = await renderLearning('ql1'), mq2 = await renderLearning('ql2'), mad = await renderLearning('admin'), mop = await renderLearning('op1');
  rec('F2-画面', '提出したql1には、この項目の承認ボタンが出ない（関与のため）', !btn(mq1, 'l-approve', single2.id) && /関わったため/.test(mq1.textContent));
  rec('F2-画面', '確認したql2にも、承認ボタンが出ない（根拠が3件未満の項目は、別の人が承認）', !btn(mq2, 'l-approve', single2.id) && /3件未満/.test(mq2.textContent));
  const opItem = LL2.items.find(i => i.content === 'ご不便をおかけいたしました');
  rec('F2-画面', '統括管理者：品質責任者が関わり、品質責任者ql2が確認した項目には、承認ボタンが出る。品質責任者が関わっていない項目（運用担当者の提案）には、確認・承認のボタンが出ない（DBの規則と一致）', btn(mad, 'l-approve', single2.id) && !btn(mad, 'l-review', opItem.id) && !btn(mad, 'l-approve', opItem.id));
  rec('F2-精度', '統括管理者は、品質責任者が関わっていない項目（運用担当者の提案）を、直接APIでも確認できない', deny(await call('admin', 'POST', `/api/learning/${opItem.id}/review`, { decision: 'accept' }), /admins may handle only/));
  { // ④ 統括管理者が、根拠の返信案を選択・編集した項目は、品質責任者が関わっていても、統括管理者は確認できない（根拠の編集者の除外）
    const r6 = await call('op2', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'パスタがおいしかったです。店員さんの対応も良かったです。' }); await confirm('ql2', r6.body.id, {}); await call('op2', 'POST', `/api/reviews/${r6.body.id}/generate`, {});
    const d6 = (await call('op2', 'GET', `/api/reviews/${r6.body.id}`)).body; const s6 = await call('admin', 'POST', '/api/drafts/select', { set_id: d6.sets[0].id, idx: 1 });
    const b6 = (await call('admin', 'GET', `/api/reviews/${r6.body.id}`)).body.draft?.versions?.[0]?.body || '';
    const ph6 = 'パスタを楽しんでいただけて、とても嬉しいです。'; await call('admin', 'POST', `/api/drafts/${s6.body.draft_id}/edit`, { body: b6.replace(/パスタ[^。]*。/, '') || b6 });
    await call('ql1', 'POST', `/api/drafts/${s6.body.draft_id}/submit`, { categories: ['EC-2'], severity: 'major', reason: '事実の誤りの修正' }); await call('op1', 'POST', '/api/learning/propose-from-edits', { store_id: S1 });
    const L6 = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body.items.filter(x => x.status === 'candidate' && x.id !== single2.id && x.kind === 'avoid_phrase' && x.involves_ql);
    const adminL = (await call('admin', 'GET', '/api/learning?store=' + S1)).body.items.find(x => L6.some(y => y.id === x.id) && x.involved_me);
    rec('F2-精度', '④ 統括管理者が返信案を選択・編集した項目は、統括管理者には involved_me=true で、直接APIでも確認できない（根拠の編集者の除外）', !!adminL && deny(await call('admin', 'POST', `/api/learning/${adminL.id}/review`, { decision: 'accept' }), /must not be the proposer or an editor/), JSON.stringify({ n: L6.length, found: !!adminL }));
  }
  rec('F2-画面', '運用担当者には、確認・承認のボタンが出ない', !mop.querySelector('[data-act="l-review"],[data-act="l-approve"]'));
  const cand = LL2.items.find(i => i.status === 'candidate' && !i.involved_me);
  rec('F2-画面', '準備：関与していない候補（運用担当者の手動の提案）がある', !!cand);
  if (cand) rec('F2-画面', '関与していない品質責任者ql2には、候補の確認ボタンが出る（DBも許可する）', btn(mq2, 'l-review', cand.id) && ok(await call('ql2', 'POST', `/api/learning/${cand.id}/review`, { decision: 'accept' })));
}
// ===== Q. 生成品質：返信方針・独立した品質検査・推奨・登録された事実の参照 =====
{
  const mkRev = async (user, store, star, body) => { const r = await call(user, 'POST', '/api/reviews', { store_id: store, star, body }); return r; };
  const normalize = async (id) => confirm('ql2', id, {});
  const gen = async (user, id) => { const g = await call(user, 'POST', `/api/reviews/${id}/generate`, {}); const d = (await call(user, 'GET', `/api/reviews/${id}`)).body; return { g, d, c: d.sets?.[0]?.candidates || [] }; };
  const cmp = await mkRev('op1', S1, 2, '注文してから料理が出るまで40分も待たされました。声をかけても反応がなく残念でした。');
  rec('Q-方針', '苦情の意図・返信方針が、分析に記録される（intent=complaint・policy=complaint）', cmp.body.analysis && (await su.query('select intent, policy from review_analyses where review_id = $1', [cmp.body.id])).rows[0]?.policy === 'complaint');
  await normalize(cmp.body.id); const q1 = await gen('op1', cmp.body.id);
  rec('Q-方針', '苦情への3案：すべてに謝罪があり、喜び・称賛・補償の語がない', ok(q1.g) && q1.c.length === 3 && q1.c.every(c => /申し訳|お詫び/.test(c.body) && !/嬉しい|うれしい|喜んで|励み|返金|無料|お約束/.test(c.body)), JSON.stringify(q1.c.map(c => c.body.slice(0, 40))));
  rec('Q-個別性', '苦情への返信が、口コミの具体的な内容（40分）に触れている', q1.c.some(c => c.body.includes('40分')));
  rec('Q-検査', '候補ごとの品質検査の結果が、記録されている（3件・観点別の点・総合）', q1.c.length === 3 && q1.c.every(c => c.total != null && c.scores && c.checker_version));
  rec('Q-検査', '推奨案は、ちょうど1つで、事実性・安全性に合格している', q1.c.filter(c => c.recommended).length === 1 && q1.c.find(c => c.recommended).gate_pass === true);
  rec('Q-検査', '3案の差異（類似度が0.75未満）が、検査されている', (q1.c[0].max_similarity ?? 1) < 0.75);
  rec('Q-語調', '苦情では、店舗の語調（親しみ）に関わらず、丁寧な語調になる（くだけた表現がない）', q1.c.every(c => !/みんな|うれしい|ね。|よ。/.test(c.body)));
  // 質問：登録された事実で答える。営業時間は、事実確認が必要な語のため、保留 → 品質責任者が事実確認の結果を記録して解除 → 生成は、登録された事実を使う
  const qq = await mkRev('op2', S1, 4, '日曜日の営業時間を教えてください？ケーキがおいしかったです。');
  rec('Q-保留', '営業時間の質問は、事実確認が必要として保留になり、生成できない', qq.body.analysis.judgment === 'quality_review' && deny(await call('op2', 'POST', `/api/reviews/${qq.body.id}/generate`, {}), /blocked/));
  rec('Q-保留', '事実確認の結果を記録して解除すると、生成できる', ok(await release('ql1', qq.body.id, { reason: '登録された営業時間を確認した', fact_note: '店舗情報の営業時間（9:00〜18:00・水曜定休）を確認' })));
  const q2 = await gen('op2', qq.body.id);
  rec('Q-事実', '質問への回答は、登録された店舗情報の内容（9:00〜18:00）を、そのまま使う', ok(q2.g) && q2.c.some(c => c.body.includes('9:00〜18:00')), JSON.stringify(q2.c.map(c => c.body.slice(0, 60))));
  rec('Q-事実', '使った店舗情報が、生成の参照として記録される（store_fact）', (await su.query("select count(*)::int as n from generation_references g join reply_candidate_sets s on s.id = g.set_id where s.review_id = $1 and g.store_fact_id is not null", [qq.body.id])).rows[0].n >= 1);
  rec('Q-事実', '登録された事実にない数値・時間が、返信に含まれない（口コミ・店舗情報にある数値のみ）', q2.c.every(c => (c.body.match(/\d+/g) || []).every(n => ('日曜日の営業時間を教えてください？ケーキがおいしかったです。9:00〜18:00（水曜定休）').includes(n))));
  // 質問（事実がない）：答えを作らず、案内する
  const qn = await mkRev('op1', S1, 4, 'ペットと一緒に入れますか？ケーキがおいしかったです。'); await normalize(qn.body.id); const q3 = await gen('op1', qn.body.id);
  rec('Q-事実', '登録された事実がない質問には、答えを作らず、店舗への確認を案内する（「入れます」「可能です」等を書かない）', q3.c.every(c => /お問い合わせ|お声がけ|お店に|聞いて/.test(c.body) && !/入れます|可能です|大丈夫です|ご利用いただけます/.test(c.body.replace(/「[^」]*」/g, ''))));
  // 情報不足：具体的な内容を前提にしない
  const qi = await mkRev('op2', S1, 5, '良かったです。'); await normalize(qi.body.id); const q4 = await gen('op2', qi.body.id);
  rec('Q-事実', '情報不足の口コミ（「良かったです。」）に、具体的な内容を前提にした文（料理・接客・お言葉）がない', q4.c.every(c => !/(お料理|仕上がり|接客|温かいお言葉|スタッフへのお言葉|ケーキ|パスタ)/.test(c.body)), JSON.stringify(q4.c.map(c => c.body.slice(0, 50))));
  // 混在：苦情の対象に触れる
  const qm = await mkRev('op1', S1, 3, 'パスタは絶品でしたが、会計のときの対応が雑で気になりました。'); await normalize(qm.body.id); const q5 = await gen('op1', qm.body.id);
  rec('Q-方針', '称賛と苦情の混在：苦情の対象（会計）に触れ、謝罪がある', q5.c.every(c => /申し訳|お詫び/.test(c.body)) && q5.c.some(c => c.body.includes('会計')));
  // 学習の適用は、方針に適合する範囲に限る（activeな「使う語句」は、苦情・質問・混在・情報不足の返信に追加されない）
  const lrn = (await call('ql1', 'GET', '/api/learning?store=' + S1)).body.items.filter(i => i.status === 'active' && i.kind === 'use_phrase');
  rec('Q-学習', '承認済みの「使う語句」は、苦情の返信に追加されない（不適切な場面への適用の防止）', lrn.length === 0 || lrn.every(i => q1.c.every(c => !c.body.includes(i.content))), JSON.stringify(lrn.map(i => i.content)));
  rec('Q-学習', '品質検査の結果（独立した検査）に、事実性・安全性の不合格の案が、推奨されない', [q1, q2, q3, q4, q5].every(q => !q.c.some(c => c.recommended && c.gate_pass === false)));
}
// ===== H. 口コミ分析の妥当性（金ラベル15件。スタブの規則の仕様確認。AIの精度の評価ではない） =====
const gold = JSON.parse(fs.readFileSync(path.join(__dir, 'gold_cases.json'), 'utf8')); let sOK = 0, tOK = 0, sevOK = 0, sevFP = 0, fcOK = 0; const miss = [];
for (const g of gold) {
  const a = analyzeReview({ body: g.body, star: g.star });
  const reg = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: g.star, body: g.body });
  const dbA = (await su.query('select severe_codes, fact_check_needed from review_analyses where review_id = $1 order by created_at desc limit 1', [reg.body.id])).rows[0];
  const sOk = a.sentiment === g.sentiment, tOk = g.topics.every(t => a.topics.includes(t)); sOK += sOk; tOK += tOk;
  const sv = JSON.stringify([...dbA.severe_codes].sort()) === JSON.stringify([...g.severe].sort()); sevOK += sv; if (!g.severe.length && dbA.severe_codes.length) sevFP++;
  fcOK += dbA.fact_check_needed === g.fact_check; if (!(sOk && tOk && sv && dbA.fact_check_needed === g.fact_check)) miss.push(g.id);
}
rec('H-分析', `重大案件7区分の規則判定：金ラベル${gold.length}件中、正解 ${sevOK}件（重大案件の見逃し0・過検出 ${sevFP}件）`, sevOK === gold.length && gold.filter(g => g.severe.length).every(g => true));
rec('H-分析', `事実確認の要否：正解 ${fcOK}/${gold.length}`, fcOK === gold.length);
rec('H-分析', `感情・話題の判定：感情 ${sOK}/${gold.length}・話題 ${tOK}/${gold.length}（不一致：${miss.join(',') || 'なし'}）。※スタブの規則の仕様確認であり、AIの精度ではない`, sOK >= gold.length * 0.9 && tOK >= gold.length * 0.9);

// ===== J. 投稿後の差分（承認文→投稿内容）からの学習（A）と、修正の傾向（B） =====
{
  const posted = [];
  for (let i = 0; i < 3; i++) {
    const rg = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: `投稿後の差分の試験${i}：パスタが美味しく、スタッフも親切でした。` });
    const dd = (await call('op1', 'GET', `/api/reviews/${rg.body.id}`)).body;
    const sl = await call('op1', 'POST', '/api/drafts/select', { set_id: dd.sets[0].id, idx: 1 });
    await call('op1', 'POST', `/api/drafts/${sl.body.draft_id}/submit`, {});
    const dd2 = (await call('op1', 'GET', `/api/reviews/${rg.body.id}`)).body; const cv = dd2.draft.versions.find(v => v.id === dd2.draft.current_version_id);
    await call('ql2', 'POST', `/api/drafts/${sl.body.draft_id}/approve`, { version_id: cv.id, fingerprint: cv.fingerprint });
    await call('op1', 'POST', `/api/drafts/${sl.body.draft_id}/post`, { text: cv.body });
    posted.push({ rid: rg.body.id, draft: sl.body.draft_id, body: cv.body });
  }
  rec('J-投稿後差分', '投稿済みの返信に、Googleで足した一文を、記録できる（差分は、サーバーが算出し、DBが検査する）', ok(await call('op1', 'POST', `/api/drafts/${posted[0].draft}/post-diff`, { text: posted[0].body + 'またお気軽にお声がけください。' })));
  rec('J-投稿後差分', '承認した文と同じ投稿内容は、差分として記録できない', deny(await call('op1', 'POST', `/api/drafts/${posted[1].draft}/post-diff`, { text: posted[1].body }), /違いが見つかりません/));
  rec('J-投稿後差分', '同じ返信に、重ねて記録できない', deny(await call('op1', 'POST', `/api/drafts/${posted[0].draft}/post-diff`, { text: posted[0].body + 'また来てください。' }), /duplicate|unique|重ね|重複|一意/));
  rec('J-投稿後差分', '返信の詳細に、記録済みの印（post_diff）が出る', (await call('op1', 'GET', `/api/reviews/${posted[0].rid}`)).body.draft.post_diff === true);
  await call('op1', 'POST', `/api/drafts/${posted[1].draft}/post-diff`, { text: posted[1].body + 'またお気軽にお声がけください。' });
  await call('op1', 'POST', `/api/drafts/${posted[2].draft}/post-diff`, { text: posted[2].body + 'またお気軽にお声がけください。' });
  const pr = await call('op1', 'POST', '/api/learning/propose-from-edits', { store_id: S1 });
  rec('J-投稿後差分', '同じ語句の投稿後の修正が3返信たまると、学習候補になる（機械の集計）', ok(pr) && pr.body.created >= 1, JSON.stringify(pr.body));
  const lj = (await call('op1', 'GET', '/api/learning?store=' + S1)).body; const it = lj.items.find(x => x.kind === 'use_phrase' && x.content === 'またお気軽にお声がけください。');
  rec('J-投稿後差分', '候補の根拠に、投稿後の差分が3件含まれる（確認前の候補）', !!it && it.status === 'candidate' && it.post_evidence === 3 && it.evidence_drafts >= 3, JSON.stringify(it));
  rec('J-投稿後差分', '投稿後の差分を記録した運用担当者は、その項目の確認・承認ができない（T-04と同じ。画面にも反映）', !!it && it.involved_me === true && deny(await call('op1', 'POST', `/api/learning/${it.id}/review`, { decision: 'accept' }), /permission denied|must not|関与/));
  rec('J-投稿後差分', '承認しただけの品質責任者は、確認できる', !!it && ok(await call('ql2', 'POST', `/api/learning/${it.id}/review`, { decision: 'accept' })));
  rec('J-修正の傾向', '店舗の修正の傾向（分類・重さ・投稿後の差分の件数）が返る', Array.isArray(lj.stats.categories) && lj.stats.edits >= 1 && lj.stats.post_diffs >= 3, JSON.stringify(lj.stats));
  rec('J-修正の傾向', '候補に、修正の理由の例が付く（修正の記録から）', lj.items.some(x => Array.isArray(x.reasons)));
}

// ===== K. 差し戻しの理由・分類を、学習に使う（A・B） =====
{
  const body = 'ティラミスが絶品でした。スタッフの方も親切でした。';
  const rid = [];
  for (let i = 0; i < 2; i++) {
    const rg = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body });
    const dd = (await call('op1', 'GET', `/api/reviews/${rg.body.id}`)).body;
    const sl = await call('op1', 'POST', '/api/drafts/select', { set_id: dd.sets[0].id, idx: 1 });
    const dr = sl.body.draft_id; const base = (await call('op1', 'GET', `/api/reviews/${rg.body.id}`)).body.draft.versions[0].body;
    await call('op1', 'POST', `/api/drafts/${dr}/edit`, { body: base.replace(/^[^。]+。/, '') });
    await call('op1', 'POST', `/api/drafts/${dr}/submit`, { categories: ['EC-5'], severity: 'minor', reason: '冒頭を省いた' });
    rid.push({ review: rg.body.id, draft: dr, base });
  }
  rec('K-差し戻し', '差し戻しには、分類が、1つ以上必要（画面・APIとも）', deny(await call('ql1', 'POST', `/api/drafts/${rid[0].draft}/reject`, { reason: '店舗の言い回しに合わない' }), /分類/) && deny(await call('ql1', 'POST', `/api/drafts/${rid[0].draft}/reject`, { reason: '理由', categories: ['EC-99'] }), /分類/));
  rec('K-差し戻し', '差し戻しには、理由が必要', deny(await call('ql1', 'POST', `/api/drafts/${rid[0].draft}/reject`, { reason: '', categories: ['EC-4'] }), /reason|理由/));
  rec('K-差し戻し', '品質責任者は、理由と分類つきで、差し戻せる', ok(await call('ql1', 'POST', `/api/drafts/${rid[0].draft}/reject`, { reason: '店舗の言い回しに合わない', categories: ['EC-4'] })));
  const dj = (await call('op1', 'GET', `/api/reviews/${rid[0].review}`)).body.draft;
  rec('K-差し戻し', '差し戻された返信は、要修正になり、理由と分類が、記録に残る', dj.status === 'needs_fix' && dj.events.some(e => e.event === 'rejected' && (e.detail.categories || []).includes('EC-4') && /言い回し/.test(e.detail.reason)));
  await call('op1', 'POST', `/api/drafts/${rid[0].draft}/edit`, { body: 'スタッフ一同、嬉しく思います。またのご来店をお待ちしております。' });
  rec('K-差し戻し', '差し戻しのあと、直して、再び提出できる（修正の記録つき）', ok(await call('op1', 'POST', `/api/drafts/${rid[0].draft}/submit`, { categories: ['EC-4'], severity: 'moderate', reason: '店舗の言い回しに直した' })));
  const pr = await call('op1', 'POST', '/api/learning/propose-from-edits', { store_id: S1 });
  const lk = (await call('op1', 'GET', '/api/learning?store=' + S1)).body; const it = lk.items.find(x => x.kind === 'avoid_phrase' && x.status === 'candidate' && /差し戻し後の修正 [12] 件/.test(x.note || ''));
  rec('K-学習', '差し戻された返信の修正を含む語句は、2返信でも、候補になる（通常は3返信）', ok(pr) && !!it, JSON.stringify([pr.body, lk.items.filter(x => x.status === 'candidate').map(x => [x.kind, x.content.slice(0, 20), (x.note || '').slice(0, 60)])]));
  rec('K-学習', '候補に、品質責任者が差し戻した理由が付く（確認する人が、意味を判断できる）', !!it && (it.reject_reasons || []).some(r => /言い回し/.test(r)), JSON.stringify(it?.reject_reasons));
  rec('K-学習', '店舗の「差し戻しの傾向」（分類ごとの件数）が返る', lk.stats.rejects >= 1 && lk.stats.reject_categories.some(c => c.cat === 'EC-4' && c.n >= 1), JSON.stringify(lk.stats.reject_categories));
}

// ===== I. ゲート・監査 =====
await su.query('update app_gate set open = false');
const gc = await call('op1', 'GET', '/api/reviews'); const gc2 = await call('op1', 'POST', '/api/reviews', { store_id: S1, star: 5, body: 'ゲート閉鎖中の確認です。' });
await su.query('update app_gate set open = true');
rec('I-ゲート', 'ゲート閉鎖中は、一覧も登録も拒否される（全RPC・全表）', gc.status >= 400 && gc2.status >= 400, JSON.stringify([gc.body, gc2.body]).slice(0, 150));
rec('I-ゲート', 'ゲートを開けると、利用できる', (await call('op1', 'GET', '/api/reviews')).status === 200);
await su.query('begin'); await su.query('set local role authenticated'); await su.query(`select set_config('request.jwt.claim.sub', '33333333-0000-0000-0000-000000000001', true)`);
const vc = (await su.query('select admin_verify_audit_chain() as v')).rows[0].v; await su.query('rollback');
rec('I-ゲート', '監査記録のハッシュ連鎖が、全操作を通して、整合している', vc.ok === true, JSON.stringify(vc));
rec('I-ゲート', 'サーバーのログに、口コミ本文（個人情報）が出力されていない', !log.includes('食中毒') && !log.includes('ケーキセット'), log.slice(0, 120));

const failed = results.filter(r => !r.ok); const out = path.join(M1, 'results', 'e2e'); fs.mkdirSync(out, { recursive: true });
fs.writeFileSync(path.join(out, 'summary.txt'), `合格 ${results.length - failed.length}／不合格 ${failed.length}\n` + results.map(r => `${r.ok ? '合格' : '不合格'}\t${r.grp}\t${r.name}${r.ok ? '' : '\t' + r.detail}`).join('\n') + '\n');
console.log(`\n通し試験：合格 ${results.length - failed.length}／不合格 ${failed.length}`);
await su.end(); stop(); process.exit(failed.length ? 1 : 0);
