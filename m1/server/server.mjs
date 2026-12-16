// M1 ローカルサーバー（架空データ専用）。127.0.0.1 のみで待ち受け。外部AI・Supabase・外部ネットワークには接続しない。
// 認証：ローカルのログイン（scrypt）。DBへの操作は、利用者ロール（authenticated）に SET ROLE し、操作者のIDを設定して行う（RLS・RPC・トリガーがDBで強制）。
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { diffSentences, diffRatio } from './stub_ai.mjs';   // 差分の算出は、旧モジュールの関数を再利用（生成・分析は、v2）
import { analyzeReviewV2, ANALYZER_VERSION } from './analysis_v2.mjs';
import { generateV2, GENERATOR_VERSION } from './generator_v2.mjs';
import { checkSet, CHECKER_VERSION } from './quality_check.mjs';
import { isRatingOnly, ratingOnlyAnalysis, generateRatingOnly, RATING_ONLY_BODY } from './rating_only.mjs';
import { loadAiConfig, describeConfig } from './ai/config.mjs';
import { createProvider } from './ai/providers.mjs';
import { runReplyPipeline } from './ai/pipeline.mjs';
import { createUsageRecorder, summarize } from './ai/usage.mjs';
import { registerGbpRoutes } from './gbp/routes.mjs';

import { PG_PORT, APPPASS_FILE, CODE_KEY_FILE, readSecret } from '../config.mjs';
const __dir = path.dirname(fileURLToPath(import.meta.url));
const WEB = path.join(__dir, '..', 'web');
const PORT = Number(process.env.M1_PORT_HTTP || 8787);
// ---------- 公開（本番）モードの設定（設計：docs/ネット公開_設計案.md）----------
//   M1_ENV=production：開発用ログインを、禁止。Cookie に Secure。HSTS。M1_PUBLIC_HOST（公開のホスト名）が必須。
//   M1_HOST：待ち受けのアドレス（既定は 127.0.0.1。公開は、同じサーバーのリバースプロキシ（Caddyなど）から、つなぐ。外部へは、直接、出さない）
//   M1_TRUST_PROXY=1：リバースプロキシ配下（接続元IPを、X-Forwarded-For の、プロキシが追加した末尾から読む）
const PROD = process.env.M1_ENV === 'production';
const HOST = process.env.M1_HOST || '127.0.0.1';
const PUBLIC_HOST = (process.env.M1_PUBLIC_HOST || '').trim().toLowerCase();
const TRUST_PROXY = process.env.M1_TRUST_PROXY === '1';
if (PROD && !/^[a-z0-9.-]+(:\d{1,5})?$/.test(PUBLIC_HOST)) { console.error('M1_ENV=production には、M1_PUBLIC_HOST（公開のホスト名。例：reply.example.jp）の設定が、必要です'); process.exit(1); }
if (PROD && !['127.0.0.1', '::1', 'localhost'].includes(HOST) && process.env.M1_ALLOW_PUBLIC_BIND !== '1') { console.error('本番モードでは、待ち受けは、127.0.0.1（リバースプロキシ経由）にしてください。直接、公開するときだけ、M1_ALLOW_PUBLIC_BIND=1'); process.exit(1); }
const SEC = PROD ? '; Secure' : '';   // Cookie の Secure（HTTPSのときだけ、送られる）
const DB = {
  host: 'localhost', port: PG_PORT, database: process.env.M1_DB || 'm1_proto', user: 'm1_app',
  password: process.env.M1_APP_PASS || readSecret(APPPASS_FILE),
};
if (!['localhost', '127.0.0.1'].includes(DB.host)) throw new Error('M1は、ローカルDB以外には接続しません');
const pool = new pg.Pool({ ...DB, max: 8 });
// Google由来の口コミ本文（期限つき・最大30日）の定期の削除。期限を過ぎた本文は、読み出し側でも返さない（削除は、その後の物理削除）。起動時と、1時間ごと
async function purgeExpiredContent() {
  try { const r = await pool.query('select m1_gbp_purge_expired() as n'); if (r.rows[0].n > 0) console.log(`期限切れの口コミ本文を削除しました：${r.rows[0].n}件`); }
  catch (e) { if (e.code !== '42883') console.error('期限切れの口コミ本文の削除に失敗しました：', e.code || e.message); }   // 42883＝関数なし（古いDB）
}
async function purgeExpiredSessions() {   // 期限切れのセッションの削除（読み出し側でも、期限切れは、返さない）
  try { await pool.query('select m1_session_purge()'); } catch (e) { if (e.code !== '42883' && e.code !== '42P01') console.error('期限切れのセッションの削除に失敗しました：', e.code || e.message); }
}
purgeExpiredContent(); setInterval(purgeExpiredContent, 3600 * 1000).unref();
purgeExpiredSessions(); setInterval(purgeExpiredSessions, 3600 * 1000).unref();
// AI（既定：local-stub＝外部に接続しない現行の雛形）。AI_PROVIDER=gemini のときだけ、Gemini API を使う（APIキーは、サーバーの環境変数のみ）
const AI_CFG = loadAiConfig();
const AI = createProvider(AI_CFG);
const AI_USAGE = createUsageRecorder({ pricing: AI_CFG.pricing });   // 利用量・料金の記録（現時点は、メモリ。DBへの保存は、構造の変更の承認後）

// ---------- 通常利用（店舗専用URL＋担当者コード）----------
// 担当者コードのHMAC鍵：リポジトリの外に保存（なければ作る）。DBには、コードの平文・URLの文字列を保存しない
const KEY_FILE = CODE_KEY_FILE;
if (!fs.existsSync(KEY_FILE)) { fs.mkdirSync(path.dirname(KEY_FILE), { recursive: true }); } if (!fs.existsSync(KEY_FILE)) fs.writeFileSync(KEY_FILE, crypto.randomBytes(32).toString('hex'), { mode: 0o600 });
const CODE_KEY = Buffer.from(fs.readFileSync(KEY_FILE, 'utf8').trim(), 'hex');
const sha256 = (x) => crypto.createHash('sha256').update(x).digest('hex');
// 担当者コード：英字1文字＋数字3桁（例：A123）。パスワードではなく、担当者を識別するコード（試行回数・時間の制限は設けない。失敗は、アクセスの記録に残す）
const normCode = (code) => String(code ?? '').normalize('NFKC').trim().toUpperCase();   // 全角・小文字も受け付ける
const CODE_RE = /^[A-Z][0-9]{3}$/;
const codeHmac = (code) => crypto.createHmac('sha256', CODE_KEY).update(normCode(code)).digest('hex');
const LETTERS = 'ABCDEFGHJKMNPQRSTUVWXYZ';   // 紛らわしい文字（I L O）を除く
const newCode = () => LETTERS[crypto.randomInt(LETTERS.length)] + String(crypto.randomInt(1000)).padStart(3, '0');
const PEND_MS = 12 * 3600 * 1000;
const pending = new Map();     // pid -> { hash, exp }（URLを開いた状態。コード入力の前。データは返さない）
const clientIp = (req) => { if (TRUST_PROXY) { const xs = String(req.headers['x-forwarded-for'] || '').split(',').map(x => x.trim()).filter(Boolean); if (xs.length) return xs[xs.length - 1]; } return req.socket.remoteAddress || ''; };   // プロキシが追加した末尾（クライアントが、偽って、先頭に足した値は、使わない）
const ipFails = new Map();   // IP -> [時刻]（ログイン・コードの失敗。総当たりの防止）
const IP_LIMIT = 20, IP_WINDOW = 600000;
const ipBlocked = (ip) => { const now = Date.now(), f = (ipFails.get(ip) || []).filter(t => now - t < IP_WINDOW); ipFails.set(ip, f); if (ipFails.size > 5000) for (const [k, v] of ipFails) if (!v.some(t => now - t < IP_WINDOW)) ipFails.delete(k); return f.length >= IP_LIMIT; };
const ipFail = (ip) => { const f = ipFails.get(ip) || []; f.push(Date.now()); ipFails.set(ip, f); };
const cookieOf = (req, name) => { const m = new RegExp('(?:^|;\\s*)' + name + '=([A-Za-z0-9_-]+)').exec(req.headers.cookie || ''); return m ? m[1] : null; };

// ---------- 利用者としてのトランザクション ----------
export async function tx(staffId, fn) {
  const c = await pool.connect();
  try {
    await c.query('begin');
    await c.query('set local role authenticated');
    await c.query("select set_config('request.jwt.claim.sub', $1, true)", [staffId]);
    const r = await fn(c);
    await c.query('commit');
    return r;
  } catch (e) { try { await c.query('rollback'); } catch {} throw e; } finally { c.release(); }
}
const q = (c, sql, p = []) => c.query(sql, p).then(r => r.rows);
const one = (c, sql, p = []) => c.query(sql, p).then(r => r.rows[0]);

