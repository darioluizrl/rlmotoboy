-- 95-cadastros.sql — tela "Motoboys e motoristas › Cadastros" do admin (painel-cad, 26/12/2026)
-- Aplicar DEPOIS da 93 (e da 94, se existir; não depende dela). Reaplicável (pode rodar 2×): só create or replace.
-- Não muda regra de negócio (quem pode pegar frete continua igual). Só acrescenta ao jsonb de adm_cadastros —
-- todas as chaves antigas continuam lá com o mesmo significado (o app antigo usa ndocs/ndocs_nec/falta/kpis).
--
-- Custo medido no espelho (10 mil cadastros, dono, 1ª página): ~85 ms na 89 → ~110 ms aqui.
--
-- O que muda:
--   1. Contadores que SOMAM O TOTAL. Antes "Aprovados" (18) e "Com pendência" (8) contavam o mesmo cadastro duas vezes.
--      Agora a tela usa a partição: Em análise + Aprovados completos + Aprovados com pendência + Recusados + Bloqueados = Todos.
--      kpis ganha: aprovado_ok (aprovado e nada faltando), aprovado_pend (aprovado e falta algo),
--      aprovado_sem_docs (aprovado e falta algum DOCUMENTO obrigatório — subconjunto de aprovado_pend).
--      kpis.aprovado continua = aprovado_ok + aprovado_pend; kpis.faltando continua = qualquer situação com algo faltando.
--   2. Docs: cada linha ganha ndocs_ok = documentos OBRIGATÓRIOS enviados (nunca passa de ndocs_nec).
--      ndocs (antigo) contava qualquer tipo enviado, inclusive opcional/que não se aplica → aparecia "3/2".
--      E docs_falta = só os documentos obrigatórios que faltam (mesmos nomes de "falta").
--   3. Filtros novos em p_filtro: 'aprovado_ok', 'aprovado_pend', 'sem_docs' (aprovado sem documento obrigatório).
--      Os antigos ('', 'pendente', 'aprovado', 'recusado', 'bloqueado', 'faltando') continuam iguais.
--   4. perm: o que quem chamou pode fazer na lista — {bloquear, excluir}. Dono sempre true; admin segue
--      config_sistema 'permissoes' (admin_bloquear / admin_excluir; sem a chave = true, igual a _perm_admin da 50).
--      É só para a tela esconder os botões: bloquear_cadastro/excluir_cadastro continuam conferindo no banco.
begin;

