\pset format unaligned
\pset tuples_only on
select lpad(id::text,3,'0')||' | '||outcome||' | '||grp||' | '||name||' | '||detail from verify.results order by id;
