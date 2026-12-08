alter table public.tickets
  add column currency text check (currency in ('USD', 'MXN'));

-- Requires the existing team-only INSERT and visibility-preserving UPDATE rules.
do $$
begin
  if not exists (select from pg_class where oid = 'public.tickets'::regclass and relrowsecurity)
    or not exists (select from pg_policies where schemaname = 'public' and tablename = 'tickets'
      and policyname = 'visible_ticket_insert' and permissive = 'RESTRICTIVE')
    or not exists (select from pg_policies where schemaname = 'public' and tablename = 'tickets'
      and policyname = 'visible_ticket_update' and permissive = 'RESTRICTIVE')
  then raise exception 'Ticket visibility policies required'; end if;
end $$;
grant insert (currency), update (currency) on public.tickets to authenticated;

-- Persist currency when the first document or payment is recorded. Historical
-- documents keep their snapshots. Legacy payments without a currency are USD.
create function crm_private.pin_ticket_currency() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  current_currency text;
  chosen_currency text;
begin
  select t.currency into current_currency
    from public.tickets t where t.id = new.ticket_id for update;
  if not found then raise exception 'Ticket no disponible'; end if;

  if tg_table_name = 'documentos' then
    chosen_currency := coalesce(new.pricing_snapshot->>'currency', 'USD');
    if current_currency is null and chosen_currency <> 'USD'
      and exists (select from public.pagos p where p.ticket_id = new.ticket_id)
    then raise exception 'Confirma la moneda de los pagos anteriores'; end if;
  else
    chosen_currency := coalesce(current_currency, 'USD');
  end if;

  if current_currency is not null and current_currency <> chosen_currency then
    raise exception 'La moneda del documento debe coincidir con la del ticket';
  end if;
  if current_currency is null then
    update public.tickets set currency = chosen_currency where id = new.ticket_id;
  end if;
  return new;
end;
$$;

create function crm_private.guard_ticket_currency() returns trigger
language plpgsql security invoker set search_path = '' as $$
begin
  if old.currency is not null and new.currency is distinct from old.currency and (
    new.currency is null
    or exists (select from public.pagos p where p.ticket_id = old.id)
    or exists (select from public.documentos d where d.ticket_id = old.id)
    or exists (select from public.productos p where p.ticket_id = old.id and p.precio is not null)
  ) then raise exception 'La moneda del ticket ya está fijada'; end if;
  if old.currency is null and new.currency is not null and (
    (new.currency <> 'USD' and exists (select from public.pagos p where p.ticket_id = old.id))
    or exists (select from public.documentos d where d.ticket_id = old.id
      and coalesce(d.pricing_snapshot->>'currency', 'USD') <> new.currency)
  ) then raise exception 'La moneda no coincide con el historial del ticket'; end if;
  return new;
end;
$$;
revoke execute on function crm_private.pin_ticket_currency(), crm_private.guard_ticket_currency() from public;
create trigger guard_ticket_currency before update of currency on public.tickets
  for each row execute function crm_private.guard_ticket_currency();
create trigger pin_ticket_currency_for_doc before insert on public.documentos
  for each row execute function crm_private.pin_ticket_currency();
create trigger pin_ticket_currency_for_payment before insert on public.pagos
  for each row execute function crm_private.pin_ticket_currency();
