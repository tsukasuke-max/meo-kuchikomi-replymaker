\pset format unaligned
\pset tuples_only on
select column_name||' '||udt_name||' '||is_nullable||' '||coalesce(column_default,'') from information_schema.columns where table_schema='public' and table_name in ('anonymization_reviews','erasure_requests','erasure_request_events','anonymized_texts') order by table_name, ordinal_position;
select conname||' : '||pg_get_constraintdef(oid) from pg_constraint where conrelid='anonymization_reviews'::regclass and contype='c';
select 'admin_caps: '||string_agg(capability, ',') from role_capabilities where role='admin' and capability like 'erasure%';
