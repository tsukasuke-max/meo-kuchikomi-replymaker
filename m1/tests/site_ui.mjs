// 静的サイトの画面（site/js/app.js）：仮のログインを使わない・保留の表示・返信案の表示（おすすめ・注意）。jsdom。返信の生成は、差し替え（AI・通信なし）
import fs from 'node:fs';
import { JSDOM } from 'jsdom';
const html = fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8').replace(/<script[^>]*><\/script>/g, '');
const appjs = fs.readFileSync(new URL('../site/js/app.js', import.meta.url), 'utf8');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log((ok ? '合格 ' : '不合格 ') + n + (ok ? '' : ' :: ' + String(d).slice(0, 300))); };
const wait = (ms) => new Promise(r => setTimeout(r, ms));
rec('index.html：旧い生成器（generator.js）を、読み込まない。本物の生成（real_generate.mjs）を、読み込む', /real_generate\.mjs/.test(fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8')) && !/generator\.js/.test(fs.readFileSync(new URL('../site/index.html', import.meta.url), 'utf8')));
const dom = new JSDOM(html, { url: 'https://example.invalid/', runScripts: 'outside-only', pretendToBeVisual: true }); const w = dom.window, d = w.document;
let mode = 'ok';
w.generateReplies = async () => {
  if (mode === 'held') { const e = new Error('hold'); e.held = { kind: 'severe', reason: '重大な内容に当たる語句が、含まれています', by: 'rule' }; throw e; }
  if (mode === 'err') { const e = new Error('x'); e.userMessage = '本日の、返信の作成の上限に達しました'; throw e; }
  return [{ tag: 'A', title: '個別対応型', text: 'ありがとうございます。パスタを楽しんでいただけて、嬉しく存じます。', recommended: true, warn: '' }, { tag: 'B', title: '簡潔型', text: 'ありがとうございます。', recommended: false, warn: '' }, { tag: 'C', title: '店舗らしさ型', text: '<script>x</script>ありがとうございます。', recommended: false, warn: '品質検査で、注意が必要です：根拠のない数値' }];
};
w.location.hash = ''; w.eval(appjs); await wait(500);
rec('仮のログイン画面を、使わない（開くと、返信の作成の画面）。ログアウトの操作は、ない', /返信文を3件つくります/.test(d.body.textContent) && !d.querySelector('[data-action=logout]') && /アクセス制限/.test(d.body.textContent));
rec('入力欄の説明に、口コミと店舗設定が、AI（Google Gemini）に送信されること・個人名を入れないことが、書かれている', /AI（Google Gemini）に送信/.test(d.body.textContent) && /個人名/.test(d.body.textContent));
const gen = async (text) => { d.querySelector('#review').value = text; d.querySelector('#review').dispatchEvent(new w.Event('input', { bubbles: true })); d.querySelector('#reply-form').dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await wait(1200); };
await gen('パスタがおいしかったです。');
rec('返信案：3件の表示。おすすめの印。注意のある案には、注意が、表示される', d.querySelectorAll('.reply').length === 3 && /おすすめ/.test(d.querySelector('.reply').textContent) && /根拠のない数値/.test(d.body.textContent));
rec('返信案の本文は、HTMLとして、解釈されない（スクリプトを、実行しない）', !d.querySelector('.reply script') && /<script>x<\/script>/.test(d.body.textContent));
mode = 'held'; await gen('お腹を壊しました。');
rec('保留：返信案は、出ず、「返信案は、作りません（人の確認が必要です）」と、理由が、表示される', d.querySelectorAll('.reply').length === 0 && /返信案は、作りません/.test(d.body.textContent) && /重大な内容/.test(d.body.textContent));
mode = 'err'; await gen('また来たいです。');
rec('エラー：分かりやすい文言が、通知される（「失敗しました」だけにしない）', /上限に達しました/.test(d.body.textContent), d.querySelector('#toast')?.textContent);
const ng = results.filter(x => !x).length; console.log(`静的サイトの画面：合格 ${results.length - ng}／不合格 ${ng}`); process.exit(ng ? 1 : 0);
