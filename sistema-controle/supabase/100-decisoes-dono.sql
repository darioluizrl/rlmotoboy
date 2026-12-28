-- 100-decisoes-dono.sql — três decisões do dono (28/12/2026)
-- Ordem: 84..93 → 95 → 96 → 97 → 98 → 99 → 100. Usa cfg_parametros, _p e _pb da 97. Reaplicável (pode rodar 2×).
--
-- 1. Documentos para pegar frete (parâmetro cadastro.exigir_docs_para_pegar, padrão LIGADO, o dono pode desligar no painel).
--    Ligado: só pega frete quem enviou os documentos obrigatórios de quem pega (os mesmos de _cad_falta e de
--    cadDocsNecessarios() no app): Selfie, CNH, Documento do veículo (CRLV) e, para caminhão, Registro ANTT.
--    Cadastro da equipe (perfis.equipe) não precisa, igual a _cad_falta. O Cartão CNPJ não entra (não é documento de quem pega).
--    - _docs_faltando_pegar(uid) → text[] com os nomes do que falta (uso interno).
--    - servico_candidatar: barra com "Para pegar fretes, envie em Meu cadastro: Selfie, CNH e Documento do veículo." (só o que falta).
--      É por ela que o motoboy se candidata e aceita o agendado.
--    - servico_escolher: a empresa escolhendo um candidato que se candidatou ANTES de a regra valer (ou que apagou documento
--      depois) recebe "Este motoboy ainda não enviou os documentos obrigatórios. Escolha outro." Não há outro caminho que
--      ponha pego_por num frete (conferido: só essas duas funções fazem "status = 'aceito'").
--    - A lista de fretes (servicos_proximos) e o botão Disponível NÃO mudam: o motoboy continua vendo os fretes, e o app mostra o
--      aviso "Envie seus documentos para pegar fretes" (o app já tem os documentos do próprio cadastro e lê o parâmetro de cfg_publico).
--    - dono_docs_pegar_resumo(): quantos aprovados que pegam frete estão sem os documentos agora (só o dono; aviso no painel).
-- 2. Viagem só para moto (parâmetro viagem.so_moto, padrão LIGADO, avançado).
--    servico_soltar: a viagem (cobrança por km e prazo de entrega, acima de viagem.km_minimo com 1 entrega e encaixe) só vale
--    para veiculo = 'moto'. Os outros veículos seguem a tabela deles em qualquer distância; para eles o encaixe não vira viagem,
--    o padrão do encaixe é "não" (como num frete curto) e o erro "Viagem ... com mais de uma entrega não pode ser encaixe"
--    não se aplica (carro/utilitário com 2 entregas a 120 km podem aceitar encaixe, pela tabela). Desligado: como antes (todos).
-- 3. Menu (só no app): nada no banco.
--
-- As três funções partem do corpo vivo (prod_modelo = produção com 84..99) e só ganham um trecho, como a 97 fez:
-- replace de um trecho exato, com trava "não achei o trecho" se o corpo for outro. Já aplicada = pula.
-- Desfazer: volta-100.sql.
begin;

do $$ begin
  if to_regclass('public.cfg_parametros') is null or to_regprocedure('public._pb(text,boolean)') is null
     or to_regprocedure('public._p(text,numeric)') is null or to_regprocedure('public.cfg_publico()') is null
     or to_regprocedure('public._exige_dono()') is null
     or not exists (select 1 from pg_proc where oid = 'public.servico_soltar(jsonb)'::regprocedure and prosrc like '%viagem.km_minimo%') then
    raise exception '100-decisoes-dono: aplique a 97-painel-dono antes desta migração'; end if;
end $$;

