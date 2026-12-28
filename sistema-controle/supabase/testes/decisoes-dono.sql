-- testes/decisoes-dono.sql · três decisões do dono (100-decisoes-dono.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84..99 + 100:
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/decisoes-dono.sql
--  Tudo dentro de begin ... rollback. Cada linha "OK"/"FALHA" é um teste; com alguma FALHA termina com ERRO.
--  A tabela de preços dos 6 veículos (60 e 120 km, com e sem encaixe) é a mesma que testes/painel-dono.mjs confere no app
--  (spPreco), para provar que o app e o banco dão o mesmo valor.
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
  if uid is null then perform set_config('request.jwt.claims', '{"role":"anon"}', false);
  else perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false); end if;
end $$;
-- frete (veículo, km, nº de entregas, encaixe: null = não manda, agendado)
create function pg_temp.frete(p_v text, p_km numeric, p_np int default 1, p_enc boolean default null, p_ag timestamptz default null) returns jsonb
language sql as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'retirada', jsonb_build_object('e','Rua Teste A, 100 - Centro','la',-23.5500,'lo',-46.6300),
    'paradas', (select jsonb_agg(jsonb_build_object('e','Rua Teste B, '||g||'00 - Centro','la',-23.5600,'lo',-46.6400,'t','entrega')) from generate_series(1, p_np) g),
    'km', p_km, 'minutos', 10, 'veiculo', p_v, 'forma_pag', 'pix', 'extra', 0, 'agendado_para', p_ag, 'encaixe', p_enc))
$$;
create function pg_temp.soltar(f jsonb) returns public.servicos language plpgsql as $$
declare s public.servicos; i uuid; begin
  perform pg_temp.como('c1000000-0000-0000-0000-000000000001');
  i := public.servico_soltar(f);
  select * into s from public.servicos where id = i;
  return s;
end $$;
grant execute on all functions in schema pg_temp to public;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
-- dono, admin, loja (solta), motoboy (moto, sem documentos), motorista de caminhão, cadastro da equipe
insert into auth.users (id, email) values
 ('d1000000-0000-0000-0000-000000000001', 'dono100@teste.invalid'),
 ('a1000000-0000-0000-0000-000000000001', 'adm100@teste.invalid'),
 ('c1000000-0000-0000-0000-000000000001', 'loja100@teste.invalid'),
 ('b1000000-0000-0000-0000-000000000001', 'moto100@teste.invalid'),
 ('b1000000-0000-0000-0000-000000000002', 'cam100@teste.invalid'),
 ('b1000000-0000-0000-0000-000000000003', 'eq100@teste.invalid');
insert into public.membros (user_id, email, papel, ativo, permissoes) values
 ('d1000000-0000-0000-0000-000000000001', 'dono100@teste.invalid', 'dono', true, '{}'),
 ('a1000000-0000-0000-0000-000000000001', 'adm100@teste.invalid', 'admin', true, '{"ver_painel":true,"ver_ocorrencias":true}'),
 ('c1000000-0000-0000-0000-000000000001', 'loja100@teste.invalid', 'contratante', true, '{}'),
 ('b1000000-0000-0000-0000-000000000001', 'moto100@teste.invalid', 'prestador', true, '{}'),
 ('b1000000-0000-0000-0000-000000000002', 'cam100@teste.invalid', 'prestador', true, '{}'),
 ('b1000000-0000-0000-0000-000000000003', 'eq100@teste.invalid', 'admin', true, '{}');
