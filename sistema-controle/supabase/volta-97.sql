-- volta-97.sql — desfaz a 97-painel-dono.sql (volta ao estado de 84..93 + 95 + 96; não mexe na 98).
-- ATENÇÃO: apaga cfg_parametros e cfg_historico (os valores do painel e o histórico se perdem). Se precisar guardar,
-- exporte antes:  select * from public.cfg_parametros;  select * from public.cfg_historico;
-- As regras voltam aos valores fixos de antes (taxa de deslocamento = creditos.taxa_desloc ou 15, 48 h, 1/3/7 dias, …).
-- Os corpos das funções abaixo são os da produção + 84..93 + 95 + 96 (lidos do espelho vei_modelo com pg_get_functiondef):
-- cfg_salvar com veículos novos e veic_tab, servico_soltar com retorno e ajudante, servico_candidatar e adm_alertas_pagamento da 96.
-- Reaplicável.
begin;

drop trigger if exists a0_pausar_fretes on public.servicos;
drop trigger if exists cfg_creditos_mescla on public.config_sistema;
drop trigger if exists tg_cfg_historico on public.config_sistema;

-- política e grants de config_sistema como antes (o RLS sem política de escrita já barrava gravação direta)
drop policy if exists config_ler on public.config_sistema;
create policy config_ler on public.config_sistema for select to authenticated using (public.is_membro());
grant insert, update, delete on table public.config_sistema to authenticated;

-- _taxa_desloc_valor()
CREATE OR REPLACE FUNCTION public._taxa_desloc_valor()
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((select nullif(valor->>'taxa_desloc','')::numeric from public.config_sistema where chave = 'creditos'), 15);
$function$

;

