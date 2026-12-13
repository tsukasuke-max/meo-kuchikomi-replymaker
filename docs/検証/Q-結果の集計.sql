\pset format unaligned
\pset tuples_only on
select '■ 結果の集計（グループ別）';
select grp||' | 合格='||count(*) filter (where outcome='合格')||' 不合格='||count(*) filter (where outcome='不合格') from verify.results group by grp order by grp;
select '■ 合計：合格='||count(*) filter (where outcome='合格')||' 不合格='||count(*) filter (where outcome='不合格')||' 計='||count(*) from verify.results;
select '■ 不合格の一覧';
select grp||' | '||name||' | '||detail from verify.results where outcome='不合格' order by id;
