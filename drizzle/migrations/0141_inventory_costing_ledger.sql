-- 0141: append-only inventory cost events and approved opening-cost backfill.
-- Existing quantity ledgers remain authoritative. Cost values are a separate, auditable projection.
ALTER TABLE public.stock_operations
  ADD COLUMN IF NOT EXISTS approved_unit_cost numeric(18,2)
  CHECK (approved_unit_cost IS NULL OR (approved_unit_cost > 0 AND approved_unit_cost::text NOT IN ('NaN','Infinity','-Infinity')));

CREATE TABLE public.inventory_cost_opening_approvals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  unit_cost numeric(18,2) NOT NULL CHECK (unit_cost > 0 AND unit_cost::text NOT IN ('NaN','Infinity','-Infinity')),
  source_purchase_price numeric(18,2) NOT NULL CHECK (source_purchase_price = unit_cost),
  approved_by uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  approval_reference text NOT NULL CHECK (length(btrim(approval_reference)) BETWEEN 1 AND 500),
  approved_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, branch_id, variant_id),
  FOREIGN KEY (business_id, branch_id) REFERENCES public.branches(business_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id, variant_id) REFERENCES public.product_variants(business_id,id) ON DELETE RESTRICT
);

CREATE TABLE public.inventory_cost_positions (
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  quantity_on_hand numeric(18,3) NOT NULL DEFAULT 0,
  inventory_value numeric(24,8) NOT NULL DEFAULT 0,
  valuation_status text NOT NULL DEFAULT 'unvalued'
    CHECK (valuation_status IN ('valued','unvalued','blocked')),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (business_id, branch_id, variant_id),
  CHECK (quantity_on_hand::text NOT IN ('NaN','Infinity','-Infinity')),
  CHECK (inventory_value >= 0 AND inventory_value::text NOT IN ('NaN','Infinity','-Infinity')),
  FOREIGN KEY (business_id, branch_id) REFERENCES public.branches(business_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id, variant_id) REFERENCES public.product_variants(business_id,id) ON DELETE RESTRICT
);

CREATE TABLE public.inventory_cost_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  variant_id uuid NOT NULL,
  event_type text NOT NULL CHECK (event_type IN (
    'opening','receipt','sale','sales_return','purchase_return',
    'positive_adjustment','negative_adjustment','transfer_out','transfer_in',
    'website_sale','website_return'
  )),
  source_table text NOT NULL CHECK (source_table IN (
    'stock_movements','commerce_stock_movements',
    'website_inventory_movements','website_inventory_return_movements'
  )),
  source_id uuid NOT NULL,
  quantity_delta numeric(18,3) NOT NULL CHECK (quantity_delta <> 0),
  value_delta numeric(24,8) NOT NULL DEFAULT 0,
  unit_cost numeric(24,10),
  valuation_status text NOT NULL CHECK (valuation_status IN ('valued','unvalued','blocked')),
  event_date date NOT NULL,
  event_at timestamptz NOT NULL,
  actor_id uuid REFERENCES public.profiles(id) ON DELETE RESTRICT,
  approval_id uuid REFERENCES public.inventory_cost_opening_approvals(id) ON DELETE RESTRICT,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (source_table, source_id, event_type),
  FOREIGN KEY (business_id, branch_id) REFERENCES public.branches(business_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id, variant_id) REFERENCES public.product_variants(business_id,id) ON DELETE RESTRICT,
  CHECK (value_delta::text NOT IN ('NaN','Infinity','-Infinity')),
  CHECK (unit_cost IS NULL OR (unit_cost >= 0 AND unit_cost::text NOT IN ('NaN','Infinity','-Infinity')))
);

CREATE INDEX inventory_cost_events_scope_date
  ON public.inventory_cost_events(business_id, branch_id, event_date, event_at, id);
CREATE INDEX inventory_cost_events_variant
  ON public.inventory_cost_events(business_id, branch_id, variant_id, event_at, id);

ALTER TABLE public.inventory_cost_opening_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_cost_positions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_cost_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.inventory_cost_opening_approvals, public.inventory_cost_positions, public.inventory_cost_events
  FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.inventory_cost_opening_approvals, public.inventory_cost_positions, public.inventory_cost_events TO authenticated;
GRANT ALL ON public.inventory_cost_opening_approvals, public.inventory_cost_positions, public.inventory_cost_events TO service_role;

CREATE POLICY inventory_cost_approval_read ON public.inventory_cost_opening_approvals
  FOR SELECT TO authenticated USING (public.can_access_branch(business_id,branch_id) AND public.has_permission(business_id,'other.purchase_price'));
