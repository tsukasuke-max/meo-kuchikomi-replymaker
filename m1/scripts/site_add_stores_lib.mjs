// 店舗の追加（純粋な関数。試験できる）。サーバーの保存ファイル（state-<利用者>.json）の state に、新しい店舗を足す。
// 守ること：既存の店舗・履歴・削除の記録は、変えない／同じ店名は、追加しない／画面（site/js/sync.js）と、同じ比較値（h）を付ける。
export const MOODS = { 丁寧: 0, フレンドリー: 1, 落ち着いた: 2, 元気: 3 };
export const MAX_INTRO = 1500;     // 紹介文の最大文字数（画面・AIへの受け渡しと、同じ）
export const MAX_KEYWORDS = 20;     // 1分類あたり
export const MAX_STATE_BYTES = 800000;   // サーバー（api/state.php）の、保存の上限

// sync.js の storeKey と、同じ
export const storeKey = (s) => { const { updatedAt, h, ...rest } = s; return JSON.stringify(rest, Object.keys(rest).sort()); };
const normName = (n) => String(n || '').normalize('NFKC').replace(/\s+/g, '').toLowerCase();
const uid = (rand = Math.random) => rand().toString(36).slice(2, 9);

// 入力の確認。問題があれば、メッセージの一覧を返す
export function validate(list) {
  const errs = [];
  if (!Array.isArray(list) || !list.length) return ['店舗の一覧（配列）が、空です'];
  const seen = new Set();
  list.forEach((x, i) => {
    const p = `${i + 1}件目（${x && x.name ? x.name : '店名なし'}）`;
    if (!x || typeof x !== 'object') { errs.push(`${p}：形が、不正です`); return; }
    if (!String(x.name || '').trim()) errs.push(`${p}：店名が、ありません`);
    if (String(x.name || '').length > 100) errs.push(`${p}：店名が、長すぎます（100字まで）`);
    const nn = normName(x.name); if (seen.has(nn)) errs.push(`${p}：店名が、一覧の中で、重複しています`); seen.add(nn);
    if (String(x.intro || '').length > MAX_INTRO) errs.push(`${p}：紹介文が、長すぎます（${String(x.intro).length}字／上限 ${MAX_INTRO}字）`);
    for (const k of ['kwArea', 'kwMeo']) {
      if (!Array.isArray(x[k]) || x[k].some(v => typeof v !== 'string' || !v.trim())) errs.push(`${p}：${k} は、文字列の配列にしてください`);
      else if (x[k].length > MAX_KEYWORDS) errs.push(`${p}：${k} が、多すぎます（${MAX_KEYWORDS}個まで）`);
    }
    if (!(x.mood in MOODS) && !(Number.isInteger(x.mood) && x.mood >= 0 && x.mood <= 3)) errs.push(`${p}：雰囲気は、丁寧・フレンドリー・落ち着いた・元気 のどれかに、してください`);
  });
  return errs;
}

// 1店舗分の、画面と同じ形のデータ
export function buildStore(x, { now = Date.now(), rand = Math.random, offset = 0 } = {}) {
  const dedup = (a) => [...new Set(a.map(v => v.trim()).filter(Boolean))];
  const s = {
    id: uid(rand), name: x.name.trim(), intro: String(x.intro || ''),   // 紹介文は、1文字も、変えない（前後の空白・改行も、そのまま）
   
    kwArea: dedup(x.kwArea), kwMeo: dedup(x.kwMeo), sign: String(x.sign || '').trim(),
    mood: Number.isInteger(x.mood) ? x.mood : MOODS[x.mood], createdAt: now + offset,
  };
  s.h = storeKey(s); s.updatedAt = now + offset;
  return s;
}

// state に、足す。戻り値：{ state（新しいもの）, added（名前）, skipped（すでにある名前）}
export function mergeStores(state, list, opts = {}) {
  const st = JSON.parse(JSON.stringify(state && typeof state === 'object' ? state : { stores: [], history: [] }));
  if (!Array.isArray(st.stores)) st.stores = [];
  if (!Array.isArray(st.history)) st.history = [];
  const have = new Map(st.stores.map(s => [normName(s.name), s]));
  const ids = new Set(st.stores.map(s => s.id));
  const added = [], skipped = [];
  list.forEach((x, i) => {
    const key = normName(x.name);
    if (have.has(key)) { skipped.push(x.name.trim()); return; }
    let s = buildStore(x, { ...opts, offset: i });
    for (let n = 0; ids.has(s.id) && n < 50; n++) s = { ...s, id: uid(opts.rand) };   // 重なったら、作り直す（乱数が、固定の試験でも、止まらないよう、回数に、上限）
    for (let n = 2; ids.has(s.id); n++) s = { ...s, id: `${s.id}${n}` };                 // それでも、重なるときは、番号を、付ける
    s.h = storeKey(s);   // ID を変えた場合も、比較値を、合わせる
    ids.add(s.id); st.stores.push(s); added.push(s.name);
  });
  return { state: st, added, skipped };
}
