// 初期リリースの中核の流れ（画面の操作）：口コミを入力 → すぐに返信案が出る（分類確認なし）→ 1画面で、案を選び・直し・提出。
// jsdomでの操作確認です（ブラウザでの目視ではありません）。架空データのみ。起動中のサーバー（既定 8787）に対して行います。
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
import { accountsFile } from '../config.mjs';
const BASE = process.env.M1_BASE || 'http://127.0.0.1:8787';
const html = fs.readFileSync(new URL('../web/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/, '');
const appjs = fs.readFileSync(new URL('../web/app.js', import.meta.url), 'utf8');
const PW = JSON.parse(fs.readFileSync(accountsFile(process.env.M1_DB || 'm1_proto'), 'utf8'));
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + d)); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const r0 = await fetch(BASE + '/api/login', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify({ login: 'ql1', password: PW.ql1 }) });
const cookie = r0.headers.get('set-cookie').split(';')[0];
const dom = new JSDOM(html, { url: BASE + '/', runScripts: 'outside-only', pretendToBeVisual: true });
const w = dom.window, d = w.document; const errors = [];
w.fetch = (u, o = {}) => fetch(BASE + u, { ...o, headers: { ...(o.headers || {}), Cookie: cookie } });
w.addEventListener('error', (e) => errors.push(String(e.error || e.message)));
w.location.hash = '#/home'; w.eval(appjs); await wait(900);
const main = () => d.querySelector('#main');
const click = async (sel, ms = 900) => { const el = d.querySelector(sel); if (!el) throw new Error('not found: ' + sel); el.click(); await wait(ms); };
const register = async (text) => {
  w.location.hash = '#/home'; await wait(900);
  d.querySelector('#nb').value = text; d.querySelector('#nst').value = '5';
  d.querySelector('form[data-form=new-review]').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(2500);
};

rec('ナビは、ホーム・品質確認・店舗学習・店舗情報（品質責任者には、Google連携も）。口コミ返信は、ホームに統合', [...d.querySelectorAll('#nav a')].map(a => a.textContent).join(',') === 'ホーム,品質確認,店舗学習,店舗情報,Google連携');
rec('ホームの先頭に、口コミの入力欄がある', !!d.querySelector('#nb') && main().textContent.indexOf('口コミを入力する') >= 0 && main().textContent.indexOf('口コミを入力する') < main().textContent.indexOf('いま対応が必要な口コミ'));

