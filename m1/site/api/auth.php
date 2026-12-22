<?php
// ログイン・ログアウト・パスワードの変更。
//   GET  → ログイン中の利用者（{ ok, user }）。ログインしていなければ 401
//   POST { action: "login", user, password }              → ログイン（Cookie を、設定）。失敗は 401（利用者の有無は、分からない文言）。失敗が続くと 429
//   POST { action: "logout" }                              → ログアウト（サーバー側の、ログイン状態を、消す）
//   POST { action: "change_password", current, next }      → パスワードの変更（ほかの端末の、ログイン状態は、無効になる。この端末は、続く）
//   守り：POST は JSON＋X-M1 ヘッダー必須／同じサイトからのみ／失敗の回数制限（利用者ごと・接続元ごと）／失敗時は、少し待たせる／パスワードは、ハッシュ（PBKDF2）で、照合
declare(strict_types=1);
require __DIR__ . '/_lib.php';
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');
date_default_timezone_set('Asia/Tokyo');

$method = $_SERVER['REQUEST_METHOD'] ?? '';
if ($method !== 'GET' && $method !== 'POST') m1_fail(405, 'method_not_allowed', 'GET・POSTのみ使えます');
m1_check_origin();

if ($method === 'GET') {
    $a = m1_session_current();
    if ($a === null) m1_fail(401, 'unauthorized', 'ログインしていません');
    echo json_encode(['ok' => true, 'user' => $a['user']], JSON_UNESCAPED_UNICODE);
    exit;
}

if (stripos((string)($_SERVER['CONTENT_TYPE'] ?? ''), 'application/json') !== 0 || empty($_SERVER['HTTP_X_M1'])) m1_fail(400, 'bad_request', 'リクエストが、不正です');
$raw = file_get_contents('php://input', false, null, 0, 4000);
$req = json_decode((string)$raw, true);
if (!is_array($req)) m1_fail(400, 'bad_request', 'リクエストが、不正です');
$action = (string)($req['action'] ?? '');

if ($action === 'logout') {
    $a = m1_session_current();
    if ($a !== null) m1_auth_log($a['user'], 'logout');
    m1_session_destroy();
    echo json_encode(['ok' => true]);
    exit;
}

if ($action === 'login') {
    $user = is_string($req['user'] ?? null) ? trim($req['user']) : '';
    $pw = is_string($req['password'] ?? null) ? $req['password'] : '';
    $bad = 'IDまたはパスワードが、違います';
    if ($user === '' || $pw === '' || strlen($pw) > M1_PW_MAX || !m1_valid_user_id($user)) { usleep(300000); m1_fail(401, 'invalid_credentials', $bad); }
    if (m1_rate_blocked($user)) { m1_auth_log($user, 'blocked'); m1_fail(429, 'too_many_attempts', 'ログインの失敗が続いたため、しばらく（15分ほど）待ってから、もう一度、お試しください'); }
    $u = m1_load_users()[$user] ?? null;
    $ok = m1_verify_password($pw, is_array($u) && isset($u['hash']) ? (string)$u['hash'] : M1_DUMMY_HASH);   // 利用者が、いなくても、同じ時間をかける
    if (!is_array($u) || !$ok || !empty($u['disabled'])) {
        m1_rate_fail($user); m1_auth_log($user, !is_array($u) ? 'fail_unknown' : (!empty($u['disabled']) ? 'fail_disabled' : 'fail_password'));
        usleep(300000); m1_fail(401, 'invalid_credentials', $bad);
    }
    m1_rate_clear($user);
    m1_session_create($user);
    m1_auth_log($user, 'login');
    echo json_encode(['ok' => true, 'user' => $user], JSON_UNESCAPED_UNICODE);
    exit;
}

if ($action === 'change_password') {
    $a = m1_require_user();
    $cur = is_string($req['current'] ?? null) ? $req['current'] : ''; $next = is_string($req['next'] ?? null) ? $req['next'] : '';
    if (m1_rate_blocked($a['user'])) m1_fail(429, 'too_many_attempts', '失敗が続いたため、しばらく（15分ほど）待ってから、もう一度、お試しください');
    $u = m1_load_users()[$a['user']] ?? null;
    if (!is_array($u) || !m1_verify_password($cur, (string)($u['hash'] ?? ''))) { m1_rate_fail($a['user']); m1_auth_log($a['user'], 'fail_change_password'); usleep(300000); m1_fail(401, 'invalid_credentials', '現在のパスワードが、違います'); }
    if (mb_strlen($next) < M1_PW_MIN || strlen($next) > M1_PW_MAX) m1_fail(400, 'weak_password', '新しいパスワードは、' . M1_PW_MIN . '文字以上にしてください');
    if ($next === $cur) m1_fail(400, 'same_password', '新しいパスワードは、いまのパスワードと、違うものにしてください');
    if (strcasecmp($next, $a['user']) === 0) m1_fail(400, 'weak_password', 'IDと同じパスワードは、使えません');
    $hash = m1_hash_password($next); $uid = $a['user'];
    m1_update_users(function (array $users) use ($uid, $hash) { if (isset($users[$uid])) { $users[$uid]['hash'] = $hash; $users[$uid]['valid_after'] = time(); } return $users; });
    m1_rate_clear($uid);
    m1_session_destroy();
    m1_session_create($uid);
    m1_auth_log($uid, 'change_password');
    echo json_encode(['ok' => true]);
    exit;
}

m1_fail(400, 'bad_request', 'リクエストが、不正です');
