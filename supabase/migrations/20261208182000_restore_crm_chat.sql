-- Restore the CRM's live chat schema in the migrated project.
-- No historical rows, webhooks, notifications to external providers, or scheduled jobs.

create function crm_private.chat_admin() returns boolean
language sql stable security definer set search_path='' as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and role = 'admin');
$$;
revoke all on function crm_private.chat_admin() from public, anon, authenticated;
grant execute on function crm_private.chat_admin() to authenticated;

create table public.chat_conversations (
  id uuid default gen_random_uuid() not null,
  member_a uuid,
  member_b uuid,
  created_at timestamptz default now() not null,
  kind text default 'direct'::text not null,
  ticket_id uuid,
  constraint conversation_scope_check CHECK ((((kind = 'direct'::text) AND (ticket_id IS NULL) AND (member_a IS NOT NULL) AND (member_b IS NOT NULL) AND (member_a < member_b)) OR ((kind = 'ticket'::text) AND (ticket_id IS NOT NULL) AND (member_a IS NULL) AND (member_b IS NULL)))),
  constraint distinct_members CHECK ((member_a < member_b)),
  constraint chat_conversations_member_a_fkey FOREIGN KEY (member_a) REFERENCES public.profiles(id),
  constraint chat_conversations_member_b_fkey FOREIGN KEY (member_b) REFERENCES public.profiles(id),
  constraint chat_conversations_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(id),
  constraint chat_conversations_pkey PRIMARY KEY (id),
  constraint chat_conversations_member_a_member_b_key UNIQUE (member_a, member_b)
);
alter table public.chat_conversations enable row level security;
revoke all on public.chat_conversations from public, anon, authenticated;
grant select, insert on public.chat_conversations to authenticated;

create table public.team_posts (
  id uuid default gen_random_uuid() not null,
  author_user_id uuid,
  author_name_snapshot text default ''::text not null,
  text text default ''::text not null,
  image_storage_path text,
  ticket_id uuid,
  no_ticket_required boolean default false not null,
  pin_level text default 'none'::text not null,
  pinned_by text,
  pinned_at timestamptz,
  expires_at timestamptz,
  created_at timestamptz default now() not null,
  deleted_at timestamptz,
  deleted_by text,
  mentions jsonb,
  mentions_all boolean default false not null,
  push_sent_at timestamptz,
  conversation_id uuid,
  reply_to_id uuid,
  thread_root_id uuid,
  references_data jsonb default '[]'::jsonb not null,
  audio_storage_path text,
  audio_mime text,
  audio_seconds integer,
  transcript text,
  transcript_status text,
  file_storage_path text,
  file_name text,
  file_mime text,
  file_size bigint,
  constraint team_posts_file_size_check CHECK (((file_size IS NULL) OR (file_size >= 0))),
  constraint team_posts_pin_level_check CHECK ((pin_level = ANY (ARRAY['none'::text, 'pin'::text, 'megapin'::text]))),
  constraint team_posts_transcript_status_check CHECK ((transcript_status = ANY (ARRAY['transcribing'::text, 'ready'::text, 'failed'::text]))),
  constraint team_posts_author_user_id_fkey FOREIGN KEY (author_user_id) REFERENCES auth.users(id) ON DELETE SET NULL,
  constraint team_posts_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.chat_conversations(id),
  constraint team_posts_reply_to_id_fkey FOREIGN KEY (reply_to_id) REFERENCES public.team_posts(id),
  constraint team_posts_thread_root_id_fkey FOREIGN KEY (thread_root_id) REFERENCES public.team_posts(id),
  constraint team_posts_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(id) ON DELETE SET NULL,
  constraint team_posts_pkey PRIMARY KEY (id)
);
alter table public.team_posts enable row level security;
revoke all on public.team_posts from public, anon, authenticated;
grant select, insert, update on public.team_posts to authenticated;

create table public.chat_later (
  id uuid default gen_random_uuid() not null,
  user_id uuid not null,
  post_id uuid not null,
  remind_at timestamptz,
  completed_at timestamptz,
  archived_at timestamptz,
  created_at timestamptz default now() not null,
  constraint chat_later_post_id_fkey FOREIGN KEY (post_id) REFERENCES public.team_posts(id),
  constraint chat_later_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id),
  constraint chat_later_pkey PRIMARY KEY (id),
  constraint chat_later_user_id_post_id_key UNIQUE (user_id, post_id)
);
alter table public.chat_later enable row level security;
revoke all on public.chat_later from public, anon, authenticated;
grant select, insert, update, delete on public.chat_later to authenticated;

