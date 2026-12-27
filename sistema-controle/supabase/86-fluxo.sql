-- 86-fluxo.sql — revisão do fluxo do frete (engenheiro "fluxo", 24/12/2026)
-- Reaplicável (create or replace / drop ... if exists). Roda depois da 84 e da 85, por cima da produção.
-- Não muda regra de negócio (preço, raio, quem paga, foto opcional, 250 m, espera, cancelamento):
-- só fecha brechas de estado, corridas entre duas pessoas, links de rastreio que ficavam vivos
-- e mensagens de erro técnicas. Teste: testes/fluxo.sql (ciclo completo + bordas + corridas).
-- Funções recriadas aqui (as permissões de execução continuam as mesmas da produção):
--   _ponto_ok, servico_soltar, servico_aumentar, servico_candidatar, servico_escolher, servico_desistir,
--   servico_desistir_aceito, minha_disponibilidade, chat_listar, servico_entrega, servico_chegou
-- Novas (internas, ninguém de fora chama): _rastreio_preparar, _rastreio_soltar_moto, _tg_rastreio_fim (+ trigger)
-- Apagada: meu_relatorio(integer) — deixava a chamada do app ambígua (PostgREST 300 em 100% das chamadas).

begin;

-- ---------------------------------------------------------------------------
-- 1) coordenada que não é número: "Endereço ... inválido" em vez de erro técnico em inglês
-- ---------------------------------------------------------------------------
create or replace function public._ponto_ok(p jsonb)
 returns boolean language plpgsql immutable set search_path to 'public'
as $function$
begin
  return length(trim(coalesce(p->>'e',''))) between 5 and 300
     and (p->>'la')::double precision between -34 and 6 and (p->>'lo')::double precision between -75 and -28;
exception when others then
  return false;
end $function$;

-- ---------------------------------------------------------------------------
-- 2) servico_soltar: mesma regra; km/minutos/data que não são número viram mensagem em português
-- ---------------------------------------------------------------------------
create or replace function public.servico_soltar(p jsonb)
 returns uuid language plpgsql security definer set search_path to 'public'
as $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric; viag boolean; ref timestamptz; prazo timestamptz; enc boolean; base numeric; np int; mins int;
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
  begin
    insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag, aceita_encaixe, viagem, prazo_ate)
    values (auth.uid(), p->'retirada', p->'paradas', km, mins, p->>'veiculo',
            base + extra, extra, ag, nullif(trim(p->>'obs'),''),
            case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end, enc, viag, prazo)
    returning id into novo;
  exception when check_violation then
    raise exception 'Não deu para soltar: algum dado ficou fora do permitido (valor, distância ou observação muito longa). Confira e tente de novo.';
  end;
  return novo;
end $function$;

-- ---------------------------------------------------------------------------
-- 3) servico_aumentar: o banco só aceita até R$ 100 acima da tabela (servicos_extra_frete_ck, 49-extra-no-frete.sql).
--    A função dizia 200 e o usuário recebia o erro técnico em inglês. Agora a mensagem diz o limite que vale hoje.
--    (Se a ideia era mesmo 200, mude a restrição — é decisão do Dário; ver relatório.)
-- ---------------------------------------------------------------------------
create or replace function public.servico_aumentar(p_id uuid, p_valor numeric)
 returns numeric language plpgsql security definer set search_path to 'public'
as $function$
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
end $function$;

-- ---------------------------------------------------------------------------
-- 4) rastreio: um link por frete para o cliente; o link do motoboy morre quando ele sai do frete
-- ---------------------------------------------------------------------------
-- garante que o frete tem rastreio; se já tinha (motoboy anterior desistiu), reaproveita o link do cliente
create or replace function public._rastreio_preparar(p_id uuid)
 returns void language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos; moto text; ver text;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null then return; end if;
  select token_moto into moto from public.servico_tokens where servico_id = p_id;
  if moto is not null and s.rastreio_ver is not null
     and exists (select 1 from public.rastreios r where r.token_moto = moto and r.token_ver = s.rastreio_ver) then
    update public.rastreios set status = 'aguardando', finalizado_em = null where token_moto = moto and status = 'finalizado';
    return;
  end if;
  moto := replace(gen_random_uuid()::text,'-',''); ver := replace(gen_random_uuid()::text,'-','');
  insert into public.rastreios (token_moto, token_ver, titulo, agendado, origem, destinos, km, status, iniciado_em)
  values (moto, ver, 'Serviço #' || s.numero,
          case when s.agendado_para is not null then to_char(s.agendado_para at time zone 'America/Sao_Paulo','DD/MM/YYYY "às" HH24:MI') end,
          s.retirada, s.paradas, s.km, 'aguardando', null);
  insert into public.servico_tokens (servico_id, token_moto) values (p_id, moto)
  on conflict (servico_id) do update set token_moto = excluded.token_moto;
  update public.servicos set rastreio_ver = ver where id = p_id;
