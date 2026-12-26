-- 92-banco.sql — programador 5 "banco" (escala 10 mil, 26/12/2026)
-- O que faz (G8, G11, G14, G15, G17, G25 de escala-10mil/gargalos.md), SEM mudar o que o usuário vê:
--   1. G8  disp_ping e servicos_proximos mais baratos: latitude/longitude da retirada em colunas próprias
--          (geradas, com índice) e pré-filtro por caixa antes da conta de distância; raios por veículo
--          calculados 1× por chamada (antes eram 2 chamadas de função por frete); candidatos contados
--          numa agregação só; motoboy ocupado cujo frete não aceita encaixe não calcula nada (a lista
--          dele é vazia, como antes); disp_ping não monta as colunas largas que não devolve.
--          NOVO (decisão do Dário): config_sistema.distribuicao.raio_todos_km. Ausente (padrão) = igual
--          a hoje: "depois de N minutos todos veem" e "agendado aparece para todos da categoria" valem
--          para o país inteiro. Preenchido com X = "todos até X km" (lista e candidatar).
--   2. G11 menos gravação: disp_tokens.usado_em no máximo a cada 5 min; localizacoes só regrava se andou
--          mais de 15 m ou passaram 30 s (e nunca antes de 4 s, como hoje); estou_aqui grava 1 tabela só
--          e no máximo a cada 90 s (o painel de ocorrências chama "online" quem foi visto há < 3 min);
--          _trilha_add e rastreio_posicao leem sem trava e só travam/gravam quando vão mesmo gravar;
--          trilha ganha no máximo 1 ponto a cada 5 s (as duas vias — GPS do app e link de rastreio —
--          gravavam pontos quase iguais na mesma trilha; agora o gatilho da posição do app só grava ponto
--          quando o rastreio pelo link está parado há 30 s).
--   3. G14 saldo guardado em public.saldos (1 linha por usuário), mantido por gatilho em creditos_mov,
--          com carga inicial do histórico. _saldo lê 1 linha em vez de somar a história toda.
--      G15 expirar_bloqueios: índice parcial; o do próprio usuário sempre; a varredura geral no máximo
--          1× por minuto no banco inteiro.
--      G25 servico_candidatar confere tudo (inclusive vagas) ANTES de travar o frete: com o frete cheio,
--          a fila de toques em "Pegar" falha na hora, sem esperar a trava. Mesmas mensagens, mesma ordem.
--   4. G17 limpeza semanal pronta e DESLIGADA: config_sistema 'limpeza' (ligada=false) + _limpeza_agendar()
--          que só agenda no pg_cron se a extensão existir E a chave estiver ligada.
--   5. saude(): pública (anon), barata, sem dado pessoal: ok + hora do banco + versão da migração.
-- Reaplicável (rodar 2× não dá erro). Roda depois da 84→87. Funções antigas mantêm as permissões;
-- as novas internas ficam sem execute para anon/authenticated.

set lock_timeout = '10s';   -- se alguma tabela estiver presa por outra transação, falha em 10 s em vez de enfileirar o app

-- ───────────────────────── 0. colunas, índices e tabelas novas ─────────────────────────

-- número de um texto, ou nulo se não for número (para a coluna gerada nunca impedir um insert)
create or replace function public._num(p text)
returns double precision
language sql immutable parallel safe
set search_path to ''
as $$ select case when length(p) <= 40 and p ~ '^\s*[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]{1,2})?\s*$' then p::double precision end $$;
revoke all on function public._num(text) from public, anon, authenticated;

-- latitude/longitude da retirada (o mesmo número que (retirada->>'la')::double precision dava)
alter table public.servicos add column if not exists ret_la double precision generated always as (public._num(retirada->>'la')) stored;
alter table public.servicos add column if not exists ret_lo double precision generated always as (public._num(retirada->>'lo')) stored;
create index if not exists servicos_abertos_geo_idx on public.servicos (ret_la, ret_lo) where status = 'aberto';
-- candidaturas ativas por frete (contagem e "eu já me candidatei" numa leitura só)
create index if not exists candidaturas_ativas_idx on public.candidaturas (servico_id, prestador_id) where status = 'ativa';
-- G15
create index if not exists perfis_bloqueado_ate_idx on public.perfis (bloqueado_ate) where status = 'bloqueado';

