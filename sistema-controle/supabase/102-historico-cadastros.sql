-- 102-historico-cadastros.sql — histórico de quem aprovou, recusou, bloqueou ou mudou cada cadastro (29/12/2026)
-- Pedido do Dário: "coloque quem aprovou para termos um histórico de aprovações".
-- Antes: perfis guardava só a ÚLTIMA liberação (aprovado_em / aprovado_por); recusa, bloqueio, desbloqueio, pedido de documento
-- e troca de uso não ficavam registrados em lugar nenhum.
--
-- Ordem: depois da 100 (aviso-frete-push, já na produção). Independe da "decisões do dono" (branch dono-decisoes, que hoje
-- também se chama 100 e precisa de outro número ao publicar): esta migração NÃO troca o corpo de nenhuma função existente.
-- Tudo é registrado por gatilho, então vale para o app antigo, o app novo e o SQL Editor.
-- Reaplicável (pode rodar 2×): create ... if not exists / create or replace / drop trigger if exists; a carga das linhas
-- antigas só entra uma vez por cadastro.
--
-- O que entra:
--   1. Tabela cadastro_historico (só o banco escreve; ninguém lê direto pela API — RLS ligado, sem política, sem grant).
--      Cada linha: de quem é o cadastro, o que aconteceu, situação antes/depois, detalhe, quem fez (id, nome, e-mail e papel
--      guardados NA HORA — se o admin mudar de nome depois, o histórico continua dizendo quem era) e quando.
--   2. Gatilho em perfis (insert, update das colunas que importam, delete) e em documentos (insert):
--      cadastro criado · aprovado (com o que faltava na hora: "sem documentos", "com pendência" ou "verificado") · recusado
--      (com motivo) · bloqueado (motivo e prazo) · desbloqueado · bloqueio venceu (sistema) · removido / restaurado (dono) ·
--      voltou para análise (a pessoa corrigiu os dados) · uso (envia/recebe) · grátis ligado/desligado · documento enviado ·
--      cadastro excluído.
--   3. adm_cadastro_hist_pedido(p_user, p_o_que): o app chama quando o admin toca em "Pedir documento" (o WhatsApp abre
--      do mesmo jeito; só fica anotado quem pediu, o quê e quando).
--   4. adm_cadastro_historico(p_user, p_limite, p_offset): lista para a tela. Mesma regra de quem vê de adm_cadastros
--      (dono ou admin com "ver_ocorrencias" vê todos; os outros só o próprio). p_user nulo = últimas ações de todos.
--   5. Carga do que já estava gravado (origem 'anterior'): cadastro criado, documentos atuais, a liberação gravada em
--      aprovado_em/aprovado_por, bloqueio atual e grátis. Não muda nada em perfis.
begin;

create table if not exists public.cadastro_historico (
  id         bigint generated always as identity primary key,
  user_id    uuid not null,              -- de quem é o cadastro (sem chave estrangeira: o registro fica mesmo se o cadastro for excluído)
  alvo_nome  text,                       -- nome do cadastro na hora (para a lista geral depois de uma exclusão)
  acao       text not null check (acao in ('cadastro','aprovado','recusado','bloqueado','desbloqueado','bloqueio_venceu',
                                           'removido','restaurado','reenviado','em_analise','uso','isento','nao_isento',
                                           'documento','pedido_doc','excluido')),
  de         text,                       -- situação antes (pendente, aprovado…)
  para       text,                       -- situação depois
  detalhe    text,
  por        uuid,                       -- quem fez (nulo = sistema ou não registrado)
  por_nome   text,
  por_email  text,
  por_papel  text,                       -- dono, admin, a própria pessoa (proprio), sistema
  origem     text not null default 'app' check (origem in ('app','sistema','anterior')),
  em         timestamptz not null default now()
);
create index if not exists cadastro_historico_user_em on public.cadastro_historico (user_id, em desc, id desc);
create index if not exists cadastro_historico_em on public.cadastro_historico (em desc, id desc);
alter table public.cadastro_historico enable row level security;
revoke all on table public.cadastro_historico from public, anon, authenticated;
grant all on table public.cadastro_historico to service_role;

-- nome do documento como a tela mostra (cadDocsNecessarios no navegador)
create or replace function public._hist_doc_nome(p_tipo text)
returns text language sql immutable set search_path to 'public' as $$
  select case p_tipo when 'selfie' then 'Selfie' when 'cnh' then 'CNH' when 'crlv' then 'Documento do veículo'
                     when 'antt' then 'Registro ANTT' when 'cnpj' then 'Cartão CNPJ ou contrato social' else coalesce(p_tipo, '') end