CREATE POLICY inventory_cost_position_read ON public.inventory_cost_positions
  FOR SELECT TO authenticated USING (public.can_access_branch(business_id,branch_id) AND public.has_permission(business_id,'other.purchase_price'));
CREATE POLICY inventory_cost_event_read ON public.inventory_cost_events
  FOR SELECT TO authenticated USING (public.can_access_branch(business_id,branch_id) AND public.has_permission(business_id,'other.purchase_price'));

CREATE OR REPLACE FUNCTION public.prevent_inventory_cost_event_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  RAISE EXCEPTION 'Inventory cost evidence is append-only; post a reversal and replacement event';
END $$;
REVOKE ALL ON FUNCTION public.prevent_inventory_cost_event_mutation() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER inventory_cost_events_immutable
  BEFORE UPDATE OR DELETE ON public.inventory_cost_events
  FOR EACH ROW EXECUTE FUNCTION public.prevent_inventory_cost_event_mutation();
CREATE TRIGGER inventory_cost_approvals_immutable
  BEFORE UPDATE OR DELETE ON public.inventory_cost_opening_approvals
  FOR EACH ROW EXECUTE FUNCTION public.prevent_inventory_cost_event_mutation();

COMMENT ON TABLE public.inventory_cost_events IS
  'Append-only moving weighted-average cost evidence. Quantity ledgers remain authoritative; never substitute catalogue prices for missing cost evidence.';
COMMENT ON TABLE public.inventory_cost_positions IS
  'Rebuildable current moving weighted-average projection. Inventory valuation must be reconciled to both quantity ledgers and cost events.';
COMMENT ON TABLE public.inventory_cost_opening_approvals IS
  'Explicit opening-cost approvals, with source price and approval reference retained separately from the catalogue.';

