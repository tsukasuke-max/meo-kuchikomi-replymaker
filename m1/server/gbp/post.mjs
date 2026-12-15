// 返信の投稿（ワーカー）：DBが確保した、承認済みの本文・宛先だけを、Googleへ送る。送信前に、口コミの存在と、既存の返信を確認する（人の返信を、上書きしない）。
// 結果が不明なとき（タイムアウト・5xx）は、読み戻して判定する（盲目的に、再送しない）。投稿の成功＝「Googleが受け付けた」だけ。審査状態は、別に、読み戻す。
// Googleの返信の本文は、保存しない（照合は、ダイジェストのみ）。ログ・エラーに、本文・トークンを、出さない。
import crypto from 'node:crypto';
const sha = (s) => crypto.createHash('sha256').update(String(s).trim(), 'utf8').digest('hex');
const UNKNOWN_KINDS = new Set(['timeout', 'network', 'server']);

export function createPostService({ pool, svc, reviews, log = () => {} }) {
  const result = (id, outcome, errorKind, googleState, violation) => pool.query('select m1_gbp_post_result($1, $2, $3, $4, $5)', [id, outcome, errorKind || null, googleState || null, violation || null]);
  const tokenOf = async (clientId) => svc.accessToken(clientId);
  let busy = false;

  async function send(claim) {
    const id = claim.attempt_id; let token;
    try { token = await tokenOf(claim.client_id); } catch (e) { await result(id, 'failed', e.kind === 'invalid_grant' ? 'reauth_required' : 'token_error'); return 'failed'; }
    const args = { account: claim.account, location: claim.location, externalId: claim.external_review_id };
    // 送信前の確認：口コミの存在・既存の返信
    let pre;
    try { pre = await reviews.readReply(token, args); }
    catch (e) { const k = e.kind || 'error'; if (['rate_limited', ...UNKNOWN_KINDS].includes(k)) { await result(id, 'retry', k); return 'retry'; } if (k === 'unauthorized') svc.dropCache(claim.client_id); await result(id, 'failed', k === 'unauthorized' ? 'unauthorized' : k === 'forbidden' ? 'forbidden' : 'api_error'); return 'failed'; }
    if (pre === null) { await result(id, 'failed', 'review_deleted'); return 'failed'; }
    if (pre.reply.present) { await result(id, 'conflict', 'reply_exists'); return 'conflict'; }
    // 送信（取得した本文を、そのまま）
    try { await reviews.updateReply(token, { ...args, text: claim.text }); }
    catch (e) {
      const k = e.kind || 'error';
      if (k === 'rate_limited') { await result(id, 'retry', 'rate_limited'); return 'retry'; }   // まだ、受け付けられていない：安全
      if (UNKNOWN_KINDS.has(k)) { await result(id, 'unknown', k); return 'unknown'; }              // 届いたか、不明：読み戻す
      if (k === 'unauthorized') svc.dropCache(claim.client_id);
      await result(id, 'failed', k === 'unauthorized' ? 'unauthorized' : k === 'forbidden' ? 'location_unverified' : k === 'not_found' ? 'review_deleted' : 'api_error'); return 'failed';
    }
    await result(id, 'sent');
    return 'sent';
  }

  async function check(item) {
    const id = item.attempt_id; let token;
    try { token = await tokenOf(item.client_id); } catch { return 'skipped'; }   // 認証の問題は、次の機会に（再認証の表示は、連携の状態で）
    let r;
    try { r = await reviews.readReply(token, { account: item.account, location: item.location, externalId: item.external_review_id }); }
    catch (e) { return 'skipped'; }   // 一時的な失敗は、次の機会に
    if (item.kind === 'unknown') {
      if (r === null) { await result(id, 'failed', 'review_deleted'); return 'failed'; }
      if (!r.reply.present) { await result(id, 'retry', 'readback_absent'); return 'retry'; }   // 返信がない：届いていない → 安全に、再試行
      if (r.reply.digest && r.reply.digest === sha(item.digest_text)) { await result(id, 'confirmed', null, r.reply.state, r.reply.violation); return 'confirmed'; }
      await result(id, 'conflict', 'reply_differs'); return 'conflict';   // 別の内容の返信がある：人が、確認
    }
    // 審査状態の読み戻し。返信の内容が、投稿した文と違う（人が、差し替えた）ときは、その審査状態を、この投稿のものとしない
    const same = r?.reply?.present && r.reply.digest && r.reply.digest === sha(item.digest_text);
    await result(id, 'state', null, same ? r.reply.state : 'unspecified', same ? r.reply.violation : null);
    return 'state';
  }

  async function tick() {
    if (busy) return { skipped: true }; busy = true; const out = { sent: 0, retry: 0, unknown: 0, failed: 0, conflict: 0, checked: 0 };
    try {
      for (let i = 0; i < 10; i++) {   // 待機中の投稿
        const claim = (await pool.query('select m1_gbp_claim_post() as v')).rows[0].v; if (!claim) break; if (claim.rejected) { out[claim.rejected === 'reply_exists' ? 'conflict' : 'failed']++; continue; }
        let r; try { r = await send(claim); } catch (e) { log('post send failed', e.code || e.kind || e.message); r = 'failed'; }   // 1件の例外で、残りの処理を、止めない
        out[r] = (out[r] || 0) + 1;
      }
      const due = (await pool.query('select m1_gbp_due_checks() as v')).rows[0].v || [];   // 結果不明・審査中の確認
      for (const item of due.slice(0, 20)) { let r; try { r = await check(item); } catch (e) { log('post check failed', e.code || e.kind || e.message); r = 'skipped'; } if (r !== 'skipped') out.checked++; if (r === 'retry') { const c2 = (await pool.query('select m1_gbp_claim_post() as v')).rows[0].v; if (c2 && !c2.rejected) await send(c2); } }
    } catch (e) { log('post tick failed', e.code || e.kind || e.message); out.error = e.code || e.kind || 'error'; } finally { busy = false; }
    return out;
  }
  return { tick, send, check };
}
