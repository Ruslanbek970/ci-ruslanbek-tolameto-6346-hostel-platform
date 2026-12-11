-- Least-privilege roles and schema for campus-app (run once on the primary as postgres).
-- Passwords come from SSM Parameter Store as psql variables, never from this file:
--   psql -v admin_pw=... -v rw_pw=... -v ro_pw=... -v repl_pw=... -f pg-roles.sql
\set ON_ERROR_STOP on
SET password_encryption = 'scram-sha-256';

CREATE ROLE admin      LOGIN CREATEROLE              PASSWORD :'admin_pw';  -- schema owner, not used by the app
CREATE ROLE app_rw     LOGIN CONNECTION LIMIT 50     PASSWORD :'rw_pw';     -- the app: DML only
CREATE ROLE app_ro     LOGIN CONNECTION LIMIT 10     PASSWORD :'ro_pw';     -- reports / replica: read only
CREATE ROLE replicator LOGIN REPLICATION CONNECTION LIMIT 5 PASSWORD :'repl_pw';

CREATE DATABASE campus OWNER admin;
\connect campus

REVOKE ALL ON DATABASE campus FROM PUBLIC;
GRANT CONNECT ON DATABASE campus TO app_rw, app_ro;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO app_rw, app_ro;

-- tables are created by admin (the app's create_all() only finds them)
SET ROLE admin;
CREATE TABLE IF NOT EXISTS items (
    id              SERIAL PRIMARY KEY,
    title           VARCHAR(200) NOT NULL,
    description     TEXT NOT NULL,
    created_at      TIMESTAMP NOT NULL,
    attachment_key  VARCHAR(300),
    attachment_name VARCHAR(200),
    attachment_type VARCHAR(100)
);
GRANT SELECT, INSERT, UPDATE, DELETE ON items TO app_rw;
GRANT USAGE, SELECT ON SEQUENCE items_id_seq TO app_rw;
GRANT SELECT ON items TO app_ro;
ALTER DEFAULT PRIVILEGES FOR ROLE admin IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_rw;
ALTER DEFAULT PRIVILEGES FOR ROLE admin IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO app_rw;
ALTER DEFAULT PRIVILEGES FOR ROLE admin IN SCHEMA public GRANT SELECT ON TABLES TO app_ro;
RESET ROLE;

SELECT pg_create_physical_replication_slot('replica_1');
