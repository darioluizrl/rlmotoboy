-- 89-admin.sql — telas do admin prontas para 10 mil usuários (escala-10mil, programador "admin", 26/12/2026)
-- Aplicar DEPOIS de 84 → 85 → 86 → 87 (e antes de publicar o site novo). Reaplicável (pode rodar 2×).
-- Não muda regra de negócio: as funções antigas continuam existindo e devolvendo o mesmo (para quem ainda
-- está com o app antigo aberto); as telas novas chamam funções novas que paginam no servidor e devolvem
-- um jsonb só (uma linha: o corte de 1.000 linhas do PostgREST não se aplica).
--   G2  listas do admin sem corte calado: adm_cadastros, adm_creditos_pag, cfg_usuarios_pag, listar_usuarios_pag,
--       adm_ranking_pag, ocorrencias_painel_pag, gestao_servicos_json; adm_motoboys devolve em serviço primeiro.
--   G3  Cadastros sem select * em perfis e sem marca_logo (adm_cadastros lista só as colunas da tela).
--   G4  ocorrencias_sincronizar incremental (marca d'água) e, vindo do painel, no máximo 1× por minuto.
--   G13 comunicados_adm: "lidos" = fotografia + o que entrou depois (não reconta 10 mil por comunicado);
--       comunicados_pendentes_adm() para o selo.
--   G21 suporte: índice parcial das não lidas + tabela "última mensagem por conversa" (gatilho).
--   G22 adm_motoboys_v2(desde): só o que mudou desde a última chamada, com limite e totais.
--   infra_uso(): funciona no SQL Editor e mostra os limites do plano certo (free/pro).
-- Obs.: as funções de lista têm "set plan_cache_mode = force_custom_plan": o PostgREST reaproveita a conexão e, depois de
-- 5 chamadas, o plpgsql passaria a usar um plano genérico (sem olhar os filtros) que no espelho levou > 2 min.
-- E "set jit to off": consultas curtas e repetidas; a compilação JIT custava ~20–40 ms por chamada no espelho.
begin;

-- ===================================================================== ajustes do admin (tabela interna)
create table if not exists public.adm_ajustes (
  chave text primary key check (chave in ('plano', 'ocorrencias_sinc')),
  valor jsonb not null,
  atualizado_em timestamptz not null default now()
);
alter table public.adm_ajustes enable row level security;
revoke all on table public.adm_ajustes from public, anon, authenticated;
grant all on table public.adm_ajustes to service_role;
insert into public.adm_ajustes (chave, valor) values ('plano', '"free"') on conflict (chave) do nothing;

-- ===================================================================== G2/G3 Cadastros
-- o que falta no cadastro: MESMA conta do cadFaltando() do navegador (template, "o que falta em cada cadastro")
create or replace function public._cad_falta(p_recebe boolean, p_envia boolean, p_pessoa text, p_equipe boolean,
  p_nome text, p_documento text, p_telefone text, p_cidade text, p_veiculo text, p_placa text, p_modelo text,
  p_cnh date, p_pix_chave text, p_pix_nome text, p_pix_banco text, p_docs text[])
returns text[] language sql stable as $$
  select case when p_equipe then '{}'::text[] else array_remove(array[
    case when coalesce(p_nome, '') ~ '^\s*$' then 'Nome' end,
    case when length(regexp_replace(coalesce(p_documento, ''), '\D', '', 'g')) < 11 then case when p_pessoa = 'pj' then 'CNPJ' else 'CPF' end end,
    case when length(regexp_replace(coalesce(p_telefone, ''), '\D', '', 'g')) < 10 then 'WhatsApp' end,
    case when coalesce(p_cidade, '') ~ '^\s*$' then 'Cidade' end,
    case when p_recebe and p_veiculo is null then 'Veículo' end,
    case when p_recebe and coalesce(p_placa, '') ~ '^\s*$' then 'Placa' end,
    case when p_recebe and coalesce(p_modelo, '') ~ '^\s*$' then 'Modelo do veículo' end,
    case when p_recebe then case when p_cnh is null then 'Validade da CNH'
                                 when p_cnh < (now() at time zone 'America/Sao_Paulo')::date then 'CNH vencida' end end,
    case when coalesce(p_pix_chave, '') ~ '^\s*$' then 'Chave PIX' end,
    case when coalesce(p_pix_chave, '') !~ '^\s*$' and coalesce(p_pix_nome, '') ~ '^\s*$' then 'Titular do PIX' end,
    case when coalesce(p_pix_chave, '') !~ '^\s*$' and coalesce(p_pix_banco, '') ~ '^\s*$' then 'Banco do PIX' end,
    case when not ('selfie' = any(coalesce(p_docs, '{}'))) then 'Selfie' end,
    case when not ('cnh' = any(coalesce(p_docs, '{}'))) then case when p_recebe then 'CNH' else 'Documento com foto do responsável' end end,
    case when p_recebe and not ('crlv' = any(coalesce(p_docs, '{}'))) then 'Documento do veículo' end,
    case when p_recebe and p_veiculo = 'caminhao' and not ('antt' = any(coalesce(p_docs, '{}'))) then 'Registro ANTT' end,
    case when p_pessoa = 'pj' and (not p_recebe or p_envia) and not ('cnpj' = any(coalesce(p_docs, '{}'))) then 'Cartão CNPJ ou contrato social' end
  ], null) end
$$;
revoke all on function public._cad_falta(boolean, boolean, text, boolean, text, text, text, text, text, text, text, date, text, text, text, text[]) from public, anon, authenticated;
grant execute on function public._cad_falta(boolean, boolean, text, boolean, text, text, text, text, text, text, text, date, text, text, text, text[]) to service_role;

-- tipo do cadastro (MESMA regra do cadTipoTem() do navegador)
create or replace function public._cad_tipo_tem(p_tipo text, p_recebe boolean, p_envia boolean, p_pessoa text, p_equipe boolean, p_veiculo text)
returns boolean language sql immutable as $$
  select case
    when coalesce(p_tipo, '') = '' then true
    when p_tipo = 'equipe' then p_equipe
    when p_equipe then false
    when p_tipo = 'motoboy' then p_recebe and (p_veiculo is null or p_veiculo = 'moto')
    when p_tipo = 'motorista' then p_recebe and not (p_veiculo is null or p_veiculo = 'moto')
    when p_tipo = 'empresa' then p_envia and p_pessoa = 'pj'
    when p_tipo = 'pessoa' then p_envia and p_pessoa <> 'pj'
    when p_tipo = 'ambos' then p_envia and p_recebe
    else true end
$$;
revoke all on function public._cad_tipo_tem(text, boolean, boolean, text, boolean, text) from public, anon, authenticated;
grant execute on function public._cad_tipo_tem(text, boolean, boolean, text, boolean, text) to service_role;

-- Lista de cadastros paginada. Quem vê o quê é igual à política perfis_ver (dono, ou admin com ver_ocorrencias; os outros
-- só o próprio cadastro). Nunca lê marca_logo. p_user = um cadastro só (detalhe); p_convite = quem entrou por um convite.
create or replace function public.adm_cadastros(p_q text default null, p_tipo text default null, p_filtro text default null,
  p_limite int default 50, p_offset int default 0, p_convite text default null, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare
  ver_tudo boolean; r jsonb; eu uuid := auth.uid();
  lim int := least(greatest(coalesce(p_limite, 50), 1), case when p_convite is not null then 1000 else 500 end);
  pul int := greatest(coalesce(p_offset, 0), 0);
  q text := nullif(btrim(coalesce(p_q, '')), ''); qd text := regexp_replace(coalesce(p_q, ''), '\D', '', 'g');
  so_um boolean := p_user is not null or p_convite is not null;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  ver_tudo := public.is_dono() or public.tem_permissao('ver_ocorrencias');
  with d as (
    select x.user_id, array_agg(distinct x.tipo) tipos from public.documentos x
    where (ver_tudo or x.user_id = eu) and (p_user is null or x.user_id = p_user)
    group by x.user_id
  ), base as (
    select p.user_id, p.nome, p.email, p.tipo, p.pessoa, p.documento, p.telefone, p.cidade, p.veiculo, p.placa, p.modelo,
           p.cnh_validade, p.status, p.motivo, p.convite, p.aprovado_em, p.aprovado_por, p.criado_em, p.atualizado_em,
           p.envia, p.recebe, p.equipe, p.bloqueado_ate, p.bloqueio_motivo, p.marca_nome,
           coalesce(array_length(d.tipos, 1), 0) as ndocs,
           (case when p.recebe then 3 + (p.veiculo = 'caminhao')::int + (p.pessoa = 'pj' and p.envia)::int
                 else 2 + (p.pessoa = 'pj')::int end) as ndocs_nec,
           public._cad_falta(p.recebe, p.envia, p.pessoa, p.equipe, p.nome, p.documento, p.telefone, p.cidade, p.veiculo, p.placa,
                             p.modelo, p.cnh_validade, p.pix_chave, p.pix_nome, p.pix_banco, d.tipos) as falta
    from public.perfis p left join d on d.user_id = p.user_id
    where (ver_tudo or p.user_id = eu) and (p_user is null or p.user_id = p_user)
      and (p_convite is null or p.convite = p_convite)
  ), f as (
    select b.* from base b
    where public._cad_tipo_tem(p_tipo, b.recebe, b.envia, b.pessoa, b.equipe, b.veiculo)
      and (coalesce(p_filtro, '') = '' or (p_filtro = 'faltando' and cardinality(b.falta) > 0) or b.status = p_filtro)
      and (q is null or b.nome ilike '%' || q || '%' or coalesce(b.marca_nome, '') ilike '%' || q || '%' or coalesce(b.email, '') ilike '%' || q || '%'
           or coalesce(b.cidade, '') ilike '%' || q || '%' or replace(coalesce(b.placa, ''), '-', '') ilike '%' || replace(q, '-', '') || '%'
           or (length(qd) >= 4 and q !~ '[[:alpha:]]' and (b.telefone like '%' || qd || '%' or b.documento like '%' || qd || '%')))
  )
  select jsonb_build_object(
    'total', (select count(*) from f),
    'limite', lim, 'offset', pul,
    'kpis', case when so_um then null else (select jsonb_build_object('todos', count(*),
        'pendente', count(*) filter (where status = 'pendente'), 'aprovado', count(*) filter (where status = 'aprovado'),
        'recusado', count(*) filter (where status = 'recusado'), 'bloqueado', count(*) filter (where status = 'bloqueado'),
        'faltando', count(*) filter (where cardinality(falta) > 0)) from base) end,
    'tipos', case when so_um then null else (select jsonb_object_agg(t, (select count(*) from base b where public._cad_tipo_tem(t, b.recebe, b.envia, b.pessoa, b.equipe, b.veiculo)))
        from unnest(array['', 'motoboy', 'motorista', 'empresa', 'pessoa', 'ambos', 'equipe']) t) end,
    'convites', case when so_um then null else coalesce((select jsonb_object_agg(convite, n) from (select convite, count(*) n from base where convite is not null group by convite) c), '{}'::jsonb) end,
    'linhas', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id', z.user_id, 'nome', z.nome, 'email', z.email, 'tipo', z.tipo, 'pessoa', z.pessoa, 'documento', z.documento,
        'telefone', z.telefone, 'cidade', z.cidade, 'veiculo', z.veiculo, 'placa', z.placa, 'modelo', z.modelo, 'cnh_validade', z.cnh_validade,
        'status', z.status, 'motivo', z.motivo, 'convite', z.convite, 'aprovado_em', z.aprovado_em, 'aprovado_por', z.aprovado_por,
        'liberou', case when z.aprovado_por is null then null else coalesce((select coalesce(nullif(m.nome, ''), nullif(m.email, '')) from public.membros m where m.user_id = z.aprovado_por), 'administrador') end,
        'criado_em', z.criado_em, 'atualizado_em', z.atualizado_em, 'envia', z.envia, 'recebe', z.recebe, 'equipe', z.equipe,
        'bloqueado_ate', z.bloqueado_ate, 'bloqueio_motivo', z.bloqueio_motivo, 'ndocs', z.ndocs, 'ndocs_nec', z.ndocs_nec, 'falta', to_jsonb(z.falta))
        order by z.criado_em desc, z.user_id)
      from (select * from f order by criado_em desc, user_id limit lim offset pul) z), '[]'::jsonb)
  ) into r;
  return r;
