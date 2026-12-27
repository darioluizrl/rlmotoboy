-- 96 · Veículos novos e regras por veículo (pedido do Dário, 26/12/2026; leituras confirmadas por ele às 19:53 UTC)
-- Aplicar DEPOIS de 95 (e de 88–93, a mudança de 30/12). Nada muda para a MOTO.
--  • Categorias: moto, carro, utilitario (leve: Fiorino, picapes, até 550 kg), utilitario_medio (HR, Bongo, van, até 1.500 kg),
--    furgao (Iveco, Master baú, até 1.800/2.000 kg), caminhao (3/4, truck, carretas: a combinar, continua desligado).
--  • Quem vê o quê (mesma ideia de hoje: cada um vê a sua categoria e a de baixo):
--    carro → carro; utilitário → carro e utilitário; médio → utilitário e médio; Iveco/Master → médio e Iveco/Master;
--    caminhão → Iveco/Master e caminhão (antes caminhão via utilitário; hoje não há nenhum caminhão cadastrado).
--  • Regras por veículo em tabela_oficial.veic_tab.<veiculo>: espera_min/espera_valor, taxa_cancel, multa_atraso, retorno_pct, ajudante.
--    Veículo sem a regra fica como hoje (moto: espera geral, taxa de deslocamento geral, sem multa, retorno pelo km da volta, sem ajudante).
--  • Retorno: volta cobra retorno_pct% do frete de ida, nunca menos que a mínima do veículo.
--  • Ajudante: valor somado ao frete quando quem solta marca "Precisa de ajudante".
--  • Multa: soma ao que se deve ao motorista quando o pagamento passa das 23:59 do dia da entrega (fica gravada ao confirmar o recebimento).
--  • Não liga nenhum veículo (chave "veiculos") e não grava nada em config_sistema.

-- colunas novas
alter table public.servicos add column if not exists retorno boolean not null default false;
alter table public.servicos add column if not exists ajudante numeric(10,2) not null default 0;
alter table public.servicos add column if not exists multa_atraso numeric(10,2) not null default 0;

-- categorias permitidas
alter table public.perfis drop constraint if exists perfis_veiculo_check;
alter table public.perfis add constraint perfis_veiculo_check
  check (veiculo = any (array['moto','carro','utilitario','utilitario_medio','furgao','caminhao']));
alter table public.servicos drop constraint if exists servicos_veiculo_check;
alter table public.servicos add constraint servicos_veiculo_check
  check (veiculo = any (array['moto','carro','utilitario','utilitario_medio','furgao','caminhao']));

-- lista em ordem (do menor para o maior)
create or replace function public._veic_lista()
 returns text[] language sql immutable set search_path to 'public'
as $$ select array['moto','carro','utilitario','utilitario_medio','furgao','caminhao'] $$;
revoke all on function public._veic_lista() from public, anon, authenticated;

-- fretes que cada veículo pode pegar
create or replace function public._veic_compat(p_veic text)
 returns text[] language sql immutable set search_path to 'public'
as $function$
  select case p_veic when 'moto' then array['moto'] when 'carro' then array['carro']
                     when 'utilitario' then array['carro','utilitario']
                     when 'utilitario_medio' then array['utilitario','utilitario_medio']
                     when 'furgao' then array['utilitario_medio','furgao']
                     when 'caminhao' then array['furgao','caminhao'] else array[]::text[] end;
$function$;

-- regra de um veículo (nulo = não tem; usa o comportamento geral)
create or replace function public._veic_regra(p_veic text, p_campo text)
 returns numeric language sql stable security definer set search_path to 'public'
as $$ select public._num(public._tab_oficial()->'veic_tab'->p_veic->>p_campo) $$;
revoke all on function public._veic_regra(text,text) from public, anon, authenticated;

-- espera por veículo (sem regra do veículo = configuração geral "espera")
create or replace function public._espera_cfg(p_veic text)
 returns jsonb language sql stable security definer set search_path to 'public'
as $$
  select public._espera_cfg()
         || case when public._veic_regra(p_veic,'espera_min') is not null
                 then jsonb_build_object('minutos_gratis', public._veic_regra(p_veic,'espera_min')::int) else '{}'::jsonb end
         || case when public._veic_regra(p_veic,'espera_valor') is not null
                 then jsonb_build_object('valor_minuto', public._veic_regra(p_veic,'espera_valor')) else '{}'::jsonb end
$$;
revoke all on function public._espera_cfg(text) from public, anon, authenticated;

-- multa por atraso de pagamento (gravada, ou calculada enquanto não foi paga)
create or replace function public._multa_de(s public.servicos)
 returns numeric language sql stable security definer set search_path to 'public'
