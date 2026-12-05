-- 69 — "Cheguei" só vale com a foto da frente do local
--
-- Antes o botão só conferia o GPS (até 250 m do endereço). Agora também exige a foto da
-- fachada, na retirada e em cada entrega. A foto vai para o bucket "entregas", na pasta
-- do próprio serviço (a policy de lá já só deixa o motoboy do serviço subir arquivo
-- enquanto ele está em andamento), e o caminho fica guardado no ponto como foto_chegada.
--
-- A versão de 2 argumentos é derrubada de propósito: se ficasse, um app antigo continuaria
-- registrando chegada sem foto por ela.

drop function if exists public.servico_chegou(uuid, integer);

create or replace function public.servico_chegou(p_id uuid, p_ponto integer, p_foto text default null)
 returns text
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas); f text := nullif(trim(coalesce(p_foto,'')),'');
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
    end if;
  else
    if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
    if s.paradas->(p_ponto-1)->>'chegou_em' is null then
      update public.servicos
         set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text],
                       (s.paradas->(p_ponto-1)) || jsonb_build_object('chegou_em', now(), 'foto_chegada', f)),
             atualizado_em = now()
       where id = p_id;
    end if;
  end if;
  return 'ok';
end $function$;

revoke all on function public.servico_chegou(uuid, integer, text) from public, anon;
grant execute on function public.servico_chegou(uuid, integer, text) to authenticated, service_role;
