-- 73 — Painel de ocorrências com TODOS os usuários, quem está online e lançamento automático
--
-- Três mudanças:
--  1. o painel passa a listar todo mundo de auth.users (motoboy, empresa, equipe e quem só
--     criou o acesso), não só quem tem cadastro de motoboy/empresa;
--  2. "visto por último" em perfis e membros, alimentado pelo estou_aqui() que o app chama
--     de minuto em minuto enquanto está aberto — é o que diz quem está online agora;
--  3. ocorrencias_sincronizar() varre o que o sistema consegue apontar sozinho e pendura na
--     ficha da pessoa, sem admin nenhum ter que digitar.

alter table public.perfis  add column if not exists visto_em timestamptz;
alter table public.membros add column if not exists visto_em timestamptz;

create or replace function public.estou_aqui()
 returns timestamptz language plpgsql security definer set search_path to 'public'
as $function$
declare u uuid := auth.uid();
begin
  if u is null then return null; end if;
  update public.perfis  set visto_em = now() where user_id = u;
  update public.membros set visto_em = now() where user_id = u;
  return now();
end $function$;
revoke all on function public.estou_aqui() from public, anon;
grant execute on function public.estou_aqui() to authenticated, service_role;

-- ocorrência lançada pelo próprio sistema não tem admin dono
alter table public.ocorrencias alter column criado_por drop not null;
alter table public.ocorrencias add column if not exists auto boolean not null default false;
-- uma automática por pessoa/tipo/serviço, para a varredura não repetir
-- (de propósito sem olhar removido_em: se o admin desfez, não volta)
create unique index if not exists ocorrencias_auto_unica
  on public.ocorrencias (user_id, tipo, servico_id) where auto and servico_id is not null;

create or replace function public._ocorrencia_auto(p_user uuid, p_tipo text, p_pontos int, p_desc text, p_servico uuid)
 returns void language sql set search_path to 'public'
as $function$
  insert into public.ocorrencias (user_id, servico_id, tipo, pontos, descricao, criado_por, auto)
  select p_user, p_servico, p_tipo, p_pontos, p_desc, null, true
  where p_user is not null
  on conflict do nothing;
$function$;
revoke all on function public._ocorrencia_auto(uuid, text, int, text, uuid) from public, anon, authenticated;

create or replace function public.ocorrencias_sincronizar()
 returns int language plpgsql security definer set search_path to 'public'
as $function$
declare n int := 0; r record;
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;

  -- empresa que passou das 23:59 sem o motoboy confirmar o recebimento
  for r in
    select s.id, s.numero, s.criado_por, s.valor
    from public.servicos s
    where s.status = 'concluido' and s.excluido_em is null and s.recebido_em is null
      and s.pag_liberado_em is null and s.concluido_em is not null
      and now() > public._pag_prazo(s.concluido_em)
  loop
    perform public._ocorrencia_auto(r.criado_por, 'pagamento', -15,
      'Passou das 23:59 do dia da entrega sem o motoboy confirmar o recebimento (serviço #'||r.numero||').', r.id);
    n := n + 1;
  end loop;

  -- entrega concluída depois do prazo combinado
  for r in
    select s.id, s.numero, s.pego_por, s.prazo_ate, s.concluido_em
    from public.servicos s
    where s.status = 'concluido' and s.excluido_em is null and s.pego_por is not null
      and s.prazo_ate is not null and s.concluido_em > s.prazo_ate
  loop
    perform public._ocorrencia_auto(r.pego_por, 'atraso', -5,
      'Entrega concluída depois do prazo combinado (serviço #'||r.numero||').', r.id);
    n := n + 1;
  end loop;

  return n;
end $function$;
revoke all on function public.ocorrencias_sincronizar() from public, anon;
grant execute on function public.ocorrencias_sincronizar() to authenticated, service_role;

-- quem desiste depois de aceitar ganha a ocorrência na hora (o resto da função é o que já existia)
create or replace function public.servico_desistir_aceito(p_id uuid, p_motivo text default null::text)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos; m text := nullif(left(btrim(coalesce(p_motivo,'')), 300), '');
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.pego_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status = 'em_andamento' then raise exception 'O serviço já foi iniciado. Fale com quem enviou pelo chat ou com a administração para cancelar.'; end if;
  if s.status <> 'aceito' then raise exception 'Este serviço não está mais com você'; end if;
  update public.candidaturas set status='desistiu' where servico_id = p_id and prestador_id = auth.uid() and status = 'escolhida';
  update public.servicos set status='aberto', pego_por=null, atualizado_em=now() where id = p_id;
  insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), 'Desisti deste serviço.'||coalesce(' Motivo: '||m,''));
  perform public._aviso(s.criado_por, 'desistencia', '⚠️ '||public._nome_de(auth.uid())||' desistiu do serviço #'||s.numero, coalesce(m,'O serviço voltou para a lista e outros motoboys podem se candidatar.'), s.id);
  perform public._ocorrencia_auto(auth.uid(), 'cancelou', -10,
    'Desistiu depois de ter sido escolhido (serviço #'||s.numero||').'||coalesce(' Motivo: '||m,''), p_id);
  return 'ok';