-- G14: saldo por usuário
create table if not exists public.saldos (
  user_id uuid primary key references auth.users(id) on delete cascade,
  creditos numeric not null default 0,
  atualizado_em timestamptz not null default now()
);
alter table public.saldos enable row level security;
revoke all on table public.saldos from public, anon, authenticated;
comment on table public.saldos is 'Saldo de créditos por usuário = soma de creditos_mov, mantido pelo gatilho creditos_mov_saldo (92). Conferir: select public._saldo_conferir();';

-- G15: controle "no máximo 1× por minuto"
create table if not exists public._execucoes (nome text primary key, em timestamptz not null default '-infinity');
alter table public._execucoes enable row level security;
revoke all on table public._execucoes from public, anon, authenticated;
insert into public._execucoes (nome) values ('expirar_bloqueios') on conflict do nothing;

-- G17: chave de configuração da limpeza (desligada). A lista de chaves permitidas ganha 'limpeza'
-- sem perder nenhuma que outra migração tenha acrescentado.
do $$
declare d text;
begin
  select pg_get_constraintdef(oid) into d from pg_constraint
   where conrelid = 'public.config_sistema'::regclass and conname = 'config_sistema_chave_check';
  if d is not null and position('''limpeza''' in d) = 0 then
    execute 'alter table public.config_sistema drop constraint config_sistema_chave_check';
    execute 'alter table public.config_sistema add constraint config_sistema_chave_check ' || replace(d, 'ARRAY[', 'ARRAY[''limpeza''::text, ');
  end if;
end $$;
insert into public.config_sistema (chave, valor)
values ('limpeza', '{"ligada": false, "avisos_dias": 60, "trilha_dias": 90, "tokens_dias": 30}'::jsonb)
on conflict (chave) do nothing;

-- ───────────────────────── 1. G8: lista de fretes próximos ─────────────────────────

-- Núcleo da lista (mesma regra de antes), só com as colunas que disp_ping usa + ordem.
-- Quem chama já conferiu o perfil (aprovado, recebe, disponível), baixas pendentes e lat/lon.
create or replace function public._proximos_lista(p_uid uuid, p_me public.perfis, p_lat double precision, p_lon double precision)
returns table(ord integer, id uuid, numero bigint, km numeric, veiculo text, valor numeric, agendado_para timestamptz,
              criado_em timestamptz, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean)
language plpgsql
stable security definer
set search_path to 'public'
as $function$
declare cfg jsonb; r0 numeric; rmax numeric; amp int; todos int; maxc int; rtodos double precision;
        v_ok text[]; t_amp timestamptz; t_todos timestamptz; cl double precision := cos(radians(p_lat)); v_busy boolean;
        i_m double precision; i_c double precision; i_u double precision; i_k double precision;
        x_m double precision; x_c double precision; x_u double precision; x_k double precision;
        rbox double precision := 0; dla double precision; dlo double precision; v_pais boolean;
