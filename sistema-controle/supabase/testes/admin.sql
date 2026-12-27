-- testes/admin.sql · telas do admin para 10 mil usuários (89-admin.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84 → 87 (+ 89):
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/admin.sql
--  Tudo dentro de begin ... rollback. Cada linha "OK"/"FALHA" é um teste; com alguma FALHA termina com ERRO.
--  Sem a 89: falha (funções novas não existem, o mapa antigo põe "livre" antes de "em serviço", a sincronização de
--  ocorrências varre a história toda a cada chamada, infra_uso recusa o SQL Editor). Com a 89: tudo OK.
--  As versões de ANTES (lidas do banco espelho = produção de 26/12 + 84..87) ficam no esquema teste_admin_antigo
--  para provar que o resultado é o MESMO onde a regra não mudou.
\set ON_ERROR_STOP on
set client_min_messages = notice;
begin;
set local jit = off;
create function pg_temp.erro(q text) returns text language plpgsql as $$
begin execute q; return null; exception when others then return sqlerrm; end $$;
create function pg_temp.ok(nome text, passou boolean, info text default '') returns void language plpgsql as $$
begin
  if coalesce(passou, false) then raise notice 'OK     %', nome;
  else raise notice 'FALHA  % %', nome, coalesce(info, '');
       perform set_config('teste.falhas', coalesce(nullif(current_setting('teste.falhas', true), ''), '') || ' | ' || nome, false);
  end if;
end $$;
create function pg_temp.como(uid text) returns void language plpgsql as $$
begin
  if uid is null then perform set_config('request.jwt.claims', '', false); perform set_config('request.jwt.claim.sub', '', false);
  else perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false); end if;
