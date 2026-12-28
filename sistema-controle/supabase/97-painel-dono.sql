-- 97-painel-dono.sql — Painel do dono: parâmetros configuráveis, histórico, desfazer (26/12/2026).
-- Ordem: 84..93 → 95 → 96 → 97 → 98. Aplicar DEPOIS da 96 (veículos e regras por veículo): a 97 redefine cfg_salvar
-- e servico_soltar partindo dos corpos da 96 (retorno, ajudante, veículos novos, veic_tab) e confere que a 96 está lá.
-- Não depende da 98 (cadastros) e a 98 não depende desta: as duas podem entrar em qualquer ordem.
-- Reaplicável (rodar 2x não muda nada nem sobrescreve o que o dono mudou).
--
-- O que faz (contrato: painel-dono/contrato.md):
--   1. Tabelas novas cfg_parametros (catálogo + valor) e cfg_historico (antes/depois/quem/ação/motivo), só por função.
--      Histórico por gatilho em config_sistema e cfg_parametros (pega também mudança feita no SQL Editor).
--   2. Leitura interna _p / _pb / _pl / _pt (número, sim/não, lista de inteiros, texto) com padrão do chamador.
--   3. RPCs do dono: cfg_painel, cfg_param_salvar, cfg_param_padrao, cfg_historico_listar, cfg_voltar; cfg_publico (app).
--   4. config_sistema: motoboy/empresa só leem as chaves que o app usa; ninguém grava direto; 'creditos' não perde
--      campos (taxa_desloc, recarga_minima) nem grava nulo; cfg_salvar aceita mapa/limpeza/fotos e recusa vazio.
--   5. Regras ligadas aos parâmetros (com os valores padrão o resultado é IDÊNTICO ao de antes):
--      _taxa_desloc_valor, _baixas_pendentes, bloquear_cadastro, cfg_liberar_perfil, servico_soltar,
--      servico_aumentar, adm_painel, comunicado_criar + gatilho novo de pausa no insert de servicos;
--      e o "48 horas" de servico_candidatar, servicos_proximos, minha_disponibilidade e adm_alertas_pagamento
--      (troca pontual de texto no corpo vivo, como no adm_painel) passa a seguir pagamento.horas_baixa_motoboy.
--   Taxa de cancelamento: a 96 dá taxa própria por veículo (tabela_oficial.veic_tab.<v>.taxa_cancel) e usa
--   _taxa_desloc_valor() para quem não tem (moto). servico_cancelar NÃO é tocado; o parâmetro
--   cancelamento.taxa_deslocamento vale para a moto e para todo veículo sem taxa própria.
--   Não mexe em saude() (continua 93), nem em adm_cadastros/_cad_falta (98), nem no CHECK de chaves de config_sistema
--   (a 91/92 já incluem fotos e limpeza). As funções da 88–93/95/96 que a 97 redefine partiram do corpo vivo
--   (vei_modelo = produção + 84..93 + 95 + 96) e só trocam a constante pelo parâmetro.
-- Desfazer: volta-97.sql.
begin;

do $$ begin
  if not exists (select 1 from pg_proc where oid = 'public._cfg_distribuicao(jsonb)'::regprocedure and prosrc like '%raio_todos_km%') then
    raise exception '97-painel-dono: aplique a 93-juntar antes desta migração'; end if;
  if to_regprocedure('public._veic_tab(jsonb)') is null or to_regprocedure('public._veic_lista()') is null
     or not exists (select 1 from pg_proc where oid = 'public.servico_soltar(jsonb)'::regprocedure and prosrc like '%_retorno_valor%')
     or not exists (select 1 from pg_proc where oid = 'public.cfg_salvar(text,jsonb)'::regprocedure
                     and (prosrc like '%_veic_tab%' or prosrc like '%_cfg_salvar_int%')) then
    raise exception '97-painel-dono: aplique a 95-tabela-utilitarios e a 96-veiculos-e-regras antes desta migração'; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'public.config_sistema'::regclass
                  and conname = 'config_sistema_chave_check' and pg_get_constraintdef(oid) like '%limpeza%'
                  and pg_get_constraintdef(oid) like '%fotos%' and pg_get_constraintdef(oid) like '%mapa%') then
    raise exception '97-painel-dono: o CHECK de config_sistema precisa ter mapa, fotos e limpeza (91/92)'; end if;
end $$;

-- ───────────────────────── 1. tabelas ─────────────────────────
create table if not exists public.cfg_parametros (
  chave          text primary key check (chave ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$'),   -- grupo.nome
  grupo          text not null,
  nivel          text not null default 'avancado' check (nivel in ('simples','avancado')),
  tipo           text not null check (tipo in ('int','num','bool','texto','lista_int')),
  valor          jsonb not null,
  padrao         jsonb not null,
  minimo         numeric,              -- int/num: faixa; texto: tamanho mínimo (null = 1); lista_int: faixa de cada item
  maximo         numeric,              -- int/num: faixa; texto: tamanho máximo (null = 500); lista_int: faixa de cada item
  max_itens      int,                  -- só lista_int: quantos itens no máximo
  unidade        text,
  publico        boolean not null default false,   -- true = sai no cfg_publico() (o app lê)
  rotulo         text not null,
  ajuda          text,
  ordem          int not null default 0,
  atualizado_em  timestamptz not null default now(),
  atualizado_por uuid
);
alter table public.cfg_parametros enable row level security;
revoke all on table public.cfg_parametros from public, anon, authenticated;
grant all on table public.cfg_parametros to service_role;

create table if not exists public.cfg_historico (
  id        bigserial primary key,
  origem    text not null check (origem in ('config_sistema','cfg_parametros')),
  chave     text not null,
  antes     jsonb,
  depois    jsonb,
  por       uuid,                                  -- null = SQL Editor / service_role
  por_email text,
  acao      text not null default 'salvar',        -- salvar | padrao | voltar | sql
  motivo    text,
  em        timestamptz not null default now()
);
create index if not exists cfg_historico_chave_em_idx on public.cfg_historico (chave, em desc);
alter table public.cfg_historico enable row level security;
revoke all on table public.cfg_historico from public, anon, authenticated;
revoke all on sequence public.cfg_historico_id_seq from public, anon, authenticated;
grant select, insert on table public.cfg_historico to service_role;
grant usage on sequence public.cfg_historico_id_seq to service_role;

-- histórico: ação e motivo chegam por set_config('sp.cfg_acao'|'sp.cfg_motivo', …, true) (as funções zeram depois)
create or replace function public._tg_cfg_historico()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
declare a jsonb; d jsonb; k text; u uuid := auth.uid();
begin
  if coalesce(current_setting('sp.cfg_sem_hist', true), '') = 'on' then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then a := old.valor; k := old.chave;
  elsif tg_op = 'INSERT' then d := new.valor; k := new.chave;
  else a := old.valor; d := new.valor; k := new.chave; if a is not distinct from d then return new; end if; end if;
  insert into public.cfg_historico (origem, chave, antes, depois, por, por_email, acao, motivo)
  values (tg_table_name, k, a, d, u,
          lower(coalesce(nullif(auth.email(), ''), (select x.email from auth.users x where x.id = u))),
          coalesce(nullif(current_setting('sp.cfg_acao', true), ''), case when u is null then 'sql' else 'salvar' end),
          nullif(current_setting('sp.cfg_motivo', true), ''));
  return coalesce(new, old);
end $f$;
revoke all on function public._tg_cfg_historico() from public, anon, authenticated;
drop trigger if exists tg_cfg_historico on public.config_sistema;
create trigger tg_cfg_historico after insert or update or delete on public.config_sistema
  for each row execute function public._tg_cfg_historico();
drop trigger if exists tg_cfg_historico on public.cfg_parametros;
create trigger tg_cfg_historico after insert or update or delete on public.cfg_parametros
  for each row execute function public._tg_cfg_historico();

-- ───────────────────────── 2. leitura interna (regras) ─────────────────────────
-- 1 busca pela chave primária; valor ausente ou de tipo errado (ex.: gravado à mão no SQL) = padrão do chamador.
create or replace function public._p(p_chave text, p_padrao numeric)
returns numeric language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select case when jsonb_typeof(valor) = 'number' then (valor #>> '{}')::numeric end
                     from public.cfg_parametros where chave = p_chave), p_padrao) $f$;