end $function$;
revoke all on function public.adm_cadastros(text, text, text, int, int, text, uuid) from public, anon;
grant execute on function public.adm_cadastros(text, text, text, int, int, text, uuid) to authenticated, service_role;

-- ===================================================================== G2 Créditos (área do dono)
create or replace function public.adm_creditos_pag(p_q text default null, p_filtro text default null, p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 50), 1), 500); pul int := greatest(coalesce(p_offset, 0), 0);
  q text := lower(nullif(btrim(coalesce(p_q, '')), '')); qd text := regexp_replace(coalesce(p_q, ''), '\D', '', 'g');
begin
  perform public._exige_dono();
  with m as (
    select x.user_id, sum(x.creditos) saldo,
           sum(x.creditos) filter (where x.tipo in ('recarga','cortesia','ajuste') and x.creditos > 0) comprados,
           -sum(x.creditos) filter (where x.tipo in ('debito','estorno')) usados, max(x.criado_em) ultimo
    from public.creditos_mov x group by x.user_id
  ), base as (   -- mesmas linhas e contas de adm_creditos()
    select p.user_id, coalesce(nullif(p.marca_nome,''), p.nome) nome, p.telefone,
           case when p.envia and p.recebe then 'envia e pega' when p.recebe then 'pega' else 'solta' end papel,
           coalesce(m.saldo, 0) saldo, coalesce(m.comprados, 0) comprados, coalesce(m.usados, 0) usados, m.ultimo, p.isento
    from public.perfis p left join m on m.user_id = p.user_id
    where p.status = 'aprovado'
  ), f as (
    select * from base b
    where (q is null or lower(coalesce(b.nome, '')) like '%' || q || '%' or (qd <> '' and coalesce(b.telefone, '') like '%' || qd || '%'))
      and (coalesce(p_filtro, '') = '' or (p_filtro = 'sem_saldo' and not b.isento and b.saldo < 1) or (p_filtro = 'gratis' and b.isento))
  )
  select jsonb_build_object('total', (select count(*) from f), 'limite', lim, 'offset', pul,
    'sem_saldo', (select count(*) from base where not isento and saldo < 1), 'gratis', (select count(*) from base where isento),
    'linhas', coalesce((select jsonb_agg(to_jsonb(z) order by z.saldo, z.nome, z.user_id)
                        from (select * from f order by saldo, nome, user_id limit lim offset pul) z), '[]'::jsonb)) into r;
  return r;