// ---------- セッション ----------
// セッションは、DBに保存（再起動・複数プロセスで、維持）。保存するのは、トークンのSHA-256のみ（db/102_security.sql）
const fails = new Map();      // login -> [timestamps]
const SESSION_MS = 8 * 3600 * 1000;
async function newSession(staffId, extra = {}, ms = SESSION_MS) { const t = crypto.randomBytes(32).toString('hex'); await pool.query('select m1_session_create($1, $2, $3, $4, $5::jsonb, $6)', [sha256(t), staffId, extra.kind || 'login', extra.code_id || null, extra.scope ? JSON.stringify(extra.scope) : null, Math.round(ms / 1000)]); return t; }
const CODE_SESSION_MS = 12 * 3600 * 1000;
async function getSession(req) {
  const m = /(?:^|;\s*)m1sid=([a-f0-9]{64})/.exec(req.headers.cookie || ''); if (!m) return null;
  const r = (await pool.query('select * from m1_session_get($1)', [sha256(m[1])])).rows[0]; if (!r) return null;
  return { token: m[1], staffId: r.staff_id, kind: r.kind === 'code' ? 'code' : undefined, code_id: r.code_id, scope: r.scope, exp: new Date(r.expires_at).getTime() };
}
// 運用担当者は、ID・パスワードではログインしない（店舗専用URL＋担当者コードで使う）。試験で、運用担当者のアカウントが必要なときだけ、M1_ALLOW_OPERATOR_LOGIN=1 で許可する
const ALLOW_OP_LOGIN = process.env.M1_ALLOW_OPERATOR_LOGIN === '1';
// 【開発用・一時】M1_DEV_NOAUTH=1 で起動したときだけ、パスワードなしでログインできる（画面の確認用）。ローカルDB・127.0.0.1だけで有効。既定は、無効。使い終わったら、この指定なしで起動し直す
const DEV_NOAUTH = process.env.M1_DEV_NOAUTH === '1' && ['localhost', '127.0.0.1'].includes(DB.host);
const DEV_ACCOUNTS = ['admin', 'ql1', 'ql2', 'qlb'];   // 架空のアカウント（運用担当者は、ログイン不要の通常利用）
if (PROD && (process.env.M1_DEV_NOAUTH === '1' || ALLOW_OP_LOGIN)) { console.error('本番モードでは、M1_DEV_NOAUTH・M1_ALLOW_OPERATOR_LOGIN は、使えません（パスワードなしのログイン・運用担当者のID・パスワードのログインを、禁止）'); process.exit(1); }
if (DEV_NOAUTH) console.log('【注意】M1_DEV_NOAUTH=1：パスワードなしでログインできます（ローカル・開発用。画面の確認が終わったら、この指定なしで起動し直してください）');
// パスワードの方針（変更時）：12文字以上・200文字以下。ログイン名・現在のパスワードと、同じは不可。1種類の文字だけ・同じ文字の繰り返しは不可
function passwordProblem(p, loginName, cur) {
  if (p.length < 12) return '新しいパスワードは、12文字以上にしてください';
  if (p.length > 200) return '新しいパスワードが、長すぎます（200文字まで）';
  if (p === cur) return '現在のパスワードと、同じです';
  if (loginName && p.toLowerCase().includes(String(loginName).toLowerCase())) return 'ログイン名を、含めないでください';
  if (new Set(p).size < 6) return '同じ文字の繰り返しが多すぎます。もう少し、いろいろな文字を使ってください';
  return null;
}
async function login(name, password, ip = '') {
  if (ipBlocked(ip)) throw httpErr(429, '試行回数が多すぎます。しばらくしてからお試しください');
  const now = Date.now(); const f = (fails.get(name) || []).filter(t => now - t < 600000);
  if (f.length >= 5) throw httpErr(429, '試行回数が多すぎます。しばらくしてからお試しください');
  const r = await one(pool, 'select * from m1_login_lookup($1)', [String(name || '')]);
  let ok = false;
  if (r && r.active) { const h = crypto.scryptSync(String(password || ''), Buffer.from(r.salt, 'hex'), 32); ok = crypto.timingSafeEqual(h, Buffer.from(r.hash, 'hex')); }
  else crypto.scryptSync('x', Buffer.alloc(16), 32);   // 時間をそろえる
  if (!ok) { f.push(now); fails.set(name, f); ipFail(ip); throw httpErr(401, 'ログイン名またはパスワードが違います'); }
  if (r.role === 'operator' && !ALLOW_OP_LOGIN) throw httpErr(403, '運用担当者は、ID・パスワードではログインできません。店舗専用URLと担当者コードで使ってください');   // パスワードの確認後に判定（ログイン名の有無を、漏らさない）
  fails.delete(name);
  return r.staff_id;
}
// 通常利用（コード）で許可するAPI。承認・差し戻し・通常の確定・保留の解除・学習の確認／承認・事例・品質測定・盲検・店舗情報・管理は、拒否する
const CODE_ALLOW = new Set(['GET /api/me', 'GET /api/reviews', 'GET /api/reviews/:id', 'POST /api/reviews',  'POST /api/reviews/:id/hold',
  'POST /api/reviews/:id/generate', 'POST /api/drafts/select', 'POST /api/drafts/:id/edit', 'POST /api/drafts/:id/submit', 'GET /api/drafts/:id/machine-hint', 'POST /api/drafts/:id/post', 'POST /api/drafts/:id/post-diff',
  'POST /api/learning/propose', 'POST /api/learning/propose-from-edits']);
const SCOPE_TABLE = [[/^\/api\/reviews\/:id/, 'reviews'], [/^\/api\/drafts\/:id/, 'reply_drafts'], [/^\/api\/versions\/:id/, 'reply_versions']];
async function checkScope(c, r, params, body, scope) {   // 範囲（URLの店舗）の確認。サーバーで強制する（担当が顧客単位のため、DBでは店舗を限定できない）
  const deny = async () => { await one(pool, "select m1_record_access($1, null, 'scope_rejected')", [scope.url_id]); throw httpErr(404, '見つかりません'); };
  const pat = r.key.split(' ')[1];
  if (r.key === 'POST /api/reviews' || r.key.startsWith('POST /api/learning/propose')) { if (body.store_id !== scope.store_id) return deny(); return; }
  if (r.key === 'POST /api/drafts/select') { const x = await one(c, 'select store_id from reply_candidate_sets where id = $1', [/^[0-9a-f-]{36}$/.test(body.set_id || '') ? body.set_id : null]); if (x && x.store_id !== scope.store_id) return deny(); return; }
  for (const [re, table] of SCOPE_TABLE) if (re.test(pat) && params.id) { const x = await one(c, `select store_id from ${table} where id = $1`, [params.id]); if (x && x.store_id !== scope.store_id) return deny(); return; }
}
const httpErr = (status, message) => Object.assign(new Error(message), { status });

// ---------- 表示用の補助 ----------
const SEVERE_LABEL = { factual_dispute: '事実関係の争い', money_contract: '金銭・契約', safety_accident_hygiene: '安全・事故・衛生', legal: '法的問題', privacy: '個人情報', discrimination_harassment: '差別・ハラスメント', crime_fraud_allegation: '犯罪・不正の申し立て' };
function holdInfo(j, reason, codes) {
  if (j === 'normal_reply') return null;
  if (j === 'unclassified') return { kind: 'unclassified', title: '未分類（保留中）', reason: '判定がまだありません。口コミを分析し、品質責任者が「通常」と確定するまで、返信は作成できません。', next: '品質責任者による分類確認（通常に確定／品質責任者確認へ引き上げ）', who: '品質責任者のみ' };
  if (j === 'insufficient_base_info') return { kind: 'base', title: '基礎情報不足（保留中）', reason: '店舗の返信方針（基礎情報）が未登録です。', next: '店舗情報で返信方針を登録すると、未分類に戻ります（その後、品質責任者が分類を確認）', who: '店舗情報の登録：品質責任者・統括管理者' };
  const code = (reason || '').startsWith('sensitive:') ? reason.slice(10) : null;
  const labels = (codes && codes.length ? codes : (code ? [code] : [])).map(c => SEVERE_LABEL[c] || c);
  const why = code ? `重大案件の規則に該当（${labels.join('・')}）` : reason === 'fact_check_needed' ? '事実確認が必要な内容を含みます' : reason === 'new_revision' ? '口コミが更新されました' : '担当者が品質責任者の確認に回しました';
  return { kind: 'quality_review', title: '品質責任者の確認待ち（保留中）', reason: why, next: '品質責任者が内容・事実を確認し、理由を記録して解除します。保留中も、作成済みの返信案の編集はできますが、提出・承認・投稿はできません。', who: '解除できるのは品質責任者のみ（AI・運用担当者・統括管理者は解除できません）' };
}

