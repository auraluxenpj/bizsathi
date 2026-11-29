-- AURALUXE is the source of truth for product size lists.
-- Until the authenticated size-only AURALUXE sync is enabled, no BizSathi write
-- path (including CSV, Google Sheets, or direct form edits) may change sizes.
CREATE OR REPLACE FUNCTION public.guard_auraluxe_size_authority()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF coalesce(array_length(NEW.catalogue_sizes, 1), 0) > 0 THEN
      RAISE EXCEPTION 'Product sizes are managed in AURALUXE. Import or create the product without sizes, then sync sizes from AURALUXE.';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.catalogue_sizes IS DISTINCT FROM OLD.catalogue_sizes THEN
    RAISE EXCEPTION 'Product sizes are managed in AURALUXE. BizSathi imports and edits cannot change the size list.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_auraluxe_size_authority ON public.products;
CREATE TRIGGER guard_auraluxe_size_authority
BEFORE INSERT OR UPDATE OF catalogue_sizes ON public.products
FOR EACH ROW EXECUTE FUNCTION public.guard_auraluxe_size_authority();

COMMENT ON FUNCTION public.guard_auraluxe_size_authority() IS
'Protects AURALUXE-owned size lists from BizSathi forms, CSV imports, and Google Sheets imports. A future authenticated AURALUXE size-sync migration may add a narrowly scoped bypass.';
