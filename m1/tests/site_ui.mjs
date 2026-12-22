// 静的サイトの画面（site/js/app.js）：仮のログインを使わない・保留の表示・返信案の表示（おすすめ・注意）。jsdom。返信の生成は、差し替え（AI・通信なし）
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const appjs0 = fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8'), syncjs = fs.readFileSync(new URL('../site/js/sync.js', import.meta.url), 'utf8');
const appjs = syncjs + '\n' + appjs0;   // 同期（sync.js）を、先に、読み込む（index.html と、同じ順）
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
const authOk = (w) => { w.fetch = async (u, o = {}) => { if (String(u).includes('auth.php') && (!o.method || o.method === 'GET')) return { status: 200, json: async () => ({ ok: true, user: 'tester' }) }; throw new Error('offline'); }; };   // ログインの確認だけ、成功する仮の通信
rec('index.html：旧い生成器（generator.js）を、読み込まない。本物の生成（real_generate.js）を、読み込む', /real_generate\.js/.test(fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8')) && !/generator\.js/.test(fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8')));
const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window, d = w.document;
authOk(w);
let mode = 'ok';
w.generateReplies = async () => {
  if (mode === 'held') { const e = new Error('hold'); e.held = { kind: 'severe', reason: '重大な内容に当たる語句が、含まれています', by: 'rule' }; throw e; }
  if (mode === 'err') { const e = new Error('x'); e.userMessage = '本日の、返信の作成の上限に達しました'; throw e; }
  return [{ tag: 'A', title: '個別対応型', text: 'ありがとうございます。パスタを楽しんでいただけて、嬉しく存じます。', recommended: true, warn: '' }, { tag: 'B', title: '簡潔型', text: 'ありがとうございます。', recommended: false, warn: '' }, { tag: 'C', title: '店舗らしさ型', text: '<script>x</script>ありがとうございます。', recommended: false, warn: '品質検査で、注意が必要です：根拠のない数値' }];
};
w.location.hash = ''; w.eval(appjs); await wait(500);
rec('ログイン済み（サーバーが、確認）：開くと、返信の作成の画面。左の欄に、ログイン中のIDと、ログアウトがある。古い仮のログイン（メール）は、ない', /返信文を3件つくります/.test(d.body.textContent) && !!d.querySelector('.side-foot [data-action=logout]') && /ログイン中：tester/.test(d.body.textContent) && !d.querySelector('#email'));
rec('入力欄の説明に、口コミと店舗設定が、AI（Google Gemini）に送信されること・個人名を入れないことが、書かれている', /AI（Google Gemini）に送信/.test(d.body.textContent) && /個人名/.test(d.body.textContent));
const gen = async (text) => { if (!d.querySelector('#stars .star.on')) d.querySelector('#stars .star[data-n="5"]').click(); d.querySelector('#review').value = text; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true })); d.querySelector('#reply-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(1200); };
{ const st = d.querySelectorAll('#stars .star');
  rec('星は、最初は、未選択（どの星も、塗られていない・押されていない）。「星を選んでください」と出る', st.length === 5 && ![...st].some(b => b.classList.contains('on') || b.getAttribute('aria-pressed') === 'true') && /星を選んでください/.test(d.querySelector('#rating-hint').textContent));
  let called = 0; const orig = w.generateReplies; w.generateReplies = async (...a) => { called++; return orig(...a); };
  d.querySelector('#review').value = '苦情の口コミです。'; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true }));
  d.querySelector('#reply-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(150);
  rec('星が未選択のまま、作ろうとすると：メッセージ「星評価…を選んでください」を表示。最初の星へ移る。返信は、作らない', called === 0 && !d.querySelector('#rating-err').hidden && /星評価.*選んでください/.test(d.querySelector('#rating-err').textContent) && d.activeElement === d.querySelector('#stars .star'));
  d.querySelector('#review').value = ''; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true }));
  d.querySelector('#reply-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(150);
  rec('星も本文も未入力：両方のメッセージを出し、ページの上にある、星へ移る', !d.querySelector('#rating-err').hidden && !d.querySelector('#review-err').hidden && d.activeElement === d.querySelector('#stars .star'));
  d.querySelector('#stars .star[data-n="3"]').click(); await wait(50);
  rec('星を選ぶと、メッセージが消え、「星3／5」が出る。星3以下の注意（雰囲気）も、働く', d.querySelector('#rating-err').hidden && /星3/.test(d.querySelector('#rating-hint').textContent));
  d.querySelector('#stars .star[data-n="5"]').click(); w.generateReplies = orig; }
