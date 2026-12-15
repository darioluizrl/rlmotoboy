-- 77 · Permissões individuais por admin (o dono decide o que cada admin enxerga)
--
--  Hoje "admin" é tudo-ou-nada. Isso adiciona uma camada de permissões, controlada
--  de verdade no servidor (RLS/funções), não só escondida na tela:
--    ver_membros      -> número/lista de membros e prestadores (listar_usuarios)
--    ver_painel       -> painel ao vivo / dashboard de andamento (adm_painel)
--    ver_financeiro   -> créditos, recargas e repasses (hoje só o dono vê; isso permite abrir para um admin)
--    ver_ocorrencias  -> ocorrências, chat de suporte e cadastro/documentos de prestadores
--    gerenciar_admins -> permissão especial: além do dono, quem tem essa pode configurar as
--                        permissões dos OUTROS admins (nunca a própria, nunca a do dono)
--
--  O dono sempre tem acesso a tudo, sempre. Um admin sem a chave marcada fica bloqueado
--  na função/visão correspondente (não é cosmético: a checagem é no Postgres).
--  Admins já existentes recebem, na migração, os 4 primeiros itens ligados (preserva o
--  que eles já viam antes) e "gerenciar_admins" desligado — o dono ajusta depois.

alter table public.membros add column if not exists permissoes jsonb not null default '{}'::jsonb;

update public.membros
set permissoes = '{"ver_membros":true,"ver_painel":true,"ver_financeiro":false,"ver_ocorrencias":true,"gerenciar_admins":false}'::jsonb
where papel = 'admin' and permissoes = '{}'::jsonb;

create or replace function public.tem_permissao(p_chave text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select (m.papel = 'dono')
           or (m.papel = 'admin' and m.ativo and coalesce((m.permissoes->>p_chave)::boolean, false))
    from public.membros m where m.user_id = auth.uid()
  ), false);
$$;
revoke all on function public.tem_permissao(text) from public, anon;
grant execute on function public.tem_permissao(text) to authenticated;

-- 1) ver_membros --------------------------------------------------------------
create or replace function public.listar_usuarios()
returns table (user_id uuid, email text, papel text, ativo boolean, liberado boolean, criado_em timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_dono() or public.tem_permissao('ver_membros')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
    select u.id, u.email::text, m.papel, coalesce(m.ativo,false), (m.user_id is not null), u.created_at
    from auth.users u left join public.membros m on m.user_id = u.id
    where not exists (select 1 from public.perfis p where p.user_id = u.id)
      and coalesce(m.papel,'') not in ('prestador','contratante')
    order by (m.user_id is not null), u.created_at desc;
end $$;

-- 2) ver_painel ---------------------------------------------------------------
create or replace function public.adm_painel(p_ini date, p_fim date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  if not (public.is_dono() or public.tem_permissao('ver_painel')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  with s as (
    select x.*, extract(epoch from (x.concluido_em - x.iniciado_em))/60 as dur_min,
           extract(epoch from (x.iniciado_em - greatest(x.criado_em, coalesce(x.agendado_para, x.criado_em))))/60 as espera_inicio_min,
           public._prazo_min(x) as prazo
    from public.servicos x
    where (x.criado_em at time zone 'America/Sao_Paulo')::date between coalesce(p_ini,'2000-01-01') and coalesce(p_fim,'2999-12-31')
  )
  select jsonb_build_object(
    'total', count(*),
    'aberto', count(*) filter (where status = 'aberto'),
    'aceito', count(*) filter (where status = 'aceito'),
    'em_andamento', count(*) filter (where status = 'em_andamento'),
    'concluido', count(*) filter (where status = 'concluido'),
    'cancelado', count(*) filter (where status = 'cancelado'),
    'no_prazo', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min <= prazo),
    'atrasado', count(*) filter (where status = 'concluido' and dur_min is not null and dur_min > prazo),
    'sem_tempo', count(*) filter (where status = 'concluido' and dur_min is null),
    'atrasado_agora', count(*) filter (where status = 'em_andamento' and iniciado_em is not null and now() - iniciado_em > make_interval(mins => prazo::int)),
    'tempo_medio_entrega', round(avg(dur_min) filter (where status = 'concluido' and dur_min > 0)),
    'tempo_medio_inicio', round(avg(espera_inicio_min) filter (where iniciado_em is not null and espera_inicio_min >= 0)),
    'km', coalesce(round(sum(km) filter (where status = 'concluido'), 1), 0),
    'valor', coalesce(sum(valor + coalesce(espera_valor,0)) filter (where status = 'concluido'), 0),
    'por_dia', coalesce((select jsonb_agg(d order by d->>'dia') from (
        select jsonb_build_object('dia', (criado_em at time zone 'America/Sao_Paulo')::date, 'soltos', count(*),
               'concluidos', count(*) filter (where status='concluido'), 'cancelados', count(*) filter (where status='cancelado'),
               'atrasados', count(*) filter (where status='concluido' and dur_min > prazo)) d
        from s group by (criado_em at time zone 'America/Sao_Paulo')::date) z), '[]'::jsonb),
    'por_veiculo', coalesce((select jsonb_object_agg(veiculo, n) from (select veiculo, count(*) n from s group by veiculo) v), '{}'::jsonb)
  ) into r from s;
  r := r || jsonb_build_object(
    'parados', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'veiculo',x.veiculo,'km',x.km,'valor',x.valor,
                'min', round(extract(epoch from now() - greatest(x.criado_em, coalesce(x.agendado_para,x.criado_em)))/60),
                'interessados',(select count(*) from public.candidaturas c where c.servico_id = x.id and c.status = 'ativa')) order by x.criado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por
              where x.status = 'aberto' and coalesce(x.agendado_para, x.criado_em) < now() - interval '10 minutes'), '[]'::jsonb),
    'atrasados_agora', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'numero',x.numero,'quem',coalesce(nullif(p.marca_nome,''),p.nome),'motoboy',m.nome,'tel_motoboy',m.telefone,
                'min', round(extract(epoch from now() - x.iniciado_em)/60), 'prazo', round(public._prazo_min(x))) order by x.iniciado_em)
              from public.servicos x left join public.perfis p on p.user_id = x.criado_por left join public.perfis m on m.user_id = x.pego_por
              where x.status = 'em_andamento' and x.iniciado_em is not null and now() - x.iniciado_em > make_interval(mins => public._prazo_min(x)::int)), '[]'::jsonb));
  return r;
