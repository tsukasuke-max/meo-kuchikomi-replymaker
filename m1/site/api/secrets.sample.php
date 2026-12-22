<?php
// これは、見本です。secrets.php という名前で、コピーして、値を入れ、サーバーの api/ に置く（このフォルダの secrets.php は、Gitに入れない）。
// ブラウザから、直接、開かれても、何も表示されない（PHPとして、実行されるだけ）。.htaccess で、外からの読み取りも、拒否している。
return [
    'api_key' => 'ここに、Gemini の APIキー（有料枠）を入れる',
    'daily_limit' => 300,        // 1日の、Gemini呼び出しの合計の上限（返信1回の作成＝約3回）。費用の、上限の目安に、なる
    'per_user_10min' => 60,      // 利用者ごと、10分あたり
    'per_ip_10min' => 60,        // IPごと、10分あたり
    'max_input_chars' => 9000,   // 1回の入力の、最大文字数
    // ログイン（サイト自身の認証）。ユーザーは、scripts/site_users.mjs で、作る（パスワードは、ハッシュで、_data/users.json に、保存）
    // 'login_fail_per_user' => 8,   // 15分間に、このIDで、失敗できる回数（超えると、しばらく、ログイン不可）
    // 'login_fail_per_ip'   => 40,  // 15分間に、この接続元で、失敗できる回数
    // 'cookie_secure'       => true, // 既定：https のときは、Secure を、付ける（開発の localhost だけ、付けない）
];
