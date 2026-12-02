-- 0142: safe administrator review of committed AURALUXE website sales for physical returns.
-- The list endpoint is read-only. Acceptance remains the existing service-only,
-- idempotent accept_website_inventory_return RPC (migration 0108).

CREATE OR REPLACE FUNCTION public.list_website_inventory_return_candidates(
  _business_id uuid,
  _branch_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  result jsonb;
BEGIN
  IF auth.uid() IS NULL
     OR _business_id IS DISTINCT FROM 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01'::uuid
     OR NOT public.is_business_member(_business_id)
     OR NOT public.can_access_branch(_business_id, _branch_id)
     OR NOT public.has_permission(_business_id, 'inventory.view') THEN
    RAISE EXCEPTION 'Website return review access denied';
  END IF;

  SELECT coalesce(jsonb_agg(s.payload ORDER BY s.finalized_at DESC), '[]'::jsonb)
    INTO result
    FROM (
      SELECT r.finalized_at,
             jsonb_build_object(
               'reservationId', r.id,
               'branchId', r.branch_id,
               'reference', r.reference,
               'finalizationReference', r.finalization_reference,
               'committedAt', r.finalized_at,
               'items', (
                 SELECT coalesce(jsonb_agg(
                   jsonb_build_object(
                     'sku', remaining.sku,
                     'soldQuantity', remaining.sold_quantity,
                     'returnedQuantity', remaining.returned_quantity,
                     'remainingQuantity', remaining.sold_quantity - remaining.returned_quantity
                   ) ORDER BY remaining.sku
                 ), '[]'::jsonb)
                 FROM (
                   SELECT ri.sku,
                          ri.quantity::integer AS sold_quantity,
                          returned.quantity::integer AS returned_quantity
                     FROM public.website_inventory_reservation_items ri
                     LEFT JOIN LATERAL (
                       SELECT coalesce(sum(wri.quantity), 0)::integer AS quantity
                         FROM public.website_inventory_return_items wri
                        WHERE wri.business_id = ri.business_id
                          AND wri.reservation_id = ri.reservation_id
                          AND wri.variant_id = ri.variant_id
                     ) returned ON true
                    WHERE ri.business_id = r.business_id
                      AND ri.reservation_id = r.id
                      AND ri.quantity > returned.quantity
                 ) remaining
               )
             ) AS payload
        FROM public.website_inventory_reservations r
       WHERE r.business_id = _business_id
         AND r.branch_id = _branch_id
         AND r.status = 'committed'
         AND EXISTS (
           SELECT 1
             FROM public.website_inventory_reservation_items ri
             LEFT JOIN LATERAL (
               SELECT coalesce(sum(wri.quantity), 0)::integer AS quantity
                 FROM public.website_inventory_return_items wri
                WHERE wri.business_id = ri.business_id
                  AND wri.reservation_id = ri.reservation_id
                  AND wri.variant_id = ri.variant_id
             ) returned ON true
            WHERE ri.business_id = r.business_id
              AND ri.reservation_id = r.id
              AND ri.quantity > returned.quantity
         )
       ORDER BY r.finalized_at DESC
       LIMIT 200
    ) s;

  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.list_website_inventory_return_candidates(uuid,uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_website_inventory_return_candidates(uuid,uuid)
  TO authenticated;

COMMENT ON FUNCTION public.list_website_inventory_return_candidates(uuid,uuid) IS
  'Read-only list of committed website sales with unreturned quantities. Requires signed-in AURALUXE business membership, branch access, and inventory.view. Return acceptance remains service-only and requires physical receipt.';


-- Trigger functions are invoked by table triggers and do not need direct RPC grants.
DO $revoke_size_guard$
BEGIN
  IF to_regprocedure('public.guard_auraluxe_size_authority()') IS NOT NULL THEN
    REVOKE ALL ON FUNCTION public.guard_auraluxe_size_authority() FROM PUBLIC, anon, authenticated;
  END IF;
END
$revoke_size_guard$;
