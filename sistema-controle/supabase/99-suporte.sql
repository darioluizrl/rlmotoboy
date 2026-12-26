-- 99-suporte.sql — tela "Suporte" do admin como uma conversa de WhatsApp, com prioridades e quem está online (painel-suporte, 26/12/2026)
-- Ordem: 84..93 → 95 → 96 → 97 → 98 → 99. Usa _p/cfg_parametros da 97. Reaplicável (pode rodar 2×): create ... if not exists,
-- create or replace, insert ... on conflict.
--
-- NÃO muda nenhuma função antiga: suporte_conversas, suporte_nao_lidas, suporte_listar, suporte_enviar e suporte_assumir continuam
-- iguais (o app antigo usa). Só acrescenta:
--   1. suporte_espera   — "esperando resposta desde": uma linha por conversa cuja última mensagem (fora as de sistema) é do usuário.
--                         Mantida por gatilho em suporte_msgs (insert do usuário cria; resposta do admin apaga). Mensagens de sistema
--                         ("Fulano abriu a conversa") não contam como resposta.
--   2. suporte_marcas   — o que o dono/admin marca na conversa: fixar no topo e "resolvida". RLS: só dono ou admin com
--                         permissão de suporte (ver_ocorrencias), igual às funções de suporte de hoje.
--   3. suporte_painel(p_filtro, p_q, p_limite) — lista do painel numa chamada: conversas + prioridade + motivo + online + contagens
--                         das abas. Filtros: todas, nao_respondidas, urgentes, motoboys, empresas, online.
--   4. suporte_cabecalho(p_user) — dados do topo da conversa aberta (telefone, online/visto, frete em andamento, até onde o usuário
--                         já leu as mensagens do suporte = "visto").
--   5. suporte_marcar(p_user, p_fixar, p_resolver) — fixa/desafixa e marca/desmarca "resolvida".
--   6. Parâmetros suporte.min_alta (5 min) e suporte.min_urgente (15 min) no Painel do dono (grupo 'suporte', nível 'avancado').
--
-- Custo medido no espelho de escala (10 mil cadastros, 210 mil mensagens de suporte, 336 conversas na base, 1.770 online;
-- testes/suporte-medir.sql, mediana de 7, como o dono pelo PostgREST): suporte_painel ~20 ms (aba Online ~25 ms, busca ~21–27 ms),
-- ~70 KB com 100 conversas; suporte_cabecalho ~2 ms. Antes a tela chamava suporte_conversas (~2–6 ms) a cada 20 s; agora chama
-- suporte_painel (mesmo laço de 20 s, só com a aba visível) + suporte_cabecalho com uma conversa aberta. O gatilho novo custa
-- ~0,05 ms por mensagem. Sem índice novo: a contagem de online é uma varredura de perfis+localizacoes (~7 ms em 10 mil) e um
-- índice em localizacoes(atualizado_em)/perfis(visto_em) pesaria em toda gravação de GPS/presença.
--
-- Prioridade (só para quem está ESPERANDO resposta; respondida = ⚪):
--   urgente: frete aceito/em andamento agora (como motoboy ou como empresa), ou disse "não recebi" (botão "Não recebi" num frete
--            dos últimos 7 dias sem baixa, ou escreveu "não recebi…" na mensagem que espera resposta), ou espera há ≥ suporte.min_urgente.
--   alta:    espera há ≥ suporte.min_alta, ou empresa com pagamento vencido (bloqueada para soltar frete — mesma regra de adm_bloqueios_pagamento).
--   normal:  espera há menos que isso.
--   respondida: a última mensagem é do suporte, ou a conversa foi marcada como resolvida.
-- Ordem: fixadas primeiro; depois urgente, alta, normal, respondida; dentro de cada uma, quem espera há mais tempo primeiro
-- (respondidas: a mais recente primeiro).

-- ===================================================================== quem pode
create or replace function public.suporte_pode()
returns boolean language sql stable security definer set search_path to 'public' as $function$
  select public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))
$function$;
revoke all on function public.suporte_pode() from public, anon;
grant execute on function public.suporte_pode() to authenticated, service_role;

-- ===================================================================== esperando resposta
create table if not exists public.suporte_espera (
  user_id uuid primary key references auth.users(id) on delete cascade,
  desde timestamptz not null,
  msg_id bigint not null          -- 1ª mensagem do usuário ainda sem resposta
);
create index if not exists suporte_espera_desde_idx on public.suporte_espera (desde);
alter table public.suporte_espera enable row level security;
revoke all on table public.suporte_espera from public, anon, authenticated;
grant all on table public.suporte_espera to service_role;

