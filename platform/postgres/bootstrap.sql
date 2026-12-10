-- One database and one login role per app on the shared server (INF-D-004, VA-AR-003, INF-D-027).
-- Run as the superuser inside the postgres container, passing the passwords as psql variables:
--   psql -U postgres -d postgres -v finguard_password=... -v vestalign_password=... -v veritier_password=... -f bootstrap.sql
-- Idempotent: a rerun with the same passwords changes nothing. ALTER ROLE sets the password on every run, so a rerun
-- with other values rotates them (docs/runbooks/v2-deploy.md, "Bootstrap").
\set ON_ERROR_STOP on

\if :{?finguard_password}
\else
  DO $$ BEGIN RAISE EXCEPTION 'Missing psql variable finguard_password (-v finguard_password=...)'; END $$;
\endif
\if :{?vestalign_password}
\else
  DO $$ BEGIN RAISE EXCEPTION 'Missing psql variable vestalign_password (-v vestalign_password=...)'; END $$;
\endif
\if :{?veritier_password}
\else
  DO $$ BEGIN RAISE EXCEPTION 'Missing psql variable veritier_password (-v veritier_password=...)'; END $$;
\endif

-- Roles: created when missing, then always brought to the expected attributes (never superusers).
SELECT 'CREATE ROLE finguard' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'finguard') \gexec
SELECT 'CREATE ROLE vestalign' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vestalign') \gexec
SELECT 'CREATE ROLE veritier' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'veritier') \gexec
ALTER ROLE finguard WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'finguard_password';
ALTER ROLE vestalign WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'vestalign_password';
ALTER ROLE veritier WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'veritier_password';

-- Databases owned by their role (CREATE DATABASE cannot run in a transaction block, hence \gexec).
SELECT 'CREATE DATABASE finguard OWNER finguard' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'finguard') \gexec
SELECT 'CREATE DATABASE vestalign OWNER vestalign' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'vestalign') \gexec
SELECT 'CREATE DATABASE veritier OWNER veritier' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'veritier') \gexec
ALTER DATABASE finguard OWNER TO finguard;
ALTER DATABASE vestalign OWNER TO vestalign;
ALTER DATABASE veritier OWNER TO veritier;

-- No cross-database access: only the owner (and superusers) may connect.
REVOKE CONNECT, TEMPORARY ON DATABASE finguard FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE vestalign FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE veritier FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE postgres FROM PUBLIC;

-- pgvector for VestAlign only, created by the superuser before VestAlign's api starts.
\connect vestalign
CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;

-- VeriTier: no extensions; schema public belongs to the owner only (pg_database_owner), not to PUBLIC.
\connect veritier
REVOKE ALL ON SCHEMA public FROM PUBLIC;

-- Summary (Gate B2).
\connect postgres
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls
FROM pg_roles WHERE rolname IN ('finguard', 'vestalign', 'veritier') ORDER BY rolname;
SELECT datname, pg_get_userbyid(datdba) AS owner, datacl
FROM pg_database WHERE datname IN ('finguard', 'vestalign', 'veritier') ORDER BY datname;
-- CONNECT matrix: each role may connect to its own database only.
SELECT r AS role, has_database_privilege(r, 'finguard', 'CONNECT') AS finguard,
       has_database_privilege(r, 'vestalign', 'CONNECT') AS vestalign,
       has_database_privilege(r, 'veritier', 'CONNECT') AS veritier
FROM unnest(ARRAY['finguard', 'vestalign', 'veritier']) AS r ORDER BY r;
\connect finguard
SELECT current_database() AS database, string_agg(extname, ', ' ORDER BY extname) AS extensions FROM pg_extension;
\connect vestalign
SELECT current_database() AS database, string_agg(extname, ', ' ORDER BY extname) AS extensions FROM pg_extension;
\connect veritier
SELECT current_database() AS database, string_agg(extname, ', ' ORDER BY extname) AS extensions,
       (SELECT nspacl FROM pg_namespace WHERE nspname = 'public') AS public_schema_acl
FROM pg_extension;
