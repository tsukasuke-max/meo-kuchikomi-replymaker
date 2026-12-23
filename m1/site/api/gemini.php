<?php
// Gemini への中継（口コミ返信サイト用）。ブラウザは、「処理の種類（task）」と「入力（input）」だけを送る。
//   AIへの指示・出力の形・モデル・出力の上限は、サーバー側（tasks.json）で固定する＝ブラウザから、任意の質問を、AIに送れない。
//   APIキーは、secrets.php（ブラウザに、出ない。リポジトリに、入れない）。入力の本文は、ログに残さない（件数・トークン数のみ）。
//   守り：①Basic認証（Webサーバー側）が、前提。ここでも、認証済みの利用者名を、確認する ②同じサイトからの要求のみ ③入力の長さ・回数の上限（利用者ごと・IPごと・1日の合計）④停止スイッチ（_data/DISABLED を作ると、止まる）
declare(strict_types=1);
require __DIR__ . '/_lib.php';
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');
date_default_timezone_set('Asia/Tokyo');

// 文字数（mbstring がない環境でも、動くように）
function charlen(string $s): int { return function_exists('mb_strlen') ? mb_strlen($s, 'UTF-8') : (int)preg_match_all('/./us', $s); }

function fail(int $status, string $code, string $message): void {
    http_response_code($status);
    echo json_encode(['error' => ['code' => $code, 'message' => $message]], JSON_UNESCAPED_UNICODE);
    exit;
}
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') fail(405, 'method_not_allowed', 'POSTのみ使えます');
$dataDir = __DIR__ . '/_data';
if (is_file($dataDir . '/DISABLED')) fail(503, 'quota_exceeded', '返信の作成は、いま、停止中です（管理者が、止めています）');

// 設定（秘密）
$cfgFile = __DIR__ . '/secrets.php';
$cfg = is_file($cfgFile) ? (require $cfgFile) : null;

// 同じサイトからの要求だけ（別のサイトのページから、呼ばせない）
$host = strtolower((string)($_SERVER['HTTP_HOST'] ?? ''));
foreach (['HTTP_ORIGIN', 'HTTP_REFERER'] as $h) {
    if (!empty($_SERVER[$h])) { $oh = strtolower((string)parse_url((string)$_SERVER[$h], PHP_URL_HOST)); $op = parse_url((string)$_SERVER[$h], PHP_URL_PORT); $o = $oh . ($op ? ':' . $op : ''); if ($o !== $host && $oh !== preg_replace('/:\d+$/', '', $host)) fail(403, 'forbidden', '許可されていない送信元です'); }
}
// 認証：サイト自身のログイン（Cookie）が、有効な利用者だけ。ない場合は、拒否（401）。Authorization ヘッダー・Basic認証の利用者名は、見ない
$auth = m1_require_user();   // サイト自身のログイン（Cookie）。Basic認証の利用者名は、見ない
$user = preg_replace('/[^A-Za-z0-9_.@-]/', '_', substr($auth['user'], 0, 60)) ?: 'anonymous';

// 設定（認証の後で、確認する：認証前に、設定の有無を、教えない）
if (!is_array($cfg) || empty($cfg['api_key']) || !is_string($cfg['api_key'])) fail(500, 'config', 'サーバーの設定（secrets.php）が、ありません。管理者に、連絡してください');
$apiKey = $cfg['api_key'];
$DAILY = (int)($cfg['daily_limit'] ?? 300);          // 1日の、Gemini呼び出しの、合計の上限（返信1回の作成＝3回前後）
$PER_USER = (int)($cfg['per_user_10min'] ?? 60);     // 利用者ごと、10分あたり
$PER_IP = (int)($cfg['per_ip_10min'] ?? 60);         // IPごと、10分あたり
$MAX_INPUT = (int)($cfg['max_input_chars'] ?? 9000);

// 入力
$raw = file_get_contents('php://input', false, null, 0, 60001);
if ($raw === false || strlen($raw) > 60000) fail(413, 'too_large', '送信が大きすぎます');
$req = json_decode($raw, true);
$tasksFile = __DIR__ . '/tasks.json';
$spec = json_decode((string)@file_get_contents($tasksFile));          // 連想配列にしない（空のオブジェクト {} を、保つ）
if (!is_array($req) || !isset($spec->tasks)) fail(400, 'bad_request', 'リクエストが、不正です');
$task = $req['task'] ?? '';
if (!is_string($task) || !isset($spec->tasks->$task)) fail(400, 'bad_request', '処理の種類が、不正です');
$input = $req['input'] ?? '';
$storeMeta = is_array($req['store'] ?? null) ? $req['store'] : [];   // 操作ログ用：どの店舗の返信か（画面が、送る。本文は、含まない）
$storeName = m1_clean_text((string)($storeMeta['name'] ?? ''), 100); $storeId = m1_clean_text((string)($storeMeta['id'] ?? ''), 40);
if (!is_string($input) || $input === '' || charlen($input) > $MAX_INPUT) fail(400, 'bad_request', '入力が、空か、長すぎます');
$t = $spec->tasks->$task;