end $function$;
revoke all on function public.adm_creditos_pag(text, text, int, int) from public, anon;
grant execute on function public.adm_creditos_pag(text, text, int, int) to authenticated, service_role;

-- ===================================================================== G2 Usuários e perfis (Configuração, só o dono)
-- grupo e situação: MESMA regra de cfgGrupo()/cfgSit() do navegador
create or replace function public.cfg_usuarios_pag(p_q text default null, p_filtro text default null, p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 50), 1), 500); pul int := greatest(coalesce(p_offset, 0), 0);
  q text := lower(nullif(btrim(coalesce(p_q, '')), ''));
begin
  perform public._exige_dono();
  with base as (
    select u.id user_id, u.email::text email, coalesce(p.nome, m.nome) nome, m.papel, p.tipo, coalesce(m.ativo,false) ativo, p.status cadastro,
           m.removido_em, u.created_at criado_em, u.last_sign_in_at ultimo_acesso, coalesce(p.envia,false) envia, coalesce(p.gestao,false) gestao
    from auth.users u left join public.membros m on m.user_id = u.id left join public.perfis p on p.user_id = u.id
  ), g as (
    select b.*, case when b.removido_em is not null then 'removido' when b.papel = 'dono' then 'dono' when b.tipo is not null then b.tipo
                     when b.papel is not null then 'equipe' else 'acesso' end grupo,
           (b.removido_em is null and b.papel is distinct from 'dono'
             and case when b.tipo is not null then b.cadastro = 'bloqueado' when b.papel is not null then not b.ativo else false end) bloq
    from base b
  ), f as (
    select * from g
    where case coalesce(p_filtro, '') when '' then grupo <> 'removido' when 'bloq' then bloq when 'gestao' then gestao
               when 'admin' then papel = 'admin' else grupo = p_filtro end
      and (q is null or lower(coalesce(nome, '')) like '%' || q || '%' or lower(coalesce(email, '')) like '%' || q || '%')
  )
  select jsonb_build_object('total', (select count(*) from f), 'limite', lim, 'offset', pul,
    'kpis', (select jsonb_build_object('equipe', count(*) filter (where grupo = 'equipe'), 'contratante', count(*) filter (where grupo = 'contratante'),
                     'prestador', count(*) filter (where grupo = 'prestador'), 'acesso', count(*) filter (where grupo = 'acesso'),
                     'bloq', count(*) filter (where bloq), 'removido', count(*) filter (where grupo = 'removido')) from g),
    'linhas', coalesce((select jsonb_agg(to_jsonb(z) - 'grupo' - 'bloq' order by (z.papel = 'dono') desc nulls last, z.criado_em desc, z.user_id)
                        from (select * from f order by (papel = 'dono') desc nulls last, criado_em desc, user_id limit lim offset pul) z), '[]'::jsonb)) into r;
  return r;
end $function$;
revoke all on function public.cfg_usuarios_pag(text, text, int, int) from public, anon;
grant execute on function public.cfg_usuarios_pag(text, text, int, int) to authenticated, service_role;

-- listar_usuarios (app antigo RL: quem só tem acesso, sem cadastro) paginado
create or replace function public.listar_usuarios_pag(p_q text default null, p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 50), 1), 500); pul int := greatest(coalesce(p_offset, 0), 0);
  q text := lower(nullif(btrim(coalesce(p_q, '')), ''));
