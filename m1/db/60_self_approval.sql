-- =====================================================================
-- M1：返信の自己承認を許す（2026-12-14 経営判断。案3）
-- 変更：品質責任者は、自分が作成・選択・編集・提出した返信も、自分で承認できる。承認の記録に印（自己承認の区別）は付けず、監視もしない（利用者の指定）。
-- 変えないこと：承認できるのは品質責任者だけ（統括管理者・運用担当者は不可）／承認は、投稿の前に必須／保留中・重大案件は承認できない／機械検査の合格が必要／版と指紋の一致／
--       学習項目の確認・承認の分離（T-04：提案者・修正の分類者・作成者・選択・編集・提出者は、学習項目の確認者・承認者になれない）は、そのまま。
-- 変更の範囲：_m1_t_approval_gate（承認のトリガー）から、「自己承認の禁止」の検査だけを外す。表・権限・工程Aは、変更なし。
-- 【検証範囲】ローカルPostgreSQL・架空データ。
-- =====================================================================
\set ON_ERROR_STOP on
begin;
set local role app_owner;

create or replace function _m1_t_approval_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public, pg_temp as $$
declare d reply_drafts; v reply_versions; insp text;
begin
  select * into d from reply_drafts where id = new.draft_id;
  select * into v from reply_versions where id = new.version_id;
  if new.approved_by is distinct from auth.uid() then raise exception 'approver must be the acting user' using errcode = '42501'; end if;
  if (select role from staff where id = new.approved_by) <> 'quality_lead' then raise exception 'only a quality lead can approve (admins may only reject)' using errcode = '42501'; end if;
  if _m1_judgment_share(d.review_id) <> 'normal_reply' then raise exception 'approval is blocked: the review is on hold or unclassified' using errcode = '42501'; end if;
  if d.status <> 'awaiting_approval' then raise exception 'draft is not awaiting approval (status=%)', d.status using errcode = '23514'; end if;
  if d.current_version_id is distinct from new.version_id then raise exception 'the approved version is not the current version' using errcode = '23514'; end if;
  if new.fingerprint <> v.fingerprint then raise exception 'fingerprint mismatch: the displayed version differs from the stored version' using errcode = '23514'; end if;
  if d.revision_id <> (select id from _m1_latest_revision(d.review_id)) then raise exception 'the review was updated after this draft was created' using errcode = '23514'; end if;
  select result into insp from inspections where version_id = new.version_id order by created_at desc limit 1;
  if insp is distinct from 'pass' then raise exception 'approval requires a passing inspection of this exact version' using errcode = '23514'; end if;
  -- （2026-12-14：自己承認の禁止は、経営判断により廃止。品質責任者は、自分が作成した返信も承認できる）
  return new;
end $$;

reset role;
commit;
