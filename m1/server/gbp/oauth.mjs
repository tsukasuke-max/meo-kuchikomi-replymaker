// Google OAuth 2.0（Webサーバー用）。認可URL・認可コードの交換・更新・失効。PKCE（S256）と state を使う。
// 出典：developers.google.com/identity/protocols/oauth2/web-server（2026-12-15に確認）。PKCEは、そのページでは確認できなかった（Googleは、受け付けるが、未確認）
// 環境変数：GBP_OAUTH_CLIENT_ID・GBP_OAUTH_CLIENT_SECRET（または、GBP_OAUTH_CLIENT_SECRET_FILE＝既定 <M1_HOME>/gbp_oauth_client_secret.txt）・GBP_OAUTH_REDIRECT_URI（既定 http://localhost:<ポート>/oauth/google/callback）
//   試験用：GBP_OAUTH_AUTH_URL・GBP_OAUTH_TOKEN_URL・GBP_OAUTH_REVOKE_URL（既定は、Googleの公式のURL）
// 未設定（Googleの利用申請・OAuthクライアントの作成が、まだ）のときは、configured=false → 「申請・設定待ち」。取得済みと偽装しない。
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { M1_HOME } from '../../config.mjs';

export const SCOPE = 'https://www.googleapis.com/auth/business.manage';   // 返信専用の、より狭いスコープは、ドキュメントにない
export class OAuthError extends Error { constructor(message, kind) { super(message); this.name = 'OAuthError'; this.kind = kind; } }
const b64u = (b) => Buffer.from(b).toString('base64url');
export const sha256hex = (s) => crypto.createHash('sha256').update(s).digest('hex');

export function loadOAuthConfig(env = process.env, port = 8787) {
  let secret = env.GBP_OAUTH_CLIENT_SECRET || '';
  if (!secret) { try { secret = fs.readFileSync(env.GBP_OAUTH_CLIENT_SECRET_FILE || path.join(M1_HOME, 'gbp_oauth_client_secret.txt'), 'utf8').trim(); } catch { /* 未設定 */ } }
  return {
    clientId: env.GBP_OAUTH_CLIENT_ID || '', clientSecret: secret,
    redirectUri: env.GBP_OAUTH_REDIRECT_URI || `http://localhost:${port}/oauth/google/callback`,
    authUrl: env.GBP_OAUTH_AUTH_URL || 'https://accounts.google.com/o/oauth2/v2/auth',
    tokenUrl: env.GBP_OAUTH_TOKEN_URL || 'https://oauth2.googleapis.com/token',
    revokeUrl: env.GBP_OAUTH_REVOKE_URL || 'https://oauth2.googleapis.com/revoke',
    timeoutMs: Number(env.GBP_OAUTH_TIMEOUT_MS || 15000),
  };
}
export const describeOAuth = (c) => ({ configured: !!(c.clientId && c.clientSecret), client_id_set: !!c.clientId, client_secret_set: !!c.clientSecret, redirect_uri: c.redirectUri });   // 秘密の値は、出さない

export function newStatePkce() {
  const state = b64u(crypto.randomBytes(32)), verifier = b64u(crypto.randomBytes(48));
  return { state, stateHash: sha256hex(state), verifier, challenge: b64u(crypto.createHash('sha256').update(verifier).digest()) };
}

export function createOAuth(cfg, { fetchImpl = globalThis.fetch } = {}) {
  const configured = () => !!(cfg.clientId && cfg.clientSecret);
  function need() { if (!configured()) throw new OAuthError('Googleの連携は、申請・設定待ちです（OAuthクライアントが、未設定）', 'not_configured'); }
  async function post(url, params) {
    const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), cfg.timeoutMs);
    try {
      const res = await fetchImpl(url, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(params).toString(), signal: ctl.signal });
      const text = await res.text(); let j = null; try { j = JSON.parse(text); } catch { /* JSONでない */ }
      if (!res.ok) throw new OAuthError(`OAuthのエラー（HTTP ${res.status}${j?.error ? ' ' + String(j.error).slice(0, 40) : ''}）`, String(j?.error || `http_${res.status}`).slice(0, 40));   // 本文・秘密は、出さない
      return { status: res.status, json: j, text };
    } catch (e) {
      if (e instanceof OAuthError) throw e;
      throw new OAuthError(e?.name === 'AbortError' ? 'OAuthの応答が、タイムアウトしました' : 'OAuthのサーバーに接続できません', e?.name === 'AbortError' ? 'timeout' : 'network');
    } finally { clearTimeout(timer); }
  }
  return {
    configured,
    // 認可URL：offline（リフレッシュトークン）・prompt=consent・最小のスコープ・include_granted_scopes=false・PKCE・state
    authUrl({ state, challenge }) {
      need();
      const u = new URL(cfg.authUrl);
      for (const [k, v] of Object.entries({ client_id: cfg.clientId, redirect_uri: cfg.redirectUri, response_type: 'code', scope: SCOPE, access_type: 'offline', prompt: 'consent', include_granted_scopes: 'false', state, code_challenge: challenge, code_challenge_method: 'S256' })) u.searchParams.set(k, v);
      return u.toString();
    },
    async exchangeCode({ code, verifier }) {
      need(); const { json } = await post(cfg.tokenUrl, { code, client_id: cfg.clientId, client_secret: cfg.clientSecret, redirect_uri: cfg.redirectUri, grant_type: 'authorization_code', code_verifier: verifier });
      if (!json?.access_token) throw new OAuthError('応答に、アクセストークンがありません', 'bad_response');
      return { accessToken: json.access_token, refreshToken: json.refresh_token || null, expiresIn: Number(json.expires_in || 3600), scope: String(json.scope || '') };
    },
    async refresh(refreshToken) {
      need(); const { json } = await post(cfg.tokenUrl, { client_id: cfg.clientId, client_secret: cfg.clientSecret, refresh_token: refreshToken, grant_type: 'refresh_token' });
      if (!json?.access_token) throw new OAuthError('応答に、アクセストークンがありません', 'bad_response');
      return { accessToken: json.access_token, expiresIn: Number(json.expires_in || 3600), refreshToken: json.refresh_token || null };
    },
    async revoke(token) { need(); await post(cfg.revokeUrl, { token }); return true; },
  };
}
