-- Migration 017: Grant explicit schema, table, and sequence privileges in public to service_role.
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Why:
-- In Supabase, service_role has BYPASSRLS but is not a superuser. Tables created
-- without explicit service_role grants fail with ERROR 42501 (permission denied)
-- when Edge Functions (e.g. verify-edu-otp updating public.profiles) or trusted
-- backend jobs access them via SUPABASE_SERVICE_ROLE_KEY.

grant usage on schema public to service_role;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;
alter default privileges in schema public grant select, insert, update, delete on tables to service_role;
alter default privileges in schema public grant usage, select on sequences to service_role;
