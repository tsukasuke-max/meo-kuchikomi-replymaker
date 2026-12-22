<?php
// 認証の共通部品（ログイン・セッション）。直接は、呼ばれない（.htaccess で、外から、読めない）。
//   ・ユーザー：_data/users.json（パスワードは、ハッシュ。手元のスクリプト scripts/site_users.mjs で、作る・変える）
//   ・ログイン状態：_data/sessions/<トークンのSHA-256>.json。ブラウザには、推測できない長いコード（Cookie：HttpOnly・Secure・SameSite）だけを、渡す。サーバーには、コードそのものは、残さない
//   ・有効期限：操作がなければ14日／使い続けても30日。パスワード変更・無効化で、その利用者の、それまでの、ログイン状態は、すべて、無効
declare(strict_types=1);

const M1_COOKIE = 'm1s';
const M1_SESSION_IDLE = 14 * 86400;
const M1_SESSION_MAX = 30 * 86400;
const M1_PW_MIN = 10;
const M1_PW_MAX = 200;
const M1_HASH_ITER = 600000;
// 存在しない利用者でも、同じ時間をかけて、照合する（利用者の有無を、時間で、推測されないため）
const M1_DUMMY_HASH = 'pbkdf2-sha256$600000$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';

function m1_cfg(): array {
    static $c = null;
    if ($c === null) { $f = __DIR__ . '/secrets.php'; $c = is_file($f) ? (require $f) : []; if (!is_array($c)) $c = []; }
    return $c;
}
function m1_data_dir(): string {
    $d = __DIR__ . '/_data';
    if (!is_dir($d)) @mkdir($d, 0700, true);
    return $d;
}
function m1_fail(int $status, string $code, string $message): void {
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    echo json_encode(['error' => ['code' => $code, 'message' => $message]], JSON_UNESCAPED_UNICODE);
    exit;
}
function m1_ip(): string { return (string)($_SERVER['REMOTE_ADDR'] ?? ''); }
function m1_is_local(): bool { $h = strtolower(explode(':', (string)($_SERVER['HTTP_HOST'] ?? ''))[0]); return $h === '127.0.0.1' || $h === 'localhost'; }

// ---- パスワード（PBKDF2-HMAC-SHA256。形式：pbkdf2-sha256$回数$ソルト(base64)$ハッシュ(base64)）----
function m1_hash_password(string $pw): string {
    $salt = random_bytes(16);
    $h = hash_pbkdf2('sha256', $pw, $salt, M1_HASH_ITER, 32, true);
    return 'pbkdf2-sha256$' . M1_HASH_ITER . '$' . base64_encode($salt) . '$' . base64_encode($h);
}
function m1_verify_password(string $pw, string $stored): bool {
    $p = explode('$', $stored);
    if (count($p) !== 4 || $p[0] !== 'pbkdf2-sha256') return false;
    $iter = (int)$p[1]; $salt = base64_decode($p[2], true); $hash = base64_decode($p[3], true);
    if ($iter < 100000 || $iter > 5000000 || $salt === false || $hash === false || $hash === '') return false;
    $calc = hash_pbkdf2('sha256', $pw, $salt, $iter, strlen($hash), true);
    return hash_equals($hash, $calc);
}

// ---- ユーザー ----
function m1_users_file(): string { return m1_data_dir() . '/users.json'; }
function m1_load_users(): array {
    $f = m1_users_file();
    $j = is_file($f) ? json_decode((string)@file_get_contents($f), true) : null;
    return (is_array($j) && is_array($j['users'] ?? null)) ? $j['users'] : [];
}
// ユーザーの更新（排他制御つき）。$fn は、現在の一覧を、受け取り、新しい一覧を、返す
function m1_update_users(callable $fn): bool {
    $f = m1_users_file(); $fp = @fopen($f, 'c+'); if (!$fp) return false;
    flock($fp, LOCK_EX);
    $cur = json_decode((string)stream_get_contents($fp), true);
    $users = (is_array($cur) && is_array($cur['users'] ?? null)) ? $cur['users'] : [];
    $new = $fn($users);
    ftruncate($fp, 0); rewind($fp); fwrite($fp, json_encode(['users' => $new], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_PRETTY_PRINT)); fflush($fp);
    flock($fp, LOCK_UN); fclose($fp); @chmod($f, 0600);
    return true;
}
function m1_valid_user_id(string $u): bool { return (bool)preg_match('/^[A-Za-z0-9_.@-]{1,60}$/', $u); }

