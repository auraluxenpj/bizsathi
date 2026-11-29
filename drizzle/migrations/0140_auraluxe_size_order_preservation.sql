-- 0140: explicitly preserve AURALUXE's size ordering during the size-only pull.
-- Replaces the 0139 RPC without changing its authority or write scope.
CREATE OR REPLACE FUNCTION public.apply_auraluxe_product_sizes(
  _business_id uuid,
  _items jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_expected integer;
  v_received integer;
  v_updated integer;
BEGIN
  IF coalesce(auth.role(),'') <> 'service_role' OR auth.uid() IS NOT NULL
     OR _business_id IS DISTINCT FROM 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid THEN
    RAISE EXCEPTION 'AURALUXE size sync service authorization required';
  END IF;
  IF jsonb_typeof(_items) IS DISTINCT FROM 'array'
     OR jsonb_array_length(_items) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Expected complete AURALUXE size snapshot';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(_items) e
    WHERE jsonb_typeof(e.value->'sizes') IS DISTINCT FROM 'array'
       OR nullif(e.value->>'product_id','') IS NULL
       OR (SELECT count(*) FROM jsonb_array_elements(e.value->'sizes')) > 30
       OR EXISTS (
         SELECT 1 FROM jsonb_array_elements_text(e.value->'sizes') s(value)
         WHERE btrim(s.value) = '' OR length(s.value) > 30
       )
       OR EXISTS (
         SELECT 1 FROM jsonb_array_elements_text(e.value->'sizes') s(value)
         GROUP BY lower(s.value) HAVING count(*) > 1
       )
  ) THEN
    RAISE EXCEPTION 'Invalid AURALUXE size snapshot row';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(_items) e
    GROUP BY e.value->>'product_id' HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'Duplicate AURALUXE product identity in size snapshot';
  END IF;

  SELECT count(*) INTO v_expected
    FROM public.products p
   WHERE p.business_id = _business_id AND p.auraluxe_product_id IS NOT NULL;
  SELECT count(*) INTO v_received FROM jsonb_array_elements(_items);
  IF v_expected = 0 OR v_received <> v_expected THEN
    RAISE EXCEPTION 'Incomplete AURALUXE size snapshot: expected %, received %',v_expected,v_received;
  END IF;
  IF EXISTS (
    SELECT 1
      FROM jsonb_array_elements(_items) e
      LEFT JOIN public.products p
        ON p.business_id = _business_id
       AND p.auraluxe_product_id = (e.value->>'product_id')::uuid
     WHERE p.id IS NULL
  ) THEN
    RAISE EXCEPTION 'AURALUXE size snapshot contains an unknown product mapping';
  END IF;

  PERFORM set_config('app.catalogue_sync_origin','auraluxe',true);
  UPDATE public.products p
     SET catalogue_sizes = ARRAY(
       SELECT s.value
         FROM jsonb_array_elements_text(e.value->'sizes') WITH ORDINALITY AS s(value, ord)
        ORDER BY s.ord
     ), updated_at = now()
    FROM jsonb_array_elements(_items) e
   WHERE p.business_id = _business_id
     AND p.auraluxe_product_id = (e.value->>'product_id')::uuid
     AND p.catalogue_sizes IS DISTINCT FROM ARRAY(
       SELECT s.value
         FROM jsonb_array_elements_text(e.value->'sizes') WITH ORDINALITY AS s(value, ord)
        ORDER BY s.ord
     );
  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN jsonb_build_object(
    'ok',true,
    'products_received',v_received,
    'products_updated',v_updated,
    'size_lists_changed_only',true,
    'size_order_preserved',true,
    'stock_changed',false,
    'history_preserved',true
  );
END;
$$;

REVOKE ALL ON FUNCTION public.apply_auraluxe_product_sizes(uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.apply_auraluxe_product_sizes(uuid,jsonb) TO service_role;
COMMENT ON FUNCTION public.apply_auraluxe_product_sizes(uuid,jsonb) IS
'Applies a complete authenticated AURALUXE size-list snapshot by auraluxe_product_id. Updates only products.catalogue_sizes and preserves the exact source array order; all operational fields and history are untouched.';
