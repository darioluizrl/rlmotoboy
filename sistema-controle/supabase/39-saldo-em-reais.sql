-- 39 · Mensagens de saldo em reais (em vez de "créditos")
create or replace function public._saldo_txt(p_user uuid)
returns text language sql stable security definer set search_path to 'public' as $$
  select 'R$ ' || replace(to_char(round(greatest(public._saldo(p_user),0) * coalesce((public._cred_cfg()->>'valor_credito')::numeric, 0.75), 2), 'FM999999990.00'), '.', ',')
$$;
revoke all on function public._saldo_txt(uuid) from public, anon, authenticated;

create or replace function public._cred_antes_soltar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if coalesce((c->>'cobrar')::boolean,false) and not public._isento(new.criado_por)
     and public._saldo(new.criado_por) < (c->>'creditos_envia')::numeric then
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
     and public._saldo(new.prestador_id) < (c->>'creditos_pega')::numeric then
    raise exception 'Sem saldo para pegar serviço. Seu saldo: %. Recarregue pelo botão 💳 (mínimo R$ 10,00).', public._saldo_txt(new.prestador_id);
  end if;
  return new;
end $$;
