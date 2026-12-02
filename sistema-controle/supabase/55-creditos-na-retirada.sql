-- 55 · Créditos descontados NA RETIRADA (quem solta e quem pega), com reserva para não estourar o saldo
--  • Isentos (perfis.isento = true, "gratuito" nas configurações) nunca são cobrados.
--  • Quem não é isento só solta/pega serviço se tiver saldo (descontando o que já está reservado em serviços ainda não retirados).
--  • O desconto acontece quando o motoboy registra "Retirei a carga" (servico_retirada): 1 desconto de quem solta + 1 de quem pegou.
--  • Cancelado ANTES da retirada: não há desconto nenhum. Depois da retirada, o desconto não volta.
create or replace function public._cred_reservado(p_user uuid)
returns numeric language sql stable security definer set search_path to 'public' as $$
  select coalesce((select count(*) from public.servicos s where s.criado_por = p_user and s.status in ('aberto','aceito','em_andamento')
                    and s.retirada->>'feito_em' is null), 0) * (public._cred_cfg()->>'creditos_envia')::numeric
       + coalesce((select count(*) from public.servicos s where s.pego_por = p_user and s.status in ('aceito','em_andamento')
                    and s.retirada->>'feito_em' is null), 0) * (public._cred_cfg()->>'creditos_pega')::numeric;
$$;
revoke all on function public._cred_reservado(uuid) from public, anon, authenticated;

create or replace function public._cred_antes_soltar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if coalesce((c->>'cobrar')::boolean,false) and not public._isento(new.criado_por)
     and public._saldo(new.criado_por) - public._cred_reservado(new.criado_por) < (c->>'creditos_envia')::numeric then
    raise exception 'Sem saldo para soltar serviço. Seu saldo: %. Recarregue pelo botão 💳 (mínimo R$ 10,00).', public._saldo_txt(new.criado_por);
  end if;
  return new;
end $$;

create or replace function public._cred_antes_candidatar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if new.status = 'ativa' and (tg_op = 'INSERT' or old.status is distinct from 'ativa')
     and coalesce((c->>'cobrar')::boolean,false) and not public._isento(new.prestador_id)
     and public._saldo(new.prestador_id) - public._cred_reservado(new.prestador_id) < (c->>'creditos_pega')::numeric then
    raise exception 'Sem saldo para pegar serviço. Seu saldo: %. Recarregue pelo botão 💳 (mínimo R$ 10,00).', public._saldo_txt(new.prestador_id);
  end if;
  return new;
end $$;

create or replace function public._cred_depois_servico()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg(); ce numeric := (c->>'creditos_envia')::numeric; cp numeric := (c->>'creditos_pega')::numeric;
        cobra boolean := coalesce((c->>'cobrar')::boolean,false);
begin
  if tg_op = 'INSERT' then return new; end if;
  /* retirada registrada agora: desconta de quem solta e de quem pegou */
  if new.retirada->>'feito_em' is not null and old.retirada->>'feito_em' is null and cobra then
    if ce > 0 and not public._isento(new.criado_por)
       and not exists (select 1 from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.criado_por and m.tipo = 'debito') then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.criado_por, 'debito', -ce, new.id, 'Serviço retirado');
    end if;
    if new.pego_por is not null and cp > 0 and not public._isento(new.pego_por)
       and not exists (select 1 from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.pego_por and m.tipo = 'debito') then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.pego_por, 'debito', -cp, new.id, 'Serviço retirado');
    end if;
  end if;
  /* cancelado antes da retirada: devolve só o que tiver sido descontado no modelo antigo (ao soltar) */
  if new.status is distinct from old.status and new.status = 'cancelado' and new.retirada->>'feito_em' is null then
    insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs)
    select new.criado_por, 'estorno', -sum(m.creditos), new.id, 'Serviço cancelado'
    from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.criado_por and m.tipo in ('debito','estorno')
    having sum(m.creditos) < 0;
  end if;
  return new;
end $$;

drop trigger if exists cred_depois_servico on public.servicos;
create trigger cred_depois_servico after insert or update of status, retirada on public.servicos
  for each row execute function public._cred_depois_servico();