insert into public.perfis (user_id, email, tipo, nome, documento, telefone, status, envia, recebe, veiculo, placa, disponivel, quer_veiculos,
                           pix_tipo, pix_chave, pix_nome, pix_banco, equipe) values
 ('c1000000-0000-0000-0000-000000000001', 'loja100@teste.invalid', 'contratante', 'Loja 100', '00000001001', '11900001001', 'aprovado', true, false, null, null, false, null,
  'email', 'loja100@teste.invalid', 'Loja 100 Ltda', 'Banco X', false),
 ('b1000000-0000-0000-0000-000000000001', 'moto100@teste.invalid', 'prestador', 'Moto 100', '00000001002', '11900001002', 'aprovado', false, true, 'moto', 'ABC1D00', true, '{moto}',
  'email', 'moto100@teste.invalid', 'Moto 100 Silva', 'Banco Y', false),
 ('b1000000-0000-0000-0000-000000000002', 'cam100@teste.invalid', 'prestador', 'Cam 100', '00000001003', '11900001003', 'aprovado', false, true, 'caminhao', 'CAM1D00', true, '{caminhao}',
  'email', 'cam100@teste.invalid', 'Cam 100 Souza', 'Banco Z', false),
 ('b1000000-0000-0000-0000-000000000003', 'eq100@teste.invalid', 'prestador', 'Equipe 100', '00000001004', '11900001004', 'aprovado', true, true, 'moto', 'EQP1D00', true, '{moto}',
  'email', 'eq100@teste.invalid', 'Equipe 100', 'Banco W', true);
update public.config_sistema set valor = valor || '{"cobrar": false}' where chave = 'creditos';
insert into public.localizacoes (user_id, lat, lon) values
 ('b1000000-0000-0000-0000-000000000001', -23.5500, -46.6300), ('b1000000-0000-0000-0000-000000000003', -23.5500, -46.6300)
on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon, atualizado_em = now();

-- ================================================================== parâmetros
select pg_temp.ok('P  cadastro.exigir_docs_para_pegar: bool, ligado, padrão ligado, público, simples, grupo cadastro',
  (select tipo = 'bool' and valor = 'true'::jsonb and padrao = 'true'::jsonb and publico and nivel = 'simples' and grupo = 'cadastro'
     and rotulo = 'Exigir documentos para pegar frete' from public.cfg_parametros where chave = 'cadastro.exigir_docs_para_pegar'));
select pg_temp.ok('P  viagem.so_moto: bool, ligado, padrão ligado, público, avançado, grupo viagem',
  (select tipo = 'bool' and valor = 'true'::jsonb and padrao = 'true'::jsonb and publico and nivel = 'avancado' and grupo = 'viagem'
     from public.cfg_parametros where chave = 'viagem.so_moto'));
select pg_temp.como(null);
select pg_temp.ok('P  cfg_publico (anon) traz os dois', public.cfg_publico()->'cadastro.exigir_docs_para_pegar' = 'true'::jsonb
  and public.cfg_publico()->'viagem.so_moto' = 'true'::jsonb);
select pg_temp.ok('P  carga não gravou histórico', not exists (select 1 from public.cfg_historico where chave in ('cadastro.exigir_docs_para_pegar','viagem.so_moto')));
-- só o dono muda
select pg_temp.como('a1000000-0000-0000-0000-000000000001');
select pg_temp.ok('P  admin não muda exigir_docs', pg_temp.erro($q$select public.cfg_param_salvar('cadastro.exigir_docs_para_pegar', 'false')$q$) = 'Apenas o dono do sistema pode fazer isso');
select pg_temp.ok('P  admin não muda viagem.so_moto', pg_temp.erro($q$select public.cfg_param_salvar('viagem.so_moto', 'false')$q$) = 'Apenas o dono do sistema pode fazer isso');
select pg_temp.ok('P  admin não lê o resumo de documentos', pg_temp.erro($q$select public.dono_docs_pegar_resumo()$q$) = 'Apenas o dono do sistema pode fazer isso');
select pg_temp.como('b1000000-0000-0000-0000-000000000001');
select pg_temp.ok('P  motoboy não muda exigir_docs', pg_temp.erro($q$select public.cfg_param_salvar('cadastro.exigir_docs_para_pegar', 'false')$q$) = 'Apenas o dono do sistema pode fazer isso');
select pg_temp.ok('P  ninguém além do sistema roda _docs_faltando_pegar / _lista_e',
  not has_function_privilege('authenticated', 'public._docs_faltando_pegar(uuid)', 'execute')
  and not has_function_privilege('anon', 'public._docs_faltando_pegar(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public._lista_e(text[])', 'execute')
  and not has_function_privilege('anon', 'public.dono_docs_pegar_resumo()', 'execute')
  and has_function_privilege('authenticated', 'public.dono_docs_pegar_resumo()', 'execute'));
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('P  dono: texto que não é sim/não é recusado', pg_temp.erro($q$select public.cfg_param_salvar('viagem.so_moto', '"talvez"')$q$) = '"Viagem com encaixe só para moto" é sim ou não');
select pg_temp.ok('P  dono liga todos os veículos', public.cfg_salvar('veiculos', '{"moto":true,"carro":true,"utilitario":true,"utilitario_medio":true,"furgao":true,"caminhao":true}') = 'ok');

