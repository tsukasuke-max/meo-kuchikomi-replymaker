// 口コミの取得（アダプター：v4.9＝本番の第一候補／v1alpha＝移行用）。出典：developers.google.com/my-business（2026-12-15に確認）
//  v4.9：GET https://mybusiness.googleapis.com/v4/accounts/{a}/locations/{l}/reviews（pageSize 最大50・pageToken・orderBy=updateTime desc）。starRating は、列挙（ONE〜FIVE）。get が NOT_FOUND＝存在しない・削除
//  v1alpha：GET https://businessprofilereviews.googleapis.com/v1alpha/locations/{l}/reviews。starRating は、整数
//  取り込まないもの：reviewer（投稿者名・プロフィール画像・匿名か否か）。返信の本文（有無・審査状態・更新時刻のみ）
import crypto from 'node:crypto';
export class ReviewsApiError extends Error { constructor(message, kind, status) { super(message); this.name = 'ReviewsApiError'; this.kind = kind; this.status = status; } }
const STAR = { ONE: 1, TWO: 2, THREE: 3, FOUR: 4, FIVE: 5 };
const STATE = { PENDING: 'pending', APPROVED: 'approved', REJECTED: 'rejected' };

export function normalizeReview(r, version) {
  const id = r?.reviewId || (typeof r?.name === 'string' ? r.name.split('/').pop() : null);
  const star = version === 'v1alpha' ? (Number.isInteger(r?.starRating) ? r.starRating : null) : (STAR[r?.starRating] ?? null);
  const rr = r?.reviewReply;
  return {
    externalId: id ? String(id) : null, star: star >= 1 && star <= 5 ? star : null, comment: typeof r?.comment === 'string' ? r.comment : '',
    createTime: r?.createTime || null, updateTime: r?.updateTime || null,
    reply: { present: !!rr, digest: typeof rr?.comment === 'string' ? crypto.createHash('sha256').update(rr.comment.trim(), 'utf8').digest('hex') : null, state: rr ? (STATE[rr.reviewReplyState] || 'unspecified') : null, updateTime: rr?.updateTime || null, violation: rr?.policyViolation && rr.policyViolation !== 'POLICY_VIOLATION_UNSPECIFIED' ? String(rr.policyViolation).slice(0, 60) : null },
  };   // reviewer は、読まない
}

export function createReviewsAdapter({ fetchImpl = globalThis.fetch, version = process.env.GBP_REVIEWS_API || 'v4_9', v4Base = process.env.GBP_REVIEWS_V4_URL || 'https://mybusiness.googleapis.com/v4', alphaBase = process.env.GBP_REVIEWS_ALPHA_URL || 'https://businessprofilereviews.googleapis.com/v1alpha', timeoutMs = 15000 } = {}) {
  const alpha = version === 'v1alpha';
  const path = ({ account, location }, tail = '') => {
    if (!/^locations\/[A-Za-z0-9_-]+$/.test(location || '')) throw new ReviewsApiError('拠点名が不正です', 'bad_request');
    if (alpha) return `${alphaBase}/${location}${tail}`;
    if (!/^accounts\/[A-Za-z0-9_-]+$/.test(account || '')) throw new ReviewsApiError('アカウント名が必要です（v4.9）', 'bad_request');
    return `${v4Base}/${account}/${location}${tail}`;
  };
  async function get(url, accessToken, allow404 = false, method = 'GET', body = undefined) {
    const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), timeoutMs);
    try {
      const res = await fetchImpl(url, { method, headers: { Authorization: `Bearer ${accessToken}`, ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) }, body: body !== undefined ? JSON.stringify(body) : undefined, signal: ctl.signal });
      const text = await res.text(); let j = null; try { j = JSON.parse(text); } catch { /* */ }
      if (res.status === 404 && allow404) return null;
      if (!res.ok) throw new ReviewsApiError(`口コミAPIのエラー（HTTP ${res.status}）`, res.status === 401 ? 'unauthorized' : res.status === 403 ? 'forbidden' : res.status === 404 ? 'not_found' : res.status === 429 ? 'rate_limited' : res.status >= 500 ? 'server' : 'api', res.status);
      return j || {};
    } catch (e) {
      if (e instanceof ReviewsApiError) throw e;
      throw new ReviewsApiError(e?.name === 'AbortError' ? '口コミAPIが、タイムアウトしました' : '口コミAPIに接続できません', e?.name === 'AbortError' ? 'timeout' : 'network');
    } finally { clearTimeout(timer); }
  }
  return {
    version: alpha ? 'v1alpha' : 'v4_9',
    // 1ページ：{ reviews:[正規化], nextPageToken }
    async listReviews(accessToken, { account, location, pageToken = '', pageSize = 50 }) {
      const q = new URLSearchParams({ pageSize: String(Math.min(50, pageSize)), orderBy: 'updateTime desc' }); if (pageToken) q.set('pageToken', pageToken);
      const j = await get(`${path({ account, location }, '/reviews')}?${q}`, accessToken);
      return { reviews: (j.reviews || []).map(r => normalizeReview(r, alpha ? 'v1alpha' : 'v4_9')), nextPageToken: j.nextPageToken || '' };
    },
    // 返信の投稿（v4.9＝PUT／v1alpha＝PATCH）。応答は、返信（審査の状態は、含まれない）。本文は、返さない・記録しない
    async updateReply(accessToken, { account, location, externalId, text }) {
      if (!/^[A-Za-z0-9_.-]{1,300}$/.test(externalId || '')) throw new ReviewsApiError('口コミIDが不正です', 'bad_request');
      if (typeof text !== 'string' || !text.trim()) throw new ReviewsApiError('返信文が空です', 'bad_request');
      await get(path({ account, location }, `/reviews/${externalId}/reply`), accessToken, false, alpha ? 'PATCH' : 'PUT', { comment: text });
      return { ok: true };
    },
    // 読み戻し：口コミの存在・返信の有無・返信のダイジェスト・審査状態（返信の本文は、返さない）。v4.9の get は、審査状態を返さないため、一覧を走査して、補う
    async readReply(accessToken, { account, location, externalId, maxPages = 10 }) {
      const one = await this.getReview(accessToken, { account, location, externalId });
      if (!one) return null;
      if (alpha || !one.reply.present) return one;
      let token = '';
      for (let i = 0; i < maxPages; i++) {
        const pg = await this.listReviews(accessToken, { account, location, pageToken: token });
        const hit = pg.reviews.find(r => r.externalId === externalId); if (hit) return { ...one, reply: { ...one.reply, state: hit.reply.state, violation: hit.reply.violation } };
        token = pg.nextPageToken; if (!token) break;
      }
      return one;   // 一覧に見つからない：審査状態は、不明（unspecified）のまま
    },
    // 存在の確認：null＝存在しない・削除（NOT_FOUND）
    async getReview(accessToken, { account, location, externalId }) {
      if (!/^[A-Za-z0-9_.-]{1,300}$/.test(externalId || '')) throw new ReviewsApiError('口コミIDが不正です', 'bad_request');
      const j = await get(path({ account, location }, `/reviews/${externalId}`), accessToken, true);
      return j ? normalizeReview(j, alpha ? 'v1alpha' : 'v4_9') : null;
    },
  };
}
