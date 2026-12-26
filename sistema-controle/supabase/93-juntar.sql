-- 93-juntar.sql — ajuste de junção da branch escala-10mil (26/12/2026). Aplicar DEPOIS de 84→92.
-- Salvar a tela "Raios e tempos" (cfg_salvar 'distribuicao' → _cfg_distribuicao) montava o objeto do zero e
-- apagava o campo novo raio_todos_km da 92. Agora o campo é preservado. Resto da função igual à de produção.
-- Reaplicável.
create or replace function public._cfg_distribuicao(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare old jsonb; pv jsonb := '{}'::jsonb; k text; ri numeric; rm numeric; am int; ai numeric; ax numeric; rt numeric;
begin
  select c.valor into old from public.config_sistema c where c.chave = 'distribuicao'; old := coalesce(old, '{}'::jsonb);
  if coalesce((p->>'raio_inicial_km')::numeric,-1) not between 0.5 and 50
     or coalesce((p->>'raio_maximo_km')::numeric,-1) not between 0.5 and 100
     or (p->>'raio_maximo_km')::numeric < (p->>'raio_inicial_km')::numeric
     or coalesce((p->>'minutos_ate_ampliar')::int,-1) not between 1 and 120
     or coalesce((p->>'minutos_para_todos')::int,10) not between 1 and 240
     or coalesce((p->>'minutos_para_todos')::int,10) < (p->>'minutos_ate_ampliar')::int
     or coalesce((p->>'max_candidatos')::int,-1) not between 1 and 20 then
    raise exception 'Valores de distribuição inválidos'; end if;
  foreach k in array array['moto','carro','utilitario','caminhao'] loop
    if p->'por_veiculo'->k is not null then
      ri := (p->'por_veiculo'->k->>'raio_inicial_km')::numeric; rm := (p->'por_veiculo'->k->>'raio_maximo_km')::numeric;
      if coalesce(ri,-1) not between 0.5 and 50 or coalesce(rm,-1) not between 0.5 and 100 or rm < ri then
        raise exception 'Raio inválido para %', k; end if;
      pv := pv || jsonb_build_object(k, jsonb_build_object('raio_inicial_km', ri, 'raio_maximo_km', rm));
    elsif old->'por_veiculo'->k is not null then
      pv := pv || jsonb_build_object(k, old->'por_veiculo'->k);
    end if;
  end loop;
  am := coalesce((p->>'agendado_minutos')::int, (old->>'agendado_minutos')::int, 2);
  ai := coalesce((p->>'agendado_raio_inicial_km')::numeric, (old->>'agendado_raio_inicial_km')::numeric, 50);
  ax := coalesce((p->>'agendado_raio_max_km')::numeric, (old->>'agendado_raio_max_km')::numeric, 100);
  if am not between 1 and 60 or ai not between 1 and 200 or ax not between 1 and 500 or ax < ai then
    raise exception 'Valores dos serviços agendados inválidos'; end if;
  -- 93: raio_todos_km (92-banco) é opcional; a tela de Raios e tempos não manda o campo, então o valor salvo fica.
  --     Mandar null explícito ("raio_todos_km": null) apaga o limite (volta a ser todos do país).
  if p ? 'raio_todos_km' then rt := nullif(p->>'raio_todos_km','')::numeric; else rt := nullif(old->>'raio_todos_km','')::numeric; end if;
  if rt is not null and rt not between 1 and 2000 then raise exception 'Raio para "todos" inválido (1 a 2000 km)'; end if;
  return jsonb_build_object('raio_inicial_km', (p->>'raio_inicial_km')::numeric, 'minutos_ate_ampliar', (p->>'minutos_ate_ampliar')::int,
                            'raio_maximo_km', (p->>'raio_maximo_km')::numeric, 'minutos_para_todos', coalesce((p->>'minutos_para_todos')::int, 10),
                            'max_candidatos', (p->>'max_candidatos')::int, 'agendado_minutos', am,
                            'agendado_raio_inicial_km', ai, 'agendado_raio_max_km', ax, 'por_veiculo', pv)
         || case when rt is null then '{}'::jsonb else jsonb_build_object('raio_todos_km', rt) end;
end $function$
;
revoke all on function public._cfg_distribuicao(jsonb) from public, anon, authenticated;
