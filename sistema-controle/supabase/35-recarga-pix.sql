-- 35 · Recarga de créditos por PIX (Mercado Pago), reconhecida sozinha
--  A função recarga-pix cria o PIX no Mercado Pago e guarda aqui como 'pendente'.
--  Quando o Mercado Pago confirma (aviso na função mp-webhook, ou consulta da própria tela),
--  _recarga_confirmar marca como paga e lança os créditos — uma vez só.
create table if not exists public.recargas_pix (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  valor       numeric(10,2) not null check (valor >= 10),
  creditos    numeric(10,2) not null,
  mp_id       text unique,
  status      text not null default 'pendente' check (status in ('pendente','pago','expirado','erro')),
  qr          text,
  criado_em   timestamptz not null default now(),
  expira_em   timestamptz,
  pago_em     timestamptz
);
create index if not exists recargas_pix_user_idx on public.recargas_pix (user_id, criado_em desc);
alter table public.recargas_pix enable row level security;
create policy recargas_pix_ver on public.recargas_pix for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_dono()));
revoke insert, update, delete on public.recargas_pix from anon, authenticated;

-- chamada só pelas funções do servidor (chave de serviço)
create or replace function public._recarga_confirmar(p_recarga uuid, p_mp_id text, p_valor numeric)
returns text language plpgsql security definer set search_path to 'public' as $$
declare r public.recargas_pix;
begin
  select * into r from public.recargas_pix where id = p_recarga for update;
  if r.id is null then return 'nao_encontrada'; end if;
  if r.status = 'pago' then return 'ja_pago'; end if;
  if r.mp_id is distinct from p_mp_id then return 'id_diferente'; end if;
  if p_valor < r.valor then return 'valor_menor'; end if;
  update public.recargas_pix set status = 'pago', pago_em = now() where id = r.id;
  insert into public.creditos_mov (user_id, tipo, creditos, valor, obs)
  values (r.user_id, 'recarga', r.creditos, r.valor, 'PIX Mercado Pago nº ' || p_mp_id);
  return 'ok';
end $$;
revoke all on function public._recarga_confirmar(uuid, text, numeric) from public, anon, authenticated;
grant execute on function public._recarga_confirmar(uuid, text, numeric) to service_role;
