
-- Visual knowledge and catalog-scale access. The item is the only source of truth.
alter table public.mfg_items add column visual_notes text not null default '';
alter table public.mfg_items add column visual_avoid text not null default '';
alter table public.mfg_items add constraint mfg_visual_notes_length check(length(visual_notes)<=6000 and length(visual_avoid)<=4000);
create index mfg_items_name_id on public.mfg_items(name,id);
create index mfg_items_category_name on public.mfg_items(category,name,id);
create index mfg_concrete_variants on public.mfg_variants(item_id,variant_key,id) where variant_kind='concrete';
create index mfg_concrete_offers on public.mfg_offers(variant_id,id) where not reference_only;
create view public.mfg_model_browser with (security_invoker=true) as
select i.*,
 (select count(*) from public.mfg_variants v where v.item_id=i.id and v.variant_kind='concrete') as concrete_count,
 (select count(*) from public.mfg_price_groups g where g.item_id=i.id) as price_group_count
from public.mfg_items i;
create view public.mfg_price_browser with (security_invoker=true) as
select p.*,g.item_id,g.supplier_id,g.group_label,g.rules,i.name as item_name,i.category,s.name as supplier_name,c.filename,c.source_url
from public.mfg_supplier_prices p join public.mfg_price_groups g on g.id=p.price_group_id join public.mfg_items i on i.id=g.item_id join public.mfg_suppliers s on s.id=g.supplier_id join public.mfg_catalogs c on c.id=p.catalog_id;
create view public.mfg_offer_browser with (security_invoker=true) as
select o.*,v.item_id,v.variant_key,v.attributes,i.name as item_name,i.base_unit,s.name as supplier_name
from public.mfg_offers o join public.mfg_variants v on v.id=o.variant_id join public.mfg_items i on i.id=v.item_id join public.mfg_suppliers s on s.id=o.supplier_id
where not o.reference_only and v.variant_kind='concrete';
revoke all on public.mfg_model_browser,public.mfg_price_browser,public.mfg_offer_browser from public,anon,authenticated;
grant select on public.mfg_model_browser,public.mfg_price_browser,public.mfg_offer_browser to authenticated;

create function public.mfg_search_models(p_query text default '',p_category text default null,p_limit integer default 50,p_offset integer default 0)
returns setof public.mfg_model_browser language sql stable security invoker set search_path='' as $fn$
 select b.* from public.mfg_model_browser b where (p_category is null or b.category=p_category)
 and (coalesce(trim(p_query),'')='' or concat_ws(' ',b.name,b.source_product_key,b.category,b.specifications->>'brand',b.specifications->>'model') ilike '%'||left(trim(p_query),160)||'%')
 order by b.name,b.id limit greatest(1,least(101,coalesce(p_limit,50))) offset greatest(0,coalesce(p_offset,0))
$fn$;
create function public.mfg_search_prices(p_query text default '',p_item_id uuid default null,p_limit integer default 50,p_offset integer default 0)
returns setof public.mfg_price_browser language sql stable security invoker set search_path='' as $fn$
 select b.* from public.mfg_price_browser b where (p_item_id is null or b.item_id=p_item_id)
 and (coalesce(trim(p_query),'')='' or concat_ws(' ',b.item_name,b.group_label,b.supplier_name,b.price_kind) ilike '%'||left(trim(p_query),160)||'%')
 order by b.item_name,b.group_label,b.price_kind,b.id limit greatest(1,least(101,coalesce(p_limit,50))) offset greatest(0,coalesce(p_offset,0))
$fn$;
create function public.mfg_search_offers(p_query text default '',p_item_id uuid default null,p_limit integer default 50,p_offset integer default 0)
returns setof public.mfg_offer_browser language sql stable security invoker set search_path='' as $fn$
 select b.* from public.mfg_offer_browser b where (p_item_id is null or b.item_id=p_item_id)
 and (coalesce(trim(p_query),'')='' or concat_ws(' ',b.item_name,b.variant_key,b.supplier_name,b.supplier_sku) ilike '%'||left(trim(p_query),160)||'%')
 order by b.item_name,b.variant_key,b.supplier_name,b.id limit greatest(1,least(101,coalesce(p_limit,50))) offset greatest(0,coalesce(p_offset,0))
$fn$;
create function public.mfg_dashboard_counts() returns jsonb language sql stable security invoker set search_path='' as $fn$
 select jsonb_build_object('suppliers',(select count(*) from public.mfg_suppliers),'catalogs',(select count(*) from public.mfg_catalogs),
 'models',(select count(*) from public.mfg_items),'concrete_variants',(select count(*) from public.mfg_variants where variant_kind='concrete'),
 'price_groups',(select count(*) from public.mfg_price_groups),'source_prices',(select count(*) from public.mfg_supplier_prices),
 'missing_costs',(select count(*) from public.mfg_offers where not reference_only and pack_price is null),
 'pending_catalog_rows',(select count(*) from public.mfg_catalog_rows where status='pending'),
 'products',(select count(*) from public.mfg_products),'pending_recipes',(select count(*) from public.mfg_product_costs where unit_cost is null),
 'pending_acquisitions',(select count(*) from public.mfg_acquisition_quotes q where not exists(select 1 from public.mfg_acquisition_approvals a where a.quote_id=q.id)))
$fn$;