as $$
  select case when coalesce(s.multa_atraso,0) > 0 then s.multa_atraso
              when s.status = 'concluido' and s.concluido_em is not null
                   and coalesce(s.pago_em, s.recebido_em, now()) > public._pag_prazo(s.concluido_em)
              then coalesce(public._veic_regra(s.veiculo,'multa_atraso'), 0)
              else 0 end
$$;
revoke all on function public._multa_de(public.servicos) from public, anon, authenticated;

-- valor do retorno: retorno_pct% do frete de ida, nunca menos que a mínima do veículo
create or replace function public._retorno_valor(p_veic text, p_base_ida numeric)
 returns numeric language sql stable security definer set search_path to 'public'
as $$
  select case when public._veic_regra(p_veic,'retorno_pct') is null then null
              else greatest(ceil(p_base_ida * public._veic_regra(p_veic,'retorno_pct') / 100),
                            coalesce(case when p_veic = 'carro' then public._num(public._tab_oficial()->'carro_tab'->>'valor') end,
                                     public._veic_regra(p_veic,'valor'), 0)) end
$$;
revoke all on function public._retorno_valor(text,numeric) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public._proximos_lista(p_uid uuid, p_me perfis, p_lat double precision, p_lon double precision)
 RETURNS TABLE(ord integer, id uuid, numero bigint, km numeric, veiculo text, valor numeric, agendado_para timestamp with time zone, criado_em timestamp with time zone, distancia_km numeric, candidatos integer, max_candidatos integer, eu_candidato boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cfg jsonb; r0 numeric; rmax numeric; amp int; todos int; maxc int; rtodos double precision;
        v_ok text[]; t_amp timestamptz; t_todos timestamptz; cl double precision := cos(radians(p_lat)); v_busy boolean;
        i_m double precision; i_c double precision; i_u double precision; i_k double precision; i_d double precision; i_f double precision;
        x_m double precision; x_c double precision; x_u double precision; x_k double precision; x_d double precision; x_f double precision;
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
  v_ok := array(select v from unnest(public._veic_lista()) v
                where public._quer_veic(p_me, v) and v = any(public._veic_compat(p_me.veiculo)));
  if cardinality(v_ok) = 0 then return; end if;
  -- raios por veículo, 1× por chamada (antes: _raio_v 2× por frete)
  i_m := public._raio_v(cfg, 'moto', 'raio_inicial_km', r0);       x_m := public._raio_v(cfg, 'moto', 'raio_maximo_km', rmax);
  i_c := public._raio_v(cfg, 'carro', 'raio_inicial_km', r0);      x_c := public._raio_v(cfg, 'carro', 'raio_maximo_km', rmax);
  i_u := public._raio_v(cfg, 'utilitario', 'raio_inicial_km', r0); x_u := public._raio_v(cfg, 'utilitario', 'raio_maximo_km', rmax);
  i_d := public._raio_v(cfg, 'utilitario_medio', 'raio_inicial_km', r0); x_d := public._raio_v(cfg, 'utilitario_medio', 'raio_maximo_km', rmax);
  i_f := public._raio_v(cfg, 'furgao', 'raio_inicial_km', r0);     x_f := public._raio_v(cfg, 'furgao', 'raio_maximo_km', rmax);
  i_k := public._raio_v(cfg, 'caminhao', 'raio_inicial_km', r0);   x_k := public._raio_v(cfg, 'caminhao', 'raio_maximo_km', rmax);
  -- caixa que contém tudo o que pode passar por raio (inicial, máximo e, se houver, raio_todos_km)
  if 'moto' = any(v_ok) then rbox := greatest(rbox, i_m, x_m); end if;
  if 'carro' = any(v_ok) then rbox := greatest(rbox, i_c, x_c); end if;
  if 'utilitario' = any(v_ok) then rbox := greatest(rbox, i_u, x_u); end if;
  if 'utilitario_medio' = any(v_ok) then rbox := greatest(rbox, i_d, x_d); end if;
  if 'furgao' = any(v_ok) then rbox := greatest(rbox, i_f, x_f); end if;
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
             else (dd.d <= case c.veiculo when 'moto' then i_m when 'carro' then i_c when 'utilitario' then i_u when 'utilitario_medio' then i_d when 'furgao' then i_f else i_k end
                   or (c.criado_em <= t_amp and dd.d <= case c.veiculo when 'moto' then x_m when 'carro' then x_c when 'utilitario' then x_u when 'utilitario_medio' then x_d when 'furgao' then x_f else x_k end)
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
    if not (s.veiculo = any(public._veic_compat(me.veiculo))) then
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

CREATE OR REPLACE FUNCTION public._cfg_distribuicao(p jsonb)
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
  foreach k in array public._veic_lista() loop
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
end $function$;

CREATE OR REPLACE FUNCTION public._tg_liberar_categoria()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k text;
begin
  if new.chave <> 'veiculos' then return new; end if;
  foreach k in array public._veic_lista() loop
    if coalesce((new.valor->>k)::boolean,false) and not coalesce((old.valor->>k)::boolean,false) then
      update public.perfis
         set quer_veiculos = quer_veiculos || k, atualizado_em = now()
       where cardinality(coalesce(quer_veiculos, array[]::text[])) > 0
         and not k = any(quer_veiculos)
         and k = any(public._veic_compat(veiculo));
    end if;
  end loop;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public._validar_cadastro(p_tipo text, d jsonb)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
declare doc text := regexp_replace(coalesce(d->>'documento',''), '\D', '', 'g');
        tel text := regexp_replace(coalesce(d->>'telefone',''), '\D', '', 'g');
        pes text := coalesce(nullif(d->>'pessoa',''),'pf');
        env boolean := coalesce((d->>'envia')::boolean, p_tipo = 'contratante');
        rec boolean := coalesce((d->>'recebe')::boolean, p_tipo = 'prestador');
begin
  if not (env or rec) then raise exception 'Marque se você envia serviços, recebe serviços ou os dois'; end if;
  if length(trim(coalesce(d->>'nome',''))) < 3 then raise exception 'Informe o nome completo'; end if;
  if pes not in ('pf','pj') then raise exception 'Tipo de pessoa inválido'; end if;
  if pes = 'pf' and length(doc) <> 11 then raise exception 'CPF deve ter 11 números'; end if;
  if pes = 'pj' and length(doc) <> 14 then raise exception 'CNPJ deve ter 14 números'; end if;
  if length(tel) not between 10 and 11 then raise exception 'Telefone com DDD inválido'; end if;
  if rec then
    if not coalesce(d->>'veiculo','') = any(public._veic_lista()) then raise exception 'Escolha o tipo de veículo'; end if;
    if not public._veic_liberado(d->>'veiculo') then raise exception 'Por enquanto o Soltou, Pegou está aceitando só os veículos liberados. Escolha outro ou aguarde a liberação.'; end if;
    if length(regexp_replace(coalesce(d->>'placa',''), '[^A-Za-z0-9]', '', 'g')) <> 7 then raise exception 'Placa inválida'; end if;
  end if;
  perform public._validar_pix(d);
end $function$;

CREATE OR REPLACE FUNCTION public.completar_cadastro(p_dados jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare p public.perfis; d jsonb := coalesce(p_dados,'{}'::jsonb); pl text; cn date;
begin
  select * into p from public.perfis where user_id = auth.uid() for update;
  if p.user_id is null then raise exception 'Cadastro não encontrado'; end if;
  if p.status not in ('aprovado','pendente') then raise exception 'Cadastro indisponível'; end if;
  if nullif(d->>'veiculo','') is not null and not d->>'veiculo' = any(public._veic_lista()) then raise exception 'Veículo inválido'; end if;
  pl := upper(regexp_replace(coalesce(d->>'placa',''),'[^A-Za-z0-9]','','g'));
  if pl <> '' and length(pl) <> 7 then raise exception 'Placa inválida'; end if;
  cn := nullif(d->>'cnh_validade','')::date;
  update public.perfis set
    cidade = coalesce(nullif(trim(cidade),''), nullif(trim(d->>'cidade'),'')),
    veiculo = case when recebe then coalesce(nullif(veiculo,''), nullif(d->>'veiculo','')) else veiculo end,
    placa = case when recebe then coalesce(nullif(placa,''), nullif(pl,'')) else placa end,
    modelo = case when recebe then coalesce(nullif(trim(modelo),''), nullif(trim(d->>'modelo'),'')) else modelo end,
    cnh_validade = case when recebe then coalesce(cnh_validade, cn) else cnh_validade end,
    atualizado_em = now()
  where user_id = p.user_id;
end $function$;

CREATE OR REPLACE FUNCTION public.equipe_meu_perfil(p_veiculo text DEFAULT 'moto'::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid := auth.uid(); m public.membros; p public.perfis; v text := coalesce(nullif(p_veiculo,''),'moto');
begin
  select * into m from public.membros where user_id = uid and ativo and removido_em is null and papel in ('dono','admin');
  if m.user_id is null then raise exception 'Só administradores podem usar esta opção'; end if;
  if not v = any(public._veic_lista()) then raise exception 'Veículo inválido'; end if;
  select * into p from public.perfis where user_id = uid;
  if p.user_id is null then
    insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, veiculo, quer_veiculos,
                               status, aprovado_em, aprovado_por, envia, recebe, equipe)
    values (uid, lower(auth.email()), 'prestador', 'pf',
            coalesce(nullif(trim(m.nome),''), split_part(coalesce(auth.email(),'Equipe'),'@',1)),
            'EQUIPE-' || left(replace(uid::text,'-',''), 12),
            coalesce(nullif(regexp_replace(coalesce(m.telefone,''),'\D','','g'),''), '00000000000'),
            v, public._veic_compat(v), 'aprovado', now(), uid, true, true, true);
    return 'criado';
  end if;
  if not p.equipe then
    update public.perfis set envia = true, recebe = true, atualizado_em = now() where user_id = uid;
    return 'ok';
  end if;
  update public.perfis set veiculo = v, quer_veiculos = public._veic_compat(v), envia = true, recebe = true,
         status = 'aprovado', atualizado_em = now() where user_id = uid;
  return 'atualizado';
end $function$;

CREATE OR REPLACE FUNCTION public.veiculos_liberados()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((select valor from public.config_sistema where chave = 'veiculos'), '{"moto":true,"carro":false,"utilitario":false,"caminhao":false}'::jsonb)
         || coalesce((select jsonb_object_agg(v, false) from unnest(public._veic_lista()) v
              where not exists (select 1 from public.config_sistema c where c.chave = 'veiculos' and c.valor ? v)), '{}'::jsonb);
$function$;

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
    -- 96: todos os veículos da lista; o que não veio na tela fica como estava (app antigo não desliga os novos)
    select jsonb_object_agg(k, coalesce((p_valor->>k)::boolean,
             case when k in ('moto','carro','utilitario','caminhao') then false
                  else coalesce((select (c.valor->>k)::boolean from public.config_sistema c where c.chave='veiculos'), false) end))
      into v from unnest(public._veic_lista()) k;
    if not exists (select 1 from jsonb_each_text(v) e where e.value::boolean) then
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

CREATE OR REPLACE FUNCTION public._srv_totais(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; m int; vm numeric;
begin
  select * into s from public.servicos where id = p_id;
  select coalesce((s.retirada->>'espera_min')::int,0) + coalesce(sum((e->>'espera_min')::int),0) into m
  from jsonb_array_elements(s.paradas) e;
  vm := coalesce((public._espera_cfg(s.veiculo)->>'valor_minuto')::numeric, 0.5);
  update public.servicos set espera_min = m, espera_valor = round(m * vm, 2) where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.servico_retirada(p_id uuid, p_nome text, p_foto text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos := public._srv_meu(p_id); nome text := btrim(coalesce(p_nome,''));
        foto text := nullif(trim(coalesce(p_foto,'')),''); r jsonb; g int;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is not null then raise exception 'A retirada já foi registrada'; end if;
  if length(nome) < 2 or length(nome) > 80 then raise exception 'Digite o nome de quem entregou a carga'; end if;
  if foto is not null and foto !~ ('^'||p_id::text||'/') then raise exception 'Foto inválida'; end if;
  g := coalesce((public._espera_cfg(s.veiculo)->>'minutos_gratis')::int, 15);
  r := s.retirada || jsonb_build_object('chegou_em', coalesce(s.retirada->>'chegou_em', now()::text), 'feito_em', now(), 'nome', nome);
  if foto is not null then r := r || jsonb_build_object('foto', foto); end if;
  r := r || jsonb_build_object('espera_min', public._espera_ponto(r, g));
  update public.servicos set retirada = r, atualizado_em = now() where id = p_id;
  perform public._srv_totais(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), '📦 Carga retirada. Entregue por: ' || nome || case when foto is not null then ' · 📷 com foto' else '' end);
  return 'ok';
end $function$;

CREATE OR REPLACE FUNCTION public.servico_entrega(p_id uuid, p_ponto integer, p_nome text, p_rg text, p_foto text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas);
        nome text := btrim(coalesce(p_nome,'')); rg text := upper(regexp_replace(coalesce(p_rg,''), '[^0-9A-Za-z]', '', 'g'));
        p jsonb; g int; feitas int; ult boolean; ret boolean;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
  if p_ponto is null or p_ponto < 1 or p_ponto > n then raise exception 'Entrega inválida'; end if;
  if s.paradas->(p_ponto-1)->>'feito_em' is not null then raise exception 'Esta parada já foi registrada'; end if;
  ret := coalesce(s.paradas->(p_ponto-1)->>'t','entrega') = 'retirada';
  if length(nome) < 2 or length(nome) > 80 then
    raise exception '%', case when ret then 'Digite o nome de quem entregou a carga' else 'Digite o nome de quem recebeu' end;
  end if;
  if ret then
    if rg <> '' and length(rg) not between 5 and 14 then raise exception 'RG incompleto. Corrija ou deixe em branco'; end if;
  elsif length(rg) not between 5 and 14 then raise exception 'Digite o RG de quem recebeu'; end if;
  if p_foto is not null then
    if p_foto !~ ('^' || p_id::text || '/[A-Za-z0-9._-]{6,80}$') then raise exception 'Foto inválida'; end if;
    if not exists (select 1 from storage.objects where bucket_id = 'entregas' and name = p_foto) then raise exception 'A foto não chegou. Tire de novo'; end if;
  end if;
  g := coalesce((public._espera_cfg(s.veiculo)->>'minutos_gratis')::int, 15);
  p := (s.paradas->(p_ponto-1)) || jsonb_build_object('chegou_em', coalesce(s.paradas->(p_ponto-1)->>'chegou_em', now()::text),
                                                     'feito_em', now(), 'nome', nome, 'rg', nullif(rg,''));
  if p_foto is not null then p := p || jsonb_build_object('foto', p_foto); else p := p || jsonb_build_object('sem_foto', true); end if;
  p := p || jsonb_build_object('espera_min', public._espera_ponto(p, g));
  update public.servicos set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text], p), atualizado_em = now() where id = p_id;
  select count(*) into feitas from public.servicos x, jsonb_array_elements(x.paradas) e where x.id = p_id and e->>'feito_em' is not null;
  ult := feitas >= n;
  perform public._srv_totais(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), case when ret
      then '📦 Retirada (ponto ' || (p_ponto+1) || ') feita. Entregue por: ' || nome || case when rg <> '' then ' (RG final ' || right(rg,3) || ')' else '' end
      else '✅ Entrega ' || p_ponto || ' feita. Recebido por: ' || nome || ' (RG final ' || right(rg,3) || ')' end
      || case when p_foto is not null then ' · 📷 com foto' else '' end);
  if ult then
    update public.servicos set status = 'concluido', concluido_em = now(), atualizado_em = now() where id = p_id;
    update public.rastreios set status = 'finalizado', finalizado_em = now()
    where token_ver = (select rastreio_ver from public.servicos where id = p_id);
    insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '🏁 Serviço concluído.');
  end if;
  return case when ult then 'concluido' else 'ok' end;
