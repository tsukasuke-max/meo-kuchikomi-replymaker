-- =====================================================================
-- M1：AIの利用量の記録（2026-12-14 利用者の承認）
-- 追加：表 ai_usage_events（追記専用）／RPC rpc_record_ai_usage（記録）。読み取りは、統括管理者・品質責任者のみ（顧客・店舗の範囲）。
-- 保存するもの：処理の種類・プロバイダー・モデル・成否・呼び出し回数・再試行・エラー数・エラーの種類・トークン数・推定料金・店舗・顧客・記録した人・日時。
-- 保存しないもの：プロンプト・口コミ本文・返信本文・APIキー・投稿者名（個人情報・秘密情報を、この表に入れない）。
-- 変更しないもの：既存の表・RPC・権限・RLS・監査。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create table ai_usage_events (   -- 追記専用
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null,
  store_id uuid not null,
  task text not null check (task in ('analyze', 'plan', 'generate')),
  provider text not null check (provider in ('local-stub', 'gemini')),
  model text check (model is null or length(model) <= 100),
  ok boolean not null,
  calls int not null check (calls between 0 and 100),
  retries int not null check (retries between 0 and 100),
  errors int not null check (errors between 0 and 100),
  error_kind text check (error_kind is null or length(error_kind) <= 40),
  input_tokens bigint not null check (input_tokens >= 0),
  output_tokens bigint not null check (output_tokens >= 0),
  thought_tokens bigint not null check (thought_tokens >= 0),
  est_cost_usd numeric(14, 8) check (est_cost_usd is null or est_cost_usd >= 0),   -- 推定。単価が未登録なら null
  price_known boolean not null,
  price_verified boolean not null,                                                  -- 単価が、公式ページで確認済みか
  created_by uuid not null references staff(id),
  at timestamptz not null default now(),
  foreign key (store_id, client_id) references stores(id, client_id)
);
create index ai_usage_events_store_at on ai_usage_events (store_id, at);

create trigger trg_ai_usage_events_append_only before update or delete on ai_usage_events for each row execute function _m1_forbid();
create trigger trg_ai_usage_events_trunc before truncate on ai_usage_events for each statement execute function _m1_forbid();

alter table ai_usage_events enable row level security;
create policy p_ai_usage_sel on ai_usage_events for select to authenticated using (app_can_access(client_id, store_id) and app_role() in ('admin', 'quality_lead'));
create policy g_ai_usage on ai_usage_events as restrictive for all to authenticated, anon using (app_gate_status());
grant select on ai_usage_events to authenticated;

create function rpc_record_ai_usage(p_store uuid, p_events jsonb) returns int
language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare s stores; e jsonb; n int := 0;
begin
  s := _m1_store(p_store); perform _m1_require('generate_reply');
  if p_events is null or jsonb_typeof(p_events) <> 'array' or jsonb_array_length(p_events) > 20 then raise exception 'events must be an array of at most 20' using errcode = '22023'; end if;
  for e in select * from jsonb_array_elements(p_events) loop
    insert into ai_usage_events(client_id, store_id, task, provider, model, ok, calls, retries, errors, error_kind, input_tokens, output_tokens, thought_tokens, est_cost_usd, price_known, price_verified, created_by)
    values (s.client_id, s.id, e->>'task', e->>'provider', e->>'model', coalesce((e->>'ok')::boolean, false), coalesce((e->>'calls')::int, 0), coalesce((e->>'retries')::int, 0), coalesce((e->>'errors')::int, 0), e->>'error_kind',
            coalesce((e->>'input_tokens')::bigint, 0), coalesce((e->>'output_tokens')::bigint, 0), coalesce((e->>'thought_tokens')::bigint, 0), (e->>'est_cost_usd')::numeric,
            coalesce((e->>'price_known')::boolean, false), coalesce((e->>'price_verified')::boolean, false), auth.uid());   -- 日時は、DBの時刻（クライアントの値を、使わない）
    n := n + 1;
  end loop;
  return n;
end $$;
grant execute on function rpc_record_ai_usage(uuid, jsonb) to authenticated;

reset role;
commit;
