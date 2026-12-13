-- 検証3の準備：AI・口コミの版・返信・判定・候補の、架空データ（postgres＝スーパーユーザーとして投入。トリガー・制約は有効）
\set ON_ERROR_STOP on
insert into ai_services(id,provider,product) values ('cccccccc-0000-0000-0000-000000000001','架空提供元G','架空生成AI'),('cccccccc-0000-0000-0000-000000000002','架空提供元I','架空検査AI');
insert into ai_models(id,service_id,model_id,family) values ('dddddddd-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001','gen-v1','fam-g');
insert into ai_service_reviews(id,service_id,status,training_use,processing_region,valid_until,retention_days,contract_ref,evidence_refs,reviewed_by) values ('eeeeeeee-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001','approved','none','JP',current_date + 90,30,'架空-契約-001','{架空-根拠-001}','11111111-0000-0000-0000-000000000001');
insert into ai_calls(id,client_id,purpose,ai_model_id,service_review_id,request_params,input_digest,data_classes) values
 ('ffffffff-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001','generation','dddddddd-0000-0000-0000-000000000001','eeeeeeee-0000-0000-0000-000000000001','{}','digest-synthetic-1','{synthetic}');
-- 口コミの版（本文あり）。本文は保管庫へ（store_content）
select store_content('aaaaaaaa-0000-0000-0000-000000000001','review_body','架空の口コミ本文：料理がおいしかったです。') as body_id \gset
insert into review_revisions(id,client_id,review_id,revision_no,state,star,observed_via,body_state,body_content_id,body_digest,observed_by)
 values ('aaaaaaaa-0000-0000-0000-0000000000d1','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000c1',1,'active',5,'manual_import','present',:'body_id','digest-synthetic-body','11111111-0000-0000-0000-000000000005');
insert into reply_drafts(id,client_id,store_id,review_id,based_on_revision_id,assignee)
 values ('aaaaaaaa-0000-0000-0000-0000000000e1','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000a1','aaaaaaaa-0000-0000-0000-0000000000c1','aaaaaaaa-0000-0000-0000-0000000000d1','11111111-0000-0000-0000-000000000005');
insert into generation_judgments(id,client_id,draft_id,judgment,source) values ('aaaaaaaa-0000-0000-0000-0000000000f1','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-0000000000e1','normal_reply','rule');
