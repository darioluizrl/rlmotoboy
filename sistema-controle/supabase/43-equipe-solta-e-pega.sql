-- 43 · Quem é da equipe (dono/admin) solta e pega serviço sem fazer o cadastro de motoboy/motorista
alter table public.perfis add column if not exists equipe boolean not null default false;

-- cria (ou ajusta o veículo) o perfil de trabalho do próprio administrador, já aprovado
create or replace function public.equipe_meu_perfil(p_veiculo text default 'moto')
returns text language plpgsql security definer set search_path to 'public' as $$
declare uid uuid := auth.uid(); m public.membros; p public.perfis; v text := coalesce(nullif(p_veiculo,''),'moto');
begin
  select * into m from public.membros where user_id = uid and ativo and removido_em is null and papel in ('dono','admin');
  if m.user_id is null then raise exception 'Só administradores podem usar esta opção'; end if;
  if v not in ('moto','carro','utilitario','caminhao') then raise exception 'Veículo inválido'; end if;
  select * into p from public.perfis where user_id = uid;
  if p.user_id is null then
    insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, veiculo, quer_veiculos,
                               status, aprovado_em, aprovado_por, envia, recebe, equipe)
    values (uid, lower(auth.email()), 'prestador', 'pf',
            coalesce(nullif(trim(m.nome),''), split_part(coalesce(auth.email(),'Equipe'),'@',1)),
            'EQUIPE-' || left(replace(uid::text,'-',''), 12),
            coalesce(nullif(regexp_replace(coalesce(m.telefone,''),'\D','','g'),''), '00000000000'),
            v, public._veic_compat(v), 'aprovado', now(), uid, true, true, true);
    return 'criado';
  end if;
  if not p.equipe then
    -- já tinha cadastro normal (ex.: o dono): só garante que solta e pega
    update public.perfis set envia = true, recebe = true, atualizado_em = now() where user_id = uid;
    return 'ok';
  end if;
  update public.perfis set veiculo = v, quer_veiculos = public._veic_compat(v), envia = true, recebe = true,
         status = 'aprovado', atualizado_em = now() where user_id = uid;
  return 'atualizado';
end $$;
revoke all on function public.equipe_meu_perfil(text) from public, anon;
grant execute on function public.equipe_meu_perfil(text) to authenticated;
