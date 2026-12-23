// 操作ログの整形・絞り込み（scripts/site_ops_lib.mjs）。架空のデータのみ
import { parseOps, parseAuth, select, formatLine, labelOf, GROUPS } from '../scripts/site_ops_lib.mjs';
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log(`${ok ? '合格' : '不合格'} ${n}${ok ? '' : ' :: ' + String(d).slice(0, 300)}`); };
const ops = [
  { t: '2026-12-22T13:30:28+09:00', user: 'miki_meo', op: 'reply_generate', store: '蓮花', store_id: 's2' },
  { t: '2026-12-22T13:31:10+09:00', user: 'miki_meo', op: 'reply_generate', store: '蓮花', store_id: 's2', retry: true },
  { t: '2026-12-22T13:32:00+09:00', user: 'miki_meo', op: 'reply_copy', store: '蓮花' },
  { t: '2026-12-22T14:00:00+09:00', user: 'ponkabu', op: 'store_change', store: 'BAR & GRILL', detail: ['intro', 'kwArea', 'mood'] },
  { t: '2026-12-22T14:05:00+09:00', user: 'ponkabu', op: 'store_trash', store: '旧店' },
  { t: '2026-12-22T14:06:00+09:00', user: 'ponkabu', op: 'history_delete', n: 3 },
  { t: '2026-12-10T09:00:00+09:00', user: 'ponkabu', op: 'store_add', store: '古い店' },
].map(j => JSON.stringify(j)).join('\n') + '\nこれは壊れた行\n';
const auth = '2026-12-22T12:52:00+09:00\t10.0.0.1\tmiki_meo\tlogin\n2026-12-22T12:53:00+09:00\t10.0.0.9\tnobody\tfail_unknown\n';
const ev = [...parseOps(ops), ...parseAuth(auth)];
rec('読み取り：壊れた行は、飛ばす。操作7件＋ログイン2件', ev.length === 9 && ev.filter(e => e.kind === 'ops').length === 7 && ev.filter(e => e.kind === 'auth').length === 2);
rec('文言：返信を作成（作り直しは、印）／コピー／店舗の変更（変わった項目）／削除／履歴の削除（件数）／ログイン', labelOf(ev[0]) === '返信を作成' && labelOf(ev[1]) === '返信を作成（作り直し）' && labelOf(ev[2]).startsWith('返信をコピー') && labelOf(ev[3]) === '店舗を変更（紹介文・地域キーワード・雰囲気）' && labelOf(ev[4]).startsWith('店舗を削除') && labelOf(ev[5]) === '履歴を削除（3件）' && labelOf(ev.find(e => e.op === 'login')) === 'ログイン');
const now = Date.parse('2026-12-23T00:00:00+09:00');
const all = select(ev, { now, limit: 0 });
rec('並び：新しい順。asc で、古い順', all[0].t > all[all.length - 1].t && select(ev, { asc: true, limit: 0 })[0].t < select(ev, { asc: true, limit: 0 }).at(-1).t);
rec('絞り込み：ユーザー（miki_meo）→ 返信の作成2＋コピー1＋ログイン1', select(ev, { user: 'miki_meo', limit: 0 }).length === 4);
rec('絞り込み：店舗名の一部（蓮）→ その店舗の操作だけ（返信の作成・コピー）。店舗のない行（ログイン）は、出ない', select(ev, { store: '蓮', limit: 0 }).length === 3 && select(ev, { store: '蓮', limit: 0 }).every(e => e.store === '蓮花'));
rec('絞り込み：種類（reply／store／auth）。「誰が、どの店舗の返信を、作ったか」＝ --op reply --store …', select(ev, { group: 'reply', limit: 0 }).length === 3 && select(ev, { group: 'store', limit: 0 }).length === 4 && select(ev, { group: 'auth', limit: 0 }).length === 2 && select(ev, { group: 'reply', store: '蓮花', user: 'miki_meo', limit: 0 }).length === 3);
rec('絞り込み：期間（3日）→ 12/10 の記録は、出ない。件数の上限（limit）', !select(ev, { days: 3, now, limit: 0 }).some(e => e.store === '古い店') && select(ev, { limit: 2 }).length === 2);
rec('--op の、不正な値は、エラー', (() => { try { select(ev, { group: 'xxx' }); return false; } catch { return true; } })());
const line = formatLine(ev[0]); const lineIp = formatLine(ev.find(e => e.op === 'login'), { ip: true });
rec('1行の形：日時（月/日 時:分）・ユーザー・操作・店舗。IPは、指定したときだけ', /^12\/22 13:30  miki_meo\s+返信を作成　店舗：蓮花$/.test(line) && !formatLine(ev.find(e => e.op === 'login')).includes('10.0.0.1') && lineIp.includes('10.0.0.1'), line);
rec('返信のコピー：編集あり（変更の割合・案・おすすめ・つくり直し）／そのまま／旧い記録（詳細なし）の、文言', labelOf({ kind: 'ops', op: 'reply_copy', detail: ['edited', 'cand:B', 'regen:2'], pct: 43 }) === '返信をコピー（編集あり43%・B案・つくり直し2回）' && labelOf({ kind: 'ops', op: 'reply_copy', detail: ['asis', 'cand:A', 'rec'] }) === '返信をコピー（そのまま・A案（おすすめ））' && labelOf({ kind: 'ops', op: 'reply_copy' }) === '返信をコピー（履歴に保存）' && labelOf({ kind: 'ops', op: 'reply_copy', detail: [] }) === '返信をコピー（履歴に保存）');
rec('お手本：登録・外す・返信の作成での、お手本の件数が、文言に出る', labelOf({ kind: 'ops', op: 'example_add' }) === 'お手本を登録' && labelOf({ kind: 'ops', op: 'example_remove', n: 2 }) === 'お手本を外す（2件）' && labelOf({ kind: 'ops', op: 'reply_generate', examples: 3 }) === '返信を作成（お手本・履歴3件を参考）' && labelOf({ kind: 'ops', op: 'reply_generate' }) === '返信を作成');
rec('種類の一覧に、すべての操作が、含まれる（表示されない操作が、ない）', ['reply_generate', 'reply_copy', 'store_add', 'store_change', 'store_trash', 'store_restore', 'store_purge', 'history_delete', 'example_add', 'example_remove'].every(o => Object.values(GROUPS).flat().includes(o)));
const ok = results.filter(Boolean).length; console.log(`\n操作ログの整形：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
