-- 41 · Correções da auditoria de segurança (29/11/2026)
-- 1) A regra de leitura de creditos_mov / recargas_pix chama is_dono(); sem EXECUTE dava erro para todos.
grant execute on function public.is_dono() to authenticated;

-- 2) km informado pelo app não pode ser menor que a distância em linha reta da rota
--    (impede soltar um serviço de 400 km dizendo que tem 0,01 km para pagar menos).
create or replace function public._km_reta(p jsonb)
returns numeric language plpgsql immutable set search_path to 'public' as $$
declare pts jsonb := jsonb_build_array(p->'retirada') || coalesce(p->'paradas','[]'::jsonb); t double precision := 0; i int;
begin
  for i in 1 .. jsonb_array_length(pts) - 1 loop
    t := t + public._dist_km((pts->(i-1)->>'la')::float8, (pts->(i-1)->>'lo')::float8, (pts->i->>'la')::float8, (pts->i->>'lo')::float8);
  end loop;
  return round(t::numeric, 2);
end $$;
revoke all on function public._km_reta(jsonb) from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('public.servico_soltar(jsonb)'::regprocedure);
begin
  d := replace(d, $a$  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;$a$,
                  $b$  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;$b$);
  if position('_km_reta' in d) = 0 then raise exception 'servico_soltar não foi atualizada'; end if;
  execute d;
end $$;

-- 3) funções internas (gatilhos e configuração) não precisam ser chamáveis pela API
revoke execute on function public._cred_antes_candidatar(), public._cred_antes_soltar(), public._cred_boas_vindas(),
  public._cred_depois_servico(), public._cred_cfg(), public._tab_oficial(), public._preco_tabela(numeric,integer,text)
  from public, anon, authenticated;
grant execute on function public._cred_cfg() to service_role;

-- 4) search_path fixo
alter function public._km_cobrado(numeric) set search_path to 'public';
alter function public._prazo_min(public.servicos) set search_path to 'public';
