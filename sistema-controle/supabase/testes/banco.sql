-- testes/banco.sql — confere a 85-desempenho.sql no banco ESPELHO (nunca na produção).
-- 1) as funções reescritas (adm_painel, adm_ranking, adm_servicos, comunicados_adm) devolvem EXATAMENTE
--    o mesmo resultado das versões de antes (copiadas abaixo para o esquema teste_banco_antigo);
-- 2) as políticas perfis_ver / documentos_ver deixam ver as MESMAS linhas que a regra antiga, para vários usuários;
-- 3) os índices novos existem e as políticas usam (select auth.uid()).
-- Precisa de dados: rode antes testes/banco-carga.sql (qualquer escala). Tudo roda dentro de begin/rollback.
-- Uso: psql -h /tmp -p 5433 -U postgres -d espelho_X -f banco.sql   → termina com ERRO se algo falhar.
\set ON_ERROR_STOP 1
select current_database() like 'espelho%' as ok \gset
\if :ok
\else
  \echo 'recusado: só roda em banco espelho_*'
  \quit
\endif
begin;
set local jit = off;
create schema teste_banco_antigo;
-- ===== cópias das versões ANTES da 85 (lidas da produção em 24/12/2026) =====
CREATE OR REPLACE FUNCTION teste_banco_antigo.adm_painel(p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r jsonb;
begin
  if not (public.is_dono() or public.tem_permissao('ver_painel')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  with s as (
    select x.*, extract(epoch from (x.concluido_em - x.iniciado_em))/60 as dur_min,
           extract(epoch from (x.iniciado_em - greatest(x.criado_em, coalesce(x.agendado_para, x.criado_em))))/60 as espera_inicio_min,
           public._prazo_min(x) as prazo
    from public.servicos x
    where (x.criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini,'2000-01-01') and coalesce(p_fim,'2999-12-31')
  )
  select jsonb_build_object(
    'total', count(*),
    'aberto', count(*) filter (where status = 'aberto'),
    'aceito', count(*) filter (where status = 'aceito'),
    'em_andamento', count(*) filter (where status = 'em_andamento'),
    'concluido', count(*) filter (where status = 'concluido'),
    'cancelado', count(*) filter (where status = 'cancelado'),
    'no_prazo', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min <= prazo),
    'atrasado', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min > prazo),
    'sem_tempo', count(*) filter (where status = 'concluido' and dur_min is null),
    'atrasado_agora', count(*) filter (where status = 'em_andamento' and iniciado_em is not null and now() - iniciado_em > make_interval(mins => prazo::int)),
    'tempo_medio_entrega', round(avg(dur_min) filter (where status = 'concluido' and dur_min > 0)),
    'tempo_medio_inicio', round(avg(espera_inicio_min) filter (where iniciado_em is not null and espera_inicio_min >= 0)),
    'km', coalesce(round(sum(km) filter (where status = 'concluido'), 1), 0),
    'valor', coalesce(sum(valor + coalesce(espera_valor,0)) filter (where status = 'concluido'), 0),
    'por_dia', coalesce((select jsonb_agg(d order by d->>'dia') from (
        select jsonb_build_object('dia', (criado_em at time zone 'America/Sao_Paulo')::date, 'soltos', count(*),
               'concluidos', count(*) filter (where status='concluido'), 'cancelados', count(*) filter (where status='cancelado'),
               'atrasados', count(*) filter (where status='concluido' and dur_min > prazo)) d
        from s group by (criado_em at time zone 'America/Sao_Paulo')::date) z), '[]'::jsonb),
    'por_veiculo', coalesce((select jsonb_object_agg(veiculo, n) from (select veiculo, count(*) n from s group by veiculo) v), '{}'::jsonb)
  ) into r from s;
  r := r || jsonb_build_object(
    'parados', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'veiculo',x.veiculo,'km',x.km,'valor',x.valor,
                'min', round(extract(epoch from now() - greatest(x.criado_em, coalesce(x.agendado_para,x.criado_em)))/60),
                'interessados',(select count(*) from public.candidaturas c where c.servico_id = x.id and c.status = 'ativa')) order by x.criado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por
              where x.status = 'aberto' and coalesce(x.agendado_para, x.criado_em) < now() - interval '10 minutes'), '[]'::jsonb),
    'atrasados_agora', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'motoboy',m.nome,'tel_motoboy',m.telefone,
                'min', round(extract(epoch from now() - x.iniciado_em)/60), 'prazo', round(public._prazo_min(x))) order by x.iniciado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por left join public.perfis m on m.user_id = x.pego_por
              where x.status = 'em_andamento' and x.iniciado_em is not null and now() - x.iniciado_em > make_interval(mins => public._prazo_min(x)::int)), '[]'::jsonb));
  return r;