$$;

-- grava uma linha com quem está logado (auth.uid()) como autor
create or replace function public._hist_gravar(p_user uuid, p_nome text, p_acao text, p_de text, p_para text, p_detalhe text,
                                                p_origem text default null)
returns void language plpgsql security definer set search_path to 'public' as $$
declare u uuid := auth.uid(); nm text; em text; pp text;
begin
  if p_origem = 'sistema' then u := null; end if;   -- ação automática (ex.: prazo do bloqueio venceu ao abrir o app)
  if u is not null then
    select nullif(btrim(m.nome), ''), lower(nullif(m.email, '')), m.papel into nm, em, pp from public.membros m where m.user_id = u;
    em := coalesce(lower(nullif(auth.email(), '')), em, (select lower(x.email) from auth.users x where x.id = u));
    if u = p_user then pp := 'proprio'; nm := coalesce(nm, nullif(btrim(p_nome), '')); end if;
  else
    pp := 'sistema';
  end if;
  insert into public.cadastro_historico (user_id, alvo_nome, acao, de, para, detalhe, por, por_nome, por_email, por_papel, origem)
  values (p_user, nullif(btrim(p_nome), ''), p_acao, p_de, p_para, nullif(btrim(coalesce(p_detalhe, '')), ''), u, nm, em, pp,
          coalesce(p_origem, case when u is null then 'sistema' else 'app' end));
end $$;