end $function$;

CREATE OR REPLACE FUNCTION public.servico_cancelar(p_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; m text := nullif(left(btrim(coalesce(p_motivo,'')), 300), '');
        perto boolean := false; taxa numeric := 0; c jsonb; ce numeric; cp numeric; la float8; lo float8; pl record; res text := 'ok';
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null then raise exception 'Serviço não encontrado'; end if;
  if s.criado_por <> auth.uid() and not public.is_admin() then raise exception 'Só quem enviou o serviço (ou a administração) pode cancelar'; end if;
  if s.status not in ('aberto','aceito','em_andamento') then raise exception 'Este serviço já foi concluído ou cancelado'; end if;

  if s.pego_por is not null and s.status in ('aceito','em_andamento') then
    perto := (s.retirada->>'chegou_em') is not null or (s.retirada->>'feito_em') is not null;
    if not perto then
      la := nullif(s.retirada->>'la','')::float8; lo := nullif(s.retirada->>'lo','')::float8;
      select lat, lon, atualizado_em into pl from public.localizacoes where user_id = s.pego_por;
      if la is not null and lo is not null and pl.lat is not null and pl.atualizado_em > now() - interval '10 minutes'
         and public._dist_km(pl.lat, pl.lon, la, lo) <= 0.3 then perto := true; end if;
    end if;
  end if;

  update public.servicos set status='cancelado', cancelado_por=auth.uid(), cancelado_motivo=m, cancelado_em=now(), atualizado_em=now() where id = p_id;
  update public.candidaturas set status='recusada' where servico_id = p_id and status = 'ativa';

  if perto then
    taxa := coalesce(public._veic_regra(s.veiculo,'taxa_cancel'), public._taxa_desloc_valor());
    update public.servicos set taxa_desloc = taxa where id = p_id;
    c := public._cred_cfg(); ce := (c->>'creditos_envia')::numeric; cp := (c->>'creditos_pega')::numeric;
    if coalesce((c->>'cobrar')::boolean,false) then
      if ce > 0 and not public._isento(s.criado_por)
         and not exists (select 1 from public.creditos_mov x where x.servico_id = p_id and x.user_id = s.criado_por and x.tipo = 'debito') then
        insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (s.criado_por, 'debito', -ce, p_id, 'Cancelado com o motoboy no local');
      end if;
      if cp > 0 and not public._isento(s.pego_por)
         and not exists (select 1 from public.creditos_mov x where x.servico_id = p_id and x.user_id = s.pego_por and x.tipo = 'debito') then
        insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (s.pego_por, 'debito', -cp, p_id, 'Cancelado com o motoboy no local');
      end if;
    end if;
    insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), 'Serviço cancelado com o '||case when s.veiculo = 'moto' then 'motoboy' else 'motorista' end||' no local ou com a carga retirada: taxa de '||case when s.veiculo = 'moto' then 'deslocamento' else 'cancelamento' end||' de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a pagar ao '||case when s.veiculo = 'moto' then 'motoboy' else 'motorista' end||'.');
    perform public._aviso(s.pego_por, 'cancelado', '💰 Taxa de deslocamento · serviço #'||s.numero, 'O serviço foi cancelado com você no local. Taxa de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a receber de quem enviou.', p_id);
    perform public._aviso(s.criado_por, 'cancelado', '💰 Taxa de deslocamento · serviço #'||s.numero, 'Cancelado com o motoboy no local ou com a carga retirada: taxa de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a pagar ao motoboy.', p_id);
    res := 'taxa';
  end if;
  return res;
