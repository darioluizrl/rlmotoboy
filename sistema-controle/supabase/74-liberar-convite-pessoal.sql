-- 74 — "Liberar como motoboy/empresa" vira autorização: quem faz o cadastro é a própria pessoa
--
-- A migração 67 fazia o admin digitar nome, CPF, telefone, PIX, veículo e placa da pessoa —
-- dados que o admin normalmente nem tem. Agora o admin só autoriza: o sistema cria um
-- convite pessoal e, no próximo acesso, a tela de cadastro abre sozinha para ela, sem
-- precisar digitar código. Liberado como motoboy já vem marcado para soltar E pegar serviço.
-- O cadastro continua entrando como "pendente", para a aprovação normal com os documentos.

alter table public.convites add column if not exists para_user uuid;
alter table public.convites add column if not exists ambos boolean not null default false;
create index if not exists convites_para_user_idx on public.convites (para_user) where para_user is not null;

drop function if exists public.cfg_liberar_perfil(text, text, jsonb);
create or replace function public.cfg_liberar_perfil(p_email text, p_tipo text)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare uid uuid; em text := lower(trim(p_email)); cod text; i int;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if p_tipo not in ('contratante','prestador') then raise exception 'Tipo inválido'; end if;

  select id into uid from auth.users where lower(email) = em;
  if uid is null then raise exception 'O e-mail % ainda não criou o acesso no sistema', p_email; end if;
  if exists (select 1 from public.membros where user_id = uid and papel in ('dono','admin','funcionario','orcamento')) then
    raise exception 'Este e-mail já faz parte da equipe do Soltou, Pegou'; end if;
  if exists (select 1 from public.perfis where user_id = uid) then
    raise exception 'Este e-mail já tem um cadastro'; end if;

  -- já liberado antes e ainda não usou? aproveita o mesmo convite, só acerta o tipo
  select codigo into cod from public.convites
   where para_user = uid and ativo and usos < usos_max and (expira_em is null or expira_em > now())
     and excluido_em is null
   order by criado_em desc limit 1;
  if cod is not null then
    update public.convites set tipo = p_tipo, ambos = (p_tipo = 'prestador') where codigo = cod;
    return cod;
  end if;

  for i in 1..10 loop
    cod := 'SP'||upper(substr(replace(gen_random_uuid()::text,'-',''), 1, 6));
    exit when not exists (select 1 from public.convites where codigo = cod);
  end loop;
  insert into public.convites (codigo, tipo, descricao, usos_max, expira_em, para_user, ambos)
  values (cod, p_tipo, 'Liberado para '||em, 1, now() + interval '30 days', uid, p_tipo = 'prestador');
  return cod;
end $function$;
revoke all on function public.cfg_liberar_perfil(text, text) from public, anon;
grant execute on function public.cfg_liberar_perfil(text, text) to authenticated, service_role;

-- o app pergunta na entrada: tem convite pessoal me esperando?
create or replace function public.meu_convite()
 returns jsonb language sql stable security definer set search_path to 'public'
as $function$
  select jsonb_build_object('codigo', c.codigo, 'tipo', c.tipo, 'ambos', c.ambos)
  from public.convites c
  where c.para_user = auth.uid() and c.ativo and c.usos < c.usos_max
    and c.excluido_em is null and (c.expira_em is null or c.expira_em > now())
    and not exists (select 1 from public.perfis p where p.user_id = auth.uid())
  order by c.criado_em desc limit 1;
$function$;
revoke all on function public.meu_convite() from public, anon;
grant execute on function public.meu_convite() to authenticated, service_role;

-- convite pessoal não aparece nem funciona para outra pessoa
create or replace function public.verificar_convite(p_codigo text)
 returns text language sql stable security definer set search_path to 'public'
as $function$
  select tipo from public.convites
  where codigo = upper(trim(p_codigo)) and ativo and usos < usos_max
    and excluido_em is null and (expira_em is null or expira_em > now())
    and (para_user is null or para_user = auth.uid());
$function$;

-- e a trava no registro (o resto da função é o que já existia)
create or replace function public.registrar_cadastro(p_convite text, p_dados jsonb)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare c public.convites; uid uuid := auth.uid(); d jsonb := coalesce(p_dados,'{}'::jsonb); env boolean; rec boolean;
begin
  if uid is null then raise exception 'Entre com sua conta primeiro'; end if;
  if exists (select 1 from public.membros where user_id = uid and papel in ('dono','admin','funcionario','orcamento')) then
    raise exception 'Esta conta já faz parte da equipe do Soltou, Pegou'; end if;
  if exists (select 1 from public.perfis where user_id = uid) then raise exception 'Você já tem um cadastro'; end if;
  select * into c from public.convites where codigo = upper(trim(p_convite)) for update;
  if c.codigo is null or not c.ativo or c.usos >= c.usos_max or (c.expira_em is not null and c.expira_em <= now()) then
    raise exception 'Convite inválido, vencido ou já usado'; end if;
  if c.para_user is not null and c.para_user <> uid then
    raise exception 'Este convite foi liberado para outra pessoa'; end if;
  perform public._validar_cadastro(c.tipo, d);
  env := coalesce((d->>'envia')::boolean, c.tipo = 'contratante');
  rec := coalesce((d->>'recebe')::boolean, c.tipo = 'prestador');
  if exists (select 1 from public.perfis where documento = regexp_replace(d->>'documento','\D','','g')) then
    raise exception 'Já existe um cadastro com este CPF/CNPJ. Fale com o suporte do Soltou, Pegou.'; end if;
  insert into public.perfis (user_id, email, tipo, envia, recebe, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, convite)
  values (uid, lower(auth.email()), case when rec then 'prestador' else 'contratante' end, env, rec,
          coalesce(nullif(d->>'pessoa',''),'pf'), trim(d->>'nome'),
          regexp_replace(d->>'documento','\D','','g'), regexp_replace(d->>'telefone','\D','','g'),
          nullif(trim(d->>'cidade'),''),
          case when rec then d->>'veiculo' end,
          case when rec then upper(regexp_replace(d->>'placa','[^A-Za-z0-9]','','g')) end,
          case when rec then nullif(trim(d->>'modelo'),'') end,
          case when rec then nullif(d->>'cnh_validade','')::date end,
          c.codigo);
  insert into public.membros (user_id, email, papel, ativo) values (uid, lower(auth.email()), case when rec then 'prestador' else 'contratante' end, false)
  on conflict (user_id) do update set papel = excluded.papel, ativo = false, email = excluded.email;
  perform public._salvar_pix(uid, d);
  update public.convites set usos = usos + 1 where codigo = c.codigo;
  return c.tipo;
end $function$;