begin
  v_busy := exists (select 1 from public.servicos x where x.pego_por = p_uid and x.status in ('aceito','em_andamento'));
  -- ocupado com frete que não aceita encaixe: _encaixe_ok dá falso para todos → lista vazia (como antes)
  if v_busy and exists (select 1 from public.servicos x where x.pego_por = p_uid and x.status in ('aceito','em_andamento')
                        and x.aceita_encaixe is not true) then return; end if;
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  r0 := coalesce((cfg->>'raio_inicial_km')::numeric, 3); rmax := coalesce((cfg->>'raio_maximo_km')::numeric, 10);
  amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5); todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
  maxc := coalesce((cfg->>'max_candidatos')::int, 3);
  rtodos := case when public._num(cfg->>'raio_todos_km') > 0 then public._num(cfg->>'raio_todos_km') end;  -- nulo = país
  t_amp := now() - make_interval(mins => amp); t_todos := now() - make_interval(mins => todos);
  v_ok := array(select v from unnest(array['moto','carro','utilitario','caminhao']) v
                where public._quer_veic(p_me, v)
                  and case v when 'moto' then p_me.veiculo = 'moto'
                             when 'carro' then p_me.veiculo in ('carro','utilitario')
                             when 'utilitario' then p_me.veiculo in ('utilitario','caminhao')
                             else p_me.veiculo = 'caminhao' end);
  if cardinality(v_ok) = 0 then return; end if;
  -- raios por veículo, 1× por chamada (antes: _raio_v 2× por frete)
  i_m := public._raio_v(cfg, 'moto', 'raio_inicial_km', r0);       x_m := public._raio_v(cfg, 'moto', 'raio_maximo_km', rmax);
  i_c := public._raio_v(cfg, 'carro', 'raio_inicial_km', r0);      x_c := public._raio_v(cfg, 'carro', 'raio_maximo_km', rmax);
  i_u := public._raio_v(cfg, 'utilitario', 'raio_inicial_km', r0); x_u := public._raio_v(cfg, 'utilitario', 'raio_maximo_km', rmax);
  i_k := public._raio_v(cfg, 'caminhao', 'raio_inicial_km', r0);   x_k := public._raio_v(cfg, 'caminhao', 'raio_maximo_km', rmax);
  -- caixa que contém tudo o que pode passar por raio (inicial, máximo e, se houver, raio_todos_km)
  if 'moto' = any(v_ok) then rbox := greatest(rbox, i_m, x_m); end if;
  if 'carro' = any(v_ok) then rbox := greatest(rbox, i_c, x_c); end if;
  if 'utilitario' = any(v_ok) then rbox := greatest(rbox, i_u, x_u); end if;
  if 'caminhao' = any(v_ok) then rbox := greatest(rbox, i_k, x_k); end if;
  if rtodos is not null then rbox := greatest(rbox, rtodos); end if;
  v_pais := rtodos is null;
  -- 1 grau de latitude ≥ 111,19 km; de longitude ≥ 111,19·cos(lat) km. Folga de 1% + ~55 m.
  dla := rbox / 111.0 * 1.01 + 0.0005;
  if rbox is null or rbox > 500 or abs(p_lat) + dla > 80 then dla := 1000; dlo := 1000;
  else dlo := rbox / (111.0 * cos(radians(abs(p_lat) + dla))) * 1.01 + 0.0005; end if;
  return query
    with cand as (
      select s.id, s.numero, s.km, s.veiculo, s.valor, s.agendado_para, s.criado_em, s.aumentado_em, s.aceita_encaixe, s.ret_la, s.ret_lo
      from public.servicos s
      where s.status = 'aberto' and s.ret_la between p_lat - dla and p_lat + dla and s.ret_lo between p_lon - dlo and p_lon + dlo
        and s.criado_por <> p_uid and s.veiculo = any(v_ok)
      union all   -- "todos veem" sem raio (padrão): os de fora da caixa que já abriram para todos, e os agendados
      select s.id, s.numero, s.km, s.veiculo, s.valor, s.agendado_para, s.criado_em, s.aumentado_em, s.aceita_encaixe, s.ret_la, s.ret_lo
      from public.servicos s
      where v_pais and s.status = 'aberto' and (s.criado_em <= t_todos or s.agendado_para is not null)
        and not coalesce(s.ret_la between p_lat - dla and p_lat + dla and s.ret_lo between p_lon - dlo and p_lon + dlo, false)
        and s.criado_por <> p_uid and s.veiculo = any(v_ok)
    ), q as (
      select c.*, dd.d
      from cand c
      cross join lateral (select 12742 * asin(sqrt(
               power(sin(radians(c.ret_la - p_lat) / 2), 2)
             + cl * cos(radians(c.ret_la))
               * power(sin(radians(c.ret_lo - p_lon) / 2), 2))) as d) dd
      where (c.agendado_para is null or c.agendado_para > now() - interval '30 minutes')
        and (not v_busy or (c.aceita_encaixe is true
                            and public._encaixe_ok(p_uid, (select x from public.servicos x where x.id = c.id), p_lat, p_lon)))
        and (case when c.agendado_para is not null then (v_pais or dd.d <= rtodos)   -- agendado: todos da categoria (até raio_todos_km)
             else (dd.d <= case c.veiculo when 'moto' then i_m when 'carro' then i_c when 'utilitario' then i_u else i_k end
                   or (c.criado_em <= t_amp and dd.d <= case c.veiculo when 'moto' then x_m when 'carro' then x_c when 'utilitario' then x_u else x_k end)
                   or (c.criado_em <= t_todos and (v_pais or dd.d <= rtodos))) end)
    ), r as (
      -- candidatos ativos de todos os fretes abertos numa agregação só (antes: 2 subconsultas por frete)
      select q.*, coalesce(k.n, 0) as ncand, coalesce(k.eu, false) as eu
      from q
      left join (select c.servico_id, count(*)::int as n, bool_or(c.prestador_id = p_uid) as eu
                 from public.candidaturas c where c.status = 'ativa' group by c.servico_id) k on k.servico_id = q.id
    ), top as (
      select r.* from r
      where r.eu or r.ncand < maxc
      order by r.eu desc, (r.aumentado_em > now() - interval '10 minutes') desc nulls last, round(r.d::numeric, 1) asc, r.criado_em asc, r.id
      limit 50
    )
    select (row_number() over (order by t.eu desc, (t.aumentado_em > now() - interval '10 minutes') desc nulls last,
                                        round(t.d::numeric, 1) asc, t.criado_em asc, t.id))::int,
           t.id, t.numero, t.km, t.veiculo, t.valor, t.agendado_para, t.criado_em, round(t.d::numeric, 1), t.ncand, maxc, t.eu
    from top t
    order by 1;
