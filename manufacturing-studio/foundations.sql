
-- Manufacturing Studio v0.1. Isolated staging module; no changes to CRM data.
create table public.mfg_members (
 user_id uuid primary key references auth.users(id) on delete cascade,
 created_at timestamptz not null default now()
);
insert into public.mfg_members(user_id) select id from public.profiles where active is true;
alter table public.mfg_members enable row level security;
revoke all on public.mfg_members from public, anon, authenticated;
grant select on public.mfg_members to authenticated;
create policy mfg_members_self on public.mfg_members for select to authenticated using (user_id=(select auth.uid()));

create table public.mfg_suppliers (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name))>0), website text, notes text, created_at timestamptz not null default now()
);
create unique index mfg_suppliers_name on public.mfg_suppliers(lower(trim(name)));
create table public.mfg_catalogs (
 id uuid primary key default gen_random_uuid(), supplier_id uuid not null references public.mfg_suppliers,
 filename text not null, storage_path text not null unique, format text not null,
 status text not null default 'received' check(status in ('received','review','imported','partial')),
 created_at timestamptz not null default now(), created_by uuid default auth.uid()
);
create table public.mfg_items (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name))>0),
 category text not null default 'Other', base_unit text not null default 'piece' check(base_unit in ('piece','sheet','pair','ft','sqft','in','sqin','ml','g')),
 specifications jsonb not null default '{}' check(jsonb_typeof(specifications)='object'),
 image_path text, source_supplier_id uuid references public.mfg_suppliers, source_product_key text,
 created_at timestamptz not null default now(), unique(source_supplier_id,source_product_key)
);
create table public.mfg_variants (
 id uuid primary key default gen_random_uuid(), item_id uuid not null references public.mfg_items,
 variant_key text not null default 'Standard', attributes jsonb not null default '{}' check(jsonb_typeof(attributes)='object'),
 image_path text, unique(item_id,variant_key)
);
create table public.mfg_offers (
 id uuid primary key default gen_random_uuid(), variant_id uuid not null references public.mfg_variants,
 supplier_id uuid not null references public.mfg_suppliers, supplier_sku text not null check(length(trim(supplier_sku))>0),
 pack_qty numeric(16,6) not null default 1 check(pack_qty>0),
 pack_price numeric(16,6) check(pack_price>=0), currency text not null default 'USD' check(currency='USD'),
 source_catalog_id uuid references public.mfg_catalogs, updated_at timestamptz not null default now(),
 unique(supplier_id,supplier_sku)
);
create table public.mfg_cost_history (
 id bigint generated always as identity primary key, offer_id uuid not null references public.mfg_offers,
 pack_qty numeric(16,6) not null, pack_price numeric(16,6), captured_at timestamptz not null default now()
);
create table public.mfg_processes (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name))>0),
 rate_unit text not null default 'operation' check(rate_unit in ('operation','minute','hour','sqft','sqin','piece')),
 unit_cost numeric(16,6) check(unit_cost>=0), notes text
);
create table public.mfg_products (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name))>0),
 commercial_product_ref text, batch_qty numeric(16,6) not null default 1 check(batch_qty>0),
 overhead_pct numeric(8,3) not null default 0 check(overhead_pct>=0),
 notes text, created_at timestamptz not null default now()
);
create table public.mfg_recipe_lines (
 id uuid primary key default gen_random_uuid(), product_id uuid not null references public.mfg_products,
 offer_id uuid references public.mfg_offers, process_id uuid references public.mfg_processes,
 quantity numeric(16,6) not null check(quantity>0), basis text not null default 'unit' check(basis in ('unit','batch')),
 waste_pct numeric(8,3) not null default 0 check(waste_pct>=0),
 check((offer_id is null)<>(process_id is null))
);
create table public.mfg_catalog_rows (
 id uuid primary key default gen_random_uuid(), catalog_id uuid not null references public.mfg_catalogs,
 row_no integer not null check(row_no>0), data jsonb not null check(jsonb_typeof(data)='object'),
 status text not null default 'pending' check(status in ('pending','accepted','rejected')),
 offer_id uuid references public.mfg_offers, unique(catalog_id,row_no)
);
create index mfg_variant_item on public.mfg_variants(item_id);
create index mfg_offer_variant on public.mfg_offers(variant_id);
create index mfg_lines_product on public.mfg_recipe_lines(product_id);
create index mfg_rows_catalog on public.mfg_catalog_rows(catalog_id);
create index mfg_history_offer on public.mfg_cost_history(offer_id,captured_at desc);
create index mfg_offer_catalog on public.mfg_offers(source_catalog_id);
create index mfg_catalog_supplier on public.mfg_catalogs(supplier_id);
create index mfg_offer_supplier on public.mfg_offers(supplier_id);
create index mfg_item_source_supplier on public.mfg_items(source_supplier_id);
create index mfg_line_offer on public.mfg_recipe_lines(offer_id);
create index mfg_line_process on public.mfg_recipe_lines(process_id);
create index mfg_row_offer on public.mfg_catalog_rows(offer_id);
do $policies$
declare t text;
begin
 foreach t in array array['mfg_suppliers','mfg_catalogs','mfg_items','mfg_variants','mfg_offers','mfg_cost_history','mfg_processes','mfg_products','mfg_recipe_lines','mfg_catalog_rows'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select,insert,update on public.%I to authenticated',t);
  execute format('create policy mfg_read on public.%I for select to authenticated using (exists (select 1 from public.mfg_members where user_id=(select auth.uid())))',t);
  execute format('create policy mfg_insert on public.%I for insert to authenticated with check (exists (select 1 from public.mfg_members where user_id=(select auth.uid())))',t);
  execute format('create policy mfg_update on public.%I for update to authenticated using (exists (select 1 from public.mfg_members where user_id=(select auth.uid()))) with check (exists (select 1 from public.mfg_members where user_id=(select auth.uid())))',t);
 end loop;
end $policies$;
-- Append-only history, written by an invoker trigger. Direct INSERT is allowed to members
-- to let invoker trigger work; updates/deletes are denied. A later audit hardening can restrict insertion.
revoke update on public.mfg_cost_history from authenticated;
grant usage,select on sequence public.mfg_cost_history_id_seq to authenticated;
create function public.mfg_track_cost() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 new.updated_at=now();
 if TG_OP='INSERT' then
  insert into public.mfg_cost_history(offer_id,pack_qty,pack_price) values(new.id,new.pack_qty,new.pack_price);
 elsif old.pack_price is distinct from new.pack_price or old.pack_qty is distinct from new.pack_qty then
  insert into public.mfg_cost_history(offer_id,pack_qty,pack_price) values(new.id,new.pack_qty,new.pack_price);
 end if;
 return new;
end $fn$;
-- AFTER trigger ensures the FK target already exists.
create trigger mfg_cost_change after insert or update of pack_price,pack_qty on public.mfg_offers for each row execute function public.mfg_track_cost();
-- Costs are derived, never silently zero when an ingredient is unknown.
create view public.mfg_product_costs with (security_invoker=true) as
select p.id,p.name,p.batch_qty,p.overhead_pct,count(l.id) as line_count,
 count(l.id) filter(where (case when l.offer_id is not null then o.pack_price else pr.unit_cost end) is null) as missing_costs,
 case when count(l.id)=0 or count(l.id) filter(where (case when l.offer_id is not null then o.pack_price else pr.unit_cost end) is null)>0 then null
 else round(sum((case when l.offer_id is not null then o.pack_price/o.pack_qty else pr.unit_cost end)*l.quantity*(1+l.waste_pct/100)*(case when l.basis='unit' then p.batch_qty else 1 end))*(1+p.overhead_pct/100)/p.batch_qty,6) end as unit_cost
from public.mfg_products p left join public.mfg_recipe_lines l on l.product_id=p.id
left join public.mfg_offers o on o.id=l.offer_id left join public.mfg_processes pr on pr.id=l.process_id group by p.id;
revoke all on public.mfg_product_costs from public,anon,authenticated;
grant select on public.mfg_product_costs to authenticated;

-- Import only reviewed CSV rows. Existing SKU updates its offer; no guessing across suppliers.
create function public.mfg_accept_catalog_row(p_row uuid) returns uuid language plpgsql security invoker set search_path='' as $fn$
declare r public.mfg_catalog_rows; c public.mfg_catalogs; d jsonb; oid uuid; iid uuid; vid uuid; sku text; product_key text; pname text; qty numeric; price numeric; u text; attrs jsonb;
begin
 select * into strict r from public.mfg_catalog_rows where id=p_row for update;
 if r.status='accepted' then return r.offer_id; end if;
 if r.status<>'pending' then raise exception 'Row is not pending'; end if;
 select * into strict c from public.mfg_catalogs where id=r.catalog_id;
 d=r.data; sku=trim(coalesce(d->>'sku','')); pname=trim(coalesce(d->>'name','')); product_key=coalesce(nullif(trim(d->>'product_key'),''),sku);
 if sku='' or pname='' then raise exception 'Name and supplier SKU required'; end if;
 qty=coalesce(nullif(d->>'pack_qty','')::numeric,1); price=nullif(d->>'pack_price','')::numeric;
 if qty<=0 or price<0 then raise exception 'Invalid purchase quantity or price'; end if;
 u=coalesce(nullif(d->>'base_unit',''),'piece');
 attrs=coalesce(d->'attributes','{}'::jsonb);
 select id,variant_id into oid,vid from public.mfg_offers where supplier_id=c.supplier_id and supplier_sku=sku for update;
 if oid is null then
  insert into public.mfg_items(name,category,base_unit,source_supplier_id,source_product_key,specifications)
  values(pname,coalesce(nullif(d->>'category',''),'Other'),u,c.supplier_id,product_key,coalesce(d->'specifications','{}'::jsonb))
  on conflict(source_supplier_id,source_product_key) do nothing;
  select id into strict iid from public.mfg_items where source_supplier_id=c.supplier_id and source_product_key=product_key and base_unit=u;
  insert into public.mfg_variants(item_id,variant_key,attributes) values(iid,sku,attrs)
  on conflict(item_id,variant_key) do update set attributes=excluded.attributes returning id into vid;
  insert into public.mfg_offers(variant_id,supplier_id,supplier_sku,pack_qty,pack_price,source_catalog_id)
  values(vid,c.supplier_id,sku,qty,price,c.id) returning id into oid;
 else
  if not exists(select 1 from public.mfg_variants v join public.mfg_items i on i.id=v.item_id where v.id=vid and i.base_unit=u) then raise exception 'Existing SKU has a different base unit'; end if;
  -- Missing price in a new catalog does not erase a known price.
  if price is not null then update public.mfg_offers set pack_qty=qty,pack_price=price,source_catalog_id=c.id,updated_at=now() where id=oid; end if;
 end if;
 update public.mfg_catalog_rows set status='accepted',offer_id=oid where id=r.id;
 update public.mfg_catalogs set status=case when exists(select 1 from public.mfg_catalog_rows where catalog_id=c.id and status='pending') then 'partial' else 'imported' end where id=c.id;
 return oid;
end $fn$;
revoke all on function public.mfg_accept_catalog_row(uuid) from public,anon;
grant execute on function public.mfg_accept_catalog_row(uuid) to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('dtg-mfg-private','dtg-mfg-private',false,52428800,array['application/pdf','text/csv','text/plain','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/octet-stream','image/jpeg','image/png','image/webp']);
create policy mfg_storage_read on storage.objects for select to authenticated using(bucket_id='dtg-mfg-private' and exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
create policy mfg_storage_insert on storage.objects for insert to authenticated with check(bucket_id='dtg-mfg-private' and exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