-- Lista de cadastros paginada (parte da versão da 89; mesmas entradas, mesmas chaves de saída + as novas acima).
create or replace function public.adm_cadastros(p_q text default null, p_tipo text default null, p_filtro text default null,
  p_limite int default 50, p_offset int default 0, p_convite text default null, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path to 'public' set plan_cache_mode to 'force_custom_plan' set jit to off as $function$
declare
  ver_tudo boolean; r jsonb; eu uuid := auth.uid(); dono boolean; pm jsonb;
  lim int := least(greatest(coalesce(p_limite, 50), 1), case when p_convite is not null then 1000 else 500 end);
  pul int := greatest(coalesce(p_offset, 0), 0);
  q text := nullif(btrim(coalesce(p_q, '')), ''); qd text := regexp_replace(coalesce(p_q, ''), '\D', '', 'g');
  so_um boolean := p_user is not null or p_convite is not null;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  dono := public.is_dono();
  ver_tudo := dono or public.tem_permissao('ver_ocorrencias');
  select c.valor into pm from public.config_sistema c where c.chave = 'permissoes';
  with d as (
    select x.user_id, array_agg(distinct x.tipo) tipos from public.documentos x
    where (ver_tudo or x.user_id = eu) and (p_user is null or x.user_id = p_user)
    group by x.user_id
  ), b0 as materialized (   -- materialized: senão _cad_falta roda uma vez por uso de "falta" lá embaixo
    select p.user_id, p.nome, p.email, p.tipo, p.pessoa, p.documento, p.telefone, p.cidade, p.veiculo, p.placa, p.modelo,
           p.cnh_validade, p.status, p.motivo, p.convite, p.aprovado_em, p.aprovado_por, p.criado_em, p.atualizado_em,
           p.envia, p.recebe, p.equipe, p.bloqueado_ate, p.bloqueio_motivo, p.marca_nome,
           coalesce(array_length(d.tipos, 1), 0) as ndocs,
           (case when p.recebe then 3 + (p.veiculo = 'caminhao')::int + (p.pessoa = 'pj' and p.envia)::int
                 else 2 + (p.pessoa = 'pj')::int end) as ndocs_nec,
           -- obrigatórios enviados (MESMA regra de ndocs_nec, de _cad_falta e de cadDocsNecessarios() no navegador)
           coalesce('selfie' = any(d.tipos), false)::int + coalesce('cnh' = any(d.tipos), false)::int
             + coalesce(p.recebe and 'crlv' = any(d.tipos), false)::int
             + coalesce(p.recebe and p.veiculo = 'caminhao' and 'antt' = any(d.tipos), false)::int
             + coalesce(p.pessoa = 'pj' and (not p.recebe or p.envia) and 'cnpj' = any(d.tipos), false)::int as ndocs_ok,
           public._cad_falta(p.recebe, p.envia, p.pessoa, p.equipe, p.nome, p.documento, p.telefone, p.cidade, p.veiculo, p.placa,
                             p.modelo, p.cnh_validade, p.pix_chave, p.pix_nome, p.pix_banco, d.tipos) as falta
    from public.perfis p left join d on d.user_id = p.user_id
    where (ver_tudo or p.user_id = eu) and (p_user is null or p.user_id = p_user)
      and (p_convite is null or p.convite = p_convite)
  ), base as (
    -- só os documentos de "falta" (o resto de "falta" é dado: PIX, cidade, placa…); array_remove mantém a ordem
    select b0.*, array_remove(array[case when 'Selfie' = any(b0.falta) then 'Selfie' end,
                                    case when 'CNH' = any(b0.falta) then 'CNH' end,
                                    case when 'Documento com foto do responsável' = any(b0.falta) then 'Documento com foto do responsável' end,
                                    case when 'Documento do veículo' = any(b0.falta) then 'Documento do veículo' end,
                                    case when 'Registro ANTT' = any(b0.falta) then 'Registro ANTT' end,
                                    case when 'Cartão CNPJ ou contrato social' = any(b0.falta) then 'Cartão CNPJ ou contrato social' end], null) as docs_falta
    from b0
  ), f as (
    select b.* from base b
    where public._cad_tipo_tem(p_tipo, b.recebe, b.envia, b.pessoa, b.equipe, b.veiculo)
      and (coalesce(p_filtro, '') = ''
           or (p_filtro = 'faltando' and cardinality(b.falta) > 0)
           or (p_filtro = 'aprovado_ok' and b.status = 'aprovado' and cardinality(b.falta) = 0)
           or (p_filtro = 'aprovado_pend' and b.status = 'aprovado' and cardinality(b.falta) > 0)
           or (p_filtro = 'sem_docs' and b.status = 'aprovado' and cardinality(b.docs_falta) > 0)
           or b.status = p_filtro)
      and (q is null or b.nome ilike '%' || q || '%' or coalesce(b.marca_nome, '') ilike '%' || q || '%' or coalesce(b.email, '') ilike '%' || q || '%'
           or coalesce(b.cidade, '') ilike '%' || q || '%' or replace(coalesce(b.placa, ''), '-', '') ilike '%' || replace(q, '-', '') || '%'
           or (length(qd) >= 4 and q !~ '[[:alpha:]]' and (b.telefone like '%' || qd || '%' or b.documento like '%' || qd || '%')))
  )
  select jsonb_build_object(
    'total', (select count(*) from f),
    'limite', lim, 'offset', pul,
    'perm', jsonb_build_object('bloquear', dono or coalesce((pm->>'admin_bloquear')::boolean, true),
                               'excluir',  dono or coalesce((pm->>'admin_excluir')::boolean, true)),
    'kpis', case when so_um then null else (select jsonb_build_object('todos', count(*),
        'pendente', count(*) filter (where status = 'pendente'), 'aprovado', count(*) filter (where status = 'aprovado'),
        'recusado', count(*) filter (where status = 'recusado'), 'bloqueado', count(*) filter (where status = 'bloqueado'),
        'faltando', count(*) filter (where cardinality(falta) > 0),
        'aprovado_ok', count(*) filter (where status = 'aprovado' and cardinality(falta) = 0),
        'aprovado_pend', count(*) filter (where status = 'aprovado' and cardinality(falta) > 0),
        'aprovado_sem_docs', count(*) filter (where status = 'aprovado' and cardinality(docs_falta) > 0)) from base) end,
    'tipos', case when so_um then null else (select jsonb_object_agg(t, (select count(*) from base b where public._cad_tipo_tem(t, b.recebe, b.envia, b.pessoa, b.equipe, b.veiculo)))
        from unnest(array['', 'motoboy', 'motorista', 'empresa', 'pessoa', 'ambos', 'equipe']) t) end,
    'convites', case when so_um then null else coalesce((select jsonb_object_agg(convite, n) from (select convite, count(*) n from base where convite is not null group by convite) c), '{}'::jsonb) end,
    'linhas', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id', z.user_id, 'nome', z.nome, 'email', z.email, 'tipo', z.tipo, 'pessoa', z.pessoa, 'documento', z.documento,
        'telefone', z.telefone, 'cidade', z.cidade, 'veiculo', z.veiculo, 'placa', z.placa, 'modelo', z.modelo, 'cnh_validade', z.cnh_validade,
        'status', z.status, 'motivo', z.motivo, 'convite', z.convite, 'aprovado_em', z.aprovado_em, 'aprovado_por', z.aprovado_por,
        'liberou', case when z.aprovado_por is null then null else coalesce((select coalesce(nullif(m.nome, ''), nullif(m.email, '')) from public.membros m where m.user_id = z.aprovado_por), 'administrador') end,
        'criado_em', z.criado_em, 'atualizado_em', z.atualizado_em, 'envia', z.envia, 'recebe', z.recebe, 'equipe', z.equipe,
        'bloqueado_ate', z.bloqueado_ate, 'bloqueio_motivo', z.bloqueio_motivo, 'ndocs', z.ndocs, 'ndocs_nec', z.ndocs_nec, 'falta', to_jsonb(z.falta),
        'ndocs_ok', z.ndocs_ok, 'docs_falta', to_jsonb(z.docs_falta))
        order by z.criado_em desc, z.user_id)
      from (select * from f order by criado_em desc, user_id limit lim offset pul) z), '[]'::jsonb)
  ) into r;
  return r;
end $function$;
revoke all on function public.adm_cadastros(text, text, text, int, int, text, uuid) from public, anon;
grant execute on function public.adm_cadastros(text, text, text, int, int, text, uuid) to authenticated, service_role;

commit;