create table public.chat_read_state (
  user_id uuid not null,
  conversation_id uuid,
  scope_key text generated always as (coalesce(conversation_id::text, 'team')) stored not null,
  last_seen_at timestamptz,
  last_mention_seen_at timestamptz,
  updated_at timestamptz default now() not null,
  constraint chat_read_state_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.chat_conversations(id) ON DELETE CASCADE,
  constraint chat_read_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE,
  constraint chat_read_state_pkey PRIMARY KEY (user_id, scope_key)
);
alter table public.chat_read_state enable row level security;
revoke all on public.chat_read_state from public, anon, authenticated;
grant select, insert, update on public.chat_read_state to authenticated;

create table public.chat_ticket_links (
  id uuid default gen_random_uuid() not null,
  ticket_id uuid not null,
  post_id uuid not null,
  link_kind text not null,
  linked_by uuid not null,
  created_at timestamptz default now() not null,
  constraint chat_ticket_links_link_kind_check CHECK ((link_kind = ANY (ARRAY['message'::text, 'thread'::text]))),
  constraint chat_ticket_links_linked_by_fkey FOREIGN KEY (linked_by) REFERENCES public.profiles(id),
  constraint chat_ticket_links_post_id_fkey FOREIGN KEY (post_id) REFERENCES public.team_posts(id),
  constraint chat_ticket_links_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.tickets(id),
  constraint chat_ticket_links_pkey PRIMARY KEY (id),
  constraint chat_ticket_links_ticket_id_post_id_link_kind_key UNIQUE (ticket_id, post_id, link_kind)
);
alter table public.chat_ticket_links enable row level security;
revoke all on public.chat_ticket_links from public, anon, authenticated;
grant select, insert on public.chat_ticket_links to authenticated;

create table public.chat_user_state (
  user_id uuid not null,
  last_seen_at timestamptz,
  last_mention_seen_at timestamptz,
  notif_mensajes boolean default true not null,
  notif_menciones boolean default true not null,
  notif_push boolean default false not null,
  sonidos boolean default true not null,
  updated_at timestamptz default now() not null,
  notif_after_hours boolean default false not null,
  constraint chat_user_state_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE,
  constraint chat_user_state_pkey PRIMARY KEY (user_id)
);
alter table public.chat_user_state enable row level security;
revoke all on public.chat_user_state from public, anon, authenticated;
grant select, insert, update on public.chat_user_state to authenticated;

create table public.feed_reactions (
  id uuid default gen_random_uuid() not null,
  target_type text not null,
  target_id text not null,
  user_id uuid not null,
  user_name_snapshot text default ''::text not null,
  reaction_type text not null,
  created_at timestamptz default now() not null,
  constraint feed_reactions_reaction_type_check CHECK ((reaction_type = ANY (ARRAY['celebrate'::text, 'terrible'::text, 'surprised'::text, 'oh_no'::text, 'im_in'::text, 'confused'::text, 'ack'::text, 'laugh'::text, 'love'::text]))),
  constraint feed_reactions_target_type_check CHECK ((target_type = ANY (ARRAY['post'::text, 'event'::text]))),
  constraint feed_reactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE,
  constraint feed_reactions_pkey PRIMARY KEY (id),
  constraint feed_reactions_target_type_target_id_user_id_key UNIQUE (target_type, target_id, user_id)
);
alter table public.feed_reactions enable row level security;
revoke all on public.feed_reactions from public, anon, authenticated;
grant select, insert, update, delete on public.feed_reactions to authenticated;

