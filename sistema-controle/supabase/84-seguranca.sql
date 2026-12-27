-- 84 · Segurança: fecha funções internas na API, permissão de ocorrências/suporte e dados forjados no "soltar"
--
--  Revisão de segurança de 24/12/2026 (engenheiro "seguranca"). Reaplicável. Não muda regra de negócio.
--
--  1) Funções internas (nome começando com "_" e funções de gatilho) estavam executáveis pela API
--     por qualquer pessoa logada (e algumas por anônimo), porque o Supabase dá EXECUTE automático.
--     A mais grave: _aviso(user, tipo, titulo, texto, servico) — qualquer logado mandava um aviso
--     falso para qualquer pessoa, que aparece no sino do app e no push do Android como se fosse
--     da administração ("Pague o PIX para a chave X"...). Elas só são chamadas por dentro de outras
--     funções SECURITY DEFINER (rodam como o dono da função), então revogar não quebra o app.
--     Ficam liberadas as que as políticas RLS usam (is_admin, is_dono, is_membro, papel_atual,
--     tem_permissao, cadastro_docs_ok, cadastro_editavel) e as que o app/rastreio/Android chamam.
--  2) ocorrencias_painel: a 77 recriou por engano a versão VELHA de 2 argumentos (executável até por
--     anônimo) e deixou a de 3 argumentos — a que o app usa — checando só "é admin". Resultado: admin
--     SEM a permissão "Ocorrências e suporte" (ver_ocorrencias) via telefone, e-mail e placa de todos.
--     Agora a de 2 argumentos sai e a checagem da 77 vale na tela inteira de ocorrências e no lado
--     do atendente do suporte (enviar/assumir), igual ao suporte_listar/suporte_conversas.
--  3) servico_soltar gravava retirada/paradas exatamente como vinham do celular. Dava para soltar já
--     com "feito_em" (retirada/entrega já feitas), "foto", "espera_min", "nome"/"rg": pulava a
--     cobrança de créditos (o gatilho só cobra quando a retirada passa de vazia para feita),
--     mostrava entrega feita sem ter sido, e apontava "foto" para o arquivo de outro frete.
--     Um gatilho BEFORE INSERT em servicos deixa só os campos que o app manda: e, la, lo (e t nas
--     paradas). Não mexe no corpo de servico_soltar.
--  4) Higiene: search_path fixo em ocorrencia_tipos; anônimo sem INSERT/UPDATE/DELETE nas tabelas
--     (a RLS já barrava; agora barra duas vezes); ninguém da API com TRUNCATE/TRIGGER/REFERENCES.

-- ---------------------------------------------------------------- 1) funções internas fora da API
do $$
declare f text;
begin
  foreach f in array array[
    'public._aviso(uuid, text, text, text, uuid)',
    'public._nome_de(uuid)',
    'public._alvo(public.comunicados, uuid)',
    'public._alvo_total(public.comunicados)',
    'public._encaixe_ok(uuid, public.servicos, double precision, double precision)',
    'public._sou_adm()',
    'public._pag_antes_soltar()',
    'public._cfg_permissoes(jsonb)',
    'public._pix_completo(public.perfis)',
    'public._validar_pix(jsonb)',
    'public._dist_km(double precision, double precision, double precision, double precision)',
    'public._dist_seg(double precision, double precision, double precision, double precision, double precision, double precision)',
    'public._espera_ponto(jsonb, integer)',
    'public._km_cobrado(numeric)',
    'public._ponto_ok(jsonb)',
    'public._prazo_min(public.servicos)',
    'public._raio_v(jsonb, text, text, numeric)',
    'public._veic_compat(text)',
    'public.tg_aviso_candidatura()',
    'public.tg_aviso_chat()',
    'public.tg_aviso_servico()',
    'public.tg_aviso_suporte()',
    'public.abrir_link(text)'           -- encurtador desligado na 22; tabela links_curtos vazia
  ] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon, authenticated', f);
      execute format('grant execute on function %s to service_role', f);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------- 2) ocorrências e suporte: permissão ver_ocorrencias
drop function if exists public.ocorrencias_painel(text, boolean);