end $function$;

-- o motoboy saiu do frete: o link dele para de valer (o app Android para sozinho com "Link inválido")
-- e a trilha dele é apagada; o link do cliente continua o mesmo para o próximo motoboy
create or replace function public._rastreio_soltar_moto(p_id uuid)
 returns void language plpgsql security definer set search_path to 'public'
as $function$
declare velho text; novo text := replace(gen_random_uuid()::text,'-','');
begin
  select token_moto into velho from public.servico_tokens where servico_id = p_id;
  if velho is not null then
    update public.rastreios set token_moto = novo, status = 'aguardando', lat = null, lon = null, precisao = null,
           atualizado_em = null, iniciado_em = null, finalizado_em = null
     where token_moto = velho;
    update public.servico_tokens set token_moto = novo where servico_id = p_id;
  end if;
  delete from public.servico_trilha where servico_id = p_id;
end $function$;

-- frete cancelado: rastreio finalizado (antes ficava 'em_rota' e o app do motoboy seguia mandando GPS)
create or replace function public._tg_rastreio_fim()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
begin
  if new.status = 'cancelado' and old.status is distinct from 'cancelado' and new.rastreio_ver is not null then
    update public.rastreios set status = 'finalizado', finalizado_em = now()
     where token_ver = new.rastreio_ver and status <> 'finalizado';
  end if;
  return new;
end $function$;
drop trigger if exists rastreio_fim_cancelado on public.servicos;
create trigger rastreio_fim_cancelado after update of status on public.servicos
  for each row execute function public._tg_rastreio_fim();

revoke all on function public._rastreio_preparar(uuid) from public, anon, authenticated;
revoke all on function public._rastreio_soltar_moto(uuid) from public, anon, authenticated;
revoke all on function public._tg_rastreio_fim() from public, anon, authenticated;

-- dado antigo: fretes já cancelados com rastreio ainda "em_rota" (7 na produção em 24/12/2026)
update public.rastreios r set status = 'finalizado', finalizado_em = coalesce(r.finalizado_em, now())
  from public.servicos s
 where s.rastreio_ver = r.token_ver and s.status = 'cancelado' and r.status <> 'finalizado';

-- ---------------------------------------------------------------------------
-- 5) servico_candidatar: mesma etapa de raio da lista (servicos_proximos) e agendado já com rastreio
-- ---------------------------------------------------------------------------
create or replace function public.servico_candidatar(p_id uuid)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare me public.perfis := public._perfil_ativo(); s public.servicos; cfg jsonb; maxc int; n int; loc public.localizacoes; dist numeric;
        r0 numeric; rmax numeric; amp int; todos int;
begin
  if public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.status <> 'aberto' then raise exception 'Este serviço não está mais aberto'; end if;
  if s.criado_por = auth.uid() then raise exception 'Você não pode pegar o próprio serviço'; end if;
  if not (s.veiculo = 'moto' and me.veiculo = 'moto'
          or s.veiculo = 'carro' and me.veiculo in ('carro','utilitario')
          or s.veiculo = 'utilitario' and me.veiculo in ('utilitario','caminhao')
          or s.veiculo = 'caminhao' and me.veiculo = 'caminhao') then
    raise exception 'Este serviço é para outro tipo de veículo'; end if;
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  maxc := coalesce((cfg->>'max_candidatos')::int, 3);
  r0 := public._raio_v(cfg, s.veiculo, 'raio_inicial_km', coalesce((cfg->>'raio_inicial_km')::numeric, 3));
  rmax := public._raio_v(cfg, s.veiculo, 'raio_maximo_km', coalesce((cfg->>'raio_maximo_km')::numeric, 10));
  amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5);
  todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
  select * into loc from public.localizacoes where user_id = auth.uid();
  if loc.user_id is null or loc.atualizado_em < now() - interval '10 minutes' then raise exception 'Libere sua localização para se candidatar'; end if;
  perform pg_advisory_xact_lock(hashtextextended('sp-prestador:' || auth.uid()::text, 0));   -- fila com servico_escolher
  if not public._encaixe_ok(auth.uid(), s, loc.lat, loc.lon) then raise exception 'Você está com um serviço em andamento. Só dá para pegar outro se os dois aceitarem encaixe e forem no mesmo sentido.'; end if;
  dist := round(public._dist_km(loc.lat, loc.lon, (s.retirada->>'la')::double precision, (s.retirada->>'lo')::double precision)::numeric, 1);
  -- mesma regra da lista: raio inicial, depois de "amp" min o raio máximo, depois de "todos" min qualquer distância; agendado: todos
  if s.agendado_para is null and not (dist <= r0
        or (s.criado_em <= now() - make_interval(mins => amp) and dist <= rmax)
        or s.criado_em <= now() - make_interval(mins => todos)) then
    raise exception 'Você está longe demais da retirada'; end if;
  if exists (select 1 from public.candidaturas where servico_id = p_id and prestador_id = auth.uid() and status = 'ativa') then return 'ja'; end if;
  select count(*) into n from public.candidaturas where servico_id = p_id and status = 'ativa';
  if n >= maxc then raise exception 'Este serviço já tem % candidatos', maxc; end if;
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
end $function$;

