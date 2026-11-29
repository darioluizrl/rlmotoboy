-- 34 · Carteira de créditos do Soltou, Pegou
--  1 crédito = R$ 0,75 (config 'creditos'). Por O.S.: quem solta paga creditos_envia ao soltar (volta se cancelar);
--  quem pega paga creditos_pega quando o serviço é concluído.
--  A cobrança só acontece com config creditos.cobrar = true (começa desligada). Com ela ligada, sem saldo
--  a empresa não solta e o motoboy não se candidata.
--  Recarga mínima: R$ 10,00 (créditos = valor ÷ preço do crédito).
--  Só o DONO lança créditos (recarga, cortesia, ajuste) e vê o saldo de todos. Cada um vê o próprio extrato.

create table if not exists public.creditos_mov (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  tipo        text not null check (tipo in ('recarga','cortesia','ajuste','debito','estorno')),
  creditos    numeric(10,2) not null,            -- + entra, - sai
  valor       numeric(10,2),                     -- R$ (recarga)
  servico_id  uuid references public.servicos(id) on delete set null,
  obs         text,
  criado_por  uuid,
  criado_em   timestamptz not null default now()
);
create index if not exists creditos_mov_user_idx on public.creditos_mov (user_id, criado_em desc);
create index if not exists creditos_mov_servico_idx on public.creditos_mov (servico_id);
alter table public.creditos_mov enable row level security;
drop policy if exists creditos_mov_ver on public.creditos_mov;
create policy creditos_mov_ver on public.creditos_mov for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_dono()));
revoke insert, update, delete on public.creditos_mov from anon, authenticated;

create or replace function public._cred_cfg()
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('valor_credito',0.75,'creditos_envia',1,'creditos_pega',1,'cobrar',false,'boas_vindas',0,'recarga_minima',10)
         || coalesce((select valor from public.config_sistema where chave = 'creditos'), '{}'::jsonb);
$$;

create or replace function public._saldo(p_user uuid)
returns numeric language sql stable security definer set search_path to 'public' as $$
  select coalesce(sum(creditos), 0) from public.creditos_mov where user_id = p_user;
$$;
revoke all on function public._saldo(uuid) from public, anon, authenticated;

-- saldo e extrato de quem está logado
create or replace function public.meu_saldo()
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('saldo', public._saldo(auth.uid()), 'cfg', public._cred_cfg(),
    'extrato', coalesce((select jsonb_agg(jsonb_build_object('tipo',m.tipo,'creditos',m.creditos,'valor',m.valor,'obs',m.obs,'em',m.criado_em,'numero',s.numero) order by m.criado_em desc)
                         from (select * from public.creditos_mov where user_id = auth.uid() order by criado_em desc limit 50) m
                         left join public.servicos s on s.id = m.servico_id), '[]'::jsonb));
$$;
revoke all on function public.meu_saldo() from public, anon;
grant execute on function public.meu_saldo() to authenticated;

-- ===== cobrança automática =====
create or replace function public._cred_antes_soltar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if coalesce((c->>'cobrar')::boolean,false) and public._saldo(new.criado_por) < (c->>'creditos_envia')::numeric then
    raise exception 'Sem créditos para soltar serviço. Seu saldo: % crédito(s). Recarregue com o Soltou, Pegou.', public._saldo(new.criado_por);
  end if;
  return new;
end $$;

create or replace function public._cred_depois_servico()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg(); ce numeric := (c->>'creditos_envia')::numeric; cp numeric := (c->>'creditos_pega')::numeric;
begin
  if tg_op = 'INSERT' then
    if coalesce((c->>'cobrar')::boolean,false) and ce > 0 then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.criado_por, 'debito', -ce, new.id, 'Serviço solto');
    end if;
    return new;
  end if;
  if new.status is distinct from old.status then
    if new.status = 'cancelado' then
      -- devolve o que foi cobrado de quem soltou (uma vez só)
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs)
      select new.criado_por, 'estorno', -sum(m.creditos), new.id, 'Serviço cancelado'
      from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.criado_por and m.tipo in ('debito','estorno')
      having sum(m.creditos) < 0;
    elsif new.status = 'concluido' and new.pego_por is not null and coalesce((c->>'cobrar')::boolean,false) and cp > 0
          and not exists (select 1 from public.creditos_mov m where m.servico_id = new.id and m.user_id = new.pego_por and m.tipo = 'debito') then
      insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (new.pego_por, 'debito', -cp, new.id, 'Serviço concluído');
    end if;
  end if;
  return new;