end $function$;

-- a ocorrência pode ser de qualquer usuário, inclusive equipe e quem só criou o acesso
create or replace function public.ocorrencia_criar(p_user uuid, p_tipo text, p_pontos int, p_descricao text, p_servico uuid default null)
 returns uuid language plpgsql security definer set search_path to 'public'
as $function$
declare novo uuid;
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  if not exists (select 1 from public.ocorrencia_tipos() t, jsonb_array_elements(t) x where x->>'t' = p_tipo) then
    raise exception 'Tipo de ocorrência inválido';
  end if;
  if p_pontos is null or p_pontos < -50 or p_pontos > 20 then raise exception 'Os pontos vão de -50 a +20'; end if;
  if length(trim(coalesce(p_descricao,''))) < 5 then raise exception 'Descreva o que aconteceu'; end if;
  if not exists (select 1 from auth.users where id = p_user) then raise exception 'Pessoa não encontrada'; end if;
  if p_servico is not null and not exists (select 1 from public.servicos where id = p_servico) then
    raise exception 'Serviço não encontrado';
  end if;
  insert into public.ocorrencias (user_id, servico_id, tipo, pontos, descricao, criado_por)
  values (p_user, p_servico, p_tipo, p_pontos, trim(p_descricao), auth.uid())
  returning id into novo;
  return novo;
end $function$;

-- painel: TODOS os usuários, com online e score
drop function if exists public.ocorrencias_painel(text, boolean);
create function public.ocorrencias_painel(p_q text default null, p_so_com boolean default false, p_so_online boolean default false)
 returns table(user_id uuid, nome text, email text, papel text, cadastro text, telefone text, veiculo text, placa text,
               score int, total bigint, ano bigint, ultima timestamptz, ultimo_tipo text,
               visto_em timestamptz, online boolean, entrou_em timestamptz)
 language plpgsql security definer set search_path to 'public'
as $function$
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  perform public.ocorrencias_sincronizar();
  return query
  with gente as (
    select u.id, u.created_at, lower(u.email) as email,
           p.user_id is not null as tem_perfil, p.tipo, p.status as cad, p.nome as pnome, p.marca_nome,
           p.telefone, p.veiculo, p.placa,
           m.papel, m.ativo, m.removido_em,
           greatest(p.visto_em, m.visto_em, l.atualizado_em) as visto
    from auth.users u
    left join public.perfis p on p.user_id = u.id
    left join public.membros m on m.user_id = u.id
    left join public.localizacoes l on l.user_id = u.id
  )
  select g.id,
         coalesce(nullif(g.marca_nome,''), g.pnome, split_part(g.email,'@',1)),
         g.email,
         case when g.tem_perfil then g.tipo
              when g.papel in ('dono','admin','funcionario','orcamento') then 'equipe'
              else 'acesso' end,
         case when g.tem_perfil then g.cad when g.removido_em is not null then 'removido'
              when g.papel is not null and not g.ativo then 'bloqueado' else null end,
         g.telefone, g.veiculo, g.placa,
         public._score(g.id),
         count(o.id) filter (where o.removido_em is null),
         count(o.id) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days'),
         max(o.criado_em) filter (where o.removido_em is null),
         (select o2.tipo from public.ocorrencias o2 where o2.user_id = g.id and o2.removido_em is null
            order by o2.criado_em desc limit 1),
         g.visto,
         g.visto > now() - interval '3 minutes',
         g.created_at
  from gente g
  left join public.ocorrencias o on o.user_id = g.id
  where (p_q is null or btrim(p_q) = ''
         or coalesce(g.pnome,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.marca_nome,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.email,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.placa,'') ilike '%'||btrim(p_q)||'%')
    and (not p_so_online or g.visto > now() - interval '3 minutes')
  group by g.id, g.created_at, g.email, g.tem_perfil, g.tipo, g.cad, g.pnome, g.marca_nome,
           g.telefone, g.veiculo, g.placa, g.papel, g.ativo, g.removido_em, g.visto
  having (not p_so_com) or count(o.id) filter (where o.removido_em is null) > 0
  order by (g.visto > now() - interval '3 minutes') desc,
           public._score(g.id) asc, max(o.criado_em) desc nulls last, 2;
end $function$;
revoke all on function public.ocorrencias_painel(text, boolean, boolean) from public, anon;
grant execute on function public.ocorrencias_painel(text, boolean, boolean) to authenticated, service_role;