create or replace function public._tg_suporte_espera()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  if new.tipo = 'sistema' then return null; end if;
  if new.de_admin then
    delete from public.suporte_espera where user_id = new.user_id;
  else
    insert into public.suporte_espera (user_id, desde, msg_id) values (new.user_id, new.criado_em, new.id)
    on conflict (user_id) do nothing;     -- continua valendo a 1ª mensagem sem resposta
  end if;
  return null;
end $function$;
revoke all on function public._tg_suporte_espera() from public, anon, authenticated;
drop trigger if exists tg_suporte_espera on public.suporte_msgs;
create trigger tg_suporte_espera after insert on public.suporte_msgs for each row execute function public._tg_suporte_espera();

-- recalcula a espera de uma conversa (ou de todas, com null) a partir das mensagens
create or replace function public._sup_espera_recalc(p_user uuid)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  delete from public.suporte_espera e where p_user is null or e.user_id = p_user;
  insert into public.suporte_espera (user_id, desde, msg_id)
  select m.user_id, min(m.criado_em), min(m.id)
  from public.suporte_msgs m
  left join (select a.user_id, max(a.id) id from public.suporte_msgs a
             where a.de_admin and a.tipo <> 'sistema' and (p_user is null or a.user_id = p_user) group by a.user_id) r on r.user_id = m.user_id
  where not m.de_admin and m.tipo <> 'sistema' and m.id > coalesce(r.id, 0) and (p_user is null or m.user_id = p_user)
  group by m.user_id
  on conflict (user_id) do nothing;
end $function$;
revoke all on function public._sup_espera_recalc(uuid) from public, anon, authenticated;
-- carga inicial (reaplicável: refaz a tabela inteira a partir das mensagens)
do $$ begin perform public._sup_espera_recalc(null); end $$;

-- ===================================================================== marcas do dono/admin
create table if not exists public.suporte_marcas (
  user_id uuid primary key references auth.users(id) on delete cascade,
  fixada boolean not null default false,
  fixada_por uuid, fixada_em timestamptz,
  resolvida_em timestamptz, resolvida_por uuid,
  atualizado_em timestamptz not null default now()
);
create index if not exists suporte_marcas_fixada_idx on public.suporte_marcas (user_id) where fixada;
alter table public.suporte_marcas enable row level security;
revoke all on table public.suporte_marcas from public, anon, authenticated;
grant select, insert, update, delete on table public.suporte_marcas to authenticated;
grant all on table public.suporte_marcas to service_role;
drop policy if exists suporte_marcas_adm on public.suporte_marcas;
create policy suporte_marcas_adm on public.suporte_marcas for all to authenticated
  using ((select public.suporte_pode())) with check ((select public.suporte_pode()));

-- ===================================================================== parâmetros (Painel do dono)
do $$ begin perform set_config('sp.cfg_sem_hist', 'on', true); end $$;
insert into public.cfg_parametros as c (chave, grupo, nivel, tipo, valor, padrao, minimo, maximo, max_itens, unidade, publico, rotulo, ajuda, ordem)
values
 ('suporte.min_alta', 'suporte', 'avancado', 'int', '5'::jsonb, '5'::jsonb, 1, 120, null, 'min', false,
  'Suporte: prioridade alta depois de', 'Conversa esperando resposta há este tempo ganha o selo laranja (Alta) na tela de Suporte.', 120),
 ('suporte.min_urgente', 'suporte', 'avancado', 'int', '15'::jsonb, '15'::jsonb, 2, 240, null, 'min', false,
  'Suporte: urgente depois de', 'Conversa esperando resposta há este tempo ganha o selo vermelho (Urgente). Use um valor maior que o da prioridade alta.', 121)
on conflict (chave) do nothing;
do $$ begin perform set_config('sp.cfg_sem_hist', '', true); end $$;

-- ===================================================================== linhas (uso interno)
-- Uma linha por pessoa de p_ids (só quem tem cadastro em perfis: motoboy/empresa). Usa os índices:
-- suporte_msgs (user_id, id), suporte_msgs_nao_lidas_adm_idx, servicos_ativos_pego_idx/criado_idx, servicos_baixa_pend_pego_idx,
-- servicos_pag_pend_criado_idx, documentos_user_idx.
create or replace function public._sup_linhas(p_ids uuid[], p_alta int, p_urg int)
returns table(user_id uuid, nome text, tipo text, status text, telefone text, selfie text, visto_em timestamptz, online boolean,
              tem_conversa boolean, ultima text, ultima_tipo text, ultima_em timestamptz, ultima_admin boolean, nao_lidas int,
              espera_desde timestamptz, espera_min int, fixada boolean, resolvida_em timestamptz,
              frete_id uuid, frete_numero bigint, frete_status text, nao_recebi boolean, pag_vencido boolean,
              prioridade text, motivo text, rank int)
