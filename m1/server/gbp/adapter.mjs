// GBPの拠点の取得（アダプター）。口コミ・返信のAPI（v4.9／v1alpha）は、A2・A3で、別のアダプターに足す。
//  アカウント：GET https://mybusinessaccountmanagement.googleapis.com/v1/accounts（pageSize 最大20・pageToken）
//  拠点：GET https://mybusinessbusinessinformation.googleapis.com/v1/accounts/{id}/locations?readMask=...（readMask必須・pageSize 最大100）
//  出典：developers.google.com/my-business/content/account-data・location-data（2026-12-15に確認）。
//  認証済みかを示す項目名は、ドキュメントで確認できなかった → verified は null（不明）で返す（推測しない）。
export class GbpApiError extends Error { constructor(message, kind, status) { super(message); this.name = 'GbpApiError'; this.kind = kind; this.status = status; } }
const clean = (s) => String(s ?? '').replace(/(ya29\.|1\/\/)[A-Za-z0-9._-]+/g, '[token]').slice(0, 150);

export function createGbpAdapter({ fetchImpl = globalThis.fetch, accountApi = process.env.GBP_ACCOUNT_API_URL || 'https://mybusinessaccountmanagement.googleapis.com/v1', bizApi = process.env.GBP_BIZINFO_API_URL || 'https://mybusinessbusinessinformation.googleapis.com/v1', timeoutMs = 15000, maxPages = 20 } = {}) {
  async function get(url, accessToken) {
    const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), timeoutMs);
    try {
      const res = await fetchImpl(url, { headers: { Authorization: `Bearer ${accessToken}` }, signal: ctl.signal });
      const text = await res.text(); let j = null; try { j = JSON.parse(text); } catch { /* */ }
      if (!res.ok) throw new GbpApiError(`GBP APIのエラー（HTTP ${res.status}${j?.error?.status ? ' ' + String(j.error.status).slice(0, 40) : ''}）`, res.status === 401 ? 'unauthorized' : res.status === 403 ? 'forbidden' : res.status === 429 ? 'rate_limited' : 'api', res.status);
      return j || {};
    } catch (e) {
      if (e instanceof GbpApiError) throw e;
      throw new GbpApiError(e?.name === 'AbortError' ? 'GBP APIが、タイムアウトしました' : 'GBP APIに接続できません', e?.name === 'AbortError' ? 'timeout' : 'network');
    } finally { clearTimeout(timer); }
  }
  return {
    async listAccounts(accessToken) {
      const out = []; let token = '';
      for (let i = 0; i < maxPages; i++) {
        const j = await get(`${accountApi}/accounts?pageSize=20${token ? '&pageToken=' + encodeURIComponent(token) : ''}`, accessToken);
        for (const a of j.accounts || []) if (a?.name) out.push({ name: String(a.name), accountName: clean(a.accountName), type: a.type || null });
        token = j.nextPageToken || ''; if (!token) break;
      }
      return out;
    },
    async listLocations(accessToken, accountName) {
      if (!/^accounts\/[A-Za-z0-9_-]+$/.test(accountName)) throw new GbpApiError('アカウント名が不正です', 'bad_request');
      const out = []; let token = '';
      for (let i = 0; i < maxPages; i++) {
        const j = await get(`${bizApi}/${accountName}/locations?readMask=${encodeURIComponent('name,title')}&pageSize=100${token ? '&pageToken=' + encodeURIComponent(token) : ''}`, accessToken);
        for (const l of j.locations || []) if (l?.name) out.push({ name: String(l.name), title: clean(l.title), verified: null });
        token = j.nextPageToken || ''; if (!token) break;
      }
      return out;
    },
  };
}
