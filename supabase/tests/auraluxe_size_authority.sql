-- AURALUXE size authority regression test.
-- Confirms BizSathi cannot add or alter product size lists through any write path.
BEGIN;
DO $test$
DECLARE
  owner_id uuid := gen_random_uuid();
  business_id uuid := gen_random_uuid();
  product_id uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users(id,email,email_confirmed_at,raw_user_meta_data,created_at,updated_at)
  VALUES(owner_id,'auraluxe-size-authority-test+'||owner_id||'@example.invalid',now(),'{}'::jsonb,now(),now());
  INSERT INTO public.businesses(id,name,created_by)
  VALUES(business_id,'AURALUXE size authority test',owner_id);

  BEGIN
    INSERT INTO public.products(id,business_id,name,category,catalogue_sizes)
    VALUES(product_id,business_id,'Must not accept imported sizes','Test',ARRAY['S','M','L']::text[]);
    RAISE EXCEPTION 'Expected AURALUXE size insert guard to reject imported size values';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'Product sizes are managed in AURALUXE%' THEN RAISE; END IF;
  END;

  INSERT INTO public.products(id,business_id,name,category,catalogue_sizes)
  VALUES(product_id,business_id,'AURALUXE size test product','Test','{}'::text[]);

  UPDATE public.products SET name='Name change allowed' WHERE id=product_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND name='Name change allowed' AND catalogue_sizes='{}'::text[]
  ) THEN
    RAISE EXCEPTION 'Non-size product edits must remain available without changing sizes';
  END IF;

  BEGIN
    UPDATE public.products SET catalogue_sizes=ARRAY['XS','S','M','L','XL']::text[]
     WHERE id=product_id;
    RAISE EXCEPTION 'Expected AURALUXE size update guard to reject changed size values';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'Product sizes are managed in AURALUXE%' THEN RAISE; END IF;
  END;

  IF NOT EXISTS (
    SELECT 1 FROM public.products
     WHERE id=product_id AND catalogue_sizes='{}'::text[]
  ) THEN
    RAISE EXCEPTION 'Rejected size update changed the stored size list';
  END IF;
END
$test$;
ROLLBACK;
