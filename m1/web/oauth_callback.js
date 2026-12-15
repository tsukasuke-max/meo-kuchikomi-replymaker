// Googleからの戻り先。認可コード・stateを、アドレスから外してから、同じサイトの要求として、サーバーへ送る（Cookieが、送られる）。結果を表示して、管理画面へ戻る
(async () => {
  const q = new URLSearchParams(location.search), msg = document.getElementById('msg'), back = document.getElementById('back');
  const body = { code: q.get('code') || '', state: q.get('state') || '', error: q.get('error') || '' };
  history.replaceState(null, '', location.pathname);   // 認可コード・stateを、アドレス・履歴から消す
  try {
    const r = await fetch('/api/admin/gbp/callback', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-M1': '1' }, body: JSON.stringify(body) });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(j.error || '連携に失敗しました');
    msg.textContent = 'Googleとの連携が、完了しました。管理画面へ戻ります…';
    setTimeout(() => location.replace('/#/gbp'), 1200);
  } catch (e) { msg.textContent = '連携できませんでした：' + e.message; back.hidden = false; }
})();
