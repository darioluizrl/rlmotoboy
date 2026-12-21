-- 81 — foto da frente do local deixa de ser obrigatória no "Cheguei"
--
-- Desde a migração 69 o "Cheguei" (retirada e cada entrega) só valia com a foto da fachada.
-- O Dário pediu para tirar essa obrigatoriedade: o motoboy continua podendo tirar a foto,
-- mas a chegada é registrada mesmo sem ela. Quando vier foto, ela continua sendo conferida
-- (precisa estar na pasta do próprio serviço) e guardada em foto_chegada, e a mensagem no
-- chat só diz "📷 com foto" quando houver foto.
--
-- Mesma assinatura da 78 (4 parâmetros), então CREATE OR REPLACE substitui a função atual.
-- Aplicar ANTES de publicar o app novo: o app novo pode mandar a chegada sem foto, e o banco
-- antigo recusaria. O app antigo continua funcionando com esta versão (ele sempre manda foto).

create or replace function public.servico_chegou(p_id uuid, p_ponto integer, p_foto text default null::text, p_obs text default null::text)
 returns text
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas); f text := nullif(trim(coalesce(p_foto,'')),'');
        obs text := nullif(left(trim(coalesce(p_obs,'')),200),''); sufixo text := case when obs is not null then ' · ⚠️ Confirmado manualmente (endereço não bateu no GPS): '||obs else '' end;
        extra jsonb; com_foto text;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if p_ponto < 0 or p_ponto > n then raise exception 'Ponto inválido'; end if;
  if f is not null and f !~ ('^'||p_id::text||'/') then raise exception 'Foto inválida'; end if;
  extra := jsonb_build_object('chegou_em', now()) || case when f is not null then jsonb_build_object('foto_chegada', f) else '{}'::jsonb end;
  com_foto := case when f is not null then ' · 📷 com foto' else '' end;
  if p_ponto = 0 then
    if s.retirada->>'chegou_em' is null then
      update public.servicos
         set retirada = s.retirada || extra,
             atualizado_em = now()
       where id = p_id;
      insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '📍 Motoboy chegou no local da retirada'||com_foto||sufixo);
    end if;
  else
    if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
    if s.paradas->(p_ponto-1)->>'chegou_em' is null then
      update public.servicos
         set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text], (s.paradas->(p_ponto-1)) || extra),
             atualizado_em = now()
       where id = p_id;
      insert into public.mensagens (servico_id, autor, texto)
      values (p_id, auth.uid(), '📍 Motoboy chegou na entrega ' || p_ponto || com_foto || sufixo);
    end if;
  end if;
  return 'ok';
end $function$;

revoke all on function public.servico_chegou(uuid, integer, text, text) from public, anon;
grant execute on function public.servico_chegou(uuid, integer, text, text) to authenticated, service_role;
