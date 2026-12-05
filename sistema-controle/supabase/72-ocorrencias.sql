-- 72 — Painel de ocorrências com score por usuário (só administradores)
--
-- Cada ocorrência tira (ou devolve) pontos de quem ela é sobre. O score nasce em 100 e
-- conta só o que aconteceu nos últimos 12 meses: o histórico inteiro fica guardado, mas
-- falta velha para de pesar, senão com o tempo todo mundo zera e o score perde a serventia.
-- Nada disso aparece para o usuário — é painel de administração.

create table if not exists public.ocorrencias (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,                       -- de quem é a ocorrência
  servico_id uuid,                             -- serviço relacionado, quando tem
  tipo text not null,
  pontos int not null,                         -- negativo tira, positivo devolve (elogio)
  descricao text not null,
  criado_por uuid not null,
  criado_em timestamptz not null default now(),
  removido_em timestamptz,                     -- desfazer sem apagar o histórico
  removido_por uuid,
  removido_motivo text
);
create index if not exists ocorrencias_user_idx on public.ocorrencias (user_id, criado_em desc);
create index if not exists ocorrencias_servico_idx on public.ocorrencias (servico_id);
alter table public.ocorrencias enable row level security;   -- sem policy: só se chega pelas funções abaixo

-- catálogo dos tipos, para a tela e o banco falarem a mesma língua
create or replace function public.ocorrencia_tipos()
 returns jsonb language sql immutable
as $function$
  select jsonb_build_array(
    jsonb_build_object('t','atraso',        'r','Atraso na entrega',                'p',-5),
    jsonb_build_object('t','nao_compareceu','r','Não compareceu / sumiu',           'p',-20),
    jsonb_build_object('t','cancelou',      'r','Cancelou depois de aceitar',       'p',-10),
    jsonb_build_object('t','avaria',        'r','Avaria, extravio ou troca de carga','p',-25),
    jsonb_build_object('t','atendimento',   'r','Mau atendimento',                  'p',-10),
    jsonb_build_object('t','documento',     'r','Documento ou veículo irregular',   'p',-15),
    jsonb_build_object('t','pagamento',     'r','Não pagou no prazo',               'p',-15),
    jsonb_build_object('t','elogio',        'r','Elogio do cliente',                'p',5),
    jsonb_build_object('t','outro',         'r','Outro',                            'p',-5))
$function$;

-- score de um usuário: 100 menos o que pesou nos últimos 12 meses, preso entre 0 e 100
create or replace function public._score(p_user uuid)
 returns int language sql stable set search_path to 'public'
as $function$
  select greatest(0, least(100, 100 + coalesce((
    select sum(o.pontos) from public.ocorrencias o
    where o.user_id = p_user and o.removido_em is null
      and o.criado_em > now() - interval '365 days'), 0)))
$function$;
revoke all on function public._score(uuid) from public, anon, authenticated;

create or replace function public.ocorrencia_criar(p_user uuid, p_tipo text, p_pontos int, p_descricao text, p_servico uuid default null)
 returns uuid language plpgsql security definer set search_path to 'public'
as $function$
declare novo uuid; nome text;
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  if not exists (select 1 from public.ocorrencia_tipos() t, jsonb_array_elements(t) x where x->>'t' = p_tipo) then
    raise exception 'Tipo de ocorrência inválido';
  end if;
  if p_pontos is null or p_pontos < -50 or p_pontos > 20 then raise exception 'Os pontos vão de -50 a +20'; end if;
  if length(trim(coalesce(p_descricao,''))) < 5 then raise exception 'Descreva o que aconteceu'; end if;
  select coalesce(nullif(marca_nome,''), nome) into nome from public.perfis where user_id = p_user;
  if nome is null then raise exception 'Pessoa não encontrada'; end if;
  if p_servico is not null and not exists (select 1 from public.servicos where id = p_servico) then
    raise exception 'Serviço não encontrado';
  end if;
  insert into public.ocorrencias (user_id, servico_id, tipo, pontos, descricao, criado_por)
  values (p_user, p_servico, p_tipo, p_pontos, trim(p_descricao), auth.uid())
  returning id into novo;
  return novo;
