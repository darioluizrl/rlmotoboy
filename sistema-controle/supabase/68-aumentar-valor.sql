-- 68 — Aumentar o valor de um serviço já solto e reenviar para os motoboys
--
-- O servico_aumentar existia mas só devolvia "Os valores seguem a tabela oficial e não
-- podem ser alterados". A tabela é o MÍNIMO: pagar acima sempre foi permitido (é o
-- extra_frete, até R$ 100 na hora de soltar). Aqui o dono do serviço pode subir o valor
-- depois de soltar, até R$ 200 acima da tabela daquele serviço.
--
-- O "reenviar" já estava pronto no banco: servicos_proximos ordena por
-- (aumentado_em > now() - interval '10 minutes'), então basta marcar aumentado_em e o
-- serviço volta para o topo da lista dos motoboys por 10 minutos.

create or replace function public.servico_aumentar(p_id uuid, p_valor numeric)
 returns numeric
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare s public.servicos; base numeric; novo numeric; extra numeric; fmt text;
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.criado_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'aberto' then raise exception 'O valor só pode subir enquanto o serviço está solto, sem ninguém escolhido'; end if;

  novo := round(coalesce(p_valor, 0), 2);
  if novo <= s.valor then
    raise exception 'O novo valor precisa ser maior que o atual (R$ %)', replace(to_char(s.valor,'FM9999990.00'),'.',',');
  end if;

  base := s.valor - coalesce(s.extra_frete, 0);          -- o que a tabela oficial cobra por este serviço
  extra := novo - base;
  if extra > 200 then
    raise exception 'O máximo acima da tabela é R$ 200,00 — a tabela deste serviço é R$ %', replace(to_char(base,'FM9999990.00'),'.',',');
  end if;

  update public.servicos set
    valor = novo,
    extra_frete = extra,
    valor_inicial = coalesce(s.valor_inicial, s.valor),   -- guarda por quanto começou
    aumentos = coalesce(s.aumentos, 0) + 1,
    aumentado_em = now(),                                 -- servicos_proximos joga para o topo por 10 min
    atualizado_em = now()
  where id = p_id;

  fmt := replace(to_char(novo,'FM9999990.00'),'.',',');
  -- quem já tinha demonstrado interesse fica sabendo na hora
  insert into public.avisos (user_id, tipo, titulo, texto, servico_id)
  select c.prestador_id, 'aumento', '⬆ Valor maior no serviço #'||s.numero,
         'Agora está R$ '||fmt||'. É de quem pegar primeiro.', s.id
  from public.candidaturas c
  where c.servico_id = p_id and c.status = 'ativa' and c.prestador_id is not null;

  return novo;
end $function$;

revoke all on function public.servico_aumentar(uuid, numeric) from public, anon;
grant execute on function public.servico_aumentar(uuid, numeric) to authenticated, service_role;