begin
  if not (public.is_dono() or public.tem_permissao('ver_membros')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  with f as (
    select u.id user_id, u.email::text email, m.papel, coalesce(m.ativo,false) ativo, (m.user_id is not null) liberado, u.created_at criado_em
    from auth.users u left join public.membros m on m.user_id = u.id
    where not exists (select 1 from public.perfis p where p.user_id = u.id)
      and coalesce(m.papel,'') not in ('prestador','contratante')
      and (q is null or lower(u.email) like '%' || q || '%')
  )
  select jsonb_build_object('total', (select count(*) from f), 'limite', lim, 'offset', pul,
    'linhas', coalesce((select jsonb_agg(to_jsonb(z) order by z.liberado, z.criado_em desc, z.user_id)
                        from (select * from f order by liberado, criado_em desc, user_id limit lim offset pul) z), '[]'::jsonb)) into r;
  return r;
end $function$;
revoke all on function public.listar_usuarios_pag(text, int, int) from public, anon;
grant execute on function public.listar_usuarios_pag(text, int, int) to authenticated, service_role;

-- ===================================================================== G2 Ranking (top N no servidor, totais no banco)
-- usa a própria adm_ranking() (mesmos números); devolve só os N primeiros de cada lado + totais + o período anterior
create or replace function public.adm_ranking_pag(p_ini date, p_fim date, p_prev_ini date default null, p_prev_fim date default null,
  p_q text default null, p_limite int default 100, p_prev boolean default true)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 100), 1), 2000);
  q text := lower(nullif(btrim(coalesce(p_q, '')), '')); qd text := regexp_replace(coalesce(p_q, ''), '\D', '', 'g');
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  with cur as materialized (select * from public.adm_ranking(p_ini, p_fim)),
  prv as materialized (select x.papel, x.user_id, x.servicos from public.adm_ranking(p_prev_ini, p_prev_fim) x where p_prev),
  f as (
    select c.*, pv.servicos as antes from cur c left join prv pv on pv.papel = c.papel and pv.user_id = c.user_id
    where q is null or lower(coalesce(c.nome, '')) like '%' || q || '%' or (qd <> '' and coalesce(c.telefone, '') like '%' || qd || '%')
  ), lado as (
    select papel, count(*) n, jsonb_agg(to_jsonb(z) - 'pos' order by z.pos) filter (where z.pos <= lim) linhas
    from (select f.*, row_number() over (partition by f.papel order by f.servicos desc, f.concluidos desc, f.valor desc, f.nome, f.user_id) pos from f) z
    group by papel
  )
  select jsonb_build_object(
    'kpis', (select jsonb_build_object('servicos', coalesce(sum(servicos) filter (where papel = 'envia'), 0),
                    'concluidos', coalesce(sum(concluidos) filter (where papel = 'envia'), 0),
                    'empresas', count(*) filter (where papel = 'envia'), 'motoboys', count(*) filter (where papel = 'pega'),
                    'pago', coalesce(sum(valor) filter (where papel = 'pega'), 0)) from cur),
    'com_prev', p_prev, 'limite', lim,
    'envia', jsonb_build_object('total', coalesce((select n from lado where papel = 'envia'), 0), 'linhas', coalesce((select linhas from lado where papel = 'envia'), '[]'::jsonb)),
    'pega', jsonb_build_object('total', coalesce((select n from lado where papel = 'pega'), 0), 'linhas', coalesce((select linhas from lado where papel = 'pega'), '[]'::jsonb)),
    'sumiram', case when p_prev then (select count(*) from prv pv where not exists (select 1 from cur c where c.papel = pv.papel and c.user_id = pv.user_id)) end
  ) into r;
  return r;
end $function$;
revoke all on function public.adm_ranking_pag(date, date, date, date, text, int, boolean) from public, anon;
grant execute on function public.adm_ranking_pag(date, date, date, date, text, int, boolean) to authenticated, service_role;

-- ===================================================================== G4 Ocorrências automáticas incrementais
-- índice para "concluídos desde X" (atraso) — só os concluídos com prazo combinado
create index if not exists servicos_concluido_prazo_adm_idx on public.servicos (concluido_em)
  where status = 'concluido' and prazo_ate is not null;

