
-- Iteration 04: retail packs, marketplace listing provenance, and native consumption units.
alter table public.mfg_items drop constraint mfg_items_base_unit_check;
alter table public.mfg_items add constraint mfg_items_base_unit_check check(base_unit in ('piece','sheet','pair','set','ft','sqft','in','sqin','ml','g'));
alter table public.mfg_suppliers add column source_type text not null default 'supplier' check(source_type in ('supplier','retailer','marketplace'));
alter table public.mfg_supplier_prices alter column offer_id drop not null;
alter table public.mfg_supplier_prices add column listing_key text;
alter table public.mfg_supplier_prices add column external_listing_id text;
alter table public.mfg_supplier_prices add column source_seller text;
alter table public.mfg_supplier_prices add column listing_url text;
alter table public.mfg_supplier_prices add column package_label text;
alter table public.mfg_supplier_prices add column purchase_increment numeric(16,6) check(purchase_increment>0);
alter table public.mfg_supplier_prices add column source_detail_level text not null default 'catalog' check(source_detail_level in ('catalog','category','listing'));
alter table public.mfg_supplier_prices add constraint mfg_price_source_identity check(offer_id is not null or (price_group_id is not null and listing_key is not null));
alter table public.mfg_supplier_prices add constraint mfg_purchase_increment_basis check(purchase_increment is null or (price_basis_qty is not null and purchase_increment=price_basis_qty));
create unique index mfg_listing_observation on public.mfg_supplier_prices(listing_key,price_kind,captured_at) where listing_key is not null;
create index mfg_listing_key_search on public.mfg_supplier_prices(listing_key) where listing_key is not null;

-- Append columns to the view to keep existing RPCs and view column order compatible.
create or replace view public.mfg_price_browser with (security_invoker=true) as
select p.id,p.offer_id,p.catalog_id,p.price_kind,p.minimum_quantity,p.currency,p.amount_min,p.amount_max,p.tax_included,p.tax_rate_pct,p.effective_date,p.source_page,p.notes,p.captured_at,p.price_group_id,p.price_basis_qty,
g.item_id,g.supplier_id,g.group_label,g.rules,i.name as item_name,i.category,s.name as supplier_name,c.filename,c.source_url,
p.listing_key,p.external_listing_id,p.source_seller,p.listing_url,p.package_label,p.purchase_increment,p.source_detail_level,i.base_unit,s.source_type
from public.mfg_supplier_prices p join public.mfg_price_groups g on g.id=p.price_group_id join public.mfg_items i on i.id=g.item_id join public.mfg_suppliers s on s.id=g.supplier_id join public.mfg_catalogs c on c.id=p.catalog_id;
revoke all on public.mfg_price_browser from public,anon,authenticated;
grant select on public.mfg_price_browser to authenticated;

-- This validation runs in addition to mfg_validate_quote.
create function public.mfg_validate_package_acquisition() returns trigger language plpgsql security invoker set search_path='' as $fn$
declare src public.mfg_supplier_prices; u text;
begin
 select * into strict src from public.mfg_supplier_prices where id=new.source_price_id;
 if src.purchase_increment is not null and mod(new.purchase_qty,src.purchase_increment)<>0 then
  raise exception 'La cantidad debe ser un múltiplo de la presentación de compra (% unidades base)',src.purchase_increment;
 end if;
 select i.base_unit into strict u from public.mfg_variants v join public.mfg_items i on i.id=v.item_id where v.id=new.variant_id;
 if u='set' and new.purchase_qty<>trunc(new.purchase_qty) then raise exception 'Los juegos se compran en cantidades enteras'; end if;
 return new;
end $fn$;
create trigger mfg_validate_package_acquisition before insert on public.mfg_acquisition_quotes for each row execute function public.mfg_validate_package_acquisition();
revoke all on function public.mfg_validate_package_acquisition() from public,anon,authenticated;
-- Public listing prices are observations, not stock or approved landed costs.