CREATE UNIQUE INDEX chat_conversations_ticket_unique ON public.chat_conversations USING btree (ticket_id) WHERE (kind = 'ticket'::text);
CREATE INDEX chat_read_state_conversation_idx ON public.chat_read_state USING btree (conversation_id);
CREATE INDEX feed_reactions_target_idx ON public.feed_reactions USING btree (target_type, target_id);
CREATE INDEX team_posts_created_at_idx ON public.team_posts USING btree (created_at DESC) WHERE (deleted_at IS NULL);
CREATE INDEX team_posts_ticket_id_idx ON public.team_posts USING btree (ticket_id);
CREATE INDEX team_posts_unlinked_idx ON public.team_posts USING btree (created_at DESC) WHERE ((ticket_id IS NULL) AND (no_ticket_required = false) AND (deleted_at IS NULL));
CREATE INDEX team_posts_conversation_time ON public.team_posts USING btree (conversation_id, created_at);
CREATE INDEX team_posts_mentions_idx ON public.team_posts USING gin (mentions);
CREATE INDEX team_posts_created_idx ON public.team_posts USING btree (created_at DESC);
CREATE INDEX team_posts_thread_time ON public.team_posts USING btree (thread_root_id, created_at);

CREATE OR REPLACE FUNCTION public.astra_guard_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.push_sent_at := old.push_sent_at;
    if new.conversation_id is distinct from old.conversation_id
       or new.author_user_id is distinct from old.author_user_id
       or new.reply_to_id is distinct from old.reply_to_id
       or new.thread_root_id is distinct from old.thread_root_id
       or new.references_data is distinct from old.references_data then
      raise exception 'Immutable message identity';
    end if;
  end if;
  if tg_op = 'INSERT' then
    if new.reply_to_id is not null and not exists (
      select 1 from public.team_posts p where p.id = new.reply_to_id
      and p.conversation_id is not distinct from new.conversation_id
      and p.deleted_at is null
    ) then raise exception 'Reply outside conversation'; end if;
    if new.thread_root_id is not null and not exists (
      select 1 from public.team_posts p where p.id = new.thread_root_id
      and p.thread_root_id is null and p.conversation_id is not distinct from new.conversation_id
      and p.deleted_at is null
    ) then raise exception 'Invalid thread root'; end if;
    if new.thread_root_id is not null and new.reply_to_id is not null and not exists (
      select 1 from public.team_posts p where p.id=new.reply_to_id
      and (p.id=new.thread_root_id or p.thread_root_id=new.thread_root_id)
    ) then raise exception 'Reply outside thread'; end if;
  end if;
  if new.ticket_id is not null and not crm_private.visible_ticket(new.ticket_id) then
    raise exception 'Ticket not available';
  end if;
  -- The private-chat constraints must apply to UPDATE too: the existing post
  -- UPDATE policy permits authors to edit their own rows.
  if new.conversation_id is not null and (new.pin_level <> 'none' or new.mentions_all
    or new.expires_at is not null or new.ticket_id is not null )
  then raise exception 'Private message cannot broadcast, expire, or use legacy links or images'; end if;
  if new.image_storage_path is not null and new.conversation_id is not null and new.image_storage_path not like (new.conversation_id::text || '/%') then raise exception 'Image outside conversation'; end if;
  if new.file_storage_path is not null and new.file_storage_path not like (coalesce(new.conversation_id::text,'team') || '/%') then raise exception 'File outside conversation'; end if;
  if new.audio_storage_path is not null and
    new.audio_storage_path not like (coalesce(new.conversation_id::text,'team') || '/%')
  then raise exception 'Audio path outside conversation'; end if;
  return new;
