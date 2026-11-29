-- AURALUXE is the source of truth for product size lists.
-- BizSathi catalogue writes may still create/update products and SKUs, but any
-- size values coming from forms, CSV, or Google Sheets are ignored. Only the
-- trusted inbound AURALUXE catalogue RPC may update catalogue_sizes.
CREATE OR REPLACE FUNCTION public.guard_auraluxe_size_authority()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  -- 0114 marks the trusted inbound AURALUXE RPC within this transaction.
  -- Require the service role as well as the marker; ordinary BizSathi callers
  -- cannot use this path to replace or clear the AURALUXE-managed size list.
  IF current_setting('app.catalogue_sync_origin', true) = 'auraluxe'
     AND coalesce(auth.role(), '') = 'service_role'
     AND auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- New BizSathi-created products start with no sizes until AURALUXE syncs them.
    NEW.catalogue_sizes := '{}'::text[];
    RETURN NEW;
  END IF;

  IF NEW.catalogue_sizes IS DISTINCT FROM OLD.catalogue_sizes THEN
    -- Ignore incoming size values without blocking the rest of the catalogue
    -- update. Existing size labels and order remain exactly as stored.
    NEW.catalogue_sizes := OLD.catalogue_sizes;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_auraluxe_size_authority ON public.products;
CREATE TRIGGER guard_auraluxe_size_authority
BEFORE INSERT OR UPDATE OF catalogue_sizes ON public.products
FOR EACH ROW EXECUTE FUNCTION public.guard_auraluxe_size_authority();

COMMENT ON FUNCTION public.guard_auraluxe_size_authority() IS
'Keeps product size lists AURALUXE-owned. BizSathi forms and imports cannot create or alter sizes; only the service-role AURALUXE catalogue RPC marked with app.catalogue_sync_origin=auraluxe may sync them.';