-- This approval applies only to the 398 existing AURALUXE stocked SKUs whose first
-- quantity was established by the Google Sheets master sync from zero. It does not
-- authorize catalogue purchase_price as a default for future receipts or adjustments.
DO $opening_cost_backfill$
DECLARE
  business constant uuid := 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  opening_count integer;
  bad_cost_count integer;
  sales_count integer;
  website_count integer;
  m record;
  current_qty numeric;
  current_value numeric;
  avg_cost numeric;
  cogs numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.businesses WHERE id=business) THEN
    RETURN;
  END IF;

  SELECT count(*) INTO opening_count
    FROM public.stock_movements sm
    JOIN public.stock_operations so ON so.business_id=sm.business_id AND so.id=sm.operation_id
   WHERE sm.business_id=business
     AND sm.kind='adjustment'
     AND sm.quantity>0
     AND sm.reference='Google Sheets master sync'
     AND sm.reason ~ '^Google Sheets Master Qty set branch quantity to [0-9]+([.][0-9]+)? \(previous quantity 0\)$'
     AND so.kind='adjustment';

  SELECT count(*) INTO bad_cost_count
    FROM public.stock_movements sm
    JOIN public.stock_operations so ON so.business_id=sm.business_id AND so.id=sm.operation_id
    JOIN public.product_variants v ON v.business_id=sm.business_id AND v.id=sm.variant_id
   WHERE sm.business_id=business
     AND sm.kind='adjustment'
     AND sm.quantity>0
     AND sm.reference='Google Sheets master sync'
     AND sm.reason ~ '^Google Sheets Master Qty set branch quantity to [0-9]+([.][0-9]+)? \(previous quantity 0\)$'
     AND (v.purchase_price<=0 OR so.kind<>'adjustment');

  SELECT count(*) INTO sales_count
    FROM public.commerce_stock_movements csm
    JOIN public.commerce_documents d ON d.business_id=csm.business_id AND d.id=csm.document_id
   WHERE csm.business_id=business AND csm.kind='sale' AND d.kind='sale' AND d.status='confirmed';

  SELECT (SELECT count(*) FROM public.website_inventory_movements WHERE business_id=business)
       + (SELECT count(*) FROM public.website_inventory_return_movements WHERE business_id=business)
    INTO website_count;

  IF opening_count<>398 OR bad_cost_count<>0 OR sales_count<>2 OR website_count<>0 THEN
    RAISE EXCEPTION 'Opening-cost backfill preflight failed: opening rows %, invalid costs %, confirmed sale movements %, website movements %',
      opening_count,bad_cost_count,sales_count,website_count;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.stock_movements sm
    WHERE sm.business_id=business
      AND NOT (
        sm.kind='adjustment' AND sm.quantity>0
        AND sm.reference='Google Sheets master sync'
        AND sm.reason ~ '^Google Sheets Master Qty set branch quantity to [0-9]+([.][0-9]+)? \(previous quantity 0\)$'
      )
  ) THEN
    RAISE EXCEPTION 'Unexpected manual stock movement exists; reconcile before opening-cost backfill';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.commerce_stock_movements csm
    JOIN public.commerce_documents d ON d.business_id=csm.business_id AND d.id=csm.document_id
    WHERE csm.business_id=business AND (csm.kind<>'sale' OR d.kind<>'sale' OR d.status<>'confirmed')
  ) THEN
    RAISE EXCEPTION 'Unexpected commerce stock movement exists; reconcile before opening-cost backfill';
  END IF;

  INSERT INTO public.inventory_cost_opening_approvals(
    business_id,branch_id,variant_id,unit_cost,source_purchase_price,
    approval_reference,approved_at
  )
  SELECT sm.business_id,sm.branch_id,sm.variant_id,v.purchase_price,v.purchase_price,
    'User approved current purchase_price as opening unit cost for the 398 existing stocked SKUs in ChatGPT on 2026-12-02',
    now()
  FROM public.stock_movements sm
  JOIN public.product_variants v ON v.business_id=sm.business_id AND v.id=sm.variant_id
  WHERE sm.business_id=business
    AND sm.kind='adjustment'
    AND sm.quantity>0
    AND sm.reference='Google Sheets master sync'
    AND sm.reason ~ '^Google Sheets Master Qty set branch quantity to [0-9]+([.][0-9]+)? \(previous quantity 0\)$';

  INSERT INTO public.inventory_cost_events(
    business_id,branch_id,variant_id,event_type,source_table,source_id,
    quantity_delta,value_delta,unit_cost,valuation_status,event_date,event_at,
    actor_id,approval_id,metadata
  )
  SELECT sm.business_id,sm.branch_id,sm.variant_id,'opening','stock_movements',sm.id,
    sm.quantity,(sm.quantity*v.purchase_price)::numeric(24,8),v.purchase_price,'valued',
    (sm.created_at AT TIME ZONE bs.timezone)::date,sm.created_at,sm.actor_id,a.id,
    jsonb_build_object('operation_id',sm.operation_id,'reference',sm.reference,'reason',sm.reason,
      'approved_source','product_variants.purchase_price','approval_scope','existing_opening_stock_only')
  FROM public.stock_movements sm
  JOIN public.product_variants v ON v.business_id=sm.business_id AND v.id=sm.variant_id
  JOIN public.business_settings bs ON bs.business_id=sm.business_id
  JOIN public.inventory_cost_opening_approvals a
    ON a.business_id=sm.business_id AND a.branch_id=sm.branch_id AND a.variant_id=sm.variant_id
  WHERE sm.business_id=business
    AND sm.kind='adjustment'
    AND sm.quantity>0
    AND sm.reference='Google Sheets master sync'
    AND sm.reason ~ '^Google Sheets Master Qty set branch quantity to [0-9]+([.][0-9]+)? \(previous quantity 0\)$';

  INSERT INTO public.inventory_cost_positions(
    business_id,branch_id,variant_id,quantity_on_hand,inventory_value,valuation_status
  )
  SELECT business_id,branch_id,variant_id,sum(quantity_delta),sum(value_delta),'valued'
    FROM public.inventory_cost_events
   WHERE business_id=business AND event_type='opening'
   GROUP BY business_id,branch_id,variant_id;

  -- Replay the two confirmed sales after the approved opening baseline, in posting order.
  FOR m IN
      SELECT csm.*,d.document_date
        FROM public.commerce_stock_movements csm
        JOIN public.commerce_documents d ON d.business_id=csm.business_id AND d.id=csm.document_id
       WHERE csm.business_id=business AND csm.kind='sale' AND d.kind='sale' AND d.status='confirmed'
       ORDER BY csm.created_at,csm.id
    LOOP
      SELECT quantity_on_hand,inventory_value INTO current_qty,current_value
        FROM public.inventory_cost_positions
       WHERE business_id=m.business_id AND branch_id=m.branch_id AND variant_id=m.variant_id
       FOR UPDATE;
      IF NOT FOUND OR current_qty < abs(m.quantity) OR current_qty<=0 THEN
        RAISE EXCEPTION 'Insufficient valued opening stock while replaying sale %',m.reference;
      END IF;
      avg_cost:=current_value/current_qty;
      cogs:=CASE WHEN abs(m.quantity)=current_qty THEN current_value ELSE abs(m.quantity)*avg_cost END;
      INSERT INTO public.inventory_cost_events(
        business_id,branch_id,variant_id,event_type,source_table,source_id,
        quantity_delta,value_delta,unit_cost,valuation_status,event_date,event_at,
        actor_id,metadata
      )
      SELECT m.business_id,m.branch_id,m.variant_id,'sale','commerce_stock_movements',m.id,
        m.quantity,-cogs,avg_cost,'valued',(m.created_at AT TIME ZONE bs.timezone)::date,m.created_at,
        m.actor_id,jsonb_build_object('document_id',m.document_id,'reference',m.reference,'backfill','approved_opening_cost_replay')
      FROM public.business_settings bs WHERE bs.business_id=m.business_id;

      UPDATE public.inventory_cost_positions
         SET quantity_on_hand=quantity_on_hand+m.quantity,
             inventory_value=greatest(0,inventory_value-cogs),
             updated_at=now()
       WHERE business_id=m.business_id AND branch_id=m.branch_id AND variant_id=m.variant_id;
  END LOOP;