-- ================================================================== 1. documentos para pegar frete
select pg_temp.ok('D  _docs_faltando_pegar: moto sem nada = Selfie, CNH, Documento do veículo',
  public._docs_faltando_pegar('b1000000-0000-0000-0000-000000000001') = array['Selfie','CNH','Documento do veículo']);
select pg_temp.ok('D  _docs_faltando_pegar: caminhão também pede Registro ANTT',
  public._docs_faltando_pegar('b1000000-0000-0000-0000-000000000002') = array['Selfie','CNH','Documento do veículo','Registro ANTT']);
select pg_temp.ok('D  _docs_faltando_pegar: cadastro da equipe não precisa (igual a _cad_falta)',
  public._docs_faltando_pegar('b1000000-0000-0000-0000-000000000003') = '{}'::text[]);
select pg_temp.ok('D  _docs_faltando_pegar: quem não tem cadastro = vazio', public._docs_faltando_pegar(gen_random_uuid()) = '{}'::text[]);
select pg_temp.ok('D  mesma regra de _cad_falta (documentos de quem pega, caminhão)',
  (select array(select x from unnest(public._cad_falta(true, false, 'pf', false, 'N', '00000000000', '11999999999', 'SP', 'caminhao', 'X', 'M',
            current_date + 30, 'k', 'n', 'b', '{}'::text[])) x where x in ('Selfie','CNH','Documento do veículo','Registro ANTT')))
   = public._docs_faltando_pegar('b1000000-0000-0000-0000-000000000002'));
select pg_temp.ok('D  _lista_e', public._lista_e(array['A']) = 'A' and public._lista_e(array['A','B']) = 'A e B' and public._lista_e(array['A','B','C']) = 'A, B e C');

-- frete de moto (2 km) e um agendado
select set_config('teste.f1', (pg_temp.soltar(pg_temp.frete('moto', 2))).id::text, false);
select set_config('teste.f2', (pg_temp.soltar(pg_temp.frete('moto', 2, 1, null, now() + interval '2 days'))).id::text, false);
select set_config('teste.f3', (pg_temp.soltar(pg_temp.frete('moto', 2))).id::text, false);

select pg_temp.como('b1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  ligado: motoboy sem documentos vê a lista de fretes (servicos_proximos não muda)',
  exists (select 1 from public.servicos_proximos(-23.5500, -46.6300) x where x.id = current_setting('teste.f1')::uuid));
