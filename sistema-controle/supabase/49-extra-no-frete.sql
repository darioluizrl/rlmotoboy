-- 49: quem solta o serviço pode oferecer um EXTRA acima da tabela oficial (nunca abaixo).
-- valor = tabela + extra (inteiro de R$ 0 a R$ 100). Tudo que usa servicos.valor continua igual.

alter table public.servicos add column if not exists extra_frete numeric not null default 0;
alter table public.servicos drop constraint if exists servicos_extra_frete_ck;
alter table public.servicos add constraint servicos_extra_frete_ck check (extra_frete >= 0 and extra_frete <= 100);

create or replace function public.servico_soltar(p jsonb)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') <> 'array' or jsonb_array_length(p->'paradas') not between 1 and 20 then raise exception 'Informe de 1 a 20 entregas'; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  km := nullif(p->>'km','')::numeric;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  ag := nullif(p->>'agendado_para','')::timestamptz;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + interval '60 days') then raise exception 'Data do agendamento inválida'; end if;
  extra := coalesce(nullif(p->>'extra','')::numeric, 0);
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > 100 then raise exception 'O extra pode ser de no máximo R$ 100'; end if;
  extra := floor(extra);
  insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag)
  values (auth.uid(), p->'retirada', p->'paradas', km, nullif(p->>'minutos','')::int, p->>'veiculo',
          public._preco_tabela(km, jsonb_array_length(p->'paradas'), p->>'veiculo') + extra, extra, ag, nullif(trim(p->>'obs'),''),
          case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end)
  returning id into novo;
  return novo;
end $function$;

-- servicos_proximos passa a devolver extra_frete (o retorno muda: derruba e recria, com as mesmas permissões)
drop function if exists public.servicos_proximos(double precision, double precision);
create function public.servicos_proximos(p_lat double precision, p_lon double precision)
 returns table(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text, valor numeric, agendado_para timestamptz, obs text, criado_em timestamptz, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean, valor_inicial numeric, aumentado_em timestamptz, forma_pag text, quem_envia text, extra_frete numeric)
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare me public.perfis := public._perfil_ativo(); cfg jsonb; r0 numeric; rmax numeric; amp int; todos int; maxc int;
        uid uuid := auth.uid(); v_ok text[]; t_amp timestamptz; t_todos timestamptz; cl double precision := cos(radians(p_lat));
begin
  if public._baixas_pendentes(uid) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Localização inválida'; end if;
  insert into public.localizacoes (user_id, lat, lon, atualizado_em) values (uid, p_lat, p_lon, now())
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, atualizado_em = now();
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  r0 := coalesce((cfg->>'raio_inicial_km')::numeric, 3); rmax := coalesce((cfg->>'raio_maximo_km')::numeric, 10);
  amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5); todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
  maxc := coalesce((cfg->>'max_candidatos')::int, 3);
  t_amp := now() - make_interval(mins => amp); t_todos := now() - make_interval(mins => todos);
  v_ok := array(select v from unnest(array['moto','carro','utilitario','caminhao']) v
                where public._quer_veic(me, v)
                  and case v when 'moto' then me.veiculo = 'moto'
                             when 'carro' then me.veiculo in ('carro','utilitario')
                             when 'utilitario' then me.veiculo in ('utilitario','caminhao')
                             else me.veiculo = 'caminhao' end);
  return query
    select q.id, q.numero, q.retirada, q.paradas, q.km, q.minutos, q.veiculo, q.valor, q.agendado_para, q.obs, q.criado_em,
           round(q.d::numeric, 1), q.ncand, maxc, q.eu, q.valor_inicial, q.aumentado_em, q.forma_pag,
           (select coalesce(nullif(pe.marca_nome,''), pe.nome) from public.perfis pe where pe.user_id = q.criado_por),
           q.extra_frete
    from (
      select s.*, dd.d,
             (select count(*)::int from public.candidaturas c where c.servico_id = s.id and c.status = 'ativa') as ncand,
             exists (select 1 from public.candidaturas c where c.servico_id = s.id and c.prestador_id = uid and c.status = 'ativa') as eu
      from public.servicos s
      cross join lateral (select 12742 * asin(sqrt(
               power(sin(radians((s.retirada->>'la')::double precision - p_lat) / 2), 2)
             + cl * cos(radians((s.retirada->>'la')::double precision))
               * power(sin(radians((s.retirada->>'lo')::double precision - p_lon) / 2), 2))) as d) dd
      where s.status = 'aberto' and s.criado_por <> uid and s.veiculo = any(v_ok)
        and (s.agendado_para is null or s.agendado_para > now() - interval '30 minutes')
        and (case when s.agendado_para is not null then
               dd.d <= coalesce((cfg->>'agendado_raio_inicial_km')::numeric, 50)
               or (s.criado_em <= now() - make_interval(mins => coalesce((cfg->>'agendado_minutos')::int, 2))
                   and dd.d <= coalesce((cfg->>'agendado_raio_max_km')::numeric, 100))
             else (dd.d <= r0 or (s.criado_em <= t_amp and dd.d <= rmax) or s.criado_em <= t_todos) end)
    ) q
    where q.eu or q.ncand < maxc
    order by q.eu desc, (q.aumentado_em > now() - interval '10 minutes') desc nulls last, round(q.d::numeric, 1) asc, q.criado_em asc
    limit 50;
end $function$;

revoke all on function public.servicos_proximos(double precision, double precision) from public, anon;
grant execute on function public.servicos_proximos(double precision, double precision) to authenticated, service_role;
