// 操作ログの整形（純粋な関数。試験できる）。サーバーの ops.log（操作）と auth.log（ログイン）を、1つの一覧にまとめる
const FIELD = { name: '店名', intro: '紹介文', kwArea: '地域キーワード', kwMeo: 'MEOキーワード', sign: '署名', mood: '雰囲気', useHistory: '履歴を参考にする' };
const AUTH = { login: 'ログイン', logout: 'ログアウト', change_password: 'パスワードを変更', fail_password: 'ログイン失敗（パスワード違い）', fail_unknown: 'ログイン失敗（IDなし）', fail_disabled: 'ログイン失敗（無効なID）', fail_change_password: 'パスワード変更の失敗', blocked: 'ブロック（失敗が続いた）' };
export const GROUPS = { reply: ['reply_generate', 'reply_copy'], store: ['store_add', 'store_change', 'store_trash', 'store_restore', 'store_purge', 'history_delete', 'example_add', 'example_remove'], auth: Object.keys(AUTH) };

export function labelOf(e) {
  if (e.kind === 'auth') return AUTH[e.op] || e.op;
  switch (e.op) {
    case 'reply_generate': return '返信を作成' + (e.retry ? '（作り直し）' : '') + (e.examples ? `（お手本・履歴${e.examples}件を参考）` : '');
    case 'example_add': return 'お手本を登録';
    case 'example_remove': return `お手本を外す（${e.n || 1}件）`;
    case 'reply_copy': {
      const d = Array.isArray(e.detail) ? e.detail : []; if (!d.length) return '返信をコピー（履歴に保存）';   // 旧い記録（直したかの記録が、ない）
      const parts = [d.includes('edited') ? `編集あり${e.pct ? e.pct + '%' : ''}` : 'そのまま'];
      const c = d.find((x) => String(x).startsWith('cand:')); if (c) parts.push(String(c).slice(5) + '案' + (d.includes('rec') ? '（おすすめ）' : ''));
      const rg = d.find((x) => String(x).startsWith('regen:')); if (rg) parts.push('つくり直し' + String(rg).slice(6) + '回');
      return '返信をコピー（' + parts.join('・') + '）';
    }
    case 'store_add': return '店舗を追加';
    case 'store_change': return '店舗を変更' + (Array.isArray(e.detail) && e.detail.length ? '（' + e.detail.map(k => FIELD[k] || k).join('・') + '）' : '');
    case 'store_trash': return '店舗を削除（ごみ箱へ）';
    case 'store_restore': return '店舗を元に戻す';
    case 'store_purge': return '店舗を完全に削除';
    case 'history_delete': return `履歴を削除（${e.n || 1}件）`;
    default: return e.op;
  }
}
const parseJsonLines = (text) => String(text || '').split('\n').filter(Boolean).map(l => { try { return JSON.parse(l); } catch { return null; } }).filter(Boolean);
export function parseOps(text) {
  return parseJsonLines(text).filter(j => j.t && j.op).map(j => ({ kind: 'ops', t: String(j.t), user: j.user || '', op: j.op, store: j.store || '', store_id: j.store_id || '', detail: j.detail, n: j.n, retry: !!j.retry, examples: j.examples, pct: j.pct }));
}
export function parseAuth(text) {
  return String(text || '').split('\n').filter(Boolean).map(l => { const [t, ip, user, op] = l.split('\t'); return t && op ? { kind: 'auth', t, ip, user: user || '', op, store: '' } : null; }).filter(Boolean);
}
// 絞り込みと並べ替え。戻り値：新しい順（asc=true で、古い順）
export function select(events, { user, store, group, days, now = Date.now(), limit = 50, asc = false } = {}) {
  let r = events.slice();
  if (user) r = r.filter(e => e.user === user);
  if (store) r = r.filter(e => e.store && e.store.includes(store));
  if (group && group !== 'all') { const ops = GROUPS[group]; if (!ops) throw new Error(`--op は、reply・store・auth・all のどれかです`); r = r.filter(e => ops.includes(e.op)); }
  if (days) { const cut = new Date(now - days * 86400000 + 9 * 3600e3).toISOString().slice(0, 19); r = r.filter(e => e.t.slice(0, 19) >= cut); }
  r.sort((a, b) => (a.t < b.t ? -1 : a.t > b.t ? 1 : 0));
  if (!asc) r.reverse();
  return limit ? r.slice(0, limit) : r;
}
const md = (t) => t.slice(5, 16).replace('-', '/').replace('T', ' ');   // 2026-12-22T13:30:19+09:00 → 12/22 13:30
export function formatLine(e, { ip = false } = {}) {
  return `${md(e.t)}  ${(e.user || '-').padEnd(12)} ${labelOf(e)}${e.store ? '　店舗：' + e.store : ''}${ip && e.ip ? '　' + e.ip : ''}`;
}
