-- Deixa :non motoboys "Disponível" (os outros indisponíveis). Uso: psql ... -v non=100 -f cenario.sql
update public.perfis p set disponivel = (c.n <= :non), disponivel_em = now()
  from public.carga_ids c where c.uid = p.user_id and c.tipo = 'moto';
update public.localizacoes set atualizado_em = now() - interval '10 seconds';
update public.rastreios set atualizado_em = now() - interval '30 seconds', status = 'em_rota';
vacuum analyze public.perfis; vacuum analyze public.localizacoes; vacuum analyze public.rastreios;
select count(*) filter (where disponivel) disponiveis from public.perfis;
