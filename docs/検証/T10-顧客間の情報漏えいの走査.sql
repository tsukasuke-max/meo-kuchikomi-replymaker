-- 検証10（v6.2の追加）：顧客間の情報漏えいの走査（client_id を持つ全ての表、子表、ビュー）。疑似定義による検証。架空データのみ
\pset format unaligned
\pset tuples_only on
select verify.leak_scan('顧客間の漏えい','顧客Aの品質責任者から、顧客Bの行が見えない（client_id を持つ全ての表）','11111111-0000-0000-0000-000000000003','bbbbbbbb-0000-0000-0000-000000000001');
select verify.leak_scan('顧客間の漏えい','顧客Aの操作者から、顧客Bの行が見えない（全ての表）','11111111-0000-0000-0000-000000000005','bbbbbbbb-0000-0000-0000-000000000001');
select verify.leak_scan('顧客間の漏えい','顧客Bの操作者から、顧客Aの行が見えない（全ての表）','11111111-0000-0000-0000-000000000006','aaaaaaaa-0000-0000-0000-000000000001');
select verify.leak_scan('顧客間の漏えい','顧客Bの品質責任者から、顧客Aの行が見えない（全ての表）','11111111-0000-0000-0000-000000000007','aaaaaaaa-0000-0000-0000-000000000001');
-- 子表（client_id を持たない表）：親の顧客で絞られている
select verify.expect_true('顧客間の漏えい','（前提）事案の記録は、顧客A・顧客Bに1件ずつ実在する',$$(select count(*) from incident_events e join incidents i on i.id = e.incident_id where i.client_id = 'aaaaaaaa-0000-0000-0000-000000000001') = 1 and (select count(*) from incident_events e join incidents i on i.id = e.incident_id where i.client_id = 'bbbbbbbb-0000-0000-0000-000000000001') = 1$$);
select verify.count_as('顧客間の漏えい','事案の記録（incident_events）：顧客Aの品質責任者に見えるのは、顧客Aの1件のみ（漏えいがあれば2件）','authenticated','11111111-0000-0000-0000-000000000003','incident_events',1);
select verify.count_as('顧客間の漏えい','事案の記録：顧客Aの品質責任者は、顧客Aの事案の記録を読める（1件以上）','authenticated','11111111-0000-0000-0000-000000000003',$$(select 1 where exists (select 1 from incident_events)) x$$,1);
select verify.count_as('顧客間の漏えい','事案の関連（incident_links）：顧客Bの品質責任者に見えるのは、顧客Bの1件のみ（漏えいがあれば2件）','authenticated','11111111-0000-0000-0000-000000000007','incident_links',1);
select verify.count_as('顧客間の漏えい','事案の通知以外の子表：notification_outbox を除く子表の代表として、品質責任者確認の案件（顧客Bの品質責任者には顧客Aの案件が見えない）','authenticated','11111111-0000-0000-0000-000000000007',$$quality_review_cases where client_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,0);
-- ビュー
select verify.count_as('顧客間の漏えい','v_approval_queue・v_lead_coverage：顧客Bの品質責任者には、顧客Aの行がない','authenticated','11111111-0000-0000-0000-000000000007',$$(select client_id from v_approval_queue union all select client_id from v_lead_coverage) v where client_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,0);
select verify.count_as('顧客間の漏えい','保管庫の本文：顧客Bの操作者は、顧客Aの本文を読めない','authenticated','11111111-0000-0000-0000-000000000006',$$content_blobs where client_id = 'aaaaaaaa-0000-0000-0000-000000000001'$$,0);
-- 既知の残存の確認（通知の表は client_id を持たない。役割宛ての通知は、同じ役割の全員に見える）
select id as inc_a from incidents where title = 'synthetic incident a' \gset
select verify.count_as('顧客間の漏えい','通知（notification_outbox）：顧客Bの品質責任者に、顧客Aの事案の通知が見えない','authenticated','11111111-0000-0000-0000-000000000007',format($f$notification_outbox where ref_id = %L$f$,:'inc_a'),0);