end $function$;
revoke all on function public._proximos_lista(uuid, public.perfis, double precision, double precision) from public, anon, authenticated;

-- G11: grava a posição só quando muda de verdade (andou > 15 m) ou a cada 30 s; nunca antes de 4 s.
-- Lê antes: o "on conflict do update ... where" trava (e grava no WAL) a linha mesmo quando não atualiza.
create or replace function public._pos_gravar(p_uid uuid, p_lat double precision, p_lon double precision)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare l public.localizacoes;
begin
  select * into l from public.localizacoes where user_id = p_uid;
  if l.user_id is not null and not (l.atualizado_em < now() - interval '30 seconds'
       or (l.atualizado_em < now() - interval '4 seconds' and public._dist_km(l.lat, l.lon, p_lat, p_lon) > 0.015)) then
    return;
  end if;
  insert into public.localizacoes (user_id, lat, lon, atualizado_em) values (p_uid, p_lat, p_lon, now())
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, atualizado_em = now()
    where public.localizacoes.atualizado_em < now() - interval '30 seconds'
       or (public.localizacoes.atualizado_em < now() - interval '4 seconds'
           and public._dist_km(public.localizacoes.lat, public.localizacoes.lon, excluded.lat, excluded.lon) > 0.015);
end $function$;
revoke all on function public._pos_gravar(uuid, double precision, double precision) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.servicos_proximos(p_lat double precision, p_lon double precision)
 RETURNS TABLE(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text, valor numeric, agendado_para timestamp with time zone, obs text, criado_em timestamp with time zone, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean, valor_inicial numeric, aumentado_em timestamp with time zone, forma_pag text, quem_envia text, extra_frete numeric, viagem boolean, prazo_ate timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); uid uuid := auth.uid();
begin
  if public._baixas_pendentes(uid) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Localização inválida'; end if;
  perform public._pos_gravar(uid, p_lat, p_lon);
  return query
    select s.id, s.numero, s.retirada, s.paradas, s.km, s.minutos, s.veiculo, s.valor, s.agendado_para, s.obs, s.criado_em,
           l.distancia_km, l.candidatos, l.max_candidatos, l.eu_candidato, s.valor_inicial, s.aumentado_em, s.forma_pag,
           (select coalesce(nullif(pe.marca_nome,''), pe.nome) from public.perfis pe where pe.user_id = s.criado_por),
           s.extra_frete, s.viagem, s.prazo_ate
    from public._proximos_lista(uid, me, p_lat, p_lon) l
    join public.servicos s on s.id = l.id
    order by l.ord;
end $function$;

