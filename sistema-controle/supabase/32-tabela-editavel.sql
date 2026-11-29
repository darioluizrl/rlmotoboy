-- 32 · Tabela oficial editável pelo dono (Configuração do sistema central)
--  O servidor passa a calcular o preço com os valores salvos em config_sistema 'tabela_oficial'.
alter table public.config_sistema drop constraint if exists config_sistema_chave_check,
  add constraint config_sistema_chave_check check (chave = any (array['distribuicao','espera','creditos','mapa','veiculos','tabela_oficial']));

insert into public.config_sistema (chave, valor)
values ('tabela_oficial', jsonb_build_object('faixa1_km',6,'faixa1_valor',20,'faixa2_km',16,'faixa2_valor',25,'por_km_acima',1.5,'ponto_extra',2,
        'fator', jsonb_build_object('carro',1.8,'utilitario',2.5,'caminhao',4)))
on conflict (chave) do nothing;

create or replace function public._tab_oficial()
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('faixa1_km',6,'faixa1_valor',20,'faixa2_km',16,'faixa2_valor',25,'por_km_acima',1.5,'ponto_extra',2,
           'fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4))
         || coalesce((select valor - 'fator' from public.config_sistema where chave = 'tabela_oficial'), '{}'::jsonb)
         || jsonb_build_object('fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4)
              || coalesce((select valor->'fator' from public.config_sistema where chave = 'tabela_oficial'), '{}'::jsonb));
$$;

create or replace function public._preco_tabela(p_km numeric, p_paradas int, p_veic text)
returns numeric language plpgsql stable security definer set search_path to 'public' as $$
declare t jsonb := public._tab_oficial(); kc int := public._km_cobrado(p_km); base numeric; fator numeric;
begin
  base := case when kc <= (t->>'faixa1_km')::numeric then (t->>'faixa1_valor')::numeric
               when kc <= (t->>'faixa2_km')::numeric then (t->>'faixa2_valor')::numeric
               else greatest((t->>'faixa2_valor')::numeric, kc * (t->>'por_km_acima')::numeric) end;
  fator := coalesce((t->'fator'->>coalesce(p_veic,'moto'))::numeric, 1);
  return ceil(base * fator) + (t->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
end $$;
revoke all on function public._preco_tabela(numeric,int,text) from public, anon;

create or replace function public.tabela_oficial()
returns jsonb language sql stable security definer set search_path to 'public' as $$ select public._tab_oficial(); $$;
grant execute on function public.tabela_oficial() to anon, authenticated;

create or replace function public.cfg_salvar(p_chave text, p_valor jsonb)
 returns text language plpgsql security definer set search_path to 'public' as $function$
declare v jsonb;
begin
  perform public._exige_dono();
  if p_chave = 'distribuicao' then
    if (p_valor->>'raio_inicial_km')::numeric not between 0.5 and 50
       or (p_valor->>'raio_maximo_km')::numeric not between 0.5 and 100
       or (p_valor->>'raio_maximo_km')::numeric < (p_valor->>'raio_inicial_km')::numeric
       or (p_valor->>'minutos_ate_ampliar')::int not between 1 and 120
       or coalesce((p_valor->>'minutos_para_todos')::int, 10) not between 1 and 240
       or coalesce((p_valor->>'minutos_para_todos')::int, 10) < (p_valor->>'minutos_ate_ampliar')::int
       or (p_valor->>'max_candidatos')::int not between 1 and 20 then
      raise exception 'Valores de distribuição inválidos'; end if;
    v := jsonb_build_object('raio_inicial_km',(p_valor->>'raio_inicial_km')::numeric,'minutos_ate_ampliar',(p_valor->>'minutos_ate_ampliar')::int,
                            'raio_maximo_km',(p_valor->>'raio_maximo_km')::numeric,'minutos_para_todos',coalesce((p_valor->>'minutos_para_todos')::int,10),
                            'max_candidatos',(p_valor->>'max_candidatos')::int);
  elsif p_chave = 'espera' then
    if (p_valor->>'minutos_gratis')::int not between 0 and 120 or (p_valor->>'valor_minuto')::numeric not between 0 and 50 then
      raise exception 'Valores de espera inválidos'; end if;
    v := jsonb_build_object('minutos_gratis',(p_valor->>'minutos_gratis')::int,'valor_minuto',(p_valor->>'valor_minuto')::numeric);
  elsif p_chave = 'creditos' then
    if coalesce((p_valor->>'valor_credito')::numeric,1) not between 0.01 and 1000
       or coalesce((p_valor->>'creditos_envia')::numeric,1) not between 0 and 1000
       or coalesce((p_valor->>'creditos_pega')::numeric,1) not between 0 and 1000 then
      raise exception 'Valores de créditos inválidos'; end if;
    v := jsonb_build_object('valor_credito',(p_valor->>'valor_credito')::numeric,
                            'creditos_envia',(p_valor->>'creditos_envia')::numeric,'creditos_pega',(p_valor->>'creditos_pega')::numeric);
  elsif p_chave = 'veiculos' then
    v := jsonb_build_object('moto',coalesce((p_valor->>'moto')::boolean,false),'carro',coalesce((p_valor->>'carro')::boolean,false),
                            'utilitario',coalesce((p_valor->>'utilitario')::boolean,false),'caminhao',coalesce((p_valor->>'caminhao')::boolean,false));
    if not (v->>'moto')::boolean and not (v->>'carro')::boolean and not (v->>'utilitario')::boolean and not (v->>'caminhao')::boolean then
      raise exception 'Libere pelo menos um tipo de veículo'; end if;
  elsif p_chave = 'tabela_oficial' then
    if (p_valor->>'faixa1_km')::numeric not between 1 and 50
       or (p_valor->>'faixa2_km')::numeric not between 2 and 200
       or (p_valor->>'faixa2_km')::numeric <= (p_valor->>'faixa1_km')::numeric
       or (p_valor->>'faixa1_valor')::numeric not between 1 and 5000
       or (p_valor->>'faixa2_valor')::numeric not between 1 and 5000
       or (p_valor->>'faixa2_valor')::numeric < (p_valor->>'faixa1_valor')::numeric
       or (p_valor->>'por_km_acima')::numeric not between 0.1 and 100
       or (p_valor->>'ponto_extra')::numeric not between 0 and 500
       or (p_valor->'fator'->>'carro')::numeric not between 1 and 20
       or (p_valor->'fator'->>'utilitario')::numeric not between 1 and 20
       or (p_valor->'fator'->>'caminhao')::numeric not between 1 and 20 then
      raise exception 'Valores da tabela inválidos. Confira as faixas e os multiplicadores.'; end if;
    v := jsonb_build_object('faixa1_km',(p_valor->>'faixa1_km')::numeric,'faixa1_valor',(p_valor->>'faixa1_valor')::numeric,
                            'faixa2_km',(p_valor->>'faixa2_km')::numeric,'faixa2_valor',(p_valor->>'faixa2_valor')::numeric,
                            'por_km_acima',(p_valor->>'por_km_acima')::numeric,'ponto_extra',(p_valor->>'ponto_extra')::numeric,
                            'fator',jsonb_build_object('carro',(p_valor->'fator'->>'carro')::numeric,'utilitario',(p_valor->'fator'->>'utilitario')::numeric,
                                                       'caminhao',(p_valor->'fator'->>'caminhao')::numeric));
  else
    raise exception 'Configuração desconhecida';
  end if;
  update public.config_sistema set valor = v, atualizado_em = now(), atualizado_por = auth.uid() where chave = p_chave;
  return 'ok';
end $function$;
