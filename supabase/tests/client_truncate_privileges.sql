-- Client roles must never hold table-level TRUNCATE in the application schema.
-- RLS does not apply to TRUNCATE, so this is checked independently of policies.
DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT n.nspname AS schema_name, c.relname AS table_name
    FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relkind IN ('r','p')
  LOOP
    IF has_table_privilege('anon', format('%I.%I',t.schema_name,t.table_name), 'TRUNCATE')
       OR has_table_privilege('authenticated', format('%I.%I',t.schema_name,t.table_name), 'TRUNCATE') THEN
      RAISE EXCEPTION 'Unsafe client TRUNCATE privilege remains on %.%',t.schema_name,t.table_name;
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM pg_default_acl d
    JOIN pg_namespace n ON n.oid=d.defaclnamespace
    CROSS JOIN LATERAL aclexplode(d.defaclacl) x
    JOIN pg_roles r ON r.oid=x.grantee
    WHERE d.defaclrole='postgres'::regrole
      AND n.nspname='public' AND d.defaclobjtype='r'
      AND r.rolname IN ('anon','authenticated')
      AND x.privilege_type='TRUNCATE'
  ) THEN
    RAISE EXCEPTION 'Unsafe default client TRUNCATE privilege remains for future public tables';
  END IF;
END $$;

SELECT 'CLIENT TRUNCATE PRIVILEGE TESTS PASSED' AS result;