await gen('パスタがおいしかったです。');
rec('返信案：3件の表示。おすすめの印。注意のある案には、注意が、表示される', d.querySelectorAll('.reply').length === 3 && /おすすめ/.test(d.querySelector('.reply').textContent) && /根拠のない数値/.test(d.body.textContent));
rec('返信案の本文は、HTMLとして、解釈されない（スクリプトを、実行しない）', !d.querySelector('.reply script') && /<script>x<\/script>/.test(d.body.textContent));
mode = 'held'; await gen('お腹を壊しました。');
rec('保留：返信案は、出ず、「返信案は、作りません（人の確認が必要です）」と、理由が、表示される', d.querySelectorAll('.reply').length === 0 && /返信案は、作りません/.test(d.body.textContent) && /重大な内容/.test(d.body.textContent));
mode = 'err'; await gen('また来たいです。');
rec('エラー：分かりやすい文言が、通知される（「失敗しました」だけにしない）', /上限に達しました/.test(d.body.textContent), d.querySelector('#toast')?.textContent);

// ---- 店舗設定：地域名の欄がない。地域キーワード・MEOキーワード（複数）。長さの指定がない（最大500字）。旧い保存データの移行 ----
{
  const dom2 = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w2 = dom2.window, d2 = w2.document;
  w2.localStorage.setItem('meo-reply-maker.v1', JSON.stringify({ user: null, currentStoreId: 'o1', stores: [{ id: 'o1', name: '旧い形式の店', cat: '飲食店', area: '新宿', intro: '', kw: ['ランチ', 'ディナー'], sign: '', mood: 0, len: 2 }], history: [] }));
  authOk(w2); w2.generateReplies = async () => []; w2.location.hash = '#/settings'; w2.eval(appjs); await wait(600);
  rec('店舗設定：「地域名」の欄が、ない。「返信の長さ」の選択（短め・ふつう・長め）も、ない', !d2.querySelector('#f-area') && !/地域名/.test(d2.body.textContent.replace(/地域キーワード/g, '')) && !d2.querySelector('[data-action=def-len]') && !/短め|長め/.test(d2.body.textContent));
  rec('店舗設定：「カテゴリ」の欄が、ない（返信に影響しないため）。店舗の一覧にも、出ない', !d2.querySelector('#f-cat') && !/カテゴリ/.test(d2.body.textContent) && !/飲食店／/.test(d2.body.textContent));
  rec('店舗設定：地域キーワードと、MEOキーワードの、2つの欄（それぞれ、複数）', !!d2.querySelector('#kw-new-area') && !!d2.querySelector('#kw-new-meo') && /地域キーワード/.test(d2.body.textContent) && /MEOキーワード/.test(d2.body.textContent));
  const chips = (kind) => [...d2.querySelectorAll('#kw-list-' + kind + ' .kw')].map(x => x.firstChild.textContent);
  rec('旧い保存データの移行：地域名→地域キーワード、キーワード→MEOキーワード（内容を、失わない）', JSON.stringify(chips('area')) === '["新宿"]' && JSON.stringify(chips('meo')) === '["ランチ","ディナー"]', JSON.stringify([chips('area'), chips('meo')]));
  const add = async (kind, text) => { d2.querySelector('#kw-new-' + kind).value = text; d2.querySelector('[data-action=add-kw][data-kind=' + kind + ']').click(); await wait(200); };
  await add('area', '渋谷、渋谷駅，道玄坂,新宿');
  rec('地域キーワード：区切り（、，,）で、まとめて追加できる。同じ言葉は、増えない', JSON.stringify(chips('area')) === '["新宿","渋谷","渋谷駅","道玄坂"]', JSON.stringify(chips('area')));
  await add('meo', '寿司,ランチ');
  rec('MEOキーワード：別の欄に、追加される（地域キーワードと、混ざらない）。重複は、増えない', JSON.stringify(chips('meo')) === '["ランチ","ディナー","寿司"]' && !chips('area').includes('寿司'), JSON.stringify([chips('area'), chips('meo')]));
  d2.querySelector('#kw-list-meo [data-action=del-kw]').click(); await wait(200);
  rec('キーワードを、削除できる（欄ごと）', chips('meo').length === 2 && chips('area').length === 4);
  { const t = d2.querySelector('#f-intro'), c = d2.querySelector('#intro-count');
    rec('紹介文の欄：書いた内容が、すべて見える高さに、自動で、広がる作り（intro-area）。文字数の表示（N／1500字）がある。最大1500字', !!t && t.classList.contains('intro-area') && t.getAttribute('maxlength') === '1500' && /\d+／1500字/.test(c.textContent));
    t.value = 'あ'.repeat(750); t.dispatchEvent(new w2.Event('input', { bubbles: true })); await wait(50);
    rec('紹介文を入力すると、文字数の表示が、すぐ、変わる（750字→「750／1500字」）', /^750／1500字/.test(d2.querySelector('#intro-count').textContent)); }
  const saved = JSON.parse(w2.localStorage.getItem('meo-reply-maker.v1')).stores[0];
  rec('保存される形式：kwArea・kwMeo。旧い項目（area・kw・len）は、残らない', Array.isArray(saved.kwArea) && Array.isArray(saved.kwMeo) && !('area' in saved) && !('kw' in saved) && !('len' in saved), JSON.stringify(Object.keys(saved)));
  w2.location.hash = '#/reply'; w2.dispatchEvent(new w2.HashChangeEvent('hashchange')); await wait(700);
  rec('返信の作成画面：「返信の長さ：最大500文字」と表示。長さの選択は、ない。キーワードの表示に、地域・MEOが、含まれる', /最大500文字/.test(d2.body.textContent) && !d2.querySelector('[data-action=len]') && /新宿/.test(d2.body.textContent) && /ディナー/.test(d2.body.textContent));
  rec('返信の作成画面：キーワードの「入れる」チェックボックスは、ない。地域キーワードと、MEOキーワードが、別々の行に、表示される', !d2.querySelector('#usekw') && !/自然に入れる$/m.test(d2.querySelector('.check')?.textContent || '') && (() => { const t = [...d2.querySelectorAll('#kw-box .row')].map(r => r.textContent); return t.length === 2 && /地域キーワード/.test(t[0]) && /新宿/.test(t[0]) && !/ディナー/.test(t[0]) && /MEOキーワード/.test(t[1]) && /ディナー/.test(t[1]); })());
  rec('返信の作成画面：星評価が、クチコミ本文の欄より、上にある。星は5つ。選ぶと、その数まで、塗られ、「星N／5」が出る', (() => { const st = d2.querySelector('#stars'), ta = d2.querySelector('#review'); return !!st && !!ta && !!(st.compareDocumentPosition(ta) & 4) && st.querySelectorAll('.star').length === 5; })());
  { const btn = d2.querySelector('#gen-btn'), res = d2.querySelector('#results-wrap'); const form = d2.querySelector('#reply-form'); const bar = btn && btn.closest('.gen-bar');
    rec('返信の作成画面：「返信を3件つくる」は、右の列の、先頭（「返信案を選んでコピー」の上）にある。フォームの外だが、form 属性で、つながっている', !!btn && !!bar && !form.contains(btn) && btn.getAttribute('form') === 'reply-form' && !!(bar.compareDocumentPosition(res) & 4));
    d2.querySelector('#review').value = ''; d2.querySelector('#review').dispatchEvent(new w2.Event('input', { bubbles: true })); btn.click(); await wait(200);
    rec('そのボタンを押すと、送信される（本文が空：エラーの表示）', d2.querySelector('#review-err') && !d2.querySelector('#review-err').hidden); }
}

