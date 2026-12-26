-- 95 · Tabela própria do utilitário leve (Fiorino, picapes e similares, até 550 kg)
-- Pedido do Dário em 26/12/2026:
--   até 30 km R$ 150; acima de 30 km + R$ 3 por km que passar (60 km = 150 + 30 × 3 = R$ 240);
--   parada extra R$ 10 a partir do segundo endereço de entrega (3º endereço contando a retirada).
-- Como fica: tabela_oficial ganha "veic_tab", uma tabela por veículo { ate_km, valor, por_km, ponto_extra }.
-- Quem tem tabela própria em veic_tab deixa de usar o multiplicador (fator) da moto.
-- O carro continua com carro_tab (conta diferente: km total × valor/km). Nada muda para moto, carro e caminhão.
-- Não grava nada em config_sistema: o valor do utilitário vem do padrão abaixo até o dono salvar a tela da tabela.
-- Não libera o utilitário: isso continua na chave "veiculos" (utilitario: false).

-- padrão do servidor (igual ao SP_VEIC_PADRAO do app)
create or replace function public._tab_oficial()
 returns jsonb language sql stable security definer set search_path to 'public'
as $function$
  select jsonb_build_object('faixa1_km',6,'faixa1_valor',20,'faixa2_km',16,'faixa2_valor',25,'por_km_acima',1.5,'ponto_extra',2,
           'fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4))
         || coalesce((select valor - 'fator' - 'veic_tab' from public.config_sistema where chave = 'tabela_oficial'), '{}'::jsonb)
         || jsonb_build_object('fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4)
              || coalesce((select valor->'fator' from public.config_sistema where chave = 'tabela_oficial'), '{}'::jsonb))
         || jsonb_build_object('veic_tab', jsonb_build_object('utilitario', jsonb_build_object('ate_km',30,'valor',150,'por_km',3,'ponto_extra',10))
              || coalesce((select valor->'veic_tab' from public.config_sistema where chave = 'tabela_oficial'
                            and jsonb_typeof(valor->'veic_tab') = 'object'), '{}'::jsonb));
$function$;

-- valida o que a tela manda; sem "veic_tab" no que chegou, mantém o que já estava gravado (app antigo não apaga)
create or replace function public._veic_tab(p jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare r jsonb := '{}'::jsonb; k text; c jsonb;
begin
  if p ? 'veic_tab' then
    if jsonb_typeof(p->'veic_tab') <> 'object' then raise exception 'Tabela por veículo inválida.'; end if;
    for k, c in select * from jsonb_each(p->'veic_tab') loop
      if k not in ('utilitario','caminhao') then raise exception 'Veículo sem tabela própria: %', k; end if;
      if jsonb_typeof(c) <> 'object'
         or coalesce((c->>'ate_km')::numeric, -1) not between 1 and 200
         or coalesce((c->>'valor')::numeric, -1) not between 1 and 5000
         or coalesce((c->>'por_km')::numeric, -1) not between 0 and 100
         or coalesce((c->>'ponto_extra')::numeric, -1) not between 0 and 500 then
        raise exception 'Valores da tabela do utilitário inválidos. Confira km, valor, valor por km e parada extra.'; end if;
      r := r || jsonb_build_object(k, jsonb_build_object('ate_km',(c->>'ate_km')::numeric,'valor',(c->>'valor')::numeric,
                                                         'por_km',(c->>'por_km')::numeric,'ponto_extra',(c->>'ponto_extra')::numeric));
    end loop;
    return jsonb_build_object('veic_tab', r);
  end if;
  return coalesce((select jsonb_build_object('veic_tab', valor->'veic_tab') from public.config_sistema
                    where chave='tabela_oficial' and valor ? 'veic_tab'), '{}'::jsonb);
end $function$;
revoke all on function public._veic_tab(jsonb) from public, anon, authenticated;

create or replace function public._preco_tabela(p_km numeric, p_paradas integer, p_veic text)
 returns numeric language plpgsql stable security definer set search_path to 'public'
as $function$
declare t jsonb := public._tab_oficial(); kc int := public._km_cobrado(p_km); base numeric; fator numeric; ct jsonb := t->'carro_tab';
        vt jsonb := t->'veic_tab'->p_veic;
begin
  if p_veic = 'carro' and ct is not null then
    base := case when kc <= (ct->>'ate_km')::numeric then (ct->>'valor')::numeric
                 else greatest((ct->>'valor')::numeric, kc * (ct->>'por_km')::numeric) end;
    return ceil(base) + (ct->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
  end if;
  -- tabela própria (utilitário): valor fixo até ate_km; acima, + por_km por km que passar
  if jsonb_typeof(vt) = 'object' then
    base := (vt->>'valor')::numeric + greatest(kc - (vt->>'ate_km')::numeric, 0) * (vt->>'por_km')::numeric;
    return ceil(base) + (vt->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
  end if;
  base := case when kc <= (t->>'faixa1_km')::numeric then (t->>'faixa1_valor')::numeric
               when kc <= (t->>'faixa2_km')::numeric then (t->>'faixa2_valor')::numeric
               else greatest((t->>'faixa2_valor')::numeric, kc * (t->>'por_km_acima')::numeric) end;
  fator := coalesce((t->'fator'->>coalesce(p_veic,'moto'))::numeric, 1);
  return ceil(base * fator) + (t->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
end $function$;

-- cfg_salvar: igual à versão da produção de 26/12/2026; muda só a última linha da 'tabela_oficial' (+ _veic_tab)
CREATE OR REPLACE FUNCTION public.cfg_salvar(p_chave text, p_valor jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  perform public._exige_dono();
  if p_chave = 'distribuicao' then
    v := public._cfg_distribuicao(p_valor);
  elsif p_chave = 'permissoes' then
    v := public._cfg_permissoes(p_valor);
  elsif p_chave = 'distribuicao_antiga' then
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
                            'creditos_envia',(p_valor->>'creditos_envia')::numeric,'creditos_pega',(p_valor->>'creditos_pega')::numeric,
                            'cobrar',coalesce((p_valor->>'cobrar')::boolean,(select (c.valor->>'cobrar')::boolean from public.config_sistema c where c.chave='creditos'),false),
                            'boas_vindas',greatest(coalesce((p_valor->>'boas_vindas')::numeric,(select (c.valor->>'boas_vindas')::numeric from public.config_sistema c where c.chave='creditos'),0),0));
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
                                                       'caminhao',(p_valor->'fator'->>'caminhao')::numeric)) || public._carro_tab(p_valor) || public._veic_tab(p_valor);
  else
    raise exception 'Configuração desconhecida';
  end if;
  update public.config_sistema set valor = v, atualizado_em = now(), atualizado_por = auth.uid() where chave = p_chave;
  return 'ok';
end $function$
;
