-- 31 · Ranking do Soltou, Pegou (só admin/dono): quem mais solta e quem mais pega serviços no período
create or replace function public.adm_ranking(p_ini date, p_fim date)
 returns table(papel text, user_id uuid, nome text, telefone text, servicos int, concluidos int, cancelados int, valor numeric, km numeric, ultimo timestamptz)
 language plpgsql stable security definer set search_path to 'public' as $function$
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
end $function$;
revoke all on function public.adm_ranking(date, date) from public, anon;
grant execute on function public.adm_ranking(date, date) to authenticated, service_role;
