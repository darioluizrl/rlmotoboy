-- 40 · Financeiro do dono: entradas de créditos (quem recarregou, quanto, como e quem lançou) + PIX aguardando
create or replace function public.adm_entradas_creditos(p_ini date, p_fim date)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare a date := coalesce(p_ini, '2000-01-01'); b date := coalesce(p_fim, '2999-12-31');
begin
  perform public._exige_dono();
  return jsonb_build_object(
    'itens', coalesce((
      select jsonb_agg(jsonb_build_object(
        'em', m.criado_em, 'nome', coalesce(nullif(p.marca_nome,''), p.nome, u.email), 'telefone', p.telefone,
        'papel', case when p.envia and p.recebe then 'envia e pega' when p.recebe then 'motoboy' else 'empresa' end,
        'tipo', m.tipo,
        'forma', case when m.tipo = 'recarga' and m.criado_por is null then 'pix' when m.tipo = 'recarga' then 'baixa'
                      when m.tipo = 'cortesia' then 'cortesia' else 'ajuste' end,
        'valor', m.valor, 'creditos', m.creditos, 'obs', m.obs,
        'lancado_por', case when m.criado_por is null then null
                            else coalesce((select nullif(x.nome,'') from public.membros x where x.user_id = m.criado_por limit 1),
                                          (select nullif(y.nome,'') from public.perfis y where y.user_id = m.criado_por),
                                          (select z.email from auth.users z where z.id = m.criado_por)) end
      ) order by m.criado_em desc)
      from public.creditos_mov m
      left join public.perfis p on p.user_id = m.user_id
      left join auth.users u on u.id = m.user_id
      where m.tipo in ('recarga','cortesia','ajuste')
        and (m.criado_em at time zone 'America/Sao_Paulo')::date between a and b), '[]'::jsonb),
    'pendentes', coalesce((
      select jsonb_agg(jsonb_build_object('em', r.criado_em, 'expira', r.expira_em, 'valor', r.valor,
        'nome', coalesce(nullif(p.marca_nome,''), p.nome, u.email), 'telefone', p.telefone, 'status', r.status) order by r.criado_em desc)
      from public.recargas_pix r
      left join public.perfis p on p.user_id = r.user_id
      left join auth.users u on u.id = r.user_id
      where r.status in ('pendente','expirado')
        and (r.criado_em at time zone 'America/Sao_Paulo')::date between a and b), '[]'::jsonb));
end $function$;
revoke all on function public.adm_entradas_creditos(date, date) from public, anon;
grant execute on function public.adm_entradas_creditos(date, date) to authenticated;
