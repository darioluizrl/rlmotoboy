-- 62: comunicados gerais (quadro de avisos) — um ADM escreve, OUTRO ADM aprova, todos precisam confirmar que leram
create table if not exists public.comunicados (
  id bigserial primary key,
  titulo text not null check (char_length(titulo) between 1 and 80),
  texto text not null check (char_length(texto) between 1 and 1000),
  criado_por uuid not null,
  criado_em timestamptz not null default now(),
  status text not null default 'pendente' check (status in ('pendente','aprovado','recusado')),
  decidido_por uuid,
  decidido_em timestamptz,
  check (decidido_por is null or decidido_por <> criado_por)
);
create table if not exists public.comunicados_lidos (
  comunicado_id bigint not null references public.comunicados(id) on delete cascade,
  user_id uuid not null,
  lido_em timestamptz not null default now(),
  primary key (comunicado_id, user_id)
);
alter table public.comunicados enable row level security;        -- sem policy: só pelas funções
alter table public.comunicados_lidos enable row level security;

create or replace function public._sou_adm() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.membros m where m.user_id = auth.uid() and m.ativo and m.removido_em is null and m.papel in ('dono','admin')) $$;

create or replace function public.comunicado_criar(p_titulo text, p_texto text) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint; a record;
begin
  if not public._sou_adm() then raise exception 'Só administrador pode criar comunicado'; end if;
  insert into public.comunicados (titulo, texto, criado_por) values (btrim(p_titulo), btrim(p_texto), auth.uid()) returning id into i;
  for a in select user_id from public.membros where ativo and removido_em is null and papel in ('dono','admin') and user_id <> auth.uid() loop
    perform public._aviso(a.user_id, 'comunicado', '📢 Comunicado aguardando sua aprovação', left(btrim(p_titulo),120), null);
  end loop;
  return i;
end $$;

create or replace function public.comunicado_decidir(p_id bigint, p_aprovar boolean) returns void
language plpgsql security definer set search_path = public as $$
declare c public.comunicados;
begin
  if not public._sou_adm() then raise exception 'Só administrador'; end if;
  select * into c from public.comunicados where id = p_id for update;
  if c.id is null or c.status <> 'pendente' then raise exception 'Este comunicado já foi decidido'; end if;
  if c.criado_por = auth.uid() then raise exception 'Outro administrador precisa aprovar (você não pode aprovar o seu próprio comunicado)'; end if;
  update public.comunicados set status = case when p_aprovar then 'aprovado' else 'recusado' end, decidido_por = auth.uid(), decidido_em = now() where id = p_id;
  perform public._aviso(c.criado_por, 'comunicado', case when p_aprovar then '✅ Comunicado aprovado e enviado' else '❌ Comunicado recusado' end, left(c.titulo,120), null);
end $$;

create or replace function public.comunicado_cancelar(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._sou_adm() then raise exception 'Só administrador'; end if;
  delete from public.comunicados where id = p_id and status = 'pendente' and criado_por = auth.uid();
end $$;

-- lista para os administradores (pendentes e últimos enviados, com quantos já leram)
create or replace function public.comunicados_adm() returns jsonb
language plpgsql security definer set search_path = public as $$
declare tot int;
begin
  if not public._sou_adm() then return '[]'::jsonb; end if;
  select count(distinct u) into tot from (select user_id u from public.perfis where user_id is not null union select user_id from public.membros where ativo and removido_em is null and user_id is not null) x;
  return coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'status',c.status,'criado_em',c.criado_em,
            'meu', c.criado_por = auth.uid(), 'por', public._nome_de(c.criado_por), 'decidido_por', case when c.decidido_por is null then null else public._nome_de(c.decidido_por) end,
            'lidos', (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id), 'total', tot) order by c.id desc)
          from (select * from public.comunicados order by id desc limit 30) c), '[]'::jsonb);
end $$;

-- o que falta ler (todos os usuários)
create or replace function public.comunicados_abertos() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'criado_em',c.criado_em) order by c.id), '[]'::jsonb)
  from public.comunicados c
  where auth.uid() is not null and c.status = 'aprovado'
    and not exists (select 1 from public.comunicados_lidos l where l.comunicado_id = c.id and l.user_id = auth.uid()) $$;

create or replace function public.comunicado_li(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return; end if;
  if not exists (select 1 from public.comunicados where id = p_id and status = 'aprovado') then return; end if;
  insert into public.comunicados_lidos (comunicado_id, user_id) values (p_id, auth.uid()) on conflict do nothing;
end $$;

revoke all on function public._sou_adm() from public, anon;
revoke all on function public.comunicado_criar(text,text), public.comunicado_decidir(bigint,boolean), public.comunicado_cancelar(bigint), public.comunicados_adm(), public.comunicados_abertos(), public.comunicado_li(bigint) from public, anon;
grant execute on function public._sou_adm(), public.comunicado_criar(text,text), public.comunicado_decidir(bigint,boolean), public.comunicado_cancelar(bigint), public.comunicados_adm(), public.comunicados_abertos(), public.comunicado_li(bigint) to authenticated;