// ---------- API ----------
const routes = [];
const route = (method, pattern, handler) => routes.push({ key: method + ' ' + pattern, method, re: new RegExp('^' + pattern.replace(/:(\w+)/g, '(?<$1>[0-9a-f-]{36})') + '$'), handler });

let GBP = null;   // Google連携（設定されているときだけ、画面のメニューに出す）
route('GET', '/api/me', async ({ c }) => ({ ...(await one(c, 'select rpc_my_context() as v')).v, gbp_configured: !!GBP?.oauth?.configured?.() }));

route('GET', '/api/home', async ({ c, me }) => {
  const role = me.role, out = {};
  const base = `select r.id, st.name as store_name, r.star, r.created_at, left(rpc_text(b.id), 60) as excerpt, j.judgment, j.reason_code from reviews r join stores st on st.id = r.store_id join review_judgments j on j.review_id = r.id
    join lateral (select * from review_revisions where review_id = r.id order by version_no desc limit 1) rv on true join content_blobs b on b.id = rv.body_blob`;
  out.holds = await q(c, `${base} where j.judgment = 'quality_review' order by (j.reason_code like 'sensitive:%') desc, (j.reason_code = 'fact_check_needed') desc, j.updated_at limit 50`);
  out.unclassified = await q(c, `${base} where j.judgment in ('unclassified', 'insufficient_base_info') order by j.judgment, r.created_at limit 50`);
  out.needs_fix = await q(c, `select d.id as draft_id, r.id, st.name as store_name, left(rpc_text(b.id), 60) as excerpt, (select findings from inspections i where i.version_id = d.current_version_id order by created_at desc limit 1) as findings
    from reply_drafts d join reviews r on r.id = d.review_id join stores st on st.id = r.store_id join review_revisions rv on rv.review_id = r.id and rv.version_no = (select max(version_no) from review_revisions where review_id = r.id) join content_blobs b on b.id = rv.body_blob where d.status = 'needs_fix' order by d.updated_at limit 50`);
  out.awaiting = await q(c, `select d.id as draft_id, r.id, st.name as store_name, left(rpc_text(b.id), 60) as excerpt, d.created_by = $1 as mine from reply_drafts d join reviews r on r.id = d.review_id join stores st on st.id = r.store_id join review_revisions rv on rv.review_id = r.id and rv.version_no = (select max(version_no) from review_revisions where review_id = r.id) join content_blobs b on b.id = rv.body_blob where d.status = 'awaiting_approval' order by d.updated_at limit 50`, [me.id]);
  out.mine = await q(c, `select d.id as draft_id, r.id, st.name as store_name, d.status, left(rpc_text(b.id), 60) as excerpt from reply_drafts d join reviews r on r.id = d.review_id join stores st on st.id = r.store_id join review_revisions rv on rv.review_id = r.id and rv.version_no = (select max(version_no) from review_revisions where review_id = r.id) join content_blobs b on b.id = rv.body_blob where d.status in ('drafting', 'approved') order by d.updated_at limit 50`);
  out.learning = await q(c, `select li.id, st.name as store_name, li.kind, li.content, li.status, li.origin from learning_items li join stores st on st.id = li.store_id where li.status in ('candidate', 'reviewed') order by li.created_at limit 50`);
  out.cases = await q(c, `select sc.id, st.name as store_name, sc.status from store_cases sc join stores st on st.id = sc.store_id where sc.status = 'candidate' limit 20`);
  return out;
});

route('GET', '/api/reviews', async ({ c, url }) => {
  const store = url.searchParams.get('store');
  return q(c, `select r.id, r.store_id, st.name as store_name, r.star, r.posted_on, r.created_at, j.judgment, j.reason_code, left(rpc_text(b.id), 70) as excerpt,
      (select status from reply_drafts d where d.review_id = r.id order by d.created_at desc limit 1) as draft_status,
      (gl.id is not null) as gbp_linked, coalesce(gl.reply_present, false) as gbp_reply_present, gl.reply_state as gbp_reply_state,
      (select pa.send_state from gbp_post_attempts pa where pa.review_id = r.id order by pa.requested_at desc limit 1) as gbp_post_state,
      (select pa.google_state from gbp_post_attempts pa where pa.review_id = r.id order by pa.requested_at desc limit 1) as gbp_google_state
    from reviews r join stores st on st.id = r.store_id join review_judgments j on j.review_id = r.id
    join lateral (select * from review_revisions where review_id = r.id order by version_no desc limit 1) rv on true join content_blobs b on b.id = rv.body_blob
    left join gbp_review_links gl on gl.review_id = r.id and gl.deleted_at is null
    where ($1::uuid is null or r.store_id = $1)
      and ($2::text is null
        or ($2 = 'replied' and (coalesce(gl.reply_present, false) or exists (select 1 from reply_drafts d where d.review_id = r.id and d.status = 'posted')))
        or ($2 = 'unreplied' and not (coalesce(gl.reply_present, false) or exists (select 1 from reply_drafts d where d.review_id = r.id and d.status = 'posted')))
        or ($2 = 'new' and not coalesce(gl.reply_present, false) and not exists (select 1 from reply_drafts d where d.review_id = r.id)))
    order by r.created_at desc limit 100`, [store && /^[0-9a-f-]{36}$/.test(store) ? store : null, ['new', 'unreplied', 'replied'].includes(url.searchParams.get('filter')) ? url.searchParams.get('filter') : null]);
});

async function analyzeAndRecord(c, reviewId) {
  const rv = await one(c, `select r.star, rpc_text(b.id) as body from reviews r join lateral (select * from review_revisions where review_id = r.id order by version_no desc limit 1) rv on true join content_blobs b on b.id = rv.body_blob where r.id = $1`, [reviewId]);
  const a = analyzeReviewV2({ body: rv.body, star: rv.star });
  return (await one(c, 'select rpc_record_analysis($1, $2, $3, $4, $5, $6, $7) as v', [reviewId, a.analyzer, a.sentiment, a.topics, a.summary, a.intent, a.policy])).v;
}
route('POST', '/api/reviews', async ({ c, body }) => {
  const noComment = body.rating_only === true && String(body.body || '').trim() === '';   // コメントなし（星の評価のみ）：明示の指定があるときだけ。本文が空なだけでは、受け付けない
  const id = (await one(c, 'select rpc_register_review($1, $2, $3, $4) as v', [body.store_id, body.star, body.posted_on || null, noComment ? RATING_ONLY_BODY : body.body])).v;
  const analysis = await analyzeAndRecord(c, id);
  // 規則で「通常」（重大案件・事実確認に該当せず、基礎情報あり）になったときは、続けて、返信案を3つ生成する。保留のときは、生成しない（DBが強制）
  let generated = null;
  if (analysis && analysis.judgment === 'normal_reply') {
    try { await c.query('savepoint auto_gen'); generated = await generateHandler({ c, params: { id }, body: {} }); await c.query('release savepoint auto_gen'); }
    catch (e) { await c.query('rollback to savepoint auto_gen'); generated = null; }   // 生成に失敗しても、口コミの登録は残す（画面から、再生成できる）
  }
  return { id, analysis, generated };
});
route('POST', '/api/reviews/:id/hold', async ({ c, params, body }) => { await one(c, 'select rpc_hold_review($1, $2, $3)', [params.id, body.reason_code || 'staff_manual', body.note || null]); return {}; });
route('POST', '/api/reviews/:id/confirm-normal', async ({ c, params, body }) => { if (!/^[0-9a-f-]{36}$/.test(body.revision_id || '')) throw httpErr(400, '確認した口コミの版（revision_id）が必要です'); await one(c, 'select rpc_confirm_normal($1, $2, $3)', [params.id, body.note || null, body.revision_id]); return {}; });
route('POST', '/api/reviews/:id/release-hold', async ({ c, params, body }) => { if (!/^[0-9a-f-]{36}$/.test(body.revision_id || '')) throw httpErr(400, '確認した口コミの版（revision_id）が必要です'); await one(c, 'select rpc_release_hold($1, $2, $3, $4)', [params.id, body.reason, body.fact_note || null, body.revision_id]); return {}; });

