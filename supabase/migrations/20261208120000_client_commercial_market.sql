do $$
begin
  if not exists (
    select from pg_class
    where oid = 'public.clientes'::regclass and relrowsecurity
  ) or not exists (
    select from pg_policies
    where schemaname = 'public' and tablename = 'clientes'
      and policyname = 'limit_to_active_team' and permissive = 'RESTRICTIVE'
      and cmd = 'ALL' and roles = '{authenticated}'
      and qual = 'crm_private.active_member()'
      and with_check = 'crm_private.active_member()'
  ) then
    raise exception 'The CRM client active-team policy is required';
  end if;
end $$;

alter table public.clientes
  add column market text check (market in ('US', 'MX'));

-- Existing client RLS decides which active team members can edit the row.
grant update (market) on public.clientes to authenticated;
