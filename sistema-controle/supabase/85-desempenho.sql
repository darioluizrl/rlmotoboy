-- 85-desempenho.sql — engenheiro "banco" (revisão completa, dez/2026)
-- Índices que faltam, políticas sem reavaliar auth.uid() por linha, e 4 painéis do admin reescritos
-- para usar índice. NENHUMA regra de negócio muda: as funções devolvem exatamente o mesmo resultado
-- (conferido por sistema-controle/supabase/testes/banco.sql no espelho, com dados inventados).
-- Reaplicável: create index if not exists / create or replace / políticas só trocam se ainda forem as de hoje.
-- Ordem: roda depois da 84 (seguranca) e antes da 86/87. Não dá grant novo a ninguém.

-- ───────────────────────── 1. ÍNDICES ─────────────────────────
-- Todos pequenos (servicos tem 42 linhas hoje). Criação instantânea na produção de hoje.

-- rastreio público (rastreio_ver, servico_previsao_publica, servico_rastreio_*): servicos.rastreio_ver não tinha índice
-- → cada abertura/atualização do link do cliente (a cada 5 s) lia a tabela servicos inteira.
create index if not exists servicos_rastreio_ver_idx on public.servicos (rastreio_ver) where rastreio_ver is not null;

-- rastreio_posicao (GPS do motoboy pelo link, a cada 8 s) e rastreio_ver procuram servico_tokens por token_moto,
-- mas a chave é servico_id → varredura da tabela toda a cada posição.
create index if not exists servico_tokens_token_moto_idx on public.servico_tokens (token_moto);

-- serviços ATIVOS de um motoboy (aceito/em andamento): usado em toda posição (_loc_trilha), em servicos_proximos
-- (v_busy/_encaixe_ok), disp_ping ("meus"), adm_motoboys e adm_painel. Antes lia todo o histórico do motoboy.
create index if not exists servicos_ativos_pego_idx on public.servicos (pego_por, atualizado_em desc)
  where status in ('aceito','em_andamento');

-- serviços ativos de quem solta (_cred_reservado no soltar).
create index if not exists servicos_ativos_criado_idx on public.servicos (criado_por)
  where status in ('aberto','aceito','em_andamento');

-- baixa de pagamento pendente: motoboy (_baixas_pendentes, chamado em todo servicos_proximos/candidatar)
-- e adm_servicos ("concluído sem recebido").
create index if not exists servicos_baixa_pend_pego_idx on public.servicos (pego_por)
  where status = 'concluido' and recebido_em is null;

-- adm_servicos, 2ª lista: concluídos sem "recebido", do mais novo para o mais velho (sem isso o Postgres
-- percorria o índice de data do fim ao começo procurando por eles).
create index if not exists servicos_nao_recebido_em_idx on public.servicos (criado_em)
  where status = 'concluido' and recebido_em is null;

-- pagamento vencido de quem solta (_pag_vencidos no soltar, meu_bloqueio_pagamento, adm_bloqueios_pagamento).
create index if not exists servicos_pag_pend_criado_idx on public.servicos (criado_por)
  where status = 'concluido' and recebido_em is null;

-- painéis por período (adm_painel, adm_ranking, adm_servicos, mapa de calor) e "Meus serviços" de quem solta
-- (.eq(criado_por).order(criado_em desc).range(0,19)).
create index if not exists servicos_criado_em_idx on public.servicos (criado_em);
create index if not exists servicos_criado_por_em_idx on public.servicos (criado_por, criado_em desc);
-- o índice antigo só de criado_por fica coberto pelo novo (mesma 1ª coluna); está inchado (3 MB p/ 42 linhas).
drop index if exists public.servicos_criado_por_idx;

-- Índices apontados como "não usados" pelo advisor (perfis_convite_idx, ocorrencias_servico_idx,
-- convites_para_user_idx): NÃO removo. São de chave estrangeira / filtros que só ainda não tiveram uso,
-- ocupam 16-100 kB e evitam varredura quando um convite é apagado ou quando ocorrências crescerem.