-- _baixas_pendentes(uuid)
CREATE OR REPLACE FUNCTION public._baixas_pendentes(p_user uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select count(*)::int from public.servicos
  where pego_por = p_user and status = 'concluido' and recebido_em is null and nao_recebi_em is null
    and concluido_em < now() - interval '48 hours';
$function$

;

-- bloquear_cadastro(uuid,integer,text)
CREATE OR REPLACE FUNCTION public.bloquear_cadastro(p_user uuid, p_dias integer, p_motivo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare m text := trim(coalesce(p_motivo,''));
begin
  perform public._alvo_cadastro(p_user);
  perform public._perm_admin('admin_bloquear');
  if p_dias is not null and p_dias not in (1,3,7) then raise exception 'Prazo inválido (1, 3 ou 7 dias)'; end if;
  if length(m) < 3 then raise exception 'Escreva o motivo do bloqueio'; end if;
  if length(m) > 500 then raise exception 'Motivo muito longo (máx. 500 letras)'; end if;
  if not exists (select 1 from public.perfis where user_id = p_user) then raise exception 'Cadastro não encontrado'; end if;
  update public.membros set ativo = false where user_id = p_user and papel in ('prestador','contratante');
  update public.perfis set status = 'bloqueado', bloqueio_motivo = m, bloqueado_em = now(), bloqueado_por = auth.uid(),
    bloqueado_ate = case when p_dias is null then null else now() + make_interval(days => p_dias) end, atualizado_em = now()
  where user_id = p_user;
  return 'ok';
end $function$

;

-- cfg_liberar_perfil(text,text)
CREATE OR REPLACE FUNCTION public.cfg_liberar_perfil(p_email text, p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid; em text := lower(trim(p_email)); cod text; i int;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if p_tipo not in ('contratante','prestador') then raise exception 'Tipo inválido'; end if;

  select id into uid from auth.users where lower(email) = em;
  if uid is null then raise exception 'O e-mail % ainda não criou o acesso no sistema', p_email; end if;
  if exists (select 1 from public.membros where user_id = uid and papel in ('dono','admin','funcionario','orcamento')) then
    raise exception 'Este e-mail já faz parte da equipe do Soltou, Pegou'; end if;
  if exists (select 1 from public.perfis where user_id = uid) then
    raise exception 'Este e-mail já tem um cadastro'; end if;

  -- já liberado antes e ainda não usou? aproveita o mesmo convite, só acerta o tipo
  select codigo into cod from public.convites
   where para_user = uid and ativo and usos < usos_max and (expira_em is null or expira_em > now())
     and excluido_em is null
   order by criado_em desc limit 1;
  if cod is not null then
    update public.convites set tipo = p_tipo, ambos = (p_tipo = 'prestador') where codigo = cod;
    return cod;
  end if;

  for i in 1..10 loop
    cod := 'SP'||upper(substr(replace(gen_random_uuid()::text,'-',''), 1, 6));
    exit when not exists (select 1 from public.convites where codigo = cod);
  end loop;
  insert into public.convites (codigo, tipo, descricao, usos_max, expira_em, para_user, ambos)
  values (cod, p_tipo, 'Liberado para '||em, 1, now() + interval '30 days', uid, p_tipo = 'prestador');
  return cod;
end $function$

;

-- servico_soltar(jsonb)
CREATE OR REPLACE FUNCTION public.servico_soltar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric; viag boolean; ref timestamptz; prazo timestamptz; enc boolean; base numeric; np int; mins int;
        ret boolean; km_ida numeric; rv numeric; aj numeric := 0; pi jsonb; ul jsonb;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') is distinct from 'array' or jsonb_array_length(p->'paradas') not between 1 and 20 then raise exception 'Informe de 1 a 20 entregas'; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  begin km := nullif(p->>'km','')::numeric; exception when others then km := null; end;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  begin ag := nullif(p->>'agendado_para','')::timestamptz; exception when others then raise exception 'Data do agendamento inválida'; end;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + interval '60 days') then raise exception 'Data do agendamento inválida'; end if;
  begin extra := coalesce(nullif(p->>'extra','')::numeric, 0); exception when others then raise exception 'Valor extra inválido'; end;
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > 100 then raise exception 'O extra pode ser de no máximo R$ 100'; end if;
  extra := floor(extra);
  begin mins := round(nullif(p->>'minutos','')::numeric)::int; exception when others then mins := null; end;
  np := jsonb_array_length(p->'paradas');
  begin enc := coalesce((p->>'encaixe')::boolean, km > 90 and np = 1); exception when others then enc := km > 90 and np = 1; end;
  if km > 90 and np > 1 and enc then raise exception 'Viagem (acima de 90 km) com mais de uma entrega não pode ser encaixe'; end if;
  viag := km > 90 and enc;
  if viag then
    base := public._km_cobrado(km) * 1.00;
    ref := coalesce(ag, now());
    prazo := ((ref at time zone 'America/Sao_Paulo')::date + time '18:00') at time zone 'America/Sao_Paulo';
    if prazo <= ref + interval '30 minutes' then prazo := prazo + interval '1 day'; end if;
  else
    base := public._preco_tabela(km, np, p->>'veiculo');
  end if;
  -- 96: retorno com regra do veículo = frete de ida + retorno_pct% (mínimo: a mínima do veículo). Sem regra (moto): como antes.
  ret := coalesce(nullif(p->>'retorno','')::boolean, false);
  if ret and not viag and np >= 2 and public._veic_regra(p->>'veiculo','retorno_pct') is not null then
    ul := p->'paradas'->(np-1);
    if public._dist_km(public._num(ul->>'la')::float8, public._num(ul->>'lo')::float8,
                       public._num(p->'retirada'->>'la')::float8, public._num(p->'retirada'->>'lo')::float8) > 0.5 then
      raise exception 'No retorno, o último endereço precisa ser o da retirada'; end if;
    pi := jsonb_set(p, '{paradas}', (p->'paradas') - (np-1));
    begin km_ida := nullif(p->>'km_ida','')::numeric; exception when others then km_ida := null; end;
    if km_ida is null or km_ida <= 0 or km_ida > km then raise exception 'Distância de ida inválida. Calcule a rota de novo.'; end if;
    km_ida := greatest(km_ida, public._km_reta(pi));
    base := public._preco_tabela(km_ida, np - 1, p->>'veiculo');
    rv := public._retorno_valor(p->>'veiculo', base);
    base := base + rv;
  else
    ret := ret and np >= 2;
  end if;
  -- 96: ajudante (só veículo com valor de ajudante)
  if coalesce(nullif(p->>'ajudante','')::boolean, false) then
    aj := public._veic_regra(p->>'veiculo','ajudante');
    if aj is null then raise exception 'Ajudante não está disponível para esse veículo'; end if;
    base := base + aj;
  end if;
  begin
    insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag, aceita_encaixe, viagem, prazo_ate, retorno, ajudante)
    values (auth.uid(), p->'retirada', p->'paradas', km, mins, p->>'veiculo',
            base + extra, extra, ag, left(nullif(concat_ws(' · ', case when aj > 0 then '👷 Precisa de ajudante (R$ '||replace(to_char(aj,'FM9990.00'),'.',',')||' no valor)' end, nullif(trim(p->>'obs'),'')),''), 500),
            case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end, enc, viag, prazo, coalesce(ret,false), coalesce(aj,0))
    returning id into novo;
  exception when check_violation then
    raise exception 'Não deu para soltar: algum dado ficou fora do permitido (valor, distância ou observação muito longa). Confira e tente de novo.';
  end;
  return novo;
end $function$

;

-- servico_aumentar(uuid,numeric)
CREATE OR REPLACE FUNCTION public.servico_aumentar(p_id uuid, p_valor numeric)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; base numeric; novo numeric; extra numeric; fmt text;
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.criado_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'aberto' then raise exception 'O valor só pode subir enquanto o serviço está solto, sem ninguém escolhido'; end if;
  novo := round(coalesce(p_valor, 0), 2);
  if novo <= s.valor then
    raise exception 'O novo valor precisa ser maior que o atual (R$ %)', replace(to_char(s.valor,'FM9999990.00'),'.',',');
  end if;
  base := s.valor - coalesce(s.extra_frete, 0);          -- o que a tabela oficial cobra por este serviço
  extra := novo - base;
  if extra > 100 then
    raise exception 'O máximo acima da tabela é R$ 100,00 — a tabela deste serviço é R$ % (dá para ir até R$ %)',
      replace(to_char(base,'FM9999990.00'),'.',','), replace(to_char(base + 100,'FM9999990.00'),'.',',');
  end if;
  update public.servicos set
    valor = novo, extra_frete = extra,
    valor_inicial = coalesce(s.valor_inicial, s.valor),
    aumentos = coalesce(s.aumentos, 0) + 1,
    aumentado_em = now(), atualizado_em = now()
  where id = p_id;
  fmt := replace(to_char(novo,'FM9999990.00'),'.',',');
  insert into public.avisos (user_id, tipo, titulo, texto, servico_id)
  select c.prestador_id, 'aumento', '⬆ Valor maior no serviço #'||s.numero, 'Agora está R$ '||fmt||'. É de quem pegar primeiro.', s.id
  from public.candidaturas c where c.servico_id = p_id and c.status = 'ativa' and c.prestador_id is not null;
  return novo;
end $function$

;

-- comunicado_criar(text,text,text,uuid)
CREATE OR REPLACE FUNCTION public.comunicado_criar(p_titulo text, p_texto text, p_destino text DEFAULT 'todos'::text, p_user uuid DEFAULT NULL::uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare i bigint; a record; ti text; st text;
begin
  if not public._sou_adm() then raise exception 'Só administrador pode enviar comunicado'; end if;
  if p_destino not in ('todos','envia','recebe','usuario') then raise exception 'Destino inválido'; end if;
  if p_destino = 'usuario' and p_user is null then raise exception 'Escolha a pessoa'; end if;
  ti := left(coalesce(nullif(btrim(p_titulo),''), btrim(p_texto)), 80);
  -- mensagem para uma pessoa só vai direto; para grupos precisa da aprovação de outro administrador
  st := case when p_destino = 'usuario' then 'aprovado' else 'pendente' end;
  insert into public.comunicados (titulo, texto, criado_por, destino, destino_user, status, decidido_em)
  values (ti, btrim(p_texto), auth.uid(), p_destino, case when p_destino='usuario' then p_user end, st, case when st='aprovado' then now() end) returning id into i;
  if st = 'pendente' then
    for a in select user_id from public.membros where ativo and removido_em is null and papel in ('dono','admin') and user_id <> auth.uid() loop
      perform public._aviso(a.user_id, 'comunicado', '📢 Mensagem aguardando sua aprovação', left(ti,120), null);
    end loop;
  end if;
  return i;
end $function$

;

-- adm_painel(date,date)
CREATE OR REPLACE FUNCTION public.adm_painel(p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$

;

-- servico_candidatar(uuid)
CREATE OR REPLACE FUNCTION public.servico_candidatar(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); s public.servicos; cfg jsonb; maxc int; n int; loc public.localizacoes; dist numeric;
        r0 numeric; rmax numeric; amp int; todos int; rtodos numeric; passo int;
begin
  if public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  for passo in 1..2 loop
    if passo = 1 then select * into s from public.servicos where id = p_id;
    else select * into s from public.servicos where id = p_id for update; end if;
    if s.id is null or s.status <> 'aberto' then raise exception 'Este serviço não está mais aberto'; end if;
    if s.criado_por = auth.uid() then raise exception 'Você não pode pegar o próprio serviço'; end if;
    if not (s.veiculo = any(public._veic_compat(me.veiculo))) then
      raise exception 'Este serviço é para outro tipo de veículo'; end if;
    if passo = 1 then
      select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
      maxc := coalesce((cfg->>'max_candidatos')::int, 3);
      amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5);
      todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
      rtodos := case when public._num(cfg->>'raio_todos_km') > 0 then public._num(cfg->>'raio_todos_km')::numeric end;
      select * into loc from public.localizacoes where user_id = auth.uid();
    end if;
    r0 := public._raio_v(cfg, s.veiculo, 'raio_inicial_km', coalesce((cfg->>'raio_inicial_km')::numeric, 3));
    rmax := public._raio_v(cfg, s.veiculo, 'raio_maximo_km', coalesce((cfg->>'raio_maximo_km')::numeric, 10));
    if loc.user_id is null or loc.atualizado_em < now() - interval '10 minutes' then raise exception 'Libere sua localização para se candidatar'; end if;
    if passo = 2 then perform pg_advisory_xact_lock(hashtextextended('sp-prestador:' || auth.uid()::text, 0)); end if;   -- fila com servico_escolher
    if not public._encaixe_ok(auth.uid(), s, loc.lat, loc.lon) then raise exception 'Você está com um serviço em andamento. Só dá para pegar outro se os dois aceitarem encaixe e forem no mesmo sentido.'; end if;
    dist := round(public._dist_km(loc.lat, loc.lon, (s.retirada->>'la')::double precision, (s.retirada->>'lo')::double precision)::numeric, 1);
    -- mesma regra da lista: raio inicial, depois de "amp" min o raio máximo, depois de "todos" min qualquer distância
    -- (ou até raio_todos_km, se preenchido); agendado: todos (ou até raio_todos_km)
    if s.agendado_para is null and not (dist <= r0
          or (s.criado_em <= now() - make_interval(mins => amp) and dist <= rmax)
          or (s.criado_em <= now() - make_interval(mins => todos) and (rtodos is null or dist <= rtodos)))
       or s.agendado_para is not null and rtodos is not null and not (dist <= rtodos) then
      raise exception 'Você está longe demais da retirada'; end if;
    if exists (select 1 from public.candidaturas where servico_id = p_id and prestador_id = auth.uid() and status = 'ativa') then return 'ja'; end if;
    select count(*) into n from public.candidaturas where servico_id = p_id and status = 'ativa';
    if n >= maxc then raise exception 'Este serviço já tem % candidatos', maxc; end if;
  end loop;
  insert into public.candidaturas (servico_id, prestador_id, distancia_km) values (p_id, auth.uid(), dist)
  on conflict (servico_id, prestador_id) do update set status = 'ativa', distancia_km = excluded.distancia_km, criado_em = now();
  if s.agendado_para is not null then
    update public.servicos set status = 'aceito', pego_por = auth.uid(), atualizado_em = now() where id = p_id;
    update public.candidaturas set status = case when prestador_id = auth.uid() then 'escolhida' else 'recusada' end
    where servico_id = p_id and status = 'ativa';
    perform public._rastreio_preparar(p_id);   -- igual ao escolhido: rastreio desde o aceito (76)
    insert into public.mensagens (servico_id, autor, texto)
    values (p_id, auth.uid(), 'Aceitei o serviço agendado. Combine os detalhes da retirada por aqui.');
    return 'aceito';
  end if;
  return 'ok';
end $function$

;

-- servicos_proximos(double precision,double precision)
CREATE OR REPLACE FUNCTION public.servicos_proximos(p_lat double precision, p_lon double precision)
 RETURNS TABLE(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text, valor numeric, agendado_para timestamp with time zone, obs text, criado_em timestamp with time zone, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean, valor_inicial numeric, aumentado_em timestamp with time zone, forma_pag text, quem_envia text, extra_frete numeric, viagem boolean, prazo_ate timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); uid uuid := auth.uid();
begin
  if public._baixas_pendentes(uid) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Localização inválida'; end if;
  perform public._pos_gravar(uid, p_lat, p_lon);
  return query
    select s.id, s.numero, s.retirada, s.paradas, s.km, s.minutos, s.veiculo, s.valor, s.agendado_para, s.obs, s.criado_em,
           l.distancia_km, l.candidatos, l.max_candidatos, l.eu_candidato, s.valor_inicial, s.aumentado_em, s.forma_pag,
           (select coalesce(nullif(pe.marca_nome,''), pe.nome) from public.perfis pe where pe.user_id = s.criado_por),
           s.extra_frete, s.viagem, s.prazo_ate
    from public._proximos_lista(uid, me, p_lat, p_lon) l
    join public.servicos s on s.id = l.id
    order by l.ord;
end $function$

;

-- minha_disponibilidade(boolean)
CREATE OR REPLACE FUNCTION public.minha_disponibilidade(p_ligar boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo();
begin
  if p_ligar and public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  update public.perfis set disponivel = coalesce(p_ligar,false), disponivel_em = now() where user_id = auth.uid();
  if not coalesce(p_ligar,false) then
    delete from public.localizacoes where user_id = auth.uid();
    delete from public.disp_tokens where user_id = auth.uid();
    perform 1 from public.servicos s
     where s.id in (select c.servico_id from public.candidaturas c where c.prestador_id = auth.uid() and c.status = 'ativa')
     order by s.id for update;
    update public.candidaturas set status = 'desistiu' where prestador_id = auth.uid() and status = 'ativa';
  end if;
  return coalesce(p_ligar,false);
end $function$

;

-- adm_alertas_pagamento()
CREATE OR REPLACE FUNCTION public.adm_alertas_pagamento()
 RETURNS TABLE(id uuid, numero bigint, tipo text, quem_enviou text, quem_pegou text, tel_enviou text, tel_pegou text, valor numeric, concluido_em timestamp with time zone, pago_em timestamp with time zone, pag_comprovante text, nao_recebi_em timestamp with time zone, nao_recebi_obs text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.id, s.numero, case when s.nao_recebi_em is not null then 'nao_recebi' else 'sem_baixa' end,
           pe.nome, pp.nome, pe.telefone, pp.telefone, s.valor + coalesce(s.espera_valor,0) + public._multa_de(s), s.concluido_em, s.pago_em,
           s.pag_comprovante, s.nao_recebi_em, s.nao_recebi_obs
    from public.servicos s left join public.perfis pe on pe.user_id = s.criado_por left join public.perfis pp on pp.user_id = s.pego_por
    where s.status = 'concluido' and s.recebido_em is null
      and (s.nao_recebi_em is not null or s.concluido_em < now() - interval '48 hours')
    order by (s.nao_recebi_em is not null) desc, s.concluido_em;
end $function$

;

-- cfg_salvar(text,jsonb)
CREATE OR REPLACE FUNCTION public.cfg_salvar(p_chave text, p_valor jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  perform public._exige_dono();
  if p_chave = 'distribuicao' then
    v := public._cfg_distribuicao(p_valor);
  elsif p_chave = 'permissoes' then
    v := public._cfg_permissoes(p_valor);
  elsif p_chave = 'distribuicao_antiga' then
    if (p_valor->>'raio_inicial_km')::numeric not between 0.5 and 50
       or (p_valor->>'raio_maximo_km')::numeric not between 0.5 and 100
       or (p_valor->>'raio_maximo_km')::numeric < (p_valor->>'raio_inicial_km')::numeric
       or (p_valor->>'minutos_ate_ampliar')::int not between 1 and 120
       or coalesce((p_valor->>'minutos_para_todos')::int, 10) not between 1 and 240
       or coalesce((p_valor->>'minutos_para_todos')::int, 10) < (p_valor->>'minutos_ate_ampliar')::int
       or (p_valor->>'max_candidatos')::int not between 1 and 20 then
      raise exception 'Valores de distribuição inválidos'; end if;
    v := jsonb_build_object('raio_inicial_km',(p_valor->>'raio_inicial_km')::numeric,'minutos_ate_ampliar',(p_valor->>'minutos_ate_ampliar')::int,
                            'raio_maximo_km',(p_valor->>'raio_maximo_km')::numeric,'minutos_para_todos',coalesce((p_valor->>'minutos_para_todos')::int,10),
                            'max_candidatos',(p_valor->>'max_candidatos')::int);
  elsif p_chave = 'espera' then
    if (p_valor->>'minutos_gratis')::int not between 0 and 120 or (p_valor->>'valor_minuto')::numeric not between 0 and 50 then
      raise exception 'Valores de espera inválidos'; end if;
    v := jsonb_build_object('minutos_gratis',(p_valor->>'minutos_gratis')::int,'valor_minuto',(p_valor->>'valor_minuto')::numeric);
  elsif p_chave = 'creditos' then
    if coalesce((p_valor->>'valor_credito')::numeric,1) not between 0.01 and 1000
       or coalesce((p_valor->>'creditos_envia')::numeric,1) not between 0 and 1000
       or coalesce((p_valor->>'creditos_pega')::numeric,1) not between 0 and 1000 then
      raise exception 'Valores de créditos inválidos'; end if;
    v := jsonb_build_object('valor_credito',(p_valor->>'valor_credito')::numeric,
                            'creditos_envia',(p_valor->>'creditos_envia')::numeric,'creditos_pega',(p_valor->>'creditos_pega')::numeric,
                            'cobrar',coalesce((p_valor->>'cobrar')::boolean,(select (c.valor->>'cobrar')::boolean from public.config_sistema c where c.chave='creditos'),false),
                            'boas_vindas',greatest(coalesce((p_valor->>'boas_vindas')::numeric,(select (c.valor->>'boas_vindas')::numeric from public.config_sistema c where c.chave='creditos'),0),0));
  elsif p_chave = 'veiculos' then
    -- 96: todos os veículos da lista; o que não veio na tela fica como estava (app antigo não desliga os novos)
    select jsonb_object_agg(k, coalesce((p_valor->>k)::boolean,
             case when k in ('moto','carro','utilitario','caminhao') then false
                  else coalesce((select (c.valor->>k)::boolean from public.config_sistema c where c.chave='veiculos'), false) end))
      into v from unnest(public._veic_lista()) k;
    if not exists (select 1 from jsonb_each_text(v) e where e.value::boolean) then
      raise exception 'Libere pelo menos um tipo de veículo'; end if;
  elsif p_chave = 'tabela_oficial' then
    if (p_valor->>'faixa1_km')::numeric not between 1 and 50
       or (p_valor->>'faixa2_km')::numeric not between 2 and 200
       or (p_valor->>'faixa2_km')::numeric <= (p_valor->>'faixa1_km')::numeric
       or (p_valor->>'faixa1_valor')::numeric not between 1 and 5000
       or (p_valor->>'faixa2_valor')::numeric not between 1 and 5000
       or (p_valor->>'faixa2_valor')::numeric < (p_valor->>'faixa1_valor')::numeric
       or (p_valor->>'por_km_acima')::numeric not between 0.1 and 100
       or (p_valor->>'ponto_extra')::numeric not between 0 and 500
       or (p_valor->'fator'->>'carro')::numeric not between 1 and 20
       or (p_valor->'fator'->>'utilitario')::numeric not between 1 and 20
       or (p_valor->'fator'->>'caminhao')::numeric not between 1 and 20 then
      raise exception 'Valores da tabela inválidos. Confira as faixas e os multiplicadores.'; end if;
    v := jsonb_build_object('faixa1_km',(p_valor->>'faixa1_km')::numeric,'faixa1_valor',(p_valor->>'faixa1_valor')::numeric,
                            'faixa2_km',(p_valor->>'faixa2_km')::numeric,'faixa2_valor',(p_valor->>'faixa2_valor')::numeric,
                            'por_km_acima',(p_valor->>'por_km_acima')::numeric,'ponto_extra',(p_valor->>'ponto_extra')::numeric,
                            'fator',jsonb_build_object('carro',(p_valor->'fator'->>'carro')::numeric,'utilitario',(p_valor->'fator'->>'utilitario')::numeric,
                                                       'caminhao',(p_valor->'fator'->>'caminhao')::numeric)) || public._carro_tab(p_valor) || public._veic_tab(p_valor);
  else
    raise exception 'Configuração desconhecida';
  end if;
  update public.config_sistema set valor = v, atualizado_em = now(), atualizado_por = auth.uid() where chave = p_chave;
  return 'ok';
end $function$

;

drop function if exists public.cfg_voltar(bigint);
drop function if exists public._cfg_salvar_int(text, jsonb, text, text);
drop function if exists public._cfg_n(jsonb, text[], text, boolean);
drop function if exists public._cfg_b(jsonb, text, text);
drop function if exists public._tg_cfg_creditos_mescla();
drop function if exists public.cfg_historico_listar(text, int, int);
drop function if exists public.cfg_param_padrao(text);
drop function if exists public.cfg_param_salvar(text, jsonb, text);
drop function if exists public._cfg_param_gravar(text, jsonb, text, text);
drop function if exists public.cfg_painel();
drop function if exists public.cfg_publico();
drop function if exists public._tg_pausar_fretes();
drop function if exists public._lista_ou(int[]);
drop function if exists public._cfg_fmt(numeric);
drop function if exists public._p(text, numeric);
drop function if exists public._pb(text, boolean);
drop function if exists public._pl(text, int[]);
drop function if exists public._pt(text, text);
drop table if exists public.cfg_historico;
drop table if exists public.cfg_parametros;
drop function if exists public._tg_cfg_historico();

commit;