// 回数の上限（ファイルで、数える。排他ロック）
if (!is_dir($dataDir)) @mkdir($dataDir, 0700, true);
$rateFile = $dataDir . '/rate.json';
$fp = @fopen($rateFile, 'c+');
if (!$fp) fail(500, 'config', 'サーバーの書き込み設定（_data）が、不正です');
flock($fp, LOCK_EX);
$st = json_decode((string)stream_get_contents($fp), true); if (!is_array($st)) $st = [];
$today = date('Y-m-d'); $now = time();
if (($st['day'] ?? '') !== $today) $st = ['day' => $today, 'total' => 0, 'users' => [], 'ips' => []];
$ip = (string)($_SERVER['REMOTE_ADDR'] ?? '');
$prune = function (array $a) use ($now): array { return array_values(array_filter($a, fn($x) => $now - (int)$x < 600)); };
$uh = $prune($st['users'][$user] ?? []); $ih = $prune($st['ips'][$ip] ?? []);
$denied = null;
if ((int)$st['total'] >= $DAILY) $denied = '本日の、返信の作成の上限に達しました。明日、あらためて、お使いください';
elseif (count($uh) >= $PER_USER || count($ih) >= $PER_IP) $denied = '短時間に、多く使われました。10分ほど、待ってから、お使いください';
if ($denied === null) { $st['total'] = (int)$st['total'] + 1; $uh[] = $now; $ih[] = $now; }
$st['users'][$user] = $uh; $st['ips'][$ip] = $ih;
foreach (['users', 'ips'] as $k) { foreach ($st[$k] as $name => $a) { if (!$prune($a)) unset($st[$k][$name]); } }
ftruncate($fp, 0); rewind($fp); fwrite($fp, json_encode($st)); fflush($fp); flock($fp, LOCK_UN); fclose($fp);
if ($denied !== null) fail(429, 'quota_exceeded', $denied);   // quota_exceeded：画面側は、再試行しない

// Gemini の呼び出し（指示・形・モデルは、サーバー側の固定値）
$body = new stdClass();
$body->model = $t->model; $body->input = $input; $body->store = false;
$gc = new stdClass(); $gc->max_output_tokens = (int)$t->max_output_tokens; if (!empty($t->thinking_level)) $gc->thinking_level = $t->thinking_level;
$body->generation_config = $gc;
$body->system_instruction = $t->system;
$rf = new stdClass(); $rf->type = 'text'; $rf->mime_type = 'application/json'; $rf->schema = $t->schema; $body->response_format = $rf;
$ch = curl_init(rtrim((string)$spec->base_url, '/') . '/interactions');
curl_setopt_array($ch, [
    CURLOPT_POST => true, CURLOPT_RETURNTRANSFER => true, CURLOPT_CONNECTTIMEOUT => 10, CURLOPT_TIMEOUT => 45,
    CURLOPT_HTTPHEADER => ['Content-Type: application/json', 'x-goog-api-key: ' . $apiKey],
    CURLOPT_POSTFIELDS => json_encode($body, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
]);
if (!empty($cfg['base_url_override']) && is_string($cfg['base_url_override'])) curl_setopt($ch, CURLOPT_URL, rtrim($cfg['base_url_override'], '/') . '/interactions');   // 試験用（本番では、使わない）
$resp = curl_exec($ch); $status = (int)curl_getinfo($ch, CURLINFO_RESPONSE_CODE); $cerr = curl_errno($ch); $cmsg = curl_error($ch); curl_close($ch);
if ($resp === false || $cerr) {
    @file_put_contents($dataDir . '/error.log', date('c') . "\tcurl " . $cerr . "\t" . str_replace($apiKey, '[key]', $cmsg) . "\n", FILE_APPEND | LOCK_EX);   // 原因の切り分け用（入力・キーは、含めない）
    fail(502, 'network', 'Gemini に、接続できませんでした');
}
$resp = str_replace($apiKey, '[key]', (string)$resp);   // 万一、応答に、キーが含まれても、返さない

// 利用の記録（本文は、残さない）
$u = json_decode($resp, true)['usage'] ?? [];
@file_put_contents($dataDir . '/usage-' . date('Ym') . '.log', date('c') . "\t" . $user . "\t" . $task . "\t" . $status . "\t" . (int)($u['total_input_tokens'] ?? 0) . "\t" . (int)($u['total_output_tokens'] ?? 0) . "\n", FILE_APPEND | LOCK_EX);
// 操作ログ：返信の作成（生成が、成功したとき）。誰が・どの店舗の返信を、作ったか。作り直し（品質検査で、やり直し）は、印を付ける
if ($task === 'generate' && $status >= 200 && $status < 300) { $inj = json_decode($input, true); $exN = (is_array($inj) && is_array($inj['examples'] ?? null)) ? count($inj['examples']) : 0;   // 使ったお手本の件数（本文は、記録しない）
    m1_ops_log($user, 'reply_generate', ['store' => $storeName, 'store_id' => $storeId, 'retry' => strpos($input, 'previous_rejected_reasons') !== false, 'ex' => $exN]); }

http_response_code($status >= 200 && $status < 600 ? $status : 502);
echo $resp;
