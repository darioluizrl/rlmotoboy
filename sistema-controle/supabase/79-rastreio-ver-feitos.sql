-- Inclui no retorno público de rastreio_ver() quais paradas já foram
-- concluídas (retirada e cada entrega), para a página de rastreio do
-- cliente poder colorir os pinos do mapa de forma diferente (ex.: cinza
-- com check) nas paradas já feitas, em vez de deixar todos com a mesma
-- cor do início ao fim da corrida.

create or replace function public.rastreio_ver(p_ver text)
 returns jsonb
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select jsonb_build_object('titulo',r.titulo,'agendado',r.agendado,'origem',r.origem,'destinos',r.destinos,'km',r.km,'status',r.status,
    'lat',r.lat,'lon',r.lon,'precisao',r.precisao,'atualizado_em',r.atualizado_em,'iniciado_em',r.iniciado_em,'finalizado_em',r.finalizado_em,'agora',now(),
    'origem_feito', sv.retirada->>'feito_em' is not null,
    'destinos_feitos', coalesce((select jsonb_agg((e->>'feito_em') is not null order by i) from jsonb_array_elements(coalesce(sv.paradas,'[]'::jsonb)) with ordinality as t(e,i)), '[]'::jsonb),
    'trilha', coalesce((select t.pontos from public.servico_tokens k join public.servico_trilha t on t.servico_id = k.servico_id where k.token_moto = r.token_moto), '[]'::jsonb))
  from public.rastreios r
  left join public.servicos sv on sv.rastreio_ver = r.token_ver
  where r.token_ver = p_ver and p_ver ~ '^[a-f0-9]{32}$';
$function$;