end $function$;

CREATE OR REPLACE FUNCTION public.servico_soltar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric; viag boolean; ref timestamptz; prazo timestamptz; enc boolean; base numeric; np int; mins int;
        ret boolean; km_ida numeric; rv numeric; aj numeric := 0; pi jsonb; ul jsonb;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') is distinct from 'array' or jsonb_array_length(p->'paradas') not between 1 and 20 then raise exception 'Informe de 1 a 20 entregas'; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  begin km := nullif(p->>'km','')::numeric; exception when others then km := null; end;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  begin ag := nullif(p->>'agendado_para','')::timestamptz; exception when others then raise exception 'Data do agendamento inválida'; end;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + interval '60 days') then raise exception 'Data do agendamento inválida'; end if;
  begin extra := coalesce(nullif(p->>'extra','')::numeric, 0); exception when others then raise exception 'Valor extra inválido'; end;
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > 100 then raise exception 'O extra pode ser de no máximo R$ 100'; end if;
  extra := floor(extra);
  begin mins := round(nullif(p->>'minutos','')::numeric)::int; exception when others then mins := null; end;
  np := jsonb_array_length(p->'paradas');
  begin enc := coalesce((p->>'encaixe')::boolean, km > 90 and np = 1); exception when others then enc := km > 90 and np = 1; end;
  if km > 90 and np > 1 and enc then raise exception 'Viagem (acima de 90 km) com mais de uma entrega não pode ser encaixe'; end if;
  viag := km > 90 and enc;
  if viag then
    base := public._km_cobrado(km) * 1.00;
    ref := coalesce(ag, now());
    prazo := ((ref at time zone 'America/Sao_Paulo')::date + time '18:00') at time zone 'America/Sao_Paulo';
    if prazo <= ref + interval '30 minutes' then prazo := prazo + interval '1 day'; end if;
  else
    base := public._preco_tabela(km, np, p->>'veiculo');
  end if;
  -- 96: retorno com regra do veículo = frete de ida + retorno_pct% (mínimo: a mínima do veículo). Sem regra (moto): como antes.
  ret := coalesce(nullif(p->>'retorno','')::boolean, false);
  if ret and not viag and np >= 2 and public._veic_regra(p->>'veiculo','retorno_pct') is not null then
    ul := p->'paradas'->(np-1);
    if public._dist_km(public._num(ul->>'la')::float8, public._num(ul->>'lo')::float8,
                       public._num(p->'retirada'->>'la')::float8, public._num(p->'retirada'->>'lo')::float8) > 0.5 then
      raise exception 'No retorno, o último endereço precisa ser o da retirada'; end if;
    pi := jsonb_set(p, '{paradas}', (p->'paradas') - (np-1));
    begin km_ida := nullif(p->>'km_ida','')::numeric; exception when others then km_ida := null; end;
    if km_ida is null or km_ida <= 0 or km_ida > km then raise exception 'Distância de ida inválida. Calcule a rota de novo.'; end if;
    km_ida := greatest(km_ida, public._km_reta(pi));
    base := public._preco_tabela(km_ida, np - 1, p->>'veiculo');
    rv := public._retorno_valor(p->>'veiculo', base);
    base := base + rv;
  else
    ret := ret and np >= 2;
  end if;
  -- 96: ajudante (só veículo com valor de ajudante)
  if coalesce(nullif(p->>'ajudante','')::boolean, false) then
    aj := public._veic_regra(p->>'veiculo','ajudante');
    if aj is null then raise exception 'Ajudante não está disponível para esse veículo'; end if;
    base := base + aj;
  end if;
  begin
    insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag, aceita_encaixe, viagem, prazo_ate, retorno, ajudante)
    values (auth.uid(), p->'retirada', p->'paradas', km, mins, p->>'veiculo',
            base + extra, extra, ag, left(nullif(concat_ws(' · ', case when aj > 0 then '👷 Precisa de ajudante (R$ '||replace(to_char(aj,'FM9990.00'),'.',',')||' no valor)' end, nullif(trim(p->>'obs'),'')),''), 500),
            case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end, enc, viag, prazo, coalesce(ret,false), coalesce(aj,0))
    returning id into novo;
  exception when check_violation then
    raise exception 'Não deu para soltar: algum dado ficou fora do permitido (valor, distância ou observação muito longa). Confira e tente de novo.';
  end;
  return novo;
