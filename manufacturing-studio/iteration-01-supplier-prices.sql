
-- Catalog learning iteration 01: supplier observations are NOT approved USD costs.
alter table public.mfg_catalogs add column source_url text;
alter table public.mfg_catalogs alter column storage_path drop not null;
alter table public.mfg_catalogs add constraint mfg_catalog_source_required check(storage_path is not null or source_url is not null);
alter table public.mfg_offers add column source_model text;
alter table public.mfg_offers add column reference_only boolean not null default false;
create table public.mfg_supplier_prices(
 id uuid primary key default gen_random_uuid(),
 offer_id uuid not null references public.mfg_offers(id),
 catalog_id uuid not null references public.mfg_catalogs(id),
 price_kind text not null check(price_kind in ('retail','wholesale','promotion','listed')),
 minimum_quantity numeric(16,6) check(minimum_quantity>0),
 currency text not null check(currency ~ '^[A-Z]{3}$'),
 amount_min numeric(16,6) not null check(amount_min>=0),
 amount_max numeric(16,6) not null check(amount_max>=amount_min),
 tax_included boolean,
 tax_rate_pct numeric(8,3) check(tax_rate_pct>=0),
 effective_date date,
 source_page integer check(source_page>0),
 notes text,
 captured_at timestamptz not null default now(),
 unique(offer_id,catalog_id,price_kind)
);
create index mfg_supplier_prices_offer on public.mfg_supplier_prices(offer_id);
create index mfg_supplier_prices_catalog on public.mfg_supplier_prices(catalog_id);
alter table public.mfg_supplier_prices enable row level security;
revoke all on public.mfg_supplier_prices from public,anon,authenticated;
grant select,insert,update on public.mfg_supplier_prices to authenticated;
create policy mfg_price_select on public.mfg_supplier_prices for select to authenticated using(exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
create policy mfg_price_insert on public.mfg_supplier_prices for insert to authenticated with check(exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
create policy mfg_price_update on public.mfg_supplier_prices for update to authenticated using(exists(select 1 from public.mfg_members where user_id=(select auth.uid()))) with check(exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