-- Faz a sincronização. p_auto = chamada automática do painel: no máximo 1× por minuto no total (entre todos os admins)
-- e nunca espera outro admin que esteja sincronizando. Primeira vez (sem marca d'água) = varre tudo, como antes.
-- Depois: pagamento = concluídos cujo prazo (23:59 do dia, < 24 h depois da entrega) passou desde a última marca;
--         atraso    = concluídos desde a última marca. Margem de 10 min para transações que demoraram a gravar.
create or replace function public._ocorrencias_sinc(p_auto boolean)
returns integer language plpgsql security definer set search_path to 'public' as $function$
declare n int := 0; r record; w timestamptz; rodou timestamptz; t0 timestamptz := now(); cheia boolean;
begin
  insert into public.adm_ajustes (chave, valor) values ('ocorrencias_sinc', '{}'::jsonb) on conflict (chave) do nothing;
  if p_auto then
    select (valor->>'ate')::timestamptz, (valor->>'rodou')::timestamptz into w, rodou
      from public.adm_ajustes where chave = 'ocorrencias_sinc' for update skip locked;
    if not found then return 0; end if;                         -- outro admin está sincronizando agora
    if rodou > clock_timestamp() - interval '1 minute' then return 0; end if;
  else
    select (valor->>'ate')::timestamptz into w from public.adm_ajustes where chave = 'ocorrencias_sinc' for update;
  end if;
  cheia := w is null;

  -- empresa que passou das 23:59 sem o motoboy confirmar o recebimento
  for r in
    select s.id, s.numero, s.criado_por, s.valor
    from public.servicos s
    where s.status = 'concluido' and s.excluido_em is null and s.recebido_em is null
      and s.pag_liberado_em is null and s.concluido_em is not null
      and now() > public._pag_prazo(s.concluido_em)
      and (cheia or s.concluido_em > w - interval '26 hours')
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
      and (cheia or s.concluido_em > w - interval '10 minutes')
  loop
    perform public._ocorrencia_auto(r.pego_por, 'atraso', -5,
      'Entrega concluída depois do prazo combinado (serviço #'||r.numero||').', r.id);
    n := n + 1;
  end loop;

  update public.adm_ajustes set valor = jsonb_build_object('ate', t0, 'rodou', clock_timestamp()), atualizado_em = clock_timestamp()
   where chave = 'ocorrencias_sinc';
  return n;
end $function$;
revoke all on function public._ocorrencias_sinc(boolean) from public, anon, authenticated;
grant execute on function public._ocorrencias_sinc(boolean) to service_role;

-- chamada direta (mesma assinatura e permissão de antes): sincroniza agora, incremental
create or replace function public.ocorrencias_sincronizar()
returns integer language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public._sou_adm() then raise exception 'Apenas administradores'; end if;
  return public._ocorrencias_sinc(false);
end $function$;
revoke all on function public.ocorrencias_sincronizar() from public, anon;
grant execute on function public.ocorrencias_sincronizar() to authenticated, service_role;

-- painel antigo (mesmas colunas, mesma ordem, mesmas regras): sincroniza no máximo 1×/min e calcula o score 1 vez por pessoa
create or replace function public.ocorrencias_painel(p_q text default null, p_so_com boolean default false, p_so_online boolean default false)
returns table(user_id uuid, nome text, email text, papel text, cadastro text, telefone text, veiculo text, placa text, score integer,
  total bigint, ano bigint, ultima timestamptz, ultimo_tipo text, visto_em timestamptz, online boolean, entrou_em timestamptz)
language plpgsql security definer set search_path to 'public' set jit to off as $function$
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  perform public._ocorrencias_sinc(true);
  return query select x.user_id, x.nome, x.email, x.papel, x.cadastro, x.telefone, x.veiculo, x.placa, x.score, x.total, x.ano,
                      x.ultima, x.ultimo_tipo, x.visto_em, x.online, x.entrou_em
               from public._ocorrencias_gente(p_q, p_so_com, p_so_online) x
               order by x.online desc, x.score asc, x.ultima_qq desc nulls last, x.nome, x.user_id;
end $function$;

-- a conta comum aos dois painéis (interna)
create or replace function public._ocorrencias_gente(p_q text, p_so_com boolean, p_so_online boolean)
returns table(user_id uuid, nome text, email text, papel text, cadastro text, telefone text, veiculo text, placa text, score integer,
  total bigint, ano bigint, ultima timestamptz, ultimo_tipo text, visto_em timestamptz, online boolean, entrou_em timestamptz, ultima_qq timestamptz)
language sql stable security definer set search_path to 'public' set jit to off as $function$
  with o as (
    select o.user_id,
           count(*) filter (where o.removido_em is null) total,
           count(*) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days') ano,
           max(o.criado_em) filter (where o.removido_em is null) ultima,
           max(o.criado_em) ultima_qq,
           (array_agg(o.tipo order by o.criado_em desc) filter (where o.removido_em is null))[1] ultimo_tipo,
           sum(o.pontos) filter (where o.removido_em is null and o.criado_em > now() - interval '365 days') soma
    from public.ocorrencias o group by o.user_id
  ), gente as (
    select u.id, u.created_at, lower(u.email) as email,
           p.user_id is not null as tem_perfil, p.tipo, p.status as cad, p.nome as pnome, p.marca_nome,
           p.telefone, p.veiculo, p.placa, m.papel, m.ativo, m.removido_em,
           greatest(p.visto_em, m.visto_em, l.atualizado_em) as visto
    from auth.users u
    left join public.perfis p on p.user_id = u.id
    left join public.membros m on m.user_id = u.id
    left join public.localizacoes l on l.user_id = u.id
  )
  select g.id,
         coalesce(nullif(g.marca_nome,''), g.pnome, split_part(g.email,'@',1)),
         g.email,
         case when g.tem_perfil then g.tipo when g.papel in ('dono','admin','funcionario','orcamento') then 'equipe' else 'acesso' end,
         case when g.tem_perfil then g.cad when g.removido_em is not null then 'removido'
              when g.papel is not null and not g.ativo then 'bloqueado' else null end,
         g.telefone, g.veiculo, g.placa,
         greatest(0, least(100, 100 + coalesce(o.soma, 0)))::int,
         coalesce(o.total, 0), coalesce(o.ano, 0), o.ultima, o.ultimo_tipo,
         g.visto, g.visto > now() - interval '3 minutes', g.created_at, o.ultima_qq
  from gente g left join o on o.user_id = g.id
  where (p_q is null or btrim(p_q) = ''
         or coalesce(g.pnome,'') ilike '%'||btrim(p_q)||'%' or coalesce(g.marca_nome,'') ilike '%'||btrim(p_q)||'%'
         or coalesce(g.email,'') ilike '%'||btrim(p_q)||'%' or coalesce(g.placa,'') ilike '%'||btrim(p_q)||'%')
    and (not p_so_online or g.visto > now() - interval '3 minutes')
    and ((not p_so_com) or coalesce(o.total, 0) > 0)
$function$;
revoke all on function public._ocorrencias_gente(text, boolean, boolean) from public, anon, authenticated;
grant execute on function public._ocorrencias_gente(text, boolean, boolean) to service_role;

-- painel novo: mesma lista e mesma ordem, paginada no servidor, com o total e quantos estão online
create or replace function public.ocorrencias_painel_pag(p_q text default null, p_so_com boolean default false, p_so_online boolean default false,
  p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 50), 1), 500); pul int := greatest(coalesce(p_offset, 0), 0);
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  perform public._ocorrencias_sinc(true);
  with x as (select * from public._ocorrencias_gente(p_q, p_so_com, p_so_online))
  select jsonb_build_object('total', (select count(*) from x), 'online', (select count(*) from x where x.online), 'limite', lim, 'offset', pul,
    'linhas', coalesce((select jsonb_agg(to_jsonb(z) - 'ultima_qq' - 'pos' order by z.pos) from (
        select x.*, row_number() over (order by x.online desc, x.score asc, x.ultima_qq desc nulls last, x.nome, x.user_id) pos from x
        order by pos limit lim offset pul) z), '[]'::jsonb)) into r;
  return r;
end $function$;
revoke all on function public.ocorrencias_painel_pag(text, boolean, boolean, int, int) from public, anon;
grant execute on function public.ocorrencias_painel_pag(text, boolean, boolean, int, int) to authenticated, service_role;

-- ===================================================================== G13 Comunicados
-- "lidos" de cada comunicado = fotografia (contada até 'ate') + os que leram depois (índice por comunicado e hora).
-- comunicado_li só insere (on conflict do nothing) e nunca muda lido_em: a soma é exata. A fotografia é refeita
-- quando passa de 10 min, contando só até 2 min atrás (margem para quem ainda está gravando).
create index if not exists comunicados_lidos_em_adm_idx on public.comunicados_lidos (comunicado_id, lido_em);
create table if not exists public.comunicados_contagem (
  comunicado_id bigint primary key references public.comunicados(id) on delete cascade,
  lidos int not null, ate timestamptz not null, feito_em timestamptz not null default now()
);
alter table public.comunicados_contagem enable row level security;
revoke all on table public.comunicados_contagem from public, anon, authenticated;
grant all on table public.comunicados_contagem to service_role;