route('GET', '/api/reviews/:id', async ({ c, params, me }) => {
  const id = params.id;
  const rv = await one(c, `select r.id, r.store_id, st.name as store_name, r.star, r.posted_on, r.created_at, j.judgment, j.reason_code, j.source, j.updated_at from reviews r join stores st on st.id = r.store_id join review_judgments j on j.review_id = r.id where r.id = $1`, [id]);
  if (!rv) throw httpErr(404, '口コミが見つかりません');
  const revisions = await q(c, `select rr.id, rr.version_no, rpc_text(b.id) as body, rr.created_at from review_revisions rr join content_blobs b on b.id = rr.body_blob where rr.review_id = $1 order by rr.version_no`, [id]);
  const latest = revisions[revisions.length - 1];
  const analysis = await one(c, `select a.sentiment, a.topics, a.severe_codes, a.fact_check_needed, a.analyzer_version, a.intent, a.policy, rpc_text(b.id) as summary, a.created_at from review_analyses a join content_blobs b on b.id = a.summary_blob where a.revision_id = $1 order by a.created_at desc limit 1`, [latest.id]);
  const events = await q(c, `select from_judgment, to_judgment, reason_code, source, note, at from review_judgment_events where review_id = $1 order by id`, [id]);
  const profile = await one(c, `select tone, signoff, ng_words from store_profiles where store_id = $1`, [rv.store_id]);
  const draft = await one(c, `select id, status, current_version_id, set_id, revision_id, created_by, created_at from reply_drafts where review_id = $1 order by created_at desc limit 1`, [id]);
  let draftOut = null;
  if (draft) {
    const versions = await q(c, `select v.id, v.version_no, v.origin, v.fingerprint, v.created_by = $2 as mine, v.created_at, b.body, ec.categories, ec.severity, ec.reason, ec.diff_ratio, ec.machine_min_severity, ec.below_machine_min
      from reply_versions v join content_blobs b on b.id = v.body_blob left join edit_classifications ec on ec.version_id = v.id where v.draft_id = $1 order by v.version_no`, [draft.id, me.id]);
    const insp = await one(c, `select result, findings, created_at from inspections where version_id = $1 order by created_at desc limit 1`, [draft.current_version_id]);
    const devents = await q(c, `select event, actor = $2 as mine, detail, at from draft_events where draft_id = $1 order by id`, [draft.id, me.id]);
    const approval = await one(c, `select approved_by = $2 as mine, created_at from approvals where version_id = $1`, [draft.current_version_id, me.id]);
    const attempts = await q(c, `select a.id, a.matched, a.recorded_by = $2 as mine, a.at, b.body as posted_text, (select result from post_verifications pv where pv.attempt_id = a.id) as verification, (select note from post_verifications pv where pv.attempt_id = a.id) as verification_note
      from post_attempts a join content_blobs b on b.id = a.posted_blob where a.draft_id = $1 order by a.at`, [draft.id, me.id]);
    const outcome = await one(c, `select outcome from reply_outcomes where draft_id = $1`, [draft.id]);
    const ratings = await q(c, `select target, stars, aspects, rated_by = $2 as mine from user_ratings where version_id in (select id from reply_versions where draft_id = $1)`, [draft.id, me.id]);
    // 自己承認の判定の補助（承認できない理由を、画面に示す）
    const involved = await one(c, `select exists (select 1 from reply_versions where draft_id = $1 and created_by = $2) or exists (select 1 from draft_events where draft_id = $1 and actor = $2 and event in ('selected', 'edited', 'submitted')) or $3 as v`, [draft.id, me.id, draft.created_by === me.id]);
    const pdiff = await one(c, 'select exists (select 1 from post_diffs where draft_id = $1) as v', [draft.id]);
    draftOut = { ...draft, post_diff: pdiff.v, mine: draft.created_by === me.id, involved: involved.v, versions, inspection: insp, events: devents, approval, attempts, outcome: outcome?.outcome || null, ratings };
  }
  const sets = await q(c, `select s.id, s.created_at, s.regen_reason, s.generator_version from reply_candidate_sets s where s.review_id = $1 and s.revision_id = $2 and s.mode = 'with_learning' order by s.created_at desc`, [id, latest.id]);
  for (const s of sets) {
    s.candidates = await q(c, `select rc.idx, rc.style, b.body, ck.gate_pass, ck.total, ck.scores, ck.issues, ck.recommended, ck.max_similarity, ck.checker_version from reply_candidates rc join content_blobs b on b.id = rc.body_blob left join candidate_checks ck on ck.candidate_id = rc.id where rc.set_id = $1 order by rc.idx`, [s.id]);
    s.references = await q(c, `select g.id, li.kind, li.content, (g.store_case_id is not null) as is_case, (g.profile_store_id is not null) as is_profile, (g.store_fact_id is not null) as is_fact
      from generation_references g left join learning_items li on li.id = g.learning_item_id where g.set_id = $1 and (g.learning_item_id is not null or g.store_case_id is not null)`, [s.id]);
  }
  const gbp = (await one(c, 'select rpc_gbp_review_status($1) as v', [id])).v;
  if (gbp && gbp.linked) gbp.location_title = (await one(c, 'select gl.title from gbp_review_links l join gbp_locations gl on gl.id = l.location_id where l.review_id = $1', [id]))?.title || null;   // 投稿先の表示用（権限のない人には、RLSで、null）   // Google連携の状態（リンク・返信の有無・投稿の状態。本文なし）
  return { review: rv, gbp, revisions, analysis, events, profile, hold: holdInfo(rv.judgment, rv.reason_code, analysis?.severe_codes), draft: draftOut, sets, role: me.role };
});

