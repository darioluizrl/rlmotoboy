-- 76 — rastreio ao vivo desde que o serviço é aceito (não só quando o motoboy toca "Iniciar")
--
-- Antes, o token de rastreio (rastreio_ver) só era criado em servico_iniciar — ou seja, o link
-- de rastreio do cliente e o envio de localização só existiam depois que o motoboy tocava
-- "Iniciar serviço", já a caminho da retirada. Agora o token é criado em servico_escolher, no
-- momento em que a empresa escolhe o motoboy (status vira 'aceito'): o link do cliente já
-- funciona a partir daí, e o app do motoboy já pode começar a mandar a localização (em
-- 'aguardando', até ele registrar a primeira posição, quando rastreio_posicao already vira
-- 'em_rota' sozinho).
--
-- servico_iniciar passa a REAPROVEITAR o token já criado (não cria um rastreio novo), só
-- avança o status do serviço para 'em_andamento'. Mantém um fallback para serviços antigos
-- que por acaso ainda não tenham rastreio_ver (criados antes desta migração).

create or replace function public.servico_escolher(p_id uuid, p_prestador uuid) returns text
language plpgsql security definer set search_path = public as $$
declare s public.servicos; moto text; ver text;
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.criado_por <> auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'aberto' then raise exception 'Este serviço já tem alguém escolhido'; end if;
  if not exists (select 1 from public.candidaturas where servico_id = p_id and prestador_id = p_prestador and status = 'ativa') then
    raise exception 'Este candidato desistiu. Escolha outro.'; end if;
  if not exists (select 1 from public.membros m join public.perfis p on p.user_id = m.user_id
                 where m.user_id = p_prestador and m.ativo and m.removido_em is null and p.status = 'aprovado') then
    raise exception 'Este candidato não está mais ativo. Escolha outro.'; end if;
  update public.servicos set status = 'aceito', pego_por = p_prestador, atualizado_em = now() where id = p_id;
  update public.candidaturas set status = case when prestador_id = p_prestador then 'escolhida' else 'recusada' end
  where servico_id = p_id and status = 'ativa';
  -- cria o token de rastreio já na escolha, pra o link do cliente e o envio de localização
  -- do motoboy funcionarem assim que ele é escolhido (não só depois de "Iniciar")
  moto := replace(gen_random_uuid()::text,'-',''); ver := replace(gen_random_uuid()::text,'-','');
  insert into public.rastreios (token_moto, token_ver, titulo, agendado, origem, destinos, km, status, iniciado_em)
  values (moto, ver, 'Serviço #' || s.numero,
          case when s.agendado_para is not null then to_char(s.agendado_para at time zone 'America/Sao_Paulo','DD/MM/YYYY "às" HH24:MI') end,
          s.retirada, s.paradas, s.km, 'aguardando', null);
  insert into public.servico_tokens (servico_id, token_moto) values (p_id, moto)
  on conflict (servico_id) do update set token_moto = excluded.token_moto;
  update public.servicos set rastreio_ver = ver where id = p_id;
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), 'Serviço confirmado. Combine os detalhes da retirada por aqui.');
  return 'ok';
end $$;

create or replace function public.servico_iniciar(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.servicos := public._srv_meu(p_id); moto text; ver text;
begin
  if s.status = 'em_andamento' then
    select token_moto into moto from public.servico_tokens where servico_id = p_id;
    return jsonb_build_object('moto', moto, 'ver', s.rastreio_ver);
  end if;
  if s.status <> 'aceito' then raise exception 'Este serviço não pode ser iniciado agora'; end if;
  select token_moto into moto from public.servico_tokens where servico_id = p_id;
  ver := s.rastreio_ver;
  -- fallback: serviço de antes desta migração, escolhido sem token ainda
  if moto is null or ver is null then
    moto := replace(gen_random_uuid()::text,'-',''); ver := replace(gen_random_uuid()::text,'-','');
    insert into public.rastreios (token_moto, token_ver, titulo, agendado, origem, destinos, km, status, iniciado_em)
    values (moto, ver, 'Serviço #' || s.numero,
            case when s.agendado_para is not null then to_char(s.agendado_para at time zone 'America/Sao_Paulo','DD/MM/YYYY "às" HH24:MI') end,
            s.retirada, s.paradas, s.km, 'aguardando', null);
    insert into public.servico_tokens (servico_id, token_moto) values (p_id, moto)
    on conflict (servico_id) do update set token_moto = excluded.token_moto;
  end if;
  update public.servicos set status = 'em_andamento', iniciado_em = now(), rastreio_ver = ver, atualizado_em = now() where id = p_id;
  insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '▶ Serviço iniciado. Estou a caminho da retirada.');
  return jsonb_build_object('moto', moto, 'ver', ver);
end $$;

-- o motoboy já pode mandar a posição (e o app já liga o rastreio) desde que o serviço esteja
-- 'aceito', não só 'em_andamento'
create or replace function public.servico_meu_rastreio(p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.servicos; moto text;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null or s.pego_por is distinct from auth.uid() or s.status not in ('aceito','em_andamento') then return null; end if;
  select token_moto into moto from public.servico_tokens where servico_id = p_id;
  if moto is null then return null; end if;
  return jsonb_build_object('moto', moto, 'ver', s.rastreio_ver);
end $$;

revoke all on function public.servico_escolher(uuid,uuid), public.servico_iniciar(uuid), public.servico_meu_rastreio(uuid) from public, anon;
grant execute on function public.servico_escolher(uuid,uuid), public.servico_iniciar(uuid), public.servico_meu_rastreio(uuid) to authenticated;