-- ───────────────────────── 2. POLÍTICAS (advisor auth_rls_initplan) ─────────────────────────
-- Mesma regra, só embrulhando as funções em (select ...) para o Postgres calcular 1 vez por consulta
-- e não 1 vez por linha. Só troca se a política ainda for exatamente a de hoje (se a 84 mudou a regra,
-- esta parte não faz nada e avisa).
do $$
declare q text;
begin
  select qual into q from pg_policies where schemaname='public' and tablename='perfis' and policyname='perfis_ver';
  if q is null or q = '((user_id = auth.uid()) OR is_dono() OR (is_admin() AND tem_permissao(''ver_ocorrencias''::text)))' then
    drop policy if exists perfis_ver on public.perfis;
    create policy perfis_ver on public.perfis as permissive for select to authenticated
      using ((user_id = (select auth.uid())) or (select public.is_dono())
             or ((select public.is_admin()) and (select public.tem_permissao('ver_ocorrencias'))));
  elsif position('SELECT auth.uid()' in q) = 0 then
    raise notice '85: perfis_ver foi mudada por outra migração; não troquei. Atual: %', q;
  end if;

  select qual into q from pg_policies where schemaname='public' and tablename='documentos' and policyname='documentos_ver';
  if q is null or q = '((user_id = auth.uid()) OR is_dono() OR (is_admin() AND tem_permissao(''ver_ocorrencias''::text)))' then
    drop policy if exists documentos_ver on public.documentos;
    create policy documentos_ver on public.documentos as permissive for select to authenticated
      using ((user_id = (select auth.uid())) or (select public.is_dono())
             or ((select public.is_admin()) and (select public.tem_permissao('ver_ocorrencias'))));
  elsif position('SELECT auth.uid()' in q) = 0 then
    raise notice '85: documentos_ver foi mudada por outra migração; não troquei. Atual: %', q;
  end if;
end $$;

-- ───────────────────────── 3. PAINÉIS DO ADMIN (mesmo resultado, com índice) ─────────────────────────
-- adm_painel / adm_ranking: o filtro "(criado_em at time zone 'America/Sao_Paulo')::date between ..." não usa
-- índice → liam TODOS os fretes da história a cada abertura. Agora há uma faixa de criado_em com 1 dia de folga
-- (usa servicos_criado_em_idx) E o filtro original continua lá, então o conjunto de linhas é idêntico.

create or replace function public.adm_painel(p_ini date, p_fim date)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare r jsonb;
  t_ini timestamptz := (coalesce(p_ini,'2000-01-01')::timestamp at time zone 'America/Sao_Paulo') - interval '1 day';
  t_fim timestamptz := ((coalesce(p_fim,'2999-12-31') + 1)::timestamp at time zone 'America/Sao_Paulo') + interval '1 day';
