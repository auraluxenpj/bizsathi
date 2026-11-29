-- AURALUXE size authority regression test.
-- BizSathi catalogue writes must not create, replace, or clear size lists.
-- The trusted service-role AURALUXE sync marker is the only permitted writer.
BEGIN;
DO $test$
DECLARE
  owner_id uuid := gen_random_uuid();
  business_id uuid := gen_random_uuid();
  product_id uuid := gen_random_uuid();
  access_role_id uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'auraluxe-size-authority-test+'||owner_id||'@example.invalid',now(),'{}'::jsonb,now(),now());
  INSERT INTO public.businesses(id,name,created_by)
  VALUES(business_id,'AURALUXE size authority test',owner_id);
  INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
  VALUES(business_id,owner_id,'owner','active');

  -- The product permission trigger uses the business-scoped role resolver.
  -- Give this synthetic owner only the inventory permission needed by this test.
  INSERT INTO public.business_access_roles(id,business_id,code,name,authority_rank,is_system)
  VALUES(access_role_id,business_id,'test_inventory','Test Inventory',100,true);
  INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
  VALUES(business_id,access_role_id,'inventory.create');
  INSERT INTO public.business_member_access_roles(business_id,user_id,role_id,is_default)
  VALUES(business_id,owner_id,access_role_id,false);

  -- Exercise the ordinary BizSathi path as an authenticated business owner.
  PERFORM set_config(
    'request.jwt.claims',
    jsonb_build_object('sub',owner_id,'role','authenticated')::text,
    true
  );

  -- A BizSathi-created product must not inherit size values from the form/import.
  INSERT INTO public.products(id,business_id,name,category,catalogue_sizes)
  VALUES(product_id,business_id,'AURALUXE size test product','Test',ARRAY['S','M','L']::text[]);
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND catalogue_sizes='{}'::text[]
  ) THEN
    RAISE EXCEPTION 'BizSathi insert must ignore incoming size values';
  END IF;

  -- Seed an existing AURALUXE-owned list through the same trusted path used by
  -- the inbound integration, then verify normal BizSathi edits cannot replace it.
  PERFORM set_config(
    'request.jwt.claims',
    jsonb_build_object('role','service_role')::text,
    true
  );
  PERFORM set_config('app.catalogue_sync_origin','auraluxe',true);
  UPDATE public.products SET catalogue_sizes=ARRAY['S','M','L']::text[] WHERE id=product_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND catalogue_sizes=ARRAY['S','M','L']::text[]
  ) THEN
    RAISE EXCEPTION 'Trusted AURALUXE sync must be allowed to set sizes';
  END IF;

  PERFORM set_config(
    'request.jwt.claims',
    jsonb_build_object('sub',owner_id,'role','authenticated')::text,
    true
  );
  PERFORM set_config('app.catalogue_sync_origin','',true);
  UPDATE public.products SET name='Name change allowed' WHERE id=product_id;
  UPDATE public.products SET catalogue_sizes=ARRAY['XS','S','M','L','XL']::text[] WHERE id=product_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND name='Name change allowed'
       AND catalogue_sizes=ARRAY['S','M','L']::text[]
  ) THEN
    RAISE EXCEPTION 'BizSathi update must preserve the existing AURALUXE size list';
  END IF;

  -- Reverse catalogue publication must never contain a sizes field.
  IF pg_get_functiondef('public.enqueue_auraluxe_catalogue_variant(uuid)'::regprocedure) ILIKE '%''sizes''%' THEN
    RAISE EXCEPTION 'BizSathi outbound catalogue payload must not include sizes';
  END IF;

  -- The marker by itself is insufficient without service-role authentication.
  PERFORM set_config('app.catalogue_sync_origin','auraluxe',true);
  UPDATE public.products SET catalogue_sizes=ARRAY['XS','S','M','L','XL']::text[] WHERE id=product_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND catalogue_sizes=ARRAY['S','M','L']::text[]
  ) THEN
    RAISE EXCEPTION 'AURALUXE sync marker alone must not bypass size authority';
  END IF;
END
$test$;
ROLLBACK;