-- ---------------------------------------------------------------------------
-- 6) servico_escolher: trava a candidatura (corrida com "desistir"), não escolhe quem já está
--    em outro frete sem encaixe, e reaproveita o link do cliente se o frete já teve motoboy
-- ---------------------------------------------------------------------------
create or replace function public.servico_escolher(p_id uuid, p_prestador uuid)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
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
end $function$;

-- ---------------------------------------------------------------------------
-- 7) desistir da candidatura / desligar o Disponível: travam o frete antes (fila com o escolher)
-- ---------------------------------------------------------------------------
create or replace function public.servico_desistir(p_id uuid)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
begin
  perform 1 from public.servicos where id = p_id for update;
  update public.candidaturas set status = 'desistiu' where servico_id = p_id and prestador_id = auth.uid() and status = 'ativa';
  if not found then
    if exists (select 1 from public.servicos where id = p_id and pego_por = auth.uid() and status = 'aceito') then
      raise exception 'Você já foi escolhido para este serviço. Para sair dele, use "Desistir do serviço".'; end if;
    raise exception 'Você não tem candidatura ativa neste serviço'; end if;
  return 'ok';
end $function$;

create or replace function public.minha_disponibilidade(p_ligar boolean)
 returns boolean language plpgsql security definer set search_path to 'public'
as $function$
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
end $function$;

-- ---------------------------------------------------------------------------
-- 8) desistir depois de escolhido: o link de rastreio dele morre e a trilha dele sai do frete
-- ---------------------------------------------------------------------------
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
  perform public._rastreio_soltar_moto(p_id);
  insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), 'Desisti deste serviço.'||coalesce(' Motivo: '||m,''));
  perform public._aviso(s.criado_por, 'desistencia', '⚠️ '||public._nome_de(auth.uid())||' desistiu do serviço #'||s.numero, coalesce(m,'O serviço voltou para a lista e outros motoboys podem se candidatar.'), s.id);
  perform public._ocorrencia_auto(auth.uid(), 'cancelou', -10,
    'Desistiu depois de ter sido escolhido (serviço #'||s.numero||').'||coalesce(' Motivo: '||m,''), p_id);
  return 'ok';
end $function$;

-- ---------------------------------------------------------------------------
-- 9) chat: mensagem de motoboy que já saiu do frete não aparece como "🛡 Suporte"
--    ('rl' só para quem é da equipe; o app mostra o nome para os outros papéis)
-- ---------------------------------------------------------------------------
create or replace function public.chat_listar(p_id uuid, p_depois bigint default 0)
 returns table(id bigint, autor uuid, nome text, papel text, texto text, criado_em timestamp with time zone)
 language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos;
begin
  select * into s from public.servicos where servicos.id = p_id;
  if s.id is null or not coalesce(s.criado_por = auth.uid() or s.pego_por = auth.uid() or public.is_admin(), false) then
    raise exception 'Conversa não encontrada'; end if;
  return query
    select m.id, m.autor,
           coalesce(p.nome, split_part(mb.email,'@',1)),
           case when m.autor = s.criado_por then 'enviou'
                when m.autor = s.pego_por then 'pegou'
                when mb.papel in ('dono','admin','funcionario','orcamento') then 'rl'
                else 'antes' end,
           m.texto, m.criado_em
    from public.mensagens m left join public.perfis p on p.user_id = m.autor left join public.membros mb on mb.user_id = m.autor
    where m.servico_id = p_id and m.id > coalesce(p_depois,0)
    order by m.id limit 500;
end $function$;