begin
  if not (public.is_dono() or public.tem_permissao('ver_painel')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  with s as (
    -- só as colunas usadas (antes x.* montava a linha inteira, com os jsonb, para cada frete);
    -- "prazo" = mesma conta de public._prazo_min(x), escrita direto para não montar a linha.
    select x.status, x.iniciado_em, x.km, x.valor, x.espera_valor, x.criado_em, x.veiculo,
           extract(epoch from (x.concluido_em - x.iniciado_em))/60 as dur_min,
           extract(epoch from (x.iniciado_em - greatest(x.criado_em, coalesce(x.agendado_para, x.criado_em))))/60 as espera_inicio_min,
           coalesce(nullif(x.minutos,0), 20) * 1.5 + 15 as prazo
    from public.servicos x
    where x.criado_em >= t_ini and x.criado_em < t_fim
      and (x.criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini,'2000-01-01') and coalesce(p_fim,'2999-12-31')
  )
  select jsonb_build_object(
    'total', count(*),
    'aberto', count(*) filter (where status = 'aberto'),
    'aceito', count(*) filter (where status = 'aceito'),
    'em_andamento', count(*) filter (where status = 'em_andamento'),
    'concluido', count(*) filter (where status = 'concluido'),
    'cancelado', count(*) filter (where status = 'cancelado'),
    'no_prazo', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min <= prazo),
    'atrasado', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min > prazo),
    'sem_tempo', count(*) filter (where status = 'concluido' and dur_min is null),
    'atrasado_agora', count(*) filter (where status = 'em_andamento' and iniciado_em is not null and now() - iniciado_em > make_interval(mins => prazo::int)),
    'tempo_medio_entrega', round(avg(dur_min) filter (where status = 'concluido' and dur_min > 0)),
    'tempo_medio_inicio', round(avg(espera_inicio_min) filter (where iniciado_em is not null and espera_inicio_min >= 0)),
    'km', coalesce(round(sum(km) filter (where status = 'concluido'), 1), 0),
    'valor', coalesce(sum(valor + coalesce(espera_valor,0)) filter (where status = 'concluido'), 0),
    'por_dia', coalesce((select jsonb_agg(d order by d->>'dia') from (
        select jsonb_build_object('dia', (criado_em at time zone 'America/Sao_Paulo')::date, 'soltos', count(*),
               'concluidos', count(*) filter (where status='concluido'), 'cancelados', count(*) filter (where status='cancelado'),
               'atrasados', count(*) filter (where status='concluido' and dur_min > prazo)) d
        from s group by (criado_em at time zone 'America/Sao_Paulo')::date) z), '[]'::jsonb),
    'por_veiculo', coalesce((select jsonb_object_agg(veiculo, n) from (select veiculo, count(*) n from s group by veiculo) v), '{}'::jsonb)
  ) into r from s;
  r := r || jsonb_build_object(
    'parados', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'veiculo',x.veiculo,'km',x.km,'valor',x.valor,
                'min', round(extract(epoch from now() - greatest(x.criado_em, coalesce(x.agendado_para,x.criado_em)))/60),
                'interessados',(select count(*) from public.candidaturas c where c.servico_id = x.id and c.status = 'ativa')) order by x.criado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por
              where x.status = 'aberto' and coalesce(x.agendado_para, x.criado_em) < now() - interval '10 minutes'), '[]'::jsonb),
    'atrasados_agora', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'motoboy',m.nome,'tel_motoboy',m.telefone,
                'min', round(extract(epoch from now() - x.iniciado_em)/60), 'prazo', round(public._prazo_min(x))) order by x.iniciado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por left join public.perfis m on m.user_id = x.pego_por
              where x.status = 'em_andamento' and x.iniciado_em is not null and now() - x.iniciado_em > make_interval(mins => public._prazo_min(x)::int)), '[]'::jsonb));
  return r;
end $function$;

create or replace function public.adm_ranking(p_ini date, p_fim date)
 returns table(papel text, user_id uuid, nome text, telefone text, servicos integer, concluidos integer, cancelados integer, valor numeric, km numeric, ultimo timestamp with time zone)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  t_ini timestamptz := (coalesce(p_ini,'2000-01-01')::timestamp at time zone 'America/Sao_Paulo') - interval '1 day';
  t_fim timestamptz := ((coalesce(p_fim,'2999-12-31') + 1)::timestamp at time zone 'America/Sao_Paulo') + interval '1 day';
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
  with s as (
    select x.criado_por, x.pego_por, x.status, x.valor, x.espera_valor, x.km, x.criado_em, x.concluido_em from public.servicos x
    where x.criado_em >= t_ini and x.criado_em < t_fim
      and (x.criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini, '2000-01-01') and coalesce(p_fim, '2999-12-31')
  )
  select 'envia'::text, p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.telefone,
         count(*)::int, (count(*) filter (where s.status = 'concluido'))::int, (count(*) filter (where s.status = 'cancelado'))::int,
         coalesce(sum(s.valor + coalesce(s.espera_valor,0)) filter (where s.status = 'concluido'), 0),
         coalesce(sum(s.km) filter (where s.status <> 'cancelado'), 0), max(s.criado_em)
  from s join public.perfis p on p.user_id = s.criado_por
  group by p.user_id, p.marca_nome, p.nome, p.telefone
  union all
  select 'pega'::text, p.user_id, p.nome, p.telefone,
         count(*)::int, (count(*) filter (where s.status = 'concluido'))::int, (count(*) filter (where s.status = 'cancelado'))::int,
         coalesce(sum(s.valor + coalesce(s.espera_valor,0)) filter (where s.status = 'concluido'), 0),
         coalesce(sum(s.km) filter (where s.status = 'concluido'), 0), max(coalesce(s.concluido_em, s.criado_em))
  from s join public.perfis p on p.user_id = s.pego_por
  group by p.user_id, p.nome, p.telefone;
