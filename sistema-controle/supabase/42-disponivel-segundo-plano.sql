-- 42 · Motoboy disponível em segundo plano (app Android)
--  Quando o motoboy fica Disponível no app, o aparelho recebe um "token de disponibilidade" (segredo aleatório).
--  Com ele, o serviço do Android manda a localização e busca serviços próximos mesmo com o app minimizado
--  ou a tela apagada — sem guardar a senha nem a sessão de login no aparelho.
--  O token só serve para isso (posição + lista de serviços perto), vale 7 dias e é apagado quando ele fica
--  indisponível ou sai do app.
create table if not exists public.disp_tokens (
  token_hash text primary key,
  user_id    uuid not null references auth.users(id) on delete cascade,
  criado_em  timestamptz not null default now(),
  usado_em   timestamptz
);
create index if not exists disp_tokens_user_idx on public.disp_tokens (user_id);
alter table public.disp_tokens enable row level security;
revoke all on public.disp_tokens from anon, authenticated;

create or replace function public.disp_token_criar()
returns text language plpgsql security definer set search_path to 'public' as $$
declare me public.perfis := public._perfil_ativo(); t text;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not coalesce(me.recebe,false) then raise exception 'Seu cadastro não recebe serviços'; end if;
  delete from public.disp_tokens where user_id = me.user_id or criado_em < now() - interval '7 days';
  t := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.disp_tokens (token_hash, user_id) values (encode(sha256(convert_to(t,'UTF8')),'hex'), me.user_id);
  return t;
end $$;
revoke all on function public.disp_token_criar() from public, anon;
grant execute on function public.disp_token_criar() to authenticated;

create or replace function public.disp_token_apagar()
returns void language sql security definer set search_path to 'public' as $$
  delete from public.disp_tokens where user_id = auth.uid();
$$;
revoke all on function public.disp_token_apagar() from public, anon;
grant execute on function public.disp_token_apagar() to authenticated;

-- chamado pelo serviço do Android: grava a posição e devolve os serviços abertos perto dele
create or replace function public.disp_ping(p_token text, p_lat double precision, p_lon double precision)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare uid uuid; me public.perfis; lst jsonb;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then return jsonb_build_object('ok', false, 'motivo', 'token'); end if;
  select user_id into uid from public.disp_tokens
   where token_hash = encode(sha256(convert_to(p_token,'UTF8')),'hex') and criado_em > now() - interval '7 days';
  if uid is null then return jsonb_build_object('ok', false, 'motivo', 'token'); end if;
  update public.disp_tokens set usado_em = now() where user_id = uid;
  -- age como o próprio motoboy (as regras de distância, veículo e créditos continuam as mesmas)
  perform set_config('request.jwt.claim.sub', uid::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  me := public._perfil_ativo();
  if me.user_id is null or not coalesce(me.recebe,false) or not coalesce(me.disponivel,false) then
    return jsonb_build_object('ok', false, 'motivo', 'indisponivel');
  end if;
  perform public.minha_posicao(p_lat, p_lon);
  begin
    select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero, 'valor', s.valor, 'km', s.km,
             'dist', s.distancia_km, 'veiculo', s.veiculo, 'agendado', s.agendado_para, 'eu', s.eu_candidato) order by s.distancia_km), '[]'::jsonb)
      into lst from public.servicos_proximos(p_lat, p_lon) s;
  exception when others then lst := '[]'::jsonb; end;
  return jsonb_build_object('ok', true, 'servicos', lst,
    'meus', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'numero', s.numero)) from public.servicos s
                      where s.pego_por = uid and s.status = 'aceito' and s.atualizado_em > now() - interval '2 hours'), '[]'::jsonb));
end $$;
revoke all on function public.disp_ping(text, double precision, double precision) from public;
grant execute on function public.disp_ping(text, double precision, double precision) to anon, authenticated;

-- ficar indisponível apaga o token do aparelho
do $$
declare d text := pg_get_functiondef('public.minha_disponibilidade(boolean)'::regprocedure);
begin
  d := replace(d, $a$    delete from public.localizacoes where user_id = auth.uid();$a$,
                  $b$    delete from public.localizacoes where user_id = auth.uid();
    delete from public.disp_tokens where user_id = auth.uid();$b$);
  if position('disp_tokens' in d) = 0 then raise exception 'minha_disponibilidade não foi atualizada'; end if;
  execute d;
end $$;