create or replace function public.comunicados_adm()
returns jsonb language plpgsql security definer set search_path to 'public' set jit to off as $function$
declare k_envia int; k_recebe int; k_perfis int; k_todos int; corte timestamptz := now() - interval '2 minutes';
begin
  if not public._sou_adm() then return '[]'::jsonb; end if;
  -- as 3 contagens numa passada só por perfis (antes: 3 passadas + uma união com membros)
  select count(*) filter (where coalesce(p.envia, p.tipo = 'contratante')), count(*) filter (where coalesce(p.recebe, p.tipo = 'prestador')), count(*)
    into k_envia, k_recebe, k_perfis from public.perfis p where p.user_id is not null;
  -- = count(distinct) de (perfis ∪ membros ativos), sem montar a união
  select k_perfis + (select count(*) from public.membros m where m.ativo and m.removido_em is null and m.user_id is not null
                       and not exists (select 1 from public.perfis p where p.user_id = m.user_id)) into k_todos;
  -- refaz a fotografia dos comunicados (entre os 60 que aparecem) que estão sem ou com mais de 10 min
  insert into public.comunicados_contagem as cc (comunicado_id, lidos, ate, feito_em)
    select c.id, (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id and l.lido_em <= corte), corte, now()
    from (select id from public.comunicados order by id desc limit 60) c
    left join public.comunicados_contagem k on k.comunicado_id = c.id
    where k.comunicado_id is null or k.feito_em < now() - interval '10 minutes'
  on conflict (comunicado_id) do update set lidos = excluded.lidos, ate = excluded.ate, feito_em = excluded.feito_em;
  return coalesce((
    with c as (select * from public.comunicados order by id desc limit 60),
    nomes as (select z.u, public._nome_de(z.u) n from (select distinct x.u from c, unnest(array[c.criado_por, c.decidido_por, c.destino_user]) x(u) where x.u is not null) z)
    select jsonb_agg(x order by (x->>'id')::bigint) from (
    select jsonb_build_object('id',c.id,'titulo',c.titulo,'texto',c.texto,'status',c.status,'criado_em',c.criado_em,'destino',c.destino,
      'para', case c.destino when 'usuario' then coalesce((select n from nomes where u = c.destino_user), public._nome_de(c.destino_user)) when 'envia' then 'Quem envia' when 'recebe' then 'Quem recebe' else 'Todos' end,
      'meu', c.criado_por = auth.uid(), 'por', (select n from nomes where u = c.criado_por),
      'decidido_por', case when c.decidido_por is null then null else (select n from nomes where u = c.decidido_por) end,
      'lidos', coalesce(k.lidos, 0) + (select count(*) from public.comunicados_lidos l where l.comunicado_id = c.id and l.lido_em > coalesce(k.ate, '-infinity')),
      'total', case c.destino when 'usuario' then 1 when 'envia' then k_envia when 'recebe' then k_recebe else k_todos end) x
    from c left join public.comunicados_contagem k on k.comunicado_id = c.id) t), '[]'::jsonb);
end $function$;

-- selo do menu: quantos esperam a MINHA aprovação (antes o selo baixava a lista inteira a cada 30 s)
create or replace function public.comunicados_pendentes_adm()
returns integer language sql stable security definer set search_path to 'public' as $function$
  select case when public._sou_adm() then (select count(*)::int from public.comunicados c
               where c.status = 'pendente' and c.criado_por is distinct from auth.uid()
                 and c.id in (select id from public.comunicados order by id desc limit 60)) else 0 end
$function$;
revoke all on function public.comunicados_pendentes_adm() from public, anon;
grant execute on function public.comunicados_pendentes_adm() to authenticated, service_role;

-- ===================================================================== G21 Suporte
create index if not exists suporte_msgs_nao_lidas_adm_idx on public.suporte_msgs (user_id) where not de_admin and not lida;
create table if not exists public.suporte_conversas_ult (
  user_id uuid primary key references auth.users(id) on delete cascade,
  ult_id bigint not null, ult_em timestamptz not null
);
create index if not exists suporte_conversas_ult_em_idx on public.suporte_conversas_ult (ult_em desc);
alter table public.suporte_conversas_ult enable row level security;
revoke all on table public.suporte_conversas_ult from public, anon, authenticated;
grant all on table public.suporte_conversas_ult to service_role;

create or replace function public._tg_suporte_ult()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  insert into public.suporte_conversas_ult as c (user_id, ult_id, ult_em) values (new.user_id, new.id, new.criado_em)
  on conflict (user_id) do update set ult_id = excluded.ult_id, ult_em = excluded.ult_em where c.ult_id < excluded.ult_id;
  return null;
end $function$;
revoke all on function public._tg_suporte_ult() from public, anon, authenticated;
drop trigger if exists tg_suporte_ult on public.suporte_msgs;
create trigger tg_suporte_ult after insert on public.suporte_msgs for each row execute function public._tg_suporte_ult();
-- carrega o que já existe (reaplicável: só avança)
insert into public.suporte_conversas_ult as c (user_id, ult_id, ult_em)
  select m.user_id, m.id, m.criado_em from public.suporte_msgs m
  join (select user_id, max(id) id from public.suporte_msgs group by user_id) x on x.id = m.id
on conflict (user_id) do update set ult_id = excluded.ult_id, ult_em = excluded.ult_em where c.ult_id < excluded.ult_id;

-- mesmas colunas, mesma ordem e mesmo limite de 100: candidatos = quem tem não lida + as 100 conversas mais recentes
create or replace function public.suporte_conversas()
returns table(user_id uuid, nome text, tipo text, status text, telefone text, ultima text, ultima_em timestamptz, ultima_admin boolean, nao_lidas bigint)
language plpgsql security definer set search_path to 'public' set jit to off as $function$
begin
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  return query
  with nl as (select m.user_id, count(*) n from public.suporte_msgs m where not m.de_admin and not m.lida group by m.user_id),
  c as (
    select k.user_id, k.ult_id from public.suporte_conversas_ult k where k.user_id in (select nl.user_id from nl)
    union
    (select k.user_id, k.ult_id from public.suporte_conversas_ult k order by k.ult_em desc limit 100)
  )
  select c.user_id, p.nome, p.tipo, p.status, p.telefone, u.texto, u.criado_em, u.de_admin, coalesce(nl.n, 0)
  from c join public.suporte_msgs u on u.id = c.ult_id
  left join nl on nl.user_id = c.user_id
  left join public.perfis p on p.user_id = c.user_id
  order by (coalesce(nl.n, 0) > 0) desc, u.criado_em desc limit 100;
