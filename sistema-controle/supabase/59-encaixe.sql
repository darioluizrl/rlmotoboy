-- ENCAIXE: quem solta o serviço escolhe se aceita encaixe. Motoboy com serviço aceito/em andamento
-- só enxerga (e só pode se candidatar a) serviços que aceitam encaixe, quando o serviço dele também aceita,
-- a retirada fica a até 2 km do trajeto e o sentido é parecido (até 60 graus de diferença).
alter table public.servicos add column if not exists aceita_encaixe boolean not null default false;

create or replace function public._encaixe_ok(p_uid uuid, p_s public.servicos, p_lat double precision, p_lon double precision)
returns boolean language plpgsql stable security definer set search_path to 'public' as $f$
declare c public.servicos; busy boolean := false; cl double precision := cos(radians(p_lat));
  ax double precision; ay double precision; bx double precision; by double precision;
  rx double precision; ry double precision; dx double precision; dy double precision;
  sx double precision; sy double precision; ex double precision; ey double precision;
  d1 double precision; d2 double precision; dd double precision; cs double precision; n jsonb;
begin
  if p_s.aceita_encaixe is not true then
    return not exists (select 1 from public.servicos x where x.pego_por = p_uid and x.status in ('aceito','em_andamento'));
  end if;
  ax := ((p_s.retirada->>'lo')::double precision - p_lon) * 111.32 * cl; ay := ((p_s.retirada->>'la')::double precision - p_lat) * 110.57;
  n := p_s.paradas->(jsonb_array_length(p_s.paradas) - 1);
  bx := ((n->>'lo')::double precision - p_lon) * 111.32 * cl; by := ((n->>'la')::double precision - p_lat) * 110.57;
  for c in select * from public.servicos x where x.pego_por = p_uid and x.status in ('aceito','em_andamento') loop
    busy := true;
    if c.aceita_encaixe is not true then return false; end if;
    n := c.paradas->(jsonb_array_length(c.paradas) - 1);
    dx := ((n->>'lo')::double precision - p_lon) * 111.32 * cl; dy := ((n->>'la')::double precision - p_lat) * 110.57;
    if c.status = 'aceito' then
      sx := ((c.retirada->>'lo')::double precision - p_lon) * 111.32 * cl; sy := ((c.retirada->>'la')::double precision - p_lat) * 110.57;
      rx := dx - sx; ry := dy - sy;
      d1 := public._dist_seg(ax, ay, 0, 0, sx, sy); d2 := public._dist_seg(ax, ay, sx, sy, dx, dy); dd := least(d1, d2);
    else
      rx := dx; ry := dy; dd := public._dist_seg(ax, ay, 0, 0, dx, dy);
    end if;
    if dd > 2 then return false; end if;
    ex := bx - ax; ey := by - ay;
    if sqrt(rx*rx+ry*ry) < 0.3 or sqrt(ex*ex+ey*ey) < 0.1 then return false; end if;
    cs := (rx*ex + ry*ey) / (sqrt(rx*rx+ry*ry) * sqrt(ex*ex+ey*ey));
    if cs < 0.5 then return false; end if;
  end loop;
  return true;
end $f$;

create or replace function public._dist_seg(px double precision, py double precision, x1 double precision, y1 double precision, x2 double precision, y2 double precision)
returns double precision language sql immutable as $f$
  select sqrt(power(px - (x1 + t*(x2-x1)), 2) + power(py - (y1 + t*(y2-y1)), 2))
  from (select case when (x2-x1)^2+(y2-y1)^2 = 0 then 0
          else greatest(0, least(1, ((px-x1)*(x2-x1)+(py-y1)*(y2-y1)) / ((x2-x1)^2+(y2-y1)^2))) end as t) q
$f$;

revoke execute on function public._encaixe_ok(uuid, public.servicos, double precision, double precision) from public, anon;
revoke execute on function public._dist_seg(double precision, double precision, double precision, double precision, double precision, double precision) from public, anon;

-- grava a escolha ao soltar
create or replace function public.servico_soltar(p jsonb)
returns uuid language plpgsql security definer set search_path to 'public' as $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') <> 'array' or jsonb_array_length(p->'paradas') not between 1 and 20 then raise exception 'Informe de 1 a 20 entregas'; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  km := nullif(p->>'km','')::numeric;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  ag := nullif(p->>'agendado_para','')::timestamptz;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + interval '60 days') then raise exception 'Data do agendamento inválida'; end if;
  extra := coalesce(nullif(p->>'extra','')::numeric, 0);
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > 100 then raise exception 'O extra pode ser de no máximo R$ 100'; end if;
  extra := floor(extra);
  insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag, aceita_encaixe)
  values (auth.uid(), p->'retirada', p->'paradas', km, nullif(p->>'minutos','')::int, p->>'veiculo',
          public._preco_tabela(km, jsonb_array_length(p->'paradas'), p->>'veiculo') + extra, extra, ag, nullif(trim(p->>'obs'),''),
          case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end,
          coalesce((p->>'encaixe')::boolean, false))
  returning id into novo;
  return novo;
end $function$;
