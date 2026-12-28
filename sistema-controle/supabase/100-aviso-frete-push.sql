-- 100 · Aviso de frete novo no celular (push pelo Firebase), refeito sobre 88–99 (27 e 28/12/2026)
--  APLICADO no banco em 2026-12-28 (migração 100_aviso_frete_push), com o sim do Dário. Função aviso-frete publicada no mesmo dia.
--  Junta o que era 78-aviso-frete-push e 80-liberar-fretes da branch de 17/12 (nunca aplicados).
--  (A 79-agendado-para-todos de 17/12 já está no banco e já foi absorvida pelas 92 e 96.)
--
--  Problema: o motoboy só fica sabendo de um frete com o app aberto ou com o "Disponível" ligado.
--  Solução: cada celular guarda aqui o seu token do Firebase. Quando um frete é solto, a função
--  "aviso-frete" manda o aviso para os aprovados da categoria (_veic_compat), mesmo com o
--  Disponível desligado. Para mandar proposta ele continua ligando o Disponível (decisão do Dário, 17/12).
--
--  Limites para 10 mil usuários:
--   • raio: se distribuicao.raio_todos_km estiver preenchido, só recebe quem tem a última posição
--     conhecida até essa distância da retirada (o mesmo limite de "todos" da lista, 92/96).
--     Vazio = país inteiro, como a lista.
--   • teto: no máximo distribuicao.push_max avisos por frete (padrão 3000), os mais perto primeiro;
--     quem nunca mandou posição fica por último.
--   • configuração "Quem recebe os fretes" (distribuicao.liberar_para): 'todos' (padrão) ou
--     'disponiveis' (ninguém recebe push; só quem está ligado fica sabendo, como antes).
--
--  Reaplicável. Ordem para ligar: este arquivo → segredo FCM_SERVICE_ACCOUNT → função aviso-frete →
--  APK novo com o segredo GOOGLE_SERVICES_JSON.

set lock_timeout = '10s';

-- 1) token de cada celular ------------------------------------------------------
create table if not exists public.push_tokens (
  token         text primary key,
  user_id       uuid not null references auth.users(id) on delete cascade,
  plataforma    text not null default 'android',
  atualizado_em timestamptz not null default now()
);
create index if not exists push_tokens_user on public.push_tokens(user_id);
alter table public.push_tokens enable row level security;   -- sem política: acesso só pelas funções abaixo
revoke all on table public.push_tokens from anon, authenticated;

create or replace function public.push_token_salvar(p_token text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entre no app primeiro'; end if;
  if p_token is null or length(p_token) < 20 or length(p_token) > 4096 then raise exception 'Token inválido'; end if;
  insert into public.push_tokens (token, user_id) values (p_token, auth.uid())
  on conflict (token) do update set user_id = excluded.user_id, atualizado_em = now()
  where public.push_tokens.user_id <> excluded.user_id or public.push_tokens.atualizado_em < now() - interval '1 day';
end $$;
revoke all on function public.push_token_salvar(text) from public, anon;
grant execute on function public.push_token_salvar(text) to authenticated;

create or replace function public.push_token_apagar(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_tokens where token = p_token and user_id = auth.uid();
$$;
revoke all on function public.push_token_apagar(text) from public, anon;
grant execute on function public.push_token_apagar(text) to authenticated;

-- só a função aviso-frete (service role) apaga tokens mortos, vários de uma vez
create or replace function public._push_tokens_apagar(p_tokens text[])
returns int language sql security definer set search_path = public as $$
  with d as (delete from public.push_tokens where token = any(p_tokens) returning 1) select count(*)::int from d;
$$;
revoke all on function public._push_tokens_apagar(text[]) from public, anon, authenticated;

-- 2) cada frete avisa uma vez só -------------------------------------------------
alter table public.servicos add column if not exists push_em timestamptz;

create or replace function public._push_marcar(p_servico uuid)
returns boolean language sql security definer set search_path = public as $$
  with m as (update public.servicos set push_em = now()
             where id = p_servico and status = 'aberto' and push_em is null returning 1)
  select exists(select 1 from m);
$$;
revoke all on function public._push_marcar(uuid) from public, anon, authenticated;

-- 3) quem recebe o aviso de um frete ---------------------------------------------
create or replace function public._push_destinos(p_servico uuid)
returns table(token text, dist_km numeric)
language plpgsql stable security definer set search_path = public as $$
declare s public.servicos; cfg jsonb; rt double precision; lim int; dla double precision; dlo double precision;
        cl double precision;
