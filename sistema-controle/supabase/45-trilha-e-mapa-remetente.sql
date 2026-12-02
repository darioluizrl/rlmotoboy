-- 45 · Deslocamento do motoboy (trilha) + mapa do remetente desde a escolha do motoboy
-- A trilha começa quando o motoboy é escolhido (status aceito) e segue até a entrega.
create table if not exists public.servico_trilha (
  servico_id uuid primary key references public.servicos(id) on delete cascade,
  pontos jsonb not null default '[]'::jsonb   -- [[lat, lon, epoch], ...] no máximo 600 pontos
);
alter table public.servico_trilha enable row level security;
revoke all on public.servico_trilha from anon, authenticated;

create or replace function public._trilha_add(p_servico uuid, p_lat double precision, p_lon double precision)
returns void language plpgsql security definer set search_path = public as $$
declare ult jsonb; n int;
begin
  if p_servico is null or p_lat is null or p_lon is null then return; end if;
  if p_lat not between -34 and 6 or p_lon not between -75 and -28 then return; end if;
  insert into public.servico_trilha (servico_id) values (p_servico) on conflict do nothing;
  select pontos into ult from public.servico_trilha where servico_id = p_servico for update;
  n := jsonb_array_length(ult);
  if n > 0 and public._dist_km(p_lat, p_lon, (ult->(n-1)->>0)::float8, (ult->(n-1)->>1)::float8) < 0.025 then return; end if;
  ult := ult || jsonb_build_array(jsonb_build_array(round(p_lat::numeric, 5), round(p_lon::numeric, 5), extract(epoch from now())::bigint));
  if jsonb_array_length(ult) > 600 then
    ult := (select jsonb_agg(e order by i) from jsonb_array_elements(ult) with ordinality t(e, i) where i > jsonb_array_length(ult) - 600);
  end if;
  update public.servico_trilha set pontos = ult where servico_id = p_servico;
end $$;
revoke execute on function public._trilha_add(uuid, double precision, double precision) from public, anon, authenticated;

-- posição vinda do app (Disponível) enquanto o motoboy tem serviço escolhido ou em andamento
create or replace function public._loc_trilha() returns trigger language plpgsql security definer set search_path = public as $$
declare sid uuid;
begin
  for sid in select id from public.servicos where pego_por = new.user_id and status in ('aceito','em_andamento') loop
    perform public._trilha_add(sid, new.lat, new.lon);
  end loop;
  return new;
end $$;
revoke execute on function public._loc_trilha() from public, anon, authenticated;
create or replace trigger loc_trilha after insert or update of lat, lon on public.localizacoes
  for each row execute function public._loc_trilha();

-- posição vinda do link de rastreio (serviço em andamento) também entra na trilha
create or replace function public.rastreio_posicao(p_moto text, p_lat double precision, p_lon double precision, p_prec double precision default null)
returns text language plpgsql security definer set search_path = public as $$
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
end $$;

-- a página de acompanhamento (link do remetente) passa a receber a trilha
create or replace function public.rastreio_ver(p_ver text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('titulo',r.titulo,'agendado',r.agendado,'origem',r.origem,'destinos',r.destinos,'km',r.km,'status',r.status,
    'lat',r.lat,'lon',r.lon,'precisao',r.precisao,'atualizado_em',r.atualizado_em,'iniciado_em',r.iniciado_em,'finalizado_em',r.finalizado_em,'agora',now(),
    'trilha', coalesce((select t.pontos from public.servico_tokens k join public.servico_trilha t on t.servico_id = k.servico_id where k.token_moto = r.token_moto), '[]'::jsonb))
  from public.rastreios r where r.token_ver = p_ver and p_ver ~ '^[a-f0-9]{32}$';
$$;

-- mapa do remetente (quem soltou o serviço ou administrador): pontos, posição atual e trilha
create or replace function public.servico_mapa(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.servicos; r public.rastreios; mlat double precision; mlon double precision; mem timestamptz; tr jsonb;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null then return null; end if;
  if not (s.criado_por = auth.uid() or public.is_admin()) then raise exception 'Sem permissão'; end if;
  if s.status not in ('aceito','em_andamento','concluido') then return jsonb_build_object('status', s.status); end if;
  if s.status = 'em_andamento' and s.rastreio_ver is not null then
    select * into r from public.rastreios where token_ver = s.rastreio_ver;
    if r.lat is not null and r.atualizado_em > now() - interval '10 minutes' then mlat := r.lat; mlon := r.lon; mem := r.atualizado_em; end if;
  end if;
  if mlat is null and s.pego_por is not null and s.status in ('aceito','em_andamento') then
    select lat, lon, atualizado_em into mlat, mlon, mem from public.localizacoes where user_id = s.pego_por and atualizado_em > now() - interval '30 minutes';
  end if;
  select pontos into tr from public.servico_trilha where servico_id = p_id;
  return jsonb_build_object('status', s.status, 'numero', s.numero, 'agora', now(), 'ver', s.rastreio_ver,
    'retirada', jsonb_build_object('e', s.retirada->>'e', 'la', (s.retirada->>'la')::float8, 'lo', (s.retirada->>'lo')::float8, 'feito_em', nullif(s.retirada->>'feito_em','')),
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('e', p->>'e', 'la', (p->>'la')::float8, 'lo', (p->>'lo')::float8, 'feito_em', nullif(p->>'feito_em','')) order by o)
                         from jsonb_array_elements(coalesce(s.paradas,'[]'::jsonb)) with ordinality t(p, o)), '[]'::jsonb),
    'moto', case when mlat is not null then jsonb_build_object('lat', mlat, 'lon', mlon, 'em', mem) end,
    'trilha', coalesce(tr, '[]'::jsonb));
end $$;
revoke execute on function public.servico_mapa(uuid) from public, anon;
grant execute on function public.servico_mapa(uuid) to authenticated;