END
$opening_cost_backfill$;

-- Refuse activation if the cost projection does not tie to the authoritative quantity ledgers.
DO $opening_cost_reconciliation$
DECLARE
  business constant uuid := 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
  mismatches integer;
  unvalued integer;
BEGIN
  SELECT count(*) INTO mismatches
  FROM (
    SELECT b.business_id,b.branch_id,b.variant_id,b.quantity,
           coalesce(p.quantity_on_hand,0) cost_quantity
    FROM (
      SELECT business_id,branch_id,variant_id,sum(quantity) quantity
      FROM (
        SELECT business_id,branch_id,variant_id,quantity FROM public.stock_movements
        UNION ALL SELECT business_id,branch_id,variant_id,quantity FROM public.commerce_stock_movements
        UNION ALL SELECT business_id,branch_id,variant_id,quantity FROM public.website_inventory_movements
        UNION ALL SELECT business_id,branch_id,variant_id,quantity FROM public.website_inventory_return_movements
      ) all_movements
      WHERE business_id=business GROUP BY business_id,branch_id,variant_id
    ) b
    LEFT JOIN public.inventory_cost_positions p
      ON p.business_id=b.business_id AND p.branch_id=b.branch_id AND p.variant_id=b.variant_id
    WHERE b.quantity<>coalesce(p.quantity_on_hand,0)
  ) q;
  SELECT count(*) INTO unvalued
    FROM public.inventory_cost_positions
   WHERE business_id=business AND valuation_status<>'valued';
  IF mismatches<>0 OR unvalued<>0 THEN
    RAISE EXCEPTION 'Opening-cost reconciliation failed: quantity mismatches %, unvalued positions %',mismatches,unvalued;
  END IF;
END
$opening_cost_reconciliation$;

