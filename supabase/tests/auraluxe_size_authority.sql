-- AURALUXE size authority regression test.
-- BizSathi catalogue writes must not create, replace, or clear size lists.
-- The trusted service-role AURALUXE sync marker is the only permitted writer.
BEGIN;

-- Fixture rows are created by the isolated test runner, not the application role.
INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
VALUES ('e1070000-0000-4000-8000-000000000099','auraluxe-size-authority-test@example.invalid',now(),'{}'::jsonb,now(),now());
INSERT INTO public.businesses(id,name,created_by)
VALUES ('c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01','AURALUXE size authority test','e1070000-0000-4000-8000-000000000099');
INSERT INTO public.business_memberships(business_id,user_id,role_code,status)
VALUES ('c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01','e1070000-0000-4000-8000-000000000099','owner','active');

-- The product INSERT trigger checks the explicit inventory.create grant.
-- Seed the standard owner access bundle and make that permission explicit so
-- the test exercises size authority rather than failing at authorization.
SELECT public.seed_business_access_roles('c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01');
INSERT INTO public.business_access_role_permissions(business_id,role_id,permission)
SELECT 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01',r.id,'inventory.create'
FROM public.business_access_roles r
WHERE r.business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'
  AND r.code='legacy_owner'
ON CONFLICT DO NOTHING;
INSERT INTO public.business_member_access_roles
  (business_id,user_id,role_id,assigned_by,is_default)
SELECT 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01',
       'e1070000-0000-4000-8000-000000000099',r.id,
       'e1070000-0000-4000-8000-000000000099',true
FROM public.business_access_roles r
WHERE r.business_id='c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'
  AND r.code='legacy_owner'
ON CONFLICT (business_id,user_id,role_id)
DO UPDATE SET is_default=true,assigned_by=EXCLUDED.assigned_by,assigned_at=now();

-- Exercise the ordinary BizSathi insert as a real authenticated business owner.
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims',
  '{"sub":"e1070000-0000-4000-8000-000000000099","role":"authenticated"}',true);
INSERT INTO public.products(id,business_id,name,category,catalogue_sizes,auraluxe_product_id)
VALUES ('e1070000-0000-4000-8000-000000000299',
        'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01',
        'AURALUXE size test product','Test',ARRAY['S','M','L']::text[],
        'e1070000-0000-4000-8000-000000000098');
DO $test$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id='e1070000-0000-4000-8000-000000000299'
       AND catalogue_sizes='{}'::text[]
  ) THEN
    RAISE EXCEPTION 'BizSathi insert must ignore incoming size values';
  END IF;
END
$test$;

-- Trusted integration context: no user identity, service role, and explicit
-- transaction-local marker, matching upsert_shared_catalogue_from_auraluxe.
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT set_config('request.jwt.claims','{"role":"service_role"}',true);
SELECT set_config('app.catalogue_sync_origin','auraluxe',true);
UPDATE public.products
   SET catalogue_sizes=ARRAY['S','M','L']::text[]
 WHERE id='e1070000-0000-4000-8000-000000000299';
DO $trusted$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id='e1070000-0000-4000-8000-000000000299'
       AND catalogue_sizes=ARRAY['S','M','L']::text[]
  ) THEN
    RAISE EXCEPTION 'Trusted AURALUXE sync must be allowed to set sizes';
  END IF;
END
$trusted$;

-- The dedicated service RPC accepts only a complete product-ID/size-list
-- snapshot and updates no operational fields.
SELECT public.apply_auraluxe_product_sizes(
  'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01',
  '[{"product_id":"e1070000-0000-4000-8000-000000000098","sizes":["XS","S","M"]}]'::jsonb
);
DO $rpc$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id='e1070000-0000-4000-8000-000000000299'
       AND catalogue_sizes=ARRAY['XS','S','M']::text[]
  ) THEN
    RAISE EXCEPTION 'AURALUXE size RPC must update the mapped product size list';
  END IF;
END
$rpc$;

-- Return to the ordinary BizSathi owner. Non-size edits remain allowed, while
-- size edits and marker-only attempts must preserve the AURALUXE-owned list.
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims',
  '{"sub":"e1070000-0000-4000-8000-000000000099","role":"authenticated"}',true);
SELECT set_config('app.catalogue_sync_origin','',true);
UPDATE public.products
   SET name='Name change allowed'
 WHERE id='e1070000-0000-4000-8000-000000000299';
UPDATE public.products
   SET catalogue_sizes=ARRAY['XS','S','M','L','XL']::text[]
 WHERE id='e1070000-0000-4000-8000-000000000299';
DO $normal$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id='e1070000-0000-4000-8000-000000000299'
       AND name='Name change allowed'
       AND catalogue_sizes=ARRAY['XS','S','M']::text[]
  ) THEN
    RAISE EXCEPTION 'BizSathi update must preserve the latest AURALUXE size list';
  END IF;
END
$normal$;

-- Reverse catalogue publication must never contain a sizes field.
DO $outbound$
BEGIN
  IF pg_get_functiondef('public.enqueue_auraluxe_catalogue_variant(uuid)'::regprocedure) ILIKE '%''sizes''%' THEN
    RAISE EXCEPTION 'BizSathi outbound catalogue payload must not include sizes';
  END IF;
END
$outbound$;

-- The marker by itself is insufficient without service-role authentication.
SELECT set_config('app.catalogue_sync_origin','auraluxe',true);
UPDATE public.products
   SET catalogue_sizes=ARRAY['XS','S','M','L','XL']::text[]
 WHERE id='e1070000-0000-4000-8000-000000000299';
DO $marker$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id='e1070000-0000-4000-8000-000000000299'
       AND catalogue_sizes=ARRAY['XS','S','M']::text[]
  ) THEN
    RAISE EXCEPTION 'AURALUXE sync marker alone must not bypass size authority';
  END IF;
END
$marker$;

ROLLBACK;
