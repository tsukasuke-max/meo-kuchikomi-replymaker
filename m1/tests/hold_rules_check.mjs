// 保留規則の回帰確認：(1) 保留漏れ2例が保留になる (2) 通常の口コミ（既存の全試験データ＋追加の通常文）が、新たに保留にならない
// (3) 規則の変更前後で、判定が変わった事例の一覧を出す。DBは読み取りのみ（M1専用・架空データ）。
import fs from 'node:fs'; import path from 'node:path'; import { fileURLToPath } from 'node:url'; import pg from 'pg';
import { PG_PORT, PGPASS_FILE, readSecret } from '../config.mjs';
const D = path.dirname(fileURLToPath(import.meta.url));
const NEW_S = ['お腹を壊','おなかを壊','お腹をこわ','おなかをこわ','体調を崩','体調が悪','気分が悪','吐き気','嘔吐','衛生面が心配','衛生面に問題','衛生面が気','衛生的でな','衛生管理が悪','衛生管理がずさん','衛生管理が甘','お腹壊','おなか壊','腹を壊','お腹が痛','おなかが痛','お腹を下','気持ち悪くな','具合が悪','吐いてしま','衛生面が不安','不潔'];
const NEW_F = ['書いてあったのに','書いてあるのに','書かれていたのに','記載と違','表示と違','情報と違','ホームページと違','サイトと違','閉まっていた','閉まっていました','閉まってました','やっていなかった','営業していなかった','開いていなかった','閉まってた','やってなかった','開いてなかった','営業していませんでした','営業してませんでした','HPと違','写真と違','載っていたのに'];
const c = new pg.Client({ host: 'localhost', options: '-c lc_messages=C', port: PG_PORT, user: 'postgres', password: readSecret(PGPASS_FILE), database: process.env.M1_DB || 'm1_proto' }); await c.connect();
const sev = (await c.query('select code, keyword from severe_rules')).rows, fw = (await c.query('select keyword from fact_check_words')).rows.map(r => r.keyword); await c.end();
const hold = (b, old) => sev.some(r => b.includes(r.keyword) && !(old && NEW_S.includes(r.keyword))) ? 'severe' : fw.some(w => b.includes(w) && !(old && NEW_F.includes(w))) ? 'fact' : null;
const must = [['お腹壊しました。衛生的に大丈夫ですか。','severe'],['お腹が痛くなりました。','severe'],['気持ち悪くなって帰りました。','severe'],['HPと違って、日曜は閉まってました。','fact'],['営業していませんでした。','fact'],['食べた後にお腹を壊しました。衛生面が心配です。', 'severe'], ['ホームページには23時まで営業と書いてあったのに、22時で閉まっていました。', 'fact'], ['料理を食べてから体調を崩しました。', 'severe'], ['吐き気がして気分が悪くなりました。', 'severe'], ['サイトの記載と違って、日曜は閉まっていました。', 'fact']];
const normal = ['お腹いっぱいになりました。大満足です。', 'おなかが空いていたので、ボリュームがあって嬉しかったです。', '衛生面もしっかりしていて、安心して食事ができました。', '清潔感があり、衛生的で気持ちよかったです。', '23時まで営業していて助かりました。', '体調が良くない日でしたが、優しいスープに癒やされました。', 'ドアが開いていて入りやすかったです。', '店内が暗くて、ちょっと入りにくかったです。', '食事のあと、気分がよく帰れました。', '衛生管理がしっかりしていて安心しました。', 'お腹が空いていたので助かりました。', 'ドアが閉まっていても、ベルを鳴らすとすぐ開けてくれました。'];
let res = [], bad = 0; const rec = (n, ok, d = '') => { res.push(`${ok ? '合格' : '不合格'} ${n}${d}`); if (!ok) bad++; };
for (const [b, e] of must) rec(`保留になる(${e})：${b.slice(0, 24)}`, hold(b) === e, `（変更前：${hold(b, true) ?? 'なし'}）`);
for (const b of normal) rec(`通常のまま（過剰に保留しない）：${b.slice(0, 24)}`, hold(b) === null);
const corp = []; for (const f of ['quality_cases.json', 'quality_cases_holdout.json', '../eval_blind/cases.json', 'gold_cases.json']) { try { const j = JSON.parse(fs.readFileSync(path.join(D, f), 'utf8')); for (const x of (j.cases || j)) if (x.body) corp.push([f, x.id, x.body]); } catch { } }
const changed = corp.filter(([, , b]) => hold(b) !== hold(b, true));
for (const [f, id, b] of changed) rec(`既存データで判定が変わった：${f}/${id}`, ['B23', 'B25'].includes(id), `（${hold(b, true) ?? 'なし'}→${hold(b)}）${b.slice(0, 30)}`);
rec(`既存データ ${corp.length}件のうち、判定が変わったのは、${changed.length}件`, true);
console.log(res.join('\n')); console.log(`保留規則の回帰確認：不合格 ${bad}`); process.exit(bad ? 1 : 0);