end $function$;

create or replace function public.suporte_nao_lidas()
returns integer language plpgsql security definer set search_path to 'public' as $function$
begin
  if auth.uid() is null then return 0; end if;
  if public.is_dono() or public.tem_permissao('ver_ocorrencias') then
    return (select count(distinct m.user_id) from public.suporte_msgs m where not m.de_admin and not m.lida)::int;   -- usa o índice parcial
  end if;
  return (select count(*) from public.suporte_msgs m where m.user_id = auth.uid() and m.de_admin and not m.lida)::int;
end $function$;

-- ===================================================================== G2/G22 Mapa Operacional
-- antiga: mesmas colunas, agora EM SERVIÇO primeiro (antes "livre" vinha primeiro e o corte de 1.000 tirava quem estava em serviço)
create or replace function public.adm_motoboys()
returns table(user_id uuid, nome text, veiculo text, placa text, telefone text, lat double precision, lon double precision, atualizado_em timestamptz,
  situacao text, servico_numero bigint, servico_id uuid, rastreio_ver text, agora timestamptz)
language plpgsql security definer set search_path to 'public' set jit to off as $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select x.user_id, x.nome, x.veiculo, x.placa, x.telefone, x.lat, x.lon, x.quando, x.situacao, x.numero, x.sid, x.rastreio_ver, now()
    from public._adm_motoboys_base() x
    order by case x.situacao when 'em_servico' then 0 when 'escolhido' then 1 else 2 end, x.nome;
end $function$;

create or replace function public._adm_motoboys_base()
returns table(user_id uuid, nome text, veiculo text, placa text, telefone text, lat double precision, lon double precision, quando timestamptz,
  situacao text, numero bigint, sid uuid, rastreio_ver text, mudou timestamptz)
language sql stable security definer set search_path to 'public' set jit to off as $function$
  with srv as (
    select distinct on (s.pego_por) s.pego_por, s.id, s.numero, s.status, s.rastreio_ver, s.atualizado_em
    from public.servicos s where s.status in ('aceito','em_andamento') and s.pego_por is not null
    order by s.pego_por, (s.status = 'em_andamento') desc, s.atualizado_em desc
  ), pos as (
    select p.user_id, p.nome, p.veiculo, p.placa, p.telefone,
           case when r.atualizado_em is not null and r.atualizado_em > coalesce(l.atualizado_em,'-infinity') then r.lat else l.lat end as lat,
           case when r.atualizado_em is not null and r.atualizado_em > coalesce(l.atualizado_em,'-infinity') then r.lon else l.lon end as lon,
           greatest(l.atualizado_em, r.atualizado_em) as quando,
           srv.status as sst, srv.numero, srv.id as sid, srv.rastreio_ver,
           greatest(l.atualizado_em, r.atualizado_em, srv.atualizado_em, p.disponivel_em, p.atualizado_em) as mudou
    from public.perfis p
    join public.membros m on m.user_id = p.user_id and m.ativo and m.removido_em is null
    left join public.localizacoes l on l.user_id = p.user_id
    left join srv on srv.pego_por = p.user_id
    left join public.rastreios r on r.token_ver = srv.rastreio_ver
    where p.recebe and p.status = 'aprovado' and (p.disponivel or srv.status is not null)
  )
  select pos.user_id, pos.nome, pos.veiculo, pos.placa, pos.telefone, pos.lat, pos.lon, pos.quando,
         case when pos.sst = 'em_andamento' then 'em_servico' when pos.sst = 'aceito' then 'escolhido' else 'livre' end,
         pos.numero, pos.sid, pos.rastreio_ver, pos.mudou
  from pos
  where pos.lat is not null and (pos.quando > now() - interval '15 minutes' or pos.sst is not null)
$function$;
revoke all on function public._adm_motoboys_base() from public, anon, authenticated;
grant execute on function public._adm_motoboys_base() to service_role;