// ---------- 生成（スタブ。学習あり＝表示用／学習なし＝対照（影の生成。担当者には表示しない）） ----------
// AIの利用量をDBに保存する（rpc_record_ai_usage）。リクエストのトランザクションとは別（失敗・ロールバックでも、記録を残す）。保存の失敗は、生成を止めない（ログのみ。キー・本文は、出さない）
async function persistAiUsage(c, storeId, events) {
  if (!events?.length) return;
  try {
    const sub = (await c.query("select current_setting('request.jwt.claim.sub', true) as s")).rows[0].s;
    const payload = events.map(e => ({ task: e.task, provider: e.provider, model: e.model, ok: e.ok, calls: e.calls, retries: e.retries, errors: e.errors, error_kind: e.error_kind, input_tokens: e.input_tokens, output_tokens: e.output_tokens, thought_tokens: e.thought_tokens, est_cost_usd: e.est_cost_usd, price_known: e.price_known, price_verified: e.price_verified }));
    await tx(sub, (c2) => c2.query('select rpc_record_ai_usage($1, $2::jsonb)', [storeId, JSON.stringify(payload)]));
  } catch (e) { console.error('AI利用量のDB保存に失敗しました：', e.code || e.message); }
}
const generateHandler = async ({ c, params, body }) => {
  const ctx = (await one(c, 'select rpc_generation_context($1) as v', [params.id])).v;   // 保留中・未分類は、ここで拒否される（DBが強制）
  const n = (await one(c, `select count(*)::int as n from reply_candidate_sets where review_id = $1 and mode = 'with_learning' and revision_id = $2`, [params.id, ctx.review.revision_id])).n;
  const ratingOnly = isRatingOnly(ctx.review.body);   // 評価のみ（コメントなし）：書かれていないことを補わない。決まった文面（AIは、使わない）
  const analysis = ratingOnly ? ratingOnlyAnalysis(ctx.review.star) : analyzeReviewV2({ body: ctx.review.body, star: ctx.review.star });                // ① 口コミ理解（返信方針の決定を含む）
  const kwRow = await one(c, 'select keywords from store_profiles where store_id = $1', [ctx.store.id]);   // 店舗のキーワード（分類ごと）。返信に、自然に織り込む
  const gctx = { review: ctx.review, store: ctx.store, analysis, profile: ctx.profile ? { ...ctx.profile, keywords: kwRow?.keywords || {} } : ctx.profile,facts: ctx.facts, learning_items: ctx.learning_items, cases: ctx.cases };
  let withL, chkL, genVersion = GENERATOR_VERSION, usedAnalysis = analysis;
  if (ratingOnly) {
    withL = generateRatingOnly({ review: ctx.review, store: ctx.store, profile: gctx.profile }, { attempt: n }); genVersion = withL.generator;
    chkL = checkSet(withL.candidates, { review: { ...ctx.review, rating_only: true }, analysis, profile: gctx.profile || {}, facts: ctx.facts, learning_items: [] });
  } else if (AI.name === 'local-stub') {
    withL = generateV2(gctx, { useLearning: true, attempt: n });                                   // ⑤ 3案（学習あり：activeの項目だけ、方針に適合する範囲で適用）
    const qin = { review: ctx.review, analysis, profile: gctx.profile || {},facts: ctx.facts, learning_items: ctx.learning_items };   // ⑥ 独立した品質検査（生成器の内部を参照しない）
    chkL = checkSet(withL.candidates, qin);
  } else {
    // AI（Gemini）：分析→（重大・事実確認なら保留）→方針→生成→独立した品質検査。AIは、保留を足せるが、外せない（DBの規則の保留は、別に、常に働く）
    const r = await runReplyPipeline({ provider: AI, ctx: { review: ctx.review, store: ctx.store, profile: gctx.profile, keywords: gctx.profile?.keywords || {}, facts: ctx.facts, learning_items: ctx.learning_items, cases: ctx.cases }, recorder: AI_USAGE, rulesAnalysis: analysis, scope: { store_id: ctx.store.id } });
    await persistAiUsage(c, ctx.store.id, r.usage_events);   // 失敗した呼び出し（再試行を含む）も、費用がかかるため、リクエストが失敗しても残るよう、別のトランザクションで保存する
    if (r.status === 'ai_error') throw httpErr(502, 'AIの処理に失敗しました（' + r.stage + '：' + r.error.kind + '）。もう一度、試すか、返信文を直接入力してください');
    if (r.status === 'held') { await one(c, 'select rpc_hold_review($1, $2, $3)', [params.id, r.hold.reason_code, ('AIの判定：' + (r.hold.reasons || []).join('、')).slice(0, 280)]); return { held: true, hold: r.hold }; }
    if (r.status === 'needs_human') throw httpErr(422, 'AIが作った返信案が、品質検査に通りませんでした。もう一度、試すか、返信文を直接入力してください');
    const body = r.candidates.map(x => x.body).join('');
    const refs = { learning_items: (ctx.learning_items || []).filter(i => i.kind === 'use_phrase' && body.includes(i.content)).map(i => i.id), cases: [], facts: [], profile: !!ctx.profile };   // 参照は、返信文に、実際に出た「使う語句」だけを記録する
    withL = { candidates: r.candidates.map(x => ({ style: x.style, approach: x.style, body: x.body })), refs }; chkL = r.check; genVersion = 'gemini:' + AI.models.generate; usedAnalysis = r.analysis;
  }
  const setId = (await one(c, 'select rpc_record_generation($1, $2, $3, $4, $5, $6) as v', [params.id, 'with_learning', genVersion, JSON.stringify(withL.candidates), JSON.stringify(withL.refs), body.reason || null])).v;
  const pack = (chk) => JSON.stringify(chk.results.map((r, i) => ({ idx: i + 1, checker_version: CHECKER_VERSION, gate_pass: r.gatePass, total: r.total, recommended: r.recommended, max_similarity: chk.diversity.max_similarity,
    scores: { factuality: r.factuality.pass, safety: r.safety.pass, individuality: r.individuality.applicable ? r.individuality.score : null, appropriateness: r.appropriateness.score, naturalness: r.naturalness.score, store_voice: r.storeVoice.score, brevity: r.brevity.score, diversity_pass: chk.diversity.pass },
    issues: [...r.factuality.issues, ...r.safety.issues, ...r.appropriateness.issues, ...r.naturalness.issues, ...r.storeVoice.issues].map(x => String(x).slice(0, 40)) })));   // ⑦ 推奨案の提示
  await one(c, 'select rpc_record_candidate_checks($1, $2)', [setId, pack(chkL)]);
  return { set_id: setId, applied_learning_items: withL.refs.learning_items.length, applied_cases: withL.refs.cases.length, policy: usedAnalysis.policy, ai: AI.name === 'local-stub' ? null : { provider: AI.name, model: AI.models.generate, models: AI.models }, recommended: chkL.recommended_index + 1, diversity: chkL.diversity };
};
route('POST', '/api/reviews/:id/generate', generateHandler);
route('GET', '/api/admin/gbp-content', async ({ c }) => (await one(c, 'select rpc_gbp_content_summary() as v')).v);   // 期限つきの口コミ本文の状況（件数・期限切れで未削除・次の期限）。統括管理者・品質責任者
GBP = registerGbpRoutes({ route, tx, one, q, pool, httpErr, port: PORT, hooks: { analyze: (c, id) => analyzeAndRecord(c, id), generate: (c, id) => generateHandler({ c, params: { id }, body: {} }) } });   // GBP連携（A1）：同意・OAuth・拠点・解除（統括管理者）。Googleの設定がなければ、「申請・設定待ち」
route('GET', '/api/admin/ai-usage', async ({ c, me }) => {   // AIの利用量・推定料金（店舗別・月別）。DBの記録（ai_usage_events。RLSで、顧客・店舗の範囲）。実際の請求額は、Googleの請求画面で確認する
  if (!['admin', 'quality_lead'].includes(me.role)) throw httpErr(403, 'この操作は、統括管理者・品質責任者のみです');
  const rows = await q(c, `select store_id::text || '|' || to_char(at at time zone 'Asia/Tokyo', 'YYYY-MM') as key, model, count(*)::int as tasks, sum(calls)::int as calls, sum(retries)::int as retries, sum(errors)::int as errors,
      sum(input_tokens)::bigint as input_tokens, sum(output_tokens)::bigint as output_tokens, sum(thought_tokens)::bigint as thought_tokens,
      coalesce(sum(est_cost_usd), 0)::float8 as est_cost_usd, count(*) filter (where est_cost_usd is null)::int as unpriced, bool_or(not price_verified) as has_unverified_price
    from ai_usage_events group by 1, model order by 1 desc, model limit 480`);
  return { config: describeConfig(AI_CFG), rows: rows.map(r => ({ ...r, input_tokens: Number(r.input_tokens), output_tokens: Number(r.output_tokens), thought_tokens: Number(r.thought_tokens) })), note: '推定料金は、config/ai_models.json の単価からの推定です（確認できていない単価を含む場合があります）。月は、日本時間です。実際の請求額は、Googleの請求画面で確認してください。' };
});
route('POST', '/api/drafts/select', async ({ c, body }) => (await one(c, 'select rpc_select_candidate($1, $2) as v', [body.set_id, body.idx])).v);
route('POST', '/api/drafts/:id/edit', async ({ c, params, body }) => ({ version_id: (await one(c, 'select rpc_save_edit($1, $2) as v', [params.id, body.body])).v }));
route('POST', '/api/drafts/:id/submit', async ({ c, params, body }) => {
  // 差分の語句は、サーバーが文単位で算出する（DBが、本文との整合を検査する）。分類・重さ・理由は、人が選んだ値のみ（既定値なし）
  const cur = await one(c, `select v.origin, b.body from reply_drafts d join reply_versions v on v.id = d.current_version_id join content_blobs b on b.id = v.body_blob where d.id = $1`, [params.id]);
  let removed = [], added = [];
  if (cur && cur.origin === 'edit') {
    const base = await one(c, `select b.body from reply_versions v join content_blobs b on b.id = v.body_blob where v.draft_id = $1 and v.origin = 'candidate' order by v.version_no desc limit 1`, [params.id]);
    ({ removed, added } = diffSentences(base.body, cur.body));
  }
  return (await one(c, 'select rpc_submit_reply($1, $2, $3, $4, $5, $6) as v', [params.id, body.categories || null, body.severity || null, body.reason || null, removed, added])).v;
});
route('GET', '/api/drafts/:id/machine-hint', async ({ c, params }) => {   // 機械の示唆（差分の量と、下限の重さ。事前選択はしない）
  const cur = await one(c, `select v.origin, b.body from reply_drafts d join reply_versions v on v.id = d.current_version_id join content_blobs b on b.id = v.body_blob where d.id = $1`, [params.id]);
  const base = await one(c, `select b.body from reply_versions v join content_blobs b on b.id = v.body_blob where v.draft_id = $1 and v.origin = 'candidate' order by v.version_no desc limit 1`, [params.id]);
  if (!cur || !base) return { edited: false };
  const ratio = diffRatio(base.body, cur.body);   // DBの _m1_diff_ratio と同じ算出（DBが、提出時に、改めて算出して記録する）
  const d = diffSentences(base.body, cur.body);
  return { edited: cur.origin === 'edit', ratio, min_severity: ratio == null ? null : ratio >= 0.5 ? 'major' : ratio >= 0.15 ? 'moderate' : 'minor', removed: d.removed, added: d.added };
});
route('POST', '/api/drafts/:id/approve', async ({ c, params, body }) => (await one(c, 'select rpc_approve_reply($1, $2, $3, $4, $5) as v', [params.id, body.version_id, body.fingerprint, body.stars || null, JSON.stringify(body.aspects || {})])).v);
route('POST', '/api/drafts/:id/reject', async ({ c, params, body }) => {   // 差し戻し：理由と分類（1つ以上）が必須。学習の入力になる
  const cats = Array.isArray(body.categories) ? body.categories.filter(x => /^EC-[1-9]$/.test(x)) : [];
  if (!cats.length) throw httpErr(400, '差し戻しの分類を、1つ以上選んでください');
  await one(c, 'select rpc_reject_reply($1, $2, $3)', [params.id, body.reason, cats]); return {};
});
route('POST', '/api/drafts/:id/post', async ({ c, params, body }) => (await one(c, 'select rpc_record_post($1, $2) as v', [params.id, body.text])).v);
// 投稿後にGoogleで直した内容（承認文→投稿内容の差分）。差分の語句は、サーバーが文単位で算出し、DBが、承認文・投稿内容との整合を検査する。学習の根拠になる
route('POST', '/api/drafts/:id/post-diff', async ({ c, params, body }) => {
  const cur = await one(c, `select b.body from reply_drafts d join reply_versions v on v.id = d.current_version_id join content_blobs b on b.id = v.body_blob where d.id = $1`, [params.id]);
  if (!cur) throw httpErr(404, '返信案が見つかりません');
  const text = String(body.text || '').trim(); if (!text) throw httpErr(400, '実際に投稿した文を貼り付けてください');
  const { removed, added } = diffSentences(cur.body, text);
  if (!removed.length && !added.length) throw httpErr(400, '承認した文との違いが見つかりません（同じ文です）');
  return (await one(c, 'select rpc_record_post_diff($1, $2, $3, $4) as v', [params.id, text, removed, added])).v;
});

