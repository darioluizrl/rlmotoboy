-- testes/cadastros.sql · lista de cadastros do admin (98-cadastros.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84..93 + 95 + 96 + 98 (a 97 pode ou não estar):
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/cadastros.sql
--  Tudo dentro de begin ... rollback, com dados inventados próprios (@teste.invalid). Com alguma FALHA termina com ERRO.
--  Sem a 98: falha (contadores não somam o total, docs passam do necessário, sem filtros novos, sem perm).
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
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false); end $$;
create function pg_temp.v(q text) returns jsonb language plpgsql as $$
declare r jsonb; begin execute q into r; return r; exception when others then return to_jsonb('ERRO: ' || sqlerrm); end $$;
create function pg_temp.lin(r jsonb, nome text) returns jsonb language sql as $$
  select l from jsonb_array_elements(r->'linhas') l where l->>'nome' = nome $$;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
set local session_replication_role = replica;
insert into auth.users (id, email, created_at)
  select ('f9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'cad9.' || g || '@teste.invalid', now() from generate_series(1, 12) g
  union all values ('f9000000-0000-0000-0000-0000000000d1'::uuid, 'dono.cad@teste.invalid', now()),
                   ('f9000000-0000-0000-0000-0000000000a1'::uuid, 'adm.cad@teste.invalid', now());
insert into public.membros (user_id, email, papel, ativo, permissoes, nome)
  values ('f9000000-0000-0000-0000-0000000000d1', 'dono.cad@teste.invalid', 'dono', true, '{}', 'Dono Cad'),
         ('f9000000-0000-0000-0000-0000000000a1', 'adm.cad@teste.invalid', 'admin', true, '{"ver_ocorrencias":true}', 'Admin Cad');
-- (nome, status, recebe, envia, pessoa, veiculo, pix completo?, documentos)
create temp table cad_semente (n int, nome text, status text, recebe boolean, envia boolean, pessoa text, veiculo text, pix boolean, docs text[]) on commit drop;
insert into cad_semente values
  (1,  'Completo Moto',        'aprovado',  true,  false, 'pf', 'moto',     true,  array['selfie','cnh','crlv']),
  (2,  'Sem Docs Moto',        'aprovado',  true,  true,  'pf', 'moto',     true,  array[]::text[]),
  (3,  'Pessoa Com Opcional',  'aprovado',  false, true,  'pf', null,       true,  array['selfie','cnh','comprovante']),
  (4,  'Sem Pix Moto',         'aprovado',  true,  false, 'pf', 'moto',     false, array['selfie','cnh','crlv']),
  (5,  'Em Analise',           'pendente',  true,  false, 'pf', 'moto',     true,  array['selfie']),
  (6,  'Recusado Um',          'recusado',  true,  false, 'pf', 'moto',     true,  array['selfie','cnh','crlv']),
  (7,  'Bloqueado Um',         'bloqueado', true,  false, 'pf', 'moto',     true,  array['selfie','cnh','crlv']),
  (8,  'Moto Docs A Mais',     'aprovado',  true,  false, 'pf', 'moto',     true,  array['selfie','cnh','crlv','antt','cnpj','outro']),
  (9,  'Caminhao Sem Antt',    'aprovado',  true,  false, 'pf', 'caminhao', true,  array['selfie','cnh','crlv']),
  (10, 'Empresa Sem Cnpj',     'aprovado',  false, true,  'pj', null,       true,  array['selfie','cnh','comprovante']),
  (11, 'So Selfie Moto',       'aprovado',  true,  false, 'pf', 'moto',     true,  array['selfie']),
  (12, 'Empresa Completa',     'aprovado',  false, true,  'pj', null,       true,  array['selfie','cnh','cnpj']);
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status, envia, recebe,
                           pix_tipo, pix_chave, pix_nome, pix_banco, criado_em, atualizado_em)
  select ('f9000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'cad9.' || n || '@teste.invalid', case when recebe then 'prestador' else 'contratante' end, pessoa,
         nome, lpad((700000 + n)::text, case when pessoa = 'pj' then 14 else 11 end, '0'), '119' || lpad(n::text, 8, '0'), 'São Paulo',
         case when recebe then veiculo end, case when recebe then 'CAD' || lpad(n::text, 4, '0') end, case when recebe then 'Modelo' end,
         case when recebe then current_date + 300 end, status, envia, recebe,
         'email', case when pix then 'chave' || n end, case when pix then 'Titular' end, case when pix then 'Banco' end, now() - (n || ' minutes')::interval, now()
  from cad_semente;
insert into public.documentos (user_id, tipo, caminho)
  select ('f9000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, t, n || '/' || t || '.jpg' from cad_semente, unnest(docs) t;
insert into public.config_sistema (chave, valor) values ('permissoes', '{"admin_bloquear":true,"admin_excluir":false}')
  on conflict (chave) do update set valor = excluded.valor;
set local session_replication_role = origin;

-- ------------------------------------------------------------------ estrutura
select pg_temp.ok('_cad_docs_req (rascunho antigo) não existe: a regra fica numa conta só dentro de adm_cadastros',
  to_regprocedure('public._cad_docs_req(boolean,boolean,text,text)') is null);
select pg_temp.ok('adm_cadastros continua só para logado (anon não executa)',
  not has_function_privilege('anon', 'public.adm_cadastros(text,text,text,integer,integer,text,uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.adm_cadastros(text,text,text,integer,integer,text,uuid)', 'execute'));

-- ------------------------------------------------------------------ dono
set role authenticated; select pg_temp.como('f9000000-0000-0000-0000-0000000000d1');
select set_config('teste.r', pg_temp.v($q$select public.adm_cadastros(null, null, null, 50, 0)$q$)::text, false);
select pg_temp.ok('1  contadores novos somam o total: análise + aprovados completos + aprovados com pendência + recusados + bloqueados = todos',
  (k->>'pendente')::int + (k->>'aprovado_ok')::int + (k->>'aprovado_pend')::int + (k->>'recusado')::int + (k->>'bloqueado')::int = (k->>'todos')::int
  and (k->>'todos')::int = 12, k::text) from (select current_setting('teste.r')::jsonb->'kpis' k) x;
select pg_temp.ok('1  valores esperados: 1 análise, 4 completos, 5 com pendência (4 sem documento), 1 recusado, 1 bloqueado',
  (k->>'pendente')::int = 1 and (k->>'aprovado_ok')::int = 4 and (k->>'aprovado_pend')::int = 5 and (k->>'aprovado_sem_docs')::int = 4
  and (k->>'recusado')::int = 1 and (k->>'bloqueado')::int = 1, k::text) from (select current_setting('teste.r')::jsonb->'kpis' k) x;
select pg_temp.ok('1  chaves antigas iguais: aprovado = completos + com pendência; faltando = qualquer situação com algo faltando',
  (k->>'aprovado')::int = (k->>'aprovado_ok')::int + (k->>'aprovado_pend')::int and (k->>'aprovado')::int = 9
  and (k->>'faltando')::int = 6, k::text) from (select current_setting('teste.r')::jsonb->'kpis' k) x;
select pg_temp.ok('2  docs: ndocs_ok nunca passa de ndocs_nec (e as chaves antigas ndocs/ndocs_nec/falta continuam)',
  not exists (select 1 from jsonb_array_elements(current_setting('teste.r')::jsonb->'linhas') l
              where (l->>'ndocs_ok')::int > (l->>'ndocs_nec')::int or l->'ndocs' is null or l->'falta' is null or l->'docs_falta' is null)
  and jsonb_array_length(current_setting('teste.r')::jsonb->'linhas') = 12);
select pg_temp.ok('2  ndocs_ok = ndocs_nec − documentos que faltam; docs_falta = exatamente os documentos de "falta" (mesma regra nas duas contas)',
  not exists (select 1 from jsonb_array_elements(current_setting('teste.r')::jsonb->'linhas') l
              where (l->>'ndocs_ok')::int <> (l->>'ndocs_nec')::int - jsonb_array_length(l->'docs_falta')
                 or exists (select 1 from jsonb_array_elements_text(l->'docs_falta') x where not (l->'falta') ? x)
                 or exists (select 1 from jsonb_array_elements_text(l->'falta') x
                            where x in ('Selfie','CNH','Documento com foto do responsável','Documento do veículo','Registro ANTT','Cartão CNPJ ou contrato social')
                              and not (l->'docs_falta') ? x)));
select pg_temp.ok('2  "3/2" corrigido: pessoa com comprovante opcional = 2/2 (ndocs antigo continua 3); moto com 6 tipos = 3/3',
  (pg_temp.lin(r, 'Pessoa Com Opcional')->>'ndocs')::int = 3 and (pg_temp.lin(r, 'Pessoa Com Opcional')->>'ndocs_ok')::int = 2
  and (pg_temp.lin(r, 'Pessoa Com Opcional')->>'ndocs_nec')::int = 2
  and (pg_temp.lin(r, 'Moto Docs A Mais')->>'ndocs_ok')::int = 3 and (pg_temp.lin(r, 'Moto Docs A Mais')->>'ndocs_nec')::int = 3
  and (pg_temp.lin(r, 'Caminhao Sem Antt')->>'ndocs_ok')::int = 3 and (pg_temp.lin(r, 'Caminhao Sem Antt')->>'ndocs_nec')::int = 4)
  from (select current_setting('teste.r')::jsonb r) x;
select pg_temp.ok('3  docs_falta: só os documentos obrigatórios, com os mesmos nomes de "falta"',
  pg_temp.lin(r, 'Sem Docs Moto')->'docs_falta' = '["Selfie","CNH","Documento do veículo"]'::jsonb
  and pg_temp.lin(r, 'Sem Pix Moto')->'docs_falta' = '[]'::jsonb and pg_temp.lin(r, 'Sem Pix Moto')->'falta' = '["Chave PIX"]'::jsonb
  and pg_temp.lin(r, 'Caminhao Sem Antt')->'docs_falta' = '["Registro ANTT"]'::jsonb
  and pg_temp.lin(r, 'Empresa Sem Cnpj')->'docs_falta' = '["Cartão CNPJ ou contrato social"]'::jsonb
  and pg_temp.lin(r, 'Completo Moto')->'docs_falta' = '[]'::jsonb,
  (pg_temp.lin(r, 'Sem Docs Moto')->'docs_falta')::text) from (select current_setting('teste.r')::jsonb r) x;
select pg_temp.ok('3  filtros novos: aprovado_ok / aprovado_pend / sem_docs; antigos iguais',
  (pg_temp.v($q$select public.adm_cadastros(null, null, 'aprovado_ok', 50, 0)$q$)->>'total')::int = 4
  and (pg_temp.v($q$select public.adm_cadastros(null, null, 'aprovado_pend', 50, 0)$q$)->>'total')::int = 5
  and (pg_temp.v($q$select public.adm_cadastros(null, null, 'sem_docs', 50, 0)$q$)->>'total')::int = 4
  and (pg_temp.v($q$select public.adm_cadastros(null, null, 'aprovado', 50, 0)$q$)->>'total')::int = 9
  and (pg_temp.v($q$select public.adm_cadastros(null, null, 'faltando', 50, 0)$q$)->>'total')::int = 6
  and (pg_temp.v($q$select public.adm_cadastros(null, null, 'pendente', 50, 0)$q$)->>'total')::int = 1
  and (pg_temp.v($q$select public.adm_cadastros(null, 'motoboy', 'sem_docs', 50, 0)$q$)->>'total')::int = 2,
  (pg_temp.v($q$select public.adm_cadastros(null, null, 'sem_docs', 50, 0)$q$)->>'total'));
select pg_temp.ok('4  perm: dono pode bloquear e excluir', current_setting('teste.r')::jsonb->'perm' = '{"bloquear":true,"excluir":true}'::jsonb,
  (current_setting('teste.r')::jsonb->'perm')::text);
select pg_temp.ok('   detalhe de um cadastro (p_user) também traz ndocs_ok/docs_falta e perm, sem kpis',
  (pg_temp.v($q$select public.adm_cadastros(p_user := 'f9000000-0000-0000-0000-000000000002')$q$)->'linhas'->0->>'ndocs_ok')::int = 0
  and pg_temp.v($q$select public.adm_cadastros(p_user := 'f9000000-0000-0000-0000-000000000002')$q$)->'kpis' = 'null'::jsonb
  and pg_temp.v($q$select public.adm_cadastros(p_user := 'f9000000-0000-0000-0000-000000000002')$q$)->'perm' is not null);

-- ------------------------------------------------------------------ 2ª rodada: filtros combinados (p_filtro em JSON) e contagens
-- muda só cidade, data de cadastro e um modelo (o resto dos dados fica igual, os testes de cima não dependem disso)
reset role; set local session_replication_role = replica;
update public.perfis p set
  cidade = case s.n when 2 then 'Santo André' when 9 then 'Santo André' when 11 then ' santo andré ' when 4 then 'Diadema' else 'São Paulo' end,
  criado_em = now() - case when s.n in (1, 2, 3, 5) then interval '1 day' when s.n in (4, 6, 7, 8) then interval '15 days' else interval '60 days' end,
  modelo = case when s.n = 6 then null else p.modelo end
from cad_semente s where p.user_id = ('f9000000-0000-0000-0000-' || lpad(s.n::text, 12, '0'))::uuid;
set local session_replication_role = origin;
set role authenticated; select pg_temp.como('f9000000-0000-0000-0000-0000000000d1');
create function pg_temp.cf(f text, lim int default 50, pul int default 0) returns jsonb language sql as $$
  select pg_temp.v(format('select public.adm_cadastros(null, null, %L, %s, %s)', f, lim, pul)) $$;
create function pg_temp.nomes(r jsonb) returns text language sql as $$
  select string_agg(l->>'nome', ',' order by o) from jsonb_array_elements(r->'linhas') with ordinality t(l, o) $$;
select set_config('teste.f0', pg_temp.cf('{}')::text, false);
select pg_temp.ok('F1 JSON vazio = sem filtro (12) e traz contagens + filtros; texto simples continua igual',
  (r->>'total')::int = 12 and r->'contagens' is not null and r->'filtros'->>'o' = 'novos'
  and (pg_temp.cf('pendente')->>'total')::int = 1 and pg_temp.cf('pendente')->'contagens' is not null, left(r::text, 300))
  from (select current_setting('teste.f0')::jsonb r) x;
select pg_temp.ok('F2 contagens.sit somam o total (análise + completos + com pendência + recusados + bloqueados = todos)',
  (k->>'pendente')::int + (k->>'aprovado_ok')::int + (k->>'aprovado_pend')::int + (k->>'recusado')::int + (k->>'bloqueado')::int = (k->>'todos')::int
  and (k->>'todos')::int = 12, k::text) from (select current_setting('teste.f0')::jsonb#>'{contagens,sit}' k) x;
select pg_temp.ok('F3 combinados: com pendência + falta selfie + moto = só "Sem Docs Moto"; + cidade Santo André = 1; + São Paulo = 0',
  pg_temp.nomes(pg_temp.cf('{"s":"aprovado_pend","f":["selfie"],"v":["moto"]}')) = 'Sem Docs Moto'
  and (pg_temp.cf('{"s":"aprovado_pend","f":["selfie"],"v":["moto"],"c":["Santo André"]}')->>'total')::int = 1
  and (pg_temp.cf('{"s":"aprovado_pend","f":["selfie"],"v":["moto"],"c":["São Paulo"]}')->>'total')::int = 0,
  pg_temp.nomes(pg_temp.cf('{"s":"aprovado_pend","f":["selfie"],"v":["moto"]}')));
select pg_temp.ok('F4 dentro do grupo vale qualquer um: falta pix OU dados = Sem Pix Moto + Recusado Um; caminhão OU carro = 1',
  (select string_agg(x, ',' order by x) from unnest(string_to_array(pg_temp.nomes(pg_temp.cf('{"f":["pix","dados"]}')), ',')) x) = 'Recusado Um,Sem Pix Moto'
  and (pg_temp.cf('{"v":["caminhao","carro"]}')->>'total')::int = 1,
  pg_temp.nomes(pg_temp.cf('{"f":["pix","dados"]}')));
select pg_temp.ok('F5 cidade sem diferença de maiúscula/espaço: "Santo André" (3, com " santo andré ") é a 2ª da lista de cidades',
  (pg_temp.cf('{"c":["SANTO ANDRé"]}')->>'total')::int = 3
  and r#>'{contagens,cid}' = '[{"c":"São Paulo","n":8},{"c":"Santo André","n":3},{"c":"Diadema","n":1}]'::jsonb, (r#>'{contagens,cid}')::text)
  from (select current_setting('teste.f0')::jsonb r) x;
select pg_temp.ok('F6 período: 7 dias = 4, 30 dias = 8 (contagens.periodo iguais)',
  (pg_temp.cf('{"d":7}')->>'total')::int = 4 and (pg_temp.cf('{"d":30}')->>'total')::int = 8
  and r#>'{contagens,periodo}' = '{"7":4,"30":8,"tudo":12}'::jsonb, (r#>'{contagens,periodo}')::text)
  from (select current_setting('teste.f0')::jsonb r) x;
select pg_temp.ok('F7 contagens batem com a lista: para cada chip (o que falta, veículo, cidade, período, tipo, situação) o número = total ao clicar',
  not exists (
    select 1 from (
      select 'falta' g, k, (v)::int n, format('{"f":["%s"]}', k) f from jsonb_each_text(r#>'{contagens,falta}') e(k, v)
      union all select 'veic', k, v::int, format('{"v":["%s"]}', k) from jsonb_each_text(r#>'{contagens,veic}') e(k, v)
      union all select 'cid', c->>'c', (c->>'n')::int, jsonb_build_object('c', jsonb_build_array(c->>'c'))::text from jsonb_array_elements(r#>'{contagens,cid}') c
      union all select 'per', k, v::int, case when k = 'tudo' then '{}' else format('{"d":%s}', k) end from jsonb_each_text(r#>'{contagens,periodo}') e(k, v)
      union all select 'sit', k, v::int, case when k = 'todos' then '{}' else format('{"s":"%s"}', k) end from jsonb_each_text(r#>'{contagens,sit}') e(k, v)
    ) c where (pg_temp.cf(c.f)->>'total')::int <> c.n)
  and not exists (select 1 from jsonb_each_text(r#>'{contagens,tipos}') e(k, v)
                  where (pg_temp.v(format('select public.adm_cadastros(null, %L, ''{}'', 50, 0)', nullif(k, '')))->>'total')::int <> v::int)
  and (r#>>'{contagens,falta,selfie}')::int = 1 and (r#>>'{contagens,falta,dados}')::int = 1 and (r#>>'{contagens,falta,pix}')::int = 1
  and (r#>>'{contagens,veic,moto}')::int = 8, (r->'contagens')::text)
  from (select current_setting('teste.f0')::jsonb r) x;
select pg_temp.ok('F8 cada grupo é contado com os OUTROS filtros: com moto + em análise, contagens.sit = as de "só moto" e veic = as de "só em análise"',
  pg_temp.cf('{"s":"pendente","v":["moto"]}')#>'{contagens,sit}' = pg_temp.cf('{"v":["moto"]}')#>'{contagens,sit}'
  and pg_temp.cf('{"s":"pendente","v":["moto"]}')#>'{contagens,veic}' = pg_temp.cf('{"s":"pendente"}')#>'{contagens,veic}'
  and (pg_temp.cf('{"s":"pendente","v":["moto"]}')#>>'{contagens,sit,todos}')::int = (pg_temp.cf('{"v":["moto"]}')->>'total')::int);
select pg_temp.ok('F9 ordem: novos, antigos, nome A-Z, mais pendências',
  split_part(pg_temp.nomes(pg_temp.cf('{"o":"novos"}')), ',', 1) = 'Completo Moto'
  and split_part(pg_temp.nomes(pg_temp.cf('{"o":"antigos"}')), ',', 1) = 'Caminhao Sem Antt'
  and pg_temp.nomes(pg_temp.cf('{"o":"nome"}')) = (select string_agg(x, ',' order by lower(x)) from unnest(string_to_array(pg_temp.nomes(pg_temp.cf('{}')), ',')) x)
  and split_part(pg_temp.nomes(pg_temp.cf('{"o":"pend"}')), ',', 1) = 'Sem Docs Moto',
  pg_temp.nomes(pg_temp.cf('{"o":"pend"}')));
select pg_temp.ok('F10 paginação no servidor com filtro e ordem: páginas de 2 cobrem os 7 "faltando" sem repetir',
  (select count(*) = 7 and count(distinct l->>'user_id') = 7
   from generate_series(0, 3) g, jsonb_array_elements(pg_temp.cf('{"s":"faltando","o":"pend"}', 2, g * 2)->'linhas') l)
  and (pg_temp.cf('{"s":"faltando"}')->>'total')::int = 7);
select pg_temp.ok('F11 "Limpar filtros" (JSON vazio) volta ao total; chaves estranhas são ignoradas; JSON quebrado dá erro claro',
  (pg_temp.cf('{"s":"","f":[],"v":[],"c":[],"o":"x","zz":1}')->>'total')::int = 12
  and pg_temp.erro($q$select public.adm_cadastros(null, null, '{quebrado', 50, 0)$q$) ~ 'Filtro inválido');

-- ------------------------------------------------------------------ veículos da 96 (utilitário médio, Iveco/Master): contagem, filtro, documentos
reset role; set local session_replication_role = replica;
insert into auth.users (id, email, created_at) values
  ('f9000000-0000-0000-0000-000000000013', 'cad9.13@teste.invalid', now()), ('f9000000-0000-0000-0000-000000000014', 'cad9.14@teste.invalid', now());
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status, envia, recebe,
                           pix_tipo, pix_chave, pix_nome, pix_banco, criado_em, atualizado_em) values
  ('f9000000-0000-0000-0000-000000000013', 'cad9.13@teste.invalid', 'prestador', 'pf', 'Furgao Completo', '00000700013', '11900000013', 'São Paulo',
   'furgao', 'CAD0013', 'Master', current_date + 300, 'aprovado', false, true, 'email', 'chave13', 'Titular', 'Banco', now() - interval '90 days', now()),
  ('f9000000-0000-0000-0000-000000000014', 'cad9.14@teste.invalid', 'prestador', 'pf', 'Medio Sem Crlv', '00000700014', '11900000014', 'São Paulo',
   'utilitario_medio', 'CAD0014', 'HR', current_date + 300, 'pendente', false, true, 'email', 'chave14', 'Titular', 'Banco', now() - interval '90 days', now());
insert into public.documentos (user_id, tipo, caminho) values
  ('f9000000-0000-0000-0000-000000000013', 'selfie', '13/selfie.jpg'), ('f9000000-0000-0000-0000-000000000013', 'cnh', '13/cnh.jpg'),
  ('f9000000-0000-0000-0000-000000000013', 'crlv', '13/crlv.jpg'),
  ('f9000000-0000-0000-0000-000000000014', 'selfie', '14/selfie.jpg'), ('f9000000-0000-0000-0000-000000000014', 'cnh', '14/cnh.jpg');
set local session_replication_role = origin;
set role authenticated; select pg_temp.como('f9000000-0000-0000-0000-0000000000d1');
select set_config('teste.f96', pg_temp.cf('{}')::text, false);
select pg_temp.ok('V1 contagens.veic traz os 6 veículos da 96 (médio 1, Iveco/Master 1) e a soma bate com quem tem veículo',
  (select array_agg(k order by k) from jsonb_object_keys(r#>'{contagens,veic}') k)
      = array['caminhao','carro','furgao','moto','utilitario','utilitario_medio']
  and (r#>>'{contagens,veic,utilitario_medio}')::int = 1 and (r#>>'{contagens,veic,furgao}')::int = 1
  and (select sum(v::int) from jsonb_each_text(r#>'{contagens,veic}') e(k, v))
      = (select count(*) from jsonb_array_elements(r->'linhas') l where l->>'veiculo' is not null),
  (r#>'{contagens,veic}')::text) from (select current_setting('teste.f96')::jsonb r) x;
select pg_temp.ok('V2 filtro por veículo: Iveco/Master = 1, médio OU Iveco/Master = 2, e cada chip de veículo = total ao clicar',
  pg_temp.nomes(pg_temp.cf('{"v":["furgao"]}')) = 'Furgao Completo'
  and (pg_temp.cf('{"v":["utilitario_medio","furgao"]}')->>'total')::int = 2
  and not exists (select 1 from jsonb_each_text(r#>'{contagens,veic}') e(k, v)
                  where (pg_temp.cf(format('{"v":["%s"]}', k))->>'total')::int <> v::int))
  from (select current_setting('teste.f96')::jsonb r) x;
select pg_temp.ok('V3 tipo "motorista" inclui médio e Iveco/Master (não são moto)',
  (pg_temp.v($q$select public.adm_cadastros(null, 'motorista', '{"v":["utilitario_medio","furgao"]}', 50, 0)$q$)->>'total')::int = 2
  and (pg_temp.v($q$select public.adm_cadastros(null, 'motoboy', '{"v":["utilitario_medio","furgao"]}', 50, 0)$q$)->>'total')::int = 0);
select pg_temp.ok('V4 documentos: Iveco/Master e médio pedem selfie, CNH e documento do veículo (ANTT só caminhão), igual ao app',
  (pg_temp.lin(r, 'Furgao Completo')->>'ndocs_nec')::int = 3 and (pg_temp.lin(r, 'Furgao Completo')->>'ndocs_ok')::int = 3
  and pg_temp.lin(r, 'Furgao Completo')->'falta' = '[]'::jsonb
  and (pg_temp.lin(r, 'Medio Sem Crlv')->>'ndocs_nec')::int = 3 and (pg_temp.lin(r, 'Medio Sem Crlv')->>'ndocs_ok')::int = 2
  and pg_temp.lin(r, 'Medio Sem Crlv')->'docs_falta' = '["Documento do veículo"]'::jsonb,
  (pg_temp.lin(r, 'Medio Sem Crlv'))::text) from (select current_setting('teste.f96')::jsonb r) x;
select pg_temp.ok('V5 contadores com os novos continuam somando o total (14)',
  (k->>'pendente')::int + (k->>'aprovado_ok')::int + (k->>'aprovado_pend')::int + (k->>'recusado')::int + (k->>'bloqueado')::int = (k->>'todos')::int
  and (k->>'todos')::int = 14, k::text) from (select current_setting('teste.f96')::jsonb->'kpis' k) x;

-- ------------------------------------------------------------------ admin (config: pode bloquear, NÃO pode excluir)
select pg_temp.como('f9000000-0000-0000-0000-0000000000a1');
select pg_temp.ok('4  perm: admin segue config_sistema permissoes (bloquear sim, excluir não)',
  pg_temp.v($q$select public.adm_cadastros(null, null, null, 50, 0)$q$)->'perm' = '{"bloquear":true,"excluir":false}'::jsonb,
  (pg_temp.v($q$select public.adm_cadastros(null, null, null, 50, 0)$q$)->'perm')::text);
reset role;
delete from public.config_sistema where chave = 'permissoes';
set role authenticated; select pg_temp.como('f9000000-0000-0000-0000-0000000000a1');
select pg_temp.ok('4  perm: sem a chave permissoes o admin pode as duas (igual a _perm_admin da 50)',
  pg_temp.v($q$select public.adm_cadastros(null, null, null, 50, 0)$q$)->'perm' = '{"bloquear":true,"excluir":true}'::jsonb);
select pg_temp.como('f9000000-0000-0000-0000-000000000001');
select pg_temp.ok('   motoboy continua sem acesso à lista', pg_temp.erro($q$select public.adm_cadastros()$q$) ~ 'administradores');
reset role;

do $$
begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DE CADASTROS COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DE CADASTROS PASSARAM';
end $$;
rollback;
