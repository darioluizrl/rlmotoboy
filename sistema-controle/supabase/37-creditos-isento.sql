-- 37 · Uso gratuito por pessoa: o dono marca quem não paga créditos (com um clique)
--  Todo cadastro novo nasce pagando (isento = false). Isento não é cobrado nem bloqueado por falta de saldo.
alter table public.perfis add column if not exists isento boolean not null default false;
alter table public.perfis add column if not exists isento_por uuid;
alter table public.perfis add column if not exists isento_em timestamptz;

create or replace function public._isento(p_user uuid)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce((select isento from public.perfis where user_id = p_user), false);
$$;
revoke all on function public._isento(uuid) from public, anon, authenticated;

create or replace function public._cred_antes_soltar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if coalesce((c->>'cobrar')::boolean,false) and not public._isento(new.criado_por)
     and public._saldo(new.criado_por) < (c->>'creditos_envia')::numeric then
    raise exception 'Sem créditos para soltar serviço. Seu saldo: % crédito(s). Recarregue com o Soltou, Pegou.', public._saldo(new.criado_por);
  end if;
  return new;
end $$;

create or replace function public._cred_depois_servico()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg(); ce numeric := (c->>'creditos_envia')::numeric; cp numeric := (c->>'creditos_pega')::numeric;
begin
  if tg_op = 'INSERT' then
    if coalesce((c->>'cobrar')::boolean,false) and ce > 0 and not public._isento(new.criado_por) then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.criado_por, 'debito', -ce, new.id, 'Serviço solto');
    end if;
    return new;
  end if;
  if new.status is distinct from old.status then
    if new.status = 'cancelado' then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs)
      select new.criado_por, 'estorno', -sum(m.creditos), new.id, 'Serviço cancelado'
      from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.criado_por and m.tipo in ('debito','estorno')
      having sum(m.creditos) < 0;
    elsif new.status = 'concluido' and new.pego_por is not null and coalesce((c->>'cobrar')::boolean,false) and cp > 0
          and not public._isento(new.pego_por)
          and not exists (select 1 from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.pego_por and m.tipo = 'debito') then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.pego_por, 'debito', -cp, new.id, 'Serviço concluído');
    end if;
  end if;
  return new;
end $$;

create or replace function public._cred_antes_candidatar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if new.status = 'ativa' and (tg_op = 'INSERT' or old.status is distinct from 'ativa')
     and coalesce((c->>'cobrar')::boolean,false) and not public._isento(new.prestador_id)
     and public._saldo(new.prestador_id) < (c->>'creditos_pega')::numeric then
    raise exception 'Sem créditos para pegar serviço. Seu saldo: % crédito(s). Recarregue com o Soltou, Pegou.', public._saldo(new.prestador_id);
  end if;
  return new;
end $$;

create or replace function public.adm_creditos_isentar(p_user uuid, p_isento boolean)
returns boolean language plpgsql security definer set search_path to 'public' as $$
begin
  perform public._exige_dono();
  update public.perfis set isento = p_isento, isento_por = case when p_isento then auth.uid() end,
         isento_em = case when p_isento then now() end where user_id = p_user;
  if not found then raise exception 'Cadastro não encontrado'; end if;
  return p_isento;
end $$;
revoke all on function public.adm_creditos_isentar(uuid, boolean) from public, anon;
grant execute on function public.adm_creditos_isentar(uuid, boolean) to authenticated;

-- meu_saldo também diz se a pessoa usa grátis
create or replace function public.meu_saldo()
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('saldo', public._saldo(auth.uid()), 'cfg', public._cred_cfg(), 'isento', public._isento(auth.uid()),
    'extrato', coalesce((select jsonb_agg(jsonb_build_object('tipo',m.tipo,'creditos',m.creditos,'valor',m.valor,'obs',m.obs,'em',m.criado_em,'numero',s.numero) order by m.criado_em desc)
                         from (select * from public.creditos_mov where user_id = auth.uid() order by criado_em desc limit 50) m
                         left join public.servicos s on s.id = m.servico_id), '[]'::jsonb));
$$;
