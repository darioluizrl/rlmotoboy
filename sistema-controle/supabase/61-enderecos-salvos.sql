-- Endereços salvos (favoritos) de cada empresa: cada usuário só vê e mexe nos seus.
create table if not exists public.enderecos_salvos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  apelido text not null check (char_length(apelido) between 1 and 60),
  endereco text not null check (char_length(endereco) between 3 and 300),
  lat double precision not null check (lat between -90 and 90),
  lon double precision not null check (lon between -180 and 180),
  criado_em timestamptz not null default now(),
  unique (user_id, endereco)
);
alter table public.enderecos_salvos enable row level security;
create policy "enderecos_salvos_dono" on public.enderecos_salvos for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
revoke all on public.enderecos_salvos from anon, public;
grant select, insert, delete on public.enderecos_salvos to authenticated;
create index if not exists enderecos_salvos_user_idx on public.enderecos_salvos (user_id, criado_em desc);
