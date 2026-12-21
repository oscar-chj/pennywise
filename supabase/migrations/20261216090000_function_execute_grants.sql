-- 20261216090000_function_execute_grants.sql
-- Postgres grants EXECUTE on every new function to PUBLIC, and Supabase's stock
-- default privileges additionally grant it to anon. Revoking only from PUBLIC,
-- as the earlier migrations did, therefore leaves anon able to reach every
-- public RPC through PostgREST.
--
-- Every function here is SECURITY INVOKER and filters on auth.uid(), which is
-- null for anon, so they already fail closed. This migration is defence in
-- depth: no function in public should be reachable without a real user.
--
-- service_role keeps EXECUTE on purpose. It is the platform admin key, bypasses
-- RLS on direct table access anyway, and revoking it here would protect nothing.
--
-- Note for future migrations: ALTER DEFAULT PRIVILEGES cannot remove the
-- built-in PUBLIC grant on functions, so a new function is anon-reachable until
-- it explicitly runs `revoke execute on function ... from public, anon`. The
-- assertion at the bottom of this file is the pattern to copy; Supabase local
-- also exposes `npx supabase test db` if this ever grows into a suite.

revoke execute on all functions in schema public from public;
revoke execute on all functions in schema public from anon;

-- Trigger functions do not need EXECUTE to fire, and none of these are meant to
-- be called by an anonymous client.
grant execute on all functions in schema public to authenticated, service_role;

-- Fail the migration rather than quietly shipping anon-reachable RPCs.
do $$
declare
  leaked integer;
  names  text;
begin
  select count(*), string_agg(distinct routine_name, ', ' order by routine_name)
    into leaked, names
    from information_schema.routine_privileges
   where routine_schema = 'public'
     and privilege_type = 'EXECUTE'
     and grantee in ('anon', 'PUBLIC');

  if leaked > 0 then
    raise exception 'EXECUTE still granted to anon/PUBLIC on: %', names;
  end if;
end
$$;
