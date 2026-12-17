-- 79 · Serviço AGENDADO vai para todos da categoria do veículo, em qualquer distância
--  APLICADO no banco em 2026-12-17 (migração agendado_para_todos), com o sim do Dário.
--  Antes (38-agendados): agendado aparecia para quem estava até 50 km da retirada e, depois
--  de alguns minutos, até 100 km. Agora aparece na hora para todos os motoboys/motoristas
--  aprovados da categoria do veículo (mesma regra de compatibilidade de sempre: carro também
--  vai para utilitário, utilitário também para caminhão), sem limite de distância.
--  Continua valendo: o primeiro que aceitar fica com o serviço; Disponível ligado e
--  localização liberada para aceitar. Os campos agendado_* da configuração deixam de ser usados.

-- 1) lista de serviços: agendado sem filtro de distância
do $$
declare d text := pg_get_functiondef('public.servicos_proximos(double precision,double precision)'::regprocedure);
begin
  d := replace(d, $a$(case when s.agendado_para is not null then
               dd.d <= coalesce((cfg->>'agendado_raio_inicial_km')::numeric, 50)
               or (s.criado_em <= now() - make_interval(mins => coalesce((cfg->>'agendado_minutos')::int, 2))
                   and dd.d <= coalesce((cfg->>'agendado_raio_max_km')::numeric, 100))
             else $a$,
    $b$(case when s.agendado_para is not null then true  -- agendado: todos da categoria
             else $b$);
  if position('agendado_raio_inicial_km' in d) > 0 then raise exception 'servicos_proximos não foi atualizada'; end if;
  execute d;
end $$;

-- 2) aceitar: agendado sem checagem de distância
do $$
declare d text := pg_get_functiondef('public.servico_candidatar(uuid)'::regprocedure);
begin
  d := regexp_replace(d,
    $a$if s\.agendado_para is not null then\s+if dist > \(case when s\.criado_em > now\(\) - make_interval\(mins => coalesce\(\(cfg->>'agendado_minutos'\)::int, 2\)\)\s+then coalesce\(\(cfg->>'agendado_raio_inicial_km'\)::numeric, 50\)\s+else coalesce\(\(cfg->>'agendado_raio_max_km'\)::numeric, 100\) end\) then\s+raise exception 'Você está longe demais da retirada'; end if;\s+elsif dist > rmax$a$,
    $b$if s.agendado_para is null and dist > rmax$b$);
  if position('agendado_raio_inicial_km' in d) > 0 then raise exception 'servico_candidatar não foi atualizada'; end if;
  execute d;
end $$;