begin
  select * into s from public.servicos x where x.id = p_servico and x.status = 'aberto';
  if s.id is null then return; end if;
  select c.valor into cfg from public.config_sistema c where c.chave = 'distribuicao';
  if coalesce(cfg->>'liberar_para', 'todos') <> 'todos' then return; end if;
  rt := case when public._num(cfg->>'raio_todos_km') > 0 then public._num(cfg->>'raio_todos_km') end;   -- nulo = país
  lim := greatest(1, least(coalesce(public._num(cfg->>'push_max')::int, 3000), 20000));
  cl := cos(radians(s.ret_la));
  if rt is not null then dla := rt / 111.2; dlo := rt / (111.2 * greatest(cl, 0.01)); end if;
  return query
    select t.token, round(q.d::numeric, 1)
    from public.perfis p
    join public.membros m on m.user_id = p.user_id and m.ativo and m.removido_em is null
    join public.push_tokens t on t.user_id = p.user_id
    left join public.localizacoes l on l.user_id = p.user_id
    cross join lateral (select case when l.user_id is null then null
                                    else public._dist_km(l.lat, l.lon, s.ret_la, s.ret_lo) end as d) q
    where p.status = 'aprovado' and coalesce(p.recebe, false)
      and (p.bloqueado_ate is null or p.bloqueado_ate < now())
      and p.user_id <> s.criado_por
      and s.veiculo = any(public._veic_compat(p.veiculo))
      and public._quer_veic(p, s.veiculo)
      and (rt is null or (l.user_id is not null
                          and l.lat between s.ret_la - dla and s.ret_la + dla
                          and l.lon between s.ret_lo - dlo and s.ret_lo + dlo
                          and q.d <= rt))
    order by q.d asc nulls last, t.atualizado_em desc
    limit lim;
end $$;
revoke all on function public._push_destinos(uuid) from public, anon, authenticated;

-- 4) configuração "Quem recebe os fretes" (liberar_para) e teto do push (push_max) --
--    Igual à 96 (a 97-painel-dono não mexe nela), mais dois campos que ficam guardados mesmo quando a tela não manda.
create or replace function public._cfg_distribuicao(p jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare old jsonb; pv jsonb := '{}'::jsonb; k text; ri numeric; rm numeric; am int; ai numeric; ax numeric; rt numeric;
        lp text; pm int;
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
  if p ? 'raio_todos_km' then rt := nullif(p->>'raio_todos_km','')::numeric; else rt := nullif(old->>'raio_todos_km','')::numeric; end if;
  if rt is not null and rt not between 1 and 2000 then raise exception 'Raio para "todos" inválido (1 a 2000 km)'; end if;
  -- 100
  lp := coalesce(nullif(p->>'liberar_para',''), old->>'liberar_para', 'todos');
  if lp not in ('todos','disponiveis') then raise exception 'Opção inválida em "Quem recebe os fretes"'; end if;
  pm := coalesce(nullif(p->>'push_max','')::int, nullif(old->>'push_max','')::int, 3000);
  if pm not between 1 and 20000 then raise exception 'Teto de avisos por frete inválido (1 a 20000)'; end if;
  return jsonb_build_object('raio_inicial_km', (p->>'raio_inicial_km')::numeric, 'minutos_ate_ampliar', (p->>'minutos_ate_ampliar')::int,
                            'raio_maximo_km', (p->>'raio_maximo_km')::numeric, 'minutos_para_todos', coalesce((p->>'minutos_para_todos')::int, 10),
                            'max_candidatos', (p->>'max_candidatos')::int, 'agendado_minutos', am,
                            'agendado_raio_inicial_km', ai, 'agendado_raio_max_km', ax, 'por_veiculo', pv,
                            'liberar_para', lp, 'push_max', pm)
         || case when rt is null then '{}'::jsonb else jsonb_build_object('raio_todos_km', rt) end;
end $function$;

update public.config_sistema set valor = valor || '{"liberar_para":"todos","push_max":3000}'::jsonb
where chave = 'distribuicao' and not (valor ? 'liberar_para');
