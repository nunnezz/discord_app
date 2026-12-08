alter table public.messages enable row level security;

drop policy if exists "anuncios somente admins enviam" on public.messages;
create policy "anuncios somente admins enviam"
on public.messages
as restrictive
for insert
to authenticated
with check (
  server_id <> 'default'
  or channel <> 'anúncios'
  or public.is_admin()
);
