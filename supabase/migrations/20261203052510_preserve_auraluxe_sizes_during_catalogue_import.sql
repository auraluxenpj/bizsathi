DO $migration$
DECLARE
  v_definition text;
  v_old text := 'SET name=v_name,category=v_category,catalogue_sizes=v_sizes,updated_at=now()';
  v_new text := 'SET name=v_name,category=v_category,updated_at=now()';
BEGIN
  SELECT pg_get_functiondef('public.import_catalogue_branch_stock(uuid,uuid,jsonb,boolean)'::regprocedure)
    INTO v_definition;
  IF position(v_old in v_definition)=0 THEN
    RAISE EXCEPTION 'Expected catalogue import update clause was not found; migration stopped without changing the function';
  END IF;
  v_definition := replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END
$migration$;
