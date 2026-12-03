-- 0174: audit changes to the rental workspace's own metadata row.
-- rental_private.audit_row() expects a workspace_id column; rental_workspaces
-- identifies its workspace by id, so it needs this table-specific adapter.
CREATE OR REPLACE FUNCTION rental_private.audit_workspace_row()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.rental_audit_events(
    workspace_id, actor_id, entity_table, entity_id, action, before_data, after_data
  )
  VALUES (
    NEW.id, auth.uid(), TG_TABLE_NAME, NEW.id, TG_OP, to_jsonb(OLD), to_jsonb(NEW)
  );
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION rental_private.audit_workspace_row() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS rental_workspaces_audit ON public.rental_workspaces;
CREATE TRIGGER rental_workspaces_audit
AFTER UPDATE ON public.rental_workspaces
FOR EACH ROW EXECUTE FUNCTION rental_private.audit_workspace_row();
