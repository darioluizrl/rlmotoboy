-- testes/banco-escala.sql — confere a 92-banco.sql no banco ESPELHO (nunca na produção).
-- Uso: psql -h /tmp -p 5434 -U postgres -d espelho_X -f banco-escala.sql   → termina com ERRO se algo falhar.
-- Num banco novo (novo.sh) SEM a 92: FALHA (saude, permissões, raio_todos_km, menos gravação...).
-- COM a 92: tudo OK. Não precisa de dados: semeia os seus (inventados) dentro de begin/rollback.
-- O que confere:
--  A) estrutura e permissões: saude() pública e sem dado pessoal; internas novas sem execute para
--     anon/authenticated; as funções antigas com as MESMAS permissões; saldos/_execucoes fechadas; índices;
--     limpeza desligada.
--  B) IGUALDADE com as versões de antes (copiadas abaixo no esquema teste_banco_escala_antigo, lidas do
--     espelho = produção de 26/12 + 84..87): servicos_proximos (mesma lista, mesma ordem, todas as colunas),
--     disp_ping, mensagens de erro, servico_candidatar (mesmo resultado/erro para vários pares), saldo,
--     rastreio_posicao. raio_todos_km ausente = igual a hoje; enorme = igual a hoje; 30 km = some o que
--     está longe.
--  C) menos gravação: posição parada não regrava, presença a cada 90 s numa tabela só, token a cada 5 min,
--     trilha no máximo 1 ponto a cada 5 s e sem a via duplicada, bloqueios 1×/min no geral.
\set ON_ERROR_STOP 1
select current_database() like 'espelho%' as ok \gset
\if :ok
\else
  \echo 'recusado: só roda em banco espelho_*'
  \quit
\endif
set client_min_messages = notice;
begin;
set local jit = off;
create function pg_temp.ok(nome text, passou boolean, info text default '') returns void language plpgsql as $$
begin
  if coalesce(passou, false) then raise notice 'OK     %', nome;
  else raise notice 'FALHA  % %', nome, coalesce(info, '');
       perform set_config('teste.falhas', coalesce(nullif(current_setting('teste.falhas', true), ''), '') || ' | ' || nome, false);
  end if;
end $$;
-- executa e desfaz (subtransação): devolve 'RES:<resultado>' ou a mensagem de erro
create function pg_temp.tenta(q text) returns text language plpgsql as $$
declare r text;
begin
  begin execute q into r; raise exception 'RES:%', r;
  exception when others then return sqlerrm; end;
end $$;
create function pg_temp.como(u uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), false);
  perform set_config('request.jwt.claims', case when u is null then '{"role":"anon"}' else json_build_object('sub', u, 'role', 'authenticated')::text end, false);
end $$;
create function pg_temp.lista(p_esquema text, la float8, lo float8) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('select coalesce(jsonb_agg(to_jsonb(t) order by o), ''[]'') from %I.servicos_proximos($1, $2) with ordinality t(id, numero, retirada, paradas, km, minutos, veiculo, valor, agendado_para, obs, criado_em, distancia_km, candidatos, max_candidatos, eu_candidato, valor_inicial, aumentado_em, forma_pag, quem_envia, extra_frete, viagem, prazo_ate, o)', p_esquema)
    into r using la, lo;
  return r;
exception when others then return to_jsonb('ERRO: ' || sqlerrm);
end $$;
create function pg_temp.disp(p_esquema text, tok text, la float8, lo float8) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('select %I.disp_ping($1, $2, $3)', p_esquema) into r using tok, la, lo;
  return r || jsonb_build_object('servicos', coalesce((select jsonb_agg(e order by e->>'id') from jsonb_array_elements(r->'servicos') e), '[]'::jsonb));
exception when others then return to_jsonb('ERRO: ' || sqlerrm);
end $$;
create table pg_temp.ids (tipo text, n int, uid uuid, token text, primary key (tipo, n));

