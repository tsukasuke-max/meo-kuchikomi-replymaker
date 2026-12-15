// OAuthトークンの暗号化（AES-256-GCM）。鍵は、DBの外（リポジトリ外のファイル。本番は、KMS）。顧客IDを、追加の認証データ（AAD）に結合する
// → 他の顧客の暗号文を差し込むと、復号が失敗する。鍵の値・平文のトークンは、ログ・エラーに出さない。
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { M1_HOME } from '../../config.mjs';

export class CryptoError extends Error { constructor(m) { super(m); this.name = 'CryptoError'; } }
const aadOf = (clientId, purpose) => Buffer.from(`m1-gbp:${purpose}:${clientId}`, 'utf8');

export function createTokenCipher({ keyDir = process.env.GBP_KEY_DIR || path.join(M1_HOME, 'gbp_keys'), activeKeyId = process.env.GBP_TOKEN_KEY_ID || 'k1' } = {}) {
  const cache = new Map();
  const keyFile = (id) => path.join(keyDir, `${id}.key`);
  function loadKey(id, create = false) {
    if (cache.has(id)) return cache.get(id);
    if (!/^[A-Za-z0-9_-]{1,40}$/.test(id)) throw new CryptoError('鍵IDが不正です');
    const f = keyFile(id);
    if (!fs.existsSync(f)) {
      if (!create) throw new CryptoError(`鍵がありません（鍵ID ${id}）`);
      fs.mkdirSync(keyDir, { recursive: true }); fs.writeFileSync(f, crypto.randomBytes(32).toString('hex'), { mode: 0o600 });
    }
    const k = Buffer.from(fs.readFileSync(f, 'utf8').trim(), 'hex');
    if (k.length !== 32) throw new CryptoError('鍵の長さが不正です');
    cache.set(id, k); return k;
  }
  // 内容のダイジェスト（更新の検出用）：鍵つきHMAC。塩なしのハッシュは、短い口コミが、辞書で推測されるため。鍵は、DBの外（トークンの鍵とは、別のファイル）
  const digestKey = () => loadKey('digest', false);   // 自動では、作らない（鍵が消えると、全件が「変更」と判定されるため）。作成は、ensureDigestKey（既存の口コミが、ないときだけ、呼ぶ）
  return {
    activeKeyId,
    hasDigestKey() { return fs.existsSync(keyFile('digest')); },
    ensureDigestKey() { return loadKey('digest', true); },
    digest(clientId, externalId, comment) { return crypto.createHmac('sha256', digestKey()).update(`m1-gbp:content:${clientId}:${externalId}:${String(comment || '').trim()}`, 'utf8').digest('hex'); },
    encrypt(plaintext, clientId, purpose = 'refresh-token') {
      const key = loadKey(activeKeyId, true), nonce = crypto.randomBytes(12);
      const c = crypto.createCipheriv('aes-256-gcm', key, nonce); c.setAAD(aadOf(clientId, purpose));
      const ct = Buffer.concat([c.update(String(plaintext), 'utf8'), c.final()]), tag = c.getAuthTag();
      return { ciphertext: Buffer.concat([ct, tag]).toString('base64'), nonce: nonce.toString('base64'), key_id: activeKeyId };
    },
    decrypt({ ciphertext, nonce, key_id }, clientId, purpose = 'refresh-token') {
      const key = loadKey(key_id, false), buf = Buffer.from(ciphertext, 'base64');
      if (buf.length < 17) throw new CryptoError('暗号文が不正です');
      try {
        const d = crypto.createDecipheriv('aes-256-gcm', key, Buffer.from(nonce, 'base64')); d.setAAD(aadOf(clientId, purpose)); d.setAuthTag(buf.subarray(buf.length - 16));
        return Buffer.concat([d.update(buf.subarray(0, buf.length - 16)), d.final()]).toString('utf8');
      } catch { throw new CryptoError('復号できません（改ざん・別の顧客の暗号文・鍵の違い）'); }
    },
  };
}