-- ───────────────────────── parâmetros (Painel do dono) ─────────────────────────
do $$ begin perform set_config('sp.cfg_sem_hist', 'on', true); end $$;
insert into public.cfg_parametros as c (chave, grupo, nivel, tipo, valor, padrao, minimo, maximo, max_itens, unidade, publico, rotulo, ajuda, ordem)
values
 ('cadastro.exigir_docs_para_pegar', 'cadastro', 'simples', 'bool', 'true'::jsonb, 'true'::jsonb, null, null, null, null, true,
  'Exigir documentos para pegar frete',
  'Ligado: o motoboy ou motorista só pega frete depois de enviar em Meu cadastro a selfie, a CNH e o documento do veículo (caminhão: também o Registro ANTT). Ele continua vendo os fretes, com um aviso para enviar. Desligado: basta estar aprovado e com o PIX completo.', 35),
 ('viagem.so_moto', 'viagem', 'avancado', 'bool', 'true'::jsonb, 'true'::jsonb, null, null, null, null, true,
  'Viagem com encaixe só para moto',
  'Ligado: o preço por km da viagem (frete longo com 1 entrega e encaixe) vale só para a moto; carro, utilitários e Iveco/Master seguem sempre a tabela deles. Desligado: vale para todos os veículos.', 93)
on conflict (chave) do nothing;
do $$ begin perform set_config('sp.cfg_sem_hist', '', true); end $$;

-- ───────────────────────── documentos de quem pega ─────────────────────────
-- "a, b e c" (mensagens)
create or replace function public._lista_e(a text[])
returns text language sql immutable set search_path to 'public' as $function$
  select case when cardinality(a) <= 1 then coalesce(a[1], '')
              else array_to_string(a[1:cardinality(a)-1], ', ') || ' e ' || a[cardinality(a)] end $function$;
revoke all on function public._lista_e(text[]) from public, anon, authenticated;
grant execute on function public._lista_e(text[]) to service_role;

-- o que falta entre os documentos obrigatórios de quem pega (mesma regra de _cad_falta com p_recebe = true)
create or replace function public._docs_faltando_pegar(p_user uuid)
returns text[] language sql stable security definer set search_path to 'public' as $function$
  select coalesce((
    select case when p.equipe then '{}'::text[] else array_remove(array[
             case when not ('selfie' = any(d.t)) then 'Selfie' end,
             case when not ('cnh' = any(d.t)) then 'CNH' end,
             case when not ('crlv' = any(d.t)) then 'Documento do veículo' end,
             case when p.veiculo = 'caminhao' and not ('antt' = any(d.t)) then 'Registro ANTT' end], null) end
    from public.perfis p
    cross join lateral (select coalesce(array_agg(distinct x.tipo), '{}'::text[]) t from public.documentos x where x.user_id = p.user_id) d
    where p.user_id = p_user), '{}'::text[]) $function$;
revoke all on function public._docs_faltando_pegar(uuid) from public, anon, authenticated;
grant execute on function public._docs_faltando_pegar(uuid) to service_role;

-- aviso do Painel do dono: quantos aprovados que pegam frete estão sem os documentos agora
create or replace function public.dono_docs_pegar_resumo()
returns jsonb language plpgsql stable security definer set search_path to 'public' set jit to off as $function$
declare r jsonb;
begin
  perform public._exige_dono();
  with b as (
    select p.veiculo, coalesce(d.t, '{}'::text[]) t
    from public.perfis p
    left join (select x.user_id, array_agg(distinct x.tipo) t from public.documentos x group by x.user_id) d on d.user_id = p.user_id
    where p.status = 'aprovado' and p.recebe and not p.equipe
  ), f as (
    select not ('selfie' = any(t)) fs, not ('cnh' = any(t)) fc, not ('crlv' = any(t)) fv,
           (veiculo = 'caminhao' and not ('antt' = any(t))) fa from b
  )
  select jsonb_build_object('aprovados', count(*), 'sem_docs', count(*) filter (where fs or fc or fv or fa),
                            'selfie', count(*) filter (where fs), 'cnh', count(*) filter (where fc),
                            'crlv', count(*) filter (where fv), 'antt', count(*) filter (where fa),
                            'ligado', public._pb('cadastro.exigir_docs_para_pegar', true))
    into r from f;
  return r;
