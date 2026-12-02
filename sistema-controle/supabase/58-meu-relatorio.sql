-- 58 · Relatório de quem recebe serviços: feitos, recebidos e a receber (inclui taxas de deslocamento)
create or replace function public.meu_relatorio() returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select coalesce(jsonb_agg(x order by x->>'data' desc), '[]'::jsonb) from (
    select jsonb_build_object('id', s.id, 'numero', s.numero, 'tipo', 'servico', 'data', s.concluido_em,
             'de', s.retirada->>'e', 'para', (s.paradas->(jsonb_array_length(s.paradas)-1))->>'e', 'paradas', jsonb_array_length(s.paradas),
             'quem', coalesce(nullif(p.marca_nome,''), p.nome), 'veiculo', s.veiculo, 'km', s.km,
             'valor', coalesce(s.valor,0) + coalesce(s.espera_valor,0),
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
$$;
revoke all on function public.meu_relatorio() from public, anon;
grant execute on function public.meu_relatorio() to authenticated;
