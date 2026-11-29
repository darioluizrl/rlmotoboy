-- 38 · Serviços AGENDADOS
--  • O primeiro motoboy/motorista que aceitar fica com o serviço (não espera a empresa escolher).
--  • Distribuição: primeiro para quem está até 50 km da retirada; depois de 2 minutos, para todos até 100 km.
--  Valores ajustáveis em config 'distribuicao': agendado_raio_inicial_km (50), agendado_minutos (2), agendado_raio_max_km (100).

-- lista de serviços perto: filtro de distância diferente para agendados
do $$
declare d text := pg_get_functiondef('public.servicos_proximos(double precision,double precision)'::regprocedure);
begin
  d := replace(d, $a$        and (dd.d <= r0 or (s.criado_em <= t_amp and dd.d <= rmax) or s.criado_em <= t_todos)$a$,
    $b$        and (case when s.agendado_para is not null then
               dd.d <= coalesce((cfg->>'agendado_raio_inicial_km')::numeric, 50)
               or (s.criado_em <= now() - make_interval(mins => coalesce((cfg->>'agendado_minutos')::int, 2))
                   and dd.d <= coalesce((cfg->>'agendado_raio_max_km')::numeric, 100))
             else (dd.d <= r0 or (s.criado_em <= t_amp and dd.d <= rmax) or s.criado_em <= t_todos) end)$b$);
  if position('agendado_raio_inicial_km' in d) = 0 then raise exception 'servicos_proximos não foi atualizada'; end if;
  execute d;
end $$;

-- candidatar: agendado = o primeiro que aceita leva
do $$
declare d text := pg_get_functiondef('public.servico_candidatar(uuid)'::regprocedure);
begin
  d := replace(d, $a$  if dist > rmax and s.criado_em > now() - make_interval(mins => todos) then raise exception 'Você está longe demais da retirada'; end if;$a$,
    $b$  if s.agendado_para is not null then
    if dist > (case when s.criado_em > now() - make_interval(mins => coalesce((cfg->>'agendado_minutos')::int, 2))
                    then coalesce((cfg->>'agendado_raio_inicial_km')::numeric, 50)
                    else coalesce((cfg->>'agendado_raio_max_km')::numeric, 100) end) then
      raise exception 'Você está longe demais da retirada'; end if;
  elsif dist > rmax and s.criado_em > now() - make_interval(mins => todos) then raise exception 'Você está longe demais da retirada'; end if;$b$);
  d := replace(d, $a$  on conflict (servico_id, prestador_id) do update set status = 'ativa', distancia_km = excluded.distancia_km, criado_em = now();
  return 'ok';$a$,
    $b$  on conflict (servico_id, prestador_id) do update set status = 'ativa', distancia_km = excluded.distancia_km, criado_em = now();
  if s.agendado_para is not null then
    -- agendado: quem aceitou primeiro já fica com o serviço
    update public.servicos set status = 'aceito', pego_por = auth.uid(), atualizado_em = now() where id = p_id;
    update public.candidaturas set status = case when prestador_id = auth.uid() then 'escolhida' else 'recusada' end
    where servico_id = p_id and status = 'ativa';
    insert into public.mensagens (servico_id, autor, texto)
    values (p_id, auth.uid(), 'Aceitei o serviço agendado. Combine os detalhes da retirada por aqui.');
    return 'aceito';
  end if;
  return 'ok';$b$);
  if position('return ''aceito''' in d) = 0 or position('agendado_raio_inicial_km' in d) = 0 then raise exception 'servico_candidatar não foi atualizada'; end if;
  execute d;
end $$;

-- deixa os valores visíveis na configuração
update public.config_sistema set valor = valor || jsonb_build_object(
  'agendado_raio_inicial_km', coalesce((valor->>'agendado_raio_inicial_km')::numeric, 50),
  'agendado_minutos', coalesce((valor->>'agendado_minutos')::int, 2),
  'agendado_raio_max_km', coalesce((valor->>'agendado_raio_max_km')::numeric, 100))
where chave = 'distribuicao';
