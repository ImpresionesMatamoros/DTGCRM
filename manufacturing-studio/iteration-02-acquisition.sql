
-- Iteration 02: separate catalog pricing rules from purchasable variants and acquired costs.
alter table public.mfg_variants add column variant_kind text not null default 'concrete' check(variant_kind in ('concrete','legacy_price_group'));
update public.mfg_variants v set variant_kind='legacy_price_group' where exists(select 1 from public.mfg_offers o where o.variant_id=v.id and o.reference_only);
alter table public.mfg_offers add column sku_kind text not null default 'supplier' check(sku_kind in ('supplier','internal','reference'));
update public.mfg_offers set sku_kind='reference' where reference_only;
alter table public.mfg_offers add constraint mfg_reference_no_cost check(not reference_only or (pack_price is null and sku_kind='reference'));
create table public.mfg_price_groups(
 id uuid primary key default gen_random_uuid(),
 item_id uuid not null references public.mfg_items(id),
 supplier_id uuid not null references public.mfg_suppliers(id),
 group_label text not null,
 rules jsonb not null default '{}'::jsonb check(jsonb_typeof(rules)='object'),
 legacy_offer_id uuid unique references public.mfg_offers(id),
 created_at timestamptz not null default now(),
 unique(item_id,supplier_id,group_label)
);
insert into public.mfg_price_groups(item_id,supplier_id,group_label,rules,legacy_offer_id)
select v.item_id,o.supplier_id,v.variant_key,v.attributes,o.id from public.mfg_offers o join public.mfg_variants v on v.id=o.variant_id where o.reference_only;
alter table public.mfg_supplier_prices add column price_group_id uuid references public.mfg_price_groups(id);
alter table public.mfg_supplier_prices add column price_basis_qty numeric(16,6) check(price_basis_qty>0);
update public.mfg_supplier_prices p set price_group_id=g.id,price_basis_qty=1 from public.mfg_price_groups g where g.legacy_offer_id=p.offer_id;
create index mfg_price_group_item on public.mfg_price_groups(item_id);
create index mfg_price_group_supplier on public.mfg_price_groups(supplier_id);
create index mfg_supplier_price_group on public.mfg_supplier_prices(price_group_id);
create table public.mfg_cost_approvers(user_id uuid primary key references public.mfg_members(user_id));
insert into public.mfg_cost_approvers(user_id)
select m.user_id from public.mfg_members m join public.profiles p on p.id=m.user_id where p.role='admin' and p.active;
create table public.mfg_acquisition_quotes(
 id uuid primary key default gen_random_uuid(),
 source_price_id uuid not null references public.mfg_supplier_prices(id),
 price_group_id uuid not null references public.mfg_price_groups(id),
 variant_id uuid not null references public.mfg_variants(id),
 supplier_id uuid not null references public.mfg_suppliers(id),
 supplier_sku text,
 purchase_qty numeric(16,6) not null check(purchase_qty>0),
 source_currency text not null check(source_currency ~ '^[A-Z]{3}$'),
 source_unit_amount numeric(16,6) not null check(source_unit_amount>=0),
 source_basis_qty numeric(16,6) not null check(source_basis_qty>0),
 fx_native_per_usd numeric(16,6) not null check(fx_native_per_usd>0),
 tax_adjustment_native numeric(16,6) not null,
 shipping_usd numeric(16,6) not null check(shipping_usd>=0),
 other_usd numeric(16,6) not null check(other_usd>=0),
 verification_note text not null check(length(trim(verification_note))>=5),
 source_snapshot jsonb not null,
 landed_total_usd numeric(20,6) generated always as (round((purchase_qty*source_unit_amount/source_basis_qty+tax_adjustment_native)/fx_native_per_usd+shipping_usd+other_usd,6)) stored,
 landed_unit_usd numeric(20,6) generated always as (round(((purchase_qty*source_unit_amount/source_basis_qty+tax_adjustment_native)/fx_native_per_usd+shipping_usd+other_usd)/purchase_qty,6)) stored,
 created_by uuid not null default auth.uid() references public.mfg_members(user_id),
 created_at timestamptz not null default now(),
 check(purchase_qty*source_unit_amount/source_basis_qty+tax_adjustment_native>=0),
 check(source_currency<>'USD' or fx_native_per_usd=1)
);
alter table public.mfg_offers add column acquisition_quote_id uuid references public.mfg_acquisition_quotes(id);
create table public.mfg_acquisition_approvals(
 quote_id uuid primary key references public.mfg_acquisition_quotes(id),
 offer_id uuid not null references public.mfg_offers(id),
 approved_by uuid not null default auth.uid() references public.mfg_cost_approvers(user_id),
 approved_at timestamptz not null default now()
);
create index mfg_quote_variant on public.mfg_acquisition_quotes(variant_id);
create index mfg_quote_source on public.mfg_acquisition_quotes(source_price_id);
create index mfg_quote_group on public.mfg_acquisition_quotes(price_group_id);
create index mfg_quote_supplier on public.mfg_acquisition_quotes(supplier_id);
create index mfg_quote_created_by on public.mfg_acquisition_quotes(created_by);
create index mfg_offer_acquisition on public.mfg_offers(acquisition_quote_id);
create index mfg_approval_offer on public.mfg_acquisition_approvals(offer_id);
create index mfg_approval_actor on public.mfg_acquisition_approvals(approved_by);

