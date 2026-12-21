// 店舗の追加（scripts/site_add_stores_lib.mjs）の試験。架空のデータのみ。サーバーには、つながない。
import fs from 'node:fs';
import { validate, buildStore, mergeStores, updateKeywords, storeKey, MAX_INTRO } from '../scripts/site_add_stores_lib.mjs';
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log(`${ok ? '合格' : '不合格'} ${n}${ok ? '' : ' :: ' + d}`); };
const good = (o = {}) => ({ name: '架空店A', intro: '架空の紹介文。', kwArea: ['木更津'], kwMeo: ['ランチ', 'カフェ'], sign: '', mood: '落ち着いた', ...o });

rec('確認：正しい一覧は、問題なし', validate([good(), good({ name: '架空店B' })]).length === 0);
rec('確認：店名なし・重複（空白・全角の違いも）・長すぎる紹介文・雰囲気の誤り・キーワードの形、を、見つける',
  (() => { const e = validate([good({ name: '' }), good({ name: 'ＡＢ 店' }), good({ name: 'ab店' }), good({ name: 'C', intro: 'あ'.repeat(MAX_INTRO + 1) }), good({ name: 'D', mood: '不明' }), good({ name: 'E', kwArea: 'x' })]); return e.length >= 5 && e.some(x => /店名が、ありません/.test(x)) && e.some(x => /重複/.test(x)) && e.some(x => /紹介文が、長すぎ/.test(x)) && e.some(x => /雰囲気/.test(x)) && e.some(x => /kwArea/.test(x)); })());
rec('確認：空の一覧は、エラー', validate([]).length === 1);

const s1 = buildStore(good({ kwArea: ['木更津', '木更津', ' 千葉 '], kwMeo: ['ランチ'] }), { now: 1000, rand: () => 0.123456789 });
rec('1店舗：画面と同じ形（id・name・intro・kwArea・kwMeo・sign・mood・createdAt）。キーワードは、重複を除き、前後の空白を取る。雰囲気は、数値（落ち着いた=2）',
  s1.name === '架空店A' && JSON.stringify(s1.kwArea) === '["木更津","千葉"]' && s1.mood === 2 && s1.sign === '' && s1.createdAt === 1000 && typeof s1.id === 'string' && s1.id.length > 3 && !('cat' in s1));
rec('紹介文は、1文字も、変えない（前後の空白・改行・連続した空白も、そのまま）', (() => { const t = '  \n先頭と末尾に空白  と\n\n\n改行があり、 連続した 空白も、ある。\n '; return buildStore(good({ intro: t })).intro === t; })());
rec('1店舗：比較値 h が、画面（sync.js）と、同じ式で、付く', s1.h === storeKey(s1) && s1.updatedAt === 1000);

const before = { stores: [{ id: 'x1', name: '既存の店', intro: '', kwArea: [], kwMeo: [], sign: '', mood: 0, createdAt: 1, updatedAt: 5, h: 'h' }], history: [{ id: 'h1', review: '口コミ' }], deleted: {}, histDeleted: {}, currentStoreId: 'x1' };
const snap = JSON.stringify(before);
const m = mergeStores(before, [good(), good({ name: '既存の店' }), good({ name: '架空店B' })], { now: 2000 });
rec('追加：新しい2店舗が、足される。同じ店名は、追加しない（スキップに、出る）', m.added.join() === '架空店A,架空店B' && m.skipped.join() === '既存の店' && m.state.stores.length === 3);
rec('追加：既存の店舗・履歴・削除の記録・選択中の店舗は、そのまま。元のデータは、変えない', JSON.stringify(m.state.stores[0]) === JSON.stringify(before.stores[0]) && JSON.stringify(m.state.history) === JSON.stringify(before.history) && m.state.currentStoreId === 'x1' && JSON.stringify(m.state.deleted) === '{}' && JSON.stringify(before) === snap);
rec('追加：ID が、重ならない', new Set(m.state.stores.map(s => s.id)).size === 3);
rec('追加：2回目は、すべてスキップ（二重に、追加されない）', (() => { const m2 = mergeStores(m.state, [good(), good({ name: '架空店B' })]); return m2.added.length === 0 && m2.skipped.length === 2 && m2.state.stores.length === 3; })());
rec('追加：空の保存（null）からも、作れる', (() => { const m3 = mergeStores(null, [good()]); return m3.state.stores.length === 1 && Array.isArray(m3.state.history); })());
rec('追加：IDが、既存と、偶然、同じでも、避ける', (() => { const m4 = mergeStores({ stores: [{ id: (0.5).toString(36).slice(2, 9), name: 'Z' }], history: [] }, [good()], { rand: () => 0.5 }); return m4.state.stores[1].id !== m4.state.stores[0].id; })());

// キーワードだけの更新
{ const base = mergeStores({ stores: [{ id: 'x1', name: '既存の店', intro: '紹介', kwArea: ['a'], kwMeo: ['m'], sign: '', mood: 1, createdAt: 1, updatedAt: 5, h: 'h' }], history: [{ id: 'h1' }], deleted: {} }, [good({ intro: '  そのままの紹介文\n', kwMeo: ['ステーキ 深夜'] })], { now: 100 }).state;
  const u = updateKeywords(base, [good({ intro: '別の紹介文（無視される）', kwMeo: ['ステーキ', '深夜'] }), { name: '既存の店', intro: 'x', kwArea: ['a'], kwMeo: ['m'], sign: '', mood: 1 }, good({ name: '無い店' })], { now: 999 });
  const t = u.state.stores.find(x => x.name === '架空店A');
  rec('キーワード更新：指定した店舗の、地域・MEOだけが、変わる。紹介文・署名・雰囲気・IDは、そのまま', JSON.stringify(t.kwMeo) === '["ステーキ","深夜"]' && t.intro === '  そのままの紹介文\n' && t.id === base.stores[1].id && t.mood === 2);
  rec('キーワード更新：比較値 h・更新時刻が、新しくなる（別の端末の古い内容に、負けない）', t.h === storeKey(t) && t.updatedAt >= 999);
  rec('キーワード更新：同じ内容の店舗は、変えない。ない店舗は、missing。履歴・ほかの店舗は、そのまま。元のデータは、変えない', u.unchanged.join() === '既存の店' && u.missing.join() === '無い店' && JSON.stringify(u.state.stores[0]) === JSON.stringify(base.stores[0]) && JSON.stringify(u.state.history) === '[{"id":"h1"}]' && u.updated.join() === '架空店A' && JSON.stringify(base.stores[1].kwMeo) === '["ステーキ 深夜"]'); }

// 実際の追加用ファイル（リポジトリの外）がある場合：形式の確認だけ
const real = process.env.M1_STORES_FILE;
if (real && fs.existsSync(real)) { const e = validate(JSON.parse(fs.readFileSync(real, 'utf8'))); rec('実際の追加用ファイル：形式に、問題なし', e.length === 0, e.join('／')); }
const ok = results.filter(Boolean).length;
console.log(`\n店舗の追加：合格 ${ok}／不合格 ${results.length - ok}`);
process.exit(ok === results.length ? 0 : 1);
