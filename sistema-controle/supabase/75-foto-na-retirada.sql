-- 75 — foto opcional na confirmação da retirada
--
-- A foto da FRENTE do local já é obrigatória pra registrar o "Cheguei" em qualquer parada
-- (retirada e entregas), desde a migração 69. O que faltava era a mesma opção de foto no
-- passo de CONFIRMAÇÃO: a entrega já pedia "Foto da entrega" ao terminar, mas a retirada só
-- pedia o nome. Agora a retirada também oferece a opção de foto (opcional, sem travar quem
-- não quiser tirar) ao registrar "Retirei a carga" — assim todas as paradas do serviço têm a
-- opção de foto em algum momento do fluxo.
--
-- Adiciona o parâmetro no fim com default null, então a chamada antiga (sem foto) continua
-- funcionando sem qualquer migração de app pendente.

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
  insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '📦 Carga retirada. Entregue por: ' || nome);
  return 'ok';
end $function$;

revoke all on function public.servico_retirada(uuid, text, text) from public, anon;
grant execute on function public.servico_retirada(uuid, text, text) to authenticated, service_role;