-- ======================= A) estrutura e permissões =======================
do $t$
declare f text; r jsonb;
begin
  perform pg_temp.ok('saude() existe', to_regprocedure('public.saude()') is not null);
  if to_regprocedure('public.saude()') is not null then
    perform pg_temp.ok('saude() executável por anon', has_function_privilege('anon', 'public.saude()', 'execute'));
    execute 'select public.saude()' into r;
    perform pg_temp.ok('saude() = ok + agora + migracao 92, sem mais nada', (r->>'ok')::boolean and r ? 'agora' and (r->>'migracao') = '92'
                       and (select array_agg(k order by k) from jsonb_object_keys(r) k) = array['agora','migracao','ok'], r::text);
  end if;
  foreach f in array array['public._proximos_lista(uuid,public.perfis,double precision,double precision)', 'public._pos_gravar(uuid,double precision,double precision)',
                           'public._saldo_conferir()', 'public._limpeza_agendar()', 'public._limpeza_agendada()', 'public._tg_creditos_saldo()', 'public._num(text)',
                           'public._saldo(uuid)', 'public._trilha_add(uuid,double precision,double precision)', 'public._loc_trilha()',
                           'public._encaixe_ok(uuid,public.servicos,double precision,double precision)', 'public._limpeza_dados(boolean,integer,integer,integer)'] loop
    perform pg_temp.ok('interna sem execute p/ anon e authenticated: ' || f,
      to_regprocedure(f) is not null and not has_function_privilege('anon', f, 'execute') and not has_function_privilege('authenticated', f, 'execute'));
  end loop;
  foreach f in array array['public.disp_ping(text,double precision,double precision)', 'public.rastreio_posicao(text,double precision,double precision,double precision)'] loop
    perform pg_temp.ok('continua público (anon e authenticated): ' || f, has_function_privilege('anon', f, 'execute') and has_function_privilege('authenticated', f, 'execute'));
  end loop;
  foreach f in array array['public.estou_aqui()', 'public.expirar_bloqueios()', 'public.meu_saldo()', 'public.minha_posicao(double precision,double precision)',
                           'public.servico_candidatar(uuid)', 'public.servicos_proximos(double precision,double precision)'] loop
    perform pg_temp.ok('só authenticated (anon não): ' || f, has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'));
  end loop;
  perform pg_temp.ok('tabela saldos existe e fechada para anon/authenticated', case when to_regclass('public.saldos') is null then false else
     not has_table_privilege('anon', to_regclass('public.saldos'), 'select') and not has_table_privilege('authenticated', to_regclass('public.saldos'), 'select')
     and (select relrowsecurity from pg_class where oid = to_regclass('public.saldos')) end);
  perform pg_temp.ok('tabela _execucoes existe e fechada', case when to_regclass('public._execucoes') is null then false else
     not has_table_privilege('anon', to_regclass('public._execucoes'), 'select') and not has_table_privilege('authenticated', to_regclass('public._execucoes'), 'select') end);
  perform pg_temp.ok('índices novos', (select count(*) from pg_indexes where schemaname = 'public'
     and indexname in ('servicos_abertos_geo_idx','candidaturas_ativas_idx','perfis_bloqueado_ate_idx')) = 3);
  perform pg_temp.ok('limpeza: chave existe e DESLIGADA', (select (valor->>'ligada')::boolean = false and (valor->>'avisos_dias')::int = 60
     and (valor->>'trilha_dias')::int = 90 and (valor->>'tokens_dias')::int = 30 from public.config_sistema where chave = 'limpeza'));
  if to_regprocedure('public._limpeza_agendada()') is not null then
    execute 'select public._limpeza_agendada()' into r;
    perform pg_temp.ok('limpeza desligada não apaga nada', (r->>'executou')::boolean = false, r::text);
    perform pg_temp.ok('limpeza não agendada (sem pg_cron ou chave desligada)',
      not exists (select 1 from pg_extension where extname = 'pg_cron')
      or not exists (select 1 from pg_namespace where nspname = 'cron'));
  end if;
  perform pg_temp.ok('distribuicao sem raio_todos_km (padrão = comportamento de hoje)',
    not ((select valor from public.config_sistema where chave = 'distribuicao') ? 'raio_todos_km'));
end $t$;

-- ======================= cópias das versões ANTES da 92 =======================
create schema teste_banco_escala_antigo;
CREATE OR REPLACE FUNCTION teste_banco_escala_antigo._saldo(p_user uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(sum(creditos), 0) from public.creditos_mov where user_id = p_user;
$function$;

CREATE OR REPLACE FUNCTION teste_banco_escala_antigo.disp_ping(p_token text, p_lat double precision, p_lon double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid; me public.perfis; lst jsonb;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then return jsonb_build_object('ok', false, 'motivo', 'token'); end if;
  select user_id into uid from public.disp_tokens
   where token_hash = encode(sha256(convert_to(p_token,'UTF8')),'hex') and criado_em > now() - interval '7 days';
  if uid is null then return jsonb_build_object('ok', false, 'motivo', 'token'); end if;
  update public.disp_tokens set usado_em = now() where user_id = uid;
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  me := public._perfil_ativo();
  if me.user_id is null or not coalesce(me.recebe,false) or not coalesce(me.disponivel,false) then
    return jsonb_build_object('ok', false, 'motivo', 'indisponivel');
  end if;
  perform teste_banco_escala_antigo.minha_posicao(p_lat, p_lon);
  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero, 'valor', s.valor, 'km', s.km,
             'dist', s.distancia_km, 'veiculo', s.veiculo, 'agendado', s.agendado_para, 'eu', s.eu_candidato) order by s.distancia_km), '[]'::jsonb)
      into lst from teste_banco_escala_antigo.servicos_proximos(p_lat, p_lon) s;
  exception when others then lst := '[]'::jsonb; end;
  return jsonb_build_object('ok', true, 'servicos', lst,
    'meus', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero)) from public.servicos s
                      where s.pego_por = uid and s.status = 'aceito' and s.atualizado_em > now() - interval '2 hours'), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION teste_banco_escala_antigo.minha_posicao(p_lat double precision, p_lon double precision)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); uid uuid := auth.uid();
begin
  if me.user_id is null or not coalesce(me.recebe, false) or not coalesce(me.disponivel, false) then return false; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then return false; end if;
  insert into public.localizacoes (user_id, lat, lon, atualizado_em) values (uid, p_lat, p_lon, now())
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, atualizado_em = now()
    where public.localizacoes.atualizado_em < now() - interval '4 seconds';
  return true;
end $function$;

CREATE OR REPLACE FUNCTION teste_banco_escala_antigo.rastreio_posicao(p_moto text, p_lat double precision, p_lon double precision, p_prec double precision DEFAULT NULL::double precision)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.rastreios;
begin
  select * into r from public.rastreios where token_moto = p_moto for update;
  if r.token_moto is null then raise exception 'Link inválido'; end if;
  if r.status = 'finalizado' then return 'finalizado'; end if;
  if r.iniciado_em is not null and r.iniciado_em < now() - interval '24 hours' then return 'expirado'; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Posição inválida'; end if;
  if r.atualizado_em is not null and r.atualizado_em > now() - interval '8 seconds' then return 'ok'; end if;
  update public.rastreios set lat = p_lat, lon = p_lon, precisao = p_prec, atualizado_em = now(),
    status = 'em_rota', iniciado_em = coalesce(iniciado_em, now())
  where token_moto = p_moto;
  perform public._trilha_add((select servico_id from public.servico_tokens where token_moto = p_moto), p_lat, p_lon);
  return 'ok';
end $function$;

CREATE OR REPLACE FUNCTION teste_banco_escala_antigo.servico_candidatar(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); s public.servicos; cfg jsonb; maxc int; n int; loc public.localizacoes; dist numeric;
        r0 numeric; rmax numeric; amp int; todos int;
