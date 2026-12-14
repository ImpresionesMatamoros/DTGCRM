-- WhatsApp read-only ingestion. No changes to internal chat or tickets.
-- Access to each business line is explicitly granted by an administrator at the database.
create table public.dtg_wa_inbox_access (
  phone_number_id text not null check (length(phone_number_id) between 1 and 128),
  user_id uuid not null references public.profiles(id) on delete cascade,
  primary key (phone_number_id,user_id)
);
create table public.dtg_wa_messages (
  phone_number_id text not null check (length(phone_number_id) between 1 and 128),
  message_id text not null check (length(message_id) between 1 and 512),
  peer_id text not null check (length(peer_id) between 1 and 256),
  contact_name text,
  direction text not null check (direction in ('inbound','outbound')),
  message_type text not null check (length(message_type) between 1 and 80),
  body text,
  media_id text,
  sent_at timestamptz not null,
  ingested_at timestamptz not null default now(),
  primary key (phone_number_id,message_id),
  check (body is null or length(body)<=16384)
);
create index dtg_wa_messages_peer_time on public.dtg_wa_messages(phone_number_id,peer_id,sent_at desc);
create index dtg_wa_messages_time on public.dtg_wa_messages(sent_at desc);
alter table public.dtg_wa_inbox_access enable row level security;
alter table public.dtg_wa_messages enable row level security;
revoke all on public.dtg_wa_inbox_access, public.dtg_wa_messages from public,anon,authenticated;
grant select on public.dtg_wa_inbox_access, public.dtg_wa_messages to authenticated;
grant select,insert,update,delete on public.dtg_wa_inbox_access, public.dtg_wa_messages to service_role;
create policy wa_access_own on public.dtg_wa_inbox_access for select to authenticated
using (user_id=(select auth.uid()) and exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.active));
create policy wa_messages_explicit_line on public.dtg_wa_messages for select to authenticated
using (exists(select 1 from public.dtg_wa_inbox_access a where a.phone_number_id=dtg_wa_messages.phone_number_id and a.user_id=(select auth.uid())));