select pg_temp.ok('D  ligado: pode ligar o Disponível', public.minha_disponibilidade(true));
select pg_temp.ok('D  ligado: sem documentos não se candidata (mensagem com os 3)',
  pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.f1'))) = 'Para pegar fretes, envie em Meu cadastro: Selfie, CNH e Documento do veículo.',
  pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.f1'))));
select pg_temp.ok('D  ligado: agendado também não aceita',
  pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.f2'))) = 'Para pegar fretes, envie em Meu cadastro: Selfie, CNH e Documento do veículo.');
select pg_temp.ok('D  ligado: frete continua aberto e sem candidatura',
  (select status = 'aberto' and pego_por is null from public.servicos where id = current_setting('teste.f2')::uuid)
  and not exists (select 1 from public.candidaturas where prestador_id = 'b1000000-0000-0000-0000-000000000001'));
insert into public.documentos (user_id, tipo, caminho) values
 ('b1000000-0000-0000-0000-000000000001', 'selfie', 'b1000000-0000-0000-0000-000000000001/selfie.jpg'),
 ('b1000000-0000-0000-0000-000000000001', 'cnh', 'b1000000-0000-0000-0000-000000000001/cnh.jpg'),
 ('b1000000-0000-0000-0000-000000000001', 'comprovante', 'b1000000-0000-0000-0000-000000000001/comp.jpg');
select pg_temp.ok('D  ligado: mensagem só com o que falta',
  pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.f1'))) = 'Para pegar fretes, envie em Meu cadastro: Documento do veículo.');
-- desligado: pega sem documento do veículo (como antes)
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  dono desliga', public.cfg_param_salvar('cadastro.exigir_docs_para_pegar', 'false', 'teste') = 'false'::jsonb);
select pg_temp.ok('D  histórico guarda quem desligou', (select h->>'motivo' = 'teste' and h->'antes' = 'true' and h->'depois' = 'false'
  from (select public.cfg_historico_listar('cadastro.exigir_docs_para_pegar', 1)->0 h) x));
select pg_temp.ok('D  resumo do dono: desligado, 1 aprovado sem documentos (de 2 que pegam; equipe e loja não contam)',
  (select r->>'ligado' = 'false' and (r->>'aprovados')::int = 2 and (r->>'sem_docs')::int = 2 and (r->>'crlv')::int = 2
     and (r->>'selfie')::int = 1 and (r->>'antt')::int = 1 from (select public.dono_docs_pegar_resumo() r) x),
  public.dono_docs_pegar_resumo()::text);
select pg_temp.como('b1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  desligado: candidata sem o documento do veículo', public.servico_candidatar(current_setting('teste.f1')::uuid) = 'ok');
select pg_temp.ok('D  desligado: candidata no f3 também', public.servico_candidatar(current_setting('teste.f3')::uuid) = 'ok');
-- ligado de novo: a empresa não escolhe quem se candidatou antes sem documentos
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  dono liga de novo (voltar ao padrão)', public.cfg_param_padrao('cadastro.exigir_docs_para_pegar') = 'true'::jsonb);
select pg_temp.como('c1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  ligado: empresa não escolhe candidato antigo sem documentos',
  pg_temp.erro(format('select public.servico_escolher(%L, %L)', current_setting('teste.f1'), 'b1000000-0000-0000-0000-000000000001'))
  = 'Este motoboy ainda não enviou os documentos obrigatórios. Escolha outro.');
select pg_temp.ok('D  ligado: frete continua aberto com a candidatura ativa', (select s.status = 'aberto' and c.status = 'ativa'
  from public.servicos s join public.candidaturas c on c.servico_id = s.id where s.id = current_setting('teste.f1')::uuid));
insert into public.documentos (user_id, tipo, caminho) values ('b1000000-0000-0000-0000-000000000001', 'crlv', 'b1000000-0000-0000-0000-000000000001/crlv.pdf');
select pg_temp.ok('D  ligado: com os 3 documentos a empresa escolhe', public.servico_escolher(current_setting('teste.f1')::uuid, 'b1000000-0000-0000-0000-000000000001') = 'ok');
-- desligado: escolhe sem documentos (apagando o CRLV)
delete from public.documentos where user_id = 'b1000000-0000-0000-0000-000000000001' and tipo = 'crlv';
select pg_temp.ok('D  ligado: apagou o CRLV, a empresa não escolhe de novo',
  pg_temp.erro(format('select public.servico_escolher(%L, %L)', current_setting('teste.f3'), 'b1000000-0000-0000-0000-000000000001'))
  = 'Este motoboy ainda não enviou os documentos obrigatórios. Escolha outro.');
update public.servicos set status = 'cancelado' where id = current_setting('teste.f1')::uuid;   -- libera o motoboy (dado de teste)
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('cadastro.exigir_docs_para_pegar', 'false');
select pg_temp.como('c1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  desligado: a empresa escolhe sem documentos (como antes)',
  public.servico_escolher(current_setting('teste.f3')::uuid, 'b1000000-0000-0000-0000-000000000001') = 'ok');
-- agendado com os documentos e ligado: aceita
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('cadastro.exigir_docs_para_pegar', 'true');
update public.servicos set status = 'cancelado' where id = current_setting('teste.f3')::uuid;
insert into public.documentos (user_id, tipo, caminho) values ('b1000000-0000-0000-0000-000000000001', 'crlv', 'b1000000-0000-0000-0000-000000000001/crlv2.pdf');
select pg_temp.como('b1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  ligado: com os documentos o agendado é aceito', public.servico_candidatar(current_setting('teste.f2')::uuid) = 'aceito');
-- equipe pega sem documentos (igual a _cad_falta)
select set_config('teste.f4', (pg_temp.soltar(pg_temp.frete('moto', 2))).id::text, false);
select pg_temp.como('b1000000-0000-0000-0000-000000000003');
select pg_temp.ok('D  ligado: cadastro da equipe se candidata sem documentos', public.servico_candidatar(current_setting('teste.f4')::uuid) = 'ok');
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('D  resumo do dono: ligado, 1 sem documentos (o caminhão)',
  (select r->>'ligado' = 'true' and (r->>'aprovados')::int = 2 and (r->>'sem_docs')::int = 1 and (r->>'antt')::int = 1 and (r->>'crlv')::int = 1
     from (select public.dono_docs_pegar_resumo() r) x), public.dono_docs_pegar_resumo()::text);

-- ================================================================== 2. viagem só para moto
-- tabela de produção (prod_modelo): 1 entrega; 120 km com encaixe = viagem só na moto
create temp table casos (v text, km numeric, enc boolean, valor numeric, viagem boolean) on commit drop;
insert into casos values
 ('moto',60,false,90,false), ('moto',60,true,90,false), ('moto',120,false,180,false), ('moto',120,true,120,true),
 ('carro',60,false,180,false), ('carro',60,true,180,false), ('carro',120,false,360,false), ('carro',120,true,360,false),
 ('utilitario',60,false,240,false), ('utilitario',60,true,240,false), ('utilitario',120,false,420,false), ('utilitario',120,true,420,false),
 ('utilitario_medio',60,false,340,false), ('utilitario_medio',60,true,340,false), ('utilitario_medio',120,false,580,false), ('utilitario_medio',120,true,580,false),
 ('furgao',60,false,470,false), ('furgao',60,true,470,false), ('furgao',120,false,770,false), ('furgao',120,true,770,false),
 ('caminhao',60,false,360,false), ('caminhao',60,true,360,false), ('caminhao',120,false,720,false), ('caminhao',120,true,720,false);
grant select on casos to public;
create temp table res on commit drop as
  select c.*, s.valor sv, s.viagem sviag, s.aceita_encaixe senc, s.prazo_ate from casos c cross join lateral pg_temp.soltar(pg_temp.frete(c.v, c.km, 1, c.enc)) s;
select pg_temp.ok('V  ligado: 6 veículos × 60/120 km × com/sem encaixe = tabela (viagem só na moto de 120 km com encaixe)',
  (select count(*) = 24 and bool_and(sv = valor and sviag = viagem and senc = enc and (prazo_ate is not null) = viagem) from res),
  (select string_agg(format('%s %s km enc=%s: %s/%s', v, km, enc, sv, sviag), '; ') from res where not (sv = valor and sviag = viagem)));
select pg_temp.ok('V  ligado: Iveco/Master 120 km com encaixe sai pela tabela (R$ 770), não R$ 120',
  (select sv = 770 and not sviag from res where v = 'furgao' and km = 120 and enc));
select pg_temp.ok('V  ligado: moto 120 km com 2 entregas e encaixe continua recusada',
  pg_temp.erro($q$select pg_temp.soltar(pg_temp.frete('moto', 120, 2, true))$q$) = 'Viagem (acima de 90 km) com mais de uma entrega não pode ser encaixe');
select pg_temp.ok('V  ligado: carro/utilitário 120 km com 2 entregas aceitam encaixe, pela tabela',
  (select s.valor = 365 and not s.viagem and s.aceita_encaixe from pg_temp.soltar(pg_temp.frete('carro', 120, 2, true)) s)
  and (select s.valor = 430 and not s.viagem and s.aceita_encaixe from pg_temp.soltar(pg_temp.frete('utilitario', 120, 2, true)) s)
  and (select s.valor = 795 and not s.viagem from pg_temp.soltar(pg_temp.frete('furgao', 120, 2, true)) s));
select pg_temp.ok('V  ligado: sem mandar encaixe, moto 120 km vira viagem (padrão de antes) e carro não (padrão "não")',
  (select s.viagem and s.aceita_encaixe and s.valor = 120 from pg_temp.soltar(pg_temp.frete('moto', 120)) s)
  and (select not s.viagem and not s.aceita_encaixe and s.valor = 360 from pg_temp.soltar(pg_temp.frete('carro', 120)) s));
select pg_temp.ok('V  ligado: moto 95 km com encaixe = viagem R$ 95; carro 150 km com encaixe = tabela R$ 450',
  (select s.viagem and s.valor = 95 from pg_temp.soltar(pg_temp.frete('moto', 95, 1, true)) s)
  and (select not s.viagem and s.valor = 450 from pg_temp.soltar(pg_temp.frete('carro', 150, 1, true)) s));
-- desligado: como antes (todos)
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('V  dono desliga viagem.so_moto', public.cfg_param_salvar('viagem.so_moto', 'false') = 'false'::jsonb);
create temp table res2 on commit drop as
  select c.*, s.valor sv, s.viagem sviag from casos c cross join lateral pg_temp.soltar(pg_temp.frete(c.v, c.km, 1, c.enc)) s;
select pg_temp.ok('V  desligado: 120 km com encaixe vira viagem em todos (R$ 120), o resto igual',
  (select count(*) = 24 and bool_and(case when km = 120 and enc then sv = 120 and sviag else sv = valor and not sviag end) from res2),
  (select string_agg(format('%s %s km enc=%s: %s/%s', v, km, enc, sv, sviag), '; ') from res2));
select pg_temp.ok('V  desligado: carro 120 km com 2 entregas e encaixe é recusado (como antes)',
  pg_temp.erro($q$select pg_temp.soltar(pg_temp.frete('carro', 120, 2, true))$q$) = 'Viagem (acima de 90 km) com mais de uma entrega não pode ser encaixe');
select pg_temp.ok('V  desligado: carro sem mandar encaixe a 120 km vira viagem (padrão de antes)',
  (select s.viagem and s.valor = 120 from pg_temp.soltar(pg_temp.frete('carro', 120)) s));
select pg_temp.como('d1000000-0000-0000-0000-000000000001');
select pg_temp.ok('V  voltar ao padrão liga de novo', public.cfg_param_padrao('viagem.so_moto') = 'true'::jsonb);
select pg_temp.ok('V  ligado de novo: carro 120 km com encaixe pela tabela', (select not s.viagem and s.valor = 360 from pg_temp.soltar(pg_temp.frete('carro', 120, 1, true)) s));

-- ------------------------------------------------------------------ fim
select pg_temp.como(null);
do $$ begin
  if current_setting('teste.falhas', true) <> '' then raise exception 'decisoes-dono: FALHAS:%', current_setting('teste.falhas'); end if;
  raise notice 'decisoes-dono: TODOS OK';
end $$;
rollback;
