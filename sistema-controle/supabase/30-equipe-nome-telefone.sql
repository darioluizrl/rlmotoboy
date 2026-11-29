-- 30 · Equipe criada pelo dono: nome e telefone guardados no membro
--  (a conta é criada pela função equipe-criar, que roda no servidor com a chave de serviço)
alter table public.membros add column if not exists nome text;
alter table public.membros add column if not exists telefone text;

create or replace function public.cfg_usuarios()
 returns table(user_id uuid, email text, nome text, papel text, tipo text, ativo boolean, cadastro text, removido_em timestamptz, criado_em timestamptz, ultimo_acesso timestamptz, envia boolean, gestao boolean)
 language plpgsql security definer set search_path to 'public' as $function$
begin
  perform public._exige_dono();
  return query
    select u.id, u.email::text, coalesce(p.nome, m.nome), m.papel, p.tipo, coalesce(m.ativo,false), p.status,
           m.removido_em, u.created_at, u.last_sign_in_at, coalesce(p.envia,false), coalesce(p.gestao,false)
    from auth.users u
    left join public.membros m on m.user_id = u.id
    left join public.perfis  p on p.user_id = u.id
    order by (m.papel = 'dono') desc nulls last, u.created_at desc;
end $function$;
