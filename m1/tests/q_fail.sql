select grp || ' | ' || name || ' | ' || left(detail, 200) from verify.results where outcome <> '合格' order by id;