end $function$;

-- 3) ver_financeiro -------------------------------------------------------------
drop policy if exists creditos_mov_ver on public.creditos_mov;
create policy creditos_mov_ver on public.creditos_mov for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_dono()) or (select public.tem_permissao('ver_financeiro')));

drop policy if exists recargas_pix_ver on public.recargas_pix;
create policy recargas_pix_ver on public.recargas_pix for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_dono()) or (select public.tem_permissao('ver_financeiro')));

-- 4) ver_ocorrencias (ocorrências + chat de suporte + cadastro/documentos) ------
drop policy if exists perfis_ver on public.perfis;
create policy perfis_ver on public.perfis for select to authenticated
  using (user_id = auth.uid() or public.is_dono() or (public.is_admin() and public.tem_permissao('ver_ocorrencias')));

drop policy if exists documentos_ver on public.documentos;
create policy documentos_ver on public.documentos for select to authenticated
  using (user_id = auth.uid() or public.is_dono() or (public.is_admin() and public.tem_permissao('ver_ocorrencias')));

drop policy if exists docs_storage_ver on storage.objects;
create policy docs_storage_ver on storage.objects for select to authenticated
  using (bucket_id = 'documentos' and ((storage.foldername(name))[1] = auth.uid()::text
         or public.is_dono() or (public.is_admin() and public.tem_permissao('ver_ocorrencias'))));

create or replace function public.ocorrencias_painel(p_q text default null, p_so_com boolean default false)
 returns table(user_id uuid, nome text, tipo text, telefone text, veiculo text, placa text, cadastro text,
               score int, total bigint, ano bigint, ultima timestamptz, ultimo_tipo text)
 language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
    select p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.tipo, p.telefone, p.veiculo, p.placa, p.status,
           public._score(p.user_id),
           count(o.id) filter (where o.removido_em is null),
           count(o.id) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days'),
           max(o.criado_em) filter (where o.removido_em is null),
           (select o2.tipo from public.ocorrencias o2 where o2.user_id = p.user_id and o2.removido_em is null
              order by o2.criado_em desc limit 1)
    from public.perfis p
    left join public.ocorrencias o on o.user_id = p.user_id
    where p.user_id is not null
      and (p_q is null or btrim(p_q) = '' or p.nome ilike '%'||btrim(p_q)||'%'
           or coalesce(p.marca_nome,'') ilike '%'||btrim(p_q)||'%'
           or coalesce(p.email,'') ilike '%'||btrim(p_q)||'%'
           or coalesce(p.placa,'') ilike '%'||btrim(p_q)||'%')
    group by p.user_id, coalesce(nullif(p.marca_nome,''), p.nome), p.tipo, p.telefone, p.veiculo, p.placa, p.status
    having (not p_so_com) or count(o.id) filter (where o.removido_em is null) > 0
    order by public._score(p.user_id) asc, max(o.criado_em) desc nulls last, 2;
end $function$;

create or replace function public.ocorrencias_de(p_user uuid)
 returns table(id uuid, tipo text, pontos int, descricao text, criado_em timestamptz, quem text,
               servico_id uuid, numero bigint, removido_em timestamptz, removido_motivo text, quem_removeu text)
 language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
    select o.id, o.tipo, o.pontos, o.descricao, o.criado_em,
           coalesce(nullif(pa.marca_nome,''), pa.nome, ma.email),
           o.servico_id, s.numero, o.removido_em, o.removido_motivo,
           coalesce(nullif(pr.marca_nome,''), pr.nome, mr.email)
    from public.ocorrencias o
    left join public.servicos s on s.id = o.servico_id
    left join public.perfis pa on pa.user_id = o.criado_por
    left join public.membros ma on ma.user_id = o.criado_por
    left join public.perfis pr on pr.user_id = o.removido_por
    left join public.membros mr on mr.user_id = o.removido_por
    where o.user_id = p_user
    order by o.criado_em desc;
