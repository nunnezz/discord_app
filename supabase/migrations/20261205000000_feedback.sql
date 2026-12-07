create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 3 and 100),
  description text check (description is null or char_length(description) <= 1000),
  category text not null default 'funcao' check (category in ('funcao','bug','outro')),
  status text not null default 'aberto' check (status in ('aberto','em_analise','planejado','feito','recusado')),
  created_at timestamptz not null default now()
);
alter table public.feedback add column if not exists admin_reply text
  check (admin_reply is null or char_length(admin_reply) <= 500);

create table if not exists public.feedback_votes (
  feedback_id uuid not null references public.feedback(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (feedback_id, user_id)
);

create table if not exists public.app_admins (
  user_id uuid primary key references auth.users(id) on delete cascade
);

alter table public.feedback enable row level security;
alter table public.feedback_votes enable row level security;
alter table public.app_admins enable row level security;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.app_admins where user_id = auth.uid());
$$;

drop policy if exists "feedback_select" on public.feedback;
create policy "feedback_select" on public.feedback for select to authenticated using (true);
drop policy if exists "feedback_insert" on public.feedback;
create policy "feedback_insert" on public.feedback for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "feedback_delete_own" on public.feedback;
create policy "feedback_delete_own" on public.feedback for delete to authenticated using (user_id = auth.uid() and status = 'aberto');
drop policy if exists "feedback_admin_update" on public.feedback;
create policy "feedback_admin_update" on public.feedback for update to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists "feedback_admin_delete" on public.feedback;
create policy "feedback_admin_delete" on public.feedback for delete to authenticated using (public.is_admin());

drop policy if exists "votes_select" on public.feedback_votes;
create policy "votes_select" on public.feedback_votes for select to authenticated using (true);
drop policy if exists "votes_insert" on public.feedback_votes;
create policy "votes_insert" on public.feedback_votes for insert to authenticated with check (user_id = auth.uid());
drop policy if exists "votes_delete_own" on public.feedback_votes;
create policy "votes_delete_own" on public.feedback_votes for delete to authenticated using (user_id = auth.uid());

drop policy if exists "admins_select_self" on public.app_admins;
create policy "admins_select_self" on public.app_admins for select to authenticated using (user_id = auth.uid());

revoke update on public.feedback from authenticated;
grant update (status, admin_reply) on public.feedback to authenticated;

create or replace function public.feedback_rate_limit() returns trigger language plpgsql as $$
begin
  if (select count(*) from public.feedback where user_id = new.user_id and created_at > now() - interval '1 day') >= 5 then
    raise exception 'Limite de 5 sugestoes por dia atingido';
  end if;
  return new;
end $$;
drop trigger if exists feedback_rate_limit on public.feedback;
create trigger feedback_rate_limit before insert on public.feedback
  for each row execute function public.feedback_rate_limit();
