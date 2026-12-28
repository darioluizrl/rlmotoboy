-- 98-cadastros.sql — tela "Motoboys e motoristas › Cadastros" do admin (painel-cad, 26/12/2026)
-- Ordem: 84..93 → 95 → 96 → 97 → 98. Não depende da 97 (pode vir antes ou depois dela). Reaplicável (pode rodar 2×):
-- só create or replace. Veículos da 96: utilitario_medio e furgao entram nas contagens; "motorista" (_cad_tipo_tem) já é
-- todo veículo que não é moto; documentos: a 96 não mudou o que é exigido (ANTT só para caminhão, igual a _cad_falta e
-- a cadDocsNecessarios() no navegador).
-- Não muda regra de negócio (quem pode pegar frete continua igual). Só acrescenta ao jsonb de adm_cadastros —
-- todas as chaves antigas continuam lá com o mesmo significado (o app antigo usa ndocs/ndocs_nec/falta/kpis).
--
-- Custo medido no espelho (10 mil cadastros, dono, 1ª página): ~85 ms na 89 → ~110 ms na 1ª rodada da 98 → ~125–140 ms
-- com os filtros e as contagens da 2ª rodada (testes/cadastros-medir.sql; com filtros que cortam a lista, ~120 ms).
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
--   5. (2ª rodada) Filtros combinados, sem mudar a assinatura (o teste admin.sql confere a assinatura da 89):
--      p_filtro pode ser um texto simples (como antes) OU um objeto JSON (texto começando com "{"):
--        {"s": situação (mesmos valores de antes), "f": ["selfie","cnh","veiculo","validade","pix","dados","cnpj"] (o que falta),
--         "v": ["moto","carro","utilitario","utilitario_medio","furgao","caminhao"] (os da 96; qualquer valor de perfis.veiculo),
--         "c": ["São Paulo", ...] (cidade, sem diferença de maiúscula/espaços),
--         "d": 7 | 30 (cadastrados nos últimos N dias), "o": "novos" | "antigos" | "nome" | "pend" (ordem)}
--      Dentro de um grupo vale QUALQUER um (ou); entre grupos, TODOS (e). Uma chave que não existe = sem filtro.
--      Com o banco ainda na 89 um p_filtro JSON não casa com nada (total 0) — o site só manda JSON depois de ver "contagens".
--      Resposta ganha "contagens" (cada grupo contado com TODOS os outros filtros aplicados, menos o dele mesmo):
--        sit {todos, pendente, aprovado_ok, aprovado_pend, recusado, bloqueado, aprovado, faltando, sem_docs},
--        falta {selfie, cnh, veiculo, validade, pix, dados, cnpj}, veic {moto, carro, utilitario, utilitario_medio, furgao, caminhao},
--        cid [{c, n}] (até 40 cidades, mais cadastros primeiro), tipos {'' , motoboy, ...}, periodo {"7", "30", "tudo"}
--      e "filtros" (o que o banco entendeu). kpis/tipos antigos continuam sobre a base inteira, como antes.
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
  fj jsonb; sit text := p_filtro; ff text[]; fv text[]; fc text[]; fd int; ord text := 'novos';
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if left(btrim(coalesce(p_filtro, '')), 1) = '{' then
    begin fj := p_filtro::jsonb; exception when others then raise exception 'Filtro inválido'; end;
    sit := nullif(fj->>'s', '');
    select array_agg(x) into ff from jsonb_array_elements_text(case when jsonb_typeof(fj->'f') = 'array' then fj->'f' else '[]' end) x;
    select array_agg(x) into fv from jsonb_array_elements_text(case when jsonb_typeof(fj->'v') = 'array' then fj->'v' else '[]' end) x;
    select array_agg(lower(btrim(x))) into fc from jsonb_array_elements_text(case when jsonb_typeof(fj->'c') = 'array' then fj->'c' else '[]' end) x;
    fd := case when (fj->>'d') ~ '^\d{1,4}$' and (fj->>'d')::int > 0 then (fj->>'d')::int end;
    ord := case when fj->>'o' in ('novos', 'antigos', 'nome', 'pend') then fj->>'o' else 'novos' end;
  end if;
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
  ), m as materialized (
    -- uma coluna por grupo de filtro (m_*): a lista usa todas; as contagens de cada grupo usam todas menos a dele
    select b.*, x.*,
           lower(btrim(coalesce(b.cidade, ''))) as cid_k,
           public._cad_tipo_tem(p_tipo, b.recebe, b.envia, b.pessoa, b.equipe, b.veiculo) as m_tipo,
           (coalesce(sit, '') = ''
            or (sit = 'faltando' and cardinality(b.falta) > 0)
            or (sit = 'aprovado_ok' and b.status = 'aprovado' and cardinality(b.falta) = 0)
            or (sit = 'aprovado_pend' and b.status = 'aprovado' and cardinality(b.falta) > 0)
            or (sit = 'sem_docs' and b.status = 'aprovado' and cardinality(x.docs_falta) > 0)
            or b.status = sit) as m_sit,
           (q is null or b.nome ilike '%' || q || '%' or coalesce(b.marca_nome, '') ilike '%' || q || '%' or coalesce(b.email, '') ilike '%' || q || '%'
            or coalesce(b.cidade, '') ilike '%' || q || '%' or replace(coalesce(b.placa, ''), '-', '') ilike '%' || replace(q, '-', '') || '%'
            or (length(qd) >= 4 and q !~ '[[:alpha:]]' and (b.telefone like '%' || qd || '%' or b.documento like '%' || qd || '%'))) as m_q,
           (ff is null or ('selfie' = any(ff) and x.fa_selfie) or ('cnh' = any(ff) and x.fa_cnh) or ('veiculo' = any(ff) and x.fa_veiculo)
            or ('validade' = any(ff) and x.fa_validade) or ('pix' = any(ff) and x.fa_pix) or ('dados' = any(ff) and x.fa_dados)
            or ('cnpj' = any(ff) and x.fa_cnpj)) as m_falta,
           (fv is null or b.veiculo = any(fv)) as m_veic,
           (fc is null or lower(btrim(coalesce(b.cidade, ''))) = any(fc)) as m_cid,
           (fd is null or b.criado_em >= now() - make_interval(days => fd)) as m_dias
    from b0 b cross join lateral (select
           -- só os documentos de "falta" (o resto de "falta" é dado: PIX, cidade, placa…); array_remove mantém a ordem
           array_remove(array[case when 'Selfie' = any(b.falta) then 'Selfie' end,
                              case when 'CNH' = any(b.falta) then 'CNH' end,
                              case when 'Documento com foto do responsável' = any(b.falta) then 'Documento com foto do responsável' end,
                              case when 'Documento do veículo' = any(b.falta) then 'Documento do veículo' end,
                              case when 'Registro ANTT' = any(b.falta) then 'Registro ANTT' end,
                              case when 'Cartão CNPJ ou contrato social' = any(b.falta) then 'Cartão CNPJ ou contrato social' end], null) as docs_falta,
           -- grupos do "O que falta" (chips da tela)
           (b.falta && array['Selfie']) as fa_selfie,
           (b.falta && array['CNH', 'Documento com foto do responsável']) as fa_cnh,
           (b.falta && array['Documento do veículo', 'Registro ANTT']) as fa_veiculo,
           (b.falta && array['Validade da CNH', 'CNH vencida']) as fa_validade,
           (b.falta && array['Chave PIX', 'Titular do PIX', 'Banco do PIX']) as fa_pix,
           (b.falta && array['Nome', 'CPF', 'CNPJ', 'WhatsApp', 'Cidade', 'Veículo', 'Placa', 'Modelo do veículo']) as fa_dados,
           (b.falta && array['Cartão CNPJ ou contrato social']) as fa_cnpj
           offset 0) x   -- offset 0: calcula uma vez por linha (sem copiar as expressões para cada uso)
  ), f as (
    select * from m where m_tipo and m_sit and m_q and m_falta and m_veic and m_cid and m_dias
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
        'aprovado_sem_docs', count(*) filter (where status = 'aprovado' and cardinality(docs_falta) > 0)) from m) end,
    'tipos', case when so_um then null else (select jsonb_build_object('', count(*), 'motoboy', count(*) filter (where public._cad_tipo_tem('motoboy', recebe, envia, pessoa, equipe, veiculo)), 'motorista', count(*) filter (where public._cad_tipo_tem('motorista', recebe, envia, pessoa, equipe, veiculo)), 'empresa', count(*) filter (where public._cad_tipo_tem('empresa', recebe, envia, pessoa, equipe, veiculo)), 'pessoa', count(*) filter (where public._cad_tipo_tem('pessoa', recebe, envia, pessoa, equipe, veiculo)), 'ambos', count(*) filter (where public._cad_tipo_tem('ambos', recebe, envia, pessoa, equipe, veiculo)), 'equipe', count(*) filter (where public._cad_tipo_tem('equipe', recebe, envia, pessoa, equipe, veiculo))) from m) end,
    'convites', case when so_um then null else coalesce((select jsonb_object_agg(convite, n) from (select convite, count(*) n from m where convite is not null group by convite) c), '{}'::jsonb) end,
    'filtros', jsonb_build_object('s', coalesce(sit, ''), 'f', coalesce(to_jsonb(ff), '[]'), 'v', coalesce(to_jsonb(fv), '[]'), 'c', coalesce(to_jsonb(fc), '[]'),
                                  'd', fd, 'o', ord),
    'contagens', case when so_um then null else jsonb_build_object(
      'sit', (select jsonb_build_object('todos', count(*),
          'pendente', count(*) filter (where status = 'pendente'), 'aprovado', count(*) filter (where status = 'aprovado'),
          'recusado', count(*) filter (where status = 'recusado'), 'bloqueado', count(*) filter (where status = 'bloqueado'),
          'faltando', count(*) filter (where cardinality(falta) > 0),
          'aprovado_ok', count(*) filter (where status = 'aprovado' and cardinality(falta) = 0),
          'aprovado_pend', count(*) filter (where status = 'aprovado' and cardinality(falta) > 0),
          'sem_docs', count(*) filter (where status = 'aprovado' and cardinality(docs_falta) > 0))
        from m where m_tipo and m_q and m_falta and m_veic and m_cid and m_dias),
      'falta', (select jsonb_build_object('selfie', count(*) filter (where fa_selfie), 'cnh', count(*) filter (where fa_cnh),
          'veiculo', count(*) filter (where fa_veiculo), 'validade', count(*) filter (where fa_validade), 'pix', count(*) filter (where fa_pix),
          'dados', count(*) filter (where fa_dados), 'cnpj', count(*) filter (where fa_cnpj))
        from m where m_tipo and m_sit and m_q and m_veic and m_cid and m_dias),
      'veic', (select jsonb_build_object('moto', count(*) filter (where veiculo = 'moto'), 'carro', count(*) filter (where veiculo = 'carro'),
          'utilitario', count(*) filter (where veiculo = 'utilitario'),
          'utilitario_medio', count(*) filter (where veiculo = 'utilitario_medio'), 'furgao', count(*) filter (where veiculo = 'furgao'),
          'caminhao', count(*) filter (where veiculo = 'caminhao'))
        from m where m_tipo and m_sit and m_q and m_falta and m_cid and m_dias),
      'cid', coalesce((select jsonb_agg(jsonb_build_object('c', c, 'n', n) order by n desc, c) from (
          -- nome mais usado de cada cidade (sem diferença de maiúscula/espaços); as escolhidas entram mesmo fora das 40
          select mode() within group (order by btrim(cidade)) c, count(*) n, cid_k from m
          where cid_k <> '' and m_tipo and m_sit and m_q and m_falta and m_veic and m_dias group by cid_k
          order by (fc is not null and cid_k = any(fc)) desc, count(*) desc, cid_k limit 40) x), '[]'::jsonb),
      'tipos', (select jsonb_build_object('', count(*), 'motoboy', count(*) filter (where public._cad_tipo_tem('motoboy', recebe, envia, pessoa, equipe, veiculo)), 'motorista', count(*) filter (where public._cad_tipo_tem('motorista', recebe, envia, pessoa, equipe, veiculo)), 'empresa', count(*) filter (where public._cad_tipo_tem('empresa', recebe, envia, pessoa, equipe, veiculo)), 'pessoa', count(*) filter (where public._cad_tipo_tem('pessoa', recebe, envia, pessoa, equipe, veiculo)), 'ambos', count(*) filter (where public._cad_tipo_tem('ambos', recebe, envia, pessoa, equipe, veiculo)), 'equipe', count(*) filter (where public._cad_tipo_tem('equipe', recebe, envia, pessoa, equipe, veiculo))) from m where m_sit and m_q and m_falta and m_veic and m_cid and m_dias),
      'periodo', (select jsonb_build_object('7', count(*) filter (where criado_em >= now() - interval '7 days'),
          '30', count(*) filter (where criado_em >= now() - interval '30 days'), 'tudo', count(*))
        from m where m_tipo and m_sit and m_q and m_falta and m_veic and m_cid)) end,
    'linhas', coalesce((select jsonb_agg(jsonb_build_object(
        'user_id', z.user_id, 'nome', z.nome, 'email', z.email, 'tipo', z.tipo, 'pessoa', z.pessoa, 'documento', z.documento,
        'telefone', z.telefone, 'cidade', z.cidade, 'veiculo', z.veiculo, 'placa', z.placa, 'modelo', z.modelo, 'cnh_validade', z.cnh_validade,
        'status', z.status, 'motivo', z.motivo, 'convite', z.convite, 'aprovado_em', z.aprovado_em, 'aprovado_por', z.aprovado_por,
        'liberou', case when z.aprovado_por is null then null else coalesce((select coalesce(nullif(m.nome, ''), nullif(m.email, '')) from public.membros m where m.user_id = z.aprovado_por), 'administrador') end,
        'criado_em', z.criado_em, 'atualizado_em', z.atualizado_em, 'envia', z.envia, 'recebe', z.recebe, 'equipe', z.equipe,
        'bloqueado_ate', z.bloqueado_ate, 'bloqueio_motivo', z.bloqueio_motivo, 'ndocs', z.ndocs, 'ndocs_nec', z.ndocs_nec, 'falta', to_jsonb(z.falta),
        'ndocs_ok', z.ndocs_ok, 'docs_falta', to_jsonb(z.docs_falta))
        order by z.k1 asc nulls last, z.k2 desc nulls last, z.k3 asc nulls last, z.k4 desc nulls last, z.user_id)
      from (select f.*, case when ord = 'nome' then lower(f.nome) end k1, case when ord = 'pend' then cardinality(f.falta) end k2,
                   case when ord = 'antigos' then f.criado_em end k3, case when ord <> 'antigos' then f.criado_em end k4
            from f order by k1 asc nulls last, k2 desc nulls last, k3 asc nulls last, k4 desc nulls last, user_id limit lim offset pul) z), '[]'::jsonb)
  ) into r;
  return r;
end $function$;
revoke all on function public.adm_cadastros(text, text, text, int, int, text, uuid) from public, anon;
grant execute on function public.adm_cadastros(text, text, text, int, int, text, uuid) to authenticated, service_role;

commit;
