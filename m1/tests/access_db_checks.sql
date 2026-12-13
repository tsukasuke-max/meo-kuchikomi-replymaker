-- 通常利用（店舗専用URL・担当者コード）のDB検査。架空データのみ。使い方：psql -d m1_access_test -f tests/access_db_checks.sql（トランザクション内で実行し、最後に巻き戻す）
\set ON_ERROR_STOP on
begin;
create temp table res(name text, ok boolean);
do $$ declare st stores; op staff; ql staff; u uuid; v boolean; n int;
begin
  select * into st from stores limit 1; select * into op from staff where role = 'operator' limit 1; select * into ql from staff where role = 'quality_lead' limit 1;
  insert into store_access_urls(client_id, store_id, token_hash, expires_at, created_by, created_at)
    values (st.client_id, st.id, repeat('a', 64), now() - interval '1 day', (select id from staff where role = 'admin' limit 1), now() - interval '10 days') returning id into u;
  insert into res select '期限切れのURLは、解決されない', (select count(*) from m1_resolve_url(repeat('a', 64))) = 0;
  update staff_codes set revoked_at = now(), revoked_by = (select id from staff where role = 'admin' limit 1) where staff_id = op.id and revoked_at is null;
  insert into staff_codes(staff_id, code_hmac, expires_at, issued_by, issued_at) values (op.id, repeat('b', 64), now() - interval '1 day', (select id from staff where role = 'admin' limit 1), now() - interval '10 days');
  insert into res select '期限切れのコードは、解決されない', (select count(*) from m1_resolve_code(repeat('b', 64))) = 0;
  insert into res select '期限切れのURL・コードでは、セッションが有効にならない', not m1_session_valid(u, (select id from staff_codes where code_hmac = repeat('b', 64)), op.id);
  begin insert into staff_codes(staff_id, code_hmac, expires_at, issued_by) values (ql.id, repeat('c', 64), now() + interval '1 day', ql.id); v := false; exception when others then v := true; end;
  insert into res values ('品質責任者には、コードを発行できない（DBの制約）', v);
  begin update store_access_urls set expires_at = expires_at + interval '30 days' where id = u; v := false; exception when others then v := true; end;
  insert into res values ('URLの期限は、後から延長できない', v);
  begin delete from store_access_urls where id = u; v := false; exception when others then v := true; end;
  insert into res values ('URLは、削除できない', v);
  begin delete from access_events; v := false; exception when others then v := true; end;
  perform m1_record_access(u, op.id, 'code_ok');
  begin update access_events set event = 'logout'; v := v and false; exception when others then v := v and true; end;
  insert into res values ('アクセスの記録は、書き換え・削除できない', v);
  begin set local role authenticated; perform count(*) from store_access_urls; v := false; exception when others then v := true; end; reset role;
  insert into res values ('利用者ロールは、URLの表を直接読めない', v);
  begin set local role authenticated; perform m1_resolve_url(repeat('a', 64)); v := false; exception when others then v := true; end; reset role;
  insert into res values ('利用者ロールは、サーバー専用の関数を呼べない', v);
  begin set local role authenticated; perform rpc_list_access(); v := false; exception when others then v := true; end; reset role;
  insert into res values ('運用担当者・品質責任者は、アクセスの管理RPCを呼べない（管理者以外）', v);
end $$;
select case when ok then '合格 ' else '不合格 ' end || name from res;
select 'DB検査：不合格 ' || count(*) from res where not ok;
rollback;
