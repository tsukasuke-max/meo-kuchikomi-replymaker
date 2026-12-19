<?php
// 店舗設定・履歴の保存（端末間の同期）。データベースは、使わない：利用者ごとに、1つのJSONファイル（api/_data/state-<利用者名>.json）。
//   GET  → { rev, state }（保存がなければ、rev=0・state=null）
//   POST { base_rev, state } → 保存して { rev }。base_rev が、保存済みの rev と、違うとき（別の端末が、先に、保存した）は、409 と、最新の { rev, state } を返す（クライアントが、統合して、再送する）
//   守り：Basic認証（Apache）＋利用者名の確認／同じサイトからの要求のみ／POSTは、JSON＋X-M1ヘッダー必須（別のサイトからの、送信の防止）／サイズ・回数の上限／利用者ごとに、分離
declare(strict_types=1);
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');
date_default_timezone_set('Asia/Tokyo');

function fail(int $status, string $code, string $message): void {
    http_response_code($status);
    echo json_encode(['error' => ['code' => $code, 'message' => $message]], JSON_UNESCAPED_UNICODE);
    exit;
}
$method = $_SERVER['REQUEST_METHOD'] ?? '';
if ($method !== 'GET' && $method !== 'POST') fail(405, 'method_not_allowed', 'GET・POSTのみ使えます');

$cfgFile = __DIR__ . '/secrets.php';
$cfg = is_file($cfgFile) ? (require $cfgFile) : [];
if (!is_array($cfg)) $cfg = [];
$MAX_BYTES = (int)($cfg['state_max_bytes'] ?? 800000);   // 1人あたりの、保存の上限
$PER_USER = (int)($cfg['state_per_user_10min'] ?? 300);  // 10分あたりの、要求の上限（自動の更新の確認を含む）

// 同じサイトからの要求だけ
$host = strtolower((string)($_SERVER['HTTP_HOST'] ?? ''));
foreach (['HTTP_ORIGIN', 'HTTP_REFERER'] as $h) {
    if (!empty($_SERVER[$h])) { $oh = strtolower((string)parse_url((string)$_SERVER[$h], PHP_URL_HOST)); $op = parse_url((string)$_SERVER[$h], PHP_URL_PORT); $o = $oh . ($op ? ':' . $op : ''); if ($o !== $host && $oh !== preg_replace('/:\d+$/', '', $host)) fail(403, 'forbidden', '許可されていない送信元です'); }
}
// 認証済みの利用者（Apacheが、Basic認証に成功したときの利用者名）
$user = (string)($_SERVER['REMOTE_USER'] ?? $_SERVER['REDIRECT_REMOTE_USER'] ?? $_SERVER['PHP_AUTH_USER'] ?? '');
if (($cfg['require_user'] ?? true) && $user === '') fail(401, 'unauthorized', '認証が必要です');
$user = preg_replace('/[^A-Za-z0-9_.@-]/', '_', substr($user, 0, 60)) ?: 'anonymous';
if ($method === 'POST') {
    if (stripos((string)($_SERVER['CONTENT_TYPE'] ?? ''), 'application/json') !== 0 || empty($_SERVER['HTTP_X_M1'])) fail(400, 'bad_request', 'リクエストが、不正です');
}

$dataDir = __DIR__ . '/_data';
if (!is_dir($dataDir)) @mkdir($dataDir, 0700, true);
if (!is_dir($dataDir) || !is_writable($dataDir)) fail(500, 'config', 'サーバーの書き込み設定（_data）が、不正です');

// 回数の上限（簡易）
$rf = @fopen($dataDir . '/rate-state.json', 'c+');
if ($rf) {
    flock($rf, LOCK_EX); $rs = json_decode((string)stream_get_contents($rf), true); if (!is_array($rs)) $rs = [];
    $now = time(); $hist = array_values(array_filter($rs[$user] ?? [], fn($x) => $now - (int)$x < 600)); $over = count($hist) >= $PER_USER;
    if (!$over) $hist[] = $now; $rs[$user] = $hist;
    foreach ($rs as $k => $a) { if (!array_filter($a, fn($x) => $now - (int)$x < 600)) unset($rs[$k]); }
    ftruncate($rf, 0); rewind($rf); fwrite($rf, json_encode($rs)); fflush($rf); flock($rf, LOCK_UN); fclose($rf);
    if ($over) fail(429, 'quota_exceeded', '短時間に、多く、使われました。少し、待ってください');
}

$file = $dataDir . '/state-' . $user . '.json';
$fp = @fopen($file, 'c+');
if (!$fp) fail(500, 'config', 'サーバーの書き込み設定（_data）が、不正です');
flock($fp, LOCK_EX);
$cur = json_decode((string)stream_get_contents($fp));   // 連想配列にしない（空のオブジェクト {} を、そのまま、保つ）
$rev = (is_object($cur) && isset($cur->rev)) ? (int)$cur->rev : 0;
$state = (is_object($cur) && isset($cur->state)) ? $cur->state : null;

if ($method === 'GET') {
    flock($fp, LOCK_UN); fclose($fp);
    echo json_encode(['rev' => $rev, 'state' => $state], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

$raw = file_get_contents('php://input', false, null, 0, $MAX_BYTES + 1001);
if ($raw === false || strlen($raw) > $MAX_BYTES + 1000) { flock($fp, LOCK_UN); fclose($fp); fail(413, 'too_large', '保存するデータが、大きすぎます（履歴を、減らしてください）'); }
$req = json_decode($raw);
if (!is_object($req) || !isset($req->base_rev) || !is_object($req->state ?? null) || !is_array($req->state->stores ?? null) || !is_array($req->state->history ?? null)) { flock($fp, LOCK_UN); fclose($fp); fail(400, 'bad_request', 'データの形が、不正です'); }
if ((int)$req->base_rev !== $rev) {   // 別の端末が、先に、保存した：最新を、返す（クライアントが、統合して、再送する）
    flock($fp, LOCK_UN); fclose($fp);
    http_response_code(409);
    echo json_encode(['error' => ['code' => 'conflict', 'message' => '別の端末が、先に、保存しました'], 'rev' => $rev, 'state' => $state], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}
$new = ['rev' => $rev + 1, 'updated_at' => date('c'), 'state' => $req->state];
$json = json_encode($new, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
ftruncate($fp, 0); rewind($fp); fwrite($fp, $json); fflush($fp); flock($fp, LOCK_UN); fclose($fp);
echo json_encode(['rev' => $rev + 1], JSON_UNESCAPED_UNICODE);
