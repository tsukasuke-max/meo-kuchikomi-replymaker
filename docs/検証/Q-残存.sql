\pset format unaligned
\pset tuples_only on
select kind||' | '||status||' | '||count(*) from content_blobs group by kind,status order by 1;
select 'ledger: '||counts_by_kind::text from erasure_ledger;
select 'remaining active reply_body ids: '||string_agg(id::text||' (candidate='||exists(select 1 from reply_candidates c where c.body_content_id=b.id)||', version='||exists(select 1 from reply_versions v where v.body_content_id=b.id)||')', '; ') from content_blobs b where kind='reply_body' and status='active';