end $function$;

create or replace function public.suporte_conversas()
 returns table(user_id uuid, nome text, tipo text, status text, telefone text, ultima text, ultima_em timestamptz, ultima_admin boolean, nao_lidas bigint)
 language plpgsql security definer set search_path to 'public'
as $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
  select c.user_id, p.nome, p.tipo, p.status, p.telefone, u.texto, u.criado_em, u.de_admin, c.nl
  from (select m.user_id, count(*) filter (where not m.de_admin and not m.lida) nl, max(m.id) ult from public.suporte_msgs m group by m.user_id) c
  join public.suporte_msgs u on u.id = c.ult
  left join public.perfis p on p.user_id = c.user_id
  order by (c.nl > 0) desc, u.criado_em desc limit 100;
end $function$;

create or replace function public.suporte_listar(p_user uuid default null::uuid, p_depois bigint default 0)
 returns table(id bigint, de_admin boolean, texto text, criado_em timestamptz, tipo text, midia text, atendente text)
 language plpgsql security definer set search_path to 'public'
as $function$
declare alvo uuid; adm boolean := public.is_dono() or public.tem_permissao('ver_ocorrencias');
begin
  if auth.uid() is null then raise exception 'Entre para conversar'; end if;
  if adm then
    alvo := p_user; if alvo is null then raise exception 'Escolha a conversa'; end if;
    update public.suporte_msgs m set lida = true where m.user_id = alvo and not m.de_admin and not m.lida;
  else
    alvo := auth.uid();
    update public.suporte_msgs m set lida = true where m.user_id = alvo and m.de_admin and not m.lida;
  end if;
  return query select m.id, m.de_admin, m.texto, m.criado_em, m.tipo, m.midia, m.atendente from public.suporte_msgs m
    where m.user_id = alvo and m.id > coalesce(p_depois,0) order by m.id limit 300;
end $function$;

create or replace function public.suporte_nao_lidas()
 returns integer language plpgsql security definer set search_path to 'public'
as $function$
begin
  if auth.uid() is null then return 0; end if;
  if public.is_dono() or public.tem_permissao('ver_ocorrencias') then
    return (select count(distinct m.user_id) from public.suporte_msgs m where not m.de_admin and not m.lida)::int;
  end if;
  return (select count(*) from public.suporte_msgs m where m.user_id = auth.uid() and m.de_admin and not m.lida)::int;
end $function$;

-- Observação: continuam exigindo só is_admin() (ação, não visão) — sem mudança:
-- ocorrencia_criar, ocorrencia_remover, ocorrencias_sincronizar, decidir_cadastro,
-- desbloquear_cadastro, liberar_usuario, bloquear_usuario.

-- 5) gerenciar_admins — quem pode mexer na permissão dos OUTROS admins ----------
create or replace function public.permissoes_admins()
returns table (user_id uuid, email text, ativo boolean, permissoes jsonb)
language plpgsql security definer set search_path = public as $$
begin
  if not (public.is_dono() or public.tem_permissao('gerenciar_admins')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
    select m.user_id, m.email, m.ativo, m.permissoes
    from public.membros m where m.papel = 'admin' order by m.criado_em asc;
end $$;

create or replace function public.definir_permissao(p_user uuid, p_chave text, p_valor boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_chave not in ('ver_membros','ver_painel','ver_financeiro','ver_ocorrencias','gerenciar_admins') then
    raise exception 'Permissão desconhecida';
  end if;
  -- só o dono pode conceder/retirar o poder de gerenciar os outros admins
  if p_chave = 'gerenciar_admins' and not public.is_dono() then
    raise exception 'Só o dono pode conceder esta permissão'; end if;
  if not (public.is_dono() or public.tem_permissao('gerenciar_admins')) then
    raise exception 'Você não tem permissão para fazer isso'; end if;
  if not exists (select 1 from public.membros where user_id = p_user and papel = 'admin') then
    raise exception 'Só dá para configurar permissões de administradores'; end if;
  if p_user = auth.uid() and not public.is_dono() then
    raise exception 'Você não pode alterar a própria permissão'; end if;
  update public.membros set permissoes = jsonb_set(coalesce(permissoes,'{}'::jsonb), array[p_chave], to_jsonb(p_valor))
  where user_id = p_user;
end $$;

revoke all on function public.permissoes_admins(), public.definir_permissao(uuid,text,boolean) from public, anon;
grant execute on function public.permissoes_admins(), public.definir_permissao(uuid,text,boolean) to authenticated;