end $function$

;
CREATE OR REPLACE FUNCTION teste_banco_antigo.adm_ranking(p_ini date, p_fim date)
 RETURNS TABLE(papel text, user_id uuid, nome text, telefone text, servicos integer, concluidos integer, cancelados integer, valor numeric, km numeric, ultimo timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
  with s as (
    select * from public.servicos x
    where (x.criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini, '2000-01-01') and coalesce(p_fim, '2999-12-31')
  )
  select 'envia'::text, p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.telefone,
         count(*)::int, (count(*) filter (where s.status = 'concluido'))::int, (count(*) filter (where s.status = 'cancelado'))::int,
         coalesce(sum(s.valor + coalesce(s.espera_valor,0)) filter (where s.status = 'concluido'), 0),
         coalesce(sum(s.km) filter (where s.status <> 'cancelado'), 0), max(s.criado_em)
  from s join public.perfis p on p.user_id = s.criado_por
  group by p.user_id, p.marca_nome, p.nome, p.telefone
  union all
  select 'pega'::text, p.user_id, p.nome, p.telefone,
         count(*)::int, (count(*) filter (where s.status = 'concluido'))::int, (count(*) filter (where s.status = 'cancelado'))::int,
         coalesce(sum(s.valor + coalesce(s.espera_valor,0)) filter (where s.status = 'concluido'), 0),
         coalesce(sum(s.km) filter (where s.status = 'concluido'), 0), max(coalesce(s.concluido_em, s.criado_em))
  from s join public.perfis p on p.user_id = s.pego_por
  group by p.user_id, p.nome, p.telefone;
end $function$

;
CREATE OR REPLACE FUNCTION teste_banco_antigo.adm_servicos(p_dias integer DEFAULT 7)
 RETURNS TABLE(id uuid, numero bigint, status text, retirada jsonb, paradas jsonb, km numeric, veiculo text, valor numeric, agendado_para timestamp with time zone, criado_em timestamp with time zone, quem_enviou text, quem_pegou text, candidatos integer, mensagens integer, espera_min integer, espera_valor numeric, rastreio_ver text, iniciado_em timestamp with time zone, concluido_em timestamp with time zone, pago_em timestamp with time zone, recebido_em timestamp with time zone, pag_comprovante text, nao_recebi_em timestamp with time zone, nao_recebi_obs text, forma_pag text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.id, s.numero, s.status, s.retirada, s.paradas, s.km, s.veiculo, s.valor, s.agendado_para, s.criado_em,
           pe.nome, pp.nome,
           (select count(*)::int from public.candidaturas c where c.servico_id = s.id and c.status in ('ativa','escolhida')),
           (select count(*)::int from public.mensagens m where m.servico_id = s.id),
           s.espera_min, s.espera_valor, s.rastreio_ver, s.iniciado_em, s.concluido_em, s.pago_em, s.recebido_em, s.pag_comprovante,
           s.nao_recebi_em, s.nao_recebi_obs, s.forma_pag
    from public.servicos s left join public.perfis pe on pe.user_id = s.criado_por left join public.perfis pp on pp.user_id = s.pego_por
    where s.criado_em > now() - make_interval(days => greatest(1, least(coalesce(p_dias,7), 90)))
       or (s.status = 'concluido' and s.recebido_em is null)
    order by s.criado_em desc limit 300;
end $function$

;
CREATE OR REPLACE FUNCTION teste_banco_antigo.comunicados_adm()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public._sou_adm() then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(x order by (x->>'id')::bigint) from (
    select jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'status',c.status,'criado_em',c.criado_em,'destino',c.destino,
      'para', case c.destino when 'usuario' then public._nome_de(c.destino_user) when 'envia' then 'Quem envia' when 'recebe' then 'Quem recebe' else 'Todos' end,
      'meu', c.criado_por = auth.uid(), 'por', public._nome_de(c.criado_por),
      'decidido_por', case when c.decidido_por is null then null else public._nome_de(c.decidido_por) end,
      'lidos', (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id), 'total', public._alvo_total(c)) x
    from (select * from public.comunicados order by id desc limit 60) c) t), '[]'::jsonb);
