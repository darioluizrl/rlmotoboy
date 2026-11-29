-- 36 · Salvar as regras de créditos sem mexer em "cobrar" e "boas_vindas" quando a tela não manda esses campos
do $$
declare d text := pg_get_functiondef('public.cfg_salvar(text,jsonb)'::regprocedure);
begin
  d := replace(d, $a$'cobrar',coalesce((p_valor->>'cobrar')::boolean,false),'boas_vindas',greatest(coalesce((p_valor->>'boas_vindas')::numeric,0),0));$a$,
    $b$'cobrar',coalesce((p_valor->>'cobrar')::boolean,(select (c.valor->>'cobrar')::boolean from public.config_sistema c where c.chave='creditos'),false),
                            'boas_vindas',greatest(coalesce((p_valor->>'boas_vindas')::numeric,(select (c.valor->>'boas_vindas')::numeric from public.config_sistema c where c.chave='creditos'),0),0));$b$);
  if position('c.chave=''creditos''' in d) = 0 then raise exception 'cfg_salvar não foi atualizada'; end if;
  execute d;
end $$;
