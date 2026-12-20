/* 診断：サーバーに置いたファイルの組み合わせ（新旧の食い違い）・モジュールの読み込み・AIへの接続を、確認する。口コミの内容は、送らない。 */
(function () {
  'use strict';
  const rows = document.getElementById('rows');
  const add = (name, ok, detail) => { const tr = document.createElement('tr'); const c = (t, cls) => { const td = document.createElement('td'); td.textContent = t; if (cls) td.className = cls; tr.appendChild(td); }; c(name); c(ok === null ? '（確認のみ）' : ok ? 'OK' : '問題あり', ok === null ? '' : ok ? 'ok' : 'ng'); c(detail || ''); rows.appendChild(tr); };
  async function text(path) { const r = await fetch(path + '?_=' + Date.now(), { credentials: 'same-origin', cache: 'no-store' }); return { status: r.status, type: r.headers.get('content-type') || '', body: r.status === 200 ? await r.text() : '' }; }
  // 期待する内容（新しい版にだけ、含まれる印）
  const FILES = [
    ['index.html', '同期のスクリプトを、読み込む', (b) => /js\/sync\.js/.test(b) && /real_generate\.js/.test(b)],
    ['js/app.js', '地域キーワード・最大500文字・同期に対応した版', (b) => /MAX_REPLY_LEN/.test(b) && /M1Sync/.test(b) && /kwArea/.test(b)],
    ['js/sync.js', '同期のスクリプト', (b) => /M1Sync/.test(b)],
    ['js/real_generate.js', '最大の文字数（maxLen）に対応した版', (b) => /maxLen/.test(b) && /kwArea/.test(b)],
    ['js/m1/quality_check.js', '最大の文字数の指定（maxReplyLen）に対応した版', (b) => /maxReplyLen/.test(b)],
    ['js/m1/ai/pipeline.js', '最大の文字数の指定（max_reply_len）を、渡す版', (b) => /max_reply_len/.test(b)],
    ['js/m1/rules_data.js', '保留の規則', (b) => /SEVERE_RULES/.test(b)],
    ['js/m1/models.js', 'モデル・指示', (b) => /SYSTEM_TEXTS/.test(b)],
  ];
  document.getElementById('run').addEventListener('click', async () => {
    rows.textContent = '';
    for (const [path, label, test] of FILES) {
      try {
        const r = await text(path);
        const mjs = /\.m?js$/.test(path); const typeOk = !mjs || /javascript/.test(r.type);
        add(path, r.status === 200 && typeOk && test(r.body), `HTTP ${r.status}／${r.type || '-'}／${label}${r.status === 200 && !test(r.body) ? '：古い版か、別のファイルです' : ''}${mjs && !typeOk ? '：JavaScriptとして、配信されていません（.htaccess を確認）' : ''}`);
      } catch (e) { add(path, false, '取得できません：' + e.message); }
    }
    try { const m = await import('./real_generate.js?_=' + Date.now()); add('モジュールの読み込み（real_generate.js と、その、importの連鎖）', typeof window.generateReplies === 'function', typeof window.generateReplies === 'function' ? 'window.generateReplies が、使えます' : 'window.generateReplies が、定義されていません'); }
    catch (e) { add('モジュールの読み込み（real_generate.js と、その、importの連鎖）', false, String(e && e.message || e).slice(0, 300) + '（どれかの .mjs が、ない・形式が、違う・古い、可能性）'); }
    try { const r = await fetch('api/state.php', { credentials: 'same-origin', headers: { 'X-M1': '1' } }); const j = await r.json().catch(() => null); add('設定の保存（api/state.php）', r.status === 200 && !!j, `HTTP ${r.status}${j && j.error ? '：' + j.error.message : ''}${j && typeof j.rev === 'number' ? '／rev=' + j.rev : ''}`); }
    catch (e) { add('設定の保存（api/state.php）', false, e.message); }
    try {   // セキュリティヘッダー（.htaccess の設定）。ログインした状態で、見える
      const r = await fetch('./?_=' + Date.now(), { credentials: 'same-origin', cache: 'no-store' });
      const need = ['content-security-policy', 'x-frame-options', 'strict-transport-security', 'x-content-type-options', 'referrer-policy'];
      const miss = need.filter(h => !r.headers.get(h));
      add('セキュリティヘッダー（CSP・X-Frame-Options・HSTS など）', miss.length === 0, miss.length ? '足りないヘッダー：' + miss.join('、') + '（サーバーの .htaccess に、設定が、残っていません。site/.htaccess の内容を、反映してください）' : '5つとも、設定されています');
    } catch (e) { add('セキュリティヘッダー', false, e.message); }
    add('ブラウザ', null, navigator.userAgent.slice(0, 120));
  });
  document.getElementById('ai').addEventListener('click', async () => {
    try {
      const sys = await import('./m1/models.js?_=' + Date.now());
      const r = await fetch('api/gemini.php', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ task: 'analyze', input: JSON.stringify({ task: 'analyze', review: { star: 5, body: 'ありがとうございました。' }, store: { tone: 'polite' } }) }) });
      const t = await r.text(); let j = null; try { j = JSON.parse(t); } catch (e) { /* 本文が、JSONでない */ }
      const msg = j && j.error ? `${j.error.code}：${j.error.message}` : (j && j.steps ? '応答あり' : t.slice(0, 120));
      add('AIへの接続（api/gemini.php → Gemini）', r.status === 200 && !!(j && j.steps), `HTTP ${r.status}／${msg}／モデル：${Object.values(sys.MODELS).join('・')}`);
    } catch (e) { add('AIへの接続（api/gemini.php → Gemini）', false, String(e && e.message || e).slice(0, 300)); }
  });
})();