language sql stable security definer set search_path to 'public' set jit to off as $function$
  with b as materialized (
    select p.user_id, coalesce(nullif(p.marca_nome, ''), p.nome) nome, p.tipo, p.status, p.telefone,
           greatest(p.visto_em, l.atualizado_em) visto,
           u.id u_id, u.texto u_texto, u.tipo u_tipo, u.criado_em u_em, u.de_admin u_adm,
           (select count(*) from public.suporte_msgs n where n.user_id = p.user_id and not n.de_admin and not n.lida)::int nl,
           e.desde, e.msg_id, coalesce(mk.fixada, false) fixada, mk.resolvida_em,
           fr.id fr_id, fr.numero fr_num, fr.status fr_st,
           (exists (select 1 from public.servicos s where s.pego_por = p.user_id and s.status = 'concluido' and s.recebido_em is null
                      and s.nao_recebi_em > now() - interval '7 days')
            or (e.msg_id is not null and exists (select 1 from public.suporte_msgs t where t.user_id = p.user_id and t.id >= e.msg_id
                      and not t.de_admin and t.tipo = 'texto' and t.texto ~* 'n[aã]o\s+receb'))) nrec,
           (p.envia and exists (select 1 from public.servicos s where s.criado_por = p.user_id and s.status = 'concluido'
                      and s.recebido_em is null and s.pag_liberado_em is null and s.excluido_em is null and s.concluido_em is not null
                      and now() > public._pag_prazo(s.concluido_em))) pagv,
           (select d.caminho from public.documentos d where d.user_id = p.user_id and d.tipo = 'selfie' and d.caminho !~* '\.pdf$'
             order by d.criado_em desc limit 1) selfie
    from (select distinct x from unnest(p_ids) x) c(uid)
    join public.perfis p on p.user_id = c.uid
    left join public.localizacoes l on l.user_id = c.uid
    left join lateral (select m.id, m.texto, m.tipo, m.criado_em, m.de_admin from public.suporte_msgs m
                       where m.user_id = c.uid and m.tipo <> 'sistema' order by m.id desc limit 1) u on true
    left join public.suporte_espera e on e.user_id = c.uid
    left join public.suporte_marcas mk on mk.user_id = c.uid
    left join lateral (select s.id, s.numero, s.status from public.servicos s
                       where (s.pego_por = c.uid or s.criado_por = c.uid) and s.status in ('aceito', 'em_andamento') and s.excluido_em is null
                       order by (s.status = 'em_andamento') desc, s.atualizado_em desc limit 1) fr on true
  ), p as materialized (
    select b.*, floor(extract(epoch from now() - b.desde) / 60)::int emin,
           case when b.desde is null then case when b.u_id is null then 'nenhuma' else 'respondida' end
                when b.fr_id is not null or b.nrec or now() - b.desde >= make_interval(mins => greatest(p_urg, p_alta)) then 'urgente'
                when now() - b.desde >= make_interval(mins => p_alta) or b.pagv then 'alta'
                else 'normal' end prio
    from b
  )
  select p.user_id, p.nome, p.tipo, p.status, p.telefone, p.selfie, p.visto, coalesce(p.visto > now() - interval '3 minutes', false),
         p.u_id is not null, p.u_texto, p.u_tipo, p.u_em, p.u_adm, p.nl, p.desde, p.emin, p.fixada, p.resolvida_em,
         p.fr_id, p.fr_num, p.fr_st, p.nrec, p.pagv, p.prio,
         case p.prio
           when 'urgente' then case when p.fr_id is not null then 'Frete #' || p.fr_num || case when p.fr_st = 'em_andamento' then ' em andamento' else ' aceito' end
                                    when p.nrec then 'Disse que não recebeu'
                                    else 'Esperando há ' || p.emin || ' min' end
           when 'alta' then case when now() - p.desde >= make_interval(mins => p_alta) then 'Esperando há ' || p.emin || ' min' else 'Pagamento vencido (bloqueada)' end
           when 'normal' then case when p.emin < 1 then 'Mensagem nova' else 'Esperando há ' || p.emin || ' min' end
           when 'respondida' then case when p.resolvida_em is not null and p.resolvida_em >= p.u_em then 'Resolvida' else 'Respondida' end
           else 'Sem conversa ainda' end,
         case p.prio when 'urgente' then 0 when 'alta' then 1 when 'normal' then 2 when 'respondida' then 3 else 4 end
  from p