end $function$

;

-- ===== comparação =====
-- casos difíceis (desfeitos no rollback): fretes antigos ainda sem "recebido" (2ª lista do adm_servicos)
-- e fretes criados exatamente na virada do dia em São Paulo (bordas dos períodos do adm_painel/adm_ranking)
update public.servicos set recebido_em = null where status = 'concluido' and random() < 0.03;
with b as (select id, row_number() over (order by id) rn from public.servicos order by id limit 12)
update public.servicos s set criado_em = ((current_date - ((b.rn % 4) * 30)::int)::timestamp at time zone 'America/Sao_Paulo')
                                         + case when b.rn % 3 = 0 then interval '-1 microsecond' when b.rn % 3 = 1 then interval '0' else interval '23:59:59.999999' end
from b where b.id = s.id;
create temp table falhas(t text);
do $t$
declare u record; d record; a jsonb; b jsonb; n int := 0;
  adm uuid := (select user_id from public.membros where papel in ('dono','admin') and ativo order by papel desc limit 1);
begin
  if (select count(*) from public.servicos) = 0 then raise exception 'sem dados: rode testes/banco-carga.sql antes'; end if;
  -- admins/dono testados: todos os dono/admin ativos
  for u in select user_id from public.membros where papel in ('dono','admin') and ativo loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.user_id, 'role','authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u.user_id::text, true);
    for d in select * from (values (current_date-1, current_date), (current_date-7, current_date), (current_date-30, current_date),
                                    (current_date-365, current_date), (null::date, null::date), (current_date-90, current_date-60),
                                    (current_date, current_date-5), ('2026-01-01'::date, '2026-12-31'::date)) v(i, f) loop
      begin a := public.adm_painel(d.i, d.f); exception when others then a := to_jsonb('ERRO: '||sqlerrm); end;
      begin b := teste_banco_antigo.adm_painel(d.i, d.f); exception when others then b := to_jsonb('ERRO: '||sqlerrm); end;
      if a is distinct from b then insert into falhas values ('adm_painel '||coalesce(d.i::text,'null')||'..'||coalesce(d.f::text,'null')||' usuário '||u.user_id); end if;
      begin select jsonb_agg(to_jsonb(r) order by r.papel, r.user_id) into a from public.adm_ranking(d.i, d.f) r; exception when others then a := to_jsonb('ERRO: '||sqlerrm); end;
      begin select jsonb_agg(to_jsonb(r) order by r.papel, r.user_id) into b from teste_banco_antigo.adm_ranking(d.i, d.f) r; exception when others then b := to_jsonb('ERRO: '||sqlerrm); end;
      if a is distinct from b then insert into falhas values ('adm_ranking '||coalesce(d.i::text,'null')||'..'||coalesce(d.f::text,'null')); end if;
      n := n + 2;
    end loop;
    for d in select * from (values (1), (7), (30), (90), (500), (0), (null::int), (-3)) v(dias) loop
      begin select jsonb_agg(to_jsonb(r) order by r.criado_em desc, r.id) into a from public.adm_servicos(d.dias) r; exception when others then a := to_jsonb('ERRO: '||sqlerrm); end;
      begin select jsonb_agg(to_jsonb(r) order by r.criado_em desc, r.id) into b from teste_banco_antigo.adm_servicos(d.dias) r; exception when others then b := to_jsonb('ERRO: '||sqlerrm); end;
      if a is distinct from b then insert into falhas values ('adm_servicos '||coalesce(d.dias::text,'null')); end if;
      n := n + 1;
    end loop;
    a := public.comunicados_adm(); b := teste_banco_antigo.comunicados_adm();
    if a is distinct from b then insert into falhas values ('comunicados_adm'); end if;
  end loop;
  -- quem não é admin: as mesmas recusas
  for u in select user_id from public.membros where papel not in ('dono','admin') order by user_id limit 3 loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.user_id, 'role','authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u.user_id::text, true);
    begin a := public.adm_painel(null, null); exception when others then a := to_jsonb(sqlerrm); end;
    begin b := teste_banco_antigo.adm_painel(null, null); exception when others then b := to_jsonb(sqlerrm); end;
    if a is distinct from b then insert into falhas values ('adm_painel recusa'); end if;
    begin perform * from public.adm_servicos(7); a := '"ok"'; exception when others then a := to_jsonb(sqlerrm); end;
    begin perform * from teste_banco_antigo.adm_servicos(7); b := '"ok"'; exception when others then b := to_jsonb(sqlerrm); end;
    if a is distinct from b then insert into falhas values ('adm_servicos recusa'); end if;
    begin perform * from public.adm_ranking(null, null); a := '"ok"'; exception when others then a := to_jsonb(sqlerrm); end;
    begin perform * from teste_banco_antigo.adm_ranking(null, null); b := '"ok"'; exception when others then b := to_jsonb(sqlerrm); end;
    if a is distinct from b then insert into falhas values ('adm_ranking recusa'); end if;
    if public.comunicados_adm() is distinct from teste_banco_antigo.comunicados_adm() then insert into falhas values ('comunicados_adm recusa'); end if;
  end loop;
  raise notice 'banco.sql: % comparações de painel feitas', n;
