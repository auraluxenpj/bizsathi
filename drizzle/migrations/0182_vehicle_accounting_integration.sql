-- 0182: controlled posting of vehicle income and operating activity into the existing ledger.
-- Uses accounting_vouchers/post_accounting_voucher; no parallel ledger or direct journal writes.

ALTER TABLE public.vehicle_activity_logs
  ADD CONSTRAINT vehicle_activity_business_id_id_key UNIQUE (business_id,id);

CREATE TABLE public.vehicle_accounting_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  activity_id uuid NOT NULL,
  voucher_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id,activity_id),
  UNIQUE (business_id,voucher_id),
  FOREIGN KEY (business_id,activity_id)
    REFERENCES public.vehicle_activity_logs(business_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id,voucher_id)
    REFERENCES public.accounting_vouchers(business_id,id) ON DELETE RESTRICT
);
ALTER TABLE public.vehicle_accounting_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_accounting_links FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.vehicle_accounting_links TO authenticated;
CREATE POLICY vehicle_accounting_links_read ON public.vehicle_accounting_links
  FOR SELECT TO authenticated USING (public.has_permission(business_id,'expenses.view'));
CREATE TRIGGER vehicle_accounting_links_audit
  AFTER INSERT ON public.vehicle_accounting_links
  FOR EACH ROW EXECUTE FUNCTION public.audit_row();

-- The existing voucher validator already supports other_income/income_other,
-- but the journal-source guard omitted income_other. Allow only that income
-- account here; all other existing account restrictions remain unchanged.
CREATE OR REPLACE FUNCTION public.guard_voucher_journal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v public.accounting_vouchers;
BEGIN
  SELECT * INTO v FROM public.accounting_vouchers WHERE id=NEW.source_id;
  IF NEW.source_type='voucher' THEN
    IF v.id IS NULL OR v.business_id<>NEW.business_id OR v.branch_id<>NEW.branch_id
       OR v.period_id<>NEW.period_id OR v.voucher_date<>NEW.entry_date
       OR v.actor_id<>NEW.actor_id
       OR NEW.account_code NOT IN ('bank','wallet','expense_rent','expense_utilities','expense_operating','income_other') THEN
      RAISE EXCEPTION 'Invalid voucher journal source';
    END IF;
  ELSIF v.id IS NOT NULL THEN
    RAISE EXCEPTION 'Reserved voucher source identifier';
  END IF;
  IF NEW.debit::text IN ('NaN','Infinity','-Infinity') OR NEW.credit::text IN ('NaN','Infinity','-Infinity') THEN
    RAISE EXCEPTION 'Finite amounts required';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.guard_voucher_journal() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.post_vehicle_activity_voucher(
  _business_id uuid,
  _activity_id uuid,
  _payment_account text DEFAULT 'bank'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=public
AS $$
DECLARE
  a public.vehicle_activity_logs;
  v public.vehicle_records;
  p public.financial_periods;
  existing_voucher uuid;
  new_voucher uuid;
  voucher_kind text;
  voucher_lines jsonb;
  voucher_reference text;
  voucher_reason text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
  IF _payment_account NOT IN ('bank','wallet') THEN RAISE EXCEPTION 'Choose Bank or Digital wallet'; END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(_business_id::text||':'||_activity_id::text,0));
  SELECT voucher_id INTO existing_voucher
  FROM public.vehicle_accounting_links
  WHERE business_id=_business_id AND activity_id=_activity_id;
  IF FOUND THEN RETURN existing_voucher; END IF;

  SELECT * INTO a FROM public.vehicle_activity_logs
  WHERE business_id=_business_id AND id=_activity_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle activity not found'; END IF;
  IF a.amount<=0 THEN RAISE EXCEPTION 'Only positive amounts can be posted'; END IF;
  IF a.activity_type NOT IN ('income','fuel','charging','service','repair','other') THEN
    RAISE EXCEPTION 'Trips are operational logs; only income and expense activities can be posted';
  END IF;
  SELECT * INTO v FROM public.vehicle_records
  WHERE business_id=_business_id AND id=a.vehicle_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle branch could not be verified'; END IF;
  SELECT * INTO p FROM public.financial_periods
  WHERE business_id=_business_id AND status='open'
    AND a.activity_date BETWEEN start_date AND end_date
  ORDER BY start_date DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'An open financial period covering the activity date is required'; END IF;

  IF a.activity_type='income' THEN
    voucher_kind:='other_income';
    voucher_lines:=jsonb_build_array(
      jsonb_build_object('account',_payment_account,'debit',a.amount::text,'credit','0'),
      jsonb_build_object('account','income_other','debit','0','credit',a.amount::text)
    );
  ELSE
    voucher_kind:='expense';
    voucher_lines:=jsonb_build_array(
      jsonb_build_object('account','expense_operating','debit',a.amount::text,'credit','0'),
      jsonb_build_object('account',_payment_account,'debit','0','credit',a.amount::text)
    );
  END IF;

  voucher_reference:='VEH-'||replace(a.id::text,'-','');
  voucher_reason:=left(
    'Vehicle '||a.activity_type||' · '||coalesce(nullif(btrim(a.description),''),v.registration_number),
    2000
  );
  new_voucher:=public.post_accounting_voucher(jsonb_build_object(
    'id',a.id,
    'businessId',_business_id,
    'branchId',v.branch_id,
    'periodId',p.id,
    'date',a.activity_date,
    'reference',voucher_reference,
    'reason',voucher_reason,
    'kind',voucher_kind,
    'lines',voucher_lines
  ));

  INSERT INTO public.vehicle_accounting_links(business_id,activity_id,voucher_id,created_by)
  VALUES (_business_id,_activity_id,new_voucher,auth.uid())
  ON CONFLICT (business_id,activity_id) DO NOTHING;

  SELECT voucher_id INTO existing_voucher
  FROM public.vehicle_accounting_links
  WHERE business_id=_business_id AND activity_id=_activity_id;
  IF existing_voucher IS DISTINCT FROM new_voucher THEN
    RAISE EXCEPTION 'Vehicle activity is already linked to a different voucher';
  END IF;
  RETURN new_voucher;
END $$;
REVOKE ALL ON FUNCTION public.post_vehicle_activity_voucher(uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_vehicle_activity_voucher(uuid,uuid,text) TO authenticated;

COMMENT ON TABLE public.vehicle_accounting_links IS
  'One-to-one link from eligible vehicle income/operating activity to an immutable accounting voucher. Corrections require the existing voucher reversal workflow.';
