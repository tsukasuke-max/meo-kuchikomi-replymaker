// バックアップからの復元（scripts/site_add_stores_lib.mjs の restoreStores・compareStores・parseBackupName）。架空のデータのみ
import { restoreStores, compareStores, parseBackupName, storeKey } from '../scripts/site_add_stores_lib.mjs';
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log(`${ok ? '合格' : '不合格'} ${n}${ok ? '' : ' :: ' + d}`); };
const mk = (id, name, o = {}) => ({ id, name, intro: name + 'の紹介文', kwArea: ['地'], kwMeo: ['メ'], sign: '', mood: 0, createdAt: 1, updatedAt: 5, h: 'x', ...o });

const p = parseBackupName('20261222-065409-rev000012.json');
rec('名前の読み取り：日時と rev', p && p.at === '2026-12-22 06:54:09' && p.rev === 12 && parseBackupName('state-x.json') === null && parseBackupName('../x.json') === null);

const backup = { stores: [mk('a', '店A', { intro: '昔の紹介文' }), mk('b', '店B'), mk('c', '店C')], history: [{ id: 'old' }] };
const current = { stores: [mk('a', '店A', { intro: '空', updatedAt: 50 }), mk('d', '店D（あとから追加）', { createdAt: 9 }), mk('c', '店C', { trashedAt: 40 })], history: [{ id: 'h1' }, { id: 'h2' }], deleted: { b: 30 }, histDeleted: {}, currentStoreId: 'a' };
const snap = JSON.stringify(current);

const cmp = compareStores(current, backup);
rec('比較：同じ／内容が違う／現在ない／削除済み（ごみ箱）', cmp.find(x => x.name === '店A').state === '内容が違う' && cmp.find(x => x.name === '店B').state === '現在ない' && cmp.find(x => x.name === '店C').state === '削除済み（ごみ箱）');

const r = restoreStores(current, backup, ['店A', '店B'], { now: 1000 });
const A = r.state.stores.find(x => x.id === 'a'), B = r.state.stores.find(x => x.id === 'b');
rec('復元：指定した店舗だけ（店A：上書き／店B：追加）。紹介文が、バックアップの内容に、戻る', r.restored.map(x => `${x.name}:${x.how}`).join() === '店A:上書き,店B:追加' && A.intro === '昔の紹介文' && !!B);
rec('復元：指定しなかった店舗（店C）・あとから追加した店舗（店D）は、変えない。バックアップに、ない店舗も、消さない', JSON.stringify(r.state.stores.find(x => x.id === 'c')) === JSON.stringify(current.stores[2]) && r.state.stores.some(x => x.id === 'd') && r.state.stores.length === 4);
rec('復元：履歴・選択中の店舗は、そのまま。バックアップの履歴は、持ち込まない。元のデータは、変えない', JSON.stringify(r.state.history) === JSON.stringify(current.history) && r.state.currentStoreId === 'a' && JSON.stringify(current) === snap);
rec('復元：更新時刻が、新しくなり、比較値 h が、つく（他の端末の古い内容に、負けない）。戻した店舗の削除の記録（deleted）は、外れる', A.updatedAt >= 1000 && B.updatedAt >= 1000 && A.h === storeKey(A) && !('b' in r.state.deleted));
const r2 = restoreStores(current, backup, null, { now: 2000 });
rec('全店舗を戻す（names=null）：バックアップの3店舗が、対象。ごみ箱の店舗（店C）も、バックアップの状態（削除されていない）に、戻る', r2.restored.length === 3 && !r2.state.stores.find(x => x.id === 'c').trashedAt);
const r3 = restoreStores({ stores: [mk('z', '店B')], history: [] }, backup, ['店B'], { now: 3000 });
rec('別のIDで、同じ店名が、すでにあるときは、戻さない（二重の店舗を、作らない）', r3.restored.length === 0 && r3.skipped.length === 1 && r3.state.stores.length === 1);
const r4 = restoreStores(current, backup, ['店A', '無い店']);
rec('バックアップに、ない店名は、missing に出る', r4.missing.join() === '無い店' && r4.restored.length === 1);
const ok = results.filter(Boolean).length; console.log(`\nバックアップからの復元：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
