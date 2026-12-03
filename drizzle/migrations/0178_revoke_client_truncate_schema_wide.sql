-- 0178: make the client TRUNCATE prohibition exhaustive for all current
-- public tables, including legacy/draft tables absent from production today.
REVOKE TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