end $function$;

CREATE OR REPLACE FUNCTION public.servico_pix(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; p public.perfis;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null or (s.criado_por <> auth.uid() and not public.is_admin()) then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'concluido' then raise exception 'O PIX aparece quando o serviço for concluído'; end if;
  select * into p from public.perfis where user_id = s.pego_por;
  return jsonb_build_object('quem', p.nome, 'pix_tipo', p.pix_tipo, 'pix_chave', p.pix_chave, 'pix_nome', p.pix_nome, 'pix_banco', p.pix_banco,
    'telefone', p.telefone, 'valor', s.valor + coalesce(s.espera_valor,0) + public._multa_de(s), 'frete', s.valor, 'espera', coalesce(s.espera_valor,0), 'multa', public._multa_de(s),
    'pago_em', s.pago_em, 'recebido_em', s.recebido_em, 'comprovante', s.pag_comprovante, 'forma_pag', s.forma_pag);
end $function$;

CREATE OR REPLACE FUNCTION public.meu_bloqueio_pagamento()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with venc as (select * from public._pag_vencidos(auth.uid())),
  aberto as (
    select s.* from public.servicos s
    where s.criado_por = auth.uid() and s.status = 'concluido' and s.excluido_em is null
      and s.recebido_em is null and s.pag_liberado_em is null and s.concluido_em is not null
      and now() <= public._pag_prazo(s.concluido_em))
  select jsonb_build_object(
    'bloqueado', (select count(*) from venc) > 0,
    'quantos', (select count(*) from venc),
    'total', (select coalesce(sum(valor + coalesce(espera_valor,0) + public._multa_de(venc::public.servicos)),0) from venc),
    'vencidos', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,
                   'valor',valor + coalesce(espera_valor,0) + public._multa_de(venc::public.servicos),'multa',public._multa_de(venc::public.servicos),'concluido_em',concluido_em,
                   'prazo',public._pag_prazo(concluido_em),'pago_em',pago_em) order by numero),'[]'::jsonb) from venc),
    'a_vencer', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,
                   'valor',valor + coalesce(espera_valor,0),'concluido_em',concluido_em,
                   'prazo',public._pag_prazo(concluido_em),'pago_em',pago_em) order by numero),'[]'::jsonb) from aberto))