begin
  if public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.status <> 'aberto' then raise exception 'Este serviço não está mais aberto'; end if;
  if s.criado_por = auth.uid() then raise exception 'Você não pode pegar o próprio serviço'; end if;
  if not (s.veiculo = 'moto' and me.veiculo = 'moto'
          or s.veiculo = 'carro' and me.veiculo in ('carro','utilitario')
          or s.veiculo = 'utilitario' and me.veiculo in ('utilitario','caminhao')
          or s.veiculo = 'caminhao' and me.veiculo = 'caminhao') then
    raise exception 'Este serviço é para outro tipo de veículo'; end if;
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  maxc := coalesce((cfg->>'max_candidatos')::int, 3);
  r0 := public._raio_v(cfg, s.veiculo, 'raio_inicial_km', coalesce((cfg->>'raio_inicial_km')::numeric, 3));
  rmax := public._raio_v(cfg, s.veiculo, 'raio_maximo_km', coalesce((cfg->>'raio_maximo_km')::numeric, 10));
  amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5);
  todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
  select * into loc from public.localizacoes where user_id = auth.uid();
  if loc.user_id is null or loc.atualizado_em < now() - interval '10 minutes' then raise exception 'Libere sua localização para se candidatar'; end if;
  perform pg_advisory_xact_lock(hashtextextended('sp-prestador:' || auth.uid()::text, 0));   -- fila com servico_escolher
  if not public._encaixe_ok(auth.uid(), s, loc.lat, loc.lon) then raise exception 'Você está com um serviço em andamento. Só dá para pegar outro se os dois aceitarem encaixe e forem no mesmo sentido.'; end if;
  dist := round(public._dist_km(loc.lat, loc.lon, (s.retirada->>'la')::double precision, (s.retirada->>'lo')::double precision)::numeric, 1);
  -- mesma regra da lista: raio inicial, depois de "amp" min o raio máximo, depois de "todos" min qualquer distância; agendado: todos
  if s.agendado_para is null and not (dist <= r0
        or (s.criado_em <= now() - make_interval(mins => amp) and dist <= rmax)
        or s.criado_em <= now() - make_interval(mins => todos)) then
    raise exception 'Você está longe demais da retirada'; end if;
  if exists (select 1 from public.candidaturas where servico_id = p_id and prestador_id = auth.uid() and status = 'ativa') then return 'ja'; end if;
  select count(*) into n from public.candidaturas where servico_id = p_id and status = 'ativa';
  if n >= maxc then raise exception 'Este serviço já tem % candidatos', maxc; end if;
  insert into public.candidaturas (servico_id, prestador_id, distancia_km) values (p_id, auth.uid(), dist)
  on conflict (servico_id, prestador_id) do update set status = 'ativa', distancia_km = excluded.distancia_km, criado_em = now();
  if s.agendado_para is not null then
    update public.servicos set status = 'aceito', pego_por = auth.uid(), atualizado_em = now() where id = p_id;
    update public.candidaturas set status = case when prestador_id = auth.uid() then 'escolhida' else 'recusada' end
    where servico_id = p_id and status = 'ativa';
    perform public._rastreio_preparar(p_id);   -- igual ao escolhido: rastreio desde o aceito (76)
    insert into public.mensagens (servico_id, autor, texto)
    values (p_id, auth.uid(), 'Aceitei o serviço agendado. Combine os detalhes da retirada por aqui.');
    return 'aceito';
  end if;
  return 'ok';
end $function$;

CREATE OR REPLACE FUNCTION teste_banco_escala_antigo.servicos_proximos(p_lat double precision, p_lon double precision)
 RETURNS TABLE(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text, valor numeric, agendado_para timestamp with time zone, obs text, criado_em timestamp with time zone, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean, valor_inicial numeric, aumentado_em timestamp with time zone, forma_pag text, quem_envia text, extra_frete numeric, viagem boolean, prazo_ate timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); cfg jsonb; r0 numeric; rmax numeric; amp int; todos int; maxc int;
        uid uuid := auth.uid(); v_ok text[]; t_amp timestamptz; t_todos timestamptz; cl double precision := cos(radians(p_lat)); v_busy boolean;
begin
  if public._baixas_pendentes(uid) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Localização inválida'; end if;
  insert into public.localizacoes (user_id, lat, lon, atualizado_em) values (uid, p_lat, p_lon, now())
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, atualizado_em = now()
  where public.localizacoes.atualizado_em < now() - interval '4 seconds';
  v_busy := exists (select 1 from public.servicos x where x.pego_por = uid and x.status in ('aceito','em_andamento'));
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  r0 := coalesce((cfg->>'raio_inicial_km')::numeric, 3); rmax := coalesce((cfg->>'raio_maximo_km')::numeric, 10);
  amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5); todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
  maxc := coalesce((cfg->>'max_candidatos')::int, 3);
  t_amp := now() - make_interval(mins => amp); t_todos := now() - make_interval(mins => todos);
  v_ok := array(select v from unnest(array['moto','carro','utilitario','caminhao']) v
                where public._quer_veic(me, v)
                  and case v when 'moto' then me.veiculo = 'moto'
                             when 'carro' then me.veiculo in ('carro','utilitario')
                             when 'utilitario' then me.veiculo in ('utilitario','caminhao')
                             else me.veiculo = 'caminhao' end);
  return query
    select q.id, q.numero, q.retirada, q.paradas, q.km, q.minutos, q.veiculo, q.valor, q.agendado_para, q.obs, q.criado_em,
           round(q.d::numeric, 1), q.ncand, maxc, q.eu, q.valor_inicial, q.aumentado_em, q.forma_pag,
           (select coalesce(nullif(pe.marca_nome,''), pe.nome) from public.perfis pe where pe.user_id = q.criado_por),
           q.extra_frete, q.viagem, q.prazo_ate
    from (
      select s.*, dd.d,
             (select count(*)::int from public.candidaturas c where c.servico_id = s.id and c.status = 'ativa') as ncand,
             exists (select 1 from public.candidaturas c where c.servico_id = s.id and c.prestador_id = uid and c.status = 'ativa') as eu
      from public.servicos s
      cross join lateral (select 12742 * asin(sqrt(
               power(sin(radians((s.retirada->>'la')::double precision - p_lat) / 2), 2)
             + cl * cos(radians((s.retirada->>'la')::double precision))
               * power(sin(radians((s.retirada->>'lo')::double precision - p_lon) / 2), 2))) as d) dd
      where s.status = 'aberto' and s.criado_por <> uid and s.veiculo = any(v_ok)
        and (s.agendado_para is null or s.agendado_para > now() - interval '30 minutes')
        and (case when v_busy then public._encaixe_ok(uid, s, p_lat, p_lon) else true end)
        and (case when s.agendado_para is not null then true  -- agendado: todos da categoria
             else (dd.d <= public._raio_v(cfg, s.veiculo, 'raio_inicial_km', r0) or (s.criado_em <= t_amp and dd.d <= public._raio_v(cfg, s.veiculo, 'raio_maximo_km', rmax)) or s.criado_em <= t_todos) end)
    ) q
    where q.eu or q.ncand < maxc
    order by q.eu desc, (q.aumentado_em > now() - interval '10 minutes') desc nulls last, round(q.d::numeric, 1) asc, q.criado_em asc
    limit 50;