end $function$;
revoke all on function public.dono_docs_pegar_resumo() from public, anon;
grant execute on function public.dono_docs_pegar_resumo() to authenticated, service_role;

-- servico_candidatar (motoboy se candidata; agendado: aceita direto) e servico_escolher (empresa escolhe o candidato)
do $$
declare d text; n text;
  a1 text := $a$  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
$a$;
  n1 text := $a$  if not me.recebe then raise exception 'Seu cadastro não está marcado para receber serviços'; end if;
  if public._pb('cadastro.exigir_docs_para_pegar', true) and cardinality(public._docs_faltando_pegar(auth.uid())) > 0 then   -- 100: documentos
    raise exception 'Para pegar fretes, envie em Meu cadastro: %.', public._lista_e(public._docs_faltando_pegar(auth.uid())); end if;
$a$;
  a2 text := $a$    raise exception 'Este candidato não está mais ativo. Escolha outro.'; end if;
$a$;
  n2 text := $a$    raise exception 'Este candidato não está mais ativo. Escolha outro.'; end if;
  if public._pb('cadastro.exigir_docs_para_pegar', true) and cardinality(public._docs_faltando_pegar(p_prestador)) > 0 then   -- 100: documentos
    raise exception 'Este motoboy ainda não enviou os documentos obrigatórios. Escolha outro.'; end if;
$a$;
begin
  d := pg_get_functiondef('public.servico_candidatar(uuid)'::regprocedure);
  if d not like '%exigir_docs_para_pegar%' then
    if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then
      raise exception '100-decisoes-dono: não achei o trecho "não está marcado para receber serviços" do servico_candidatar (a função mudou?)'; end if;
    execute replace(d, a1, n1);
  end if;
  d := pg_get_functiondef('public.servico_escolher(uuid,uuid)'::regprocedure);
  if d not like '%exigir_docs_para_pegar%' then
    if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then
      raise exception '100-decisoes-dono: não achei o trecho "não está mais ativo" do servico_escolher (a função mudou?)'; end if;
    execute replace(d, a2, n2);
  end if;
end $$;

-- ───────────────────────── viagem só para moto ─────────────────────────
do $$
declare d text; n text; i int;
  a text[] := array[
    $a$  c_vh int := public._p('viagem.prazo_hora', 18)::int;
$a$,
    $a$  begin enc := coalesce((p->>'encaixe')::boolean, km > c_vkm and np = 1); exception when others then enc := km > c_vkm and np = 1; end;$a$,
    $a$  if km > c_vkm and np > 1 and enc then raise exception 'Viagem$a$,
    $a$  viag := km > c_vkm and enc;$a$];
  b text[] := array[
    $a$  c_vh int := public._p('viagem.prazo_hora', 18)::int;
  c_vok boolean := coalesce(p->>'veiculo', '') = 'moto' or not public._pb('viagem.so_moto', true);   -- 100: viagem só para moto
$a$,
    $a$  begin enc := coalesce((p->>'encaixe')::boolean, c_vok and km > c_vkm and np = 1); exception when others then enc := c_vok and km > c_vkm and np = 1; end;$a$,
    $a$  if c_vok and km > c_vkm and np > 1 and enc then raise exception 'Viagem$a$,
    $a$  viag := c_vok and km > c_vkm and enc;$a$];
begin
  d := pg_get_functiondef('public.servico_soltar(jsonb)'::regprocedure);
  if d like '%viagem.so_moto%' then return; end if;                   -- já aplicada
  n := d;
  for i in 1..cardinality(a) loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then
      raise exception '100-decisoes-dono: não achei o trecho % do servico_soltar ("%") (a função mudou?)', i, left(btrim(a[i]), 60); end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
end $$;

-- as funções redefinidas mantêm os grants de antes (create or replace preserva o ACL).
commit;
