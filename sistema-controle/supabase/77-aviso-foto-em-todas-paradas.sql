-- 77 — notificar quem enviou a cada foto, em qualquer parada
--
-- A retirada e a entrega já avisavam no chat do serviço (e por isso já apareciam como
-- balãozinho de notificação pra quem enviou, via tg_aviso_chat). Mas a CHEGADA (o "Cheguei"
-- com a foto da fachada, obrigatória desde a migração 69) não mandava nenhuma mensagem — o
-- motoboy tirava a foto e quem enviou não ficava sabendo. Agora toda chegada também entra
-- no chat, e a retirada passa a citar a foto quando ela foi tirada (a entrega já citava).
--
-- Essas duas funções têm a MESMA assinatura de antes (mesmo número e tipo de parâmetros),
-- então CREATE OR REPLACE substitui a função existente normalmente — não precisa dropar
-- (diferente de quando se acrescenta um parâmetro novo; ver migração 75 pra esse caso).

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
      insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '📍 Motoboy chegou no local da retirada · 📷 com foto');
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
      values (p_id, auth.uid(), '📍 Motoboy chegou na entrega ' || p_ponto || ' · 📷 com foto');
    end if;
  end if;
  return 'ok';
end $function$;

revoke all on function public.servico_chegou(uuid, integer, text) from public, anon;
grant execute on function public.servico_chegou(uuid, integer, text) to authenticated, service_role;

create or replace function public.servico_retirada(p_id uuid, p_nome text, p_foto text default null)
 returns text
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); nome text := btrim(coalesce(p_nome,''));
        foto text := nullif(trim(coalesce(p_foto,'')),''); r jsonb; g int;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is not null then raise exception 'A retirada já foi registrada'; end if;
  if length(nome) < 2 or length(nome) > 80 then raise exception 'Digite o nome de quem entregou a carga'; end if;
  if foto is not null and foto !~ ('^'||p_id::text||'/') then raise exception 'Foto inválida'; end if;
  g := coalesce((public._espera_cfg()->>'minutos_gratis')::int, 15);
  r := s.retirada || jsonb_build_object('chegou_em', coalesce(s.retirada->>'chegou_em', now()::text), 'feito_em', now(), 'nome', nome);
  if foto is not null then r := r || jsonb_build_object('foto', foto); end if;
  r := r || jsonb_build_object('espera_min', public._espera_ponto(r, g));
  update public.servicos set retirada = r, atualizado_em = now() where id = p_id;
  perform public._srv_totais(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), '📦 Carga retirada. Entregue por: ' || nome || case when foto is not null then ' · 📷 com foto' else '' end);
  return 'ok';
end $function$;

revoke all on function public.servico_retirada(uuid, text, text) from public, anon;
grant execute on function public.servico_retirada(uuid, text, text) to authenticated, service_role;