$function$;

CREATE OR REPLACE FUNCTION public._pag_antes_soltar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; v numeric; q text;
begin
  select count(*), coalesce(sum(s.valor + coalesce(s.espera_valor,0) + public._multa_de(s)),0), string_agg('#'||s.numero, ', ' order by s.numero)
    into n, v, q
  from public._pag_vencidos(new.criado_por) s;
  if coalesce(n,0) > 0 then
    raise exception 'Bloqueado para soltar serviço: % serviço(s) sem o motoboy confirmar o recebimento depois do prazo (23:59 do dia da entrega) — %. Total R$ %. Pague e peça ao motoboy para confirmar no app, ou fale com a administração.',
      n, q, replace(to_char(v,'FM9999990.00'),'.',',');
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.adm_bloqueios_pagamento()
 RETURNS TABLE(user_id uuid, quem text, telefone text, quantos bigint, total numeric, mais_antigo timestamp with time zone, numeros text, ids uuid[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.criado_por,
           coalesce(nullif(pe.marca_nome,''), pe.nome), pe.telefone,
           count(*), coalesce(sum(s.valor + coalesce(s.espera_valor,0) + public._multa_de(s)),0),
           min(s.concluido_em), string_agg('#'||s.numero, ', ' order by s.numero), array_agg(s.id order by s.numero)
    from public.servicos s
    left join public.perfis pe on pe.user_id = s.criado_por
    where s.status = 'concluido' and s.excluido_em is null and s.recebido_em is null
      and s.pag_liberado_em is null and s.concluido_em is not null
      and now() > public._pag_prazo(s.concluido_em)
    group by s.criado_por, coalesce(nullif(pe.marca_nome,''), pe.nome), pe.telefone
    order by min(s.concluido_em);
end $function$;

CREATE OR REPLACE FUNCTION public.adm_alertas_pagamento()
 RETURNS TABLE(id uuid, numero bigint, tipo text, quem_enviou text, quem_pegou text, tel_enviou text, tel_pegou text, valor numeric, concluido_em timestamp with time zone, pago_em timestamp with time zone, pag_comprovante text, nao_recebi_em timestamp with time zone, nao_recebi_obs text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.id, s.numero, case when s.nao_recebi_em is not null then 'nao_recebi' else 'sem_baixa' end,
           pe.nome, pp.nome, pe.telefone, pp.telefone, s.valor + coalesce(s.espera_valor,0) + public._multa_de(s), s.concluido_em, s.pago_em,
           s.pag_comprovante, s.nao_recebi_em, s.nao_recebi_obs
    from public.servicos s left join public.perfis pe on pe.user_id = s.criado_por left join public.perfis pp on pp.user_id = s.pego_por
    where s.status = 'concluido' and s.recebido_em is null
      and (s.nao_recebi_em is not null or s.concluido_em < now() - interval '48 hours')
    order by (s.nao_recebi_em is not null) desc, s.concluido_em;
end $function$;

CREATE OR REPLACE FUNCTION public.meu_relatorio()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(x order by x->>'data' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', s.id, 'numero', s.numero, 'tipo', 'servico', 'data', s.concluido_em,
             'de', s.retirada->>'e', 'para', (s.paradas->(jsonb_array_length(s.paradas)-1))->>'e', 'paradas', jsonb_array_length(s.paradas),
             'quem', coalesce(nullif(p.marca_nome,''), p.nome), 'veiculo', s.veiculo, 'km', s.km,
             'valor', coalesce(s.valor,0) + coalesce(s.espera_valor,0) + public._multa_de(s), 'multa', public._multa_de(s),
             'pago_em', s.pago_em, 'recebido_em', s.recebido_em, 'nao_recebi_em', s.nao_recebi_em, 'forma_pag', s.forma_pag) x
    from public.servicos s join public.perfis p on p.user_id = s.criado_por
    where s.pego_por = auth.uid() and s.status = 'concluido' and s.concluido_em > now() - interval '400 days'
    union all
    select jsonb_build_object('id', s.id, 'numero', s.numero, 'tipo', 'taxa', 'data', s.cancelado_em,
             'de', s.retirada->>'e', 'para', null, 'paradas', 0,
             'quem', coalesce(nullif(p.marca_nome,''), p.nome), 'veiculo', s.veiculo, 'km', null,
             'valor', s.taxa_desloc, 'pago_em', null, 'recebido_em', null, 'nao_recebi_em', null, 'forma_pag', null)
    from public.servicos s join public.perfis p on p.user_id = s.criado_por
    where s.pego_por = auth.uid() and s.status = 'cancelado' and s.taxa_desloc > 0 and s.cancelado_em > now() - interval '400 days'
    limit 600
  ) t;
$function$;

CREATE OR REPLACE FUNCTION public.servico_recebi(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s public.servicos; adm boolean := false;
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null then raise exception 'Serviço não encontrado'; end if;
  if s.pego_por is distinct from auth.uid() then
    if public.is_admin() then adm := true; else raise exception 'Serviço não encontrado'; end if;
  end if;
  if s.status <> 'concluido' then raise exception 'O serviço ainda não foi concluído'; end if;
  if s.recebido_em is not null then return 'ok'; end if;
  update public.servicos set multa_atraso = public._multa_de(s), recebido_em = now(), recebido_por_admin = case when adm then auth.uid() end, atualizado_em = now() where id = p_id;
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), case when adm then '✅ Pagamento confirmado pela administração do Soltou, Pegou.' else '✅ Recebi o pagamento. Obrigado!' end);
  return 'ok';
end $function$;
