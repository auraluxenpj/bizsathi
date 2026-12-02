-- Isolated SQL regression. All fixtures are rolled back.
BEGIN;
DO $test$
DECLARE
  owner_id uuid:=gen_random_uuid();
  admin_id uuid:=gen_random_uuid();
  business_id uuid:='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  owner_role_id uuid:=gen_random_uuid();
  admin_role_id uuid:=gen_random_uuid();
  v_bill_id uuid;
  v_request_id uuid;
  repeated_request_id uuid;
  execution_id uuid;
  repeated_execution_id uuid;
  rejected boolean;
  file_path text;
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES
    (owner_id,'bill-test-owner+'||owner_id||'@example.invalid',now(),'{}',now(),now()),
    (admin_id,'bill-test-admin+'||admin_id||'@example.invalid',now(),'{}',now(),now());

  INSERT INTO public.businesses(id,name,created_by)
  VALUES(business_id,'Bill approval isolated test',owner_id)
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES (business_id,owner_id,'owner','active'),(business_id,admin_id,'admin','active');

  INSERT INTO public.business_access_roles(id,business_id,code,name,authority_rank,is_system,is_active,created_by)
  VALUES
    (owner_role_id,business_id,'test_bill_owner_'||left(owner_id::text,8),'Test bill owner',100,true,true,owner_id),
    (admin_role_id,business_id,'test_bill_admin_'||left(admin_id::text,8),'Test bill admin',80,true,true,owner_id);

  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  VALUES
    (business_id,owner_role_id,'features.business_cards'),
    (business_id,admin_role_id,'features.business_cards');

  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,assigned_by,is_default)
  VALUES
    (business_id,owner_id,owner_role_id,owner_id,true),
    (business_id,admin_id,admin_role_id,owner_id,true);

  file_path:=business_id::text||'/'||gen_random_uuid()||'.pdf';
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);

  INSERT INTO public.business_bills(business_id,storage_path,caption,bill_date,mime_type,size_bytes)
  VALUES(business_id,file_path,'Original caption','2026-12-01','application/pdf',1024)
  RETURNING id INTO v_bill_id;

  INSERT INTO storage.objects(bucket_id,name,metadata)
  VALUES('bills',file_path,jsonb_build_object('mimetype','application/pdf','size',1024));

  v_request_id:=public.request_bill_meta_change(
    business_id,v_bill_id,
    jsonb_build_object('caption','Corrected caption','bill_date','2026-12-02'),
    'Correct the scanned bill metadata','bill-edit-key-0001'
  );
  repeated_request_id:=public.request_bill_meta_change(
    business_id,v_bill_id,
    jsonb_build_object('caption','Corrected caption','bill_date','2026-12-02'),
    'Correct the scanned bill metadata','bill-edit-key-0001'
  );
  ASSERT v_request_id=repeated_request_id,'Same request idempotency key returns the same request';
  ASSERT public.bill_storage_object_visible(file_path),'Active bill files remain readable to business members';

  rejected:=false;
  BEGIN
    UPDATE public.business_bills SET caption='Direct bypass' WHERE id=v_bill_id;
  EXCEPTION WHEN insufficient_privilege THEN rejected:=true;
  END;
  ASSERT rejected,'Authenticated direct metadata UPDATE is denied';

  rejected:=false;
  BEGIN
    DELETE FROM public.business_bills WHERE id=v_bill_id;
  EXCEPTION WHEN insufficient_privilege THEN rejected:=true;
  END;
  ASSERT rejected,'Authenticated direct metadata DELETE is denied';

  rejected:=false;
  BEGIN
    DELETE FROM storage.objects WHERE bucket_id='bills' AND name=file_path;
  EXCEPTION WHEN OTHERS THEN rejected:=true;
  END;
  ASSERT rejected,'Direct SQL deletion from storage objects is blocked by the storage safety trigger';

  rejected:=false;
  BEGIN
    PERFORM public.decide_record_change_request(v_request_id,'approved','Self approval must fail');
  EXCEPTION WHEN insufficient_privilege THEN rejected:=true;
  END;
  ASSERT rejected,'Requester cannot approve own bill change';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(v_request_id,'approved','Verified bill metadata correction');
  execution_id:=public.execute_bill_meta_change(v_request_id,'bill-exec-key-0001');
  repeated_execution_id:=public.execute_bill_meta_change(v_request_id,'bill-exec-key-0001');
  ASSERT execution_id=repeated_execution_id,'Execution idempotency returns the same evidence row';
  ASSERT (SELECT caption='Corrected caption' AND bill_date='2026-12-02'::date
          FROM public.business_bills WHERE id=v_bill_id),
    'Approved bill metadata edit is applied';
  ASSERT EXISTS (
    SELECT 1 FROM public.list_bill_record_change_requests(business_id) inbox
    WHERE inbox.request_id=v_request_id AND execution_outcome='executed'
  ),'Successful execution evidence is visible through the source-scoped inbox';

  PERFORM set_config('request.jwt.claims',json_build_object('sub',admin_id,'role','authenticated')::text,true);
  v_request_id:=public.request_bill_delete(
    business_id,v_bill_id,'Duplicate scan should be removed','bill-delete-key-0001'
  );
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','authenticated')::text,true);
  PERFORM public.decide_record_change_request(v_request_id,'approved','Duplicate scan confirmed');
  execution_id:=public.execute_bill_delete_change(v_request_id,'bill-delete-exec-001');
  repeated_execution_id:=public.execute_bill_delete_change(v_request_id,'bill-delete-exec-001');
  ASSERT execution_id=repeated_execution_id,'Approved bill deletion execution is idempotent';
  ASSERT NOT EXISTS (SELECT 1 FROM public.business_bills WHERE id=v_bill_id),
    'Tombstoned bill metadata is hidden by row-level security';
  ASSERT NOT public.bill_storage_object_visible(file_path),'Tombstoned bill files are hidden by the storage RLS helper';
  ASSERT EXISTS (
    SELECT 1 FROM public.list_bill_record_change_requests_v2(business_id) inbox
    WHERE inbox.request_id=v_request_id AND inbox.cleanup_state='pending'
  ),'Authorized Bill Gallery inbox exposes the queued cleanup state';
  SET LOCAL ROLE service_role;
  PERFORM set_config('request.jwt.claims',json_build_object('sub',owner_id,'role','service_role')::text,true);
  ASSERT EXISTS (SELECT 1 FROM public.business_bills WHERE id=v_bill_id AND deleted_at IS NOT NULL AND deleted_by=owner_id),
    'Approved deletion retains the tombstone and original metadata row';
  ASSERT EXISTS (
    SELECT 1 FROM public.claim_bill_storage_cleanup(gen_random_uuid(),20) q
    WHERE q.storage_path=file_path
  ),'Service role can claim a tenant-prefixed bill cleanup job';

  RESET ROLE;
END
$test$;
ROLLBACK;
