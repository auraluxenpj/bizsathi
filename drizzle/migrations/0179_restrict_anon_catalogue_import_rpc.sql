-- 0179: catalogue stock import is authenticated server functionality only.
-- The server function is protected by requireSupabaseAuth; anonymous RPC execution
-- is not needed and should not be exposed through the Supabase Data API.
REVOKE EXECUTE ON FUNCTION public.import_catalogue_branch_stock_matching_only(uuid, uuid, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_catalogue_branch_stock_matching_only(uuid, uuid, jsonb, boolean) TO authenticated, service_role;
