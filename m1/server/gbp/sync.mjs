// 口コミの同期（取得→重複なしで取り込み→分析・返信案の生成→削除の確認→履歴）。実行者は、画面の操作者（手動）／同期の責任者（自動）の名義（利用者の決定）。
// 失敗：ページごとに、指数バックオフ（ジッターつき）で、最大3回。401・invalid_grant は、再認証が必要として、停止。
import { ReviewsApiError } from './reviews_adapter.mjs';
const MAX_PAGES = 40, PAGE_DELAY_MS = 250, DEL_CHECK_LIMIT = 20;

export function createSyncService({ tx, one, q, svc, reviews, hooks, cipher, sleep = (ms) => new Promise(r => setTimeout(r, ms)), now = () => Date.now(), log = () => {} }) {
  async function pageWithRetry(accessToken, args) {
    let last;
    for (let attempt = 0; attempt < 4; attempt++) {
      try { return await reviews.listReviews(accessToken, args); }
      catch (e) {
        last = e; if (!(e instanceof ReviewsApiError) || !['rate_limited', 'server', 'network', 'timeout'].includes(e.kind) || attempt === 3) break;
        await sleep(Math.min(8000, 500 * 2 ** attempt) * (0.75 + Math.random() * 0.5));   // 指数バックオフ＋ジッター
      }
    }
    throw last;
  }
  // 戻り値：{ run_id, status, counts, error_kind }
  async function runSync({ staffId, clientId, trigger = 'manual' }) {
    const begin = await tx(staffId, (c) => one(c, 'select rpc_gbp_run_begin($1, $2) as v', [clientId, trigger])).then(r => r.v);
    const runId = begin.run_id, source = trigger, lookbackMs = begin.lookback_days * 86400000;
    let status = 'succeeded', errorKind = null; let generated = 0, followFail = 0;
    const finish = (s, k) => tx(staffId, (c) => one(c, 'select rpc_gbp_run_finish($1, $2, $3)', [runId, s, k || null]));
    try {
      if (cipher && !cipher.hasDigestKey()) {   // ダイジェストの鍵がない：既存の口コミが、ないときだけ、新しく作る（あるときは、全件が「変更」と判定されるため、停止して、知らせる）
        const n = (await tx(staffId, (c) => one(c, 'select count(*)::int as n from gbp_review_links'))).n;
        if (n > 0) { await finish('failed', 'digest_key_missing'); return { run_id: runId, status: 'failed', error_kind: 'digest_key_missing' }; }
        cipher.ensureDigestKey();
      }
      let accessToken;
      try { accessToken = await svc.accessToken(clientId); } catch (e) { errorKind = e.kind === 'invalid_grant' ? 'reauth_required' : (e.kind || 'token_error'); await finish('failed', errorKind); return { run_id: runId, status: 'failed', error_kind: errorKind }; }
      const lastOk = begin.last_success_at ? new Date(begin.last_success_at).getTime() : 0;
      const cutoff = Math.max(now() - lookbackMs, lastOk ? lastOk - 86400000 : 0);   // 前回の成功の1日前まで（重なり）
      let todayCount = begin.auto_generate ? (await tx(staffId, (c) => one(c, 'select rpc_gbp_auto_generation_count($1) as v', [clientId]))).v : 0;
      for (const loc of begin.locations) {
        let token = '', stop = false;
        for (let page = 0; page < MAX_PAGES && !stop; page++) {
          let pg;
          try { pg = await pageWithRetry(accessToken, { account: loc.account, location: loc.name, pageToken: token }); }
          catch (e) { status = status === 'succeeded' ? 'partial' : status; errorKind = errorKind || (e.kind || 'error'); if (e.kind === 'unauthorized') { errorKind = 'unauthorized'; svc.dropCache(clientId); } break; }
          const items = pg.reviews.map(r => ({ digest: cipher ? cipher.digest(clientId, r.externalId, r.comment) : undefined, external_id: r.externalId, star: r.star, comment: r.comment, create_time: r.createTime, update_time: r.updateTime, reply: { present: r.reply.present, state: r.reply.state, update_time: r.reply.updateTime } }));
          if (items.length) {
            const out = (await tx(staffId, (c) => one(c, 'select rpc_gbp_ingest($1, $2, $3::jsonb, $4) as v', [runId, loc.id, JSON.stringify(items), source]))).v;
            // 分析（規則）→ 通常なら、返信案の自動生成（設定・1日の上限。評価のみは、決まった文面で、星に応じた短い返信案）
            for (const rid of [...out.created, ...out.updated]) {
              try {
                await tx(staffId, async (c) => {
                  const an = await hooks.analyze(c, rid);
                  if (begin.auto_generate && an?.judgment === 'normal_reply' && todayCount < begin.daily_generate_limit) {
                    await c.query('savepoint g'); try { await hooks.generate(c, rid); await c.query('release savepoint g'); await one(c, 'select rpc_gbp_note_auto_generation($1)', [rid]); todayCount++; generated++; } catch (e) { await c.query('rollback to savepoint g'); }
                  }
                });
              } catch (e) { followFail++; }
            }
          }
          const oldest = pg.reviews.length ? Math.min(...pg.reviews.map(r => new Date(r.updateTime || r.createTime || 0).getTime())) : 0;
          token = pg.nextPageToken; if (!token || oldest < cutoff) stop = true;   // updateTime の新しい順：前回より古くなったら、終了
          if (!stop) await sleep(PAGE_DELAY_MS);
        }
        // 削除の確認：今回、見えなかった・未返信・直近の口コミを、get（NOT_FOUND＝削除）
        try {
          const ids = await tx(staffId, (c) => one(c, 'select rpc_gbp_open_reviews($1, $2, $3) as v', [runId, loc.id, DEL_CHECK_LIMIT])).then(r => r.v || []);
          const gone = [];
          for (const id of ids) { try { if ((await reviews.getReview(accessToken, { account: loc.account, location: loc.name, externalId: id })) === null) gone.push(id); } catch { /* 確認できないものは、そのまま */ } await sleep(PAGE_DELAY_MS); }
          if (gone.length) await tx(staffId, (c) => one(c, 'select rpc_gbp_mark_missing($1, $2, $3)', [runId, loc.id, gone]));
        } catch { /* 削除の確認の失敗は、同期の失敗にしない */ }
      }
      await finish(status, errorKind);
      return { run_id: runId, status, error_kind: errorKind, generated, follow_up_failed: followFail };
    } catch (e) { errorKind = errorKind || e.kind || 'error'; await finish('failed', errorKind).catch(() => {}); return { run_id: runId, status: 'failed', error_kind: errorKind }; }
  }
  return { runSync };
}