create or replace function public._pb(p_chave text, p_padrao boolean)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select case when jsonb_typeof(valor) = 'boolean' then (valor #>> '{}')::boolean end
                     from public.cfg_parametros where chave = p_chave), p_padrao) $f$;
create or replace function public._pl(p_chave text, p_padrao int[])
returns int[] language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select nullif(array(select (e #>> '{}')::numeric::int from jsonb_array_elements(valor) e
                                        where jsonb_typeof(e) = 'number' order by 1), '{}'::int[])
                     from public.cfg_parametros where chave = p_chave and jsonb_typeof(valor) = 'array'), p_padrao) $f$;
create or replace function public._pt(p_chave text, p_padrao text)
returns text language sql stable security definer set search_path to 'public' as $f$
  select coalesce((select case when jsonb_typeof(valor) = 'string' then valor #>> '{}' end
                     from public.cfg_parametros where chave = p_chave), p_padrao) $f$;
revoke all on function public._p(text, numeric) from public, anon, authenticated;
revoke all on function public._pb(text, boolean) from public, anon, authenticated;
revoke all on function public._pl(text, int[]) from public, anon, authenticated;
revoke all on function public._pt(text, text) from public, anon, authenticated;
grant execute on function public._p(text, numeric), public._pb(text, boolean), public._pl(text, int[]), public._pt(text, text) to service_role;

-- textos: 0,1 / 100 / "1, 3 ou 7"
create or replace function public._cfg_fmt(n numeric)
returns text language sql immutable set search_path to 'public' as $f$ select replace(trim_scale(n)::text, '.', ',') $f$;
create or replace function public._lista_ou(a int[])
returns text language sql immutable set search_path to 'public' as $f$
  select case when cardinality(a) <= 1 then coalesce(a[1]::text, '')
              else array_to_string(a[1:cardinality(a)-1], ', ') || ' ou ' || a[cardinality(a)]::text end $f$;
revoke all on function public._cfg_fmt(numeric) from public, anon, authenticated;
revoke all on function public._lista_ou(int[]) from public, anon, authenticated;

-- ───────────────────────── 3. o que o app pode ler ─────────────────────────
create or replace function public.cfg_publico()
returns jsonb language sql stable security definer set search_path to 'public' as $f$
  select coalesce(jsonb_object_agg(chave, valor), '{}'::jsonb) from public.cfg_parametros where publico $f$;
revoke all on function public.cfg_publico() from public;
grant execute on function public.cfg_publico() to anon, authenticated, service_role;

-- ───────────────────────── 4. painel do dono ─────────────────────────
create or replace function public.cfg_painel()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $f$
begin
  perform public._exige_dono();
  return jsonb_build_object(
    'parametros', (select coalesce(jsonb_agg(jsonb_build_object(
                      'chave', p.chave, 'grupo', p.grupo, 'nivel', p.nivel, 'tipo', p.tipo, 'valor', p.valor, 'padrao', p.padrao,
                      'minimo', p.minimo, 'maximo', p.maximo, 'max_itens', p.max_itens, 'unidade', p.unidade, 'publico', p.publico,
                      'rotulo', p.rotulo, 'ajuda', p.ajuda, 'atualizado_em', p.atualizado_em) order by p.ordem, p.grupo, p.chave), '[]'::jsonb)
                    from public.cfg_parametros p),
    'regras',      (select coalesce(jsonb_object_agg(c.chave, jsonb_build_object('valor', c.valor, 'em', c.atualizado_em)), '{}'::jsonb)
                    from public.config_sistema c),
    'historico_n', (select count(*)::int from public.cfg_historico));
end $f$;
revoke all on function public.cfg_painel() from public, anon;
grant execute on function public.cfg_painel() to authenticated;