end $function$;
revoke all on function public.astra_guard_post() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.chat_can_view_scope(p_conversation_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select crm_private.active_member() and (p_conversation_id is null or exists(
    select 1 from public.chat_conversations c where c.id=p_conversation_id
  ));
$function$;
revoke all on function public.chat_can_view_scope(uuid) from public, anon, authenticated;
grant execute on function public.chat_can_view_scope(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.chat_mark_scope_seen(p_conversation_id uuid, p_seen timestamp with time zone, p_mention_seen timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_seen timestamptz := coalesce(p_seen, now());
  v_mention timestamptz := coalesce(p_mention_seen, p_seen, now());
begin
  if v_uid is null then raise exception 'Authentication required'; end if;
  if p_conversation_id is not null and not exists (
    select 1 from public.chat_conversations c where c.id = p_conversation_id
  ) then raise exception 'Conversation not available'; end if;

  insert into public.chat_read_state(user_id, conversation_id, last_seen_at, last_mention_seen_at, updated_at)
  values (v_uid, p_conversation_id, v_seen, v_mention, now())
  on conflict (user_id, scope_key) do update set
    last_seen_at = greatest(coalesce(public.chat_read_state.last_seen_at, '-infinity'::timestamptz), excluded.last_seen_at),
    last_mention_seen_at = greatest(coalesce(public.chat_read_state.last_mention_seen_at, '-infinity'::timestamptz), excluded.last_mention_seen_at),
    updated_at = now();
end
$function$;
revoke all on function public.chat_mark_scope_seen(uuid,timestamptz,timestamptz) from public, anon, authenticated;
grant execute on function public.chat_mark_scope_seen(uuid,timestamptz,timestamptz) to authenticated;

CREATE OR REPLACE FUNCTION public.chat_mark_seen(p_seen timestamp with time zone, p_mention_seen timestamp with time zone)
 RETURNS public.chat_user_state
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE v public.chat_user_state;
BEGIN
  INSERT INTO public.chat_user_state (user_id, last_seen_at, last_mention_seen_at)
  VALUES (auth.uid(), p_seen, p_mention_seen)
  ON CONFLICT (user_id) DO UPDATE SET
    -- greatest() evita que una pestaña vieja "des-lea" lo que otra ya leyó.
    last_seen_at = greatest(coalesce(chat_user_state.last_seen_at, 'epoch'::timestamptz), coalesce(excluded.last_seen_at, 'epoch'::timestamptz)),
    last_mention_seen_at = greatest(coalesce(chat_user_state.last_mention_seen_at, 'epoch'::timestamptz), coalesce(excluded.last_mention_seen_at, 'epoch'::timestamptz)),
    updated_at = now()
  RETURNING * INTO v;
  RETURN v;
END;
$function$;
revoke all on function public.chat_mark_seen(timestamptz,timestamptz) from public, anon, authenticated;
grant execute on function public.chat_mark_seen(timestamptz,timestamptz) to authenticated;

CREATE OR REPLACE FUNCTION public.chat_read_receipts(p_post_ids uuid[])
 RETURNS TABLE(post_id uuid, user_id uuid, display_name text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p.id,r.user_id,pr.display_name
  from public.team_posts p
  join public.chat_read_state r on r.conversation_id is not distinct from p.conversation_id
    and r.last_seen_at >= p.created_at
  join public.profiles pr on pr.id=r.user_id and pr.active
  where crm_private.active_member() and p.id=any(p_post_ids[1:250])
    and p.deleted_at is null and r.user_id<>p.author_user_id;
$function$;
revoke all on function public.chat_read_receipts(uuid[]) from public, anon, authenticated;
grant execute on function public.chat_read_receipts(uuid[]) to authenticated;

create function public.set_post_pin(post_id uuid, new_pin_level text) returns void
language plpgsql security definer set search_path='' as $$
declare actor_name text; admin boolean := crm_private.chat_admin();
begin
  if not crm_private.active_member() or new_pin_level is null
     or new_pin_level not in ('none','pin','megapin') then
    raise exception 'Invalid pin operation';
  end if;
  select display_name into actor_name from public.profiles where id=auth.uid();
  update public.team_posts p
     set pin_level = new_pin_level,
         pinned_by = case when new_pin_level = 'none' then null else actor_name end,
         pinned_at = case when new_pin_level = 'none' then null else now() end
   where p.id = post_id and p.deleted_at is null and p.conversation_id is null
     and (p.ticket_id is null or crm_private.visible_ticket(p.ticket_id))
     and (admin or (p.pin_level <> 'megapin' and new_pin_level <> 'megapin'));
end;
$$;
revoke all on function public.set_post_pin(uuid,text) from public, anon, authenticated;
grant execute on function public.set_post_pin(uuid,text) to authenticated;

create trigger astra_guard_post before insert or update on public.team_posts
  for each row execute function public.astra_guard_post();

create policy chat_conversations_create on public.chat_conversations for insert to authenticated
  with check ((crm_private.active_member() AND (((kind = 'ticket'::text) AND crm_private.visible_ticket(ticket_id)) OR ((kind = 'direct'::text) AND ((member_a = ( SELECT auth.uid() AS uid)) OR (member_b = ( SELECT auth.uid() AS uid))) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = chat_conversations.member_a) AND p.active))) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = chat_conversations.member_b) AND p.active)))))));
create policy chat_conversations_read on public.chat_conversations for select to authenticated
  using ((crm_private.active_member() AND (((kind = 'direct'::text) AND ((member_a = ( SELECT auth.uid() AS uid)) OR (member_b = ( SELECT auth.uid() AS uid)))) OR ((kind = 'ticket'::text) AND crm_private.visible_ticket(ticket_id)))));