-- nova: em serviço primeiro, depois escolhidos, depois livres (mais recentes primeiro), com limite e totais.
-- Sem p_desde: a lista inteira (até o limite), cada linha [u, lat, lon, quando (s), sit, nº serviço, id serviço, rastreio, nome, veículo, placa, tel]
--   (sit: 0 em serviço, 1 escolhido, 2 livre). Arrays em vez de objetos: ~4× menos bytes.
-- Com p_desde (= 'agora' da resposta anterior): só quem mexeu desde então + todos em serviço/escolhidos (poucos), sem os
--   dados fixos ([u, lat, lon, quando, sit] e, fora os livres, + nº, id, rastreio), e 'saiu' = quem deixou de aparecer.
--   Quem o navegador ainda não conhece ele pede de novo com p_ids (devolve as linhas completas só desses).
create or replace function public.adm_motoboys_v2(p_desde timestamptz default null, p_limite int default 2000, p_ids uuid[] default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare r jsonb; lim int := least(greatest(coalesce(p_limite, 2000), 1), 5000); d timestamptz := p_desde - interval '3 seconds';
  inteira boolean := p_desde is null or p_ids is not null;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  with b as materialized (
    select x.*, case x.situacao when 'em_servico' then 0 when 'escolhido' then 1 else 2 end sc,
           row_number() over (order by case x.situacao when 'em_servico' then 0 when 'escolhido' then 1 else 2 end, x.quando desc nulls last, x.user_id) pos
    from public._adm_motoboys_base() x
  ), v as (select * from b where pos <= lim)
  select jsonb_build_object(
    'agora', now(), 'completa', p_desde is null and p_ids is null, 'limite', lim,
    'total', (select count(*) from b), 'em_servico', (select count(*) from b where sc = 0),
    'escolhido', (select count(*) from b where sc = 1), 'livre', (select count(*) from b where sc = 2),
    'cortado', (select count(*) from b) > lim,
    'l', coalesce((select jsonb_agg(case
            when inteira then jsonb_build_array(v.user_id, round(v.lat::numeric, 5), round(v.lon::numeric, 5), floor(extract(epoch from v.quando))::bigint, v.sc,
                                                v.numero, v.sid, v.rastreio_ver, v.nome, v.veiculo, v.placa, v.telefone)
            when v.sc = 2 then jsonb_build_array(v.user_id, round(v.lat::numeric, 5), round(v.lon::numeric, 5), floor(extract(epoch from v.quando))::bigint, v.sc)
            else jsonb_build_array(v.user_id, round(v.lat::numeric, 5), round(v.lon::numeric, 5), floor(extract(epoch from v.quando))::bigint, v.sc, v.numero, v.sid, v.rastreio_ver) end
          order by v.pos)
          from v where case when p_ids is not null then v.user_id = any(p_ids) when p_desde is null then true else v.sc <> 2 or v.mudou > d end), '[]'::jsonb),
    'saiu', case when p_desde is null or p_ids is not null then null else coalesce((
          select jsonb_agg(p.user_id) from public.perfis p left join public.localizacoes l on l.user_id = p.user_id
          where p.recebe and not exists (select 1 from v where v.user_id = p.user_id)
            and (p.disponivel_em > d or p.atualizado_em > d
                 or (l.atualizado_em <= now() - interval '15 minutes' and l.atualizado_em > d - interval '15 minutes'))), '[]'::jsonb) end
  ) into r;
  return r;
end $function$;
drop function if exists public.adm_motoboys_v2(timestamptz, int);
revoke all on function public.adm_motoboys_v2(timestamptz, int, uuid[]) from public, anon;
grant execute on function public.adm_motoboys_v2(timestamptz, int, uuid[]) to authenticated, service_role;

-- ===================================================================== G2 Gestão (painel da empresa): sem corte de 1.000
-- mesmo conteúdo de gestao_servicos(), num jsonb só, com o total do período (o limite de 5.000 continua e agora avisa)
create or replace function public.gestao_servicos_json(p_ini date, p_fim date)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare me public.perfis := public._perfil_ativo(); n int;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not me.gestao then raise exception 'O painel de gestão não está liberado para sua conta. Fale com o suporte do Soltou, Pegou.'; end if;
  if p_ini is null or p_fim is null or p_fim < p_ini or p_fim - p_ini > 400 then raise exception 'Período inválido'; end if;
  select count(*) into n from public.servicos s where s.criado_por = auth.uid()
    and s.criado_em >= (p_ini::timestamp at time zone 'America/Sao_Paulo') and s.criado_em < ((p_fim + 1)::timestamp at time zone 'America/Sao_Paulo');
  return jsonb_build_object('total', n, 'limite', 5000,
    'linhas', coalesce((select jsonb_agg(to_jsonb(g)) from public.gestao_servicos(p_ini, p_fim) g), '[]'::jsonb));
end $function$;
revoke all on function public.gestao_servicos_json(date, date) from public, anon;
grant execute on function public.gestao_servicos_json(date, date) to authenticated, service_role;

-- ===================================================================== infra_uso (SQL Editor + plano certo)
-- Plano: select public.infra_uso('pro')  ou  guarde de vez:  update public.adm_ajustes set valor = '"pro"' where chave = 'plano';
-- Pode chamar: o dono logado no app, ou o próprio painel da Supabase (SQL Editor: sem usuário logado, sessão que não é a do
-- PostgREST), ou a chave service_role. Não mostra dado pessoal: só nomes de tabelas, contagens e tamanhos.
create or replace function public.infra_uso(p_plano text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare r jsonb; pl text; lim_db int; lim_arq int; lim_rt int;
begin
  if not (public.is_dono()
          or (auth.uid() is null and session_user::text <> 'authenticator')
          or coalesce(auth.role(), '') = 'service_role') then
    raise exception 'Apenas o dono'; end if;
  pl := lower(coalesce(nullif(btrim(p_plano), ''), (select valor #>> '{}' from public.adm_ajustes where chave = 'plano'), 'free'));
  if pl not in ('free', 'pro') then raise exception 'Plano inválido: use free ou pro'; end if;
  -- limites lidos em supabase.com/pricing (23–26/12/2026): grátis 500 MB/1 GB/200 tempo real; Pro 8 GB/100 GB/500 tempo real
  if pl = 'pro' then lim_db := 8192; lim_arq := 102400; lim_rt := 500; else lim_db := 500; lim_arq := 1024; lim_rt := 200; end if;
  select jsonb_build_object(
    'medido_em', now(), 'plano', pl,
    'banco_mb', round(pg_database_size(current_database()) / 1048576.0, 1),
    'banco_limite_mb', lim_db,
    'maiores_tabelas', (select coalesce(jsonb_agg(t order by (t->>'mb')::numeric desc), '[]'::jsonb) from (
        select jsonb_build_object('tabela', n.nspname || '.' || c.relname,
                                  'mb', round(pg_total_relation_size(c.oid) / 1048576.0, 2),
                                  'indices_mb', round(pg_indexes_size(c.oid) / 1048576.0, 2),
                                  'linhas', greatest(c.reltuples, 0)::bigint) t
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname in ('public', 'auth', 'storage')
        order by pg_total_relation_size(c.oid) desc limit 8) x),
    'arquivos', (select coalesce(jsonb_agg(jsonb_build_object('pasta', bucket_id, 'arquivos', n, 'mb', mb) order by mb desc), '[]'::jsonb) from (
        select bucket_id, count(*) n, round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0, 1) mb
        from storage.objects group by bucket_id) b),
    'arquivos_total_mb', (select round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0, 1) from storage.objects),
    'arquivos_limite_mb', lim_arq,
    'tempo_real_limite_conexoes', lim_rt,
    'conexoes', (select count(*) from pg_stat_activity),
    'conexoes_limite', current_setting('max_connections')::int,
    'fretes_ultimos_30_dias', (select count(*) from public.servicos where criado_em > now() - interval '30 days'),
    'usuarios_entraram_30_dias', (select count(*) from auth.users where last_sign_in_at > now() - interval '30 days')
  ) into r;
  return r;
end $function$;
revoke all on function public.infra_uso(text) from public, anon;
grant execute on function public.infra_uso(text) to authenticated, service_role;

create or replace function public.infra_uso()
returns jsonb language sql stable security definer set search_path to 'public' as $function$
  select public.infra_uso(null::text)
$function$;
revoke all on function public.infra_uso() from public, anon;
grant execute on function public.infra_uso() to authenticated, service_role;

commit;
