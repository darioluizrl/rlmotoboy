-- 70 — Telefone das duas partes para o botão de WhatsApp
--
-- Quem envia passa a ver nome, telefone, veículo e placa do motoboy (via servico_mapa);
-- o motoboy passa a ver o telefone de quem enviou (via meus_trabalhos). Só depois que o
-- motoboy foi escolhido: serviço ainda solto não devolve telefone de ninguém.

-- 1) lado do motoboy
drop function if exists public.meus_trabalhos();
create function public.meus_trabalhos()
 returns table(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text,
               valor numeric, agendado_para timestamptz, obs text, status text, minha text, criado_em timestamptz,
               quem_enviou text, espera_min integer, espera_valor numeric, iniciado_em timestamptz,
               concluido_em timestamptz, pago_em timestamptz, recebido_em timestamptz, pag_comprovante text,
               nao_recebi_em timestamptz, forma_pag text, viagem boolean, prazo_ate timestamptz, tel_enviou text)
 language sql stable security definer set search_path to 'public'
as $function$
  select s.id, s.numero, s.retirada, s.paradas, s.km, s.minutos, s.veiculo, s.valor, s.agendado_para, s.obs, s.status,
         c.status, s.criado_em, coalesce(nullif(p.marca_nome,''), p.nome),
         s.espera_min, s.espera_valor, s.iniciado_em, s.concluido_em,
         case when s.pego_por = auth.uid() then s.pago_em end, case when s.pego_por = auth.uid() then s.recebido_em end,
         case when s.pego_por = auth.uid() then s.pag_comprovante end, case when s.pego_por = auth.uid() then s.nao_recebi_em end, s.forma_pag,
         s.viagem, s.prazo_ate,
         case when s.pego_por = auth.uid() and s.status in ('aceito','em_andamento','concluido') then p.telefone end
  from public.candidaturas c join public.servicos s on s.id = c.servico_id join public.perfis p on p.user_id = s.criado_por
  where c.prestador_id = auth.uid()
    and (c.criado_em > now() - interval '30 days' or (c.status = 'escolhida' and s.status = 'concluido' and s.recebido_em is null))
    and (c.status = 'ativa' or (c.status = 'escolhida' and s.status in ('aceito','em_andamento','concluido')) or c.status = 'recusada')
  order by (c.status = 'escolhida' and s.status = 'concluido' and s.recebido_em is null) desc,
           (c.status = 'escolhida' and s.status in ('aceito','em_andamento')) desc, c.criado_em desc
  limit 30;
$function$;
revoke all on function public.meus_trabalhos() from public, anon;
grant execute on function public.meus_trabalhos() to authenticated, service_role;

-- 2) lado de quem envia
create or replace function public.servico_mapa(p_id uuid)
 returns jsonb
 language plpgsql stable security definer set search_path to 'public'
as $function$
declare s public.servicos; r public.rastreios; mlat double precision; mlon double precision; mem timestamptz; tr jsonb; mb public.perfis;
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
  if s.pego_por is not null then select * into mb from public.perfis where user_id = s.pego_por; end if;
  return jsonb_build_object('status', s.status, 'numero', s.numero, 'agora', now(), 'ver', s.rastreio_ver,
    'retirada', jsonb_build_object('e', s.retirada->>'e', 'la', (s.retirada->>'la')::float8, 'lo', (s.retirada->>'lo')::float8, 'feito_em', nullif(s.retirada->>'feito_em','')),
    'paradas', coalesce((select jsonb_agg(jsonb_build_object('e', p->>'e', 'la', (p->>'la')::float8, 'lo', (p->>'lo')::float8, 'feito_em', nullif(p->>'feito_em','')) order by o)
                         from jsonb_array_elements(coalesce(s.paradas,'[]'::jsonb)) with ordinality t(p, o)), '[]'::jsonb),
    'moto', case when mlat is not null then jsonb_build_object('lat', mlat, 'lon', mlon, 'em', mem) end,
    'motoboy', case when mb.user_id is not null then jsonb_build_object('nome', mb.nome, 'tel', mb.telefone, 'veiculo', mb.veiculo, 'placa', mb.placa) end,
    'trilha', coalesce(tr, '[]'::jsonb));
end $function$;