$function$;
revoke all on function public._sup_linhas(uuid[], int, int) from public, anon, authenticated;

-- ===================================================================== lista do painel
create or replace function public.suporte_painel(p_filtro text default 'todas', p_q text default null, p_limite int default 100)
returns jsonb language plpgsql stable security definer set search_path to 'public' set jit to off as $function$
declare f text := coalesce(nullif(btrim(p_filtro), ''), 'todas'); q text := nullif(btrim(coalesce(p_q, '')), '');
        qd text; lim int := least(greatest(coalesce(p_limite, 100), 1), 300);
        m_alta int := greatest(1, public._p('suporte.min_alta', 5)::int); m_urg int; ids uuid[];
begin
  if not public.suporte_pode() then raise exception 'Você não tem permissão para ver esta tela'; end if;
  if f not in ('todas', 'nao_respondidas', 'urgentes', 'motoboys', 'empresas', 'online') then raise exception 'Filtro inválido'; end if;
  if q is not null and length(q) > 80 then q := left(q, 80); end if;
  m_urg := greatest(m_alta + 1, public._p('suporte.min_urgente', 15)::int);
  qd := nullif(regexp_replace(coalesce(q, ''), '\D', '', 'g'), '');
  if qd is not null and length(qd) < 4 then qd := null; end if;

  -- base das abas: com busca, as pessoas que batem com o nome/telefone/e-mail (com ou sem conversa);
  -- sem busca, quem tem não lida + quem espera resposta + fixadas + as 150 conversas mais recentes
  if q is not null then
    select array_agg(x.user_id) into ids from (
      select p.user_id from public.perfis p
      left join public.suporte_conversas_ult k on k.user_id = p.user_id
      where p.nome ilike '%' || q || '%' or coalesce(p.marca_nome, '') ilike '%' || q || '%' or coalesce(p.email, '') ilike '%' || q || '%'
         or (qd is not null and regexp_replace(p.telefone, '\D', '', 'g') like '%' || qd || '%')
      order by k.ult_em desc nulls last, p.nome limit 200) x;
  else
    select array_agg(x.user_id) into ids from (
      select n.user_id from public.suporte_msgs n where not n.de_admin and not n.lida
      union select e.user_id from public.suporte_espera e
      union select mk.user_id from public.suporte_marcas mk where mk.fixada
      union (select k.user_id from public.suporte_conversas_ult k order by k.ult_em desc limit 150)) x;
  end if;

  -- uma consulta só: linhas da base (CTE materializada, sem tabela temporária), quem está online, contagens e a lista do filtro
  return (
    with lb as materialized (select * from public._sup_linhas(coalesce(ids, '{}'), m_alta, m_urg)),
    onl as materialized (   -- online agora (app aberto ou GPS nos últimos 3 min): mesma regra de ocorrencias_painel, só motoboys e empresas
      select p.user_id, greatest(p.visto_em, l.atualizado_em) v from public.perfis p left join public.localizacoes l on l.user_id = p.user_id
      where greatest(p.visto_em, l.atualizado_em) > now() - interval '3 minutes' and (q is null or p.user_id = any(coalesce(ids, '{}')))),
    lo as materialized (
      select * from public._sup_linhas(case when f = 'online' then (select array_agg(o.user_id) from (select user_id from onl order by v desc limit lim) o) else '{}'::uuid[] end, m_alta, m_urg)),
    src as (select * from lb where f <> 'online' union all select * from lo where f = 'online')
    select jsonb_build_object('agora', now(), 'filtro', f, 'limites', jsonb_build_object('alta', m_alta, 'urgente', m_urg),
      'contagens', (select jsonb_build_object(
           'todas', count(*) filter (where tem_conversa),
           'nao_respondidas', count(*) filter (where espera_desde is not null),
           'urgentes', count(*) filter (where prioridade = 'urgente'),
           'motoboys', count(*) filter (where tem_conversa and tipo = 'prestador'),
           'empresas', count(*) filter (where tem_conversa and tipo = 'contratante'),
           'nao_lidas', count(*) filter (where nao_lidas > 0),
           'online', (select count(*) from onl)) from lb),
      'conversas', (select coalesce(jsonb_agg(to_jsonb(r) - 'rank' order by r.fixada desc, r.rank, r.espera_desde asc nulls last, r.ultima_em desc nulls last, r.nome), '[]'::jsonb)
                    from (select * from src l
                          where case f when 'todas' then l.tem_conversa or q is not null
                                       when 'nao_respondidas' then l.espera_desde is not null
                                       when 'urgentes' then l.prioridade = 'urgente'
                                       when 'motoboys' then l.tipo = 'prestador' and (l.tem_conversa or q is not null)
                                       when 'empresas' then l.tipo = 'contratante' and (l.tem_conversa or q is not null)
                                       else true end
                          order by l.fixada desc, l.rank, l.espera_desde asc nulls last, l.ultima_em desc nulls last, l.nome
                          limit lim) r)));