// 口コミを入力 → すぐに返信案が出る（分類確認なし）
await register('ランチのパスタがとても美味しかったです。スタッフの方も親切で、また来たいです。');
const id = w.location.hash.split('/')[2];
rec('登録すると、口コミの詳細に進む', /#\/review\//.test(w.location.hash), w.location.hash);
rec('分類確認の操作なしで、返信案（3案）が、すぐに出ている', d.querySelectorAll('.tabs button').length === 3 && !d.querySelector('[data-act=confirm-generate]') && !d.querySelector('[data-act=confirm-normal]'), main().textContent.slice(0, 150));
rec('画面の工程の切り替え（①②③）がない', !d.querySelector('.steps') && !d.querySelector('[data-act=step]'));
rec('編集欄と提出ボタンが、同じ画面にある（別の「選ぶ」ボタンは、ない）', !!d.querySelector('#ed-new') && !!d.querySelector('[data-act=select-submit]') && !d.querySelector('[data-act=select]') && !d.querySelector('[data-act=select-edit]'));
rec('直す前は、修正の記録の欄が、出ない', d.querySelector('#fix-block')?.hidden === true);

// 案のタブを切り替えても、画面の上へ飛ばない
{ const calls = []; Object.defineProperty(w, 'scrollY', { value: 640, configurable: true }); w.scrollTo = (x, y) => calls.push([x, y]);
  const before = d.querySelector('.tabs button.on')?.textContent; let flashed = false;
  const mo = new w.MutationObserver((recs) => { for (const r of recs) for (const n of r.addedNodes) if (/読み込み中/.test(n.textContent || '')) flashed = true; }); mo.observe(main(), { childList: true, subtree: true });
  await click('.tabs button:not(.on)', 1200); mo.disconnect();
  rec('案のタブを切り替えている間、画面が一度空になる（読み込み中に置き換わる）ことがない', !flashed);
  rec('案のタブを切り替えても、画面の上へ飛ばない（スクロール位置を保つ）', !calls.some(c => c[1] === 0) && (calls.length === 0 || calls.every(c => c[1] === 640)), JSON.stringify(calls));
  [...d.querySelectorAll('.tabs button')].find(b => b.textContent === before)?.click(); await wait(1200); Object.defineProperty(w, 'scrollY', { value: 0, configurable: true }); }

// 直す → 修正の記録が出る（既定値なし）→ 不足の通知 → 提出
const ed = d.querySelector('#ed-new'); const orig = ed.value; ed.value = orig.replace(/^[^。]+。/, '');
ed.dispatchEvent(new w.Event('input', { bubbles: true }));
rec('本文を直すと、修正の記録の欄が出る', d.querySelector('#fix-block')?.hidden === false);
rec('重さに、既定値（事前の選択）がない', !d.querySelector('input[name=sev]:checked') && !d.querySelector('input[name=ec]:checked'));
await click('[data-act=select-submit]', 600);
{ const e = d.querySelector('#sub-err'); rec('未入力のまま提出すると、その場で、不足を知らせる（分類・重さ・理由）', !!e && !e.hidden && /分類/.test(e.textContent) && /重さ/.test(e.textContent) && /理由/.test(e.textContent), e?.textContent); }
{ const st = (await (await w.fetch('/api/reviews/' + id)).json()); rec('不足があるときは、送信されない（返信案は、まだ作られない）', !st.draft, JSON.stringify(st.draft?.status)); }
await click('[data-act=reason-pick]', 200);
rec('理由の例を押すと、理由の欄に入力される', d.querySelector('#er').value.length > 0);
d.querySelector('input[name=ec][value="EC-5"]').checked = true; d.querySelector('input[name=sev][value=minor]').checked = true;
await click('[data-act=select-submit]', 3000);
const rv = await (await w.fetch('/api/reviews/' + id)).json();
rec('品質責任者：1回の操作（承認して完了）で、案の選択・編集・提出・承認が終わる（自己承認を許す）', rv.draft && rv.draft.status === 'approved' && !!rv.draft.approval, JSON.stringify(rv.draft?.status));
rec('記録：AI案の選択と、編集の版が、別々に残る', rv.draft.versions.length === 2 && rv.draft.versions[0].origin === 'candidate' && rv.draft.versions[1].origin === 'edit', JSON.stringify(rv.draft.versions.map(v => v.origin)));
rec('記録：修正の分類・重さ・理由が、版に結びつく', rv.draft.versions[1].severity === 'minor' && (rv.draft.versions[1].categories || []).includes('EC-5') && !!rv.draft.versions[1].reason);
rec('承認後は、「コピーして、投稿済みにする」が出る（貼り付け・照合の欄は、ない）', !!d.querySelector('[data-act=post-done]') && !d.querySelector('#pt') && !d.querySelector('[data-act=verify]'), main().textContent.slice(0, 100));
await click('[data-act=post-done]', 2500);
{ const pv = await (await w.fetch('/api/reviews/' + id)).json(); rec('1回の操作で、投稿済みになる（記録）', pv.draft && pv.draft.status === 'posted', JSON.stringify(pv.draft?.status)); }
rec('不要な機能が、画面にない（★評価・口コミの更新・照合・品質測定）', !d.querySelector('#ar') && !d.querySelector('#rv') && !/品質測定|盲検/.test(main().textContent));
// 投稿のあと、Googleで直した場合：承認文との差分を、学習の根拠に記録する
rec('投稿済みの画面に、「Googleで文を直した場合（任意）」の欄がある', !!d.querySelector('#pd-text') && !!d.querySelector('[data-act=post-diff]'), main().textContent.slice(0, 100));
{ const pv0 = await (await w.fetch('/api/reviews/' + id)).json(); const cvb = pv0.draft.versions.find(v => v.id === pv0.draft.current_version_id).body;
  d.querySelector('#pd-text').value = cvb + 'またお気軽にお声がけください。';
  await click('[data-act=post-diff]', 2500);
  const pv1 = await (await w.fetch('/api/reviews/' + id)).json();
  rec('投稿後の修正が記録され、画面にも反映される（学習の根拠）', pv1.draft.post_diff === true && /投稿後の修正を記録しました/.test(main().textContent), main().textContent.slice(0, 120)); }
w.location.hash = '#/learning'; await wait(1500);
rec('店舗学習に、「よく直される点」（修正の傾向）が出る', /よく直される点/.test(main().textContent) && /投稿後の差分/.test(main().textContent), main().textContent.slice(0, 160));
w.location.hash = '#/home'; await wait(900);

// 直さずに提出（1操作）
await register('一体化の試験：直さずに提出する場合です。パスタが美味しかったです。');
const id2 = w.location.hash.split('/')[2];
await click('[data-act=select-submit]:not([data-approve])', 3000);
const rv2 = await (await w.fetch('/api/reviews/' + id2)).json();
rec('直さずに「提出だけする」：1回の操作で承認待ちになる（修正の記録は不要）', rv2.draft && rv2.draft.status === 'awaiting_approval' && rv2.draft.versions.length === 1, JSON.stringify(rv2.draft?.status));

// 承認待ちの画面：承認・差し戻しは、返信案の確認の、すぐ下。技術的な語（第n版・指紋）は出さない。差し戻しは、分類と理由が必須
{ const cards = [...d.querySelectorAll('#main > .card, #main > details.card')]; const ci = cards.findIndex(c => /返信案の確認/.test(c.textContent) && c.querySelector('.text'));
  const ai = cards.findIndex(c => c.querySelector('[data-act=approve]'));
  rec('承認・差し戻しのボタンは、返信案の確認の、すぐ下にある', ci >= 0 && ai === ci + 1 && !!cards[ai].querySelector('details.reject-box'), JSON.stringify({ ci, ai }));
  rec('「第1版」「指紋」など、技術的な語を、画面に出さない', !/第\s*\d+\s*版|指紋|全\s*\d+\s*版/.test(main().textContent), (main().textContent.match(/第\s*\d+\s*版|指紋|全\s*\d+\s*版/) || [''])[0]);
  const rb = d.querySelector('details.reject-box'); rb.open = true;
  d.querySelector('#rj').value = ''; d.querySelector('[data-act=reject]').click(); await wait(400);
  const er = d.querySelector('#rej-err'); rec('差し戻しは、分類と理由が必須（未入力のときは、その場で知らせる）', !!er && !er.hidden && /分類/.test(er.textContent) && /理由/.test(er.textContent), er?.textContent);
  const st0 = (await (await w.fetch('/api/reviews/' + id2)).json()).draft.status; rec('必須の入力が足りないときは、差し戻されない', st0 === 'awaiting_approval', st0);
  d.querySelector('input[name=rc][value="EC-4"]').checked = true; d.querySelector('#rj').value = '画面の試験：店舗の言い回しに合わない';
  await click('[data-act=reject]', 3000);
  const st1 = (await (await w.fetch('/api/reviews/' + id2)).json()); rec('分類と理由つきで差し戻すと、要修正になる（学習の入力として記録）', st1.draft.status === 'needs_fix' && st1.draft.events.some(e => e.event === 'rejected' && (e.detail.categories || []).includes('EC-4')), st1.draft.status);
  rec('差し戻された返信の画面に、理由と分類が出る', /差し戻し理由/.test(main().textContent) && /分類/.test(main().textContent), main().textContent.slice(0, 160)); }

// 直さずに「承認して完了」（1操作）
await register('承認して完了の試験：直さずに承認する場合です。接客が良かったです。');
const id2b = w.location.hash.split('/')[2];
rec('品質責任者の画面は、「承認して完了」が主ボタン（直す前は、修正の記録の欄は出ない）', !!d.querySelector('[data-act=select-submit][data-approve="1"]') && d.querySelector('#fix-block')?.hidden === true);
await click('[data-act=select-submit][data-approve="1"]', 3500);
const rv2b = await (await w.fetch('/api/reviews/' + id2b)).json();
rec('直さずに「承認して完了」：1回の操作で承認済みになる（自分が作成した返信を、自分で承認）', rv2b.draft && rv2b.draft.status === 'approved' && rv2b.draft.versions.length === 1, JSON.stringify(rv2b.draft?.status));

// 重大案件の疑い：保留になり、返信案は出ない
await register('ここで食べてから腹痛と下痢が続いています。食中毒だと思います。返金してください。');
rec('重大案件の疑いは、保留になり、返信案は出ない（品質責任者の確認が必要）', d.querySelectorAll('.tabs button').length === 0 && /保留/.test(main().textContent) && !d.querySelector('[data-act=select-submit]'), main().textContent.slice(0, 120));
rec('実行時エラーがない', errors.length === 0, errors[0]);
const ng = results.filter(x => !x).length; console.log(`画面の流れ：合格 ${results.filter(Boolean).length}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