end $function$;

-- adm_servicos: o "OU" (últimos N dias OU concluído sem recebido) obrigava a ler a tabela toda.
-- Agora pega os 300 mais novos de cada lista (cada uma pelo seu índice; a 2ª sem repetir a 1ª) e fica com os
-- 300 mais novos da soma. Mesmas linhas, mesma ordem, mesmo limite de 300.
create or replace function public.adm_servicos(p_dias integer default 7)
 returns table(id uuid, numero bigint, status text, retirada jsonb, paradas jsonb, km numeric, veiculo text, valor numeric, agendado_para timestamp with time zone, criado_em timestamp with time zone, quem_enviou text, quem_pegou text, candidatos integer, mensagens integer, espera_min integer, espera_valor numeric, rastreio_ver text, iniciado_em timestamp with time zone, concluido_em timestamp with time zone, pago_em timestamp with time zone, recebido_em timestamp with time zone, pag_comprovante text, nao_recebi_em timestamp with time zone, nao_recebi_obs text, forma_pag text)
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare t0 timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_dias,7), 90)));
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.id, s.numero, s.status, s.retirada, s.paradas, s.km, s.veiculo, s.valor, s.agendado_para, s.criado_em,
           pe.nome, pp.nome,
           (select count(*)::int from public.candidaturas c where c.servico_id = s.id and c.status in ('ativa','escolhida')),
           (select count(*)::int from public.mensagens m where m.servico_id = s.id),
           s.espera_min, s.espera_valor, s.rastreio_ver, s.iniciado_em, s.concluido_em, s.pago_em, s.recebido_em, s.pag_comprovante,
           s.nao_recebi_em, s.nao_recebi_obs, s.forma_pag
    from (select u.* from (
            (select y.* from public.servicos y where y.criado_em > t0 order by y.criado_em desc limit 300)
            union all
            (select y.* from public.servicos y where y.status = 'concluido' and y.recebido_em is null and y.criado_em <= t0
             order by y.criado_em desc limit 300)) u
          order by u.criado_em desc limit 300) s
    left join public.perfis pe on pe.user_id = s.criado_por left join public.perfis pp on pp.user_id = s.pego_por
    order by s.criado_em desc;
end $function$;

-- comunicados_adm: _alvo_total(c) contava TODOS os perfis de novo para cada um dos 60 comunicados.
-- O total só depende do destino, então conta 1 vez por destino. Mesmo JSON.
create or replace function public.comunicados_adm()
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare k_envia int; k_recebe int; k_todos int;
begin
  if not public._sou_adm() then return '[]'::jsonb; end if;
  select count(*) into k_envia from public.perfis p where p.user_id is not null and coalesce(p.envia, p.tipo = 'contratante');
  select count(*) into k_recebe from public.perfis p where p.user_id is not null and coalesce(p.recebe, p.tipo = 'prestador');
  select count(distinct u) into k_todos from (select user_id u from public.perfis where user_id is not null
                                              union select user_id from public.membros where ativo and removido_em is null and user_id is not null) x;
  return coalesce((select jsonb_agg(x order by (x->>'id')::bigint) from (
    select jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'status',c.status,'criado_em',c.criado_em,'destino',c.destino,
      'para', case c.destino when 'usuario' then public._nome_de(c.destino_user) when 'envia' then 'Quem envia' when 'recebe' then 'Quem recebe' else 'Todos' end,
      'meu', c.criado_por = auth.uid(), 'por', public._nome_de(c.criado_por),
      'decidido_por', case when c.decidido_por is null then null else public._nome_de(c.decidido_por) end,
      'lidos', (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id),
      'total', case c.destino when 'usuario' then 1 when 'envia' then k_envia when 'recebe' then k_recebe else k_todos end) x
    from (select * from public.comunicados order by id desc limit 60) c) t), '[]'::jsonb);
