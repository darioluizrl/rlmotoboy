-- 53 · Tabela própria para CARROS DE PASSEIO (dentro de config 'tabela_oficial' → 'carro_tab')
--  Até 23 km: valor fixo R$ 70. Acima de 23 km: R$ 3,00 por km, contando do 1º ao último km.
--  Parada extra: R$ 5,00 a partir do 3º endereço (retirada + 1ª entrega = 2 endereços).
--  Se 'carro_tab' não existir, o carro volta a usar o multiplicador da moto.
create or replace function public._carro_tab(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare c jsonb;
begin
  if p ? 'carro_tab' then
    c := p->'carro_tab';
    if (c->>'ate_km')::numeric not between 1 and 200 or (c->>'valor')::numeric not between 1 and 5000
       or (c->>'por_km')::numeric not between 0.1 and 100 or (c->>'ponto_extra')::numeric not between 0 and 500 then
      raise exception 'Valores da tabela de carros inválidos.'; end if;
    return jsonb_build_object('carro_tab', jsonb_build_object('ate_km',(c->>'ate_km')::numeric,'valor',(c->>'valor')::numeric,
             'por_km',(c->>'por_km')::numeric,'ponto_extra',(c->>'ponto_extra')::numeric));
  end if;
  return coalesce((select jsonb_build_object('carro_tab', valor->'carro_tab') from public.config_sistema
                    where chave='tabela_oficial' and valor ? 'carro_tab'), '{}'::jsonb);
end $$;
revoke all on function public._carro_tab(jsonb) from public, anon, authenticated;

create or replace function public._preco_tabela(p_km numeric, p_paradas int, p_veic text)
returns numeric language plpgsql stable security definer set search_path to 'public' as $$
declare t jsonb := public._tab_oficial(); kc int := public._km_cobrado(p_km); base numeric; fator numeric; ct jsonb := t->'carro_tab';
begin
  if p_veic = 'carro' and ct is not null then
    base := case when kc <= (ct->>'ate_km')::numeric then (ct->>'valor')::numeric
                 else greatest((ct->>'valor')::numeric, kc * (ct->>'por_km')::numeric) end;
    return ceil(base) + (ct->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
  end if;
  base := case when kc <= (t->>'faixa1_km')::numeric then (t->>'faixa1_valor')::numeric
               when kc <= (t->>'faixa2_km')::numeric then (t->>'faixa2_valor')::numeric
               else greatest((t->>'faixa2_valor')::numeric, kc * (t->>'por_km_acima')::numeric) end;
  fator := coalesce((t->'fator'->>coalesce(p_veic,'moto'))::numeric, 1);
  return ceil(base * fator) + (t->>'ponto_extra')::numeric * greatest(coalesce(p_paradas,1) - 1, 0);
end $$;
revoke all on function public._preco_tabela(numeric,int,text) from public, anon;

-- cfg_salvar passa a preservar/validar 'carro_tab' ao salvar a tabela oficial
do $m$
declare d text;
begin
  d := pg_get_functiondef('public.cfg_salvar(text,jsonb)'::regprocedure);
  d := replace(d, $a$'caminhao',(p_valor->'fator'->>'caminhao')::numeric));$a$,
                  $b$'caminhao',(p_valor->'fator'->>'caminhao')::numeric)) || public._carro_tab(p_valor);$b$);
  if position('_carro_tab' in d) = 0 then raise exception 'trecho do cfg_salvar não encontrado'; end if;
  execute d;
end $m$;

update public.config_sistema
   set valor = valor || jsonb_build_object('carro_tab', jsonb_build_object('ate_km',23,'valor',70,'por_km',3,'ponto_extra',5))
 where chave = 'tabela_oficial';
