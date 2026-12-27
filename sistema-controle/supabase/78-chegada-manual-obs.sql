-- Permite confirmar a chegada mesmo quando o GPS não bate com o endereço salvo
-- (ex.: numeração duplicada na rua, geocodificação errada, GPS impreciso).
-- O motoboy continua tendo que tirar a foto do local; só passa a poder
-- registrar um motivo curto quando o app bloquear o botão por distância,
-- e esse motivo fica registrado no histórico do serviço para o dono ver.

drop function if exists public.servico_chegou(uuid, integer, text);

create or replace function public.servico_chegou(p_id uuid, p_ponto integer, p_foto text default null::text, p_obs text default null::text)
 returns text
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas); f text := nullif(trim(coalesce(p_foto,'')),'');
        obs text := nullif(left(trim(coalesce(p_obs,'')),200),''); sufixo text := case when obs is not null then ' · ⚠️ Confirmado manualmente (endereço não bateu no GPS): '||obs else '' end;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if p_ponto < 0 or p_ponto > n then raise exception 'Ponto inválido'; end if;
  if f is null then
    raise exception 'Tire a foto da frente do local para registrar a chegada. Se o botão da foto não aparecer, feche e abra o app.';
  end if;
  if f !~ ('^'||p_id::text||'/') then raise exception 'Foto inválida'; end if;
  if p_ponto = 0 then
    if s.retirada->>'chegou_em' is null then
      update public.servicos
         set retirada = s.retirada || jsonb_build_object('chegou_em', now(), 'foto_chegada', f),
             atualizado_em = now()
       where id = p_id;
      insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '📍 Motoboy chegou no local da retirada · 📷 com foto'||sufixo);
    end if;
  else
    if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
    if s.paradas->(p_ponto-1)->>'chegou_em' is null then
      update public.servicos
         set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text],
                       (s.paradas->(p_ponto-1)) || jsonb_build_object('chegou_em', now(), 'foto_chegada', f)),
             atualizado_em = now()
       where id = p_id;
      insert into public.mensagens (servico_id, autor, texto)
      values (p_id, auth.uid(), '📍 Motoboy chegou na entrega ' || p_ponto || ' · 📷 com foto'||sufixo);
    end if;
  end if;
  return 'ok';
end $function$;

grant execute on function public.servico_chegou(uuid, integer, text, text) to authenticated, service_role;
