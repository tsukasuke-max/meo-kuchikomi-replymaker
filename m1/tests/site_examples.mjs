// お手本の選び方（site/js/real_generate.js の pickExamples）。架空のデータのみ
globalThis.window = {};
const { pickExamples, pickReferences } = await import('../site/js/real_generate.js');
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
// ---- 履歴も、参考にする（pickReferences）----
const H = (reply, rating, review, mood, date = '2026-12-01T00:00:00Z') => ({ rating, review, reply: reply.padEnd(25, '。'), mood, date });
{ const ex = [E('x1', 5, 'ランチのパスタが美味しかったです。', '登録したお手本の返信です。'.padEnd(25, '。'), 1000)];
  const hist = [H('履歴の返信A', 5, 'ランチのパスタが美味しかったです。', 'polite'), H('履歴の返信B', 5, 'パスタが美味しかったです', 'lively')];
  const r = pickReferences({ examples: ex, history: hist, review: 'ランチのパスタが美味しかったです。', rating: 5, mood: 'polite' });
  rec('お手本と履歴が、同じくらい近いとき、登録したお手本が、先（人が選んだものを、優先）。件数の内訳（お手本・履歴）が、返る', r.picked[0].reply.startsWith('登録したお手本') && r.nEx === 1 && r.nHist === 2 && r.picked.length === 3, JSON.stringify(r));
  const rm = pickReferences({ examples: [], history: [H('丁寧な履歴', 5, '雰囲気が良かったです', 'polite'), H('元気な履歴', 5, '雰囲気が良かったです', 'lively')], review: '雰囲気が良かったです', rating: 5, mood: 'lively', max: 1 });
  rec('履歴は、いま選んだ雰囲気（元気）と、同じ雰囲気のものが、先', rm.picked[0].reply.startsWith('元気な履歴'), JSON.stringify(rm));
  const rd = pickReferences({ examples: ex, history: [{ rating: 5, review: 'x', reply: '短い返信', mood: 'polite', date: '2026-12-01T00:00:00Z' }, { ...H('', 5, 'y', 'polite'), reply: ex[0].reply }, H('使える履歴の返信', 5, 'z', 'polite')], review: 'x', rating: 5, mood: 'polite' });
  rec('履歴のうち、短すぎる返信（20字未満）と、お手本と同じ返信は、使わない', rd.picked.length === 2 && rd.nHist === 1 && !rd.picked.some(p => p.reply.startsWith('短い返信')), JSON.stringify(rd));
  const ro = pickReferences({ examples: [], history: [H('履歴のみ1', 5, 'a', 'polite'), H('履歴のみ2', 4, 'b', 'polite')], review: 'a', rating: 5, mood: 'polite' });
  rec('お手本が、ひとつも、なくても、履歴だけで、参考になる（nEx=0）。何も、ないときは、空', ro.nEx === 0 && ro.nHist === 2 && pickReferences({ examples: [], history: [], review: 'a', rating: 5 }).picked.length === 0 && pickReferences({}).picked.length === 0);
  const rc = pickReferences({ examples: [], history: [H('苦情への返信', 1, '態度が悪かったです', 'polite'), H('称賛への返信', 5, '美味しかったです', 'polite')], review: '料理が遅かったです', rating: 2, mood: 'polite', max: 1 });
  rec('評価の区分（称賛・ふつう・苦情）が、同じ履歴が、先（苦情の口コミには、苦情への返信）', rc.picked[0].reply.startsWith('苦情への返信')); }

const ok = results.filter(Boolean).length; console.log(`\nお手本の選び方：合格 ${ok}／不合格 ${results.length - ok}`); process.exit(ok === results.length ? 0 : 1);