end $$;

drop trigger if exists cred_antes_soltar on public.servicos;
create trigger cred_antes_soltar before insert on public.servicos for each row execute function public._cred_antes_soltar();
drop trigger if exists cred_depois_servico on public.servicos;
create trigger cred_depois_servico after insert or update of status on public.servicos for each row execute function public._cred_depois_servico();

create or replace function public._cred_antes_candidatar()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare c jsonb := public._cred_cfg();
begin
  if new.status = 'ativa' and (tg_op = 'INSERT' or old.status is distinct from 'ativa')
     and coalesce((c->>'cobrar')::boolean,false) and public._saldo(new.prestador_id) < (c->>'creditos_pega')::numeric then
    raise exception 'Sem créditos para pegar serviço. Seu saldo: % crédito(s). Recarregue com o Soltou, Pegou.', public._saldo(new.prestador_id);
  end if;
  return new;
end $$;
drop trigger if exists cred_antes_candidatar on public.candidaturas;
create trigger cred_antes_candidatar before insert or update of status on public.candidaturas for each row execute function public._cred_antes_candidatar();

-- boas-vindas: créditos grátis quando o cadastro é aprovado pela primeira vez
create or replace function public._cred_boas_vindas()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare bv numeric := coalesce((public._cred_cfg()->>'boas_vindas')::numeric, 0);
begin
  if new.status = 'aprovado' and old.status is distinct from 'aprovado' and bv > 0
     and not exists (select 1 from public.creditos_mov where user_id = new.user_id and tipo = 'cortesia' and obs = 'Boas-vindas') then
    insert into public.creditos_mov (user_id, tipo, creditos, obs, criado_por) values (new.user_id, 'cortesia', bv, 'Boas-vindas', new.aprovado_por);
  end if;
  return new;
end $$;
drop trigger if exists cred_boas_vindas on public.perfis;
create trigger cred_boas_vindas after update of status on public.perfis for each row execute function public._cred_boas_vindas();

-- ===== área do dono =====
create or replace function public.adm_creditos()
 returns table(user_id uuid, nome text, telefone text, papel text, saldo numeric, comprados numeric, usados numeric, ultimo timestamptz)
 language plpgsql stable security definer set search_path to 'public' as $function$
begin
  perform public._exige_dono();
  return query
    select p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.telefone,
           case when p.envia and p.recebe then 'envia e pega' when p.recebe then 'pega' else 'solta' end,
           coalesce(sum(m.creditos),0), coalesce(sum(m.creditos) filter (where m.tipo in ('recarga','cortesia','ajuste') and m.creditos > 0),0),
           coalesce(-sum(m.creditos) filter (where m.tipo in ('debito','estorno')),0), max(m.criado_em)
    from public.perfis p left join public.creditos_mov m on m.user_id = p.user_id
    where p.status = 'aprovado'
    group by p.user_id, p.marca_nome, p.nome, p.telefone, p.envia, p.recebe
    order by coalesce(sum(m.creditos),0), 2;
end $function$;

create or replace function public.adm_creditos_lancar(p_user uuid, p_creditos numeric, p_tipo text, p_valor numeric, p_obs text)
 returns numeric language plpgsql security definer set search_path to 'public' as $function$