-- ---------------------------------------------------------------------------
-- 10) chegada / entrega com ponto vazio: "Ponto inválido" em vez de erro técnico
-- ---------------------------------------------------------------------------
create or replace function public.servico_chegou(p_id uuid, p_ponto integer, p_foto text default null::text, p_obs text default null::text)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas); f text := nullif(trim(coalesce(p_foto,'')),'');
        obs text := nullif(left(trim(coalesce(p_obs,'')),200),''); sufixo text := case when obs is not null then ' · ⚠️ Confirmado manualmente (endereço não bateu no GPS): '||obs else '' end;
        extra jsonb; com_foto text;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if p_ponto is null or p_ponto < 0 or p_ponto > n then raise exception 'Ponto inválido'; end if;
  if f is not null and f !~ ('^'||p_id::text||'/') then raise exception 'Foto inválida'; end if;
  extra := jsonb_build_object('chegou_em', now()) || case when f is not null then jsonb_build_object('foto_chegada', f) else '{}'::jsonb end;
  com_foto := case when f is not null then ' · 📷 com foto' else '' end;
  if p_ponto = 0 then
    if s.retirada->>'chegou_em' is null then
      update public.servicos set retirada = s.retirada || extra, atualizado_em = now() where id = p_id;
      insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '📍 Motoboy chegou no local da retirada'||com_foto||sufixo);
    end if;
  else
    if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
    if s.paradas->(p_ponto-1)->>'chegou_em' is null then
      update public.servicos
         set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text], (s.paradas->(p_ponto-1)) || extra), atualizado_em = now()
       where id = p_id;
      insert into public.mensagens (servico_id, autor, texto)
      values (p_id, auth.uid(), '📍 Motoboy chegou na entrega ' || p_ponto || com_foto || sufixo);
    end if;
  end if;
  return 'ok';
end $function$;

create or replace function public.servico_entrega(p_id uuid, p_ponto integer, p_nome text, p_rg text, p_foto text default null::text)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas);
        nome text := btrim(coalesce(p_nome,'')); rg text := upper(regexp_replace(coalesce(p_rg,''), '[^0-9A-Za-z]', '', 'g'));
        p jsonb; g int; feitas int; ult boolean; ret boolean;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
  if p_ponto is null or p_ponto < 1 or p_ponto > n then raise exception 'Entrega inválida'; end if;
  if s.paradas->(p_ponto-1)->>'feito_em' is not null then raise exception 'Esta parada já foi registrada'; end if;
  ret := coalesce(s.paradas->(p_ponto-1)->>'t','entrega') = 'retirada';
  if length(nome) < 2 or length(nome) > 80 then
    raise exception '%', case when ret then 'Digite o nome de quem entregou a carga' else 'Digite o nome de quem recebeu' end;
  end if;
  if ret then
    if rg <> '' and length(rg) not between 5 and 14 then raise exception 'RG incompleto. Corrija ou deixe em branco'; end if;
  elsif length(rg) not between 5 and 14 then raise exception 'Digite o RG de quem recebeu'; end if;
  if p_foto is not null then
    if p_foto !~ ('^' || p_id::text || '/[A-Za-z0-9._-]{6,80}$') then raise exception 'Foto inválida'; end if;
    if not exists (select 1 from storage.objects where bucket_id = 'entregas' and name = p_foto) then raise exception 'A foto não chegou. Tire de novo'; end if;
  end if;
  g := coalesce((public._espera_cfg()->>'minutos_gratis')::int, 15);
  p := (s.paradas->(p_ponto-1)) || jsonb_build_object('chegou_em', coalesce(s.paradas->(p_ponto-1)->>'chegou_em', now()::text),
                                                     'feito_em', now(), 'nome', nome, 'rg', nullif(rg,''));
  if p_foto is not null then p := p || jsonb_build_object('foto', p_foto); else p := p || jsonb_build_object('sem_foto', true); end if;
  p := p || jsonb_build_object('espera_min', public._espera_ponto(p, g));
  update public.servicos set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text], p), atualizado_em = now() where id = p_id;
  select count(*) into feitas from public.servicos x, jsonb_array_elements(x.paradas) e where x.id = p_id and e->>'feito_em' is not null;
  ult := feitas >= n;
  perform public._srv_totais(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), case when ret
      then '📦 Retirada (ponto ' || (p_ponto+1) || ') feita. Entregue por: ' || nome || case when rg <> '' then ' (RG final ' || right(rg,3) || ')' else '' end
      else '✅ Entrega ' || p_ponto || ' feita. Recebido por: ' || nome || ' (RG final ' || right(rg,3) || ')' end
      || case when p_foto is not null then ' · 📷 com foto' else '' end);
  if ult then
    update public.servicos set status = 'concluido', concluido_em = now(), atualizado_em = now() where id = p_id;
    update public.rastreios set status = 'finalizado', finalizado_em = now()
    where token_ver = (select rastreio_ver from public.servicos where id = p_id);
    insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '🏁 Serviço concluído.');
  end if;
  return case when ult then 'concluido' else 'ok' end;
end $function$;

-- ---------------------------------------------------------------------------
-- 11) meu_relatorio: duas versões deixavam a chamada do app (sem argumentos) ambígua —
--     PostgREST respondia 300 e o relatório do motoboy (Feitos/Recebidos/A receber) vinha vazio.
--     O app usa o formato da versão sem argumentos (58-meu-relatorio.sql). Apaga a outra.
-- ---------------------------------------------------------------------------
drop function if exists public.meu_relatorio(integer);

commit;
