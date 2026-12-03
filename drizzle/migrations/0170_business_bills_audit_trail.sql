-- 0170: retain an immutable before/after audit snapshot for bill-gallery metadata.
-- Storage object deletion remains an application workflow; this trigger does not delete files.
DO $$
BEGIN
  IF to_regclass('public.business_bills') IS NULL THEN
    RAISE EXCEPTION 'Required bill-gallery table public.business_bills is missing';
  END IF;
END $$;
DROP TRIGGER IF EXISTS business_bills_audit ON public.business_bills;
CREATE TRIGGER business_bills_audit
AFTER INSERT OR UPDATE OR DELETE ON public.business_bills
FOR EACH ROW EXECUTE FUNCTION public.audit_row();
