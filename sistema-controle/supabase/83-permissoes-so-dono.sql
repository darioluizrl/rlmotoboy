-- 83 · Tela de permissões dos administradores: só o dono
--
--  Antes (77): além do dono, um admin com "gerenciar_admins" marcado podia ver a lista de
--  permissões e mudar as dos outros admins. Agora só o dono lê e altera permissões.
--  A chave "gerenciar_admins" continua aceita (a coluna ainda existe na tela), mas não
--  dá mais nenhum acesso.
--
--  Também fecha a leitura direta da coluna membros.permissoes: a política membros_ver
--  deixa admin ler as linhas de membros, então um admin conseguia pedir
--  select=permissoes pela API. O app não lê essa coluna direto (só por permissoes_admins
--  e tem_permissao, que rodam como dono da função e continuam funcionando).

create or replace function public.permissoes_admins()
 returns table(user_id uuid, email text, ativo boolean, permissoes jsonb)
 language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_dono() then
    raise exception 'Só o dono pode ver as permissões dos administradores'; end if;
  return query
    select m.user_id, m.email, m.ativo, m.permissoes
    from public.membros m where m.papel = 'admin' order by m.criado_em asc;
end $function$;

create or replace function public.definir_permissao(p_user uuid, p_chave text, p_valor boolean)
 returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_dono() then
    raise exception 'Só o dono pode alterar as permissões dos administradores'; end if;
  if p_chave not in ('ver_membros','ver_painel','ver_financeiro','ver_ocorrencias','gerenciar_admins') then
    raise exception 'Permissão desconhecida';
  end if;
  if not exists (select 1 from public.membros where user_id = p_user and papel = 'admin') then
    raise exception 'Só dá para configurar permissões de administradores'; end if;
  update public.membros set permissoes = jsonb_set(coalesce(permissoes,'{}'::jsonb), array[p_chave], to_jsonb(p_valor))
  where user_id = p_user;
end $function$;

revoke all on function public.permissoes_admins() from public, anon;
revoke all on function public.definir_permissao(uuid, text, boolean) from public, anon;
grant execute on function public.permissoes_admins() to authenticated;
grant execute on function public.definir_permissao(uuid, text, boolean) to authenticated;

-- leitura de membros pela API: todas as colunas, menos permissoes
revoke select on public.membros from anon, authenticated;
grant select (user_id, email, papel, ativo, criado_em, removido_em, nome, telefone, visto_em)
  on public.membros to anon, authenticated;
