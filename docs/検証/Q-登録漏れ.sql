\pset format unaligned
\pset tuples_only on
select table_name||'.'||column_name from vault_registry_gaps();
