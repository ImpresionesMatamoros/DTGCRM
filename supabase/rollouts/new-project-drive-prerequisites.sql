-- Run on a restored CRM using crm_private predicates before the historical
-- Google Workspace migrations. Leave any existing integration untouched.
create function public.is_active_member()
returns boolean language sql stable security definer set search_path='' as $$
  select crm_private.active_member()
$$;

create function public.is_admin()
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select from public.profiles where id=auth.uid() and active and role='admin')
$$;

create function public.ticket_is_visible_to_me(p_ticket uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select crm_private.visible_ticket(p_ticket)
$$;

revoke all on function public.is_active_member(), public.is_admin(), public.ticket_is_visible_to_me(uuid)
from public, anon, authenticated;
grant execute on function public.is_active_member(), public.is_admin(), public.ticket_is_visible_to_me(uuid)
to authenticated, service_role;

-- Direct access to current ticket attachments must match ticket visibility.
-- Retain active-staff access for existing named folders (client logos, feed,
-- and bug screenshots), whose references do not start with a ticket UUID.
create policy dtg_ticket_media_scope on storage.objects as restrictive for all to authenticated
using (
  case when bucket_id <> 'ticket-files' then true
  when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    then public.ticket_is_visible_to_me(((storage.foldername(name))[1])::uuid)
  else public.is_active_member() end
)
with check (
  case when bucket_id <> 'ticket-files' then true
  when (storage.foldername(name))[1] ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    then public.ticket_is_visible_to_me(((storage.foldername(name))[1])::uuid)
  else public.is_active_member() end
);