// ---- ログイン状態（セッション）----
function m1_sessions_dir(): string {
    $d = m1_data_dir() . '/sessions';
    if (!is_dir($d)) @mkdir($d, 0700, true);
    return $d;
}
function m1_session_file(string $token): string { return m1_sessions_dir() . '/' . hash('sha256', $token) . '.json'; }
function m1_cookie_options(int $expires): array {
    $secure = array_key_exists('cookie_secure', m1_cfg()) ? (bool)m1_cfg()['cookie_secure'] : !m1_is_local();
    return ['expires' => $expires, 'path' => '/', 'secure' => $secure, 'httponly' => true, 'samesite' => 'Lax'];
}
function m1_session_create(string $user): void {
    $token = bin2hex(random_bytes(32));
    $now = time();
    @file_put_contents(m1_session_file($token), json_encode(['user' => $user, 'created' => $now, 'last' => $now], JSON_UNESCAPED_UNICODE), LOCK_EX);
    @chmod(m1_session_file($token), 0600);
    setcookie(M1_COOKIE, $token, m1_cookie_options($now + M1_SESSION_MAX));
    $_COOKIE[M1_COOKIE] = $token;
    // 期限切れの記録を、ときどき、片付ける
    if (random_int(1, 20) === 1) {
        foreach (glob(m1_sessions_dir() . '/*.json') ?: [] as $x) { if ($now - (int)@filemtime($x) > M1_SESSION_MAX + 86400) @unlink($x); }
    }
}
function m1_session_destroy(): void {
    $t = (string)($_COOKIE[M1_COOKIE] ?? '');
    if (preg_match('/^[a-f0-9]{64}$/', $t)) @unlink(m1_session_file($t));
    setcookie(M1_COOKIE, '', m1_cookie_options(time() - 86400));
    unset($_COOKIE[M1_COOKIE]);
}
// 有効なログイン状態の、利用者を返す。なければ null
function m1_session_current(): ?array {
    $t = (string)($_COOKIE[M1_COOKIE] ?? '');
    if (!preg_match('/^[a-f0-9]{64}$/', $t)) return null;
    $f = m1_session_file($t);
    $s = is_file($f) ? json_decode((string)@file_get_contents($f), true) : null;
    if (!is_array($s) || !isset($s['user'], $s['created'], $s['last'])) return null;
    $now = time();
    if ($now - (int)$s['created'] > M1_SESSION_MAX || $now - (int)$s['last'] > M1_SESSION_IDLE) { @unlink($f); return null; }
    $u = m1_load_users()[(string)$s['user']] ?? null;
    if (!is_array($u) || !empty($u['disabled']) || (int)$s['created'] < (int)($u['valid_after'] ?? 0)) return null;
    if ($now - (int)$s['last'] > 3600) { $s['last'] = $now; @file_put_contents($f, json_encode($s, JSON_UNESCAPED_UNICODE), LOCK_EX); }
    $ws = preg_replace('/[^A-Za-z0-9_.@-]/', '_', substr((string)($u['workspace'] ?? $s['user']), 0, 60)) ?: (string)$s['user'];
    return ['user' => (string)$s['user'], 'workspace' => $ws];
}
function m1_require_user(): array {
    $a = m1_session_current();
    if ($a === null) m1_fail(401, 'unauthorized', '認証が必要です（ログインしてください）');
    return $a;
}

// ---- ログインの試行制限（失敗が続くと、しばらく止める）----
function m1_rate(callable $fn) {   // ファイルを、排他で、開き、$fn(&$st) を、実行
    $fp = @fopen(m1_data_dir() . '/login-rate.json', 'c+'); if (!$fp) return null;
    flock($fp, LOCK_EX);
    $st = json_decode((string)stream_get_contents($fp), true); if (!is_array($st)) $st = ['u' => [], 'i' => []];
    $now = time(); foreach (['u', 'i'] as $k) { $st[$k] = is_array($st[$k] ?? null) ? $st[$k] : []; foreach ($st[$k] as $key => $a) { $a = array_values(array_filter((array)$a, fn($x) => $now - (int)$x < 900)); if ($a) $st[$k][$key] = $a; else unset($st[$k][$key]); } }
    $r = $fn($st, $now);
    ftruncate($fp, 0); rewind($fp); fwrite($fp, json_encode($st)); fflush($fp); flock($fp, LOCK_UN); fclose($fp);
    return $r;
}
function m1_rate_blocked(string $user): bool {
    $cfg = m1_cfg(); $lu = (int)($cfg['login_fail_per_user'] ?? 8); $li = (int)($cfg['login_fail_per_ip'] ?? 40);
    return (bool)m1_rate(function (&$st, $now) use ($user, $lu, $li) { return count($st['u'][$user] ?? []) >= $lu || count($st['i'][m1_ip()] ?? []) >= $li; });
}
function m1_rate_fail(string $user): void { m1_rate(function (&$st, $now) use ($user) { $st['u'][$user][] = $now; $st['i'][m1_ip()][] = $now; }); }
function m1_rate_clear(string $user): void { m1_rate(function (&$st, $now) use ($user) { unset($st['u'][$user]); }); }
function m1_auth_log(string $user, string $event): void {
    @file_put_contents(m1_data_dir() . '/auth.log', date('c') . "\t" . m1_ip() . "\t" . preg_replace('/[^A-Za-z0-9_.@-]/', '_', substr($user, 0, 60)) . "\t" . $event . "\n", FILE_APPEND | LOCK_EX);
}

// 同じサイトからの要求だけ（別のサイトからの、送信の防止）
function m1_check_origin(): void {
    $host = strtolower((string)($_SERVER['HTTP_HOST'] ?? ''));
    foreach (['HTTP_ORIGIN', 'HTTP_REFERER'] as $h) {
        if (!empty($_SERVER[$h])) {
            $oh = strtolower((string)parse_url((string)$_SERVER[$h], PHP_URL_HOST)); $op = parse_url((string)$_SERVER[$h], PHP_URL_PORT);
            $o = $oh . ($op ? ':' . $op : '');
            if ($o !== $host && $oh !== preg_replace('/:\d+$/', '', $host)) m1_fail(403, 'forbidden', '許可されていない送信元です');
        }
    }
}
