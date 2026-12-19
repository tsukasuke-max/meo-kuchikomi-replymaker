<?php
// これは、見本です。secrets.php という名前で、コピーして、値を入れ、サーバーの api/ に置く（このフォルダの secrets.php は、Gitに入れない）。
// ブラウザから、直接、開かれても、何も表示されない（PHPとして、実行されるだけ）。.htaccess で、外からの読み取りも、拒否している。
return [
    'api_key' => 'ここに、Gemini の APIキー（有料枠）を入れる',
    'daily_limit' => 300,        // 1日の、Gemini呼び出しの合計の上限（返信1回の作成＝約3回）。費用の、上限の目安に、なる
    'per_user_10min' => 60,      // 利用者ごと、10分あたり
    'per_ip_10min' => 60,        // IPごと、10分あたり
    'max_input_chars' => 9000,   // 1回の入力の、最大文字数
    'require_user' => true,      // Basic認証の利用者名が、渡らないサーバーでは false（その場合は、Basic認証が、必須）
];
