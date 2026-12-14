create or replace function public.mfg_create_acquisition(p_price_id uuid,p_variant_key text,p_attributes jsonb,p_supplier_sku text,p_quantity numeric,p_source_price numeric,p_fx numeric,p_tax_adjustment numeric,p_shipping numeric,p_other numeric,p_note text) returns uuid
language plpgsql security invoker set search_path='' as $fn$
declare src public.mfg_supplier_prices; g public.mfg_price_groups; v public.mfg_variants; qid uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.mfg_members where user_id=auth.uid()) then raise exception 'No autorizado'; end if;
 select * into strict src from public.mfg_supplier_prices where id=p_price_id;
 select * into strict g from public.mfg_price_groups where id=src.price_group_id;
 if length(trim(coalesce(p_variant_key,'')))<1 or (src.listing_key is null and p_variant_key= g.group_label) then raise exception 'Describe la variante concreta, no el grupo de precio'; end if;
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
create or replace function public.mfg_approve_acquisition(p_quote_id uuid) returns uuid
language plpgsql security invoker set search_path='' as $fn$
declare q public.mfg_acquisition_quotes; oid uuid; sku text; sk text; existing public.mfg_offers;
begin
 if auth.uid() is null or not exists(select 1 from public.mfg_cost_approvers where user_id=auth.uid()) then raise exception 'Solo un administrador autorizado puede aprobar'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_quote_id::text,0));
 select * into strict q from public.mfg_acquisition_quotes where id=p_quote_id;
 select offer_id into oid from public.mfg_acquisition_approvals where quote_id=q.id;
 if oid is not null then return oid; end if;
 if exists(select 1 from public.mfg_suppliers where id=q.supplier_id and source_type='marketplace') then raise exception 'La estimación de marketplace requiere vincular al vendedor real antes de aprobar el costo'; end if;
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
-- Preserve ambiguous specifications as ambiguous rather than assuming physical equivalence.
update public.mfg_price_groups g set group_label='Width 44 (unit not stated) · 100 m roll'
where exists(select 1 from public.mfg_supplier_prices p where p.price_group_id=g.id and p.listing_key='ML:cm-sticky-roll-44x100');
update public.mfg_price_groups g set rules=rules-'brand'
where exists(select 1 from public.mfg_items i where i.id=g.item_id and i.source_product_key='NCR-precollated');
update public.mfg_price_groups g set rules=rules||jsonb_build_object('color','Black')
where exists(select 1 from public.mfg_supplier_prices p where p.price_group_id=g.id and p.listing_key='ML:grafimag-5m');
update public.mfg_price_groups g set rules=rules||jsonb_build_object('finish','Natural (listing description)')
where exists(select 1 from public.mfg_supplier_prices p where p.price_group_id=g.id and p.listing_key='ML:grafimag-15m');
update public.mfg_price_groups g set rules=rules||jsonb_build_object('source_url','https://www.officedepot.com/b/mailing-packing-and-shipping/Categories--Bubble_Mailers/N-3912','external_listing_id','450892','package_label','Pack of 25 mailers','price_status','not verified')
where exists(select 1 from public.mfg_items i where i.id=g.item_id and i.source_product_key='OD-bubble-mailer');