CREATE OR REPLACE FUNCTION public.minha_posicao(p_lat double precision, p_lon double precision)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); uid uuid := auth.uid();
begin
  if me.user_id is null or not coalesce(me.recebe, false) or not coalesce(me.disponivel, false) then return false; end if;
  if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then return false; end if;
  perform public._pos_gravar(uid, p_lat, p_lon);
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.disp_ping(p_token text, p_lat double precision, p_lon double precision)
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
  -- G11: "último uso" do token com precisão de 5 min (ninguém lê esse campo com mais precisão)
  update public.disp_tokens set usado_em = now() where user_id = uid and (usado_em is null or usado_em < now() - interval '5 minutes');
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  me := public._perfil_ativo();
  if me.user_id is null or not coalesce(me.recebe,false) or not coalesce(me.disponivel,false) then
    return jsonb_build_object('ok', false, 'motivo', 'indisponivel');
  end if;
  -- = minha_posicao (o perfil já foi conferido acima)
  if p_lat is not null and p_lon is not null and p_lat between -34 and 6 and p_lon between -75 and -28 then
    perform public._pos_gravar(uid, p_lat, p_lon);
  end if;
  -- = servicos_proximos: qualquer erro dele (baixa pendente, localização inválida) dava lista vazia
  begin
    if public._baixas_pendentes(uid) > 0 or p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then
      lst := '[]'::jsonb;
    else
      select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'numero', l.numero, 'valor', l.valor, 'km', l.km,
               'dist', l.distancia_km, 'veiculo', l.veiculo, 'agendado', l.agendado_para, 'eu', l.eu_candidato) order by l.distancia_km, l.ord), '[]'::jsonb)
        into lst from public._proximos_lista(uid, me, p_lat, p_lon) l;
    end if;
  exception when others then lst := '[]'::jsonb; end;
  return jsonb_build_object('ok', true, 'servicos', lst,
    'meus', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero)) from public.servicos s
                      where s.pego_por = uid and s.status = 'aceito' and s.atualizado_em > now() - interval '2 hours'), '[]'::jsonb));
end $function$;

-- ───────────────────────── 2. G11: presença, trilha, rastreio ─────────────────────────

-- O painel de ocorrências considera "online" quem tem greatest(perfis.visto_em, membros.visto_em,
-- localizacoes.atualizado_em) há menos de 3 min. O app chama a cada 60 s. Gravando no máximo a cada
-- 90 s, o "visto" fica sempre com menos de ~2,5 min. Só 1 tabela: perfis (quem tem) ou membros (equipe).
CREATE OR REPLACE FUNCTION public.estou_aqui()
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u uuid := auth.uid();
begin
  if u is null then return null; end if;
  update public.perfis set visto_em = now() where user_id = u and (visto_em is null or visto_em < now() - interval '90 seconds');
  if not found and not exists (select 1 from public.perfis where user_id = u) then
    update public.membros set visto_em = now() where user_id = u and (visto_em is null or visto_em < now() - interval '90 seconds');
  end if;
  return now();
end $function$;

-- Trilha: mesma regra (ponto novo só a ≥ 25 m do último, até 600 pontos) + no máximo 1 ponto a cada 5 s.
-- Lê sem trava primeiro: antes, toda posição fazia "select ... for update" (gravação no WAL) mesmo sem ponto novo.
CREATE OR REPLACE FUNCTION public._trilha_add(p_servico uuid, p_lat double precision, p_lon double precision)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare ult jsonb; n int; ep bigint := extract(epoch from now())::bigint;
begin
  if p_servico is null or p_lat is null or p_lon is null then return; end if;
  if p_lat not between -34 and 6 or p_lon not between -75 and -28 then return; end if;
  select pontos into ult from public.servico_trilha where servico_id = p_servico;
  if found then
    n := jsonb_array_length(ult);
    if n > 0 and (coalesce((ult->(n-1)->>2)::bigint, 0) > ep - 5
                  or public._dist_km(p_lat, p_lon, (ult->(n-1)->>0)::float8, (ult->(n-1)->>1)::float8) < 0.025) then return; end if;
  else
    insert into public.servico_trilha (servico_id) values (p_servico) on conflict do nothing;
  end if;
  select pontos into ult from public.servico_trilha where servico_id = p_servico for update;
  n := jsonb_array_length(ult);
  if n > 0 and (coalesce((ult->(n-1)->>2)::bigint, 0) > ep - 5
                or public._dist_km(p_lat, p_lon, (ult->(n-1)->>0)::float8, (ult->(n-1)->>1)::float8) < 0.025) then return; end if;
  ult := ult || jsonb_build_array(jsonb_build_array(round(p_lat::numeric, 5), round(p_lon::numeric, 5), ep));
  if jsonb_array_length(ult) > 600 then
    ult := (select jsonb_agg(e order by i) from jsonb_array_elements(ult) with ordinality t(e, i) where i > jsonb_array_length(ult) - 600);
  end if;
  update public.servico_trilha set pontos = ult where servico_id = p_servico;
end $function$;

