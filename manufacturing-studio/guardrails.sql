-- Follow-up guardrails for the isolated module.
create schema if not exists mfg_private;
revoke all on schema mfg_private from public,anon,authenticated;
create function mfg_private.track_cost() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 if auth.uid() is not null and not exists(select 1 from public.mfg_members where user_id=auth.uid()) then raise exception 'Not authorized'; end if;
 if TG_OP='INSERT' then
  insert into public.mfg_cost_history(offer_id,pack_qty,pack_price) values(new.id,new.pack_qty,new.pack_price);
 elsif old.pack_qty is distinct from new.pack_qty or old.pack_price is distinct from new.pack_price then
  insert into public.mfg_cost_history(offer_id,pack_qty,pack_price) values(new.id,new.pack_qty,new.pack_price);
 end if;
 return new;
end $fn$;
revoke all on function mfg_private.track_cost() from public,anon,authenticated;
create or replace function public.mfg_touch_offer() returns trigger language plpgsql security invoker set search_path='' as $fn$ begin new.updated_at=now();return new;end $fn$;
create trigger mfg_touch_offer before update on public.mfg_offers for each row execute function public.mfg_touch_offer();
drop trigger mfg_cost_change on public.mfg_offers;
create trigger mfg_cost_change after insert or update of pack_price,pack_qty on public.mfg_offers for each row execute function mfg_private.track_cost();
revoke insert,update,delete on public.mfg_cost_history from authenticated;
revoke usage,select on sequence public.mfg_cost_history_id_seq from authenticated;
revoke all on function public.mfg_track_cost() from public,anon,authenticated;
grant delete on public.mfg_recipe_lines to authenticated;
create policy mfg_delete_line on public.mfg_recipe_lines for delete to authenticated using (exists(select 1 from public.mfg_members where user_id=(select auth.uid())));