-- validação + gravação de 1 parâmetro (interna: quem chama já conferiu o dono)
create or replace function public._cfg_param_gravar(p_chave text, p_valor jsonb, p_acao text, p_motivo text)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare p public.cfg_parametros; n numeric; t text; lmin int; lmax int; e jsonb; a int[] := '{}';
begin
  select * into p from public.cfg_parametros where chave = p_chave for update;
  if p.chave is null then raise exception 'Configuração desconhecida'; end if;
  if p_valor is null or jsonb_typeof(p_valor) = 'null' then raise exception 'Preencha "%"', p.rotulo; end if;
  if p.tipo in ('int','num') then
    if jsonb_typeof(p_valor) = 'string' and btrim(p_valor #>> '{}') = '' then raise exception 'Preencha "%"', p.rotulo; end if;
    begin
      if jsonb_typeof(p_valor) not in ('number','string') then raise exception 'x'; end if;
      n := replace(btrim(p_valor #>> '{}'), ',', '.')::numeric;
    exception when others then raise exception '"%" precisa ser um número', p.rotulo; end;
    if p.tipo = 'int' and n <> trunc(n) then raise exception '"%" precisa ser um número inteiro', p.rotulo; end if;
    if (p.minimo is not null and n < p.minimo) or (p.maximo is not null and n > p.maximo) then
      raise exception '"%" precisa ficar entre % e %', p.rotulo, public._cfg_fmt(p.minimo), public._cfg_fmt(p.maximo); end if;
    p_valor := to_jsonb(case when p.tipo = 'int' then trunc(n) else trim_scale(n) end);
  elsif p.tipo = 'bool' then
    if jsonb_typeof(p_valor) <> 'boolean' then raise exception '"%" é sim ou não', p.rotulo; end if;
  elsif p.tipo = 'texto' then
    if jsonb_typeof(p_valor) <> 'string' then raise exception '"%" precisa ser um texto', p.rotulo; end if;
    t := btrim(p_valor #>> '{}'); lmin := coalesce(p.minimo, 1)::int; lmax := coalesce(p.maximo, 500)::int;
    if length(t) < lmin then
      if lmin <= 1 then raise exception 'Preencha "%"', p.rotulo; end if;
      raise exception '"%" precisa ter pelo menos % letras', p.rotulo, lmin; end if;
    if length(t) > lmax then raise exception '"%" pode ter no máximo % letras', p.rotulo, lmax; end if;
    p_valor := to_jsonb(t);
  elsif p.tipo = 'lista_int' then
    if jsonb_typeof(p_valor) <> 'array' then raise exception '"%" precisa ser uma lista de números', p.rotulo; end if;
    for e in select x from jsonb_array_elements(p_valor) x loop
      begin
        if jsonb_typeof(e) not in ('number','string') then raise exception 'x'; end if;
        n := replace(btrim(e #>> '{}'), ',', '.')::numeric;
      exception when others then raise exception 'Cada valor de "%" precisa ser um número', p.rotulo; end;
      if n <> trunc(n) or (p.minimo is not null and n < p.minimo) or (p.maximo is not null and n > p.maximo) then
        raise exception 'Cada valor de "%" precisa ser um número inteiro entre % e %', p.rotulo, public._cfg_fmt(p.minimo), public._cfg_fmt(p.maximo); end if;
      a := a || n::int;
    end loop;
    a := array(select distinct x from unnest(a) x order by 1);
    if cardinality(a) < 1 or cardinality(a) > coalesce(p.max_itens, 10) then
      raise exception '"%" precisa ter de 1 a % opções', p.rotulo, coalesce(p.max_itens, 10); end if;
    p_valor := to_jsonb(a);
  end if;
  perform set_config('sp.cfg_acao', p_acao, true), set_config('sp.cfg_motivo', coalesce(left(btrim(p_motivo), 300), ''), true);
  update public.cfg_parametros set valor = p_valor, atualizado_em = now(), atualizado_por = auth.uid() where chave = p_chave;
  perform set_config('sp.cfg_acao', '', true), set_config('sp.cfg_motivo', '', true);
  return p_valor;
end $f$;
revoke all on function public._cfg_param_gravar(text, jsonb, text, text) from public, anon, authenticated;

create or replace function public.cfg_param_salvar(p_chave text, p_valor jsonb, p_motivo text default null)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
begin
  perform public._exige_dono();
  return public._cfg_param_gravar(p_chave, p_valor, 'salvar', p_motivo);
end $f$;
revoke all on function public.cfg_param_salvar(text, jsonb, text) from public, anon;
grant execute on function public.cfg_param_salvar(text, jsonb, text) to authenticated;

create or replace function public.cfg_param_padrao(p_chave text)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare d jsonb;
begin
  perform public._exige_dono();
  select padrao into d from public.cfg_parametros where chave = p_chave;
  if d is null then raise exception 'Configuração desconhecida'; end if;
  return public._cfg_param_gravar(p_chave, d, 'padrao', null);
end $f$;
revoke all on function public.cfg_param_padrao(text) from public, anon;
grant execute on function public.cfg_param_padrao(text) to authenticated;

create or replace function public.cfg_historico_listar(p_chave text default null, p_limite int default 50, p_offset int default 0)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $f$
begin
  perform public._exige_dono();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'origem', h.origem, 'chave', h.chave, 'antes', h.antes, 'depois', h.depois,
                                                        'por', h.por, 'por_email', h.por_email, 'acao', h.acao, 'motivo', h.motivo, 'em', h.em)
                                     order by h.id desc), '[]'::jsonb)
          from (select * from public.cfg_historico where p_chave is null or chave = p_chave
                order by id desc limit least(greatest(coalesce(p_limite, 50), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) h);
end $f$;
revoke all on function public.cfg_historico_listar(text, int, int) from public, anon;
grant execute on function public.cfg_historico_listar(text, int, int) to authenticated;

-- ───────────────────────── 5. config_sistema ─────────────────────────
-- motoboy/empresa (membros ativos) leem só o que o app usa; permissoes, limpeza: só admin e dono
drop policy if exists config_ler on public.config_sistema;
create policy config_ler on public.config_sistema for select to authenticated
  using ( (chave = any (array['mapa','creditos','tabela_oficial','espera','distribuicao','veiculos','fotos']) and (select public.is_membro()))
          or (select public.is_admin()) );
revoke insert, update, delete, truncate on table public.config_sistema from anon, authenticated;

-- 'creditos': o que não veio (taxa_desloc, recarga_minima, …) fica; null no campo = mantém o valor antigo
create or replace function public._tg_cfg_creditos_mescla()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if new.chave = 'creditos' and jsonb_typeof(new.valor) = 'object' then
    new.valor := jsonb_strip_nulls(case when jsonb_typeof(old.valor) = 'object' then old.valor else '{}'::jsonb end) || jsonb_strip_nulls(new.valor);
  end if;
  return new;
end $f$;
revoke all on function public._tg_cfg_creditos_mescla() from public, anon, authenticated;
drop trigger if exists cfg_creditos_mescla on public.config_sistema;
create trigger cfg_creditos_mescla before update on public.config_sistema
  for each row execute function public._tg_cfg_creditos_mescla();

-- leitura amigável de campo de config: '' / null = ausente; texto não numérico = mensagem clara
create or replace function public._cfg_n(p jsonb, k text[], rotulo text, obrigatorio boolean)
returns numeric language plpgsql immutable set search_path to 'public' as $f$
declare v jsonb := p #> k; n numeric;
begin
  if v is null or jsonb_typeof(v) = 'null' or (jsonb_typeof(v) = 'string' and btrim(v #>> '{}') = '') then
    if obrigatorio then raise exception 'Preencha "%"', rotulo; end if;
    return null;
  end if;
  begin
    if jsonb_typeof(v) not in ('number','string') then raise exception 'x'; end if;
    n := replace(btrim(v #>> '{}'), ',', '.')::numeric;
  exception when others then raise exception '"%" precisa ser um número', rotulo; end;
  return n;
end $f$;
create or replace function public._cfg_b(p jsonb, k text, rotulo text)
returns boolean language plpgsql immutable set search_path to 'public' as $f$
declare v jsonb := p -> k;
begin
  if v is null or jsonb_typeof(v) = 'null' then return null; end if;
  if jsonb_typeof(v) = 'boolean' then return (v #>> '{}')::boolean; end if;
  if jsonb_typeof(v) = 'string' and lower(btrim(v #>> '{}')) in ('true','false') then return lower(btrim(v #>> '{}'))::boolean; end if;
  raise exception '"%" é sim ou não', rotulo;
end $f$;
revoke all on function public._cfg_n(jsonb, text[], text, boolean) from public, anon, authenticated;
revoke all on function public._cfg_b(jsonb, text, text) from public, anon, authenticated;

-- corpo do cfg_salvar (interno). Partiu da versão viva depois da 96 (06/10/32/50/93/95/96) sem perder validação nenhuma:
-- veiculos com a lista da 96 (_veic_lista) e tabela_oficial com _carro_tab + _veic_tab (95).
create or replace function public._cfg_salvar_int(p_chave text, p_valor jsonb, p_acao text, p_motivo text)
returns text language plpgsql security definer set search_path to 'public' as $f$
declare v jsonb; old jsonb; n jsonb; x numeric; i int; t text; b boolean;
  f1k numeric; f1v numeric; f2k numeric; f2v numeric; pka numeric; pe numeric; fc numeric; fu numeric; fca numeric;
begin
  if p_valor is null or jsonb_typeof(p_valor) <> 'object' then raise exception 'Valores inválidos'; end if;
  select c.valor into old from public.config_sistema c where c.chave = p_chave;
  if p_chave = 'distribuicao' then
    v := public._cfg_distribuicao(p_valor);
  elsif p_chave = 'permissoes' then
    v := public._cfg_permissoes(p_valor);
  elsif p_chave = 'distribuicao_antiga' then
    raise exception 'A configuração "distribuicao_antiga" não existe mais. Use "distribuicao" (Raios e tempos).';
  elsif p_chave = 'espera' then
    x := public._cfg_n(p_valor, '{minutos_gratis}', 'Minutos grátis de espera', true);
    if x <> trunc(x) then raise exception '"Minutos grátis de espera" precisa ser um número inteiro'; end if;
    i := x::int;
    x := public._cfg_n(p_valor, '{valor_minuto}', 'Valor por minuto de espera', true);
    if i not between 0 and 120 or x not between 0 and 50 then
      raise exception 'Valores de espera inválidos'; end if;
    v := jsonb_build_object('minutos_gratis', i, 'valor_minuto', x);
  elsif p_chave = 'creditos' then
    n := '{}'::jsonb;
    x := public._cfg_n(p_valor, '{valor_credito}', 'Valor do crédito', false);
    if x is not null then if x not between 0.01 and 1000 then raise exception 'Valores de créditos inválidos'; end if; n := n || jsonb_build_object('valor_credito', x); end if;
    x := public._cfg_n(p_valor, '{creditos_envia}', 'Créditos para soltar', false);
    if x is not null then if x not between 0 and 1000 then raise exception 'Valores de créditos inválidos'; end if; n := n || jsonb_build_object('creditos_envia', x); end if;
    x := public._cfg_n(p_valor, '{creditos_pega}', 'Créditos para pegar', false);
    if x is not null then if x not between 0 and 1000 then raise exception 'Valores de créditos inválidos'; end if; n := n || jsonb_build_object('creditos_pega', x); end if;
    b := public._cfg_b(p_valor, 'cobrar', 'Cobrar créditos');
    x := public._cfg_n(p_valor, '{boas_vindas}', 'Créditos de boas-vindas', false);
    n := n || jsonb_build_object('cobrar', coalesce(b, (old->>'cobrar')::boolean, false),
                                 'boas_vindas', greatest(coalesce(x, nullif(old->>'boas_vindas','')::numeric, 0), 0));
    -- mantém o que não veio (taxa_desloc, recarga_minima, campos vazios); o gatilho cfg_creditos_mescla faz o mesmo
    v := jsonb_strip_nulls(coalesce(old, '{}'::jsonb)) || n;
  elsif p_chave = 'veiculos' then
    -- 96: todos os veículos da lista; o que não veio na tela fica como estava (app antigo não desliga os novos).
    -- 97: valor que não é sim/não dá mensagem com o nome do veículo (antes: erro de conversão).
    select jsonb_object_agg(k, coalesce(public._cfg_b(p_valor, k, coalesce(public._veic_padrao()->k->>'nome', initcap(k))),
             case when k in ('moto','carro','utilitario','caminhao') then false
                  else coalesce((select (c.valor->>k)::boolean from public.config_sistema c where c.chave='veiculos'), false) end))
      into v from unnest(public._veic_lista()) k;
    if not exists (select 1 from jsonb_each_text(v) e where e.value::boolean) then
      raise exception 'Libere pelo menos um tipo de veículo'; end if;
  elsif p_chave = 'tabela_oficial' then
    f1k := public._cfg_n(p_valor, '{faixa1_km}', '1ª faixa (km)', true);
    f1v := public._cfg_n(p_valor, '{faixa1_valor}', 'Valor da 1ª faixa', true);
    f2k := public._cfg_n(p_valor, '{faixa2_km}', '2ª faixa (km)', true);
    f2v := public._cfg_n(p_valor, '{faixa2_valor}', 'Valor da 2ª faixa', true);
    pka := public._cfg_n(p_valor, '{por_km_acima}', 'Por km acima da 2ª faixa', true);
    pe  := public._cfg_n(p_valor, '{ponto_extra}', 'Ponto extra', true);
    fc  := public._cfg_n(p_valor, '{fator,carro}', 'Multiplicador do carro', true);
    fu  := public._cfg_n(p_valor, '{fator,utilitario}', 'Multiplicador do utilitário', true);
    fca := public._cfg_n(p_valor, '{fator,caminhao}', 'Multiplicador do caminhão', true);
    if f1k not between 1 and 50
       or f2k not between 2 and 200
       or f2k <= f1k
       or f1v not between 1 and 5000
       or f2v not between 1 and 5000
       or f2v < f1v
       or pka not between 0.1 and 100
       or pe not between 0 and 500
       or fc not between 1 and 20
       or fu not between 1 and 20
       or fca not between 1 and 20 then
      raise exception 'Valores da tabela inválidos. Confira as faixas e os multiplicadores.'; end if;
    v := jsonb_build_object('faixa1_km', f1k, 'faixa1_valor', f1v, 'faixa2_km', f2k, 'faixa2_valor', f2v,
                            'por_km_acima', pka, 'ponto_extra', pe,
                            'fator', jsonb_build_object('carro', fc, 'utilitario', fu, 'caminhao', fca))
         || public._carro_tab(p_valor) || public._veic_tab(p_valor);   -- 95: tabela e regras por veículo (sem veic_tab: mantém o salvo)
  elsif p_chave = 'mapa' then
    t := btrim(coalesce(p_valor->>'token', ''));
    if t = '' then raise exception 'Preencha o token do Mapbox'; end if;
    if t !~ '^pk\.' then raise exception 'O token do Mapbox precisa ser o público (começa com "pk."). Nunca use um token "sk."'; end if;
    if length(t) > 300 then raise exception 'Token do Mapbox longo demais (máx. 300 letras)'; end if;
    v := coalesce(old, '{}'::jsonb) || jsonb_build_object('token', t);
  elsif p_chave = 'limpeza' then
    v := coalesce(old, '{}'::jsonb);
    b := public._cfg_b(p_valor, 'ligada', 'Limpeza automática ligada');
    v := v || jsonb_build_object('ligada', coalesce(b, (v->>'ligada')::boolean, false));
    foreach t in array array['avisos_dias','trilha_dias','tokens_dias'] loop
      x := public._cfg_n(p_valor, array[t], case t when 'avisos_dias' then 'Dias para apagar avisos' when 'trilha_dias' then 'Dias para apagar trilhas'
                                                   else 'Dias para apagar tokens' end, false);
      x := coalesce(x, nullif(v->>t, '')::numeric, case t when 'avisos_dias' then 60 when 'trilha_dias' then 90 else 30 end);
      if x <> trunc(x) or x > 3650 or x < (case t when 'tokens_dias' then 8 else 30 end) then
        raise exception 'Dias da limpeza inválidos: avisos e trilhas de 30 a 3650 dias, tokens de 8 a 3650 dias'; end if;
      v := v || jsonb_build_object(t, x::int);
    end loop;
  elsif p_chave = 'fotos' then
    b := public._cfg_b(p_valor, 'selfie_mini_para_quem_solta', 'Mostrar a selfie do motoboy para quem solta');
    if b is null then raise exception 'Preencha "Mostrar a selfie do motoboy para quem solta"'; end if;
    v := coalesce(old, '{}'::jsonb) || jsonb_build_object('selfie_mini_para_quem_solta', b);
  else
    raise exception 'Configuração desconhecida';
  end if;
  perform set_config('sp.cfg_acao', p_acao, true), set_config('sp.cfg_motivo', coalesce(left(btrim(p_motivo), 300), ''), true);
  insert into public.config_sistema (chave, valor, atualizado_em, atualizado_por) values (p_chave, v, now(), auth.uid())
  on conflict (chave) do update set valor = excluded.valor, atualizado_em = excluded.atualizado_em, atualizado_por = excluded.atualizado_por;
  perform set_config('sp.cfg_acao', '', true), set_config('sp.cfg_motivo', '', true);
  if p_chave = 'limpeza' then perform public._limpeza_agendar(); end if;   -- liga/desliga o agendamento semanal (92)
  return 'ok';
end $f$;
revoke all on function public._cfg_salvar_int(text, jsonb, text, text) from public, anon, authenticated;

create or replace function public.cfg_salvar(p_chave text, p_valor jsonb)
returns text language plpgsql security definer set search_path to 'public' as $f$
begin
  perform public._exige_dono();
  return public._cfg_salvar_int(p_chave, p_valor, 'salvar', null);
end $f$;
revoke all on function public.cfg_salvar(text, jsonb) from public, anon;
grant execute on function public.cfg_salvar(text, jsonb) to authenticated;

-- desfazer: volta o "antes" de uma linha do histórico, com as mesmas validações de hoje
create or replace function public.cfg_voltar(p_hist bigint)
returns text language plpgsql security definer set search_path to 'public' as $f$
declare h public.cfg_historico;
begin
  perform public._exige_dono();
  select * into h from public.cfg_historico where id = p_hist;
  if h.id is null then raise exception 'Mudança não encontrada no histórico'; end if;
  if h.antes is null then raise exception 'Não há valor anterior para voltar'; end if;
  if h.origem = 'cfg_parametros' then perform public._cfg_param_gravar(h.chave, h.antes, 'voltar', 'voltar #' || h.id);
  else perform public._cfg_salvar_int(h.chave, h.antes, 'voltar', 'voltar #' || h.id); end if;
  return 'ok';
end $f$;
revoke all on function public.cfg_voltar(bigint) from public, anon;
grant execute on function public.cfg_voltar(bigint) to authenticated;

-- ───────────────────────── 6. carga dos parâmetros (valores de hoje) ─────────────────────────
-- reaplicar NÃO sobrescreve o valor que o dono mudou; atualiza só textos, faixas, grupo, nível, público e ordem.
do $$ begin perform set_config('sp.cfg_sem_hist', 'on', true); end $$;
insert into public.cfg_parametros as c (chave, grupo, nivel, tipo, valor, padrao, minimo, maximo, max_itens, unidade, publico, rotulo, ajuda, ordem)
select k.chave, k.grupo, k.nivel, k.tipo, k.valor, k.valor, k.minimo, k.maximo, k.max_itens, k.unidade, k.publico, k.rotulo, k.ajuda, k.ordem
from (values
 ('operacao.pausar_fretes','operacao','simples','bool','false'::jsonb,null::numeric,null::numeric,null::int,null::text,true,
  'Pausar novos fretes','Ligado: ninguém consegue soltar frete novo (nem o dono). Os fretes já soltos continuam normalmente.',10),
 ('operacao.mensagem_pausa','operacao','simples','texto',to_jsonb('Novos fretes estão pausados no momento. Tente de novo mais tarde.'::text),1,200,null,null,true,
  'Mensagem da pausa','Aparece para quem tenta soltar um frete enquanto a pausa está ligada.',11),
 ('aviso.faixa_ligada','aviso','simples','bool','false'::jsonb,null,null,null,null,true,
  'Mostrar faixa de aviso','Mostra uma faixa no topo do app para todos (vale quando o app abrir de novo).',20),
 ('aviso.faixa_texto','aviso','simples','texto','""'::jsonb,0,200,null,null,true,
  'Texto da faixa de aviso','Até 200 letras. Pode ficar vazio enquanto a faixa estiver desligada.',21),
 ('cancelamento.taxa_deslocamento','cancelamento','simples','num',
  to_jsonb(coalesce((select case when jsonb_typeof(valor->'taxa_desloc') = 'number' then (valor->>'taxa_desloc')::numeric end
                     from public.config_sistema where chave = 'creditos'), 15)),0,200,null,'R$',true,
  'Taxa de deslocamento','Cobrada de quem cancela com o motoboy já no local da retirada ou com a carga retirada. Vale para a moto e para veículo sem taxa própria; carro, utilitários e Iveco/Master usam a "taxa de cancelamento" da tabela de cada veículo.',30),
 ('pagamento.horas_baixa_motoboy','pagamento','simples','int','48'::jsonb,12,168,null,'h',true,
  'Horas para o motoboy dar baixa no pagamento','Depois disso ele para de ver fretes até tocar em "Recebi" ou "Não recebi". O aviso do banco e o alerta do admin usam este número.',40),
 ('bloqueio.dias_permitidos','bloqueio','avancado','lista_int','[1,3,7]'::jsonb,1,90,5,'dias',true,
  'Prazos de bloqueio permitidos','Opções de dias que o admin pode escolher ao bloquear um cadastro (de 1 a 90 dias, até 5 opções). Bloqueio sem prazo continua possível.',50),
 ('convite.dias_validade','convite','simples','int','30'::jsonb,1,365,null,'dias',false,
  'Validade do convite pessoal','Dias para a pessoa usar o convite liberado pelo admin. Vale para convites novos.',60),
 ('frete.extra_maximo','frete','simples','num','100'::jsonb,0,100,null,'R$',true,
  'Máximo acima da tabela','Teto do "extra" ao soltar e ao aumentar o valor. Acima de R$ 100 exige mudar a regra da tabela de fretes.',70),
 ('frete.max_paradas','frete','avancado','int','20'::jsonb,1,30,null,'entregas',true,
  'Máximo de entregas por frete',null,71),
 ('agenda.dias_maximo','agenda','simples','int','60'::jsonb,1,180,null,'dias',true,
  'Agendar até quantos dias à frente',null,80),
 ('viagem.km_minimo','viagem','avancado','num','90'::jsonb,20,500,null,'km',true,
  'Distância para virar viagem','Frete com 1 entrega acima desta distância é cobrado por km (viagem), com prazo de entrega.',90),
 ('viagem.valor_km','viagem','simples','num','1'::jsonb,0.1,20,null,'R$/km',true,
  'Preço da viagem por km',null,91),
 ('viagem.prazo_hora','viagem','avancado','int','18'::jsonb,8,23,null,'h',true,
  'Hora limite de entrega da viagem','Viagem entra no prazo do mesmo dia até esta hora (com folga de 30 min); senão, no dia seguinte.',92),
 ('alertas.sem_candidato_min','alertas','avancado','int','10'::jsonb,2,120,null,'min',false,
  'Alerta de frete sem ninguém','Minutos aberto sem ser pego para aparecer em "parados" no painel.',100),
 ('comunicados.dono_publica_direto','comunicados','simples','bool','false'::jsonb,null,null,null,null,false,
  'Comunicado do dono sai sem aprovação','Ligado: comunicado para grupos enviado pelo dono sai na hora, sem outro administrador aprovar.',110)
) as k(chave, grupo, nivel, tipo, valor, minimo, maximo, max_itens, unidade, publico, rotulo, ajuda, ordem)
on conflict (chave) do update set
  grupo = excluded.grupo, nivel = excluded.nivel, minimo = excluded.minimo, maximo = excluded.maximo, max_itens = excluded.max_itens,
  unidade = excluded.unidade, publico = excluded.publico, rotulo = excluded.rotulo, ajuda = excluded.ajuda, ordem = excluded.ordem
  where (c.grupo, c.nivel, c.minimo, c.maximo, c.max_itens, c.unidade, c.publico, c.rotulo, c.ajuda, c.ordem)
        is distinct from (excluded.grupo, excluded.nivel, excluded.minimo, excluded.maximo, excluded.max_itens, excluded.unidade,
                          excluded.publico, excluded.rotulo, excluded.ajuda, excluded.ordem);
do $$ begin perform set_config('sp.cfg_sem_hist', '', true); end $$;

-- ───────────────────────── 7. regras ligadas aos parâmetros ─────────────────────────
-- Cada função abaixo partiu do corpo vivo (esc_modelo = produção + 84..93) e só troca a constante.

-- 57: taxa de deslocamento (antes só creditos.taxa_desloc, que o salvar apagava). Depois da 96 o servico_cancelar usa
-- coalesce(taxa_cancel do veículo, _taxa_desloc_valor()): este parâmetro vale para quem não tem taxa própria (moto).
create or replace function public._taxa_desloc_valor()
 RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select public._p('cancelamento.taxa_deslocamento',
                   coalesce((select nullif(valor->>'taxa_desloc','')::numeric from public.config_sistema where chave = 'creditos'), 15));
$function$;

-- 17: horas para o motoboy dar baixa (lido 1 vez por consulta: initplan)
create or replace function public._baixas_pendentes(p_user uuid)
 RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  select count(*)::int from public.servicos
  where pego_por = p_user and status = 'concluido' and recebido_em is null and nao_recebi_em is null
    and concluido_em < now() - (select make_interval(hours => public._p('pagamento.horas_baixa_motoboy', 48)::int));
$function$;

-- 48/77: prazos de bloqueio permitidos
create or replace function public.bloquear_cadastro(p_user uuid, p_dias integer, p_motivo text)
 RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare m text := trim(coalesce(p_motivo,'')); ds int[] := public._pl('bloqueio.dias_permitidos', array[1,3,7]);
begin
  perform public._alvo_cadastro(p_user);
  perform public._perm_admin('admin_bloquear');
  if p_dias is not null and not (p_dias = any(ds)) then raise exception 'Prazo inválido (% dias)', public._lista_ou(ds); end if;
  if length(m) < 3 then raise exception 'Escreva o motivo do bloqueio'; end if;
  if length(m) > 500 then raise exception 'Motivo muito longo (máx. 500 letras)'; end if;
  if not exists (select 1 from public.perfis where user_id = p_user) then raise exception 'Cadastro não encontrado'; end if;
  update public.membros set ativo = false where user_id = p_user and papel in ('prestador','contratante');
  update public.perfis set status = 'bloqueado', bloqueio_motivo = m, bloqueado_em = now(), bloqueado_por = auth.uid(),
    bloqueado_ate = case when p_dias is null then null else now() + make_interval(days => p_dias) end, atualizado_em = now()
  where user_id = p_user;
  return 'ok';
end $function$;

-- 74: validade do convite pessoal
create or replace function public.cfg_liberar_perfil(p_email text, p_tipo text)
 RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare uid uuid; em text := lower(trim(p_email)); cod text; i int;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if p_tipo not in ('contratante','prestador') then raise exception 'Tipo inválido'; end if;

  select id into uid from auth.users where lower(email) = em;
  if uid is null then raise exception 'O e-mail % ainda não criou o acesso no sistema', p_email; end if;
  if exists (select 1 from public.membros where user_id = uid and papel in ('dono','admin','funcionario','orcamento')) then
    raise exception 'Este e-mail já faz parte da equipe do Soltou, Pegou'; end if;
  if exists (select 1 from public.perfis where user_id = uid) then
    raise exception 'Este e-mail já tem um cadastro'; end if;

  -- já liberado antes e ainda não usou? aproveita o mesmo convite, só acerta o tipo
  select codigo into cod from public.convites
   where para_user = uid and ativo and usos < usos_max and (expira_em is null or expira_em > now())
     and excluido_em is null
   order by criado_em desc limit 1;
  if cod is not null then
    update public.convites set tipo = p_tipo, ambos = (p_tipo = 'prestador') where codigo = cod;
    return cod;
  end if;

  for i in 1..10 loop
    cod := 'SP'||upper(substr(replace(gen_random_uuid()::text,'-',''), 1, 6));
    exit when not exists (select 1 from public.convites where codigo = cod);
  end loop;
  insert into public.convites (codigo, tipo, descricao, usos_max, expira_em, para_user, ambos)
  values (cod, p_tipo, 'Liberado para '||em, 1, now() + make_interval(days => public._p('convite.dias_validade', 30)::int), uid, p_tipo = 'prestador');
  return cod;
end $function$;

-- 86/96: soltar frete — extra máximo, máx. de paradas, dias de agenda, viagem (km mínimo, R$/km, hora limite).
-- Corpo = o vivo depois da 96 (retorno e ajudante por veículo); só as constantes viraram parâmetros.
create or replace function public.servico_soltar(p jsonb)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare me public.perfis := public._perfil_ativo(); novo uuid; ag timestamptz; km numeric; extra numeric; viag boolean; ref timestamptz; prazo timestamptz; enc boolean; base numeric; np int; mins int;
        ret boolean; km_ida numeric; rv numeric; aj numeric := 0; pi jsonb; ul jsonb;
  c_extra numeric := least(public._p('frete.extra_maximo', 100), 100);       -- CHECK servicos.extra_frete <= 100
  c_par int := public._p('frete.max_paradas', 20)::int;
  c_ag int := public._p('agenda.dias_maximo', 60)::int;
  c_vkm numeric := public._p('viagem.km_minimo', 90);
  c_vval numeric := round(public._p('viagem.valor_km', 1.00), 2);
  c_vh int := public._p('viagem.prazo_hora', 18)::int;
begin
  if me.user_id is null then raise exception 'Seu cadastro precisa estar aprovado'; end if;
  if not public._pix_completo(me) then raise exception 'Cadastre seu PIX completo (chave, nome do titular e banco) em "Meu PIX" para continuar.'; end if;
  if not me.envia then raise exception 'Seu cadastro não está marcado para enviar serviços'; end if;
  if not public._ponto_ok(p->'retirada') then raise exception 'Endereço de retirada inválido'; end if;
  if jsonb_typeof(p->'paradas') is distinct from 'array' or jsonb_array_length(p->'paradas') not between 1 and c_par then raise exception 'Informe de 1 a % entregas', c_par; end if;
  if exists (select 1 from jsonb_array_elements(p->'paradas') x where not public._ponto_ok(x)) then raise exception 'Endereço de entrega inválido'; end if;
  if coalesce(p->>'forma_pag','pix') not in ('pix','dinheiro') then raise exception 'Forma de pagamento inválida (PIX ou dinheiro)'; end if;
  if not public._veic_liberado(p->>'veiculo') then raise exception 'Esse tipo de veículo ainda não está liberado no Soltou, Pegou'; end if;
  begin km := nullif(p->>'km','')::numeric; exception when others then km := null; end;
  if km is null or km <= 0 or km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  km := greatest(km, public._km_reta(p));
  if km > 500 then raise exception 'Distância inválida. Calcule a rota de novo.'; end if;
  begin ag := nullif(p->>'agendado_para','')::timestamptz; exception when others then raise exception 'Data do agendamento inválida'; end;
  if ag is not null and (ag < now() - interval '10 minutes' or ag > now() + make_interval(days => c_ag)) then raise exception 'Data do agendamento inválida'; end if;
  begin extra := coalesce(nullif(p->>'extra','')::numeric, 0); exception when others then raise exception 'Valor extra inválido'; end;
  if extra < 0 then raise exception 'O valor não pode ficar abaixo da tabela oficial'; end if;
  if extra > c_extra then raise exception 'O extra pode ser de no máximo R$ %',
    case when c_extra = trunc(c_extra) then trunc(c_extra)::text else replace(to_char(c_extra,'FM9999990.00'),'.',',') end; end if;
  extra := floor(extra);
  begin mins := round(nullif(p->>'minutos','')::numeric)::int; exception when others then mins := null; end;
  np := jsonb_array_length(p->'paradas');
  begin enc := coalesce((p->>'encaixe')::boolean, km > c_vkm and np = 1); exception when others then enc := km > c_vkm and np = 1; end;
  if km > c_vkm and np > 1 and enc then raise exception 'Viagem (acima de % km) com mais de uma entrega não pode ser encaixe', public._cfg_fmt(c_vkm); end if;
  viag := km > c_vkm and enc;
  if viag then
    base := public._km_cobrado(km) * c_vval;
    ref := coalesce(ag, now());
    prazo := ((ref at time zone 'America/Sao_Paulo')::date + make_time(c_vh, 0, 0)) at time zone 'America/Sao_Paulo';
    if prazo <= ref + interval '30 minutes' then prazo := prazo + interval '1 day'; end if;
  else
    base := public._preco_tabela(km, np, p->>'veiculo');
  end if;
  -- 96: retorno com regra do veículo = frete de ida + retorno_pct% (mínimo: a mínima do veículo). Sem regra (moto): como antes.
  ret := coalesce(nullif(p->>'retorno','')::boolean, false);
  if ret and not viag and np >= 2 and public._veic_regra(p->>'veiculo','retorno_pct') is not null then
    ul := p->'paradas'->(np-1);
    if public._dist_km(public._num(ul->>'la')::float8, public._num(ul->>'lo')::float8,
                       public._num(p->'retirada'->>'la')::float8, public._num(p->'retirada'->>'lo')::float8) > 0.5 then
      raise exception 'No retorno, o último endereço precisa ser o da retirada'; end if;
    pi := jsonb_set(p, '{paradas}', (p->'paradas') - (np-1));
    begin km_ida := nullif(p->>'km_ida','')::numeric; exception when others then km_ida := null; end;
    if km_ida is null or km_ida <= 0 or km_ida > km then raise exception 'Distância de ida inválida. Calcule a rota de novo.'; end if;
    km_ida := greatest(km_ida, public._km_reta(pi));
    base := public._preco_tabela(km_ida, np - 1, p->>'veiculo');
    rv := public._retorno_valor(p->>'veiculo', base);
    base := base + rv;
  else
    ret := ret and np >= 2;
  end if;
  -- 96: ajudante (só veículo com valor de ajudante)
  if coalesce(nullif(p->>'ajudante','')::boolean, false) then
    aj := public._veic_regra(p->>'veiculo','ajudante');
    if aj is null then raise exception 'Ajudante não está disponível para esse veículo'; end if;
    base := base + aj;
  end if;
  begin
    insert into public.servicos (criado_por, retirada, paradas, km, minutos, veiculo, valor, extra_frete, agendado_para, obs, forma_pag, aceita_encaixe, viagem, prazo_ate, retorno, ajudante)
    values (auth.uid(), p->'retirada', p->'paradas', km, mins, p->>'veiculo',
            base + extra, extra, ag, left(nullif(concat_ws(' · ', case when aj > 0 then '👷 Precisa de ajudante (R$ '||replace(to_char(aj,'FM9990.00'),'.',',')||' no valor)' end, nullif(trim(p->>'obs'),'')),''), 500),
            case when p->>'forma_pag' = 'dinheiro' then 'dinheiro' else 'pix' end, enc, viag, prazo, coalesce(ret,false), coalesce(aj,0))
    returning id into novo;
  exception when check_violation then
    raise exception 'Não deu para soltar: algum dado ficou fora do permitido (valor, distância ou observação muito longa). Confira e tente de novo.';
  end;
  return novo;
end $function$;

-- 86: aumentar valor — teto acima da tabela
create or replace function public.servico_aumentar(p_id uuid, p_valor numeric)
 RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare s public.servicos; base numeric; novo numeric; extra numeric; fmt text;
  c_extra numeric := least(public._p('frete.extra_maximo', 100), 100);       -- CHECK servicos.extra_frete <= 100
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.criado_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status <> 'aberto' then raise exception 'O valor só pode subir enquanto o serviço está solto, sem ninguém escolhido'; end if;
  novo := round(coalesce(p_valor, 0), 2);
  if novo <= s.valor then
    raise exception 'O novo valor precisa ser maior que o atual (R$ %)', replace(to_char(s.valor,'FM9999990.00'),'.',',');
  end if;
  base := s.valor - coalesce(s.extra_frete, 0);          -- o que a tabela oficial cobra por este serviço
  extra := novo - base;
  if extra > c_extra then
    raise exception 'O máximo acima da tabela é R$ % — a tabela deste serviço é R$ % (dá para ir até R$ %)',
      replace(to_char(c_extra,'FM9999990.00'),'.',','),
      replace(to_char(base,'FM9999990.00'),'.',','), replace(to_char(base + c_extra,'FM9999990.00'),'.',',');
  end if;
  update public.servicos set
    valor = novo, extra_frete = extra,
    valor_inicial = coalesce(s.valor_inicial, s.valor),
    aumentos = coalesce(s.aumentos, 0) + 1,
    aumentado_em = now(), atualizado_em = now()
  where id = p_id;
  fmt := replace(to_char(novo,'FM9999990.00'),'.',',');
  insert into public.avisos (user_id, tipo, titulo, texto, servico_id)
  select c.prestador_id, 'aumento', '⬆ Valor maior no serviço #'||s.numero, 'Agora está R$ '||fmt||'. É de quem pegar primeiro.', s.id
  from public.candidaturas c where c.servico_id = p_id and c.status = 'ativa' and c.prestador_id is not null;
  return novo;
end $function$;

-- 62: comunicado do dono sai direto (se o dono ligar)
create or replace function public.comunicado_criar(p_titulo text, p_texto text, p_destino text DEFAULT 'todos'::text, p_user uuid DEFAULT NULL::uuid)
 RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare i bigint; a record; ti text; st text;
begin
  if not public._sou_adm() then raise exception 'Só administrador pode enviar comunicado'; end if;
  if p_destino not in ('todos','envia','recebe','usuario') then raise exception 'Destino inválido'; end if;
  if p_destino = 'usuario' and p_user is null then raise exception 'Escolha a pessoa'; end if;
  ti := left(coalesce(nullif(btrim(p_titulo),''), btrim(p_texto)), 80);
  -- mensagem para uma pessoa só vai direto; para grupos precisa da aprovação de outro administrador
  -- (97: o dono pode publicar direto se ligar comunicados.dono_publica_direto)
  st := case when p_destino = 'usuario' then 'aprovado'
             when public.is_dono() and public._pb('comunicados.dono_publica_direto', false) then 'aprovado'
             else 'pendente' end;
  insert into public.comunicados (titulo, texto, criado_por, destino, destino_user, status, decidido_em)
  values (ti, btrim(p_texto), auth.uid(), p_destino, case when p_destino='usuario' then p_user end, st, case when st='aprovado' then now() end) returning id into i;
  if st = 'pendente' then
    for a in select user_id from public.membros where ativo and removido_em is null and papel in ('dono','admin') and user_id <> auth.uid() loop
      perform public._aviso(a.user_id, 'comunicado', '📢 Mensagem aguardando sua aprovação', left(ti,120), null);
    end loop;
  end if;
  return i;
end $function$;

-- pausa de fretes: gatilho BEFORE INSERT em servicos. Bloqueia TODOS (empresa, motoboy que solta, dono, SQL Editor,
-- service_role): é o "botão de parar". Nome a0_ = roda antes dos outros gatilhos de insert (ordem alfabética).
create or replace function public._tg_pausar_fretes()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if public._pb('operacao.pausar_fretes', false) then
    raise exception '%', coalesce(nullif(btrim(public._pt('operacao.mensagem_pausa', '')), ''),
                                  'Novos fretes estão pausados no momento. Tente de novo mais tarde.')
      using errcode = 'P0001';
  end if;
  return new;
end $f$;
revoke all on function public._tg_pausar_fretes() from public, anon, authenticated;
drop trigger if exists a0_pausar_fretes on public.servicos;
create trigger a0_pausar_fretes before insert on public.servicos for each row execute function public._tg_pausar_fretes();

-- 85: painel — minutos sem candidato para "parados"
do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.adm_painel(date,date)'::regprocedure);
  if d like '%sem_candidato_min%' then return; end if;                 -- já aplicada
  n := replace(d, $a$where x.status = 'aberto' and coalesce(x.agendado_para, x.criado_em) < now() - interval '10 minutes'), '[]'::jsonb),$a$,
                  $a$where x.status = 'aberto' and coalesce(x.agendado_para, x.criado_em) < now() - (select make_interval(mins => public._p('alertas.sem_candidato_min', 10)::int))), '[]'::jsonb),$a$);
  if n = d then raise exception '97-painel-dono: não achei o "10 minutes" do adm_painel (a função mudou?)'; end if;
  execute n;
end $$;

-- 17/92/96: o aviso "mais de 48 horas sem baixa" e o alerta do admin seguem pagamento.horas_baixa_motoboy.
-- Troca pontual no corpo vivo (servico_candidatar é o da 96; servicos_proximos/minha_disponibilidade os da 92/93;
-- adm_alertas_pagamento o da 96), com trava se o texto não estiver lá. Com 48 h o resultado e a mensagem são os de antes.
do $$
declare f text; d text; n text;
  msg_a text := $a$'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.'$a$;
  msg_n text := $a$'Você tem serviço concluído há mais de % horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.', public._p('pagamento.horas_baixa_motoboy', 48)::int$a$;
begin
  foreach f in array array['public.servico_candidatar(uuid)', 'public.servicos_proximos(double precision,double precision)',
                           'public.minha_disponibilidade(boolean)'] loop
    d := pg_get_functiondef(f::regprocedure);
    continue when d like '%horas_baixa_motoboy%';                        -- já aplicada
    n := replace(d, msg_a, msg_n);
    if n = d then raise exception '97-painel-dono: não achei o "mais de 48 horas" de % (a função mudou?)', f; end if;
    execute n;
  end loop;
  d := pg_get_functiondef('public.adm_alertas_pagamento()'::regprocedure);
  if d not like '%horas_baixa_motoboy%' then
    n := replace(d, $a$s.concluido_em < now() - interval '48 hours'$a$,
                    $a$s.concluido_em < now() - (select make_interval(hours => public._p('pagamento.horas_baixa_motoboy', 48)::int))$a$);
    if n = d then raise exception '97-painel-dono: não achei o "48 hours" do adm_alertas_pagamento (a função mudou?)'; end if;
    execute n;
  end if;
end $$;

-- execução: as funções redefinidas mantêm os grants de antes (create or replace preserva o ACL).

commit;