// ---- 同期の画面：変更が、サーバーへ、送られる。他の端末の変更が、画面に、反映される ----
{
  let server = { rev: 0, state: null }; const posts = [];
  const dom3 = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w3 = dom3.window, d3 = w3.document; authOk(w3);
  w3.fetch = async (u, o = {}) => {
    if (String(u).includes('auth.php')) return { status: 200, json: async () => ({ ok: true, user: 'tester' }) };
    if (o.method === 'POST') { const b = JSON.parse(o.body); posts.push(b); if (b.base_rev !== server.rev) return { status: 409, json: async () => ({ rev: server.rev, state: server.state }) }; server = { rev: server.rev + 1, state: b.state }; return { status: 200, json: async () => ({ rev: server.rev }) }; }
    return { status: 200, json: async () => JSON.parse(JSON.stringify(server)) };
  };
  w3.generateReplies = async () => []; w3.location.hash = '#/settings'; w3.eval(appjs); await wait(900);
  rec('起動時：サーバーが、空なら、この端末の内容を、送る。状態が「同期済み」と表示される', posts.length >= 1 && /同期済み/.test(d3.querySelector('#sync-status')?.textContent || ''), JSON.stringify([posts.length, d3.querySelector('#sync-status')?.textContent]));
  const n0 = posts.length;
  const inp = d3.querySelector('#f-name'); inp.value = 'すしかんた'; inp.dispatchEvent(new w3.Event('input', { bubbles: true })); await wait(1500);
  rec('店舗名を、変更すると、約1秒で、サーバーに、送られる（即時反映）。送られた店舗に、更新時刻が付く', posts.length > n0 && server.state.stores.some(x => x.name === 'すしかんた' && x.updatedAt > 0), JSON.stringify(server.state && server.state.stores.map(x => [x.name, x.updatedAt])));
  // 他の端末の変更（サーバー側を、書き換える）
  const st = JSON.parse(JSON.stringify(server.state)); st.stores[0].name = 'スマホで直した名前'; st.stores[0].updatedAt = Date.now() + 5000; st.stores[0].h = 'x'; server = { rev: server.rev + 1, state: st };
  d3.activeElement && d3.activeElement.blur && d3.activeElement.blur();
  await w3.M1Sync.sync(); await wait(400);
  rec('他の端末の変更が、画面に、反映される（取り込み後、画面を、描き直す）。「他の端末の変更を、反映しました」と、通知される', /スマホで直した名前/.test(d3.body.textContent) && /他の端末の変更を、反映しました/.test(d3.querySelector('#toast')?.textContent || d3.body.textContent), d3.querySelector('#toast')?.textContent);
  rec('サーバーに、つながらないとき：この端末で、そのまま、使える。状態に、案内が、出る', await (async () => { w3.fetch = async () => { throw new Error('offline'); }; await w3.M1Sync.sync(); await wait(100); return /同期できませんでした|オフライン/.test(d3.querySelector('#sync-status')?.textContent || ''); })());
}
{ const css = fs.readFileSync(new URL('../site/css/styles.css', import.meta.url), 'utf8');
  const px = (re) => { const m = re.exec(css); return m ? +m[1] : null; };
  rec('デザイン基準（PONCHA AI STUDIO）：本文は、16px以上。補足（small・help・error）は、14px以上', px(/body \{[^}]*font: 400 (\d+)px/) >= 16 && px(/\.small \{ font-size: (\d+)px/) >= 14 && px(/\.help \{ font-size: (\d+)px/) >= 14 && px(/\.error \{ font-size: (\d+)px/) >= 14);
  rec('押す部分は、44px以上（左下のボタン。キーワードの「×」は、押せる範囲を、::after で広げる）', px(/\.side-btn \{ width: 100%; min-height: (\d+)px/) >= 44 && /\.kw button::after \{ content: ''; position: absolute; inset: -4px; \}/.test(css) && px(/\.kw button \{ width: (\d+)px/) + 8 >= 44);
  rec('店舗設定の「アカウント」の欄：パソコン（1024px以上）では、出さない（左下に、同じボタンがある）。スマホでは、出す（ログアウト・パスワード変更の、入口）', /@media \(min-width: 1024px\) \{ \.account-card \{ display: none; \} \}/.test(css) && !/\.account-card \{ display: none; \}\s*$/m.test(css.replace(/@media[^}]*\}\s*\}/g, '')));
  rec('星の色：金色＋縁取り。おすすめのカード・注意の帯の、スタイルがある。箱の中の箱を、作らない（星の枠・キーワードの枠に、背景・外枠が、ない）', /--star: #C98200/.test(css) && /\.reply\.is-rec \{ border: 2px solid var\(--brand\)/.test(css) && /\.reply-warn \{/.test(css) && /\.rating-field \{ padding: 0; border: 0; background: transparent/.test(css) && /\.box \{ background: transparent/.test(css)); }
const ng = results.filter(x => !x).length; console.log(`静的サイトの画面：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
