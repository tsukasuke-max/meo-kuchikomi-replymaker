select outcome || '|' || count(*) from verify.results group by outcome order by 1;