end $$;
create function pg_temp.v(q text) returns jsonb language plpgsql as $$
declare r jsonb; begin execute q into r; return r; exception when others then return to_jsonb('ERRO: ' || sqlerrm); end $$;
create function pg_temp.tem(f text) returns boolean language sql as $$ select to_regprocedure(f) is not null $$;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ versões de antes
create schema teste_admin_antigo;
grant usage on schema teste_admin_antigo to authenticated;
CREATE OR REPLACE FUNCTION teste_admin_antigo.adm_creditos()
 RETURNS TABLE(user_id uuid, nome text, telefone text, papel text, saldo numeric, comprados numeric, usados numeric, ultimo timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.adm_motoboys()
 RETURNS TABLE(user_id uuid, nome text, veiculo text, placa text, telefone text, lat double precision, lon double precision, atualizado_em timestamp with time zone, situacao text, servico_numero bigint, servico_id uuid, rastreio_ver text, agora timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    with srv as (
      select distinct on (s.pego_por) s.pego_por, s.id, s.numero, s.status, s.rastreio_ver
      from public.servicos s where s.status in ('aceito','em_andamento') and s.pego_por is not null
      order by s.pego_por, (s.status = 'em_andamento') desc, s.atualizado_em desc
    ), pos as (
      select p.user_id, p.nome, p.veiculo, p.placa, p.telefone,
             case when r.atualizado_em is not null and r.atualizado_em > coalesce(l.atualizado_em,'-infinity') then r.lat else l.lat end as lat,
             case when r.atualizado_em is not null and r.atualizado_em > coalesce(l.atualizado_em,'-infinity') then r.lon else l.lon end as lon,
             greatest(l.atualizado_em, r.atualizado_em) as quando,
             srv.status as sst, srv.numero, srv.id as sid, srv.rastreio_ver
      from public.perfis p
      join public.membros m on m.user_id = p.user_id and m.ativo and m.removido_em is null
      left join public.localizacoes l on l.user_id = p.user_id
      left join srv on srv.pego_por = p.user_id
      left join public.rastreios r on r.token_ver = srv.rastreio_ver
      where p.recebe and p.status = 'aprovado' and (p.disponivel or srv.status is not null)
    )
    select pos.user_id, pos.nome, pos.veiculo, pos.placa, pos.telefone, pos.lat, pos.lon, pos.quando,
           case when pos.sst = 'em_andamento' then 'em_servico' when pos.sst = 'aceito' then 'escolhido' else 'livre' end,
           pos.numero, pos.sid, pos.rastreio_ver, now()
    from pos
    where pos.lat is not null and (pos.quando > now() - interval '15 minutes' or pos.sst is not null)
    order by 9 desc, pos.nome;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.cfg_usuarios()
 RETURNS TABLE(user_id uuid, email text, nome text, papel text, tipo text, ativo boolean, cadastro text, removido_em timestamp with time zone, criado_em timestamp with time zone, ultimo_acesso timestamp with time zone, envia boolean, gestao boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform public._exige_dono();
  return query
    select u.id, u.email::text, coalesce(p.nome, m.nome), m.papel, p.tipo, coalesce(m.ativo,false), p.status,
           m.removido_em, u.created_at, u.last_sign_in_at, coalesce(p.envia,false), coalesce(p.gestao,false)
    from auth.users u
    left join public.membros m on m.user_id = u.id
    left join public.perfis  p on p.user_id = u.id
    order by (m.papel = 'dono') desc nulls last, u.created_at desc;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.comunicados_adm()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k_envia int; k_recebe int; k_todos int;
begin
  if not public._sou_adm() then return '[]'::jsonb; end if;
  select count(*) into k_envia from public.perfis p where p.user_id is not null and coalesce(p.envia, p.tipo = 'contratante');
  select count(*) into k_recebe from public.perfis p where p.user_id is not null and coalesce(p.recebe, p.tipo = 'prestador');
  select count(distinct u) into k_todos from (select user_id u from public.perfis where user_id is not null
                                              union select user_id from public.membros where ativo and removido_em is null and user_id is not null) x;
  return coalesce((select jsonb_agg(x order by (x->>'id')::bigint) from (
    select jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'status',c.status,'criado_em',c.criado_em,'destino',c.destino,
      'para', case c.destino when 'usuario' then public._nome_de(c.destino_user) when 'envia' then 'Quem envia' when 'recebe' then 'Quem recebe' else 'Todos' end,
      'meu', c.criado_por = auth.uid(), 'por', public._nome_de(c.criado_por),
      'decidido_por', case when c.decidido_por is null then null else public._nome_de(c.decidido_por) end,
      'lidos', (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id),
      'total', case c.destino when 'usuario' then 1 when 'envia' then k_envia when 'recebe' then k_recebe else k_todos end) x
    from (select * from public.comunicados order by id desc limit 60) c) t), '[]'::jsonb);
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.listar_usuarios()
 RETURNS TABLE(user_id uuid, email text, papel text, ativo boolean, liberado boolean, criado_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_membros')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
    select u.id, u.email::text, m.papel, coalesce(m.ativo,false), (m.user_id is not null), u.created_at
    from auth.users u left join public.membros m on m.user_id = u.id
    where not exists (select 1 from public.perfis p where p.user_id = u.id)
      and coalesce(m.papel,'') not in ('prestador','contratante')
    order by (m.user_id is not null), u.created_at desc;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.ocorrencias_painel(p_q text DEFAULT NULL::text, p_so_com boolean DEFAULT false, p_so_online boolean DEFAULT false)
 RETURNS TABLE(user_id uuid, nome text, email text, papel text, cadastro text, telefone text, veiculo text, placa text, score integer, total bigint, ano bigint, ultima timestamp with time zone, ultimo_tipo text, visto_em timestamp with time zone, online boolean, entrou_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  perform teste_admin_antigo.ocorrencias_sincronizar();
  return query
  with gente as (
    select u.id, u.created_at, lower(u.email) as email,
           p.user_id is not null as tem_perfil, p.tipo, p.status as cad, p.nome as pnome, p.marca_nome,
           p.telefone, p.veiculo, p.placa,
           m.papel, m.ativo, m.removido_em,
           greatest(p.visto_em, m.visto_em, l.atualizado_em) as visto
    from auth.users u
    left join public.perfis p on p.user_id = u.id
    left join public.membros m on m.user_id = u.id
    left join public.localizacoes l on l.user_id = u.id
  )
  select g.id,
         coalesce(nullif(g.marca_nome,''), g.pnome, split_part(g.email,'@',1)),
         g.email,
         case when g.tem_perfil then g.tipo
              when g.papel in ('dono','admin','funcionario','orcamento') then 'equipe'
              else 'acesso' end,
         case when g.tem_perfil then g.cad when g.removido_em is not null then 'removido'
              when g.papel is not null and not g.ativo then 'bloqueado' else null end,
         g.telefone, g.veiculo, g.placa,
         public._score(g.id),
         count(o.id) filter (where o.removido_em is null),
         count(o.id) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days'),
         max(o.criado_em) filter (where o.removido_em is null),
         (select o2.tipo from public.ocorrencias o2 where o2.user_id = g.id and o2.removido_em is null
            order by o2.criado_em desc limit 1),
         g.visto,
         g.visto > now() - interval '3 minutes',
         g.created_at
  from gente g
  left join public.ocorrencias o on o.user_id = g.id
  where (p_q is null or btrim(p_q) = ''
         or coalesce(g.pnome,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.marca_nome,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.email,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.placa,'') ilike '%'||btrim(p_q)||'%')
    and (not p_so_online or g.visto > now() - interval '3 minutes')
  group by g.id, g.created_at, g.email, g.tem_perfil, g.tipo, g.cad, g.pnome, g.marca_nome,
           g.telefone, g.veiculo, g.placa, g.papel, g.ativo, g.removido_em, g.visto
  having (not p_so_com) or count(o.id) filter (where o.removido_em is null) > 0
  order by (g.visto > now() - interval '3 minutes') desc,
           public._score(g.id) asc, max(o.criado_em) desc nulls last, 2;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.ocorrencias_sincronizar()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := 0; r record;
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;

  -- empresa que passou das 23:59 sem o motoboy confirmar o recebimento
  for r in
    select s.id, s.numero, s.criado_por, s.valor
    from public.servicos s
    where s.status = 'concluido' and s.excluido_em is null and s.recebido_em is null
      and s.pag_liberado_em is null and s.concluido_em is not null
      and now() > public._pag_prazo(s.concluido_em)
  loop
    perform public._ocorrencia_auto(r.criado_por, 'pagamento', -15,
      'Passou das 23:59 do dia da entrega sem o motoboy confirmar o recebimento (serviço #'||r.numero||').', r.id);
    n := n + 1;
  end loop;

  -- entrega concluída depois do prazo combinado
  for r in
    select s.id, s.numero, s.pego_por, s.prazo_ate, s.concluido_em
    from public.servicos s
    where s.status = 'concluido' and s.excluido_em is null and s.pego_por is not null
      and s.prazo_ate is not null and s.concluido_em > s.prazo_ate
  loop
    perform public._ocorrencia_auto(r.pego_por, 'atraso', -5,
      'Entrega concluída depois do prazo combinado (serviço #'||r.numero||').', r.id);
    n := n + 1;
  end loop;

  return n;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.suporte_conversas()
 RETURNS TABLE(user_id uuid, nome text, tipo text, status text, telefone text, ultima text, ultima_em timestamp with time zone, ultima_admin boolean, nao_lidas bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
  select c.user_id, p.nome, p.tipo, p.status, p.telefone, u.texto, u.criado_em, u.de_admin, c.nl
  from (select m.user_id, count(*) filter (where not m.de_admin and not m.lida) nl, max(m.id) ult from public.suporte_msgs m group by m.user_id) c
  join public.suporte_msgs u on u.id = c.ult
  left join public.perfis p on p.user_id = c.user_id
  order by (c.nl > 0) desc, u.criado_em desc limit 100;
end $function$
;
CREATE OR REPLACE FUNCTION teste_admin_antigo.suporte_nao_lidas()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null then return 0; end if;
  if public.is_dono() or public.tem_permissao('ver_ocorrencias') then
    return (select count(distinct m.user_id) from public.suporte_msgs m where not m.de_admin and not m.lida)::int;
  end if;
  return (select count(*) from public.suporte_msgs m where m.user_id = auth.uid() and m.de_admin and not m.lida)::int;
end $function$
;

-- ------------------------------------------------------------------ dados inventados
-- dono, admin COM permissões, admin SEM permissões, loja, 1.200 motoboys, 300 lojas, 50 que só criaram o acesso
set local session_replication_role = replica;   -- semeadura sem gatilhos (créditos/avisos); o suporte é semeado depois, com gatilho
insert into auth.users (id, email, created_at, last_sign_in_at)
  select ('d9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'dono9' || g || '@teste.invalid', now() - interval '400 days', now() from generate_series(1, 1) g
  union all select ('a9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'adm9.' || g || '@teste.invalid', now() - interval '300 days', now() from generate_series(1, 2) g
  union all select ('b9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'moto9.' || g || '@teste.invalid', now() - (g || ' hours')::interval, now() - (g || ' minutes')::interval from generate_series(1, 1800) g
  union all select ('c9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'loja9.' || g || '@teste.invalid', now() - (g || ' days')::interval, null from generate_series(1, 300) g
  union all select ('e9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'acesso9.' || g || '@teste.invalid', now() - (g || ' minutes')::interval, null from generate_series(1, 50) g;
insert into public.membros (user_id, email, papel, ativo, permissoes, nome, removido_em)
  select ('d9000000-0000-0000-0000-000000000001')::uuid, 'dono9.1@teste.invalid', 'dono', true, '{}'::jsonb, 'Dono Nove', null::timestamptz
  union all select ('a9000000-0000-0000-0000-000000000001')::uuid, 'adm9.1@teste.invalid', 'admin', true, '{"ver_ocorrencias":true,"ver_membros":true,"ver_painel":true}', 'Admin Com', null
  union all select ('a9000000-0000-0000-0000-000000000002')::uuid, 'adm9.2@teste.invalid', 'admin', true, '{}', 'Admin Sem', null
  union all select ('b9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'moto9.' || g || '@teste.invalid', 'prestador', g % 97 <> 0, '{}', null, case when g % 211 = 0 then now() - interval '3 days' end from generate_series(1, 1800) g
  union all select ('c9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'loja9.' || g || '@teste.invalid', 'contratante', true, '{}', null, null from generate_series(1, 300) g
  union all select ('e9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'acesso9.' || g || '@teste.invalid', 'funcionario', g % 3 <> 0, '{}', null, null from generate_series(1, 10) g;
insert into public.convites (codigo, tipo, descricao, usos_max) values ('CV9-TESTE', 'prestador', 'convite do teste', 1000), ('CV9-OUTRO', 'contratante', 'outro', 10);
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status, envia, recebe,
                           disponivel, disponivel_em, pix_tipo, pix_chave, pix_nome, pix_banco, convite, criado_em, atualizado_em, aprovado_por, aprovado_em,
                           marca_nome, marca_logo, isento, equipe, visto_em)
  select ('b9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'moto9.' || g || '@teste.invalid', 'prestador', case when g % 13 = 0 then 'pj' else 'pf' end,
         case when g % 401 = 0 then ' ' else 'Moto Nove ' || g end, lpad((900000 + g)::text, 11, '0'), case when g % 59 = 0 then '1190' else '119' || lpad(g::text, 8, '0') end,
         case when g % 61 = 0 then null else 'São Paulo' end, case when g % 17 = 0 then 'carro' when g % 89 = 0 then 'caminhao' when g % 101 = 0 then null else 'moto' end,
         case when g % 71 = 0 then null else 'TST' || lpad(g::text, 4, '0') end, case when g % 73 = 0 then null else 'Modelo' end,
         case when g % 79 = 0 then null when g % 83 = 0 then current_date - 5 else current_date + 300 end,
         case when g <= 10 then 'aprovado' else (array['aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','aprovado','pendente','recusado','bloqueado'])[1 + g % 14] end, g % 19 = 0, true,
         true, now() - interval '1 hour', 'email', case when g % 31 = 0 then null else 'chave' || g end, case when g % 37 = 0 then null else 'Titular' end,
         case when g % 41 = 0 then '' else 'Banco' end, case when g % 3 = 0 then 'CV9-TESTE' end, now() - (g || ' minutes')::interval, now() - (g || ' minutes')::interval,
         case when g % 5 = 0 then 'a9000000-0000-0000-0000-000000000001'::uuid when g % 7 = 0 then 'e9000000-0000-0000-0000-000000000009'::uuid end, now() - interval '1 day',
         null, null, g % 23 = 0, g = 1199, now() - (g || ' minutes')::interval
  from generate_series(1, 1800) g
  union all
  select ('c9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'loja9.' || g || '@teste.invalid', 'contratante', case when g % 2 = 0 then 'pj' else 'pf' end,
         'Loja Nove ' || g, lpad((800000 + g)::text, 11, '0'), '118' || lpad(g::text, 8, '0'), 'Santo André', null, null, null, null,
         case when g % 9 = 0 then 'pendente' else 'aprovado' end, true, g % 11 = 0, false, null, 'email', 'pix' || g, 'Titular', 'Banco',
         case when g % 4 = 0 then 'CV9-OUTRO' end, now() - (g || ' hours')::interval, now(), null, null,
         case when g % 5 = 0 then 'Marca ' || g end, case when g % 5 = 0 then 'data:image/png;base64,' || repeat('Q', 60000) end, false, false, now() - interval '2 days'
  from generate_series(1, 300) g;
insert into public.documentos (user_id, tipo, caminho)
  select p.user_id, t, p.user_id || '/' || t || '.jpg' from public.perfis p
  cross join lateral unnest(case when p.recebe then array['selfie','cnh','crlv','antt','cnpj','outro'] else array['selfie','cnh','cnpj','comprovante'] end) with ordinality u(t, i)
  where p.email like '%9.%@teste.invalid' and abs(hashtext(p.user_id::text || t)) % 100 < 80;
insert into public.localizacoes (user_id, lat, lon, atualizado_em)
  select ('b9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, -23.55 + (g % 40) * 0.003, -46.63 + (g % 30) * 0.003,
         case when g % 10 = 0 then now() - interval '30 minutes' else now() - ((g % 50) || ' seconds')::interval end
  from generate_series(1, 1800) g;
-- fretes: 3 em andamento + 2 aceitos (motos 1..5), 600 concluídos na história (100 sem baixa e vencidos, 80 entregues depois do prazo)
insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em, iniciado_em, concluido_em,
                             recebido_em, pago_em, prazo_ate, forma_pag, valor_inicial, rastreio_ver)
  select ('c9000000-0000-0000-0000-' || lpad((1 + g % 300)::text, 12, '0'))::uuid, '{"e":"Rua Teste","la":-23.55,"lo":-46.63}'::jsonb, '[{"e":"Av Teste","la":-23.56,"lo":-46.64}]'::jsonb,
         5, 30, 'moto', 20 + g % 10, case when g <= 3 then 'em_andamento' else 'aceito' end, ('b9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid,
         now() - interval '30 minutes', now() - interval '5 minutes', case when g <= 3 then now() - interval '20 minutes' end, null::timestamptz, null::timestamptz, null::timestamptz, null::timestamptz, 'pix', 20, null::text
  from generate_series(1, 5) g
  union all
  select ('c9000000-0000-0000-0000-' || lpad((1 + g % 300)::text, 12, '0'))::uuid, '{"e":"Rua Velha","la":-23.55,"lo":-46.63}'::jsonb, '[{"e":"Av Velha","la":-23.56,"lo":-46.64}]'::jsonb,
         3 + g % 7, 30, 'moto', 15 + g % 20, 'concluido', ('b9000000-0000-0000-0000-' || lpad((10 + g % 1000)::text, 12, '0'))::uuid,
         now() - ((g * 3) || ' hours')::interval, now() - ((g * 3) || ' hours')::interval, now() - ((g * 3) || ' hours')::interval - interval '30 minutes',
         now() - ((g * 3) || ' hours')::interval + interval '40 minutes',
         case when g % 6 = 0 then null else now() - ((g * 3) || ' hours')::interval + interval '2 hours' end, null,
         case when g % 7 = 0 then now() - ((g * 3) || ' hours')::interval + interval '20 minutes' end, 'pix', 15, null
  from generate_series(1, 600) g;
insert into public.creditos_mov (user_id, tipo, creditos, valor, criado_em)
  select p.user_id, 'recarga', 10, 7.5, now() - interval '9 days' from public.perfis p where p.email like '%9.%@teste.invalid' and p.status = 'aprovado' and abs(hashtext(p.user_id::text)) % 3 = 0
  union all select p.user_id, 'debito', -1, null, now() - ((abs(hashtext(p.user_id::text)) % 1000) || ' minutes')::interval from public.perfis p where p.email like '%9.%@teste.invalid' and p.status = 'aprovado';
insert into public.comunicados (titulo, texto, criado_por, criado_em, status, destino, destino_user, decidido_por)
  select 'C' || g, 'Texto ' || g, case when g % 2 = 0 then 'd9000000-0000-0000-0000-000000000001'::uuid else 'a9000000-0000-0000-0000-000000000001'::uuid end,
         now() - ((10 - g) || ' hours')::interval, case when g >= 8 then 'pendente' else 'aprovado' end, (array['todos','envia','recebe','usuario'])[1 + g % 4],
         case when g % 4 = 3 then 'b9000000-0000-0000-0000-000000000007'::uuid end,
         case when g < 8 then case when g % 2 = 0 then 'a9000000-0000-0000-0000-000000000001'::uuid else 'd9000000-0000-0000-0000-000000000001'::uuid end end
  from generate_series(1, 9) g;
insert into public.comunicados_lidos (comunicado_id, user_id, lido_em)
  select c.id, p.user_id, now() - interval '1 hour' from public.comunicados c join public.perfis p on true
  where c.titulo ~ '^C[0-9]$' and c.status = 'aprovado' and p.email like '%9.%@teste.invalid' and abs(hashtext(c.id || p.user_id::text)) % 3 = 0;
set local session_replication_role = origin;
-- suporte (com o gatilho ligado): 150 conversas, 5 a 10 mensagens cada, 12 com mensagem não lida
insert into public.suporte_msgs (user_id, autor, de_admin, texto, criado_em, lida)
  select u, u, (k % 2 = 1), 'msg ' || g || '.' || k, now() - ((g * 37 + (10 - k) * 3) || ' minutes')::interval, not (g <= 12 and k = 2)
  from generate_series(1, 150) g cross join generate_series(1, 5 + g % 6) k
  cross join lateral (select ('b9000000-0000-0000-0000-' || lpad((20 + g)::text, 12, '0'))::uuid u) x
  order by g, k desc;
analyze public.perfis; analyze public.servicos; analyze public.documentos; analyze public.suporte_msgs;

-- ================================================================== P  permissões
select pg_temp.ok('P  funções novas existem (89)',
  pg_temp.tem('public.adm_cadastros(text,text,text,integer,integer,text,uuid)') and pg_temp.tem('public.adm_creditos_pag(text,text,integer,integer)')
  and pg_temp.tem('public.cfg_usuarios_pag(text,text,integer,integer)') and pg_temp.tem('public.listar_usuarios_pag(text,integer,integer)')
  and pg_temp.tem('public.adm_ranking_pag(date,date,date,date,text,integer,boolean)') and pg_temp.tem('public.ocorrencias_painel_pag(text,boolean,boolean,integer,integer)')
  and pg_temp.tem('public.comunicados_pendentes_adm()') and pg_temp.tem('public.adm_motoboys_v2(timestamp with time zone,integer,uuid[])')
  and pg_temp.tem('public.gestao_servicos_json(date,date)') and pg_temp.tem('public.infra_uso(text)'));
select pg_temp.ok('P  anon não executa nenhuma função do admin; logado executa as de tela',
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
              and p.proname in ('adm_cadastros','adm_creditos_pag','cfg_usuarios_pag','listar_usuarios_pag','adm_ranking_pag','ocorrencias_painel_pag',
                                'comunicados_pendentes_adm','adm_motoboys_v2','gestao_servicos_json','infra_uso','adm_motoboys','ocorrencias_sincronizar',
                                'ocorrencias_painel','comunicados_adm','suporte_conversas','suporte_nao_lidas')
              and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute'))));
select pg_temp.ok('P  internas (_cad_falta, _cad_tipo_tem, _ocorrencias_sinc, _ocorrencias_gente, _adm_motoboys_base, _tg_suporte_ult) fechadas',
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
              and p.proname in ('_cad_falta','_cad_tipo_tem','_ocorrencias_sinc','_ocorrencias_gente','_adm_motoboys_base','_tg_suporte_ult')
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')))
  and pg_temp.tem('public._ocorrencias_sinc(boolean)'));
select pg_temp.ok('P  tabelas internas (adm_ajustes, comunicados_contagem, suporte_conversas_ult) sem acesso para anon/logado',
  to_regclass('public.adm_ajustes') is not null and to_regclass('public.comunicados_contagem') is not null and to_regclass('public.suporte_conversas_ult') is not null
  and not exists (select 1 from unnest(array['public.adm_ajustes','public.comunicados_contagem','public.suporte_conversas_ult']) t, unnest(array['anon','authenticated']) r
                  where has_table_privilege(r, t, 'select') or has_table_privilege(r, t, 'insert') or has_table_privilege(r, t, 'update')));
set role authenticated;
select pg_temp.como('b9000000-0000-0000-0000-000000000001');   -- motoboy
select pg_temp.ok('P  motoboy NÃO lê nenhuma lista do admin',
  pg_temp.erro($q$select public.adm_cadastros()$q$) is not null and pg_temp.erro($q$select public.adm_creditos_pag()$q$) is not null
  and pg_temp.erro($q$select public.cfg_usuarios_pag()$q$) is not null and pg_temp.erro($q$select public.listar_usuarios_pag()$q$) is not null
  and pg_temp.erro($q$select public.adm_ranking_pag(null, null)$q$) is not null and pg_temp.erro($q$select public.ocorrencias_painel_pag()$q$) is not null
  and pg_temp.erro($q$select public.adm_motoboys_v2(null)$q$) is not null and pg_temp.erro($q$select public.infra_uso('pro')$q$) is not null
  and pg_temp.erro($q$select public.ocorrencias_sincronizar()$q$) is not null and coalesce(pg_temp.v($q$select to_jsonb(public.comunicados_pendentes_adm())$q$), '0') = '0');
select pg_temp.como('a9000000-0000-0000-0000-000000000002');   -- admin SEM permissões
select pg_temp.ok('P  admin sem permissão: créditos, usuários e infra só do dono; ocorrências pedem a permissão',
  pg_temp.erro($q$select public.adm_creditos_pag()$q$) ~ 'dono' and pg_temp.erro($q$select public.cfg_usuarios_pag()$q$) ~ 'dono'
  and pg_temp.erro($q$select public.infra_uso('free')$q$) ~ 'dono' and pg_temp.erro($q$select public.ocorrencias_painel_pag()$q$) ~ 'permissão'
  and pg_temp.erro($q$select public.listar_usuarios_pag()$q$) ~ 'permissão');
select pg_temp.ok('P  admin sem ver_ocorrencias vê na lista de cadastros só o que a política perfis_ver deixa (nada dos outros)',
  (pg_temp.v($q$select public.adm_cadastros()$q$)->>'total')::int = (select count(*) from public.perfis));   -- aqui o select em perfis passa pela política
select pg_temp.como('a9000000-0000-0000-0000-000000000001');   -- admin COM permissões
select pg_temp.ok('P  admin com permissões lê cadastros, ranking, ocorrências, mapa',
  pg_temp.erro($q$select public.adm_cadastros()$q$) is null and pg_temp.erro($q$select public.adm_ranking_pag(null, null)$q$) is null
  and pg_temp.erro($q$select public.ocorrencias_painel_pag()$q$) is null and pg_temp.erro($q$select public.adm_motoboys_v2(null)$q$) is null
  and pg_temp.erro($q$select public.listar_usuarios_pag()$q$) is null);
reset role;

-- ================================================================== G2/G3 Cadastros
set role authenticated; select pg_temp.como('d9000000-0000-0000-0000-000000000001');   -- dono
select set_config('teste.cad', pg_temp.v($q$select public.adm_cadastros(null, null, null, 50, 0)$q$)::text, false);
select pg_temp.ok('G2 cadastros: total = todos os perfis (passa de 1.000, sem corte)',
  (current_setting('teste.cad')::jsonb->>'total')::int = (select count(*) from public.perfis) and (select count(*) from public.perfis) > 1000,
  current_setting('teste.cad')::jsonb->>'total');
select pg_temp.ok('G2 cadastros: página de 50 e KPIs batem com a tabela',
  jsonb_array_length(current_setting('teste.cad')::jsonb->'linhas') = 50
  and (current_setting('teste.cad')::jsonb#>>'{kpis,pendente}')::int = (select count(*) from public.perfis where status = 'pendente')
  and (current_setting('teste.cad')::jsonb#>>'{kpis,bloqueado}')::int = (select count(*) from public.perfis where status = 'bloqueado')
  and (current_setting('teste.cad')::jsonb#>>'{convites,CV9-TESTE}')::int = (select count(*) from public.perfis where convite = 'CV9-TESTE'));
select pg_temp.ok('G2 cadastros: as páginas (500 por vez) cobrem todo mundo sem repetir, em ordem de cadastro',
  (select count(distinct l->>'user_id') = (select count(*) from public.perfis) and count(*) = (select count(*) from public.perfis)
   from generate_series(0, 5) pg, jsonb_array_elements(pg_temp.v(format($q$select public.adm_cadastros(null,null,null,500,%s)$q$, pg * 500))->'linhas') l));
select pg_temp.ok('G2 cadastros: filtro "aguardando" e tipo "motorista" feitos no banco',
  (pg_temp.v($q$select public.adm_cadastros(null, null, 'pendente', 50, 0)$q$)->>'total')::int = (select count(*) from public.perfis where status = 'pendente')
  and (pg_temp.v($q$select public.adm_cadastros(null, 'motorista', null, 50, 0)$q$)->>'total')::int = (select count(*) from public.perfis where recebe and not equipe and veiculo is not null and veiculo <> 'moto')
  and (pg_temp.v($q$select public.adm_cadastros(null, 'equipe', null, 50, 0)$q$)->>'total')::int = 1);
select pg_temp.ok('G2 cadastros: busca por nome, placa e telefone no banco',
  (pg_temp.v($q$select public.adm_cadastros('Moto Nove 1111', null, null, 50, 0)$q$)->>'total')::int = 1
  and (pg_temp.v($q$select public.adm_cadastros('tst-0042', null, null, 50, 0)$q$)->>'total')::int = 1
  and (pg_temp.v($q$select public.adm_cadastros('11800000017', null, null, 50, 0)$q$)->>'total')::int = 1,
  (pg_temp.v($q$select public.adm_cadastros('Moto Nove 1111', null, null, 50, 0)$q$)->>'total') || '/' || (pg_temp.v($q$select public.adm_cadastros('tst-0042', null, null, 50, 0)$q$)->>'total')
  || '/' || (pg_temp.v($q$select public.adm_cadastros('11800000017', null, null, 50, 0)$q$)->>'total'));
select pg_temp.ok('G3 cadastros: nunca manda marca_logo nem chave PIX; linha pequena mesmo com logo de 60 KB',
  current_setting('teste.cad')::jsonb::text !~ 'data:image' and current_setting('teste.cad')::jsonb::text !~ 'pix_chave'
  and octet_length(pg_temp.v($q$select public.adm_cadastros(null, 'empresa', null, 50, 0)$q$)::text) < 60000);
select pg_temp.ok('G3 cadastros: um cadastro só (detalhe) e "quem entrou" de um convite',
  jsonb_array_length(pg_temp.v($q$select public.adm_cadastros(p_user := 'b9000000-0000-0000-0000-000000000005')$q$)->'linhas') = 1
  and (pg_temp.v($q$select public.adm_cadastros(p_user := 'b9000000-0000-0000-0000-000000000005')$q$)->'kpis') = 'null'::jsonb
  and (pg_temp.v($q$select public.adm_cadastros(p_convite := 'CV9-TESTE', p_limite := 1000)$q$)->>'total')::int = (select count(*) from public.perfis where convite = 'CV9-TESTE'));
select pg_temp.ok('G3 cadastros: "liberado por" vem com o nome do membro (ou "administrador" quando não é membro)',
  (select bool_and(case when l->>'aprovado_por' = 'a9000000-0000-0000-0000-000000000001' then l->>'liberou' = 'Admin Com'
                        when l->>'aprovado_por' = 'e9000000-0000-0000-0000-000000000009' then l->>'liberou' = 'acesso9.9@teste.invalid'
                        when l->>'aprovado_por' is null then l->'liberou' = 'null'::jsonb else true end)
   from jsonb_array_elements(pg_temp.v($q$select public.adm_cadastros(null,null,null,500,0)$q$)->'linhas') l));
reset role;
-- o que falta: a regra do navegador (cadFaltando) é conferida linha a linha no node por testes/admin-falta.mjs;
-- aqui, os casos de borda escritos à mão
select pg_temp.ok('G3 falta: moto sem placa/modelo/CNH vencida/PIX sem banco e sem CRLV',
  public._cad_falta(true, false, 'pf', false, 'Fulano', '12345678901', '11912345678', 'SP', 'moto', '', null, current_date - 1, 'chave', 'Fulano', '', array['selfie','cnh'])
  = array['Placa','Modelo do veículo','CNH vencida','Banco do PIX','Documento do veículo']);
select pg_temp.ok('G3 falta: empresa PJ sem nada; equipe nunca tem pendência',
  public._cad_falta(false, true, 'pj', false, ' ', '123', '11', null, null, null, null, null, null, null, null, null)
  = array['Nome','CNPJ','WhatsApp','Cidade','Chave PIX','Selfie','Documento com foto do responsável','Cartão CNPJ ou contrato social']
  and public._cad_falta(true, false, 'pf', true, '', '', '', '', null, null, null, null, null, null, null, null) = '{}'::text[]);
select pg_temp.ok('G3 falta: caminhão pede ANTT; moto PJ que só pega não precisa do CNPJ; PJ que pega e solta precisa',
  public._cad_falta(true, false, 'pf', false, 'A', '12345678901', '11912345678', 'SP', 'caminhao', 'X', 'Y', current_date + 9, 'c', 'n', 'b', array['selfie','cnh','crlv']) = array['Registro ANTT']
  and public._cad_falta(true, false, 'pj', false, 'A', '12345678901', '11912345678', 'SP', 'moto', 'X', 'Y', current_date + 9, 'c', 'n', 'b', array['selfie','cnh','crlv']) = '{}'::text[]
  and public._cad_falta(true, true, 'pj', false, 'A', '12345678901', '11912345678', 'SP', 'moto', 'X', 'Y', current_date + 9, 'c', 'n', 'b', array['selfie','cnh','crlv']) = array['Cartão CNPJ ou contrato social']);

-- ================================================================== G2 Créditos, usuários, listar_usuarios, ranking, gestão
set role authenticated; select pg_temp.como('d9000000-0000-0000-0000-000000000001');
select pg_temp.ok('G2 créditos: todas as páginas = adm_creditos() de antes (mesmas linhas, valores e ordem) + isento',
  (select jsonb_agg(l - 'isento' order by ord) from (select l, pg * 1000 + o ord from generate_series(0, 5) pg,
     jsonb_array_elements(pg_temp.v(format($q$select public.adm_creditos_pag(null,null,500,%s)$q$, pg * 500))->'linhas') with ordinality x(l, o)) z)
  = (select jsonb_agg(to_jsonb(a) order by a.saldo, a.nome, a.user_id) from teste_admin_antigo.adm_creditos() a)
  and (pg_temp.v($q$select public.adm_creditos_pag()$q$)->>'total')::int = (select count(*) from teste_admin_antigo.adm_creditos()));
select pg_temp.ok('G2 créditos: "sem saldo" e "grátis" contados no banco sobre todos',
  (pg_temp.v($q$select public.adm_creditos_pag()$q$)->>'sem_saldo')::int
    = (select count(*) from teste_admin_antigo.adm_creditos() a join public.perfis p using (user_id) where not p.isento and a.saldo < 1)
  and (pg_temp.v($q$select public.adm_creditos_pag()$q$)->>'gratis')::int = (select count(*) from public.perfis where status = 'aprovado' and isento)
  and (pg_temp.v($q$select public.adm_creditos_pag(null,'sem_saldo')$q$)->>'total')::int = (pg_temp.v($q$select public.adm_creditos_pag()$q$)->>'sem_saldo')::int);
select pg_temp.ok('G2 usuários: as páginas de "Todos" + "Removidos" = cfg_usuarios() de antes (mesmas linhas e ordem)',
  (select jsonb_agg(l order by f, ord) from (select l, f, pg * 1000 + o ord from unnest(array['', 'removido']) f, generate_series(0, 5) pg,
     jsonb_array_elements(pg_temp.v(format($q$select public.cfg_usuarios_pag(null,%L,500,%s)$q$, f, pg * 500))->'linhas') with ordinality x(l, o)) z)
  = (select jsonb_agg(to_jsonb(c) order by c.removido_em is not null, (c.papel = 'dono') desc nulls last, c.criado_em desc, c.user_id) from teste_admin_antigo.cfg_usuarios() c));
select pg_temp.ok('G2 usuários: contagens do banco (equipe, empresas, motoboys, só acesso, bloqueados, removidos)',
  (select pg_temp.v($q$select public.cfg_usuarios_pag()$q$)->'kpis') = (select jsonb_build_object(
     'equipe', count(*) filter (where c.removido_em is null and c.papel <> 'dono' and c.tipo is null and c.papel is not null),
     'contratante', count(*) filter (where c.removido_em is null and c.papel is distinct from 'dono' and c.tipo = 'contratante'),
     'prestador', count(*) filter (where c.removido_em is null and c.papel is distinct from 'dono' and c.tipo = 'prestador'),
     'acesso', count(*) filter (where c.removido_em is null and c.papel is null and c.tipo is null),
     'bloq', count(*) filter (where c.removido_em is null and c.papel is distinct from 'dono' and case when c.tipo is not null then c.cadastro = 'bloqueado' when c.papel is not null then not c.ativo else false end),
     'removido', count(*) filter (where c.removido_em is not null)) from teste_admin_antigo.cfg_usuarios() c));
select pg_temp.ok('G2 usuários: busca e filtro "Motoboys" no banco',
  (pg_temp.v($q$select public.cfg_usuarios_pag('moto9.111@', null)$q$)->>'total')::int = 1
  and (pg_temp.v($q$select public.cfg_usuarios_pag(null, 'prestador')$q$)->>'total')::int
      = (select count(*) from teste_admin_antigo.cfg_usuarios() c where c.removido_em is null and c.papel is distinct from 'dono' and c.tipo = 'prestador'));
select pg_temp.ok('G2 listar_usuarios: paginado = listar_usuarios() de antes',
  (pg_temp.v($q$select public.listar_usuarios_pag(null, 500, 0)$q$)->'linhas')
  = (select jsonb_agg(to_jsonb(u) order by u.liberado, u.criado_em desc, u.user_id) from teste_admin_antigo.listar_usuarios() u));
select set_config('teste.rk', pg_temp.v($q$select public.adm_ranking_pag(current_date - 60, current_date, current_date - 121, current_date - 61, null, 2000, true)$q$)::text, false);
select pg_temp.ok('G2 ranking: mesmas linhas e números de adm_ranking(), em ordem, com o período anterior',
  (select jsonb_agg(l - 'antes' order by o) from jsonb_array_elements(current_setting('teste.rk')::jsonb#>'{envia,linhas}') with ordinality x(l, o))
  = (select jsonb_agg(to_jsonb(r) order by r.servicos desc, r.concluidos desc, r.valor desc, r.nome, r.user_id) from public.adm_ranking(current_date - 60, current_date) r where r.papel = 'envia')
  and (select jsonb_agg(l->'antes' order by o) from jsonb_array_elements(current_setting('teste.rk')::jsonb#>'{pega,linhas}') with ordinality x(l, o))
  = (select jsonb_agg(to_jsonb(p.servicos) order by r.servicos desc, r.concluidos desc, r.valor desc, r.nome, r.user_id) from public.adm_ranking(current_date - 60, current_date) r
     left join public.adm_ranking(current_date - 121, current_date - 61) p on p.papel = r.papel and p.user_id = r.user_id where r.papel = 'pega'));
select pg_temp.ok('G2 ranking: totais no banco e top N com o total',
  (current_setting('teste.rk')::jsonb#>>'{kpis,servicos}')::int = (select sum(servicos) from public.adm_ranking(current_date - 60, current_date) where papel = 'envia')
  and (current_setting('teste.rk')::jsonb#>>'{kpis,motoboys}')::int = (select count(*) from public.adm_ranking(current_date - 60, current_date) where papel = 'pega')
  and jsonb_array_length(pg_temp.v($q$select public.adm_ranking_pag(current_date - 60, current_date, null, null, null, 10, false)$q$)#>'{pega,linhas}') = 10
  and (pg_temp.v($q$select public.adm_ranking_pag(current_date - 60, current_date, null, null, null, 10, false)$q$)#>>'{pega,total}')::int
      = (select count(*) from public.adm_ranking(current_date - 60, current_date) where papel = 'pega'));
reset role;
update public.perfis set gestao = true where user_id = 'c9000000-0000-0000-0000-000000000011';
set role authenticated; select pg_temp.como('c9000000-0000-0000-0000-000000000011');   -- empresa com gestão
select pg_temp.ok('G2 gestão: gestao_servicos_json = gestao_servicos() (empresa com gestão), com o total',
  (pg_temp.v($q$select public.gestao_servicos_json(current_date - 300, current_date)$q$)->'linhas')
      = (select coalesce(jsonb_agg(to_jsonb(g)), '[]') from public.gestao_servicos(current_date - 300, current_date) g)
  and (pg_temp.v($q$select public.gestao_servicos_json(current_date - 300, current_date)$q$)->>'total')::int
      = (select count(*) from public.gestao_servicos(current_date - 300, current_date))
  and (select count(*) from public.gestao_servicos(current_date - 300, current_date)) > 0);
reset role;

-- ================================================================== G4 Ocorrências automáticas
-- roda q (que escreve), lê q2 e DESFAZ o que q escreveu (para comparar a versão antiga com a nova no mesmo estado)
create function pg_temp.so_ver(q text, q2 text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  begin execute q; execute q2 into r; raise exception 'desfaz'; exception when raise_exception then if sqlerrm <> 'desfaz' then raise; end if; end;
  return r;
end $$;
create function pg_temp.auto_oc() returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_array(user_id, tipo, servico_id, pontos, descricao) order by servico_id, tipo), '[]') from public.ocorrencias where auto $$;
select pg_temp.como('a9000000-0000-0000-0000-000000000001');
select set_config('teste.oc_antiga', pg_temp.so_ver('select teste_admin_antigo.ocorrencias_sincronizar()', 'select pg_temp.auto_oc()')::text, false);
select set_config('teste.n1', public.ocorrencias_sincronizar()::text, false);
select pg_temp.ok('G4 1ª sincronização (sem marca d''água) = varredura antiga: mesmas ocorrências',
  pg_temp.auto_oc() = current_setting('teste.oc_antiga')::jsonb and jsonb_array_length(pg_temp.auto_oc()) > 100,
  jsonb_array_length(pg_temp.auto_oc()) || ' x ' || jsonb_array_length(current_setting('teste.oc_antiga')::jsonb));
select pg_temp.ok('G4 2ª sincronização logo depois NÃO revarre a história (antes: ' || current_setting('teste.n1') || ' fretes de novo)',
  public.ocorrencias_sincronizar() < 20, '');
select set_config('teste.rodou', (select valor->>'rodou' from public.adm_ajustes where chave = 'ocorrencias_sinc'), false);
set role authenticated;
select pg_temp.ok('G4 painel aberto 3× seguidas (abrir, 30 s, letra da busca) sincroniza no máximo 1×/min',
  pg_temp.erro($q$select public.ocorrencias_painel_pag()$q$) is null and pg_temp.erro($q$select public.ocorrencias_painel_pag('moto')$q$) is null
  and pg_temp.erro($q$select count(*) from public.ocorrencias_painel(null,false,false)$q$) is null);
reset role;
select pg_temp.ok('G4 ... e a marca d''água não mudou (as 3 chamadas pularam a sincronização)',
  (select valor->>'rodou' from public.adm_ajustes where chave = 'ocorrencias_sinc') = current_setting('teste.rodou'));
-- passa o tempo: última sincronização "foi" há 2 dias; nesse meio tempo um frete ficou sem baixa (entregue há 30 h) e outro foi entregue atrasado
update public.adm_ajustes set valor = jsonb_build_object('ate', now() - interval '2 days', 'rodou', now() - interval '2 days') where chave = 'ocorrencias_sinc';
set local session_replication_role = replica;
insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em, iniciado_em, concluido_em, prazo_ate, forma_pag, valor_inicial)
values ('c9000000-0000-0000-0000-000000000003', '{"e":"Rua Nova","la":-23.55,"lo":-46.63}', '[{"e":"Av Nova","la":-23.56,"lo":-46.64}]', 5, 30, 'moto', 30, 'concluido',
        'b9000000-0000-0000-0000-000000000033', now() - interval '31 hours', now() - interval '30 hours', now() - interval '31 hours', now() - interval '30 hours', null, 'pix', 30),
       ('c9000000-0000-0000-0000-000000000004', '{"e":"Rua Nova","la":-23.55,"lo":-46.63}', '[{"e":"Av Nova","la":-23.56,"lo":-46.64}]', 5, 30, 'moto', 30, 'concluido',
        'b9000000-0000-0000-0000-000000000034', now() - interval '2 hours', now() - interval '1 hour', now() - interval '2 hours', now() - interval '1 hour', now() - interval '90 minutes', 'pix', 30);
update public.servicos set recebido_em = now() where concluido_em = now() - interval '1 hour';
set local session_replication_role = origin;
select set_config('teste.oc_antiga', pg_temp.so_ver('select teste_admin_antigo.ocorrencias_sincronizar()', 'select pg_temp.auto_oc()')::text, false);
select public.ocorrencias_sincronizar();
select pg_temp.ok('G4 sincronização incremental (só o que mudou desde a marca) = varredura antiga inteira',
  pg_temp.auto_oc() = current_setting('teste.oc_antiga')::jsonb
  and exists (select 1 from public.ocorrencias where auto and tipo = 'pagamento' and user_id = 'c9000000-0000-0000-0000-000000000003')
  and exists (select 1 from public.ocorrencias where auto and tipo = 'atraso' and user_id = 'b9000000-0000-0000-0000-000000000034'));
select pg_temp.ok('G4 painel antigo (mesma assinatura) = versão de antes: mesmas pessoas, números e ordem',
  (select jsonb_agg(to_jsonb(x) order by x.user_id) from public.ocorrencias_painel(null, false, false) x)
  = (select jsonb_agg(to_jsonb(x) order by x.user_id) from teste_admin_antigo.ocorrencias_painel(null, false, false) x)
  and (select jsonb_agg(jsonb_build_array(x.online, x.score, x.nome)) from public.ocorrencias_painel(null, false, false) x)
  = (select jsonb_agg(jsonb_build_array(x.online, x.score, x.nome)) from teste_admin_antigo.ocorrencias_painel(null, false, false) x)
  and (select jsonb_agg(to_jsonb(x) order by x.user_id) from public.ocorrencias_painel('moto9.1', true, false) x)
  = (select jsonb_agg(to_jsonb(x) order by x.user_id) from teste_admin_antigo.ocorrencias_painel('moto9.1', true, false) x)
  and (select count(*) from public.ocorrencias_painel(null, false, true)) = (select count(*) from teste_admin_antigo.ocorrencias_painel(null, false, true)));
set role authenticated;
select pg_temp.ok('G4 painel novo: as páginas juntas = a lista inteira, com total e online contados no banco',
  (select jsonb_agg(l->'user_id' order by pg, o) from generate_series(0, 5) pg,
     jsonb_array_elements(pg_temp.v(format($q$select public.ocorrencias_painel_pag(null,false,false,500,%s)$q$, pg * 500))->'linhas') with ordinality x(l, o))
  = (select jsonb_agg(to_jsonb(x.user_id)) from public.ocorrencias_painel(null, false, false) x)
  and (pg_temp.v($q$select public.ocorrencias_painel_pag()$q$)->>'total')::int = (select count(*) from public.ocorrencias_painel(null, false, false))
  and (pg_temp.v($q$select public.ocorrencias_painel_pag()$q$)->>'online')::int = (select count(*) from public.ocorrencias_painel(null, false, false) x where x.online)
  and jsonb_array_length(pg_temp.v($q$select public.ocorrencias_painel_pag()$q$)->'linhas') = 50);
reset role;

-- ================================================================== G13 Comunicados
select pg_temp.como('d9000000-0000-0000-0000-000000000001');
select pg_temp.ok('G13 comunicados_adm = versão de antes (1ª chamada, faz a fotografia dos lidos)',
  public.comunicados_adm() = teste_admin_antigo.comunicados_adm());
select pg_temp.ok('G13 ... e guardou a fotografia dos lidos', exists (select 1 from public.comunicados_contagem));
insert into public.comunicados_lidos (comunicado_id, user_id)
  select c.id, p.user_id from public.comunicados c cross join (select user_id from public.perfis where recebe order by user_id limit 200) p
  where c.status = 'aprovado' on conflict do nothing;
select pg_temp.ok('G13 ... depois de mais 200 pessoas lerem (conta fotografia + o que entrou depois)',
  public.comunicados_adm() = teste_admin_antigo.comunicados_adm());
update public.comunicados_contagem set feito_em = now() - interval '1 hour';
select pg_temp.ok('G13 ... e com a fotografia vencida (refeita)', public.comunicados_adm() = teste_admin_antigo.comunicados_adm());
select pg_temp.ok('G13 selo: comunicados_pendentes_adm = pendentes de outro admin na lista de antes',
  public.comunicados_pendentes_adm() = (select count(*) from jsonb_array_elements(teste_admin_antigo.comunicados_adm()) x where x->>'status' = 'pendente' and not (x->>'meu')::boolean)
  and public.comunicados_pendentes_adm() > 0);

-- ================================================================== G21 Suporte
select pg_temp.ok('G21 suporte_conversas = versão de antes (mesmas 100 conversas, mesma ordem, mesmas não lidas)',
  (select jsonb_agg(to_jsonb(x)) from public.suporte_conversas() x) = (select jsonb_agg(to_jsonb(x)) from teste_admin_antigo.suporte_conversas() x)
  and (select count(*) from public.suporte_conversas() where nao_lidas > 0) = 12);
select pg_temp.ok('G21 suporte_nao_lidas = versão de antes (admin)', public.suporte_nao_lidas() = teste_admin_antigo.suporte_nao_lidas());
select pg_temp.como('b9000000-0000-0000-0000-000000000301');
select public.suporte_enviar('preciso de ajuda com o frete');
select pg_temp.como('d9000000-0000-0000-0000-000000000001');
select pg_temp.ok('G21 mensagem nova sobe para o topo (gatilho da última mensagem) igual à versão de antes',
  (select jsonb_agg(to_jsonb(x)) from public.suporte_conversas() x) = (select jsonb_agg(to_jsonb(x)) from teste_admin_antigo.suporte_conversas() x)
  and (select user_id from public.suporte_conversas() limit 1) = 'b9000000-0000-0000-0000-000000000301'
  and public.suporte_nao_lidas() = teste_admin_antigo.suporte_nao_lidas());
select pg_temp.como('b9000000-0000-0000-0000-000000000301');
select pg_temp.ok('G21 usuário comum: suporte_nao_lidas igual à de antes', public.suporte_nao_lidas() = teste_admin_antigo.suporte_nao_lidas());

-- ================================================================== G2/G22 Mapa Operacional
select pg_temp.como('a9000000-0000-0000-0000-000000000001');
select pg_temp.ok('G2 adm_motoboys (antiga): mesmas linhas de antes, agora EM SERVIÇO primeiro (o corte de 1.000 não tira quem está em serviço)',
  (select jsonb_agg(to_jsonb(x) - 'agora' order by x.user_id) from public.adm_motoboys() x) = (select jsonb_agg(to_jsonb(x) - 'agora' order by x.user_id) from teste_admin_antigo.adm_motoboys() x)
  and (select array_agg(situacao) from (select situacao from public.adm_motoboys() limit 5) z) = array['em_servico','em_servico','em_servico','escolhido','escolhido']
  and (select count(*) from public.adm_motoboys()) > 1000);
select set_config('teste.mm', public.adm_motoboys_v2(null, 100)::text, false);
select pg_temp.ok('G2 adm_motoboys_v2: limite, total e contagens; em serviço e escolhidos primeiro',
  (current_setting('teste.mm')::jsonb->>'total')::int = (select count(*) from teste_admin_antigo.adm_motoboys())
  and (current_setting('teste.mm')::jsonb->>'em_servico')::int = 3 and (current_setting('teste.mm')::jsonb->>'escolhido')::int = 2
  and (current_setting('teste.mm')::jsonb->>'cortado')::boolean and jsonb_array_length(current_setting('teste.mm')::jsonb->'l') = 100
  and (select array_agg((e->>4)::int order by o) from jsonb_array_elements(current_setting('teste.mm')::jsonb->'l') with ordinality x(e, o) where o <= 6) = array[0,0,0,1,1,2]);
select pg_temp.ok('G22 adm_motoboys_v2 completa = mesmas posições e situações da antiga',
  (select jsonb_agg(jsonb_build_array(e->>0, round((e->>1)::numeric, 4), round((e->>2)::numeric, 4), e->>8) order by e->>0) from jsonb_array_elements(public.adm_motoboys_v2(null, 5000)->'l') e)
  = (select jsonb_agg(jsonb_build_array(x.user_id::text, round(x.lat::numeric, 4), round(x.lon::numeric, 4), x.nome) order by x.user_id::text) from teste_admin_antigo.adm_motoboys() x));
select set_config('teste.mmd', public.adm_motoboys_v2(now() - interval '20 seconds')::text, false);
select pg_temp.ok('G22 "desde": só quem mexeu nos últimos 20 s + quem está em serviço/escolhido, sem os dados fixos',
  jsonb_array_length(current_setting('teste.mmd')::jsonb->'l')
    = 5 + (select count(*) from teste_admin_antigo.adm_motoboys() x where x.situacao = 'livre' and x.atualizado_em > now() - interval '23 seconds')
  and jsonb_array_length(current_setting('teste.mmd')::jsonb->'l') < (current_setting('teste.mm')::jsonb->>'total')::int / 2
  and (select bool_and(jsonb_array_length(e) <= 8) from jsonb_array_elements(current_setting('teste.mmd')::jsonb->'l') e));
reset role;
update public.perfis set disponivel = false, disponivel_em = now() where user_id = 'b9000000-0000-0000-0000-000000000512';
select pg_temp.ok('G22 "desde": quem ficou indisponível vem em "saiu"; p_ids devolve a linha completa',
  (public.adm_motoboys_v2(now() - interval '20 seconds')->'saiu') ? 'b9000000-0000-0000-0000-000000000512'
  and jsonb_array_length(public.adm_motoboys_v2(now() - interval '20 seconds', 2000, array['b9000000-0000-0000-0000-000000000513'::uuid])#>'{l,0}') = 12);

-- ================================================================== infra_uso
select pg_temp.como(null);   -- SQL Editor: sem usuário logado, sessão do próprio painel (não a do PostgREST)
select pg_temp.ok('infra_uso() funciona no SQL Editor e mostra os limites do plano grátis por padrão',
  pg_temp.erro($q$select public.infra_uso()$q$) is null and (public.infra_uso()->>'banco_limite_mb')::int = 500 and public.infra_uso()->>'plano' = 'free',
  pg_temp.erro($q$select public.infra_uso()$q$));
select pg_temp.ok('infra_uso(''pro'') mostra os limites do Pro (8 GB banco, 100 GB arquivos, 500 conexões de tempo real)',
  (public.infra_uso('pro')->>'banco_limite_mb')::int = 8192 and (public.infra_uso('pro')->>'arquivos_limite_mb')::int = 102400
  and (public.infra_uso('pro')->>'tempo_real_limite_conexoes')::int = 500);
update public.adm_ajustes set valor = '"pro"' where chave = 'plano';
select pg_temp.ok('infra_uso() lê o plano guardado e recusa plano inválido; sem dado pessoal',
  (public.infra_uso()->>'banco_limite_mb')::int = 8192 and pg_temp.erro($q$select public.infra_uso('ouro')$q$) ~ 'inválido'
  and public.infra_uso()::text !~ 'teste\.invalid');
set session authorization authenticator;
select pg_temp.ok('infra_uso pelo PostgREST sem login continua recusado',
  coalesce(pg_temp.erro($q$set local role authenticated; select public.infra_uso('pro')$q$), '') <> '');
reset session authorization;

-- ------------------------------------------------------------------ resultado
do $$
begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DO ADMIN COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DO ADMIN PASSARAM';
end $$;
rollback;