-- Gatilho da posição do app: alimenta a trilha só quando o rastreio pelo link NÃO está mandando posição
-- (há menos de 30 s). Antes as duas vias gravavam pontos quase iguais na mesma trilha (G11).
CREATE OR REPLACE FUNCTION public._loc_trilha()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare sid uuid;
begin
  for sid in select s.id from public.servicos s where s.pego_por = new.user_id and s.status in ('aceito','em_andamento')
               and not exists (select 1 from public.servico_tokens k join public.rastreios r on r.token_moto = k.token_moto
                               where k.servico_id = s.id and r.atualizado_em > now() - interval '30 seconds') loop
    perform public._trilha_add(sid, new.lat, new.lon);
  end loop;
  return new;
end $function$;

-- Rastreio pelo link: confere sem trava; só trava (e grava) quando passou o intervalo de 8 s. Mesmas respostas.
CREATE OR REPLACE FUNCTION public.rastreio_posicao(p_moto text, p_lat double precision, p_lon double precision, p_prec double precision DEFAULT NULL::double precision)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.rastreios; passo int;
begin
  for passo in 1..2 loop
    if passo = 1 then select * into r from public.rastreios where token_moto = p_moto;
    else select * into r from public.rastreios where token_moto = p_moto for update; end if;
    if r.token_moto is null then raise exception 'Link inválido'; end if;
    if r.status = 'finalizado' then return 'finalizado'; end if;
    if r.iniciado_em is not null and r.iniciado_em < now() - interval '24 hours' then return 'expirado'; end if;
    if p_lat is null or p_lon is null or p_lat not between -34 and 6 or p_lon not between -75 and -28 then raise exception 'Posição inválida'; end if;
    if r.atualizado_em is not null and r.atualizado_em > now() - interval '8 seconds' then return 'ok'; end if;
  end loop;
  update public.rastreios set lat = p_lat, lon = p_lon, precisao = p_prec, atualizado_em = now(),
    status = 'em_rota', iniciado_em = coalesce(iniciado_em, now())
  where token_moto = p_moto;
  perform public._trilha_add((select servico_id from public.servico_tokens where token_moto = p_moto), p_lat, p_lon);
  return 'ok';
end $function$;

-- ───────────────────────── 3. G14 saldo, G15 bloqueios, G25 candidatar ─────────────────────────

create or replace function public._tg_creditos_saldo()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if tg_op = 'TRUNCATE' then delete from public.saldos; return null; end if;
  if tg_op in ('UPDATE','DELETE') then
    update public.saldos set creditos = creditos - old.creditos, atualizado_em = now() where user_id = old.user_id;
  end if;
  if tg_op in ('INSERT','UPDATE') then
    insert into public.saldos (user_id, creditos) values (new.user_id, new.creditos)
    on conflict (user_id) do update set creditos = public.saldos.creditos + excluded.creditos, atualizado_em = now();
  end if;
  return null;
end $function$;
revoke all on function public._tg_creditos_saldo() from public, anon, authenticated;

-- gatilho + carga inicial no MESMO comando, com creditos_mov travada contra escrita (nenhum movimento
-- entra entre a soma do histórico e o gatilho ligado). Reaplicável: refaz a soma.
do $$
begin
  lock table public.creditos_mov in share row exclusive mode;
  drop trigger if exists creditos_mov_saldo on public.creditos_mov;
  drop trigger if exists creditos_mov_saldo_trunc on public.creditos_mov;
  create trigger creditos_mov_saldo after insert or update of user_id, creditos or delete on public.creditos_mov
    for each row execute function public._tg_creditos_saldo();
  create trigger creditos_mov_saldo_trunc after truncate on public.creditos_mov
    for each statement execute function public._tg_creditos_saldo();
  delete from public.saldos s where not exists (select 1 from public.creditos_mov m where m.user_id = s.user_id);
  insert into public.saldos (user_id, creditos)
    select m.user_id, sum(m.creditos) from public.creditos_mov m group by m.user_id
  on conflict (user_id) do update set creditos = excluded.creditos, atualizado_em = now();
end $$;

