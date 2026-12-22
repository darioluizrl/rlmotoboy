-- 82 · Ponto de retirada no meio da rota
-- Quem solta o serviço pode marcar, a partir do 2º ponto, se cada um é ENTREGA ou RETIRADA
-- (ex.: 2 retiradas e 1 entrega, ou uma rota que mistura os dois). O tipo já fica guardado em
-- paradas[i].t ('entrega' | 'retirada'), e o rastreio público já mostra "Retirada" nesses pontos.
-- O que muda aqui: ao registrar um ponto de RETIRADA, o motoboy informa quem ENTREGOU a carga;
-- o RG fica opcional (na entrega continua obrigatório) e a mensagem do chat diz "Retirada".
-- Só a função servico_entrega muda. Nenhuma tabela, coluna ou dado é alterado.

create or replace function public.servico_entrega(p_id uuid, p_ponto integer, p_nome text, p_rg text, p_foto text default null)
returns text language plpgsql security definer set search_path to 'public' as $$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas);
        nome text := btrim(coalesce(p_nome,'')); rg text := upper(regexp_replace(coalesce(p_rg,''), '[^0-9A-Za-z]', '', 'g'));
        p jsonb; g int; feitas int; ult boolean; ret boolean;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
  if p_ponto < 1 or p_ponto > n then raise exception 'Entrega inválida'; end if;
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
end $$;
revoke execute on function public.servico_entrega(uuid, integer, text, text, text) from public, anon;
grant execute on function public.servico_entrega(uuid, integer, text, text, text) to authenticated;