-- Marketing brief is computed from current product facts, not a second catalog.
create function public.mfg_visual_context(p_item_id uuid,p_variant_id uuid default null,p_asset text default 'hero')
returns jsonb language plpgsql stable security invoker set search_path='' as $fn$
declare i public.mfg_items; v public.mfg_variants; facts jsonb; vf jsonb; reference_path text; guidance text; format_note text; txt text; fact_text text; variant_text text;
begin
 select * into strict i from public.mfg_items where id=p_item_id;
 if p_variant_id is not null then
  select * into strict v from public.mfg_variants where id=p_variant_id and item_id=i.id and variant_kind='concrete';
 end if;
 select coalesce(jsonb_object_agg(key,value),'{}'::jsonb) into facts from jsonb_each(i.specifications)
 where key in ('brand','model','material','gsm','weight','fabric','construction','cut','neckline','collar','sleeve','closure','capacity','dimensions','size','finish','texture','color','available_colors','colors_count','cord_mm','thickness','ply','layers','shape','surface','handle','lid','type','composition','width','height','length','gender','fit','panel_count','bill','crown');
 select coalesce(jsonb_object_agg(key,value),'{}'::jsonb) into vf from jsonb_each(coalesce(v.attributes,'{}'::jsonb))
 where key in ('color','size','material','capacity','model','fit','finish','shape','dimensions','closure','style','length','width','height','sleeve','neckline','collar','panel_count','bill','crown','ply');
 reference_path=coalesce(v.image_path,i.image_path);
 guidance=case i.category
 when 'Apparel' then 'Respeta el corte, cuello, mangas, tejido, costuras y caída de la prenda. No añadas bolsillos, cierres, ribbing ni detalles que no estén documentados.'
 when 'Headwear' then 'Respeta la forma de la corona, visera, paneles y tipo de cierre. No inventes malla, broches, ojales, texturas ni bordados.'
 when 'Drinkware' then 'Respeta la capacidad, silueta, material, acabado, tapa y asa. No inventes accesorios ni propiedades térmicas.'
 when 'Paper / NCR' then 'Respeta tamaño, número de hojas o capas, colores y presentación. No simules propiedades de impresión o autocopiado no confirmadas.'
 when 'Rigid substrates' then 'Respeta grosor, textura, cantos, material y construcción del sustrato. No inventes accesorios de montaje.'
 when 'Event supplies' then 'Respeta proporciones, material, construcción y accesorios documentados. No conviertas un blank en otro producto.'
 else 'Respeta forma, material, tamaño, acabado y construcción confirmados. No inventes características físicas.' end;
 format_note=case p_asset when 'hero' then 'Hero web: composición horizontal, producto protagonista, iluminación comercial de alta calidad, espacio negativo para encabezado y sin texto incrustado.'
 when 'card' then 'Ficha de producto: encuadre limpio, fondo neutro, producto completo y proporciones fieles.'
 when 'social' then 'Imagen social: composición cuadrada, enfoque claro en el producto y acabado comercial cuidado.'
 else 'Imagen comercial: define composición e iluminación sin modificar la identidad física del producto.' end;
 select string_agg(key||': '||case when jsonb_typeof(value)='string' then value#>>'{}' else value::text end,E'\n' order by key) into fact_text from jsonb_each(facts);
 select string_agg(key||': '||case when jsonb_typeof(value)='string' then value#>>'{}' else value::text end,E'\n' order by key) into variant_text from jsonb_each(vf);
 txt=concat_ws(E'\n\n',
 'GUÍA VISUAL — DESIGN TO GO',
 'Producto: '||i.name,
 'Formato: '||format_note,
 'Especificaciones documentadas (no son afirmaciones publicitarias automáticamente):'||E'\n'||coalesce(fact_text,'Sin especificaciones visuales documentadas.'),
 case when p_variant_id is null then 'Configuración: no se seleccionó una variante concreta. No inventes un color o talla; confirma antes de representar una configuración específica.' else 'Variante: '||v.variant_key||E'\n'||coalesce(variant_text,'Sin atributos adicionales documentados.') end,
 case when reference_path is null then 'Referencia fotográfica: pendiente. La geometría exacta no está verificada; usar una imagen conceptual, no una fotografía que pretenda representar un trabajo real.' else 'Referencia fotográfica disponible en la biblioteca privada. Adjuntar y verificar antes de generar; conservar la geometría y detalles de la referencia.' end,
 'Reglas de fidelidad: '||guidance,
 case when trim(i.visual_notes)<>'' then 'Notas visuales del equipo (revisar contra los hechos): '||i.visual_notes end,
 case when trim(i.visual_avoid)<>'' then 'Evitar: '||i.visual_avoid end,
 'Si se menciona una cantidad de colores, no deduzcas la lista de colores. Los grupos de precio no son colores reales. No inventes composición, medidas, certificaciones, marcas, logotipos, acabados ni procesos. No incluir costos, proveedores, domicilios ni datos operativos. Utilizar exclusivamente la identidad comercial estadounidense de Design To Go. Mantener clara la naturaleza de toda imagen simulada. La personalización debe indicarse por separado; no asumir que el producto ya está decorado.');
 return jsonb_build_object('item_id',i.id,'variant_id',p_variant_id,'asset',p_asset,'facts',facts,'variant_facts',vf,'reference_image_path',reference_path,'notes',i.visual_notes,'avoid',i.visual_avoid,'brief',txt);
end $fn$;
revoke all on function public.mfg_search_models(text,text,integer,integer),public.mfg_search_prices(text,uuid,integer,integer),public.mfg_search_offers(text,uuid,integer,integer),public.mfg_dashboard_counts(),public.mfg_visual_context(uuid,uuid,text) from public,anon;
grant execute on function public.mfg_search_models(text,text,integer,integer),public.mfg_search_prices(text,uuid,integer,integer),public.mfg_search_offers(text,uuid,integer,integer),public.mfg_dashboard_counts(),public.mfg_visual_context(uuid,uuid,text) to authenticated;