CREATE OR REPLACE FUNCTION public._saldo(p_user uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((select s.creditos from public.saldos s where s.user_id = p_user), 0);
$function$;

-- confere a tabela saldos contra a soma do histórico (só dono/serviço): devolve quantos usuários divergem
create or replace function public._saldo_conferir()
returns integer
language sql
stable security definer
set search_path to 'public'
as $function$
  select count(*)::int from (
    select coalesce(m.user_id, s.user_id) u
    from (select user_id, sum(creditos) t from public.creditos_mov group by user_id) m
    full join public.saldos s on s.user_id = m.user_id
    where coalesce(m.t, 0) <> coalesce(s.creditos, 0)) x;
$function$;
revoke all on function public._saldo_conferir() from public, anon, authenticated;

-- G15: o do próprio usuário sempre (1 linha pela chave); a varredura geral no máximo 1× por minuto
CREATE OR REPLACE FUNCTION public.expirar_bloqueios()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n integer := 0; n2 integer := 0; u uuid := auth.uid();
begin
  if u is not null then
    with x as (
      update public.perfis set status = 'aprovado', bloqueio_motivo = null, bloqueado_ate = null, bloqueado_em = null, bloqueado_por = null, atualizado_em = now()
      where user_id = u and status = 'bloqueado' and bloqueado_ate is not null and bloqueado_ate <= now() returning user_id)
    update public.membros m set ativo = true from x where m.user_id = x.user_id and m.papel in ('prestador','contratante') and m.removido_em is null;
    get diagnostics n = row_count;
  end if;
  perform 1 from public._execucoes where nome = 'expirar_bloqueios' and em < now() - interval '1 minute' for update skip locked;
  if found then
    update public._execucoes set em = now() where nome = 'expirar_bloqueios';
    with x as (
      update public.perfis set status = 'aprovado', bloqueio_motivo = null, bloqueado_ate = null, bloqueado_em = null, bloqueado_por = null, atualizado_em = now()
      where status = 'bloqueado' and bloqueado_ate is not null and bloqueado_ate <= now() returning user_id)
    update public.membros m set ativo = true from x where m.user_id = x.user_id and m.papel in ('prestador','contratante') and m.removido_em is null;
    get diagnostics n2 = row_count;
  end if;
  return n + n2;
end $function$;

-- G25: passo 1 confere tudo sem trava (frete cheio falha na hora); passo 2 trava e confere de novo.
-- Mesmas mensagens, na mesma ordem. raio_todos_km (se o Dário preencher) vale aqui igual à lista.
CREATE OR REPLACE FUNCTION public.servico_candidatar(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); s public.servicos; cfg jsonb; maxc int; n int; loc public.localizacoes; dist numeric;
        r0 numeric; rmax numeric; amp int; todos int; rtodos numeric; passo int;
begin
  if public._baixas_pendentes(auth.uid()) > 0 then raise exception 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'; end if;
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if not me.disponivel then raise exception 'Ligue o botão Disponível para receber serviços'; end if;
  for passo in 1..2 loop
    if passo = 1 then select * into s from public.servicos where id = p_id;
    else select * into s from public.servicos where id = p_id for update; end if;
    if s.id is null or s.status <> 'aberto' then raise exception 'Este serviço não está mais aberto'; end if;
    if s.criado_por = auth.uid() then raise exception 'Você não pode pegar o próprio serviço'; end if;
    if not (s.veiculo = 'moto' and me.veiculo = 'moto'
            or s.veiculo = 'carro' and me.veiculo in ('carro','utilitario')
            or s.veiculo = 'utilitario' and me.veiculo in ('utilitario','caminhao')
            or s.veiculo = 'caminhao' and me.veiculo = 'caminhao') then
      raise exception 'Este serviço é para outro tipo de veículo'; end if;
    if passo = 1 then
      select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
      maxc := coalesce((cfg->>'max_candidatos')::int, 3);
      amp := coalesce((cfg->>'minutos_ate_ampliar')::int, 5);
      todos := coalesce((cfg->>'minutos_para_todos')::int, 10);
      rtodos := case when public._num(cfg->>'raio_todos_km') > 0 then public._num(cfg->>'raio_todos_km')::numeric end;
      select * into loc from public.localizacoes where user_id = auth.uid();
    end if;
    r0 := public._raio_v(cfg, s.veiculo, 'raio_inicial_km', coalesce((cfg->>'raio_inicial_km')::numeric, 3));
    rmax := public._raio_v(cfg, s.veiculo, 'raio_maximo_km', coalesce((cfg->>'raio_maximo_km')::numeric, 10));
    if loc.user_id is null or loc.atualizado_em < now() - interval '10 minutes' then raise exception 'Libere sua localização para se candidatar'; end if;
    if passo = 2 then perform pg_advisory_xact_lock(hashtextextended('sp-prestador:' || auth.uid()::text, 0)); end if;   -- fila com servico_escolher
    if not public._encaixe_ok(auth.uid(), s, loc.lat, loc.lon) then raise exception 'Você está com um serviço em andamento. Só dá para pegar outro se os dois aceitarem encaixe e forem no mesmo sentido.'; end if;
    dist := round(public._dist_km(loc.lat, loc.lon, (s.retirada->>'la')::double precision, (s.retirada->>'lo')::double precision)::numeric, 1);
    -- mesma regra da lista: raio inicial, depois de "amp" min o raio máximo, depois de "todos" min qualquer distância
    -- (ou até raio_todos_km, se preenchido); agendado: todos (ou até raio_todos_km)
    if s.agendado_para is null and not (dist <= r0
          or (s.criado_em <= now() - make_interval(mins => amp) and dist <= rmax)
          or (s.criado_em <= now() - make_interval(mins => todos) and (rtodos is null or dist <= rtodos)))
       or s.agendado_para is not null and rtodos is not null and not (dist <= rtodos) then
      raise exception 'Você está longe demais da retirada'; end if;
    if exists (select 1 from public.candidaturas where servico_id = p_id and prestador_id = auth.uid() and status = 'ativa') then return 'ja'; end if;
    select count(*) into n from public.candidaturas where servico_id = p_id and status = 'ativa';
    if n >= maxc then raise exception 'Este serviço já tem % candidatos', maxc; end if;
  end loop;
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

-- ───────────────────────── 4. G17: limpeza semanal (pronta, DESLIGADA) ─────────────────────────
-- Ligar (decisão do Dário, prazos propostos: avisos 60 dias, trilha 90, tokens 30):
--   1) Supabase → Database → Extensions → pg_cron (plano Pro);
--   2) update public.config_sistema set valor = valor || '{"ligada": true}' where chave = 'limpeza';
--   3) select public._limpeza_agendar();      -- agenda domingo 04:23 de Brasília (07:23 UTC)
-- Desligar: ligada=false e select public._limpeza_agendar();  (tira o agendamento). Mesmo agendada, a
-- limpeza não apaga nada se a chave estiver desligada na hora de rodar.

