// GBP連携の管理API（統括管理者）。連携の開始・コールバック・拠点の取得・紐付け・解除・状態。実際のGoogleには、設定（OAuthクライアント）がなければ、接続しない（「申請・設定待ち」）。
import { createOAuth, loadOAuthConfig, describeOAuth, newStatePkce, sha256hex } from './oauth.mjs';
import { createTokenCipher } from './crypto.mjs';
import { createGbpAdapter } from './adapter.mjs';
import { createGbpService } from './service.mjs';
import { createReviewsAdapter } from './reviews_adapter.mjs';
import { createSyncService } from './sync.mjs';
import { createPostService } from './post.mjs';

export function registerGbpRoutes({ route, tx, one, q, pool, httpErr, port, hooks, env = process.env, fetchImpl }) {
  const cfg = loadOAuthConfig(env, port);
  const oauth = createOAuth(cfg, { fetchImpl });
  const cipher = createTokenCipher();
  const adapter = createGbpAdapter({ fetchImpl });
  const svc = createGbpService({ pool, oauth, cipher });
  const reviews = createReviewsAdapter({ fetchImpl });
  const sync = createSyncService({ tx, one, q, svc, reviews, hooks, cipher });
  const post = createPostService({ pool, svc, reviews, log: (...a) => console.error(...a) });
  const pending = new Map();   // stateHash → { verifier, clientId, exp }（PKCEの verifier は、メモリのみ。サーバーを再起動すると、連携の途中は、やり直し）
  const gc = () => { const t = Date.now(); for (const [k, v] of pending) if (v.exp < t) pending.delete(k); };
  const needRole = (me, roles) => { if (!roles.includes(me.role)) throw httpErr(403, 'この操作は、統括管理者のみです'); };
  const uuid = (v, name) => { if (!/^[0-9a-f-]{36}$/.test(String(v || ''))) throw httpErr(400, `${name}が不正です`); return v; };
  const noteFailure = (staffId, clientId, kind, detail) => tx(staffId, (c2) => one(c2, 'select rpc_gbp_note_failure($1, $2, $3)', [clientId, kind, String(detail || '').slice(0, 100)])).catch(() => {});

  route('GET', '/api/admin/gbp', async ({ c, me }) => {
    needRole(me, ['admin', 'quality_lead']);
    const clients = await q(c, 'select id, name from clients order by name');
    const conns = await q(c, 'select client_id, status, account_name, connected_at, last_refresh_at, last_error_kind from gbp_connections');
    const cons = await q(c, 'select distinct on (client_id) client_id, consent_version, scopes, kind, confirmed_on from gbp_consents order by client_id, at desc, id desc');
    const locs = await q(c, 'select l.id, l.client_id, l.gbp_location, l.title, l.verified, l.store_id, s.name as store_name from gbp_locations l left join stores s on s.id = l.store_id order by l.title');
    const stores = await q(c, 'select id, client_id, name from stores order by name');
    const sets = await q(c, 'select client_id, enabled, interval_minutes, lookback_days, auto_generate, daily_generate_limit, consecutive_failures, next_run_at from gbp_sync_settings');
    const runs = await q(c, 'select * from (select client_id, id, trigger, started_at, finished_at, status, pages, fetched, created, updated, unchanged, reply_changed, rehydrated, deleted, skipped, failed, error_kind, next_retry_at, row_number() over (partition by client_id order by started_at desc) rn from gbp_sync_runs) x where rn <= 10 order by started_at desc');
    const cnt = await q(c, "select client_id, count(*) filter (where review_id is not null and reply_present = false and deleted_at is null)::int as unreplied, count(*) filter (where reply_present)::int as replied, count(*) filter (where deleted_at is not null)::int as deleted from gbp_review_links group by client_id");
    const states = {}; for (const cl of clients) states[cl.id] = (await one(c, 'select rpc_gbp_sync_state($1) as v', [cl.id])).v;   // 自動同期の状態（責任者が、有効な統括管理者か）
    return { setup: describeOAuth(cfg), clients: clients.map(x => ({ ...x, sync_state: states[x.id], connection: conns.find(k => k.client_id === x.id) || { status: 'not_connected' }, consent: cons.find(k => k.client_id === x.id) || null, locations: locs.filter(l => l.client_id === x.id), stores: stores.filter(s => s.client_id === x.id), sync_settings: sets.find(k => k.client_id === x.id) || null, sync_runs: runs.filter(r => r.client_id === x.id), review_counts: cnt.find(k => k.client_id === x.id) || { unreplied: 0, replied: 0, deleted: 0 } })) };
  });

  route('POST', '/api/admin/gbp/consent', async ({ c, me, body }) => {
    needRole(me, ['admin']);
    let scopes = Array.isArray(body.scopes) ? body.scopes.map(String) : [];
    if (body.kind === 'revoked' && !scopes.length) scopes = ['review_read', 'reply_post'];   // 取り消しは、範囲の指定がなければ、すべての範囲
    return { id: (await one(c, 'select rpc_gbp_record_consent($1, $2, $3, $4, $5) as v', [uuid(body.client_id, '顧客'), String(body.version || ''), scopes, String(body.evidence || ''), body.kind === 'revoked' ? 'revoked' : 'granted'])).v };
  });

  route('POST', '/api/admin/gbp/connect', async ({ c, me, body }) => {
    needRole(me, ['admin']); const clientId = uuid(body.client_id, '顧客');
    if (!oauth.configured()) return { status: 'setup_pending', message: 'Googleの連携は、申請・設定待ちです（Business Profile APIの利用申請の承認と、OAuthクライアントの設定が、必要です）。取得済みではありません。' };
    gc(); const sp = newStatePkce();
    try { await one(c, 'select rpc_gbp_begin($1, $2, 600)', [clientId, sp.stateHash]); }   // 同意がなければ、ここで拒否される
    catch (e) { if (/already in progress/.test(e.message || '')) throw httpErr(409, '前の接続の操作が、途中です。そのGoogleの画面で完了するか、10分ほど待ってから、やり直してください。'); throw e; }
    pending.set(sp.stateHash, { verifier: sp.verifier, clientId, exp: Date.now() + 600000 });
    return { status: 'redirect', auth_url: oauth.authUrl({ state: sp.state, challenge: sp.challenge }) };
  });

  // コールバック（画面の /oauth/google/callback のページが、同じサイトから、送る）。Googleからの直接の遷移では、Cookieが送られないため
  route('POST', '/api/admin/gbp/callback', async ({ me, body }) => {
    needRole(me, ['admin']); gc();
    const state = String(body.state || ''), hash = sha256hex(state);
    let clientId;
    try { clientId = (await tx(me.id, (c2) => one(c2, 'select rpc_gbp_consume_state($1) as v', [hash]))).v; }   // 別のトランザクションで確定（後の失敗でも、stateは、使用済みのまま）
    catch { await noteFailure(me.id, null, 'state_invalid', 'state'); throw httpErr(400, '連携の確認に失敗しました（stateが無効・期限切れ・再利用）。最初から、やり直してください'); }
    const p = pending.get(hash); pending.delete(hash);
    let issued = null;   // Googleが発行したリフレッシュトークン（失敗したときは、Google側も、失効させる）
    const fail = async (kind, detail, message, status = 502) => { if (issued) { await oauth.revoke(issued).catch(() => {}); issued = null; } await pool.query('select m1_gbp_secret_delete($1)', [clientId]).catch(() => {}); await noteFailure(me.id, clientId, kind, detail); throw httpErr(status, message); };
    if (body.error) await fail('connect_failed', String(body.error).slice(0, 40), 'Google側で、連携が、完了しませんでした（許可されなかった等）。', 400);
    if (!p || p.clientId !== clientId) await fail('connect_failed', 'verifier_missing', '連携の途中の情報が、失われました（サーバーの再起動など）。最初から、やり直してください。', 400);
    if (!body.code) await fail('connect_failed', 'no_code', '認可コードがありません。', 400);
    let tok;
    try { tok = await oauth.exchangeCode({ code: String(body.code), verifier: p.verifier }); } catch (e) { await fail('connect_failed', 'exchange:' + (e.kind || 'error'), 'Googleとの認証に失敗しました（' + (e.kind || 'error') + '）。'); }
    issued = tok.refreshToken || null;
    if (!tok.refreshToken) await fail('connect_failed', 'no_refresh_token', 'リフレッシュトークンが、返されませんでした。Googleアカウントの連携の許可を一度外して、やり直してください。');
    let accounts;
    try { await svc.storeRefreshToken(clientId, tok.refreshToken); accounts = await adapter.listAccounts(tok.accessToken); } catch (e) { await fail('connect_failed', 'accounts:' + (e.kind || 'error'), 'GBPのアカウントを取得できませんでした（' + (e.kind || 'error') + '）。' + (e.kind === 'forbidden' || e.kind === 'rate_limited' ? ' Googleとの認証までは、成功しています。Business Profile APIの利用承認が、まだ済んでいない（承認前は、この結果になります）か、このGoogleアカウントに、ビジネスプロフィールの権限がない可能性があります。承認の状況と、アカウントの権限を、確認してください。なお、保存したトークンは、削除しました。' : '')); }
    const accountName = accounts.map(a => a.name).join(',').slice(0, 200) || null;
    try { await tx(me.id, (c2) => one(c2, 'select rpc_gbp_mark_connected($1, $2, $3)', [clientId, accountName, tok.scope ? tok.scope.split(' ') : []])); } catch (e) { await fail('connect_failed', 'mark_connected', '連携の確定に失敗しました（連携の状態が、変わった可能性があります）。最初から、やり直してください。', 409); }
    return { ok: true, client_id: clientId, accounts: accounts.length };
  });

  route('POST', '/api/admin/gbp/sync', async ({ c, me, body }) => {   // 拠点の一覧の取得（口コミの取得は、A2）
    needRole(me, ['admin']); const clientId = uuid(body.client_id, '顧客');
    let accessToken, locs = [];
    try { accessToken = await svc.accessToken(clientId); for (const a of await adapter.listAccounts(accessToken)) locs.push(...(await adapter.listLocations(accessToken, a.name)).map(l => ({ ...l, account: a.name }))); }
    catch (e) { throw httpErr(502, 'GBPの拠点を取得できませんでした（' + (e.kind || 'error') + '）。' + (e.kind === 'invalid_grant' ? '再認証が必要です。' : '')); }
    let n = 0; for (let i = 0; i < locs.length; i += 200) n += (await one(c, 'select rpc_gbp_upsert_locations($1, $2::jsonb) as v', [clientId, JSON.stringify(locs.slice(i, i + 200))])).v;
    return { locations: n };
  });
  route('POST', '/api/admin/gbp/locations/:id/link', async ({ c, me, params, body }) => { needRole(me, ['admin']); await one(c, 'select rpc_gbp_link_location($1, $2)', [params.id, uuid(body.store_id, '店舗')]); return {}; });
  route('POST', '/api/admin/gbp/locations/:id/unlink', async ({ c, me, params }) => { needRole(me, ['admin']); await one(c, 'select rpc_gbp_unlink_location($1)', [params.id]); return {}; });

  route('POST', '/api/admin/gbp/disconnect', async ({ c, me, body }) => {
    needRole(me, ['admin']); const clientId = uuid(body.client_id, '顧客');
    const revoked = await svc.revoke(clientId);   // Googleの失効（失敗しても、ローカルのトークンは、削除する）
    await one(c, 'select rpc_gbp_disconnect($1, $2)', [clientId, revoked]); svc.dropCache(clientId);
    return { ok: true, revoked, status: revoked ? 'disconnected' : 'revoke_pending' };
  });
  route('POST', '/api/admin/gbp/sync-settings', async ({ c, me, body }) => {   // 自動同期の設定（統括管理者。有効にした人が、同期の責任者になる）
    needRole(me, ['admin']);
    await one(c, 'select rpc_gbp_set_sync_settings($1, $2, $3, $4, $5, $6)', [uuid(body.client_id, '顧客'), !!body.enabled, Number(body.interval_minutes || 60), Number(body.lookback_days || 90), body.auto_generate !== false, Number(body.daily_generate_limit ?? 50)]);
    return {};
  });
  route('POST', '/api/admin/gbp/reviews/sync', async ({ me, body }) => {   // 口コミの手動の同期（統括管理者・品質責任者）。実行は、操作した人の名義
    needRole(me, ['admin', 'quality_lead']); const clientId = uuid(body.client_id, '顧客');
    try { return await sync.runSync({ staffId: me.id, clientId, trigger: 'manual' }); }
    catch (e) { if (e.code && /^(42501|23514|P0002|22023)$/.test(e.code)) throw e; throw httpErr(502, '同期を開始できませんでした'); }
  });
  // 返信の投稿（人が「GBPへ投稿」を押したときだけ。品質責任者・統括管理者）。前提条件は、DBが、すべて検査する。送る文章・宛先は、DBから取得する（要求から、受け取らない）
  route('POST', '/api/admin/gbp/posts', async ({ c, me, body }) => {
    needRole(me, ['admin', 'quality_lead']);
    const id = (await one(c, 'select rpc_gbp_request_post($1) as v', [uuid(body.draft_id, '返信')])).v;
    if (env.GBP_POST_KICK !== '0') setTimeout(() => { post.tick(); }, 50);   // 依頼の直後に、処理する（コミットの後）
    return { id, state: 'queued' };
  });
  route('POST', '/api/admin/gbp/posts/:id/cancel', async ({ c, me, params }) => { needRole(me, ['admin', 'quality_lead']); await one(c, 'select rpc_gbp_cancel_post($1)', [params.id]); return {}; });
  route('POST', '/api/admin/gbp/posts/process', async ({ me }) => { needRole(me, ['admin']); return await post.tick(); });   // 今すぐ、投稿の処理を実行（統括管理者）
  // 自動同期：実行待ち（設定の間隔・失敗後のバックオフ）を、1分ごとに確認。実行は、同期の責任者（統括管理者）の名義
  const tick = async () => {
    const out = []; let due = [];
    try { due = (await pool.query('select * from m1_gbp_due_syncs()')).rows; } catch (e) { if (e.code !== '42883') console.error('自動同期の確認に失敗：', e.code || e.message); return out; }
    for (const d of due) { try { out.push(await sync.runSync({ staffId: d.responsible, clientId: d.client_id, trigger: 'auto' })); } catch (e) { console.error('自動同期に失敗：', e.code || e.kind || 'error'); } }
    return out;
  };
  let timer = null;
  if (env.GBP_SYNC_SCHEDULER !== '0' && oauth.configured()) { timer = setInterval(() => { tick(); }, Number(env.GBP_SYNC_TICK_MS || 60000)); timer.unref?.(); }   // 既定は1分（試験では、短くする）
  let ptimer = null;
  if (env.GBP_POST_SCHEDULER !== '0' && oauth.configured()) { ptimer = setInterval(() => { post.tick(); }, Number(env.GBP_POST_TICK_MS || 30000)); ptimer.unref?.(); }   // 待機中の投稿・結果不明・審査状態の確認
  return { svc, oauth, adapter, cipher, cfg, reviews, sync, post, tick };
}
