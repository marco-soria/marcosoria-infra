-- One database and one login role per app on the shared server (INF-D-004, VA-AR-003).
-- Run as the superuser inside the postgres container, passing the passwords as psql variables:
--   psql -U postgres -d postgres -v finguard_password=... -v vestalign_password=... -f bootstrap.sql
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

-- Roles: created when missing, then always brought to the expected attributes (never superusers).
SELECT 'CREATE ROLE finguard' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'finguard') \gexec
SELECT 'CREATE ROLE vestalign' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'vestalign') \gexec
ALTER ROLE finguard WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'finguard_password';
ALTER ROLE vestalign WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'vestalign_password';

-- Databases owned by their role (CREATE DATABASE cannot run in a transaction block, hence \gexec).
SELECT 'CREATE DATABASE finguard OWNER finguard' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'finguard') \gexec
SELECT 'CREATE DATABASE vestalign OWNER vestalign' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'vestalign') \gexec
ALTER DATABASE finguard OWNER TO finguard;
ALTER DATABASE vestalign OWNER TO vestalign;

-- No cross-database access: only the owner (and superusers) may connect.
REVOKE CONNECT, TEMPORARY ON DATABASE finguard FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE vestalign FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE postgres FROM PUBLIC;

-- pgvector for VestAlign only, created by the superuser before VestAlign's api starts.
\connect vestalign
CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;

-- Summary (Gate B2).
\connect postgres
SELECT rolname, rolcanlogin, rolsuper, rolcreatedb, rolcreaterole
FROM pg_roles WHERE rolname IN ('finguard', 'vestalign') ORDER BY rolname;
SELECT datname, pg_get_userbyid(datdba) AS owner, datacl
FROM pg_database WHERE datname IN ('finguard', 'vestalign') ORDER BY datname;
\connect finguard
SELECT current_database() AS database, count(*) AS vector_extensions FROM pg_extension WHERE extname = 'vector';
\connect vestalign
SELECT current_database() AS database, count(*) AS vector_extensions FROM pg_extension WHERE extname = 'vector';
