-- 29 · Atraso no pagamento ao motoboy
--  Prazo: a empresa paga o motoboy no mesmo dia da entrega (horário de Brasília).
--  Passou do dia: o serviço deixa de valer o preço à vista e passa a valer
--  km cobrado × R$ 2,00 (da O.S.) + R$ 2 por ponto do C em diante + espera + R$ 5 por dia de atraso.
--  Os dias param de contar quando a empresa informa o pagamento (pago_em) ou o motoboy confirma (recebido_em).

create or replace function public._valor_devido(s public.servicos)
returns jsonb language plpgsql stable as $$
declare dia_fim date; dias int := 0; n int; normal numeric; atraso numeric; porkm numeric;
begin
  n := coalesce(jsonb_array_length(s.paradas), 1);
  normal := coalesce(s.valor,0) + coalesce(s.espera_valor, 0);
  if s.status = 'concluido' and s.concluido_em is not null then
    dia_fim := (coalesce(s.pago_em, s.recebido_em, now()) at time zone 'America/Sao_Paulo')::date;
    dias := greatest(dia_fim - (s.concluido_em at time zone 'America/Sao_Paulo')::date, 0);
  end if;
  if dias = 0 then
    return jsonb_build_object('valor', normal, 'dias_atraso', 0, 'multa', 0, 'atrasado', false, 'valor_a_vista', normal);
  end if;
  porkm := public._km_cobrado(s.km) * 2;
  atraso := porkm + 2 * greatest(n - 1, 0) + coalesce(s.espera_valor, 0) + 5 * dias;
  return jsonb_build_object('valor', greatest(atraso, normal), 'dias_atraso', dias, 'multa', 5 * dias,
                            'por_km', porkm, 'km', public._km_cobrado(s.km), 'pontos_extra', 2 * greatest(n - 1, 0),
                            'atrasado', true, 'valor_a_vista', normal);
end $$;
revoke all on function public._valor_devido(public.servicos) from public, anon, authenticated;

-- tela de pagamento da empresa
create or replace function public.servico_pix(p_id uuid)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare s public.servicos; p public.perfis; d jsonb;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null or (s.criado_por <> auth.uid() and not public.is_admin()) then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'concluido' then raise exception 'O PIX aparece quando o serviço for concluído'; end if;
  select * into p from public.perfis where user_id = s.pego_por;
  d := public._valor_devido(s);
  return jsonb_build_object('quem', p.nome, 'pix_tipo', p.pix_tipo, 'pix_chave', p.pix_chave, 'pix_nome', p.pix_nome, 'pix_banco', p.pix_banco,
    'telefone', p.telefone, 'valor', (d->>'valor')::numeric, 'frete', s.valor, 'espera', coalesce(s.espera_valor,0),
    'atraso', d, 'concluido_em', s.concluido_em,
    'pago_em', s.pago_em, 'recebido_em', s.recebido_em, 'comprovante', s.pag_comprovante, 'forma_pag', s.forma_pag);
end $function$;

-- alertas do admin
create or replace function public.adm_alertas_pagamento()
 returns table(id uuid, numero bigint, tipo text, quem_enviou text, quem_pegou text, tel_enviou text, tel_pegou text, valor numeric, concluido_em timestamptz, pago_em timestamptz, pag_comprovante text, nao_recebi_em timestamptz, nao_recebi_obs text)
 language plpgsql stable security definer set search_path to 'public' as $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.id, s.numero, case when s.nao_recebi_em is not null then 'nao_recebi' else 'sem_baixa' end,
           pe.nome, pp.nome, pe.telefone, pp.telefone, (public._valor_devido(s)->>'valor')::numeric, s.concluido_em, s.pago_em,
           s.pag_comprovante, s.nao_recebi_em, s.nao_recebi_obs
    from public.servicos s left join public.perfis pe on pe.user_id = s.criado_por left join public.perfis pp on pp.user_id = s.pego_por
    where s.status = 'concluido' and s.recebido_em is null
      and (s.nao_recebi_em is not null or s.concluido_em < now() - interval '48 hours')
    order by (s.nao_recebi_em is not null) desc, s.concluido_em;
end $function$;

-- trabalhos do motoboy: passa a trazer o valor devido e os dias de atraso
drop function if exists public.meus_trabalhos();
create function public.meus_trabalhos()
 returns table(id uuid, numero bigint, retirada jsonb, paradas jsonb, km numeric, minutos integer, veiculo text, valor numeric, agendado_para timestamptz, obs text, status text, minha text, criado_em timestamptz, quem_enviou text, espera_min integer, espera_valor numeric, iniciado_em timestamptz, concluido_em timestamptz, pago_em timestamptz, recebido_em timestamptz, pag_comprovante text, nao_recebi_em timestamptz, forma_pag text, valor_devido numeric, dias_atraso integer, viagem boolean, prazo_ate timestamptz, tel_enviou text)
 language sql stable security definer set search_path to 'public' as $function$
  select s.id, s.numero, s.retirada, s.paradas, s.km, s.minutos, s.veiculo, s.valor, s.agendado_para, s.obs, s.status,
         c.status, s.criado_em, coalesce(nullif(p.marca_nome,''), p.nome),
         s.espera_min, s.espera_valor, s.iniciado_em, s.concluido_em,
         case when s.pego_por = auth.uid() then s.pago_em end, case when s.pego_por = auth.uid() then s.recebido_em end,
         case when s.pego_por = auth.uid() then s.pag_comprovante end, case when s.pego_por = auth.uid() then s.nao_recebi_em end, s.forma_pag,
         case when s.pego_por = auth.uid() then (public._valor_devido(s)->>'valor')::numeric end,
         case when s.pego_por = auth.uid() then (public._valor_devido(s)->>'dias_atraso')::int end,
         s.viagem, s.prazo_ate,
         case when s.pego_por = auth.uid() and s.status in ('aceito','em_andamento','concluido') then p.telefone end
  from public.candidaturas c join public.servicos s on s.id = c.servico_id join public.perfis p on p.user_id = s.criado_por
  where c.prestador_id = (select auth.uid())
    and (c.criado_em > now() - interval '30 days' or (c.status = 'escolhida' and s.status = 'concluido' and s.recebido_em is null))
    and (c.status = 'ativa' or (c.status = 'escolhida' and s.status in ('aceito','em_andamento','concluido')) or c.status = 'recusada')
  order by (c.status = 'escolhida' and s.status = 'concluido' and s.recebido_em is null) desc,
           (c.status = 'escolhida' and s.status in ('aceito','em_andamento')) desc, c.criado_em desc
  limit 30;
$function$;
revoke all on function public.meus_trabalhos() from public, anon;
grant execute on function public.meus_trabalhos() to authenticated, service_role;

-- tabela pública com as regras de atraso
create or replace function public.tabela_oficial()
returns jsonb language sql immutable as $$
  select jsonb_build_object('faixas', jsonb_build_array(
           jsonb_build_object('ate_km', 6, 'valor', 20), jsonb_build_object('ate_km', 16, 'valor', 25)),
         'acima_por_km', 1.5, 'ponto_extra', 2, 'prazo', 'mesmo dia', 'atraso_por_km', 2, 'multa_dia', 5,
         'fator', jsonb_build_object('moto',1,'carro',1.8,'utilitario',2.5,'caminhao',4));
$$;
