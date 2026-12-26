-- 95 · Tabela própria por veículo: utilitário leve, utilitário médio e Iveco/Master baú (pedido do Dário, 26/12/2026)
--   Utilitário leve (Fiorino, picapes, até 550 kg): até 30 km R$ 150; acima, + R$ 3 por km que passar; parada extra R$ 10.
--     Exemplo dele: 60 km = 150 + 30 × 3 = R$ 240.
--   Utilitário médio (HR, Bongo, van, até 1.500 kg): até 30 km R$ 220; acima, + R$ 4 por km; parada extra R$ 25.
--   Iveco, Master baú (até 1.800/2.000 kg): até 30 km R$ 320; acima, + R$ 5 por km; parada extra R$ 25.
--   Parada extra = cada entrega depois da primeira (do 3º endereço em diante contando a retirada), como no carro.
-- Como fica: tabela_oficial ganha "veic_tab", um bloco por veículo com a tabela, o nome, a descrição e as regras (as regras
-- são usadas pela 96). Quem tem tabela própria (ate_km e valor) deixa de usar o multiplicador (fator) da moto.
-- Moto e carro: preço igual ao de hoje (o carro continua com carro_tab: km total × R$ 3). Caminhão: a combinar, sem tabela.
-- Não grava nada em config_sistema: os valores vêm do padrão abaixo até o dono salvar a tela da tabela.
-- Não libera veículo nenhum: isso continua na chave "veiculos".

-- padrão do servidor (igual ao SP_VEIC_PADRAO do app). Cada veículo: o padrão por baixo e o que o dono salvou por cima.
create or replace function public._veic_padrao()
 returns jsonb language sql immutable set search_path to 'public'
as $function$
  select jsonb_build_object(
    'carro', jsonb_build_object('nome','Carro de passeio','espera_min',20,'espera_valor',0.4,'taxa_cancel',30,'multa_atraso',20,
                                'retorno_pct',50,'ajudante',70),
    'utilitario', jsonb_build_object('nome','Utilitário leve','descricao','Fiorino, picapes e similares · até 550 kg',
                                'ate_km',30,'valor',150,'por_km',3,'ponto_extra',10,'espera_min',30,'espera_valor',0.5,
                                'taxa_cancel',40,'multa_atraso',30,'retorno_pct',50,'ajudante',70),
    'utilitario_medio', jsonb_build_object('nome','Utilitário médio','descricao','HR, Bongo, van e similares · até 1.500 kg',
                                'ate_km',30,'valor',220,'por_km',4,'ponto_extra',25,'espera_min',30,'espera_valor',0.5,
                                'taxa_cancel',50,'multa_atraso',50,'retorno_pct',50,'ajudante',70),
    'furgao', jsonb_build_object('nome','Iveco, Master baú','descricao','Específico · até 1.800/2.000 kg',
                                'ate_km',30,'valor',320,'por_km',5,'ponto_extra',25,'espera_min',30,'espera_valor',0.5,
                                'taxa_cancel',50,'multa_atraso',50,'retorno_pct',50,'ajudante',70),
    'caminhao', jsonb_build_object('nome','Caminhão','descricao','3/4, truck, carretas · valor a combinar entre as partes',
                                'multa_atraso',50));
$function$;
revoke all on function public._veic_padrao() from public, anon, authenticated;

create or replace function public._tab_oficial()
 returns jsonb language sql stable security definer set search_path to 'public'
