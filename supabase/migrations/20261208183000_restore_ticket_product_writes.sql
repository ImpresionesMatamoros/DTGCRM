-- The restored CRM granted reads but omitted the writes used by products.
-- Keep all mutations behind the restored ticket visibility policies.
do $$
begin
  if (select count(*) from pg_class
      where oid in ('public.productos'::regclass,'public.bitacora'::regclass,'public.tickets'::regclass)
        and relrowsecurity and not pg_has_role('authenticated',relowner,'USAGE')) <> 3
     or (select count(*) from pg_policies
         where schemaname='public' and permissive='RESTRICTIVE'
           and roles @> array['authenticated']::name[]
           and ((tablename in ('productos','bitacora') and policyname='visible_parent_ticket'
                  and cmd='ALL' and qual='crm_private.visible_ticket(ticket_id)'
                  and with_check='crm_private.visible_ticket(ticket_id)')
                or (tablename='tickets' and policyname='visible_ticket_update'
                    and cmd='UPDATE' and qual='crm_private.visible_ticket(id)'
                    and with_check='crm_private.same_visibility(id, visibility)'))) <> 3 then
    raise exception 'The restored ticket access policies are required';
  end if;
end;
$$;
grant insert (ticket_id, descripcion, cantidad, precio),
      update (descripcion, cantidad, precio), delete
on public.productos to authenticated;
grant insert (ticket_id, tipo, autor, payload) on public.bitacora to authenticated;
grant update (last_activity_at) on public.tickets to authenticated;