create or replace function public._tg_cad_hist()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare u uuid := auth.uid(); f text[]; dl text[]; det text; ac text; d text[];
begin
  if tg_op = 'DELETE' then
    perform public._hist_gravar(old.user_id, old.nome, 'excluido', old.status, null, 'Cadastro excluído');
    return old;
  end if;
  if tg_op = 'INSERT' then
    perform public._hist_gravar(new.user_id, new.nome, 'cadastro', null, new.status,
      case when new.convite is not null then 'Convite '||new.convite when coalesce(new.equipe, false) then 'Cadastro da equipe' end);
    if new.status = 'aprovado' then
      perform public._hist_gravar(new.user_id, new.nome, 'aprovado', null, 'aprovado',
        case when coalesce(new.equipe, false) then 'Cadastro da equipe' else 'Aprovado ao entrar' end);
    end if;
    return new;
  end if;

  -- UPDATE
  if old.status is distinct from new.status then
    if new.status = 'aprovado' then
      if old.status = 'bloqueado' then
        if coalesce(old.motivo, '') like 'Removido pela administração%' then ac := 'restaurado'; det := 'Restaurado pelo dono';
        elsif u is null or u = new.user_id then ac := 'bloqueio_venceu'; det := 'O prazo do bloqueio terminou';
        else ac := 'desbloqueado'; det := nullif(old.bloqueio_motivo, ''); if det is not null then det := 'Estava bloqueado: '||det; end if;
        end if;
        perform public._hist_gravar(new.user_id, new.nome, ac, old.status, new.status, det,
                                    case when ac = 'bloqueio_venceu' then 'sistema' end);
      else
        -- o que faltava NA HORA da aprovação (mesma conta de adm_cadastros / cadFaltando no navegador)
        select array_agg(distinct x.tipo) into d from public.documentos x where x.user_id = new.user_id;
        f := public._cad_falta(new.recebe, new.envia, new.pessoa, new.equipe, new.nome, new.documento, new.telefone, new.cidade,
                               new.veiculo, new.placa, new.modelo, new.cnh_validade, new.pix_chave, new.pix_nome, new.pix_banco, d);
        dl := array(select x from unnest(f) x where x in ('Selfie','CNH','Documento com foto do responsável','Documento do veículo',
                                                           'Registro ANTT','Cartão CNPJ ou contrato social'));
        det := case when coalesce(new.equipe, false) then 'Cadastro da equipe'
                    when cardinality(dl) > 0 then 'Sem documentos (faltava: '||array_to_string(f, ' · ')||')'
                    when cardinality(f) > 0 then 'Com pendência (faltava: '||array_to_string(f, ' · ')||')'
                    else 'Verificado (cadastro completo)' end;
        perform public._hist_gravar(new.user_id, new.nome, 'aprovado', old.status, new.status, det);
      end if;
    elsif new.status = 'recusado' then
      perform public._hist_gravar(new.user_id, new.nome, 'recusado', old.status, new.status, new.motivo);
    elsif new.status = 'bloqueado' then
      if coalesce(new.motivo, '') like 'Removido pela administração%' then
        perform public._hist_gravar(new.user_id, new.nome, 'removido', old.status, new.status, 'Removido pelo dono');
      else
        perform public._hist_gravar(new.user_id, new.nome, 'bloqueado', old.status, new.status,
          concat_ws(' · ', nullif(new.bloqueio_motivo, ''),
                    case when new.bloqueado_ate is null then 'sem prazo'
                         else 'até '||to_char(new.bloqueado_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') end));
      end if;
    elsif new.status = 'pendente' then
      perform public._hist_gravar(new.user_id, new.nome, case when u = new.user_id then 'reenviado' else 'em_analise' end,
        old.status, new.status, case when u = new.user_id then 'Corrigiu os dados e voltou para análise' end);
    end if;
  elsif new.status = 'bloqueado' and (old.bloqueado_ate is distinct from new.bloqueado_ate or old.bloqueio_motivo is distinct from new.bloqueio_motivo) then
    -- bloqueado de novo (outro prazo ou motivo) sem sair do bloqueio
    perform public._hist_gravar(new.user_id, new.nome, 'bloqueado', old.status, new.status,
      concat_ws(' · ', nullif(new.bloqueio_motivo, ''),
                case when new.bloqueado_ate is null then 'sem prazo'
                     else 'até '||to_char(new.bloqueado_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') end));
  end if;

  if old.envia is distinct from new.envia or old.recebe is distinct from new.recebe then
    perform public._hist_gravar(new.user_id, new.nome, 'uso', null, null,
      case when new.envia and new.recebe then 'Agora envia e recebe serviços' when new.recebe then 'Agora só recebe serviços'
           when new.envia then 'Agora só envia serviços' else 'Não envia nem recebe' end);
  end if;
  if old.isento is distinct from new.isento then
    perform public._hist_gravar(new.user_id, new.nome, case when new.isento then 'isento' else 'nao_isento' end, null, null,
      case when new.isento then 'Passou a usar grátis (sem créditos)' else 'Voltou a pagar créditos' end);
  end if;
  return new;
end $$;

create or replace function public._tg_cad_hist_doc()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  perform public._hist_gravar(new.user_id, (select p.nome from public.perfis p where p.user_id = new.user_id), 'documento', null, null,
                              'Enviou '||public._hist_doc_nome(new.tipo));
  return new;
end $$;

revoke all on function public._hist_doc_nome(text) from public, anon, authenticated;
revoke all on function public._hist_gravar(uuid, text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public._tg_cad_hist() from public, anon, authenticated;
revoke all on function public._tg_cad_hist_doc() from public, anon, authenticated;

drop trigger if exists cad_historico on public.perfis;
create trigger cad_historico after insert or delete or update of status, envia, recebe, isento, bloqueado_ate, bloqueio_motivo
  on public.perfis for each row execute function public._tg_cad_hist();
drop trigger if exists cad_historico_doc on public.documentos;
create trigger cad_historico_doc after insert on public.documentos for each row execute function public._tg_cad_hist_doc();

-- "Pedir documento" no app: só anota (o WhatsApp abre no aparelho do admin)
create or replace function public.adm_cadastro_hist_pedido(p_user uuid, p_o_que text)
returns text language plpgsql security definer set search_path to 'public' as $$
declare t text := left(btrim(regexp_replace(coalesce(p_o_que, ''), '\s+', ' ', 'g')), 300); nm text;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  select p.nome into nm from public.perfis p where p.user_id = p_user;
  if not found then raise exception 'Cadastro não encontrado'; end if;
  -- toque repetido (abriu o WhatsApp duas vezes seguidas) não vira duas linhas
  if exists (select 1 from public.cadastro_historico h where h.user_id = p_user and h.acao = 'pedido_doc' and h.por = auth.uid()
               and h.em > now() - interval '2 minutes' and h.detalhe is not distinct from nullif('Pediu pelo WhatsApp: '||t, 'Pediu pelo WhatsApp: ')) then
    return 'ok';
  end if;
  perform public._hist_gravar(p_user, nm, 'pedido_doc', null, null, nullif('Pediu pelo WhatsApp: '||t, 'Pediu pelo WhatsApp: '));
  return 'ok';
end $$;
revoke all on function public.adm_cadastro_hist_pedido(uuid, text) from public, anon;
grant execute on function public.adm_cadastro_hist_pedido(uuid, text) to authenticated;

-- lista para a tela (um cadastro ou, com p_user nulo, as últimas ações de todos)
create or replace function public.adm_cadastro_historico(p_user uuid default null, p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare eu uuid := auth.uid(); ver_tudo boolean; lim int := least(greatest(coalesce(p_limite, 50), 1), 200);
        pul int := greatest(coalesce(p_offset, 0), 0); r jsonb; n bigint;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  ver_tudo := public.is_dono() or public.tem_permissao('ver_ocorrencias');   -- mesma regra de adm_cadastros
  select count(*) into n from public.cadastro_historico h
   where (ver_tudo or h.user_id = eu) and (p_user is null or h.user_id = p_user);
  select coalesce(jsonb_agg(to_jsonb(z) order by z.em desc, z.id desc), '[]') into r from (
    select h.id, h.user_id, coalesce(nullif(p.nome, ''), h.alvo_nome) as nome, h.acao, h.de, h.para, h.detalhe,
           h.por, h.por_nome, h.por_email, h.por_papel, h.origem, h.em,
           case when h.por_papel = 'sistema' or (h.por is null and h.origem = 'sistema') then 'Sistema'
                when h.por_papel = 'proprio' then 'A própria pessoa'
                when h.por is null then null
                else coalesce(h.por_nome, h.por_email, 'administrador') end as quem
    from public.cadastro_historico h left join public.perfis p on p.user_id = h.user_id
    where (ver_tudo or h.user_id = eu) and (p_user is null or h.user_id = p_user)
    order by h.em desc, h.id desc limit lim offset pul) z;
  return jsonb_build_object('linhas', r, 'total', n, 'limite', lim, 'offset', pul);
end $$;
revoke all on function public.adm_cadastro_historico(uuid, int, int) from public, anon;
grant execute on function public.adm_cadastro_historico(uuid, int, int) to authenticated;

-- ===== carga do que já estava gravado (uma vez por cadastro) =====
with ja as (select distinct user_id from public.cadastro_historico where origem = 'anterior')
insert into public.cadastro_historico (user_id, alvo_nome, acao, de, para, detalhe, por, por_nome, por_email, por_papel, origem, em)
select x.* from (
  -- cadastro criado
  select p.user_id, p.nome, 'cadastro', null::text, null::text,
         case when p.convite is not null then 'Convite '||p.convite when coalesce(p.equipe, false) then 'Cadastro da equipe' end,
         p.user_id, nullif(btrim(p.nome), ''), lower(p.email), 'proprio', 'anterior', p.criado_em
  from public.perfis p where p.criado_em is not null
  union all
  -- documentos que estão no cadastro hoje (os substituídos já foram apagados)
  select d.user_id, p.nome, 'documento', null, null, 'Enviou '||public._hist_doc_nome(d.tipo),
         d.user_id, nullif(btrim(p.nome), ''), lower(p.email), 'proprio', 'anterior', d.criado_em
  from public.documentos d join public.perfis p on p.user_id = d.user_id where d.criado_em is not null
  union all
  -- a liberação que estava gravada (só a última de cada um — antes não havia histórico)
  select p.user_id, p.nome, 'aprovado', null, 'aprovado',
         case when p.aprovado_por is null then 'Liberado antes do controle (quem liberou não foi registrado)' end,
         p.aprovado_por, nullif(btrim(m.nome), ''), lower(coalesce(m.email, au.email)),
         case when p.aprovado_por = p.user_id then 'proprio' else m.papel end, 'anterior', p.aprovado_em
  from public.perfis p left join public.membros m on m.user_id = p.aprovado_por left join auth.users au on au.id = p.aprovado_por
  where p.aprovado_em is not null
  union all
  -- bloqueio atual
  select p.user_id, p.nome, 'bloqueado', null, 'bloqueado',
         concat_ws(' · ', nullif(p.bloqueio_motivo, ''), case when p.bloqueado_ate is null then 'sem prazo'
                   else 'até '||to_char(p.bloqueado_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') end),
         p.bloqueado_por, nullif(btrim(m.nome), ''), lower(coalesce(m.email, au.email)), m.papel, 'anterior', p.bloqueado_em
  from public.perfis p left join public.membros m on m.user_id = p.bloqueado_por left join auth.users au on au.id = p.bloqueado_por
  where p.status = 'bloqueado' and p.bloqueado_em is not null
  union all
  -- grátis
  select p.user_id, p.nome, 'isento', null, null, 'Passou a usar grátis (sem créditos)',
         p.isento_por, nullif(btrim(m.nome), ''), lower(coalesce(m.email, au.email)), m.papel, 'anterior', p.isento_em
  from public.perfis p left join public.membros m on m.user_id = p.isento_por left join auth.users au on au.id = p.isento_por
  where p.isento and p.isento_em is not null
) x(user_id, alvo_nome, acao, de, para, detalhe, por, por_nome, por_email, por_papel, origem, em)
where not exists (select 1 from ja where ja.user_id = x.user_id);

commit;