CREATE OR REPLACE FUNCTION public.ocorrencias_painel(p_q text DEFAULT NULL::text, p_so_com boolean DEFAULT false, p_so_online boolean DEFAULT false)
 RETURNS TABLE(user_id uuid, nome text, email text, papel text, cadastro text, telefone text, veiculo text, placa text, score integer, total bigint, ano bigint, ultima timestamp with time zone, ultimo_tipo text, visto_em timestamp with time zone, online boolean, entrou_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  perform public.ocorrencias_sincronizar();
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
end $function$;
CREATE OR REPLACE FUNCTION public.ocorrencia_criar(p_user uuid, p_tipo text, p_pontos integer, p_descricao text, p_servico uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare novo uuid;
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  if not exists (select 1 from public.ocorrencia_tipos() t, jsonb_array_elements(t) x where x->>'t' = p_tipo) then
    raise exception 'Tipo de ocorrência inválido';
  end if;
  if p_pontos is null or p_pontos < -50 or p_pontos > 20 then raise exception 'Os pontos vão de -50 a +20'; end if;
  if length(trim(coalesce(p_descricao,''))) < 5 then raise exception 'Descreva o que aconteceu'; end if;
  if not exists (select 1 from auth.users where id = p_user) then raise exception 'Pessoa não encontrada'; end if;
  if p_servico is not null and not exists (select 1 from public.servicos where id = p_servico) then
    raise exception 'Serviço não encontrado';
  end if;
  insert into public.ocorrencias (user_id, servico_id, tipo, pontos, descricao, criado_por)
  values (p_user, p_servico, p_tipo, p_pontos, trim(p_descricao), auth.uid())
  returning id into novo;
  return novo;
end $function$;
CREATE OR REPLACE FUNCTION public.ocorrencia_remover(p_id uuid, p_motivo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.is_dono() or (public._sou_adm() and public.tem_permissao('ver_ocorrencias'))) then
    raise exception 'Você não tem permissão para ver esta tela'; end if;
  if length(trim(coalesce(p_motivo,''))) < 3 then raise exception 'Diga por que está desfazendo'; end if;
  update public.ocorrencias set removido_em = now(), removido_por = auth.uid(), removido_motivo = trim(p_motivo)
   where id = p_id and removido_em is null;
  if not found then raise exception 'Ocorrência não encontrada ou já desfeita'; end if;
  return 'ok';
end $function$;
CREATE OR REPLACE FUNCTION public.suporte_enviar(p_texto text, p_user uuid DEFAULT NULL::uuid, p_tipo text DEFAULT 'texto'::text, p_midia text DEFAULT NULL::text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t text := trim(coalesce(p_texto,'')); novo bigint; dono uuid; adm boolean := public.is_admin(); tp text := coalesce(p_tipo,'texto');
begin
  if auth.uid() is null then raise exception 'Entre para conversar'; end if;
  if adm and not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para atender o suporte'; end if;
  if tp not in ('texto','imagem','audio') then raise exception 'Tipo inválido'; end if;
  if tp = 'texto' then
    if length(t) < 1 then raise exception 'Escreva uma mensagem'; end if;
    if length(t) > 1000 then raise exception 'Mensagem muito longa (máx. 1000 letras)'; end if;
  else
    if p_midia is null or length(p_midia) < 5 then raise exception 'Arquivo não enviado'; end if;
    t := case tp when 'imagem' then '📷 Imagem' else '🎤 Áudio' end;
  end if;
  if adm then
    if p_user is null then raise exception 'Escolha a conversa'; end if;
    if p_midia is not null and split_part(p_midia,'/',1) <> p_user::text then raise exception 'Arquivo inválido'; end if;
    insert into public.suporte_msgs(user_id, autor, de_admin, texto, tipo, midia, atendente) values (p_user, auth.uid(), true, t, tp, p_midia, public._nome_de(auth.uid())) returning id into novo;
  else
    dono := auth.uid();
    if not exists (select 1 from public.perfis where user_id = dono and status <> 'bloqueado') then raise exception 'Cadastro não encontrado'; end if;
    if p_midia is not null and split_part(p_midia,'/',1) <> dono::text then raise exception 'Arquivo inválido'; end if;
    if (select count(*) from public.suporte_msgs where autor = dono and criado_em > now() - interval '10 minutes') >= 30 then
      raise exception 'Muitas mensagens seguidas. Aguarde alguns minutos.'; end if;
    insert into public.suporte_msgs(user_id, autor, de_admin, texto, tipo, midia) values (dono, dono, false, t, tp, p_midia) returning id into novo;
  end if;
  return novo;
end $function$;
CREATE OR REPLACE FUNCTION public.suporte_assumir(p_user uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare nome text := public._nome_de(auth.uid()); u record;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if not (public.is_dono() or public.tem_permissao('ver_ocorrencias')) then
    raise exception 'Você não tem permissão para atender o suporte'; end if;
  select autor, criado_em into u from public.suporte_msgs where user_id = p_user and tipo = 'sistema' order by id desc limit 1;
  if u.autor is null or u.autor <> auth.uid() or u.criado_em < now() - interval '30 minutes' then
    insert into public.suporte_msgs(user_id, autor, de_admin, texto, tipo, atendente, lida) values (p_user, auth.uid(), true, '👤 '||nome||' abriu a conversa', 'sistema', nome, true);
  end if;
  return nome;
end $function$;

revoke all on function public.ocorrencias_painel(text, boolean, boolean) from public, anon;
grant execute on function public.ocorrencias_painel(text, boolean, boolean) to authenticated, service_role;

-- ---------------------------------------------------------------- 3) soltar: só os campos que o app manda
create or replace function public._srv_limpar_pontos() returns trigger
language plpgsql set search_path = public as $function$
begin
  -- o celular manda {e, la, lo} na retirada e {e, la, lo, t} em cada parada; o resto
  -- (chegou_em, feito_em, foto, foto_chegada, nome, rg, espera_min, sem_feito...) só o servidor escreve depois
  new.retirada := jsonb_strip_nulls(jsonb_build_object('e', new.retirada->'e', 'la', new.retirada->'la', 'lo', new.retirada->'lo'));
  new.paradas := coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('e', x->'e', 'la', x->'la', 'lo', x->'lo',
             't', case when x->>'t' = 'retirada' then 'retirada' when x ? 't' then 'entrega' end)) order by i)
    from jsonb_array_elements(new.paradas) with ordinality as q(x, i)), '[]'::jsonb);
  return new;
end $function$;
revoke all on function public._srv_limpar_pontos() from public, anon, authenticated;

drop trigger if exists aa_srv_limpar_pontos on public.servicos;
create trigger aa_srv_limpar_pontos before insert on public.servicos
  for each row execute function public._srv_limpar_pontos();

-- ---------------------------------------------------------------- 4) higiene
alter function public.ocorrencia_tipos() set search_path = public;

revoke insert, update, delete, truncate, trigger, references on all tables in schema public from anon;
revoke truncate, trigger, references on all tables in schema public from authenticated;