// ---------- 店舗情報 ----------
route('GET', '/api/stores/:id/info', async ({ c, params }) => ({
  profile: await one(c, 'select tone, signoff, ng_words, keywords, updated_at from store_profiles where store_id = $1', [params.id]),
  facts: await q(c, 'select f.id, f.kind, f.content, f.status from store_facts f where f.store_id = $1 and not exists (select 1 from store_facts n where n.supersedes = f.id) and not (f.supersedes is not null and f.status = \'forbidden\') order by f.created_at', [params.id]),
}));
// ---------- 管理（統括管理者のみ。顧客・店舗の登録。DBの admin_* RPC が、能力 manage_staff を検査する。サーバーでも役割を確認する） ----------
const needAdmin = (me) => { if (me.role !== 'admin') throw httpErr(403, 'この操作は、統括管理者のみです'); };
route('GET', '/api/admin/overview', async ({ c, me }) => {
  needAdmin(me);
  const clients = await q(c, 'select id, name from clients order by name');
  const stores = await q(c, 'select id, client_id, name from stores order by name');
  return { clients: clients.map(x => ({ ...x, stores: stores.filter(s => s.client_id === x.id) })) };
});
route('POST', '/api/admin/clients', async ({ c, me, body }) => {
  needAdmin(me); const name = String(body.name || '').trim();
  if (!name || name.length > 100) throw httpErr(400, '顧客名を、1〜100文字で入力してください');
  return { id: (await one(c, 'select admin_create_client($1) as v', [name])).v };
});
route('POST', '/api/admin/stores', async ({ c, me, body }) => {
  needAdmin(me); const name = String(body.name || '').trim();
  if (!/^[0-9a-f-]{36}$/.test(body.client_id || '')) throw httpErr(400, '顧客を選んでください');
  if (!name || name.length > 100) throw httpErr(400, '店舗名を、1〜100文字で入力してください');
  return { id: (await one(c, 'select admin_create_store($1, $2) as v', [body.client_id, name])).v };
});
route('GET', '/api/admin/access', async ({ c, me }) => { needAdmin(me); return (await one(c, 'select rpc_list_access() as v')).v; });
route('GET', '/api/admin/access/events', async ({ c, me }) => { needAdmin(me); return (await one(c, 'select rpc_access_events(200) as v')).v; });
route('POST', '/api/admin/access/urls', async ({ c, me, body }) => {
  needAdmin(me);
  if (!/^[0-9a-f-]{36}$/.test(body.store_id || '')) throw httpErr(400, '店舗を選んでください');
  const token = crypto.randomBytes(32).toString('base64url');   // 256ビット。DBには、ハッシュだけを保存する
  const id = (await one(c, 'select rpc_issue_store_url($1, $2, $3, $4, $5) as v', [body.store_id, sha256(token), Number(body.days) || 90, String(body.label || ''), String(body.reason || '')])).v;
  return { id, path: '/s/' + token };   // 文字列は、この応答でだけ返す（再表示できない）
});
route('POST', '/api/admin/access/urls/:id/revoke', async ({ c, me, params, body }) => { needAdmin(me); await one(c, 'select rpc_revoke_store_url($1, $2)', [params.id, String(body.reason || '')]); return {}; });
route('POST', '/api/admin/access/codes', async ({ c, me, body }) => {
  needAdmin(me);
  if (!/^[0-9a-f-]{36}$/.test(body.staff_id || '')) throw httpErr(400, '担当者を選んでください');
  for (let i = 0; i < 50; i++) {   // コードの空間が小さいため、他の担当者と重複したら、作り直す（重複は、DBの一意制約で検出）
    const code = newCode();
    try { await one(c, 'savepoint sp'); await one(c, 'select rpc_issue_staff_code($1, $2, $3, $4) as v', [body.staff_id, codeHmac(code), Number(body.days) || 180, String(body.reason || '')]); await one(c, 'release savepoint sp'); return { code }; }
    catch (e) { if (e.code !== '23505') throw e; await one(c, 'rollback to savepoint sp'); }
  }
  throw httpErr(500, 'コードを作れませんでした。もう一度お試しください');   // この応答でだけ返す（再表示できない）
});
route('POST', '/api/admin/access/codes/revoke', async ({ c, me, body }) => {
  needAdmin(me);
  if (!/^[0-9a-f-]{36}$/.test(body.staff_id || '')) throw httpErr(400, '担当者を選んでください');
  await one(c, 'select rpc_revoke_staff_code($1, $2)', [body.staff_id, String(body.reason || '')]); return {};
});
route('POST', '/api/stores/:id/profile', async ({ c, params, body }) => { await one(c, 'select rpc_upsert_store_profile($1, $2, $3, $4)', [params.id, body.tone, body.signoff, (body.ng_words || []).filter(Boolean)]); return {}; });
route('POST', '/api/stores/:id/keywords', async ({ c, params, body }) => {   // 店舗のキーワード（全体を置き換える。10個・各30字まで。DBが検査する）
  const kws = (body.keywords && typeof body.keywords === 'object' && !Array.isArray(body.keywords)) ? body.keywords : null;   // {分類: [語, ...]}（分類は、DBが検査する）
  if (!kws) throw httpErr(400, 'キーワードは、分類ごとに指定してください');
  await one(c, 'select rpc_set_store_keywords($1, $2::jsonb)', [params.id, JSON.stringify(kws)]); return {};
});
route('POST', '/api/facts/:id/update', async ({ c, params, body }) => { await one(c, 'select rpc_update_store_fact($1, $2, $3)', [params.id, body.kind, body.content]); return {}; });   // 店舗情報の修正（履歴を残す）
route('POST', '/api/facts/:id/remove', async ({ c, params }) => { await one(c, 'select rpc_remove_store_fact($1)', [params.id]); return {}; });   // 店舗情報の削除（使用禁止にする。履歴は残る）
route('POST', '/api/stores/:id/facts', async ({ c, params, body }) => (await one(c, 'select rpc_add_store_fact($1, $2, $3, $4) as v', [params.id, body.kind, body.content, body.status || 'confirmed'])).v);