begin
  perform public._exige_dono();
  if p_tipo not in ('recarga','cortesia','ajuste') then raise exception 'Tipo inválido'; end if;
  -- recarga: mínimo de R$ 10,00; os créditos saem do valor pago (valor ÷ preço do crédito)
  if p_tipo = 'recarga' then
    if coalesce(p_valor,0) < 10 then raise exception 'A recarga mínima é de R$ 10,00'; end if;
    p_creditos := round(p_valor / (public._cred_cfg()->>'valor_credito')::numeric, 2);
  end if;
  if p_creditos is null or p_creditos = 0 or abs(p_creditos) > 100000 then raise exception 'Quantidade de créditos inválida'; end if;
  if p_tipo <> 'ajuste' and p_creditos < 0 then raise exception 'Para tirar créditos use Ajuste'; end if;
  if p_tipo = 'ajuste' and length(trim(coalesce(p_obs,''))) < 3 then raise exception 'Informe o motivo do ajuste'; end if;
  if not exists (select 1 from public.perfis where user_id = p_user) then raise exception 'Cadastro não encontrado'; end if;
  insert into public.creditos_mov (user_id, tipo, creditos, valor, obs, criado_por)
  values (p_user, p_tipo, round(p_creditos,2), nullif(round(coalesce(p_valor,0),2),0), nullif(trim(p_obs),''), auth.uid());
  return public._saldo(p_user);
end $function$;

create or replace function public.adm_creditos_extrato(p_user uuid)
 returns table(tipo text, creditos numeric, valor numeric, obs text, em timestamptz, numero bigint, quem text)
 language plpgsql stable security definer set search_path to 'public' as $function$
begin
  perform public._exige_dono();
  return query select m.tipo, m.creditos, m.valor, m.obs, m.criado_em, s.numero, coalesce(mb.nome, mb.email)
    from public.creditos_mov m left join public.servicos s on s.id = m.servico_id left join public.membros mb on mb.user_id = m.criado_por
    where m.user_id = p_user order by m.criado_em desc limit 200;
end $function$;

create or replace function public.adm_creditos_resumo(p_ini date, p_fim date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
begin
  perform public._exige_dono();
  return (select jsonb_build_object(
    'recebido', coalesce(sum(valor) filter (where tipo = 'recarga'),0),
    'creditos_vendidos', coalesce(sum(creditos) filter (where tipo = 'recarga'),0),
    'cortesia', coalesce(sum(creditos) filter (where tipo = 'cortesia'),0),
    'usados', coalesce(-sum(creditos) filter (where tipo in ('debito','estorno')),0))
   from public.creditos_mov where (criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini,'2000-01-01') and coalesce(p_fim,'2999-12-31'));
end $function$;

revoke all on function public.adm_creditos(), public.adm_creditos_lancar(uuid,numeric,text,numeric,text), public.adm_creditos_extrato(uuid), public.adm_creditos_resumo(date,date) from public, anon;
grant execute on function public.adm_creditos(), public.adm_creditos_lancar(uuid,numeric,text,numeric,text), public.adm_creditos_extrato(uuid), public.adm_creditos_resumo(date,date) to authenticated;

-- cfg_salvar: créditos agora também guarda 'cobrar' e 'boas_vindas'
do $$
declare d text := pg_get_functiondef('public.cfg_salvar(text,jsonb)'::regprocedure);
begin
  d := replace(d, $a$    v := jsonb_build_object('valor_credito',(p_valor->>'valor_credito')::numeric,
                            'creditos_envia',(p_valor->>'creditos_envia')::numeric,'creditos_pega',(p_valor->>'creditos_pega')::numeric);$a$,
    $b$    v := jsonb_build_object('valor_credito',(p_valor->>'valor_credito')::numeric,
                            'creditos_envia',(p_valor->>'creditos_envia')::numeric,'creditos_pega',(p_valor->>'creditos_pega')::numeric,
                            'cobrar',coalesce((p_valor->>'cobrar')::boolean,false),'boas_vindas',greatest(coalesce((p_valor->>'boas_vindas')::numeric,0),0));$b$);
  if position('boas_vindas' in d) = 0 then raise exception 'cfg_salvar não foi atualizada'; end if;
  execute d;
end $$;
update public.config_sistema set valor = valor || jsonb_build_object('cobrar', coalesce((valor->>'cobrar')::boolean,false), 'boas_vindas', coalesce((valor->>'boas_vindas')::numeric,0))
where chave = 'creditos';
