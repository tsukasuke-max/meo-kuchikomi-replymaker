// お手本の選び方（site/js/real_generate.js の pickExamples）。架空のデータのみ
globalThis.window = {};
const { pickExamples } = await import('../site/js/real_generate.js');
const results = []; const rec = (n, ok, d = '') => { results.push(ok); console.log(`${ok ? '合格' : '不合格'} ${n}${ok ? '' : ' :: ' + String(d).slice(0, 300)}`); };
const E = (id, rating, review, reply, createdAt = 1) => ({ id, rating, review, reply, createdAt });
const pool = [
  E('p1', 5, 'パスタがとても美味しかったです。スタッフも親切でした。', 'パスタ返信'),
  E('p2', 5, '雰囲気が良く、ゆっくりできました。', '雰囲気返信'),
  E('m1', 3, '味は普通でした。待ち時間が長かったです。', '普通返信'),
  E('c1', 1, '店員の態度が悪く、二度と行きません。', '苦情返信'),
  E('c2', 2, '料理が遅く、冷めていました。', '苦情返信2'),
];
const ids = (arr) => arr.map(x => x.reply).join();
const r1 = pickExamples(pool, 'ランチのパスタが美味しかったです。', 5);
rec('称賛の口コミ（星5）には、称賛のお手本が、先に来る。話題（パスタ）が近いものが、最初', r1[0].reply === 'パスタ返信' && r1[1].reply === '雰囲気返信' && r1.length === 3);
const r2 = pickExamples(pool, '料理が遅くて、冷めていました。', 2);
rec('苦情の口コミ（星2）には、苦情のお手本が、先に来る。話題が近い方が、最初', r2[0].reply === '苦情返信2' && r2[1].reply === '苦情返信');
rec('最大3件（既定）。max を、指定すれば、その件数', pickExamples(pool, 'x', 5).length === 3 && pickExamples(pool, 'x', 5, 1).length === 1 && pickExamples(pool, 'x', 5, 10).length === 5);
const long = [E('l', 5, 'あ'.repeat(900), 'い'.repeat(1500))];
const t = pickExamples(long, 'x', 5)[0];
rec('AIに渡す長さを、切る（口コミ400字・返信700字）。渡すのは、星・口コミ・返信だけ（ID・店舗・日時は、渡さない）', t.review.length === 400 && t.reply.length === 700 && JSON.stringify(Object.keys(t)) === '["rating","review","reply"]');
rec('お手本がない・壊れている・口コミか返信が、空のものは、飛ばす', pickExamples([], 'x', 5).length === 0 && pickExamples(null, 'x', 5).length === 0 && pickExamples([E('a', 5, '', 'r'), E('b', 5, 'v', ''), null, undefined], 'x', 5).length === 0);
const same = [E('o', 5, '同じ話題です', '古い', 1000), E('n', 5, '同じ話題です', '新しい', 2000)];
rec('近さが同じなら、新しいお手本が、先', pickExamples(same, '同じ話題です', 5)[0].reply === '新しい');
rec('元の配列は、変えない（並べ替えない）', (() => { const c = pool.map(x => x.id).join(); pickExamples(pool, 'x', 1); return pool.map(x => x.id).join() === c; })());
const ok = results.filter(Boolean).length; console.log(`\nお手本の選び方：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