end $t$;

-- ===== políticas: mesmas linhas visíveis que a regra antiga =====
-- documentos de teste (desfeitos no rollback)
insert into public.documentos (user_id, tipo, caminho)
select user_id, 'selfie', user_id||'/teste.jpg' from public.perfis order by user_id limit 50;
-- um admin SEM ver_ocorrencias e um COM, para os dois lados da regra
update public.membros set permissoes = permissoes - 'ver_ocorrencias'
 where user_id = (select user_id from public.membros where papel='admin' and ativo order by user_id limit 1);
do $t$
declare u record; vis_p bigint; esp_p bigint; vis_d bigint; esp_d bigint;
begin
  for u in (select user_id from public.membros where papel in ('dono','admin') and ativo)
           union all (select user_id from public.membros where papel in ('prestador','contratante') order by user_id limit 4) loop
    perform set_config('request.jwt.claims', json_build_object('sub', u.user_id, 'role','authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', u.user_id::text, true);
    -- esperado = regra antiga, calculada sem RLS
    select count(*) into esp_p from public.perfis where user_id = auth.uid() or public.is_dono() or (public.is_admin() and public.tem_permissao('ver_ocorrencias'));
    select count(*) into esp_d from public.documentos where user_id = auth.uid() or public.is_dono() or (public.is_admin() and public.tem_permissao('ver_ocorrencias'));
    execute 'set local role authenticated';
    select count(*) into vis_p from public.perfis;
    select count(*) into vis_d from public.documentos;
    execute 'reset role';
    if vis_p <> esp_p then insert into falhas values ('perfis_ver usuário '||u.user_id||': vê '||vis_p||', regra antiga '||esp_p); end if;
    if vis_d <> esp_d then insert into falhas values ('documentos_ver usuário '||u.user_id||': vê '||vis_d||', regra antiga '||esp_d); end if;
  end loop;
end $t$;

-- ===== estrutura esperada depois da 85 =====
insert into falhas
select 'falta índice '||x from unnest(array['servicos_rastreio_ver_idx','servico_tokens_token_moto_idx','servicos_ativos_pego_idx',
  'servicos_ativos_criado_idx','servicos_baixa_pend_pego_idx','servicos_pag_pend_criado_idx','servicos_criado_em_idx','servicos_criado_por_em_idx','servicos_nao_recebido_em_idx']) x
where not exists (select 1 from pg_indexes where schemaname='public' and indexname = x);
insert into falhas
select 'política '||policyname||' ainda reavalia auth.uid() por linha' from pg_policies
where schemaname='public' and policyname in ('perfis_ver','documentos_ver') and position('SELECT auth.uid()' in qual) = 0;
insert into falhas
select '_limpeza_dados executável por '||r from unnest(array['anon','authenticated']) r
where exists (select 1 from pg_proc where proname='_limpeza_dados') and has_function_privilege(r, 'public._limpeza_dados(boolean,int,int,int)', 'execute');

select t as falha from falhas;
do $t$ begin
  if exists (select 1 from falhas) then raise exception 'banco.sql: % falha(s)', (select count(*) from falhas); end if;
  raise notice 'banco.sql: tudo OK';
end $t$;
rollback;
