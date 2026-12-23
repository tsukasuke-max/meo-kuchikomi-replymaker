/* 店舗設定・履歴の、端末間の同期。サーバー（api/state.php）に、利用者ごとに、保存する。
 *  ・変更は、すぐ（約0.7秒後）、サーバーへ送る。他の端末は、約20秒ごと・画面に戻ったとき・フォーカスしたときに、最新を取り込む。
 *  ・2つの端末が、同時に、変更したときは、統合する（店舗は、新しい更新を、優先。削除は、記録して、伝える。履歴は、和集合）。
 *  ・同期するもの：stores・history・deleted・histDeleted。端末ごとのもの（現在の店舗の選択など）は、同期しない。
 *  ・サーバーに、つながらないときは、この端末の中で、そのまま、使える（つながったときに、送る）。
 */
(function (root) {
  'use strict';
  const API = 'api/state.php', REVKEY = 'meo-reply-maker.rev', HIST_MAX = 200, EX_MAX = 20;   // お手本は、1店舗20件まで
  const obj = (o) => (o && typeof o === 'object' && !Array.isArray(o) ? o : {});   // PHPは、空のオブジェクトを、[] で返すことがある

  // ---- 統合（純粋な関数。試験できる）----
  const storeKey = (s) => { const { updatedAt, h, ...rest } = s; return JSON.stringify(rest, Object.keys(rest).sort()); };
  function touch(state, now = Date.now()) {   // 内容が、変わった店舗に、更新時刻を付ける
    for (const s of state.stores) { const h = storeKey(s); if (s.h !== h) { s.h = h; s.updatedAt = now; } }
    return state;
  }
  const maxTs = (a, b) => { const o = { ...obj(a) }; for (const [k, v] of Object.entries(obj(b))) o[k] = Math.max(Number(o[k]) || 0, Number(v) || 0); return o; };
  function merge(a, b) {
    const deleted = maxTs(a.deleted, b.deleted), histDeleted = maxTs(a.histDeleted, b.histDeleted);
    const stores = new Map();
    for (const s of [...(a.stores || []), ...(b.stores || [])]) {
      const cur = stores.get(s.id);
      if (!cur || (s.updatedAt || 0) > (cur.updatedAt || 0) || ((s.updatedAt || 0) === (cur.updatedAt || 0) && JSON.stringify(s) > JSON.stringify(cur))) stores.set(s.id, s);
    }
    for (const [id, s] of [...stores]) if ((Number(deleted[id]) || 0) >= (s.updatedAt || 0) && deleted[id]) stores.delete(id);
    const hist = new Map();
    for (const h of [...(a.history || []), ...(b.history || [])]) if (h && h.id && !histDeleted[h.id] && !hist.has(h.id)) hist.set(h.id, h);
    const history = [...hist.values()].sort(byHist).slice(0, HIST_MAX);
    // お手本：履歴と、同じ考え方（IDの和集合。削除は、記録して、伝える）。店舗ごとに、新しい20件まで
    const exDeleted = maxTs(a.exDeleted, b.exDeleted); const exm = new Map();
    for (const e of [...(a.examples || []), ...(b.examples || [])]) if (e && e.id && !exDeleted[e.id] && !exm.has(e.id)) exm.set(e.id, e);
    const per = {}; const examples = [...exm.values()].sort(byEx).filter((e) => (per[e.storeId] = (per[e.storeId] || 0) + 1) <= EX_MAX);
    return { stores: [...stores.values()].sort(byStore), history, deleted, histDeleted, examples, exDeleted };
  }
  // 並び順を、決まった形にそろえる（端末ごとに、並びが違っても、同じ内容と、判定する。無限に、送り合わない）
  const byStore = (x, y) => ((x.createdAt || 0) - (y.createdAt || 0)) || String(x.id).localeCompare(String(y.id));
  const byEx = (x, y) => ((y.createdAt || 0) - (x.createdAt || 0)) || String(x.id).localeCompare(String(y.id));
  const byHist = (x, y) => String(y.date).localeCompare(String(x.date)) || String(x.id).localeCompare(String(y.id));
  const sortKeys = (o) => Object.fromEntries(Object.entries(obj(o)).sort(([a], [b]) => a.localeCompare(b)));
  const pick = (st) => ({ stores: [...(st.stores || [])].sort(byStore), history: [...(st.history || [])].sort(byHist), deleted: sortKeys(st.deleted), histDeleted: sortKeys(st.histDeleted), examples: [...(st.examples || [])].sort(byEx), exDeleted: sortKeys(st.exDeleted) });
  const same = (a, b) => JSON.stringify(pick(a)) === JSON.stringify(pick(b));

  // ---- 通信 ----
  let cfg = null, rev = Number((root.localStorage && root.localStorage.getItem(REVKEY)) || 0), busy = false, again = false, timer = null, pollTimer = null, status = '';
  const setStatus = (s) => { status = s; if (cfg && cfg.onStatus) cfg.onStatus(s); };
  const setRev = (r) => { rev = r; try { root.localStorage.setItem(REVKEY, String(r)); } catch (e) { /* ignore */ } };
  async function api(method, body) {
    const r = await root.fetch(API, { method, credentials: 'same-origin', headers: method === 'POST' ? { 'Content-Type': 'application/json', 'X-M1': '1' } : { 'X-M1': '1' }, body: body ? JSON.stringify(body) : undefined });
    let j = null; try { j = await r.json(); } catch (e) { /* ignore */ }
    return { status: r.status, json: j };
  }
  function adopt(remoteState) {   // サーバーの内容を、この端末と、統合して、反映
    const local = cfg.get(); const m = merge(local, obj(remoteState));
    const changed = !same(local, m);
    if (changed) cfg.set(m);
    return { merged: m, changed };
  }
  async function sync() {   // 取り込み → 必要なら、送る（衝突したら、統合して、やり直す）
    if (!cfg) return;
    if (busy) { again = true; return; }
    busy = true; setStatus('syncing');
    try {
      for (let i = 0; i < 5; i++) {
        const g = await api('GET');
        if (g.status === 401 || g.status === 403) { setStatus('auth'); return; }
        if (g.status !== 200 || !g.json) throw new Error('get ' + g.status);
        let merged = cfg.get(); let changed = false;
        if (g.json.state) ({ merged, changed } = adopt(g.json.state));
        setRev(g.json.rev);
        if (g.json.state && same(merged, obj(g.json.state))) { setStatus('synced'); if (changed && cfg.onRemote) cfg.onRemote(); return; }   // サーバーと、同じ：送る必要なし
        const p = await api('POST', { base_rev: rev, state: pick(merged) });
        if (p.status === 200) { setRev(p.json.rev); setStatus('synced'); if (changed && cfg.onRemote) cfg.onRemote(); return; }
        if (p.status === 409) { if (changed && cfg.onRemote) cfg.onRemote(); continue; }   // 別の端末が、先に、保存：もう一度、取り込んで、統合
        if (p.status === 413) { setStatus('toolarge'); return; }
        throw new Error('post ' + p.status);
      }
      setStatus('error');
    } catch (e) { setStatus(root.navigator && root.navigator.onLine === false ? 'offline' : 'error'); }
    finally { busy = false; if (again) { again = false; schedule(300); } }
  }
  function schedule(ms = 700) { if (!cfg) return; clearTimeout(timer); timer = setTimeout(sync, ms); }
  function start(c) {
    cfg = c; sync();
    const visible = () => !root.document || root.document.visibilityState !== 'hidden';
    pollTimer = setInterval(() => { if (visible()) sync(); }, 20000);
    if (root.document) root.document.addEventListener('visibilitychange', () => { if (visible()) sync(); });
    root.addEventListener('focus', () => sync());
    root.addEventListener('online', () => sync());
  }
  function stop() { clearTimeout(timer); clearInterval(pollTimer); cfg = null; }   // ログインが、切れたとき：同期を、止める
  root.M1Sync = { start, stop, schedule, sync, touch, storeKey, merge, pick, same, status: () => status };
})(typeof window !== 'undefined' ? window : globalThis);
