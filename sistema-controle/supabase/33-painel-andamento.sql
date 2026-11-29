-- 33 · Dashboard de andamento do Soltou, Pegou (só admin/dono)
--  Prazo de cada serviço = tempo da rota (minutos) × 1,5 + 15 min de tolerância, contado do início (iniciado_em) até a entrega.
create or replace function public._prazo_min(s public.servicos)
returns numeric language sql immutable as $$ select coalesce(nullif(s.minutos,0), 20) * 1.5 + 15; $$;

create or replace function public.adm_painel(p_ini date, p_fim date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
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
  -- o que precisa de atenção agora (independe do período)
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
end $function$;
revoke all on function public.adm_painel(date, date) from public, anon;
grant execute on function public.adm_painel(date, date) to authenticated, service_role;
