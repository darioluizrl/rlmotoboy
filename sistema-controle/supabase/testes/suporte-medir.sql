-- testes/suporte-medir.sql — tempo (ms, mediana de 7) e tamanho das chamadas da tela de Suporte (99), como o PostgREST chamaria
-- (papel authenticated + dono no jwt). Só no banco ESPELHO de escala: testes/carga/semear.sql + testes/admin-semear.sql + 99.
-- Acrescenta dentro de begin ... rollback: 300 conversas esperando resposta (60 com frete em andamento), 1.500 pessoas com o app
-- aberto e 400 com GPS recente.
--   psql -h /tmp -p 5434 -U postgres -d NOME -f sistema-controle/supabase/testes/suporte-medir.sql
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
set client_min_messages = notice;
begin;
set local jit = off;
create function pg_temp.medir(nome text, q text) returns text language plpgsql as $f$
declare t0 timestamptz; ms numeric[] := '{}'; s text; i int;
begin
  for i in 1..7 loop
    t0 := clock_timestamp();
    execute format('select (%s)::text', q) into s;
    ms := ms || round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
  end loop;
  select array_agg(x order by x) into ms from unnest(ms) x;
  return rpad(nome, 46) || lpad(ms[4]::text, 8) || ' ms ' || lpad(round(octet_length(s) / 1024.0, 1)::text, 8) || ' KB';
end $f$;
grant execute on all functions in schema pg_temp to public;
-- conversas esperando resposta: 240 aleatórias + 60 motoboys com frete em andamento
create temp table _t0 as select clock_timestamp() t;
insert into public.suporte_msgs (user_id, autor, de_admin, texto, criado_em)
  select c.uid, c.uid, false, 'medir: preciso de ajuda ' || c.n, now() - ((c.n % 40) || ' minutes')::interval
  from public.carga_ids c where c.tipo in ('moto', 'loja') and c.n between 2000 and 2239;
insert into public.suporte_msgs (user_id, autor, de_admin, texto, criado_em)
  select s.pego_por, s.pego_por, false, 'medir: o cliente não atende', now() - interval '2 minutes'
  from (select distinct pego_por from public.servicos where status = 'em_andamento' limit 60) s;
select 'gatilho: ' || count(*) || ' mensagens inseridas em ' || round(extract(epoch from clock_timestamp() - (select t from _t0)) * 1000) || ' ms (inclui o gatilho da 99)'
  from public.suporte_msgs where texto like 'medir:%';
update public.perfis set visto_em = now() - interval '1 minute' where user_id in (select uid from public.carga_ids where n % 7 = 0);
update public.perfis set visto_em = now() - interval '2 hours' where user_id in (select uid from public.carga_ids where n % 7 <> 0);
update public.localizacoes set atualizado_em = case when user_id in (select uid from public.carga_ids where tipo = 'moto' and n % 20 = 1) then now() else now() - interval '3 hours' end;
analyze public.suporte_msgs; analyze public.perfis; analyze public.localizacoes;
select 'esperando: ' || (select count(*) from public.suporte_espera) || ' · online: ' ||
  (select count(*) from public.perfis p left join public.localizacoes l using (user_id) where greatest(p.visto_em, l.atualizado_em) > now() - interval '3 minutes')
  || ' · mensagens: ' || (select count(*) from public.suporte_msgs) || ' · cadastros: ' || (select count(*) from public.perfis);
select 'medindo como o dono' from (select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true)
  from public.carga_ids where tipo = 'adm' and n = 1) x;
set local role authenticated;
select pg_temp.medir('ANTES suporte_conversas()', $$(select json_agg(t) from public.suporte_conversas() t)$$);
select pg_temp.medir('ANTES suporte_nao_lidas()', 'public.suporte_nao_lidas()');
select pg_temp.medir('NOVO suporte_painel(todas)', $$public.suporte_painel('todas', null, 100)$$);
select pg_temp.medir('NOVO suporte_painel(nao_respondidas)', $$public.suporte_painel('nao_respondidas', null, 100)$$);
select pg_temp.medir('NOVO suporte_painel(urgentes)', $$public.suporte_painel('urgentes', null, 100)$$);
select pg_temp.medir('NOVO suporte_painel(empresas)', $$public.suporte_painel('empresas', null, 100)$$);
select pg_temp.medir('NOVO suporte_painel(online)', $$public.suporte_painel('online', null, 100)$$);
select pg_temp.medir('NOVO suporte_painel(busca nome)', $$public.suporte_painel('todas', 'teste moto 12', 100)$$);
select pg_temp.medir('NOVO suporte_painel(busca telefone)', $$public.suporte_painel('todas', '00001234', 100)$$);
select pg_temp.medir('NOVO suporte_cabecalho', $$public.suporte_cabecalho((select uid from public.carga_ids where tipo='moto' and n=2001))$$);
select pg_temp.medir('suporte_listar (abrir conversa, 70 msgs)', $$(select json_agg(t) from public.suporte_listar((select uid from public.carga_ids where tipo='moto' and n=5), 0) t)$$);
reset role;
select 'contagens: ' || (public.suporte_painel('todas', null, 100)->'contagens')::text
  from (select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true) from public.carga_ids where tipo = 'adm' and n = 1) x;
rollback;
