select 'tables='||count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r';
select 'views='||count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='v';
select 'functions(total)='||count(*)||' security_definer='||count(*) filter (where prosecdef)||' trigger_functions='||count(*) filter (where prorettype='trigger'::regtype) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public';
select 'rpc(authenticated executable, non-helper)='||count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'admin\_%';
select 'policies='||count(*)||' restrictive='||count(*) filter (where permissive='RESTRICTIVE') from pg_policies where schemaname='public';
select 'triggers='||count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and not t.tgisinternal;
select 'rls_enabled_tables='||count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and c.relrowsecurity;
select 'types(enum)='||count(*) from pg_type t join pg_namespace n on n.oid=t.typnamespace where n.nspname='public' and t.typtype='e';
select 'schema_fingerprint='||md5(string_agg(x, '|' order by x)) from (
  select 'T:'||c.relname||':'||a.attname||':'||format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull as x from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and a.attnum>0 and not a.attisdropped
  union all select 'F:'||p.proname||':'||md5(p.prosrc)||':'||coalesce(p.proconfig::text,'')||':'||pg_get_userbyid(p.proowner) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
  union all select 'P:'||tablename||':'||policyname||':'||coalesce(qual,'') from pg_policies where schemaname='public') s;
