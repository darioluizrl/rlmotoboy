-- 28 · Tabela oficial do Soltou, Pegou (valor fixo, sem negociação)
--  Moto, à vista:  até 6 km = R$ 20 · de 6,1 a 16 km = R$ 25 · acima disso = km × R$ 1,50 (nunca menos que R$ 25)
--  Km cobrado sempre inteiro (fração conta como 1 km a mais).
--  Ponto C em diante (2ª entrega em diante): + R$ 2 por ponto.
--  Carro / utilitário / caminhão: valor da moto × 1,8 / 2,5 / 4 (arredondado para cima) + pontos.
--  (multa por atraso no pagamento ao motoboy: fica para a próxima migração)

create or replace function public._km_cobrado(p_km numeric)
returns int language sql immutable as $$
  select case when coalesce(p_km,0) > 0 then ceil(round(p_km, 2))::int else 0 end;
$$;

create or replace function public._preco_tabela(p_km numeric, p_paradas int, p_veic text)
returns numeric language plpgsql immutable as $$
declare kc int := public._km_cobrado(p_km); base numeric; fator numeric;
begin
  base := case when kc <= 6 then 20 when kc <= 16 then 25 else greatest(25, kc * 1.5) end;
  fator := case p_veic when 'carro' then 1.8 when 'utilitario' then 2.5 when 'caminhao' then 4 else 1 end;
  return ceil(base * fator) + 2 * greatest(coalesce(p_paradas,1) - 1, 0);
end $$;

-- soltar: o valor é sempre o da tabela (o valor enviado pelo app é ignorado)
create or replace function public.servico_soltar(p jsonb)
 returns uuid language plpgsql security definer set search_path to 'public' as $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric;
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
  ag := nullif(p->>'agendado_para','')::timestamptz;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + interval '60 days') then raise exception 'Data do agendamento inválida'; end if;
  insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, agendado_para, obs, forma_pag)
  values (auth.uid(), p->'retirada', p->'paradas', km, nullif(p->>'minutos','')::int, p->>'veiculo',
          public._preco_tabela(km, jsonb_array_length(p->'paradas'), p->>'veiculo'), ag, nullif(trim(p->>'obs'),''),
          case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end)
  returning id into novo;
  return novo;
end $function$;

-- valor tabelado: não dá mais para aumentar
create or replace function public.servico_aumentar(p_id uuid, p_valor numeric)
 returns numeric language plpgsql security definer set search_path to 'public' as $function$
begin
  raise exception 'Os valores seguem a tabela oficial e não podem ser alterados';
end $function$;

-- tabela pública (o app mostra a mesma tabela que o servidor usa)
create or replace function public.tabela_oficial()
returns jsonb language sql immutable as $$
  select jsonb_build_object('faixas', jsonb_build_array(
           jsonb_build_object('ate_km', 6, 'valor', 20), jsonb_build_object('ate_km', 16, 'valor', 25)),
         'acima_por_km', 1.5, 'ponto_extra', 2,
         'fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4));
$$;
grant execute on function public.tabela_oficial() to anon, authenticated;
revoke all on function public._preco_tabela(numeric,int,text) from public, anon;