end $function$;

-- ======================= dados inventados (só dentro desta transação) =======================
select setseed(0.92);
insert into pg_temp.ids select 'moto', g, ('e5000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, md5('e5m'||g) || md5('e5mm'||g) from generate_series(1, 40) g;
insert into pg_temp.ids select 'loja', g, ('e5100000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, null from generate_series(1, 10) g;
insert into pg_temp.ids select 'equipe', 1, 'e5200000-0000-0000-0000-000000000001'::uuid, null;
set session_replication_role = replica;
insert into auth.users (id, email, email_confirmed_at, created_at, updated_at) select uid, tipo||n||'@teste-92.invalid', now(), now(), now() from pg_temp.ids;
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, status, criado_em, atualizado_em,
                           envia, recebe, disponivel, disponivel_em, aprovado_em, pix_tipo, pix_chave, pix_nome, pix_banco, visto_em)
  select uid, tipo||n||'@teste-92.invalid', case when tipo = 'moto' then 'prestador' else 'contratante' end, 'pf', 'Teste92 '||tipo||' '||n,
         '92' || lpad((n + case when tipo = 'moto' then 0 else 500 end)::text, 9, '0'), '1192'||lpad(n::text, 7, '0'), 'São Paulo',
         case when tipo = 'moto' then case when n <= 30 then 'moto' when n <= 35 then 'carro' else 'utilitario' end end,
         case when tipo = 'moto' then 'T92'||lpad(n::text, 4, '0') end, 'aprovado', now(), now(),
         tipo <> 'moto', tipo = 'moto', tipo = 'moto', now(), now(), 'aleatoria', 'chave-teste', 'Teste Noventa', 'Banco Teste', now() - interval '10 minutes'
  from pg_temp.ids where tipo in ('moto','loja');
insert into public.membros (user_id, email, papel, ativo, criado_em, nome, telefone, permissoes, visto_em)
  select uid, tipo||n||'@teste-92.invalid', case tipo when 'moto' then 'prestador' when 'loja' then 'contratante' else 'funcionario' end, true, now(),
         'Teste92 '||tipo||' '||n, '1192'||lpad(n::text, 7, '0'), '{}'::jsonb, now() - interval '10 minutes'
  from pg_temp.ids;
insert into public.localizacoes (user_id, lat, lon, atualizado_em)
  select uid, -23.55 + (random()-0.5)*0.4, -46.63 + (random()-0.5)*0.4, now() - interval '1 minute' from pg_temp.ids where tipo = 'moto';
insert into public.disp_tokens (token_hash, user_id, criado_em, usado_em)
  select encode(sha256(convert_to(token,'UTF8')),'hex'), uid, now(), now() - interval '10 minutes' from pg_temp.ids where tipo = 'moto';
-- 240 abertos em SP (criado_em todos diferentes: 0 a ~24 min), 20 no Rio, agendados, encaixe, aumentados, sem coordenada
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, criado_em, atualizado_em, forma_pag, valor_inicial,
                             agendado_para, aumentado_em, aceita_encaixe, obs)
  overriding system value
  select 920000 + g, (select uid from pg_temp.ids where tipo = 'loja' and n = 1 + g % 10),
         case when g = 260 then jsonb_build_object('e', 'Sem coordenada') else
           jsonb_build_object('la', case when g > 240 then -22.90 else -23.55 end + (random()-0.5)*0.5, 'lo', case when g > 240 then -43.20 else -46.63 end + (random()-0.5)*0.5, 'e', 'Rua T92, '||g) end,
         jsonb_build_array(jsonb_build_object('la', -23.55 + (random()-0.5)*0.5, 'lo', -46.63 + (random()-0.5)*0.5, 'e', 'Destino T92, '||g)),
         5 + round((random()*15)::numeric, 1), 30, case when g % 20 = 0 then 'carro' when g % 37 = 0 then 'utilitario' else 'moto' end,
         20 + g % 7, 'aberto', now() - make_interval(secs => g * 5.5 + random()), now(), 'pix', 20,
         case when g % 17 = 0 then now() + interval '3 hours' when g = 238 then now() - interval '40 minutes' end,
         case when g % 23 = 0 then now() - interval '2 minutes' end,
         g % 9 = 0, case when g % 5 = 0 then 'obs '||g end
  from generate_series(1, 260) g;
-- 6 abertos "no caminho" dos ocupados 1–4 (para exercitar o encaixe): retirada entre o centro e o destino deles, destino mais ao norte
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, criado_em, atualizado_em, forma_pag, valor_inicial, aceita_encaixe)
  overriding system value
  select 920260 + g, (select uid from pg_temp.ids where tipo = 'loja' and n = 1 + g % 10),
         jsonb_build_object('la', -23.545 + g*0.004, 'lo', -46.628 + g*0.003, 'e', 'No caminho '||g),
         jsonb_build_array(jsonb_build_object('la', -23.44 + g*0.002, 'lo', -46.58, 'e', 'Mais ao norte '||g)),
         6, 30, 'moto', 25, 'aberto', now() - make_interval(secs => 30 + g * 7.3), now(), 'pix', 25, true
  from generate_series(1, 6) g;
-- 8 motoboys ocupados: 1–4 com frete que aceita encaixe, 5–8 sem
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em, iniciado_em, forma_pag, valor_inicial, aceita_encaixe)
  overriding system value
  select 921000 + g, (select uid from pg_temp.ids where tipo = 'loja' and n = 1 + g % 10),
         jsonb_build_object('la', -23.55 + g*0.005, 'lo', -46.63 + g*0.004, 'e', 'Ret andamento '||g, 'feito_em', now()),
         jsonb_build_array(jsonb_build_object('la', -23.50 + g*0.005, 'lo', -46.60, 'e', 'Fim '||g)),
         8, 30, 'moto', 30, 'em_andamento', (select uid from pg_temp.ids where tipo = 'moto' and n = g), now() - interval '20 minutes', now(), now() - interval '15 minutes', 'pix', 30, g <= 4
  from generate_series(1, 8) g;