as $function$
  with c as (select valor from public.config_sistema where chave = 'tabela_oficial'),
       vt as (select case when jsonb_typeof((select valor->'veic_tab' from c)) = 'object' then (select valor->'veic_tab' from c)
                          else '{}'::jsonb end as g)
  select jsonb_build_object('faixa1_km',6,'faixa1_valor',20,'faixa2_km',16,'faixa2_valor',25,'por_km_acima',1.5,'ponto_extra',2,
           'fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4))
         || coalesce((select valor - 'fator' - 'veic_tab' from c), '{}'::jsonb)
         || jsonb_build_object('fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4)
              || coalesce((select valor->'fator' from c), '{}'::jsonb))
         || jsonb_build_object('veic_tab', (
              select coalesce(jsonb_object_agg(k, coalesce(public._veic_padrao()->k, '{}'::jsonb)
                                  || case when jsonb_typeof(vt.g->k) = 'object' then vt.g->k else '{}'::jsonb end), '{}'::jsonb)
              from vt, (select jsonb_object_keys(public._veic_padrao()) k union select jsonb_object_keys(vt.g) from vt) ks));
$function$;

-- valida o que a tela manda. Veículo que não veio fica como estava; sem "veic_tab", mantém tudo (app antigo não apaga).
-- Campo com null volta ao padrão.
create or replace function public._veic_tab(p jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare r jsonb; k text; c jsonb; f text; x numeric; e jsonb; tem_tab boolean;
begin
  r := coalesce((select case when jsonb_typeof(valor->'veic_tab') = 'object' then valor->'veic_tab' end
                 from public.config_sistema where chave='tabela_oficial'), '{}'::jsonb);
  if not (p ? 'veic_tab') then
    return case when r = '{}'::jsonb then '{}'::jsonb else jsonb_build_object('veic_tab', r) end;
  end if;
  if jsonb_typeof(p->'veic_tab') <> 'object' then raise exception 'Tabela por veículo inválida.'; end if;
  for k, c in select * from jsonb_each(p->'veic_tab') loop
    if k not in ('carro','utilitario','utilitario_medio','furgao','caminhao') then raise exception 'Veículo sem tabela própria: %', k; end if;
    if jsonb_typeof(c) <> 'object' then raise exception 'Tabela do veículo % inválida.', k; end if;
    e := '{}'::jsonb;
    foreach f in array array['ate_km','valor','por_km','ponto_extra','espera_min','espera_valor','taxa_cancel','multa_atraso','retorno_pct','ajudante'] loop
      if c ? f and jsonb_typeof(c->f) <> 'null' then
        begin x := (c->>f)::numeric; exception when others then x := null; end;
        if x is null
           or f = 'ate_km' and x not between 1 and 200 or f = 'valor' and x not between 1 and 5000
           or f = 'por_km' and x not between 0 and 100 or f = 'ponto_extra' and x not between 0 and 500
           or f = 'espera_min' and (x not between 0 and 240 or x <> trunc(x)) or f = 'espera_valor' and x not between 0 and 50
           or f in ('taxa_cancel','multa_atraso','ajudante') and x not between 0 and 1000 or f = 'retorno_pct' and x not between 0 and 100 then
          raise exception 'Valor inválido na tabela de % (%).', coalesce(public._veic_padrao()->k->>'nome', k), f; end if;
        e := e || jsonb_build_object(f, x);
      end if;
    end loop;
    foreach f in array array['nome','descricao'] loop
      if c ? f and jsonb_typeof(c->f) = 'string' and btrim(c->>f) <> '' then
        x := case f when 'nome' then 40 else 120 end;
        if length(btrim(c->>f)) > x then raise exception 'Texto muito longo na tabela de %.', k; end if;
        e := e || jsonb_build_object(f, btrim(c->>f));
      end if;
    end loop;
    tem_tab := e ? 'ate_km' or e ? 'valor' or e ? 'por_km' or e ? 'ponto_extra';
    if k in ('carro','caminhao') and tem_tab then
      raise exception 'O preço de % não é por esta tabela.', k; end if;
    if k not in ('carro','caminhao') and not (e ? 'ate_km' and e ? 'valor' and e ? 'por_km' and e ? 'ponto_extra') then
      raise exception 'Preencha km, valor, valor por km e parada extra de %.', coalesce(public._veic_padrao()->k->>'nome', k); end if;
    r := r || jsonb_build_object(k, e);
  end loop;
  return jsonb_build_object('veic_tab', r);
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
  -- tabela própria (utilitários, Iveco/Master): valor fixo até ate_km; acima, + por_km por km que passar
  if vt ? 'ate_km' and vt ? 'valor' then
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