create policy chat_later_own on public.chat_later for all to authenticated
  using ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE ((p.id = chat_later.post_id) AND (p.deleted_at IS NULL))))))
  with check ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE ((p.id = chat_later.post_id) AND (p.deleted_at IS NULL))))));
create policy chat_read_state_own on public.chat_read_state for all to authenticated
  using ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid))))
  with check ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid)) AND ((conversation_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.chat_conversations c
  WHERE (c.id = chat_read_state.conversation_id))))));
create policy chat_read_state_visible_scope on public.chat_read_state for select to authenticated
  using (public.chat_can_view_scope(conversation_id));
create policy chat_ticket_links_read on public.chat_ticket_links for select to authenticated
  using ((crm_private.active_member() AND crm_private.visible_ticket(ticket_id)));
create policy chat_ticket_links_write on public.chat_ticket_links for insert to authenticated
  with check ((crm_private.active_member() AND (linked_by = ( SELECT auth.uid() AS uid)) AND crm_private.visible_ticket(ticket_id) AND (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE ((p.id = chat_ticket_links.post_id) AND (p.conversation_id IS NULL) AND (p.deleted_at IS NULL) AND ((chat_ticket_links.link_kind = 'message'::text) OR (p.thread_root_id IS NULL)))))));
create policy chat_user_state_own on public.chat_user_state for all to authenticated
  using (crm_private.active_member() and (user_id = auth.uid()))
  with check (crm_private.active_member() and (user_id = auth.uid()));
create policy feed_reactions_delete_own on public.feed_reactions for delete to authenticated
  using ((crm_private.active_member() AND (user_id = auth.uid())));
create policy feed_reactions_insert on public.feed_reactions for insert to authenticated
  with check ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid)) AND ((target_type <> 'post'::text) OR (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE (((p.id)::text = feed_reactions.target_id) AND (p.deleted_at IS NULL)))))));
create policy feed_reactions_select on public.feed_reactions for select to authenticated
  using ((crm_private.active_member() AND ((target_type <> 'post'::text) OR (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE (((p.id)::text = feed_reactions.target_id) AND (p.deleted_at IS NULL)))))));
create policy feed_reactions_update_own on public.feed_reactions for update to authenticated
  using ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid))))
  with check ((crm_private.active_member() AND (user_id = ( SELECT auth.uid() AS uid)) AND ((target_type <> 'post'::text) OR (EXISTS ( SELECT 1
   FROM public.team_posts p
  WHERE (((p.id)::text = feed_reactions.target_id) AND (p.deleted_at IS NULL)))))));
create policy team_posts_insert on public.team_posts for insert to authenticated
  with check ((ticket_id is null or crm_private.visible_ticket(ticket_id)) and (crm_private.active_member() AND (author_user_id = ( SELECT auth.uid() AS uid)) AND (pin_level <> 'megapin'::text) AND ((conversation_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.chat_conversations c
  WHERE (c.id = team_posts.conversation_id))))));
create policy team_posts_select on public.team_posts for select to authenticated
  using ((ticket_id is null or crm_private.visible_ticket(ticket_id)) and (crm_private.active_member() AND ((conversation_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.chat_conversations c
  WHERE (c.id = team_posts.conversation_id))))));
create policy team_posts_update_own_or_admin on public.team_posts for update to authenticated
  using ((ticket_id is null or crm_private.visible_ticket(ticket_id)) and (crm_private.active_member() AND ((author_user_id = ( SELECT auth.uid() AS uid)) OR crm_private.chat_admin()) AND ((conversation_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.chat_conversations c
  WHERE (c.id = team_posts.conversation_id))))))
  with check ((ticket_id is null or crm_private.visible_ticket(ticket_id)) and (crm_private.active_member() AND ((author_user_id = ( SELECT auth.uid() AS uid)) OR crm_private.chat_admin()) AND ((pin_level <> 'megapin'::text) OR crm_private.chat_admin()) AND ((conversation_id IS NULL) OR (EXISTS ( SELECT 1
   FROM public.chat_conversations c
  WHERE (c.id = team_posts.conversation_id))))));

alter publication supabase_realtime add table public.team_posts, public.chat_conversations,
  public.chat_ticket_links, public.chat_later, public.feed_reactions, public.chat_read_state;