-- candidaturas: fretes 1..15 cheios (3), 16..60 com 1; motoboy n é candidato do frete 3n (para "eu" aparecer, inclusive em cheio)
insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
  select s.id, m.uid, 'ativa', 2, now()
  from public.servicos s join pg_temp.ids m on m.tipo = 'moto' and m.n in (20 + s.numero % 7, 28 + s.numero % 5, 34 + s.numero % 3)
  where s.numero between 920001 and 920015
  on conflict do nothing;
insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
  select s.id, m.uid, 'ativa', 2, now() from public.servicos s join pg_temp.ids m on m.tipo = 'moto' and m.n = 1 + s.numero % 40
  where s.numero between 920016 and 920060 on conflict do nothing;
insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
  select s.id, m.uid, 'ativa', 2, now() from pg_temp.ids m join public.servicos s on s.numero = 920000 + 3 * m.n
  where m.tipo = 'moto' and m.n between 9 and 20 on conflict do nothing;
-- rastreios dos fretes em andamento
insert into public.rastreios (token_moto, token_ver, titulo, status, lat, lon, atualizado_em, iniciado_em, criado_em, origem, destinos, km)
  select md5('e5t'||g), md5('e5v'||g), 'Frete T92 '||g, 'em_rota', -23.55, -46.63, now() - interval '30 seconds', now() - interval '15 minutes', now(), '{}'::jsonb, '[]'::jsonb, 8
  from generate_series(1, 8) g;
insert into public.servico_tokens (servico_id, token_moto) select s.id, md5('e5t'||(s.numero - 921000)) from public.servicos s where s.numero between 921001 and 921008;
update public.servicos s set rastreio_ver = md5('e5v'||(s.numero - 921000)) where s.numero between 921001 and 921008;
set session_replication_role = origin;
-- créditos (com gatilhos ligados: é o caminho de verdade)
insert into public.creditos_mov (user_id, tipo, creditos, valor, criado_em)
  select i.uid, case when g % 4 = 0 then 'recarga' else 'debito' end, case when g % 4 = 0 then 20 else -1 end, case when g % 4 = 0 then 10 end, now() - make_interval(secs => g)
  from pg_temp.ids i cross join generate_series(1, 30) g where i.tipo in ('moto','loja') and i.n % 3 <> 0;
analyze public.servicos; analyze public.candidaturas;

-- ======================= B) igualdade com as versões de antes =======================
do $t$
declare m record; p record; a jsonb; b jsonb; iguais int := 0; difs int := 0; naovazias int := 0; ocupados_com_lista int := 0; msg text := '';
        da jsonb; db jsonb; di int := 0; dd int := 0;
begin
  for m in select * from pg_temp.ids where tipo = 'moto' order by n loop
    perform pg_temp.como(m.uid);
    for p in select * from (values (1, (select lat from public.localizacoes where user_id = m.uid), (select lon from public.localizacoes where user_id = m.uid)),
                                   (2, -23.55::float8, -46.63::float8), (3, -22.90::float8, -43.20::float8), (4, -23.70::float8, -46.45::float8)) v(k, la, lo) loop
      a := pg_temp.lista('teste_banco_escala_antigo', p.la, p.lo);
      b := pg_temp.lista('public', p.la, p.lo);
      if a = b then iguais := iguais + 1; else difs := difs + 1; if length(msg) < 300 then msg := msg || format(' moto %s pos %s;', m.n, p.k); end if; end if;
      if jsonb_typeof(a) = 'array' and jsonb_array_length(a) > 0 then naovazias := naovazias + 1; if m.n <= 4 then ocupados_com_lista := ocupados_com_lista + 1; end if; end if;
      da := pg_temp.disp('teste_banco_escala_antigo', m.token, p.la, p.lo);
      db := pg_temp.disp('public', m.token, p.la, p.lo);
      if da = db then di := di + 1; else dd := dd + 1; end if;
    end loop;
  end loop;
  raise notice 'servicos_proximos: % listas iguais, % diferentes (% com itens; % de motoboy ocupado com encaixe)', iguais, difs, naovazias, ocupados_com_lista;
  perform pg_temp.ok('servicos_proximos: mesma lista, mesma ordem, todas as colunas (40 motoboys x 4 posições)', difs = 0 and naovazias >= 60 and ocupados_com_lista >= 1, msg);
  perform pg_temp.ok('disp_ping: mesma resposta (40 x 4)', dd = 0 and di = 160, format('%s iguais %s diferentes', di, dd));
end $t$;

-- erros iguais: posição inválida, indisponível, baixa pendente, token ruim, sem perfil
do $t$
declare u uuid := (select uid from pg_temp.ids where tipo = 'moto' and n = 12); tok text := (select token from pg_temp.ids where tipo = 'moto' and n = 12);
        a jsonb; b jsonb; ok boolean := true; msg text := '';