end $function$;
revoke all on function public.ocorrencia_criar(uuid, text, int, text, uuid) from public, anon;
grant execute on function public.ocorrencia_criar(uuid, text, int, text, uuid) to authenticated, service_role;

create or replace function public.ocorrencia_remover(p_id uuid, p_motivo text)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  if length(trim(coalesce(p_motivo,''))) < 3 then raise exception 'Diga por que está desfazendo'; end if;
  update public.ocorrencias set removido_em = now(), removido_por = auth.uid(), removido_motivo = trim(p_motivo)
   where id = p_id and removido_em is null;
  if not found then raise exception 'Ocorrência não encontrada ou já desfeita'; end if;
  return 'ok';
end $function$;
revoke all on function public.ocorrencia_remover(uuid, text) from public, anon;
grant execute on function public.ocorrencia_remover(uuid, text) to authenticated, service_role;

-- lista do painel: todo mundo que tem cadastro, pior score primeiro
create or replace function public.ocorrencias_painel(p_q text default null, p_so_com boolean default false)
 returns table(user_id uuid, nome text, tipo text, telefone text, veiculo text, placa text, cadastro text,
               score int, total bigint, ano bigint, ultima timestamptz, ultimo_tipo text)
 language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  return query
    select p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.tipo, p.telefone, p.veiculo, p.placa, p.status,
           public._score(p.user_id),
           count(o.id) filter (where o.removido_em is null),
           count(o.id) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days'),
           max(o.criado_em) filter (where o.removido_em is null),
           (select o2.tipo from public.ocorrencias o2 where o2.user_id = p.user_id and o2.removido_em is null
              order by o2.criado_em desc limit 1)
    from public.perfis p
    left join public.ocorrencias o on o.user_id = p.user_id
    where p.user_id is not null
      and (p_q is null or btrim(p_q) = '' or p.nome ilike '%'||btrim(p_q)||'%'
           or coalesce(p.marca_nome,'') ilike '%'||btrim(p_q)||'%'
           or coalesce(p.email,'') ilike '%'||btrim(p_q)||'%'
           or coalesce(p.placa,'') ilike '%'||btrim(p_q)||'%')
    group by p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.tipo, p.telefone, p.veiculo, p.placa, p.status
    having (not p_so_com) or count(o.id) filter (where o.removido_em is null) > 0
    order by public._score(p.user_id) asc, max(o.criado_em) desc nulls last, 2;
end $function$;
revoke all on function public.ocorrencias_painel(text, boolean) from public, anon;
grant execute on function public.ocorrencias_painel(text, boolean) to authenticated, service_role;

-- histórico completo de uma pessoa
create or replace function public.ocorrencias_de(p_user uuid)
 returns table(id uuid, tipo text, pontos int, descricao text, criado_em timestamptz, quem text,
               servico_id uuid, numero bigint, removido_em timestamptz, removido_motivo text, quem_removeu text)
 language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  return query
    select o.id, o.tipo, o.pontos, o.descricao, o.criado_em,
           coalesce(nullif(pa.marca_nome,''), pa.nome, ma.email),
           o.servico_id, s.numero, o.removido_em, o.removido_motivo,
           coalesce(nullif(pr.marca_nome,''), pr.nome, mr.email)
    from public.ocorrencias o
    left join public.servicos s on s.id = o.servico_id
    left join public.perfis pa on pa.user_id = o.criado_por
    left join public.membros ma on ma.user_id = o.criado_por
    left join public.perfis pr on pr.user_id = o.removido_por
    left join public.membros mr on mr.user_id = o.removido_por
    where o.user_id = p_user
    order by o.criado_em desc;
end $function$;
revoke all on function public.ocorrencias_de(uuid) from public, anon;
grant execute on function public.ocorrencias_de(uuid) to authenticated, service_role;
