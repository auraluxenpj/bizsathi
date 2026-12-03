-- The matching-only import RPC is created by the later Supabase-layer migration.
-- Keep this grant change in the Supabase migration stage so CI applies it after creation.
REVOKE EXECUTE ON FUNCTION public.import_catalogue_branch_stock_matching_only(uuid, uuid, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_catalogue_branch_stock_matching_only(uuid, uuid, jsonb, boolean) TO authenticated, service_role;