begin
  perform pg_temp.como(u);
  a := pg_temp.lista('teste_banco_escala_antigo', 10, -46.6); b := pg_temp.lista('public', 10, -46.6);
  ok := ok and a = b and a::text like '%Localização inválida%'; msg := msg || a::text;
  a := pg_temp.disp('teste_banco_escala_antigo', tok, 10, -46.6); b := pg_temp.disp('public', tok, 10, -46.6); ok := ok and a = b;
  a := pg_temp.disp('teste_banco_escala_antigo', 'x', -23.5, -46.6); b := pg_temp.disp('public', 'x', -23.5, -46.6); ok := ok and a = b;
  a := pg_temp.disp('teste_banco_escala_antigo', repeat('a', 64), -23.5, -46.6); b := pg_temp.disp('public', repeat('a', 64), -23.5, -46.6); ok := ok and a = b;
  -- baixa pendente: lista dá erro, disp_ping dá lista vazia
  set session_replication_role = replica;
  insert into public.servicos (numero, criado_por, retirada, paradas, km, veiculo, valor, status, pego_por, criado_em, atualizado_em, concluido_em, forma_pag)
    overriding system value values (929999, (select uid from pg_temp.ids where tipo='loja' and n=1), '{"la":-23.5,"lo":-46.6}', '[{"la":-23.5,"lo":-46.6}]', 5, 'moto', 20,
    'concluido', u, now() - interval '3 days', now() - interval '3 days', now() - interval '3 days', 'pix');
  set session_replication_role = origin;
  a := pg_temp.lista('teste_banco_escala_antigo', -23.55, -46.63); b := pg_temp.lista('public', -23.55, -46.63);
  ok := ok and a = b and a::text like '%baixa do pagamento%';
  a := pg_temp.disp('teste_banco_escala_antigo', tok, -23.55, -46.63); b := pg_temp.disp('public', tok, -23.55, -46.63); ok := ok and a = b and a->'servicos' = '[]'::jsonb;
  delete from public.servicos where numero = 929999;
  update public.perfis set disponivel = false where user_id = u;
  a := pg_temp.lista('teste_banco_escala_antigo', -23.55, -46.63); b := pg_temp.lista('public', -23.55, -46.63); ok := ok and a = b and a::text like '%Disponível%';
  a := pg_temp.disp('teste_banco_escala_antigo', tok, -23.55, -46.63); b := pg_temp.disp('public', tok, -23.55, -46.63); ok := ok and a = b and a->>'motivo' = 'indisponivel';
  update public.perfis set disponivel = true where user_id = u;
  perform pg_temp.como((select uid from pg_temp.ids where tipo = 'equipe'));
  a := pg_temp.lista('teste_banco_escala_antigo', -23.55, -46.63); b := pg_temp.lista('public', -23.55, -46.63); ok := ok and a = b and a::text like '%aprovado%';
  perform pg_temp.ok('mesmas mensagens de erro (posição, token, baixa pendente, indisponível, sem cadastro)', ok, msg);
end $t$;

-- servico_candidatar: mesmo resultado/erro (tudo desfeito) para muitos pares motoboy x frete
do $t$
declare m record; s record; a text; b text; iguais int := 0; difs int := 0; tipos text[] := '{}'; msg text := '';
begin
  for m in select * from pg_temp.ids where tipo = 'moto' and (n <= 8 or n % 3 = 0) order by n loop
    perform pg_temp.como(m.uid);
    for s in select id, numero from public.servicos where numero between 920001 and 920266 and (numero % 11 = m.n % 11 or numero <= 920015 or numero % 17 = 0 or numero > 920240) order by (numero <= 920015 or numero > 920240) desc, numero limit 50 loop
      a := pg_temp.tenta(format('select teste_banco_escala_antigo.servico_candidatar(%L)', s.id));
      b := pg_temp.tenta(format('select public.servico_candidatar(%L)', s.id));
      if a = b then iguais := iguais + 1; else difs := difs + 1; if length(msg) < 400 then msg := msg || format(' moto %s frete %s: [%s] x [%s];', m.n, s.numero, a, b); end if; end if;
      if not (left(a, 40) = any(tipos)) then tipos := tipos || left(a, 40); end if;
    end loop;
  end loop;
  raise notice 'servico_candidatar: % iguais, % diferentes; resultados vistos: %', iguais, difs, array_to_string(tipos, ' / ');
  perform pg_temp.ok('servico_candidatar: mesmo resultado em todos os pares (ok, aceito, longe, cheio, outro veículo, encaixe...)', difs = 0 and cardinality(tipos) >= 6, msg);
end $t$;

-- raio_todos_km: enorme = igual a hoje; 30 km = some o que está longe (lista e candidatar)
do $t$
declare m record; a jsonb; b jsonb; difs int := 0; longe int := 0; perto int := 0; rio uuid; ag uuid; r1 text; r2 text;
begin
  -- com raio_todos_km preenchido, frete sem coordenada (distância desconhecida) não entra no "todos": tira ele daqui
  delete from public.servicos where numero = 920260;
  update public.config_sistema set valor = valor || '{"raio_todos_km": 100000}' where chave = 'distribuicao';
  for m in select * from pg_temp.ids where tipo = 'moto' and n % 4 = 1 loop
    perform pg_temp.como(m.uid);
    a := pg_temp.lista('teste_banco_escala_antigo', -23.55, -46.63); b := pg_temp.lista('public', -23.55, -46.63);
    if a <> b then difs := difs + 1; end if;
  end loop;
  perform pg_temp.ok('raio_todos_km enorme = mesma lista de hoje', difs = 0, difs::text);
  update public.config_sistema set valor = valor || '{"raio_todos_km": 30}' where chave = 'distribuicao';
  for m in select * from pg_temp.ids where tipo = 'moto' and n > 8 loop
    perform pg_temp.como(m.uid);
    b := pg_temp.lista('public', -23.55, -46.63);
    longe := longe + (select count(*) from jsonb_array_elements(b) e where (e->>'distancia_km')::numeric > 30 or e->>'distancia_km' is null);
    perto := perto + jsonb_array_length(b);
  end loop;
  perform pg_temp.ok('raio_todos_km 30: nada a mais de 30 km (nem agendado, nem sem coordenada) e a lista não ficou vazia', longe = 0 and perto > 0, format('%s longe, %s itens', longe, perto));
  -- candidatar no Rio a partir de SP: antes deixava (aberto há > 5 min / agendado), com 30 km não
  perform pg_temp.como((select uid from pg_temp.ids where tipo = 'moto' and n = 10));
  select id into rio from public.servicos where numero between 920241 and 920259 and agendado_para is null and criado_em < now() - interval '6 minutes' and veiculo = 'moto' order by numero limit 1;
  r1 := pg_temp.tenta(format('select public.servico_candidatar(%L)', rio));
  update public.config_sistema set valor = valor - 'raio_todos_km' where chave = 'distribuicao';
  r2 := pg_temp.tenta(format('select public.servico_candidatar(%L)', rio));
  perform pg_temp.ok('candidatar longe: com raio_todos_km 30 recusa; sem ele, igual a hoje', r1 like '%longe demais%' and r2 = 'RES:ok', r1 || ' / ' || r2);
end $t$;