// ---------- 学習 ----------
route('GET', '/api/learning', async ({ c, url }) => {
  const store = url.searchParams.get('store');
  const items = await q(c, `select li.id, li.store_id, st.name as store_name, li.kind, li.content, li.status, li.origin, li.note, li.proposed_by = $2 as proposed_by_me, li.reviewed_by = $2 as reviewed_by_me, li.proposer_role, li.created_at,
      (select count(distinct x.d)::int from (select ec.draft_id as d from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id where e.item_id = li.id union select pd.draft_id from learning_item_post_evidence pe join post_diffs pd on pd.id = pe.post_diff_id where pe.item_id = li.id) x) as evidence_drafts,
      ((select count(*)::int from learning_item_evidence e where e.item_id = li.id) + (select count(*)::int from learning_item_post_evidence pe where pe.item_id = li.id)) as evidence,
      (select count(*)::int from learning_item_post_evidence pe where pe.item_id = li.id) as post_evidence,
      (select coalesce(array_agg(z.r), '{}') from (select distinct ec.reason as r from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id where e.item_id = li.id limit 5) z) as reasons,
      (select coalesce(array_agg(z.r), '{}') from (select distinct rr.reason as r from learning_item_evidence e join edit_classifications ec on ec.id = e.edit_id join reply_versions ev on ev.id = ec.version_id join reject_records rr on rr.draft_id = ec.draft_id join reply_versions rv on rv.id = rr.version_id where e.item_id = li.id and ev.version_no > rv.version_no limit 5) z) as reject_reasons,
      (select count(*)::int from generation_references g where g.learning_item_id = li.id) as used_count
    from learning_items li join stores st on st.id = li.store_id where ($1::uuid is null or li.store_id = $1) order by (li.status = 'active') desc, li.created_at desc limit 200`, [store && /^[0-9a-f-]{36}$/.test(store) ? store : null, (await one(c, 'select auth.uid() as u')).u]);
  const involved = new Set((await one(c, 'select rpc_items_involved_me($1) as v', [items.map(i => i.id)])).v);
  const qlInfo = (await one(c, 'select rpc_items_ql_info($1) as v', [items.map(i => i.id)])).v || {};   // 統括管理者の確認・承認の条件（DBの拒否条件と同じ関数）
  for (const i of items) { i.involves_ql = !!qlInfo[i.id]?.involves_ql; i.reviewer_role = qlInfo[i.id]?.reviewer_role || null; }
  for (const i of items) i.involved_me = involved.has(i.id);   // 提案者・根拠の修正に関与した人は、確認・承認できない（DBと同じ判定）
  const events = await q(c, `select item_id, from_status, to_status, source, note, at from learning_item_events order by id desc limit 300`);
  const cases = await q(c, `select sc.id, sc.store_id, st.name as store_name, sc.status, sc.tags, b.body as closing from store_cases sc join stores st on st.id = sc.store_id join content_blobs b on b.id = sc.closing_blob where ($1::uuid is null or sc.store_id = $1) order by sc.created_at desc`, [store && /^[0-9a-f-]{36}$/.test(store) ? store : null]);
  // 修正の傾向（修正の記録：分類・重さ。店舗ごと）。「よく直される点」の表示用
  const sid = store && /^[0-9a-f-]{36}$/.test(store) ? store : null;
  const catRows = await q(c, 'select cat, count(*)::int as n from edit_classifications ec, unnest(ec.categories) cat where ($1::uuid is null or ec.store_id = $1) group by cat order by n desc', [sid]);
  const sevRows = await q(c, 'select severity, count(*)::int as n from edit_classifications ec where ($1::uuid is null or ec.store_id = $1) group by severity', [sid]);
  const totals = await one(c, 'select (select count(*)::int from edit_classifications where ($1::uuid is null or store_id = $1)) as edits, (select count(*)::int from post_diffs where ($1::uuid is null or store_id = $1)) as post_diffs', [sid]);
  const rejCat = await q(c, 'select cat, count(*)::int as n from reject_records rr, unnest(rr.categories) cat where ($1::uuid is null or rr.store_id = $1) group by cat order by n desc', [sid]);
  const rejTotal = (await one(c, 'select count(*)::int as n from reject_records where ($1::uuid is null or store_id = $1)', [sid])).n;
  return { items, events, cases, stats: { edits: totals.edits, post_diffs: totals.post_diffs, categories: catRows, severities: sevRows, rejects: rejTotal, reject_categories: rejCat } };
});
route('POST', '/api/learning/propose-from-edits', async ({ c, body }) => (await one(c, 'select rpc_propose_learning_from_edits($1) as v', [body.store_id])).v);
route('POST', '/api/learning/propose', async ({ c, body }) => ({ id: (await one(c, 'select rpc_propose_learning($1, $2, $3, $4) as v', [body.store_id, body.kind, body.content, body.note || null])).v }));
route('POST', '/api/learning/:id/review', async ({ c, params, body }) => { await one(c, 'select rpc_review_learning($1, $2, $3)', [params.id, body.decision, body.note || null]); return {}; });
route('POST', '/api/learning/:id/approve', async ({ c, params, body }) => { await one(c, 'select rpc_approve_learning($1, $2)', [params.id, body.note || null]); return {}; });
route('POST', '/api/learning/:id/retire', async ({ c, params, body }) => { await one(c, 'select rpc_retire_learning($1, $2)', [params.id, body.note || null]); return {}; });
route('POST', '/api/cases/:id/status', async ({ c, params, body }) => { await one(c, 'select rpc_set_case_status($1, $2)', [params.id, body.status]); return {}; });


