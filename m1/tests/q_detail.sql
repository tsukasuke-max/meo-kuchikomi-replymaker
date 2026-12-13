select grp || ' | ' || name || ' => ' || left(detail, 110) from verify.results where expected like 'エラー%' order by id;