-- saldo: tabela = soma do histórico, também depois de inserir/alterar/apagar movimentos
do $t$
declare difs int; u uuid := (select uid from pg_temp.ids where tipo = 'moto' and n = 1); x bigint;
begin
  select count(*) into difs from pg_temp.ids i where public._saldo(i.uid) <> teste_banco_escala_antigo._saldo(i.uid);
  perform pg_temp.ok('_saldo igual à soma do histórico (todos os usuários)', difs = 0, difs::text);
  insert into public.creditos_mov (user_id, tipo, creditos) values (u, 'ajuste', 7.25) returning id into x;
  update public.creditos_mov set creditos = 3.5 where id = x;
  update public.creditos_mov set user_id = (select uid from pg_temp.ids where tipo = 'moto' and n = 2) where id = (select min(id) from public.creditos_mov where user_id = u);
  delete from public.creditos_mov where id = (select max(id) from public.creditos_mov where user_id = u and id <> x);
  select count(*) into difs from pg_temp.ids i where public._saldo(i.uid) <> teste_banco_escala_antigo._saldo(i.uid);
  perform pg_temp.ok('_saldo continua igual depois de inserir, alterar, trocar de dono e apagar movimentos', difs = 0, difs::text);
  if to_regprocedure('public._saldo_conferir()') is not null then
    execute 'select public._saldo_conferir()' into difs;
    perform pg_temp.ok('_saldo_conferir() = 0 divergências', difs = 0, difs::text);
  end if;
  perform pg_temp.como(u);
  perform pg_temp.ok('meu_saldo mostra o mesmo saldo', (public.meu_saldo()->>'saldo')::numeric = teste_banco_escala_antigo._saldo(u));
end $t$;

-- rastreio_posicao: mesmas respostas
do $t$
declare a text; b text; ok boolean := true; msg text := '';
begin
  foreach a in array array['50de84018a2926e183bb61769257fc2f|-23.5|-46.6', 'nao-existe|-23.5|-46.6', 'c6c53ab152f7ec36867004cf43506261|10|-46.6'] loop
    b := a;
    if pg_temp.tenta(format('select teste_banco_escala_antigo.rastreio_posicao(%L, %s, %s, 10)', split_part(a,'|',1), split_part(a,'|',2), split_part(a,'|',3)))
       is distinct from pg_temp.tenta(format('select public.rastreio_posicao(%L, %s, %s, 10)', split_part(a,'|',1), split_part(a,'|',2), split_part(a,'|',3))) then
      ok := false; msg := msg || ' ' || a; end if;
  end loop;
  update public.rastreios set atualizado_em = now() - interval '3 seconds' where token_moto = 'dd7a8ea07cbb15cdccc33921d68564d9';
  update public.rastreios set status = 'finalizado' where token_moto = '73f2857f64b7c16604e82cacb0807938';
  update public.rastreios set iniciado_em = now() - interval '25 hours' where token_moto = 'a7288e9bdc8b0c9442b8b7d5f6fc2c19';
  foreach a in array array['dd7a8ea07cbb15cdccc33921d68564d9', '73f2857f64b7c16604e82cacb0807938', 'a7288e9bdc8b0c9442b8b7d5f6fc2c19'] loop
    if pg_temp.tenta(format('select teste_banco_escala_antigo.rastreio_posicao(%L, -23.5, -46.6, 10)', a)) is distinct from pg_temp.tenta(format('select public.rastreio_posicao(%L, -23.5, -46.6, 10)', a)) then
      ok := false; msg := msg || ' ' || a; end if;
  end loop;
  perform pg_temp.ok('rastreio_posicao: mesmas respostas (ok, link inválido, posição inválida, intervalo de 8 s, finalizado, expirado)', ok, msg);
  b := public.rastreio_posicao('50de84018a2926e183bb61769257fc2f', -23.51, -46.61, 10);
  perform pg_temp.ok('rastreio_posicao grava a posição quando passou o intervalo', b = 'ok' and (select lat = -23.51 and atualizado_em = now() from public.rastreios where token_moto = '50de84018a2926e183bb61769257fc2f'));
end $t$;

-- ======================= C) menos gravação, mesma informação =======================
do $t$
declare u uuid := (select uid from pg_temp.ids where tipo = 'moto' and n = 15); tok text := (select token from pg_temp.ids where tipo = 'moto' and n = 15);
        l public.localizacoes; e uuid := (select uid from pg_temp.ids where tipo = 'equipe'); x timestamptz; sid uuid; pts jsonb; n0 int;
