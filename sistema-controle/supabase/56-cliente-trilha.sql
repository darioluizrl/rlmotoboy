-- 56 · Link do cliente: devolve o caminho já percorrido pelo entregador (só enquanto a entrega não foi feita)
do $$
declare d text;
begin
  select pg_get_functiondef('public.rastreio_cliente(text,text)'::regprocedure) into d;
  if d not like '%''trilha''%' then
    d := replace(d, '''atualizado_em'', rs.atualizado_em, ''agora'', now());',
      '''atualizado_em'', rs.atualizado_em, ''agora'', now(), ''trilha'', case when s.status = ''em_andamento'' and not feito then coalesce((select t.pontos from public.servico_trilha t where t.servico_id = s.id), ''[]''::jsonb) else ''[]''::jsonb end);');
    execute d;
  end if;
end $$;
