-- 検証用の補助（v6.2の追加試験用。既存の 検証用-試験の補助.sql は変更せず、追加の関数のみ定義する）。統合版には含めない。
-- ロールと架空のスタッフとして、文がエラーなく実行できることを確認（影響は取り消す）
create or replace function verify.ok_as(p_grp text, p_name text, p_role text, p_uid text, p_stmt text) returns text language plpgsql as $$
declare ok boolean; msg text := 'OK';
begin
  begin
    perform set_config('request.jwt.claim.sub', coalesce(p_uid,''), true);
    execute format('set local role %I', p_role);
    execute p_stmt; execute 'reset role';
    ok := true; raise exception '__rollback__';
  exception when others then
    execute 'reset role';
    if sqlerrm = '__rollback__' then null; else ok := false; msg := sqlerrm; end if;
  end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'成功',case when ok then '合格' else '不合格' end,left(msg,300));
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
-- 顧客間の漏えいの走査：client_id 列を持つ全ての表について、指定のロール・スタッフで、他の顧客（p_other）の行が見える件数を数える。
-- 見えた表が0件なら合格。あわせて、他の顧客の行が実在する表の数（走査の有効範囲）を記録する
create or replace function verify.leak_scan(p_grp text, p_name text, p_uid text, p_other uuid) returns text language plpgsql as $$
declare r record; n bigint; actual bigint; leaked text := ''; covered int := 0; total int := 0; errs text := '';
begin
  for r in select c.table_name from information_schema.columns c join information_schema.tables t on t.table_schema = c.table_schema and t.table_name = c.table_name
           where c.table_schema = 'public' and c.column_name = 'client_id' and t.table_type = 'BASE TABLE' order by 1 loop
    total := total + 1;
    execute format('select count(*) from %I where client_id = $1', r.table_name) into actual using p_other;
    if actual > 0 then covered := covered + 1; end if;
    begin
      perform set_config('request.jwt.claim.sub', p_uid, true);
      set local role authenticated;
      execute format('select count(*) from %I where client_id = $1', r.table_name) into n using p_other;
      reset role;
      if n > 0 then leaked := leaked || r.table_name || '(' || n || ') '; end if;
    exception when others then reset role; errs := errs || r.table_name || ':' || left(sqlerrm,40) || ' '; end;
  end loop;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'他の顧客の行が見える表=0',
    case when leaked = '' and errs = '' then '合格' else '不合格' end,
    left('走査した表='||total||'、他の顧客の行が実在する表='||covered||case when leaked<>'' then '、見えた表='||leaked else '' end||case when errs<>'' then '、エラー='||errs else '' end,300));
  return case when leaked = '' and errs = '' then '合格' else '不合格' end||' '||p_name;
end $$;
