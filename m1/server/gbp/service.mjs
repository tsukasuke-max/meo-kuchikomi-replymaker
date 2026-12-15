// トークンの管理：リフレッシュトークンの復号→アクセストークンの取得（メモリのみ・期限まで再利用）→更新の結果の記録。顧客ごとに、同時の更新を1つにまとめる。
import { OAuthError } from './oauth.mjs';
export function createGbpService({ pool, oauth, cipher, now = () => Date.now() }) {
  const cache = new Map(), inflight = new Map();
  const getSecret = async (clientId) => (await pool.query('select m1_gbp_secret_get($1) as v', [clientId])).rows[0].v;
  const touch = (clientId, ok, kind) => pool.query('select m1_gbp_touch($1, $2, $3)', [clientId, ok, kind || null]).catch(() => {});
  async function storeRefreshToken(clientId, refreshToken) {
    const e = cipher.encrypt(refreshToken, clientId);
    await pool.query('select m1_gbp_secret_put($1, $2, $3, $4)', [clientId, e.ciphertext, e.nonce, e.key_id]);
  }
  async function refreshOnce(clientId) {
    const sec = await getSecret(clientId);
    if (!sec) throw new OAuthError('連携していません（トークンがありません）', 'no_token');
    let rt; try { rt = cipher.decrypt(sec, clientId); } catch (e) { await touch(clientId, false, 'decrypt_failed'); throw new OAuthError('保存されたトークンを、復号できません', 'decrypt_failed'); }
    try {
      const t = await oauth.refresh(rt);
      cache.set(clientId, { token: t.accessToken, exp: now() + Math.max(60, t.expiresIn) * 1000 });
      if (t.refreshToken && t.refreshToken !== rt) await storeRefreshToken(clientId, t.refreshToken);   // Googleが、新しいものを返したとき
      await touch(clientId, true);
      return t.accessToken;
    } catch (e) {
      cache.delete(clientId);
      await touch(clientId, false, e.kind || 'error');   // invalid_grant → 再認証が必要
      throw e;
    }
  }
  return {
    storeRefreshToken,
    dropCache: (clientId) => cache.delete(clientId),
    async accessToken(clientId) {
      const c = cache.get(clientId);
      if (c && c.exp - 60000 > now()) return c.token;
      if (!inflight.has(clientId)) inflight.set(clientId, refreshOnce(clientId).finally(() => inflight.delete(clientId)));   // 同時の更新は、1つに
      return inflight.get(clientId);
    },
    // 失効（解除のとき）。トークンがなければ、成功とみなす。失敗は、false（revoke_pending にして、要確認）
    async revoke(clientId) {
      const sec = await getSecret(clientId); if (!sec) return true;
      let rt; try { rt = cipher.decrypt(sec, clientId); } catch { return false; }
      try { await oauth.revoke(rt); return true; } catch { return false; }
    },
  };
}