-- New manual stock postings can provide an approved unit cost. Legacy callers remain
-- operational, but any positive movement without a cost is explicitly marked unvalued.
CREATE OR REPLACE FUNCTION public.post_stock_operation(
  _business_id uuid,_id uuid,_variant_id uuid,_branch_id uuid,_destination_branch_id uuid,
  _kind text,_quantity numeric,_reference text,_reason text,_approved_unit_cost numeric
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $function$
DECLARE previous public.stock_operations; balance numeric; required_role text;
BEGIN
  required_role:=CASE WHEN _kind IN ('opening','adjustment') THEN 'admin' ELSE 'staff' END;
  IF NOT public.has_business_role(_business_id,required_role)
     OR NOT public.can_access_branch(_business_id,_branch_id)
     OR (_destination_branch_id IS NOT NULL AND NOT public.can_access_branch(_business_id,_destination_branch_id)) THEN
    RAISE EXCEPTION 'Stock access denied';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(_business_id::text,0));
  SELECT * INTO previous FROM public.stock_operations WHERE id=_id;
  IF FOUND THEN
    IF previous.business_id=_business_id AND previous.actor_id=auth.uid()
       AND previous.variant_id=_variant_id AND previous.branch_id=_branch_id
       AND previous.destination_branch_id IS NOT DISTINCT FROM _destination_branch_id
       AND previous.kind=_kind AND previous.quantity=_quantity
       AND previous.reference=btrim(_reference) AND previous.reason=btrim(_reason)
       AND previous.approved_unit_cost IS NOT DISTINCT FROM _approved_unit_cost THEN
      RETURN _id;
    END IF;
    RAISE EXCEPTION 'Request identifier already used for different input';
  END IF;
  IF _quantity IS NULL OR _quantity<>round(_quantity,3) OR _quantity=0
     OR _quantity::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Invalid quantity'; END IF;
  IF _kind NOT IN ('opening','receive','adjustment','transfer')
     OR (_kind IN ('opening','receive','transfer') AND _quantity<=0)
     OR (_kind='transfer' AND (_destination_branch_id IS NULL OR _destination_branch_id=_branch_id))
     OR (_kind<>'transfer' AND _destination_branch_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid stock movement type or destination';
  END IF;
  IF _approved_unit_cost IS NOT NULL AND (
       _approved_unit_cost<=0 OR _approved_unit_cost<>round(_approved_unit_cost,2)
       OR _approved_unit_cost::text IN ('NaN','Infinity','-Infinity')
     ) THEN RAISE EXCEPTION 'Approved unit cost must be a positive amount with at most two decimals'; END IF;
  IF _approved_unit_cost IS NOT NULL AND NOT (
       _kind IN ('opening','receive','adjustment') AND _quantity>0
     ) THEN RAISE EXCEPTION 'Unit cost is only accepted for positive opening, receipt or adjustment movements'; END IF;
  IF NOT EXISTS(
    SELECT 1 FROM public.product_variants v
    JOIN public.products p ON p.business_id=v.business_id AND p.id=v.product_id
    WHERE v.id=_variant_id AND v.business_id=_business_id AND v.is_active AND p.is_active
  ) THEN RAISE EXCEPTION 'Active variant required'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.branches WHERE id=_branch_id AND business_id=_business_id AND is_active)
     OR (_destination_branch_id IS NOT NULL AND NOT EXISTS(
       SELECT 1 FROM public.branches WHERE id=_destination_branch_id AND business_id=_business_id AND is_active
     )) THEN RAISE EXCEPTION 'Active branch required'; END IF;
  IF _kind='opening' AND EXISTS(
    SELECT 1 FROM public.stock_movements WHERE business_id=_business_id AND branch_id=_branch_id AND variant_id=_variant_id
  ) THEN RAISE EXCEPTION 'Opening stock must precede other movements'; END IF;
  SELECT public.commerce_stock_balance(_business_id,_branch_id,_variant_id) INTO balance;
  IF balance + (CASE WHEN _kind='transfer' THEN -_quantity ELSE _quantity END) < 0 THEN
    RAISE EXCEPTION 'Insufficient stock';
  END IF;
  INSERT INTO public.stock_operations(
    id,business_id,variant_id,branch_id,destination_branch_id,kind,quantity,reference,reason,actor_id,approved_unit_cost
  ) VALUES(
    _id,_business_id,_variant_id,_branch_id,_destination_branch_id,_kind,_quantity,
    btrim(_reference),btrim(_reason),auth.uid(),_approved_unit_cost
  );
  INSERT INTO public.stock_movements(business_id,operation_id,branch_id,variant_id,quantity,kind,reference,reason,actor_id)
  VALUES(_business_id,_id,_branch_id,_variant_id,CASE WHEN _kind='transfer' THEN -_quantity ELSE _quantity END,
    _kind,btrim(_reference),btrim(_reason),auth.uid());
  IF _kind='transfer' THEN
    INSERT INTO public.stock_movements(business_id,operation_id,branch_id,variant_id,quantity,kind,reference,reason,actor_id)
    VALUES(_business_id,_id,_destination_branch_id,_variant_id,_quantity,_kind,btrim(_reference),btrim(_reason),auth.uid());
  END IF;
  RETURN _id;
END
$function$;

CREATE OR REPLACE FUNCTION public.post_stock_operation(
  _business_id uuid,_id uuid,_variant_id uuid,_branch_id uuid,_destination_branch_id uuid,
  _kind text,_quantity numeric,_reference text,_reason text
)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=public AS $function$
  SELECT public.post_stock_operation(
    _business_id,_id,_variant_id,_branch_id,_destination_branch_id,_kind,_quantity,_reference,_reason,NULL::numeric
  );
$function$;

CREATE OR REPLACE FUNCTION public.post_stock_request(_request jsonb)
RETURNS uuid LANGUAGE sql SECURITY INVOKER SET search_path=public AS $function$
  SELECT public.post_stock_operation(
    (_request->>'businessId')::uuid,(_request->>'id')::uuid,(_request->>'variantId')::uuid,
    (_request->>'branchId')::uuid,(_request->>'destinationBranchId')::uuid,
    _request->>'kind',(_request->>'quantity')::numeric,_request->>'reference',_request->>'reason',
    nullif(_request->>'approvedUnitCost','')::numeric
  );