// ---------- HTTP ----------
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml' };
const SEC_HEADERS = {
  'Content-Security-Policy': "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; font-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'",
  'X-Frame-Options': 'DENY', 'Cross-Origin-Opener-Policy': 'same-origin', 'Cross-Origin-Resource-Policy': 'same-origin', 'Permissions-Policy': 'camera=(), microphone=(), geolocation=(), payment=()',
  ...(PROD ? { 'Strict-Transport-Security': 'max-age=31536000' } : {}),
};
function send(res, status, data, headers = {}) {
  const body = typeof data === 'string' || Buffer.isBuffer(data) ? data : JSON.stringify(data);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer', ...SEC_HEADERS, ...headers });
  res.end(body);
}
async function readBody(req) {
  const chunks = []; let n = 0;
  for await (const ch of req) { n += ch.length; if (n > 200000) throw httpErr(413, '送信が大きすぎます'); chunks.push(ch); }
  return chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {};
}
function dbMessage(e) {
  // DBの拒否理由を、そのまま画面に示す（個人情報は含まない）。内部エラーは、概要のみ
  if (e.status) return e.message;
  if (e.code === '40001' || e.code === '40P01') return '同時に操作されたため、処理が取り消されました。画面を更新して、状態を確認してから、やり直してください（' + (e.code === '40P01' ? 'デッドロック' : e.message.slice(0, 120)) + '）';
  if (e.code && /^(42501|23514|22023|P0002|22P02|54000|23505|23503|25001)$/.test(e.code)) return e.message;
  return '処理に失敗しました（' + (e.code || 'error') + '）';
}
const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${HOST}`);
  try {
    // DNSリバインディング・外部サイトからの操作の防止：Host と Origin を検査する（このサーバーは、127.0.0.1／localhost からの利用のみ）
    const okHost = new Set(PROD ? [PUBLIC_HOST] : [`127.0.0.1:${PORT}`, `localhost:${PORT}`, ...(PUBLIC_HOST ? [PUBLIC_HOST] : [])]);
    if (!okHost.has(req.headers.host || '')) throw httpErr(403, '許可されていないホストです');
    if (req.method === 'POST' && req.headers.origin && !okHost.has(new URL(req.headers.origin).host)) throw httpErr(403, '許可されていない送信元です');
    // 通常利用：店舗専用URL。文字列を検証し、Cookieに交換して、文字列のないURLへ移す（URLだけでは、データは返さない）
    const tm = /^\/s\/([A-Za-z0-9_-]{43})$/.exec(url.pathname);
    if (tm) {
      const r = await one(pool, 'select * from m1_resolve_url($1)', [sha256(tm[1])]);
      if (!r) { await one(pool, "select m1_record_access(null, null, 'url_rejected')"); return send(res, 404, '<!doctype html><meta charset="utf-8"><title>使えません</title><p>このURLは、使えません。管理者に連絡してください。</p>', { 'Content-Type': 'text/html; charset=utf-8' }); }
      const pid = crypto.randomBytes(24).toString('base64url'); pending.set(pid, { hash: sha256(tm[1]), exp: Date.now() + PEND_MS });
      await one(pool, "select m1_record_access($1, null, 'url_ok')", [r.url_id]);
      return send(res, 302, '', { Location: '/s/', 'Set-Cookie': `m1p=${pid}; HttpOnly; SameSite=Strict${SEC}; Path=/; Max-Age=${PEND_MS / 1000}` });
    }
    if (url.pathname === '/healthz' && req.method === 'GET') { await one(pool, 'select 1'); return send(res, 200, { ok: true }); }   // 稼働の確認（認証なし。DBへの接続のみ確認。内部の情報は、返さない）
    if (url.pathname === '/oauth/google/callback' && req.method === 'GET') return send(res, 200, fs.readFileSync(path.join(WEB, 'oauth_callback.html')), { 'Content-Type': MIME['.html'] });   // Googleからの戻り先（認可コードは、ページが、アドレスから外して送る）
    if (url.pathname === '/s/' || url.pathname === '/s' || url.pathname === '/admin') return send(res, 200, fs.readFileSync(path.join(WEB, 'index.html')), { 'Content-Type': MIME['.html'] });
    if (!url.pathname.startsWith('/api/')) {   // 静的ファイル（web/ のみ）
      const rel = url.pathname === '/' ? 'index.html' : url.pathname.slice(1);
      const file = path.normalize(path.join(WEB, rel));
      if (!file.startsWith(WEB) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) return send(res, 404, 'not found', { 'Content-Type': 'text/plain' });
      return send(res, 200, fs.readFileSync(file), { 'Content-Type': MIME[path.extname(file)] || 'application/octet-stream' });
    }
    if (req.method === 'POST' && req.headers['x-m1'] !== '1') throw httpErr(403, '不正なリクエストです');
    if (url.pathname === '/api/dev-state' && req.method === 'GET') return send(res, 200, DEV_NOAUTH ? { noauth: true, accounts: DEV_ACCOUNTS } : { noauth: false });
    if (url.pathname === '/api/dev-login' && req.method === 'POST') {   // 開発用（M1_DEV_NOAUTH=1 のときだけ）：パスワードなしのログイン
      if (!DEV_NOAUTH) throw httpErr(404, 'not found');
      const b = await readBody(req); if (!DEV_ACCOUNTS.includes(b.login)) throw httpErr(403, 'このアカウントは、パスワードなしでは、ログインできません');
      const r = await one(pool, 'select * from m1_login_lookup($1)', [b.login]); if (!r || !r.active) throw httpErr(401, 'アカウントがありません');
      const tok = await newSession(r.staff_id);
      return send(res, 200, { ok: true }, { 'Set-Cookie': `m1sid=${tok}; HttpOnly; SameSite=Strict${SEC}; Path=/; Max-Age=${SESSION_MS / 1000}` });
    }
    if (url.pathname === '/api/login' && req.method === 'POST') {
      const b = await readBody(req); const sid = await login(b.login, b.password, clientIp(req)); const tok = await newSession(sid);
      return send(res, 200, { ok: true }, { 'Set-Cookie': `m1sid=${tok}; HttpOnly; SameSite=Strict${SEC}; Path=/; Max-Age=${SESSION_MS / 1000}` });
    }
    if (url.pathname === '/api/logout' && req.method === 'POST') {
      const s = await getSession(req); if (s) { await pool.query('select m1_session_delete($1)', [sha256(s.token)]); if (s.kind === 'code') await one(pool, "select m1_record_access($1, $2, 'logout')", [s.scope.url_id, s.staffId]); }
      return send(res, 200, { ok: true }, { 'Set-Cookie': `m1sid=; HttpOnly; SameSite=Strict${SEC}; Path=/; Max-Age=0` });
    }
    // 通常利用：URLの状態の確認と、担当者コードの入力
    if (url.pathname === '/api/code-state' && req.method === 'GET') {
      const p = pending.get(cookieOf(req, 'm1p') || ''); const r = p && p.exp > Date.now() ? await one(pool, 'select * from m1_resolve_url($1)', [p.hash]) : null;
      return send(res, 200, { pending: !!r });
    }
    if (url.pathname === '/api/code-entry' && req.method === 'POST') {
      if (PROD && ipBlocked(clientIp(req))) throw httpErr(429, '試行回数が多すぎます。しばらくしてからお試しください');   // 公開（本番）のみ。ローカルは、従来どおり、制限なし（既存の設計：担当者コードは、回数の制限で、ロックしない）
      const pid = cookieOf(req, 'm1p') || ''; const p = pending.get(pid);
      const u = p && p.exp > Date.now() ? await one(pool, 'select * from m1_resolve_url($1)', [p.hash]) : null;
      if (!u) throw httpErr(401, 'このURLは、使えません。管理者に連絡してください');
      const b = await readBody(req); const code = normCode(b.code);
      const k = CODE_RE.test(code) ? await one(pool, 'select * from m1_resolve_code($1)', [codeHmac(code)]) : null;
      if (!k) crypto.scryptSync('x', Buffer.alloc(16), 32);   // 時間をそろえる
      const inScope = k ? (await one(pool, 'select m1_staff_in_client($1, $2) as v', [k.staff_id, u.client_id])).v : false;
      if (!k || !inScope) { if (PROD) ipFail(clientIp(req)); await one(pool, 'select m1_record_access($1, $2, $3)', [u.url_id, k ? k.staff_id : null, k ? 'scope_rejected' : 'code_fail']); throw httpErr(401, 'コードが正しくないか、使えません'); }
      await one(pool, "select m1_record_access($1, $2, 'code_ok')", [u.url_id, k.staff_id]);
      const tok = await newSession(k.staff_id, { kind: 'code', code_id: k.code_id, scope: { url_id: u.url_id, client_id: u.client_id, store_id: u.store_id, store_name: u.store_name } }, CODE_SESSION_MS);
      return send(res, 200, { ok: true }, { 'Set-Cookie': `m1sid=${tok}; HttpOnly; SameSite=Strict${SEC}; Path=/; Max-Age=${CODE_SESSION_MS / 1000}` });
    }
    const s = await getSession(req); if (!s) throw httpErr(401, 'ログインしてください');
    if (s.kind === 'code') {   // 毎回の要求で、URL・コード・担当者の有効性を確認する（失効・期限切れ・無効化は、すぐ効く）
      const ok = (await one(pool, 'select m1_session_valid($1, $2, $3) as v', [s.scope.url_id, s.code_id, s.staffId])).v;
      if (!ok) { await pool.query('select m1_session_delete($1)', [sha256(s.token)]); await one(pool, "select m1_record_access($1, $2, 'session_revoked')", [s.scope.url_id, s.staffId]); throw httpErr(401, 'この端末の利用は終了しました。URLと担当者コードを確認してください'); }
    }
    if (url.pathname === '/api/account/password' && req.method === 'POST') {   // パスワードの変更（ログインした職員。担当者コードでは、不可）
      if (s.kind === 'code') throw httpErr(403, 'この操作は、ログインした職員のみです');
      const b = await readBody(req); const cur = String(b.current || ''), next = String(b.next || '');
      const pwKey = 'pw:' + s.staffId, now = Date.now(), pf = (fails.get(pwKey) || []).filter(t => now - t < 600000);
      if (pf.length >= 5) throw httpErr(429, '試行回数が多すぎます。しばらくしてからお試しください');
      const lg = await one(pool, 'select * from m1_login_by_staff($1)', [s.staffId]);
      let ok = false; if (lg) { const h = crypto.scryptSync(cur, Buffer.from(lg.salt, 'hex'), 32); ok = crypto.timingSafeEqual(h, Buffer.from(lg.hash, 'hex')); } else crypto.scryptSync('x', Buffer.alloc(16), 32);
      if (!ok) { pf.push(now); fails.set(pwKey, pf); throw httpErr(401, '現在のパスワードが違います'); }
      const bad = passwordProblem(next, lg.login_name, cur); if (bad) throw httpErr(400, bad);
      const salt = crypto.randomBytes(16), hash = crypto.scryptSync(next, salt, 32);
      await one(pool, 'select m1_set_password($1, $2, $3)', [s.staffId, salt.toString('hex'), hash.toString('hex')]);
      fails.delete(pwKey);
      await pool.query('select m1_session_delete_staff($1, $2)', [s.staffId, sha256(s.token)]);   // 他の端末のログインは、すべて、無効にする
      return send(res, 200, { ok: true });
    }
    for (const r of routes) {
      if (r.method !== req.method) continue; const m = r.re.exec(url.pathname); if (!m) continue;
      const body = req.method === 'POST' ? await readBody(req) : {};
      if (s.kind === 'code' && !CODE_ALLOW.has(r.key)) throw httpErr(403, 'この操作は、ログインした担当者のみです');   // 通常利用で許可するAPIの一覧
      const out = await tx(s.staffId, async (c) => {
        const me = (await one(c, 'select rpc_my_context() as v')).v;
        if (s.kind === 'code') {
          if (me.role !== 'operator') throw httpErr(403, 'この操作は、できません');
          await checkScope(c, r, m.groups || {}, body, s.scope);
          if (r.key === 'GET /api/reviews') url.searchParams.set('store', s.scope.store_id);   // 一覧は、URLの店舗だけ
        }
        const res0 = await r.handler({ c, me, params: m.groups || {}, body, url });
        if (r.key === 'GET /api/me') return { ...res0, stores: s.kind === 'code' ? res0.stores.filter(x => x.id === s.scope.store_id) : res0.stores, access: s.kind === 'code' ? { mode: 'code', store_name: s.scope.store_name } : { mode: 'login' } };
        return res0;
      });
      return send(res, 200, out ?? {});
    }
    throw httpErr(404, 'not found');
  } catch (e) {
    const status = e.status || (e.code === '42501' ? 403 : e.code === 'P0002' ? 404 : (e.code === '40001' || e.code === '40P01') ? 409 : 400);
    if (!e.status && !/^(42501|23514|22023|P0002|40001|40P01)$/.test(e.code || '')) console.error('[m1]', e.code, e.message.slice(0, 200));
    send(res, status, { error: dbMessage(e) });
  }
});
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  server.listen(PORT, HOST, () => console.log(`M1（架空データ専用）: http://${HOST}:${PORT}/  DB=${DB.database}@${DB.host}:${DB.port}  AI=${AI.name === 'local-stub' ? 'ローカルの雛形（外部には、接続しない）' : 'Gemini（分析・方針=' + AI.models.analyze + ' 生成=' + AI.models.generate + '）'}  分析=${ANALYZER_VERSION} 生成=${GENERATOR_VERSION}`));
}
export { server, pool };
