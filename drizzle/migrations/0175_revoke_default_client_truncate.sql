-- 0175: prevent future BizSathi public tables created by postgres from
-- inheriting client TRUNCATE. Existing table grants are handled by 0173.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE TRUNCATE ON TABLES FROM anon, authenticated;
