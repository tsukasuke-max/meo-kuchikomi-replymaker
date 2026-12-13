-- 検証用の補助（統合版v6には含めない）。結果の記録用の表と、期待するエラー／成功を確認する関数。
create schema if not exists verify;
create table if not exists verify.results(id serial primary key, grp text, name text, expected text, outcome text, detail text, at timestamptz default now());
-- 期待するエラー：文を実行し（遅延制約も即時に評価）、エラーのメッセージが、パターンに一致すれば合格。文の影響は、取り消す
create or replace function verify.expect_error(p_grp text, p_name text, p_stmt text, p_pat text) returns text language plpgsql as $$
declare ok boolean; msg text;
begin
  begin
    execute p_stmt; execute 'set constraints all immediate';
    ok := false; msg := 'エラーなし（期待：'||p_pat||'）';
    raise exception '__rollback__';
  exception when others then
    if sqlerrm = '__rollback__' then null; else ok := sqlerrm ~* p_pat; msg := sqlerrm; end if;
  end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'エラー ~ '||p_pat,case when ok then '合格' else '不合格' end,left(msg,300));
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
-- 期待する成功：文を実行し（遅延制約も評価）、エラーがなければ合格。p_keep が真なら、影響を残す（後続の試験の準備）
create or replace function verify.expect_ok(p_grp text, p_name text, p_stmt text, p_keep boolean default false) returns text language plpgsql as $$
declare ok boolean; msg text;
begin
  begin
    execute p_stmt; execute 'set constraints all immediate';
    ok := true; msg := 'OK';
    if not p_keep then raise exception '__rollback__'; end if;
  exception when others then
    if sqlerrm = '__rollback__' then null; else ok := false; msg := sqlerrm; end if;
  end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'成功',case when ok then '合格' else '不合格' end,left(msg,300));
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
-- 値の確認：式が真なら合格
create or replace function verify.expect_true(p_grp text, p_name text, p_expr text) returns text language plpgsql as $$
declare ok boolean; msg text := 'true';
begin
  begin execute 'select '||p_expr into ok; if ok is distinct from true then msg := '偽/NULL'; ok := false; end if;
  exception when others then ok := false; msg := sqlerrm; end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'真',case when ok then '合格' else '不合格' end,left(msg,300));
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
create or replace function verify.as_user(p_uuid text) returns void language sql as $$ select set_config('request.jwt.claim.sub', p_uuid, false) $$;

-- ロール（anon／authenticated）と架空のスタッフとして、文を実行する（疑似定義による検証）。件数の確認と、エラーの確認
create or replace function verify.count_as(p_grp text, p_name text, p_role text, p_uid text, p_table text, p_expected bigint) returns text language plpgsql as $$
declare n bigint; msg text := ''; ok boolean;
begin
  begin
    perform set_config('request.jwt.claim.sub', coalesce(p_uid,''), true);
    execute format('set local role %I', p_role);
    execute format('select count(*) from %s', p_table) into n;
    execute 'reset role';
    ok := (n = p_expected); msg := '件数='||n||'（期待='||p_expected||'）';
  exception when others then execute 'reset role'; ok := false; msg := sqlerrm; end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'件数='||p_expected,case when ok then '合格' else '不合格' end,msg);
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
create or replace function verify.error_as(p_grp text, p_name text, p_role text, p_uid text, p_stmt text, p_pat text) returns text language plpgsql as $$
declare ok boolean := false; msg text := 'エラーなし';
begin
  begin
    perform set_config('request.jwt.claim.sub', coalesce(p_uid,''), true);
    execute format('set local role %I', p_role);
    execute p_stmt; execute 'reset role';
    raise exception '__rollback__';
  exception when others then
    execute 'reset role';
    if sqlerrm = '__rollback__' then null; else ok := sqlerrm ~* p_pat; msg := sqlerrm; end if;
  end;
  insert into verify.results(grp,name,expected,outcome,detail) values (p_grp,p_name,'エラー ~ '||p_pat,case when ok then '合格' else '不合格' end,left(msg,300));
  return case when ok then '合格' else '不合格' end||' '||p_name;
end $$;