$function$;

REVOKE ALL ON FUNCTION public.post_stock_operation(uuid,uuid,uuid,uuid,uuid,text,numeric,text,text,numeric) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_stock_operation(uuid,uuid,uuid,uuid,uuid,text,numeric,text,text,numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.post_stock_operation(uuid,uuid,uuid,uuid,uuid,text,numeric,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_stock_operation(uuid,uuid,uuid,uuid,uuid,text,numeric,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.post_stock_request(jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_stock_request(jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.record_inventory_cost_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $function$
DECLARE
  b uuid:=NEW.business_id;
  br uuid:=NEW.branch_id;
  v uuid:=NEW.variant_id;
  q numeric:=NEW.quantity;
  src_id uuid:=NEW.id;
  src_table text:=TG_TABLE_NAME;
  event_kind text;
  event_status text:='valued';
  event_value numeric:=0;
  unit_cost numeric;
  prior_balance numeric;
  p public.inventory_cost_positions%ROWTYPE;
  op public.stock_operations%ROWTYPE;
  d public.commerce_documents%ROWTYPE;
  line jsonb;
  original_unit_cost numeric;
  transfer_source uuid;
  event_actor uuid;
  zone text;
  now_balance numeric;
  movement_reason text;
BEGIN
  IF TG_TABLE_NAME='stock_movements' THEN
    SELECT * INTO op FROM public.stock_operations WHERE business_id=b AND id=NEW.operation_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Stock operation cost source is missing'; END IF;
    event_actor:=NEW.actor_id;
    movement_reason:=NEW.reason;
    IF op.kind='transfer' AND q<0 THEN
      event_kind:='transfer_out';
    ELSIF op.kind='transfer' AND q>0 THEN
      event_kind:='transfer_in';
    ELSIF q>0 AND op.kind='opening' THEN
      event_kind:='opening'; unit_cost:=op.approved_unit_cost;
    ELSIF q>0 AND op.kind='receive' THEN
      event_kind:='receipt'; unit_cost:=op.approved_unit_cost;
    ELSIF q>0 THEN
      event_kind:='positive_adjustment'; unit_cost:=op.approved_unit_cost;
    ELSE
      event_kind:='negative_adjustment';
    END IF;
  ELSIF TG_TABLE_NAME='commerce_stock_movements' THEN
    SELECT * INTO d FROM public.commerce_documents WHERE business_id=b AND id=NEW.document_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Commerce document cost source is missing'; END IF;
    event_actor:=NEW.actor_id;
    movement_reason:=d.kind||' '||d.id::text;
    CASE d.kind
      WHEN 'sale' THEN event_kind:='sale';
      WHEN 'goods_receipt' THEN
        event_kind:='receipt';
        SELECT value INTO line FROM jsonb_array_elements(d.lines) WHERE value->>'variantId'=v::text;
        IF line IS NOT NULL THEN
          unit_cost:=((line->>'price')::numeric*(line->>'quantity')::numeric-coalesce((line->>'discount')::numeric,0))
                     / nullif((line->>'quantity')::numeric,0);
        END IF;
      WHEN 'sale_return' THEN
        event_kind:='sales_return';
        SELECT e.unit_cost INTO original_unit_cost
          FROM public.commerce_stock_movements m
          JOIN public.inventory_cost_events e ON e.source_table='commerce_stock_movements'
            AND e.source_id=m.id AND e.event_type='sale' AND e.valuation_status='valued'
         WHERE m.business_id=b AND m.document_id=d.source_id AND m.variant_id=v
         ORDER BY e.event_at,e.id LIMIT 1;
        unit_cost:=original_unit_cost;
      WHEN 'purchase_return' THEN
        event_kind:='purchase_return';
        SELECT sum(abs(e.quantity_delta)*e.unit_cost)/nullif(sum(abs(e.quantity_delta)),0)
          INTO original_unit_cost
          FROM public.commerce_stock_movements m
          JOIN public.commerce_documents receipt ON receipt.business_id=m.business_id AND receipt.id=m.document_id
          JOIN public.inventory_cost_events e ON e.source_table='commerce_stock_movements'
            AND e.source_id=m.id AND e.event_type='receipt' AND e.valuation_status='valued'
         WHERE m.business_id=b AND receipt.source_id=d.source_id AND receipt.kind='goods_receipt'
           AND m.variant_id=v;
        unit_cost:=original_unit_cost;
      ELSE
        RAISE EXCEPTION 'Unsupported commerce stock costing event: %',d.kind;
    END CASE;
  ELSIF TG_TABLE_NAME='website_inventory_movements' THEN
    event_kind:='website_sale'; event_actor:=NULL; movement_reason:='Website stock acknowledgement';
  ELSIF TG_TABLE_NAME='website_inventory_return_movements' THEN
    event_kind:='website_return'; event_actor:=NULL; movement_reason:='Website accepted return';
    SELECT e.unit_cost INTO unit_cost
      FROM public.website_inventory_returns r
      JOIN public.website_inventory_movements wm
        ON wm.business_id=r.business_id AND wm.reservation_id=r.reservation_id
       AND wm.variant_id=v
      JOIN public.inventory_cost_events e
        ON e.source_table='website_inventory_movements' AND e.source_id=wm.id
       AND e.event_type='website_sale' AND e.valuation_status='valued'
     WHERE r.business_id=b AND r.id=NEW.return_id
     ORDER BY e.event_at,e.id LIMIT 1;
  ELSE
    RAISE EXCEPTION 'Unsupported inventory cost source table';
  END IF;

  SELECT timezone INTO zone FROM public.business_settings WHERE business_id=b;
  IF zone IS NULL OR NOT EXISTS(SELECT 1 FROM pg_timezone_names WHERE name=zone) THEN
    RAISE EXCEPTION 'Valid business timezone is required for inventory costing';
  END IF;

  now_balance:=public.commerce_stock_balance(b,br,v);
  prior_balance:=now_balance-q;
  INSERT INTO public.inventory_cost_positions(
    business_id,branch_id,variant_id,quantity_on_hand,inventory_value,valuation_status
  ) VALUES(b,br,v,prior_balance,0,CASE WHEN prior_balance=0 THEN 'valued' ELSE 'unvalued' END)
  ON CONFLICT(business_id,branch_id,variant_id) DO NOTHING;

  SELECT * INTO p FROM public.inventory_cost_positions
   WHERE business_id=b AND branch_id=br AND variant_id=v FOR UPDATE;

  IF p.quantity_on_hand<>prior_balance THEN
    event_status:='blocked';
  ELSIF p.valuation_status='blocked' THEN
    event_status:='blocked';
  ELSIF p.valuation_status='unvalued' THEN
    event_status:='unvalued';
  ELSE
    IF event_kind IN ('opening','receipt','positive_adjustment','sales_return','website_return','transfer_in') THEN
      IF event_kind='transfer_in' THEN
        SELECT sm.id INTO transfer_source
          FROM public.stock_movements sm
         WHERE sm.business_id=b AND sm.operation_id=NEW.operation_id
           AND sm.branch_id=(SELECT branch_id FROM public.stock_operations WHERE id=NEW.operation_id)
           AND sm.quantity<0
         ORDER BY sm.created_at,sm.id LIMIT 1;
        SELECT abs(e.value_delta),e.valuation_status
          INTO event_value,event_status
          FROM public.inventory_cost_events e
         WHERE e.source_table='stock_movements' AND e.source_id=transfer_source AND e.event_type='transfer_out';
        IF event_status='valued' AND q>0 THEN unit_cost:=event_value/q; ELSE event_status:='unvalued';event_value:=0; END IF;
      END IF;
      IF unit_cost IS NULL OR unit_cost<=0 THEN
        event_status:='unvalued'; event_value:=0;
      ELSIF event_status='valued' THEN
        IF event_kind<>'transfer_in' THEN event_value:=q*unit_cost; END IF;
      END IF;
    ELSIF event_kind IN ('sale','negative_adjustment','transfer_out','website_sale','purchase_return') THEN
      IF p.quantity_on_hand<abs(q) OR p.quantity_on_hand<=0 THEN
        event_status:='blocked';
      ELSE
        IF event_kind IN ('negative_adjustment','transfer_out','website_sale','sale') THEN
          unit_cost:=p.inventory_value/p.quantity_on_hand;
        END IF;
        IF unit_cost IS NULL OR unit_cost<=0 THEN
          event_status:='unvalued';
        ELSE
          event_value:=-(abs(q)*unit_cost);
          IF abs(q)=p.quantity_on_hand THEN event_value:=-p.inventory_value; END IF;
          IF abs(event_value)>p.inventory_value THEN event_status:='blocked';event_value:=0; END IF;
        END IF;
      END IF;
    ELSE
      event_status:='unvalued';
    END IF;
  END IF;

  IF event_status<>'valued' THEN event_value:=0;unit_cost:=NULL; END IF;

  INSERT INTO public.inventory_cost_events(
    business_id,branch_id,variant_id,event_type,source_table,source_id,
    quantity_delta,value_delta,unit_cost,valuation_status,event_date,event_at,actor_id,metadata
  ) VALUES(
    b,br,v,event_kind,src_table,src_id,q,event_value,unit_cost,event_status,
    (NEW.created_at AT TIME ZONE zone)::date,NEW.created_at,event_actor,
    jsonb_build_object('reference',NEW.reference,'reason',coalesce(movement_reason,''))
  );

  UPDATE public.inventory_cost_positions
     SET quantity_on_hand=now_balance,
         inventory_value=CASE WHEN event_status='valued' THEN greatest(0,inventory_value+event_value) ELSE inventory_value END,
         valuation_status=CASE WHEN event_status='valued' THEN valuation_status ELSE event_status END,
         updated_at=now()
   WHERE business_id=b AND branch_id=br AND variant_id=v;

  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.record_inventory_cost_event() FROM PUBLIC,anon,authenticated;

CREATE TRIGGER stock_movement_cost_event
  AFTER INSERT ON public.stock_movements
  FOR EACH ROW EXECUTE FUNCTION public.record_inventory_cost_event();
CREATE TRIGGER commerce_stock_movement_cost_event
  AFTER INSERT ON public.commerce_stock_movements
  FOR EACH ROW EXECUTE FUNCTION public.record_inventory_cost_event();
CREATE TRIGGER website_stock_movement_cost_event
  AFTER INSERT ON public.website_inventory_movements
  FOR EACH ROW EXECUTE FUNCTION public.record_inventory_cost_event();
CREATE TRIGGER website_stock_return_cost_event
  AFTER INSERT ON public.website_inventory_return_movements
  FOR EACH ROW EXECUTE FUNCTION public.record_inventory_cost_event();


-- Carry the already-captured physical-count cost price into approved positive adjustments.
ALTER TABLE public.inventory_count_adjustment_lines
  ADD COLUMN IF NOT EXISTS approved_unit_cost numeric(18,2)
  CHECK (approved_unit_cost IS NULL OR (approved_unit_cost > 0 AND approved_unit_cost::text NOT IN ('NaN','Infinity','-Infinity')));

DO $inventory_count_cost_handoff$
DECLARE
  body text;
  changed text;
BEGIN
  SELECT pg_get_functiondef('public.read_inventory_count_adjustment(uuid)'::regprocedure) INTO body;
  changed:=replace(body,
    '''current_quantity_at_prepare'', l.current_quantity_at_prepare',
    '''current_quantity_at_prepare'', l.current_quantity_at_prepare,
      ''approved_unit_cost'', l.approved_unit_cost');
  IF changed=body THEN RAISE EXCEPTION 'Could not add approved unit cost to inventory count review'; END IF;
  EXECUTE changed;

  SELECT pg_get_functiondef('public.prepare_inventory_count_adjustment(uuid)'::regprocedure) INTO body;
  changed:=replace(body,
    'l.system_quantity, l.physical_quantity',
    'l.system_quantity, l.physical_quantity, l.cost_price');
  changed:=replace(changed,
    'system_quantity, physical_quantity, delta, current_quantity_at_prepare',
    'system_quantity, physical_quantity, delta, current_quantity_at_prepare, approved_unit_cost');
  changed:=replace(changed,
    '_line.physical_quantity - _line.system_quantity, _current',
    '_line.physical_quantity - _line.system_quantity, _current, CASE WHEN _line.physical_quantity>_line.system_quantity THEN nullif(_line.cost_price,0) ELSE NULL END');
  IF changed=body OR position('l.cost_price' in changed)=0 OR position('approved_unit_cost' in changed)=0 THEN
    RAISE EXCEPTION 'Could not carry physical-count cost into adjustment preparation';
  END IF;
  EXECUTE changed;

  SELECT pg_get_functiondef('public.confirm_inventory_count_adjustment(uuid,text)'::regprocedure) INTO body;
  changed:=replace(body,
    'SELECT l.id, l.variant_id, l.delta',
    'SELECT l.id, l.variant_id, l.delta, l.approved_unit_cost');
  changed:=replace(changed,
    '''adjustment'', _line.delta, _reference, btrim(_reason)',
    '''adjustment'', _line.delta, _reference, btrim(_reason), _line.approved_unit_cost');
  IF changed=body OR position('_line.approved_unit_cost' in changed)=0 THEN
    RAISE EXCEPTION 'Could not pass approved physical-count cost to stock posting';
  END IF;
  EXECUTE changed;
END
$inventory_count_cost_handoff$;

