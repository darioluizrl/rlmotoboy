-- testes/banco-medir.sql — mede o tempo (ms) por chamada das funções mais usadas pelo app, no banco ESPELHO.
-- Antes: encha com testes/banco-carga.sql. Uso: psql -h /tmp -p 5433 -U postgres -d espelho_X -v N=40 -f banco-medir.sql
-- Cria o esquema "bench" só no espelho. Mede com conexão "quente" (planos já em cache), sem JIT (como a produção).
\set ON_ERROR_STOP 1
select current_database() like 'espelho%' as ok \gset
\if :ok
\else
  \echo 'recusado: só roda em banco espelho_*'
  \quit
\endif
create schema if not exists bench;
create or replace function bench.prep() returns void language plpgsql as $$
begin
  drop table if exists bench.motos; drop table if exists bench.emps;
  create table bench.motos as select row_number() over (order by user_id) i, user_id, right(user_id::text,12)::int n
    from public.perfis where recebe and disponivel and status='aprovado';
  create table bench.emps as select row_number() over (order by user_id) i, user_id from public.perfis where tipo='contratante';
end $$;
-- {m} = uuid de motoboy disponível, {tok} = token do aparelho dele, {e} = uuid de empresa, {s} = id de frete com chat, {v} = rastreio_ver em andamento
create or replace function bench.t(p_nome text, p_user text, p_sql text, p_n int default 30)
returns table(nome text, n int, med_ms numeric, p95_ms numeric, media_ms numeric) language plpgsql as $$
declare k int; t0 timestamptz; ts numeric[] := '{}'; u text; q text; m record; e uuid; s uuid; v text; tk text; tm text;
  nm int := (select count(*) from bench.motos); ne int := (select count(*) from bench.emps);
begin
  for k in 1..p_n loop
    select * into m from bench.motos where bench.motos.i = ((k-1) % nm) + 1;
    select user_id into e from bench.emps where bench.emps.i = ((k-1) % ne) + 1;
    select servico_id into s from public.mensagens order by id offset ((k * 7919) % greatest(1,(select count(*)::int from public.mensagens)))/1 limit 1;
    select rastreio_ver into v from public.servicos where status='em_andamento' and rastreio_ver is not null order by id offset (k % greatest(1,(select count(*)::int from public.servicos where status='em_andamento'))) limit 1;
    select tt.token_moto into tm from public.servico_tokens tt join public.servicos x on x.id=tt.servico_id where x.status='em_andamento' order by tt.servico_id offset (k % greatest(1,(select count(*)::int from public.servicos where status='em_andamento'))) limit 1;
    tk := encode(sha256(convert_to('tok'||m.n,'UTF8')),'hex');
    u := replace(replace(replace(p_user, '{m}', m.user_id::text), '{e}', e::text), '{i}', k::text);
    q := replace(replace(replace(replace(replace(replace(p_sql, '{m}', m.user_id::text), '{e}', e::text), '{tok}', tk), '{s}', coalesce(s::text,'')), '{v}', coalesce(v,'')), '{t}', coalesce(tm,''));
    perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u, true);
    t0 := clock_timestamp();
    begin
      execute q;
    exception when others then
      if k = 1 then raise notice '% erro: %', p_nome, sqlerrm; end if;
    end;
    ts := ts || (extract(epoch from clock_timestamp() - t0) * 1000)::numeric;
  end loop;
  return query select p_nome, p_n,
    round((select percentile_cont(0.5) within group (order by x) from unnest(ts) x)::numeric, 2),
    round((select percentile_cont(0.95) within group (order by x) from unnest(ts) x)::numeric, 2),
    round((select avg(x) from unnest(ts) x)::numeric, 2);
end $$;
set jit=off;
\pset footer off
select bench.prep();
select * from bench.t('disp_ping', '', $q$select public.disp_ping('{tok}', -23.55, -46.63)$q$, :N)
union all select * from bench.t('servicos_proximos', '{m}', $q$select count(*) from public.servicos_proximos(-23.55, -46.63)$q$, :N)
union all select * from bench.t('minha_posicao', '{m}', $q$select public.minha_posicao(-23.551, -46.631)$q$, :N)
union all select * from bench.t('avisos_novos', '{m}', $q$select public.avisos_novos(1)$q$, :N)
union all select * from bench.t('avisos_novos_ini', '{m}', $q$select public.avisos_novos(-1)$q$, :N)
union all select * from bench.t('avisos_ping', '', $q$select public.avisos_ping('{tok}', 1)$q$, :N)
union all select * from bench.t('meus_trabalhos', '{m}', $q$select count(*) from public.meus_trabalhos()$q$, :N)
union all select * from bench.t('estou_aqui', '{m}', $q$select public.estou_aqui()$q$, :N)
union all select * from bench.t('comunicados_abertos', '{m}', $q$select public.comunicados_abertos()$q$, :N)
union all select * from bench.t('meus_servicos_empresa', '{e}', $q$select count(*) from public.servicos where criado_por = '{e}' and excluido_em is null$q$, :N)
union all select * from bench.t('meu_bloqueio_pagamento', '{e}', $q$select public.meu_bloqueio_pagamento()$q$, :N)
union all select * from bench.t('chat_listar', '00000000-0000-0000-0000-00000000a000', $q$select count(*) from public.chat_listar('{s}', 0)$q$, :N)
union all select * from bench.t('rastreio_ver', '', $q$select public.rastreio_ver('{v}')$q$, :N)
union all select * from bench.t('servico_previsao_publica', '', $q$select public.servico_previsao_publica('{v}')$q$, :N)
union all select * from bench.t('rastreio_posicao', '', $q$select public.rastreio_posicao('{t}', -23.55 + random()/100, -46.63)$q$, :N)
union all select * from bench.t('adm_motoboys', '00000000-0000-0000-0000-00000000a000', $q$select count(*) from public.adm_motoboys()$q$, :N)
union all select * from bench.t('comunicados_adm', '00000000-0000-0000-0000-00000000a000', $q$select public.comunicados_adm()$q$, :N)
union all select * from bench.t('adm_servicos_7d', '00000000-0000-0000-0000-00000000a000', $q$select count(*) from public.adm_servicos(7)$q$, :N)
union all select * from bench.t('adm_painel_30d', '00000000-0000-0000-0000-00000000d000', $q$select public.adm_painel(current_date-30, current_date)$q$, :N)
union all select * from bench.t('adm_ranking_30d', '00000000-0000-0000-0000-00000000a000', $q$select count(*) from public.adm_ranking(current_date-30, current_date)$q$, :N);