create or replace function public._limpeza_agendada()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare c jsonb := (select valor from public.config_sistema where chave = 'limpeza');
begin
  if not coalesce((c->>'ligada')::boolean, false) then return jsonb_build_object('executou', false, 'motivo', 'desligada'); end if;
  return public._limpeza_dados(true, coalesce((c->>'avisos_dias')::int, 60), coalesce((c->>'trilha_dias')::int, 90), coalesce((c->>'tokens_dias')::int, 30));
end $function$;
revoke all on function public._limpeza_agendada() from public, anon, authenticated;

create or replace function public._limpeza_agendar()
returns text
language plpgsql
security definer
set search_path to 'public'
as $function$
declare ligada boolean := coalesce((select (valor->>'ligada')::boolean from public.config_sistema where chave = 'limpeza'), false);
        existe boolean;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then return 'sem pg_cron: nada agendado'; end if;
  execute 'select exists (select 1 from cron.job where jobname = $1)' into existe using 'soltou-limpeza-semanal';
  if ligada then
    execute 'select cron.schedule($1, $2, $3)' using 'soltou-limpeza-semanal', '23 7 * * 0', 'select public._limpeza_agendada()';
    return 'agendado: domingo 07:23 UTC';
  elsif existe then
    execute 'select cron.unschedule($1)' using 'soltou-limpeza-semanal';
    return 'desligado: agendamento removido';
  end if;
  return 'desligado: nada agendado';
end $function$;
revoke all on function public._limpeza_agendar() from public, anon, authenticated;

do $$ begin perform public._limpeza_agendar(); end $$;   -- com a chave desligada (padrão) não agenda nada

-- ───────────────────────── 5. saude() para o monitor de disponibilidade ─────────────────────────
-- Sem SECURITY DEFINER e sem ler tabela nenhuma: anon só consegue saber que o banco (e o PostgREST) responderam.
create or replace function public.saude()
returns jsonb
language sql
stable
set search_path to ''
as $function$
  select jsonb_build_object('ok', true, 'agora', now(), 'migracao', 93);
$function$;
revoke all on function public.saude() from public;
grant execute on function public.saude() to anon, authenticated, service_role;
comment on function public.saude() is 'Monitor (92): ok + hora do banco + última migração. Sem dado pessoal. Cada migração nova deve trocar o número.';