begin
  perform pg_temp.como(u);
  -- posição: parado (mesmo lugar) há 10 s → não regrava; andou 20 m → grava; 31 s parado → grava; 2 s e andou 100 m → não
  update public.localizacoes set lat = -23.5, lon = -46.6, atualizado_em = now() - interval '10 seconds' where user_id = u;
  perform public.minha_posicao(-23.50001, -46.60001);
  select * into l from public.localizacoes where user_id = u;
  perform pg_temp.ok('posição parada há 10 s: não regrava', l.atualizado_em = now() - interval '10 seconds' and l.lat = -23.5);
  perform public.minha_posicao(-23.5002, -46.6);
  select * into l from public.localizacoes where user_id = u;
  perform pg_temp.ok('andou 22 m: grava', l.atualizado_em = now() and l.lat = -23.5002);
  update public.localizacoes set atualizado_em = now() - interval '31 seconds' where user_id = u;
  perform public.minha_posicao(-23.5002, -46.6);
  perform pg_temp.ok('parado há 31 s: grava (o "atualizado há" nunca passa de ~30 s)', (select atualizado_em = now() from public.localizacoes where user_id = u));
  update public.localizacoes set atualizado_em = now() - interval '2 seconds' where user_id = u;
  perform public.minha_posicao(-23.51, -46.6);
  perform pg_temp.ok('menos de 4 s: não grava (igual a hoje)', (select lat = -23.5002 from public.localizacoes where user_id = u));
  -- token do aparelho: usado_em com precisão de 5 min
  update public.disp_tokens set usado_em = now() - interval '2 minutes' where user_id = u;
  perform public.disp_ping(tok, -23.5, -46.6);
  perform pg_temp.ok('disp_ping: usado_em de 2 min atrás não regrava', (select usado_em = now() - interval '2 minutes' from public.disp_tokens where user_id = u));
  update public.disp_tokens set usado_em = now() - interval '6 minutes' where user_id = u;
  perform public.disp_ping(tok, -23.5, -46.6);
  perform pg_temp.ok('disp_ping: usado_em de 6 min atrás regrava', (select usado_em = now() from public.disp_tokens where user_id = u));
  -- presença: 1 tabela, no máximo a cada 90 s
  update public.perfis set visto_em = now() - interval '60 seconds' where user_id = u;
  update public.membros set visto_em = now() - interval '10 minutes' where user_id = u;
  perform public.estou_aqui();
  perform pg_temp.ok('estou_aqui: visto há 60 s não regrava', (select visto_em = now() - interval '60 seconds' from public.perfis where user_id = u));
  update public.perfis set visto_em = now() - interval '100 seconds' where user_id = u;
  perform public.estou_aqui();
  perform pg_temp.ok('estou_aqui: visto há 100 s regrava perfis e não mexe em membros',
    (select visto_em = now() from public.perfis where user_id = u) and (select visto_em = now() - interval '10 minutes' from public.membros where user_id = u));
  perform pg_temp.ok('painel de ocorrências continua vendo "online" (< 3 min)',
    (select greatest(p.visto_em, m.visto_em) > now() - interval '3 minutes' from public.perfis p join public.membros m using (user_id) where p.user_id = u));
  perform pg_temp.como(e);
  perform public.estou_aqui();
  perform pg_temp.ok('estou_aqui: equipe (sem perfil) grava em membros', (select visto_em = now() from public.membros where user_id = e));
  -- trilha: 1º ponto entra; outro ponto no mesmo segundo não (5 s); depois de 6 s entra; a 10 m não entra
  sid := (select id from public.servicos where numero = 921006);
  delete from public.servico_trilha where servico_id = sid;
  perform public._trilha_add(sid, -23.5, -46.6);
  perform public._trilha_add(sid, -23.501, -46.6);
  select pontos into pts from public.servico_trilha where servico_id = sid;
  perform pg_temp.ok('trilha: no máximo 1 ponto a cada 5 s', jsonb_array_length(pts) = 1, pts::text);
  update public.servico_trilha set pontos = jsonb_set(pontos, '{0,2}', to_jsonb(extract(epoch from now())::bigint - 6)) where servico_id = sid;
  perform public._trilha_add(sid, -23.501, -46.6);
  perform pg_temp.ok('trilha: depois de 6 s e 111 m, entra', (select jsonb_array_length(pontos) from public.servico_trilha where servico_id = sid) = 2);
  update public.servico_trilha set pontos = jsonb_set(pontos, '{1,2}', to_jsonb(extract(epoch from now())::bigint - 60)) where servico_id = sid;
  perform public._trilha_add(sid, -23.50109, -46.6);
  perform pg_temp.ok('trilha: a 10 m do último ponto não entra (igual a hoje)', (select jsonb_array_length(pontos) from public.servico_trilha where servico_id = sid) = 2);
  -- via duplicada: com o rastreio pelo link mandando posição (< 30 s), a posição do app não põe ponto na trilha
  perform pg_temp.como((select uid from pg_temp.ids where tipo = 'moto' and n = 6));
  update public.rastreios set atualizado_em = now() - interval '5 seconds' where token_moto = '9e1dd6cb47062165495e35b1bf7cb997';
  update public.servico_trilha set pontos = jsonb_set(pontos, '{1,2}', to_jsonb(extract(epoch from now())::bigint - 60)) where servico_id = sid;
  update public.localizacoes set lat = -23.6, lon = -46.7, atualizado_em = now() - interval '1 minute' where user_id = (select uid from pg_temp.ids where tipo = 'moto' and n = 6);
  select jsonb_array_length(pontos) into n0 from public.servico_trilha where servico_id = sid;
  perform public.minha_posicao(-23.61, -46.7);
  perform pg_temp.ok('trilha: posição do app não duplica o rastreio que está ativo', (select jsonb_array_length(pontos) from public.servico_trilha where servico_id = sid) = n0);
  update public.rastreios set atualizado_em = now() - interval '5 minutes' where token_moto = '9e1dd6cb47062165495e35b1bf7cb997';
  update public.localizacoes set atualizado_em = now() - interval '1 minute' where user_id = (select uid from pg_temp.ids where tipo = 'moto' and n = 6);
  perform public.minha_posicao(-23.62, -46.7);
  perform pg_temp.ok('trilha: com o rastreio parado, a posição do app continua pondo ponto', (select jsonb_array_length(pontos) from public.servico_trilha where servico_id = sid) = n0 + 1);
end $t$;

-- bloqueios: o próprio usuário sempre; a varredura geral no máximo 1× por minuto
do $t$
declare a uuid := (select uid from pg_temp.ids where tipo = 'moto' and n = 30); b uuid := (select uid from pg_temp.ids where tipo = 'moto' and n = 31); r int;
begin
  update public.perfis set status = 'bloqueado', bloqueado_ate = now() - interval '1 minute', bloqueio_motivo = 'teste' where user_id in (a, b);
  update public.membros set ativo = false where user_id in (a, b);
  if to_regclass('public._execucoes') is not null then execute 'update public._execucoes set em = now() - interval ''10 seconds'' where nome = ''expirar_bloqueios'''; end if;
  perform pg_temp.como(a);
  r := public.expirar_bloqueios();
  perform pg_temp.ok('expirar_bloqueios: o próprio usuário sai do bloqueio vencido na hora', (select status = 'aprovado' from public.perfis where user_id = a)
                     and (select ativo from public.membros where user_id = a), r::text);
  perform pg_temp.ok('expirar_bloqueios: varredura geral não roda 2× no mesmo minuto', (select status = 'bloqueado' from public.perfis where user_id = b));
  if to_regclass('public._execucoes') is not null then execute 'update public._execucoes set em = now() - interval ''61 seconds'' where nome = ''expirar_bloqueios'''; end if;
  r := public.expirar_bloqueios();
  perform pg_temp.ok('expirar_bloqueios: passado 1 min, a varredura geral libera os outros', (select status = 'aprovado' from public.perfis where user_id = b)
                     and (select ativo from public.membros where user_id = b) and r = 1, r::text);
end $t$;

do $t$ begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'banco-escala.sql: FALHAS:%', current_setting('teste.falhas');
  end if;
  raise notice 'banco-escala.sql: TODOS OS TESTES PASSARAM';
end $t$;
rollback;
