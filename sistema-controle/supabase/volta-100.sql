-- volta-100.sql — desfaz a 100-decisoes-dono.sql (volta ao estado de 84..99).
-- Os 3 corpos abaixo foram lidos do prod_modelo (produção de hoje, 84..99) com pg_get_functiondef.
-- Apaga os 2 parâmetros (e o histórico deles), _docs_faltando_pegar, _lista_e e dono_docs_pegar_resumo. Reaplicável.
begin;
CREATE OR REPLACE FUNCTION public.servico_candidatar(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); s public.servicos; cfg jsonb; maxc int; n int; loc public.localizacoes; dist numeric;
        r0 numeric; rmax numeric; amp int; todos int; rtodos numeric; passo int;
begin
  if public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de % horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.', public._p('pagamento.horas_baixa_motoboy', 48)::int; end if;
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
CREATE OR REPLACE FUNCTION public.servico_escolher(p_id uuid, p_prestador uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; st text; la double precision; lo double precision;
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.criado_por <> auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'aberto' then raise exception 'Este serviço já tem alguém escolhido'; end if;
  select c.status into st from public.candidaturas c where c.servico_id = p_id and c.prestador_id = p_prestador for update;
  if st is distinct from 'ativa' then raise exception 'Este candidato desistiu. Escolha outro.'; end if;
  if not exists (select 1 from public.membros m join public.perfis p on p.user_id = m.user_id
                 where m.user_id = p_prestador and m.ativo and m.removido_em is null and p.status = 'aprovado') then
    raise exception 'Este candidato não está mais ativo. Escolha outro.'; end if;
  -- uma decisão por motoboy de cada vez: duas empresas escolhendo o mesmo motoboy ao mesmo tempo ficam em fila
  perform pg_advisory_xact_lock(hashtextextended('sp-prestador:' || p_prestador::text, 0));
  if exists (select 1 from public.servicos x where x.pego_por = p_prestador and x.status in ('aceito','em_andamento') and x.id <> p_id) then
    select l.lat, l.lon into la, lo from public.localizacoes l where l.user_id = p_prestador;
    if not public._encaixe_ok(p_prestador, s, coalesce(la, (s.retirada->>'la')::double precision), coalesce(lo, (s.retirada->>'lo')::double precision)) then
      raise exception 'Este motoboy acabou de pegar outro serviço. Escolha outro.'; end if;
  end if;
  update public.servicos set status = 'aceito', pego_por = p_prestador, atualizado_em = now() where id = p_id;
  update public.candidaturas set status = case when prestador_id = p_prestador then 'escolhida' else 'recusada' end
  where servico_id = p_id and status = 'ativa';
  perform public._rastreio_preparar(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), 'Serviço confirmado. Combine os detalhes da retirada por aqui.');
  return 'ok';
end $function$

;
CREATE OR REPLACE FUNCTION public.servico_soltar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric; viag boolean; ref timestamptz; prazo timestamptz; enc boolean; base numeric; np int; mins int;
        ret boolean; km_ida numeric; rv numeric; aj numeric := 0; pi jsonb; ul jsonb;
  c_extra numeric := least(public._p('frete.extra_maximo', 100), 100);       -- CHECK servicos.extra_frete <= 100
  c_par int := public._p('frete.max_paradas', 20)::int;
  c_ag int := public._p('agenda.dias_maximo', 60)::int;
  c_vkm numeric := public._p('viagem.km_minimo', 90);
  c_vval numeric := round(public._p('viagem.valor_km', 1.00), 2);
  c_vh int := public._p('viagem.prazo_hora', 18)::int;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') is distinct from 'array' or jsonb_array_length(p->'paradas') not between 1 and c_par then raise exception 'Informe de 1 a % entregas', c_par; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  begin km := nullif(p->>'km','')::numeric; exception when others then km := null; end;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  begin ag := nullif(p->>'agendado_para','')::timestamptz; exception when others then raise exception 'Data do agendamento inválida'; end;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + make_interval(days => c_ag)) then raise exception 'Data do agendamento inválida'; end if;
  begin extra := coalesce(nullif(p->>'extra','')::numeric, 0); exception when others then raise exception 'Valor extra inválido'; end;
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > c_extra then raise exception 'O extra pode ser de no máximo R$ %',
    case when c_extra = trunc(c_extra) then trunc(c_extra)::text else replace(to_char(c_extra,'FM9999990.00'),'.',',') end; end if;
  extra := floor(extra);
  begin mins := round(nullif(p->>'minutos','')::numeric)::int; exception when others then mins := null; end;
  np := jsonb_array_length(p->'paradas');
  begin enc := coalesce((p->>'encaixe')::boolean, km > c_vkm and np = 1); exception when others then enc := km > c_vkm and np = 1; end;
  if km > c_vkm and np > 1 and enc then raise exception 'Viagem (acima de % km) com mais de uma entrega não pode ser encaixe', public._cfg_fmt(c_vkm); end if;
  viag := km > c_vkm and enc;
  if viag then
    base := public._km_cobrado(km) * c_vval;
    ref := coalesce(ag, now());
    prazo := ((ref at time zone 'America/Sao_Paulo')::date + make_time(c_vh, 0, 0)) at time zone 'America/Sao_Paulo';
    if prazo <= ref + interval '30 minutes' then prazo := prazo + interval '1 day'; end if;
  else
    base := public._preco_tabela(km, np, p->>'veiculo');
  end if;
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
drop function if exists public.dono_docs_pegar_resumo();
drop function if exists public._docs_faltando_pegar(uuid);
drop function if exists public._lista_e(text[]);
do $$ begin perform set_config('sp.cfg_sem_hist', 'on', true); end $$;
delete from public.cfg_historico where chave in ('cadastro.exigir_docs_para_pegar', 'viagem.so_moto');
delete from public.cfg_parametros where chave in ('cadastro.exigir_docs_para_pegar', 'viagem.so_moto');
do $$ begin perform set_config('sp.cfg_sem_hist', '', true); end $$;
commit;
