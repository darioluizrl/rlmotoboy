-- testes/admin-medir.sql — mede tempo (ms, mediana de 5) e tamanho da resposta (KB) das chamadas do admin,
-- como o PostgREST faria (papel authenticated + usuário dono no jwt). Só no banco ESPELHO de escala
-- (testes/carga/semear.sql + testes/admin-semear.sql). Sem a 89 as chamadas novas aparecem como "não existe".
--   psql -h /tmp -p 5434 -U postgres -d NOME -f sistema-controle/supabase/testes/admin-medir.sql
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
set client_min_messages = notice;
create or replace function pg_temp.medir(nome text, q text, tabela boolean default false) returns text language plpgsql as $f$
declare t0 timestamptz; ms numeric[] := '{}'; tam int; linhas int; s text; i int;
begin
  if tabela then q := format('select json_agg(t)::text from (%s) t', q); else q := format('select (%s)::text', q); end if;
  for i in 1..5 loop
    t0 := clock_timestamp();
    begin execute q into s; exception when undefined_function then return rpad(nome, 40) || 'não existe'; end;
    ms := ms || round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
  end loop;
  tam := coalesce(octet_length(s), 0);
  if tabela then linhas := coalesce(json_array_length(s::json), 0);
  else linhas := case when left(s,1) = '[' then json_array_length(s::json)
                      when s::jsonb ? 'linhas' then jsonb_array_length(s::jsonb->'linhas') else null end; end if;
  select array_agg(x order by x) into ms from unnest(ms) x;
  return rpad(nome, 40) || lpad(ms[3]::text, 8) || ' ms ' || lpad(round(tam / 1024.0, 1)::text, 9) || ' KB  ' || coalesce(linhas::text, '-') || ' linhas' ||
    case when tabela and linhas > 1000 then '  (PostgREST corta em 1000)' else '' end;
end $f$;
select 'medindo como o dono' from (select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false) from public.carga_ids where tipo = 'adm' and n = 1) x;
set role authenticated;
-- Cadastros (como a tela faz hoje: 4 consultas na tabela)
select pg_temp.medir('cad: perfis select *', 'select * from public.perfis order by criado_em desc', true);
select pg_temp.medir('cad: documentos (user_id,tipo)', 'select user_id, tipo from public.documentos', true);
select pg_temp.medir('cad: membros', 'select user_id,email,nome,papel from public.membros', true);
select pg_temp.medir('cad NOVO: adm_cadastros (pág. 1)', $$public.adm_cadastros(null, null, null, 50, 0)$$);
select pg_temp.medir('cad NOVO: adm_cadastros faltando', $$public.adm_cadastros(null, 'motoboy', 'faltando', 50, 0)$$);
select pg_temp.medir('cad NOVO: adm_cadastros busca', $$public.adm_cadastros('teste moto 12', null, null, 50, 0)$$);
-- Créditos
select pg_temp.medir('adm_creditos()', 'select * from public.adm_creditos()', true);
select pg_temp.medir('cred: perfis (user_id,isento)', 'select user_id, isento from public.perfis', true);
select pg_temp.medir('NOVO adm_creditos_pag', $$public.adm_creditos_pag(null, null, 50, 0)$$);
-- Usuários
select pg_temp.medir('cfg_usuarios()', 'select * from public.cfg_usuarios()', true);
select pg_temp.medir('NOVO cfg_usuarios_pag', $$public.cfg_usuarios_pag(null, null, 50, 0)$$);
select pg_temp.medir('listar_usuarios()', 'select * from public.listar_usuarios()', true);
select pg_temp.medir('NOVO listar_usuarios_pag', $$public.listar_usuarios_pag(null, 50, 0)$$);
-- Ranking (mês)
select pg_temp.medir('adm_ranking(30 dias)', $$select * from public.adm_ranking(current_date - 30, current_date)$$, true);
select pg_temp.medir('NOVO adm_ranking_pag(30 dias)', $$public.adm_ranking_pag(current_date - 30, current_date, current_date - 61, current_date - 31, null, 100)$$);
-- Ocorrências
select pg_temp.medir('ocorrencias_sincronizar()', 'public.ocorrencias_sincronizar()');
select pg_temp.medir('ocorrencias_painel()', $$select * from public.ocorrencias_painel(null, false, false)$$, true);
select pg_temp.medir('NOVO ocorrencias_painel_pag', $$public.ocorrencias_painel_pag(null, false, false, 50, 0)$$);
-- Comunicados e suporte
select pg_temp.medir('comunicados_adm()', 'public.comunicados_adm()');
select pg_temp.medir('NOVO comunicados_pendentes_adm', 'public.comunicados_pendentes_adm()');
select pg_temp.medir('suporte_conversas()', 'select * from public.suporte_conversas()', true);
select pg_temp.medir('suporte_nao_lidas()', 'public.suporte_nao_lidas()');
-- Mapa Operacional
select pg_temp.medir('adm_motoboys()', 'select * from public.adm_motoboys()', true);
select pg_temp.medir('NOVO adm_motoboys_v2 (completa)', 'public.adm_motoboys_v2(null)');
select pg_temp.medir('NOVO adm_motoboys_v2 (desde 15 s)', $$public.adm_motoboys_v2(now() - interval '15 seconds')$$);
-- Infra
select pg_temp.medir('infra_uso()', 'public.infra_uso()');
reset role;