end $function$;
revoke all on function public.suporte_painel(text, text, int) from public, anon;
grant execute on function public.suporte_painel(text, text, int) to authenticated, service_role;

-- ===================================================================== topo da conversa aberta
create or replace function public.suporte_cabecalho(p_user uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' set jit to off as $function$
declare r jsonb; p public.perfis; mk public.suporte_marcas;
        m_alta int := greatest(1, public._p('suporte.min_alta', 5)::int); m_urg int;
begin
  if not public.suporte_pode() then raise exception 'Você não tem permissão para ver esta tela'; end if;
  if p_user is null then raise exception 'Escolha a conversa'; end if;
  m_urg := greatest(m_alta + 1, public._p('suporte.min_urgente', 15)::int);
  select * into p from public.perfis where user_id = p_user;
  if p.user_id is null then raise exception 'Cadastro não encontrado'; end if;
  select * into mk from public.suporte_marcas where user_id = p_user;
  select to_jsonb(l) - 'rank' into r from public._sup_linhas(array[p_user], m_alta, m_urg) l;
  return r || jsonb_build_object(
    'email', p.email, 'cidade', p.cidade, 'veiculo', p.veiculo, 'placa', p.placa, 'envia', p.envia, 'recebe', p.recebe,
    'bloqueado_ate', p.bloqueado_ate, 'bloqueio_motivo', case when p.status = 'bloqueado' then p.bloqueio_motivo end,
    -- "visto": o usuário lê todas as mensagens do suporte de uma vez (suporte_listar); as de id ≤ lidas_ate ele já viu
    'lidas_ate', coalesce((select max(m.id) from public.suporte_msgs m where m.user_id = p_user and m.de_admin and m.tipo <> 'sistema' and m.lida), 0),
    'fixada_por', case when mk.fixada then public._nome_de(mk.fixada_por) end,
    'resolvida_por', case when mk.resolvida_em is not null then public._nome_de(mk.resolvida_por) end,
    'fretes', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero, 'status', s.status,
                       'papel', case when s.pego_por = p_user then 'pegou' else 'soltou' end) order by s.atualizado_em desc), '[]'::jsonb)
               from (select * from public.servicos s where (s.pego_por = p_user or s.criado_por = p_user)
                       and s.status in ('aberto', 'aceito', 'em_andamento') and s.excluido_em is null
                     order by s.atualizado_em desc limit 5) s));
end $function$;
revoke all on function public.suporte_cabecalho(uuid) from public, anon;
grant execute on function public.suporte_cabecalho(uuid) to authenticated, service_role;

-- ===================================================================== fixar / resolver
create or replace function public.suporte_marcar(p_user uuid, p_fixar boolean default null, p_resolver boolean default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.suporte_pode() then raise exception 'Você não tem permissão para atender o suporte'; end if;
  if p_user is null or not exists (select 1 from public.perfis where user_id = p_user) then raise exception 'Cadastro não encontrado'; end if;
  if p_fixar is null and p_resolver is null then raise exception 'Nada para mudar'; end if;
  insert into public.suporte_marcas (user_id) values (p_user) on conflict (user_id) do nothing;
  if p_fixar is not null then
    update public.suporte_marcas set fixada = p_fixar, fixada_por = case when p_fixar then auth.uid() end,
           fixada_em = case when p_fixar then now() end, atualizado_em = now() where user_id = p_user;
  end if;
  if p_resolver is true then
    update public.suporte_marcas set resolvida_em = now(), resolvida_por = auth.uid(), atualizado_em = now() where user_id = p_user;
    delete from public.suporte_espera where user_id = p_user;                                        -- sai da fila de espera
    update public.suporte_msgs m set lida = true where m.user_id = p_user and not m.de_admin and not m.lida;   -- e das não lidas
  elsif p_resolver is false then
    update public.suporte_marcas set resolvida_em = null, resolvida_por = null, atualizado_em = now() where user_id = p_user;
    perform public._sup_espera_recalc(p_user);                                                       -- volta a esperar, se for o caso
  end if;
  return public.suporte_cabecalho(p_user);
end $function$;
revoke all on function public.suporte_marcar(uuid, boolean, boolean) from public, anon;
grant execute on function public.suporte_marcar(uuid, boolean, boolean) to authenticated, service_role;