do $pol$
declare t text;
begin
 foreach t in array array['mfg_price_groups','mfg_acquisition_quotes','mfg_acquisition_approvals','mfg_cost_approvers'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
  execute format('create policy mfg_read on public.%I for select to authenticated using (exists(select 1 from public.mfg_members where user_id=(select auth.uid())))',t);
 end loop;
end $pol$;
-- Groups and approvers are controlled by the catalog intake/admin workflow, not freely mutable.
grant insert on public.mfg_acquisition_quotes,public.mfg_acquisition_approvals to authenticated;
create policy mfg_quote_insert on public.mfg_acquisition_quotes for insert to authenticated
with check(created_by=(select auth.uid()) and exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
create policy mfg_approval_insert on public.mfg_acquisition_approvals for insert to authenticated
with check(approved_by=(select auth.uid()) and exists(select 1 from public.mfg_cost_approvers where user_id=(select auth.uid())));

create function public.mfg_validate_quote() returns trigger language plpgsql security invoker set search_path='' as $fn$
declare src public.mfg_supplier_prices; g public.mfg_price_groups; v public.mfg_variants; u text;
begin
 select * into strict src from public.mfg_supplier_prices where id=new.source_price_id;
 if src.price_group_id is null or src.price_basis_qty is null then raise exception 'La tarifa no tiene grupo o unidad de precio verificada'; end if;
 select * into strict g from public.mfg_price_groups where id=src.price_group_id;
 select * into strict v from public.mfg_variants where id=new.variant_id;
 select base_unit into strict u from public.mfg_items where id=v.item_id;
 if v.item_id<>g.item_id or v.variant_kind<>'concrete' then raise exception 'Selecciona una variante concreta del modelo'; end if;
 if src.minimum_quantity is not null and new.purchase_qty<src.minimum_quantity then raise exception 'Cantidad inferior al mínimo de la tarifa'; end if;
 if u in ('piece','sheet','pair') and new.purchase_qty<>trunc(new.purchase_qty) then raise exception 'La cantidad debe ser entera para esta unidad'; end if;
 if new.source_unit_amount<src.amount_min or new.source_unit_amount>src.amount_max then raise exception 'Precio elegido fuera del rango publicado'; end if;
 new.price_group_id=g.id; new.supplier_id=g.supplier_id; new.source_currency=src.currency; new.source_basis_qty=src.price_basis_qty;
 new.supplier_sku=nullif(trim(new.supplier_sku),'');
 if new.supplier_sku like 'REF:%' or new.supplier_sku like 'INT:%' then raise exception 'No uses una referencia interna como SKU del proveedor'; end if;
 new.source_snapshot=to_jsonb(src)||jsonb_build_object('group_label',g.group_label,'rules',g.rules,'base_unit',u,'variant_key',v.variant_key,'variant_attributes',v.attributes);
 new.created_at=now();
 return new;
end $fn$;
create trigger mfg_validate_quote before insert on public.mfg_acquisition_quotes for each row execute function public.mfg_validate_quote();

create function public.mfg_guard_variant() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if old.variant_kind='legacy_price_group' and (new.variant_kind<>old.variant_kind or new.item_id<>old.item_id or new.variant_key<>old.variant_key or new.attributes<>old.attributes) then raise exception 'Los grupos de precio son referencias, no variantes editables'; end if;
 if old.variant_kind<>new.variant_kind then raise exception 'No se puede cambiar el tipo de variante'; end if;
 if (new.item_id<>old.item_id or new.variant_key<>old.variant_key or new.attributes<>old.attributes) and exists(select 1 from public.mfg_acquisition_quotes where variant_id=old.id) then raise exception 'La variante ya tiene cotizaciones; crea una nueva variante si cambia su identidad'; end if;
 return new;
end $fn$;
create trigger mfg_guard_variant before update on public.mfg_variants for each row execute function public.mfg_guard_variant();

create function public.mfg_guard_offer() returns trigger language plpgsql security invoker set search_path='' as $fn$
declare k text; q public.mfg_acquisition_quotes; expected_sku text; protected boolean;
begin
 select variant_kind into strict k from public.mfg_variants where id=new.variant_id;
 if (k='legacy_price_group')<>new.reference_only then raise exception 'Un grupo de tarifa no es una oferta comprable'; end if;
 if TG_OP='UPDATE' then
  if old.reference_only<>new.reference_only or (old.reference_only and (new.variant_id<>old.variant_id or new.supplier_id<>old.supplier_id or new.supplier_sku<>old.supplier_sku)) then raise exception 'No se puede convertir una referencia de catálogo en una oferta'; end if;
  if old.acquisition_quote_id is not null and new.acquisition_quote_id is null then raise exception 'No se puede quitar la procedencia del costo aprobado'; end if;
 end if;
 protected=new.acquisition_quote_id is not null;
 if TG_OP='UPDATE' then protected=protected or old.acquisition_quote_id is not null; end if;
 if protected then
  if auth.uid() is null or not exists(select 1 from public.mfg_cost_approvers where user_id=auth.uid()) then raise exception 'Solo un aprobador puede cambiar el costo de adquisición'; end if;
  select * into strict q from public.mfg_acquisition_quotes where id=new.acquisition_quote_id;
  expected_sku=coalesce(q.supplier_sku,'INT:'||q.variant_id::text);
  if new.variant_id<>q.variant_id or new.supplier_id<>q.supplier_id or new.supplier_sku<>expected_sku or new.pack_qty<>q.purchase_qty or new.pack_price is distinct from q.landed_total_usd or new.reference_only or new.sku_kind<>(case when q.supplier_sku is null then 'internal' else 'supplier' end) then raise exception 'El costo debe coincidir con la adquisición aprobada'; end if;
 end if;
 return new;
end $fn$;
create trigger mfg_guard_offer before insert or update on public.mfg_offers for each row execute function public.mfg_guard_offer();
create function public.mfg_guard_recipe_line() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if new.offer_id is not null and exists(select 1 from public.mfg_offers where id=new.offer_id and reference_only) then raise exception 'Un grupo de precio no puede utilizarse directamente en producción'; end if;
 return new;
end $fn$;
create trigger mfg_guard_recipe_line before insert or update on public.mfg_recipe_lines for each row execute function public.mfg_guard_recipe_line();

create function public.mfg_create_acquisition(p_price_id uuid,p_variant_key text,p_attributes jsonb,p_supplier_sku text,p_quantity numeric,p_source_price numeric,p_fx numeric,p_tax_adjustment numeric,p_shipping numeric,p_other numeric,p_note text) returns uuid
language plpgsql security invoker set search_path='' as $fn$
declare src public.mfg_supplier_prices; g public.mfg_price_groups; v public.mfg_variants; qid uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.mfg_members where user_id=auth.uid()) then raise exception 'No autorizado'; end if;
 select * into strict src from public.mfg_supplier_prices where id=p_price_id;
 select * into strict g from public.mfg_price_groups where id=src.price_group_id;
 if length(trim(coalesce(p_variant_key,'')))<1 or p_variant_key= g.group_label then raise exception 'Describe la variante concreta, no el grupo de precio'; end if;
 if p_attributes is null or jsonb_typeof(p_attributes)<>'object' then raise exception 'Atributos inválidos'; end if;
 insert into public.mfg_variants(item_id,variant_key,attributes)
 values(g.item_id,trim(p_variant_key),p_attributes)
 on conflict(item_id,variant_key) do nothing;
 select * into strict v from public.mfg_variants where item_id=g.item_id and variant_key=trim(p_variant_key);
 if v.variant_kind<>'concrete' or (p_attributes<>'{}'::jsonb and v.attributes<>p_attributes) then raise exception 'La clave ya existe con otra identidad; selecciona su variante exacta'; end if;
 insert into public.mfg_acquisition_quotes(source_price_id,price_group_id,variant_id,supplier_id,supplier_sku,purchase_qty,source_currency,source_unit_amount,source_basis_qty,fx_native_per_usd,tax_adjustment_native,shipping_usd,other_usd,verification_note,source_snapshot)
 values(src.id,g.id,v.id,g.supplier_id,p_supplier_sku,p_quantity,src.currency,p_source_price,src.price_basis_qty,p_fx,p_tax_adjustment,p_shipping,p_other,p_note,'{}'::jsonb) returning id into qid;
 return qid;
end $fn$;
create function public.mfg_validate_approval() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if not exists(select 1 from public.mfg_offers where id=new.offer_id and acquisition_quote_id=new.quote_id) then raise exception 'La oferta no coincide con la adquisición'; end if;
 new.approved_at=now();
 return new;
end $fn$;
create trigger mfg_validate_approval before insert on public.mfg_acquisition_approvals for each row execute function public.mfg_validate_approval();
create function public.mfg_approve_acquisition(p_quote_id uuid) returns uuid
language plpgsql security invoker set search_path='' as $fn$
declare q public.mfg_acquisition_quotes; oid uuid; sku text; sk text; existing public.mfg_offers;
begin
 if auth.uid() is null or not exists(select 1 from public.mfg_cost_approvers where user_id=auth.uid()) then raise exception 'Solo un administrador autorizado puede aprobar'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_quote_id::text,0));
 select * into strict q from public.mfg_acquisition_quotes where id=p_quote_id;
 select offer_id into oid from public.mfg_acquisition_approvals where quote_id=q.id;
 if oid is not null then return oid; end if;
 sku=coalesce(q.supplier_sku,'INT:'||q.variant_id::text);
 sk=case when q.supplier_sku is null then 'internal' else 'supplier' end;
 select * into existing from public.mfg_offers where supplier_id=q.supplier_id and supplier_sku=sku;
 if existing.id is not null and existing.variant_id<>q.variant_id then raise exception 'Ese SKU ya corresponde a otra variante'; end if;
 insert into public.mfg_offers(variant_id,supplier_id,supplier_sku,sku_kind,pack_qty,pack_price,source_catalog_id,source_model,reference_only,acquisition_quote_id)
 values(q.variant_id,q.supplier_id,sku,sk,q.purchase_qty,q.landed_total_usd,(q.source_snapshot->>'catalog_id')::uuid,null,false,q.id)
 on conflict(supplier_id,supplier_sku) do update set pack_qty=excluded.pack_qty,pack_price=excluded.pack_price,sku_kind=excluded.sku_kind,source_catalog_id=excluded.source_catalog_id,acquisition_quote_id=excluded.acquisition_quote_id
 where public.mfg_offers.variant_id=excluded.variant_id and not public.mfg_offers.reference_only
 returning id into oid;
 if oid is null then raise exception 'La oferta corresponde a otra variante'; end if;
 insert into public.mfg_acquisition_approvals(quote_id,offer_id) values(q.id,oid);
 return oid;
end $fn$;
revoke all on function public.mfg_create_acquisition(uuid,text,jsonb,text,numeric,numeric,numeric,numeric,numeric,numeric,text) from public,anon;
revoke all on function public.mfg_approve_acquisition(uuid) from public,anon;
grant execute on function public.mfg_create_acquisition(uuid,text,jsonb,text,numeric,numeric,numeric,numeric,numeric,numeric,text) to authenticated;
grant execute on function public.mfg_approve_acquisition(uuid) to authenticated;
revoke all on function public.mfg_validate_quote(),public.mfg_guard_variant(),public.mfg_guard_offer(),public.mfg_guard_recipe_line(),public.mfg_validate_approval() from public,anon,authenticated;
