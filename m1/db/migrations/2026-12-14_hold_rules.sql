-- 既存DB用：保留漏れ2例（症状・衛生の懸念／表示と実際の不一致）の規則データの追加。構造・権限・関数は変更しない。冪等。
insert into severe_rules(code, keyword) values
 ('safety_accident_hygiene','お腹を壊'),('safety_accident_hygiene','おなかを壊'),('safety_accident_hygiene','お腹をこわ'),('safety_accident_hygiene','おなかをこわ'),('safety_accident_hygiene','体調を崩'),('safety_accident_hygiene','体調が悪'),('safety_accident_hygiene','気分が悪'),('safety_accident_hygiene','吐き気'),('safety_accident_hygiene','嘔吐'),('safety_accident_hygiene','衛生面が心配'),('safety_accident_hygiene','衛生面に問題'),('safety_accident_hygiene','衛生面が気'),('safety_accident_hygiene','衛生的でな'),('safety_accident_hygiene','衛生管理が悪'),('safety_accident_hygiene','お腹壊'),('safety_accident_hygiene','おなか壊'),('safety_accident_hygiene','腹を壊'),('safety_accident_hygiene','お腹が痛'),('safety_accident_hygiene','おなかが痛'),('safety_accident_hygiene','お腹を下'),('safety_accident_hygiene','気持ち悪くな'),('safety_accident_hygiene','具合が悪'),('safety_accident_hygiene','吐いてしま'),('safety_accident_hygiene','衛生面が不安'),('safety_accident_hygiene','不潔'),('safety_accident_hygiene','衛生管理がずさん'),('safety_accident_hygiene','衛生管理が甘')
on conflict do nothing;
insert into fact_check_words(keyword) values ('書いてあったのに'),('書いてあるのに'),('書かれていたのに'),('記載と違'),('表示と違'),('情報と違'),('ホームページと違'),('サイトと違'),('閉まっていた'),('閉まっていました'),('閉まってました'),('やっていなかった'),('営業していなかった'),('開いていなかった'),('閉まってた'),('やってなかった'),('開いてなかった'),('営業していませんでした'),('営業してませんでした'),('HPと違'),('写真と違'),('載っていたのに')
on conflict do nothing;
-- 訂正（独立確認 M-3）：初版で追加した「衛生管理が」は、褒め言葉（「衛生管理がしっかり」）まで保留にするため、削除する（未リリースの、自分で追加した語のみ）
delete from severe_rules where code = 'safety_accident_hygiene' and keyword = '衛生管理が';
delete from fact_check_words where keyword = '閉まっていて';   -- 「閉まっていても」等の過剰な保留のため、追加しない
