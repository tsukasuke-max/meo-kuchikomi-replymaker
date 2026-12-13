\pset format unaligned
\pset tuples_only on
select grp||' | '||name||' | '||detail from verify.results where outcome = '不合格' order by id;