end $function$;

-- ───────────────────────── 4. LIMPEZA DE DADOS ANTIGOS (DESLIGADA) ─────────────────────────
-- Proposta, não roda sozinha (não há pg_cron no plano grátis e nada chama esta função).
-- Sem argumento só CONTA o que apagaria. Para apagar de verdade: select public._limpeza_dados(true);
-- (só o postgres / painel SQL pode chamar; ninguém do app tem permissão). O Dário decide os prazos.
--   avisos lidos/antigos > 60 dias  · trilha GPS de fretes terminados > 90 dias (o mapa do frete antigo
--   fica sem a linha do caminho; o resto do frete continua) · tokens de aparelho vencidos > 30 dias.
create or replace function public._limpeza_dados(p_executar boolean default false,
  p_avisos_dias int default 60, p_trilha_dias int default 90, p_tokens_dias int default 30)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare a bigint; t bigint; k bigint; b0 bigint := pg_total_relation_size('public.avisos') + pg_total_relation_size('public.servico_trilha');
begin
  if p_avisos_dias < 30 or p_trilha_dias < 30 or p_tokens_dias < 8 then raise exception 'prazo curto demais'; end if;
  select count(*) into a from public.avisos where criado_em < now() - make_interval(days => p_avisos_dias);
  select count(*) into t from public.servico_trilha tr join public.servicos s on s.id = tr.servico_id
   where s.status in ('concluido','cancelado') and coalesce(s.concluido_em, s.cancelado_em, s.atualizado_em) < now() - make_interval(days => p_trilha_dias);
  select count(*) into k from public.disp_tokens where criado_em < now() - make_interval(days => p_tokens_dias);
  if p_executar then
    delete from public.avisos where criado_em < now() - make_interval(days => p_avisos_dias);
    delete from public.servico_trilha tr using public.servicos s
     where s.id = tr.servico_id and s.status in ('concluido','cancelado')
       and coalesce(s.concluido_em, s.cancelado_em, s.atualizado_em) < now() - make_interval(days => p_trilha_dias);
    delete from public.disp_tokens where criado_em < now() - make_interval(days => p_tokens_dias);
  end if;
  return jsonb_build_object('executou', p_executar, 'avisos', a, 'trilhas', t, 'tokens', k, 'bytes_antes', b0);
end $function$;
revoke all on function public._limpeza_dados(boolean, int, int, int) from public, anon, authenticated;

comment on function public._limpeza_dados(boolean, int, int, int) is
  'Proposta da revisão (banco): limpeza de avisos/trilhas/tokens antigos. DESLIGADA: sem argumento só conta. Ninguém do app pode chamar.';

-- ───────────────────────── 5. DEVOLVER ESPAÇO DOS ÍNDICES INCHADOS ─────────────────────────
-- Em 24/12/2026 a produção tinha 55 MB (de 77 MB do banco) em índices vazios: sobra de um teste de carga antigo
-- (~530 mil linhas inseridas e desfeitas). Ex.: índices de mensagens = 34 MB para 91 linhas; servicos = 21 MB para 42.
-- REINDEX reconstrói o índice só com as linhas que existem: não muda nenhum dado. Trava a escrita na tabela
-- enquanto roda — com o tamanho de hoje é questão de milissegundos. (Se esta migração for aplicada bem mais
-- tarde, com tabelas grandes, rode fora do horário de uso.)
reindex table public.mensagens;
reindex table public.servicos;
reindex table public.avisos;
reindex table public.perfis;
reindex table public.membros;
reindex table public.localizacoes;
reindex table public.candidaturas;
