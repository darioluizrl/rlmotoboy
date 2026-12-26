-- testes/suporte.sql · Suporte como conversa de WhatsApp (99-suporte.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84 → … → 98 → 99:
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/suporte.sql
--  Tudo dentro de begin ... rollback. Cada linha "OK"/"FALHA" é um teste; com alguma FALHA termina com ERRO.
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
-- lista do painel (como o dono) → array de nomes na ordem
create function pg_temp.nomes(f text default 'todas', q text default null) returns text[] language sql as $$
  select coalesce(array_agg(x->>'nome' order by n), '{}') from jsonb_array_elements(public.suporte_painel(f, q, 100)->'conversas') with ordinality t(x, n) $$;
create function pg_temp.linha(nome text, f text default 'todas') returns jsonb language sql as $$
  select x from jsonb_array_elements(public.suporte_painel(f, null, 100)->'conversas') x where x->>'nome' = nome $$;
grant execute on all functions in schema pg_temp to public;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
-- dono, admin com suporte, admin sem suporte, motoboys A B D E G H, empresas C F
insert into auth.users (id, email) values
 ('d9900000-0000-0000-0000-000000000001', 'dono99@teste.invalid'),
 ('a9900000-0000-0000-0000-000000000001', 'adm99@teste.invalid'),
 ('a9900000-0000-0000-0000-000000000002', 'adm99b@teste.invalid'),
 ('b9900000-0000-0000-0000-00000000000a', 'mA@teste.invalid'), ('b9900000-0000-0000-0000-00000000000b', 'mB@teste.invalid'),
 ('b9900000-0000-0000-0000-00000000000d', 'mD@teste.invalid'), ('b9900000-0000-0000-0000-00000000000e', 'mE@teste.invalid'),
 ('b9900000-0000-0000-0000-000000000007', 'mG@teste.invalid'), ('b9900000-0000-0000-0000-000000000008', 'mH@teste.invalid'),
 ('c9900000-0000-0000-0000-00000000000c', 'eC@teste.invalid'), ('c9900000-0000-0000-0000-00000000000f', 'eF@teste.invalid');
insert into public.membros (user_id, email, papel, ativo, permissoes) values
 ('d9900000-0000-0000-0000-000000000001', 'dono99@teste.invalid', 'dono', true, '{}'),
 ('a9900000-0000-0000-0000-000000000001', 'adm99@teste.invalid', 'admin', true, '{"ver_ocorrencias":true}'),
 ('a9900000-0000-0000-0000-000000000002', 'adm99b@teste.invalid', 'admin', true, '{"ver_painel":true}');
insert into public.perfis (user_id, email, tipo, nome, documento, telefone, status, envia, recebe, veiculo, placa) values
 ('b9900000-0000-0000-0000-00000000000a', 'mA@teste.invalid', 'prestador', 'Moto A', '99000000001', '(11) 99000-0001', 'aprovado', false, true, 'moto', 'AAA9A01'),
 ('b9900000-0000-0000-0000-00000000000b', 'mB@teste.invalid', 'prestador', 'Moto B', '99000000002', '11990000002', 'aprovado', false, true, 'moto', 'AAA9A02'),
 ('b9900000-0000-0000-0000-00000000000d', 'mD@teste.invalid', 'prestador', 'Moto D', '99000000004', '11990000004', 'aprovado', false, true, 'moto', 'AAA9A04'),
 ('b9900000-0000-0000-0000-00000000000e', 'mE@teste.invalid', 'prestador', 'Moto E', '99000000005', '11990000005', 'aprovado', false, true, 'moto', 'AAA9A05'),
 ('b9900000-0000-0000-0000-000000000007', 'mG@teste.invalid', 'prestador', 'Moto G', '99000000007', '11990000007', 'aprovado', false, true, 'moto', 'AAA9A07'),
 ('b9900000-0000-0000-0000-000000000008', 'mH@teste.invalid', 'prestador', 'Moto H', '99000000008', '11990000008', 'aprovado', false, true, 'moto', 'AAA9A08'),
 ('c9900000-0000-0000-0000-00000000000c', 'eC@teste.invalid', 'contratante', 'Empresa C', '99000000003', '11990000003', 'aprovado', true, false, null, null),
 ('c9900000-0000-0000-0000-00000000000f', 'eF@teste.invalid', 'contratante', 'Empresa F', '99000000006', '11990000006', 'aprovado', true, false, null, null);
update public.perfis set marca_nome = 'Loja Fê' where user_id = 'c9900000-0000-0000-0000-00000000000f';
-- fretes: B pegou um agora (aceito); C tem um concluído há 3 dias sem pagamento (vencido)
set local session_replication_role = replica;
insert into public.servicos (criado_por, retirada, paradas, km, veiculo, valor, status, pego_por, criado_em, atualizado_em, concluido_em) values
 ('c9900000-0000-0000-0000-00000000000f', '{"e":"Rua A","la":-23.5,"lo":-46.6}', '[{"e":"Rua B","la":-23.51,"lo":-46.61}]', 3, 'moto', 20, 'aceito',
  'b9900000-0000-0000-0000-00000000000b', now() - interval '10 minutes', now() - interval '5 minutes', null),
 ('c9900000-0000-0000-0000-00000000000c', '{"e":"Rua A","la":-23.5,"lo":-46.6}', '[{"e":"Rua B","la":-23.51,"lo":-46.61}]', 3, 'moto', 20, 'concluido',
  'b9900000-0000-0000-0000-00000000000e', now() - interval '3 days', now() - interval '3 days', now() - interval '3 days');
set local session_replication_role = origin;
-- mensagens (o gatilho da 99 preenche a espera com a hora de cada uma)
insert into public.suporte_msgs (user_id, autor, de_admin, texto, criado_em) values
 ('b9900000-0000-0000-0000-00000000000a', 'b9900000-0000-0000-0000-00000000000a', false, 'Oi, preciso de ajuda', now() - interval '20 minutes'),
 ('b9900000-0000-0000-0000-00000000000a', 'b9900000-0000-0000-0000-00000000000a', false, 'Alguém aí?', now() - interval '18 minutes'),
 ('b9900000-0000-0000-0000-00000000000b', 'b9900000-0000-0000-0000-00000000000b', false, 'O cliente não atende', now() - interval '1 minute'),
 ('c9900000-0000-0000-0000-00000000000c', 'c9900000-0000-0000-0000-00000000000c', false, 'Por que estou bloqueada?', now() - interval '2 minutes'),
 ('b9900000-0000-0000-0000-00000000000d', 'b9900000-0000-0000-0000-00000000000d', false, 'Como troco meu PIX?', now() - interval '7 minutes'),
 ('b9900000-0000-0000-0000-00000000000e', 'b9900000-0000-0000-0000-00000000000e', false, 'Bom dia', now() - interval '30 seconds'),
 ('c9900000-0000-0000-0000-00000000000f', 'c9900000-0000-0000-0000-00000000000f', false, 'Obrigada', now() - interval '40 minutes'),
 ('c9900000-0000-0000-0000-00000000000f', 'd9900000-0000-0000-0000-000000000001', true, 'De nada!', now() - interval '39 minutes'),
 ('b9900000-0000-0000-0000-000000000007', 'b9900000-0000-0000-0000-000000000007', false, 'Não recebi o PIX do frete de ontem', now() - interval '1 minute');
-- H está com o app aberto agora e nunca falou com o suporte; A está online também
update public.perfis set visto_em = now() - interval '30 seconds' where user_id in ('b9900000-0000-0000-0000-000000000008', 'b9900000-0000-0000-0000-00000000000a');
update public.perfis set visto_em = now() - interval '10 minutes' where user_id = 'b9900000-0000-0000-0000-00000000000d';

-- ------------------------------------------------------------------ segurança
do $$ declare r text; q text;
begin
  foreach q in array array['select public.suporte_painel()', 'select public.suporte_cabecalho(''b9900000-0000-0000-0000-00000000000a'')',
                           'select public.suporte_marcar(''b9900000-0000-0000-0000-00000000000a'', true, null)'] loop
    perform pg_temp.como('b9900000-0000-0000-0000-00000000000a'); set local role authenticated; r := pg_temp.erro(q); reset role;
    perform pg_temp.ok('S  motoboy barrado: ' || left(q, 40), r like '%permissão%', r);
    perform pg_temp.como('c9900000-0000-0000-0000-00000000000c'); set local role authenticated; r := pg_temp.erro(q); reset role;
    perform pg_temp.ok('S  empresa barrada: ' || left(q, 40), r like '%permissão%', r);
    perform pg_temp.como('a9900000-0000-0000-0000-000000000002'); set local role authenticated; r := pg_temp.erro(q); reset role;
    perform pg_temp.ok('S  admin sem permissão de suporte barrado: ' || left(q, 30), r like '%permissão%', r);
    perform pg_temp.como(null); set local role anon; r := pg_temp.erro(q); reset role;
    perform pg_temp.ok('S  anônimo barrado: ' || left(q, 40), r like '%permission denied%' or r like '%permissão%', r);
  end loop;
  perform pg_temp.como('a9900000-0000-0000-0000-000000000001'); set local role authenticated;
  r := pg_temp.erro('select public.suporte_painel()'); reset role;
  perform pg_temp.ok('S  admin com permissão de suporte (ver_ocorrencias) usa', r is null, r);
  -- tabelas novas: espera fechada para todos; marcas só para dono/admin de suporte (RLS)
  perform pg_temp.como('a9900000-0000-0000-0000-000000000001'); set local role authenticated;
  r := pg_temp.erro('select count(*) from public.suporte_espera'); reset role;
  perform pg_temp.ok('S  suporte_espera fechada até para o admin (só pelas funções)', r like '%permission denied%', r);
  perform pg_temp.como('b9900000-0000-0000-0000-00000000000a'); set local role authenticated;
  r := pg_temp.erro('insert into public.suporte_marcas (user_id, fixada) values (''b9900000-0000-0000-0000-00000000000a'', true)'); reset role;
  perform pg_temp.ok('S  motoboy não grava em suporte_marcas (RLS)', r like '%row-level security%', r);
  perform pg_temp.como(null); set local role anon;
  r := pg_temp.erro('select count(*) from public.suporte_marcas'); reset role;
  perform pg_temp.ok('S  anônimo não lê suporte_marcas', r like '%permission denied%', r);
  perform pg_temp.como('a9900000-0000-0000-0000-000000000001'); set local role authenticated;
  r := pg_temp.erro('insert into public.suporte_marcas (user_id, fixada) values (''b9900000-0000-0000-0000-00000000000e'', false)'); reset role;
  perform pg_temp.ok('S  admin de suporte grava em suporte_marcas (RLS)', r is null, r);
  delete from public.suporte_marcas;
end $$;

-- ------------------------------------------------------------------ prioridades e ordem
select pg_temp.como('d9900000-0000-0000-0000-000000000001');
select pg_temp.ok('P  ordem: urgentes (mais espera primeiro), alta, normal, respondida',
  pg_temp.nomes() = array['Moto A','Moto B','Moto G','Moto D','Empresa C','Moto E','Loja Fê'], pg_temp.nomes()::text);
select pg_temp.ok('P  A espera há 20 min → urgente "Esperando há 20 min"', (select x->>'prioridade' = 'urgente' and x->>'motivo' = 'Esperando há 20 min' and (x->>'espera_min')::int = 20 from pg_temp.linha('Moto A') x));
select pg_temp.ok('P  B com frete aceito agora → urgente "Frete #N aceito"', (select x->>'prioridade' = 'urgente' and x->>'motivo' like 'Frete #% aceito' and x->>'frete_numero' is not null from pg_temp.linha('Moto B') x), pg_temp.linha('Moto B')::text);
select pg_temp.ok('P  G escreveu "não recebi" → urgente', (select x->>'prioridade' = 'urgente' and x->>'motivo' = 'Disse que não recebeu' from pg_temp.linha('Moto G') x));
select pg_temp.ok('P  D espera há 7 min → alta', (select x->>'prioridade' = 'alta' and x->>'motivo' = 'Esperando há 7 min' from pg_temp.linha('Moto D') x));
select pg_temp.ok('P  C empresa com pagamento vencido → alta', (select x->>'prioridade' = 'alta' and (x->>'pag_vencido')::boolean and x->>'motivo' = 'Pagamento vencido (bloqueada)' from pg_temp.linha('Empresa C') x));
select pg_temp.ok('P  E mensagem de agora → normal "Mensagem nova"', (select x->>'prioridade' = 'normal' and x->>'motivo' = 'Mensagem nova' from pg_temp.linha('Moto E') x));
select pg_temp.ok('P  F respondida (nome da marca)', (select x->>'prioridade' = 'respondida' and x->>'espera_desde' is null and x->>'ultima' = 'De nada!' and (x->>'ultima_admin')::boolean from pg_temp.linha('Loja Fê') x));
select pg_temp.ok('P  não lidas contadas', (select (x->>'nao_lidas')::int = 2 from pg_temp.linha('Moto A') x));
select pg_temp.ok('P  contagens das abas', (select c = '{"todas":7,"nao_respondidas":6,"urgentes":3,"motoboys":5,"empresas":2,"nao_lidas":7,"online":2}'::jsonb
  from (select public.suporte_painel()->'contagens' c) t), (select public.suporte_painel()->>'contagens'));
select pg_temp.ok('P  limites vêm dos parâmetros (5 e 15)', (select public.suporte_painel()->'limites' = '{"alta":5,"urgente":15}'::jsonb));

-- filtros
select pg_temp.ok('F  não respondidas', pg_temp.nomes('nao_respondidas') = array['Moto A','Moto B','Moto G','Moto D','Empresa C','Moto E']);
select pg_temp.ok('F  urgentes', pg_temp.nomes('urgentes') = array['Moto A','Moto B','Moto G']);
select pg_temp.ok('F  motoboys', pg_temp.nomes('motoboys') = array['Moto A','Moto B','Moto G','Moto D','Moto E']);
select pg_temp.ok('F  empresas', pg_temp.nomes('empresas') = array['Empresa C','Loja Fê']);
select pg_temp.ok('F  online: A (com conversa) e H (sem conversa); D visto há 10 min fica fora', pg_temp.nomes('online') = array['Moto A','Moto H'], pg_temp.nomes('online')::text);
select pg_temp.ok('F  online: H sem conversa ainda', (select not (x->>'tem_conversa')::boolean and (x->>'online')::boolean and x->>'prioridade' = 'nenhuma' and x->>'motivo' = 'Sem conversa ainda' from pg_temp.linha('Moto H', 'online') x));
select pg_temp.ok('F  filtro inválido recusado', pg_temp.erro('select public.suporte_painel(''xyz'')') = 'Filtro inválido');
select pg_temp.ok('F  busca por nome acha quem não tem conversa', pg_temp.nomes('todas', 'moto h') = array['Moto H']);
select pg_temp.ok('F  busca por telefone (só dígitos)', pg_temp.nomes('todas', '99000-0001') = array['Moto A'] and pg_temp.nomes('todas', '0000004') = array['Moto D']);
select pg_temp.ok('F  busca por marca', pg_temp.nomes('todas', 'loja fê') = array['Loja Fê']);

-- parâmetro do Painel do dono muda o limite
select public.cfg_param_salvar('suporte.min_alta', '10'::jsonb, 'teste');
select pg_temp.ok('C  min_alta = 10 → D (7 min) vira normal', (select x->>'prioridade' = 'normal' from pg_temp.linha('Moto D') x));
select public.cfg_param_salvar('suporte.min_urgente', '30'::jsonb, 'teste');
select pg_temp.ok('C  min_urgente = 30 → A (20 min) vira alta', (select x->>'prioridade' = 'alta' from pg_temp.linha('Moto A') x));
select pg_temp.ok('C  parâmetro fora da faixa recusado', pg_temp.erro('select public.cfg_param_salvar(''suporte.min_alta'', ''0''::jsonb)') is not null);
select pg_temp.ok('C  parâmetros no cfg_painel (grupo suporte, avançado)', (select count(*) = 2 from jsonb_array_elements(public.cfg_painel()->'parametros') x where x->>'grupo' = 'suporte' and x->>'nivel' = 'avancado'));
select public.cfg_param_salvar('suporte.min_alta', '5'::jsonb); select public.cfg_param_salvar('suporte.min_urgente', '15'::jsonb);

-- ------------------------------------------------------------------ espera, resposta, fixar, resolver
select public.suporte_assumir('b9900000-0000-0000-0000-00000000000d');
select pg_temp.ok('E  abrir a conversa (mensagem de sistema) não conta como resposta', (select x->>'prioridade' = 'alta' and x->>'ultima' = 'Como troco meu PIX?' from pg_temp.linha('Moto D') x));
select public.suporte_enviar('Vá em Minha conta › PIX', 'b9900000-0000-0000-0000-00000000000d');
select pg_temp.ok('E  resposta do admin tira da espera', (select x->>'prioridade' = 'respondida' and x->>'espera_desde' is null from pg_temp.linha('Moto D') x));
select pg_temp.como('b9900000-0000-0000-0000-00000000000d');
select public.suporte_enviar('Obrigado, achei');
select pg_temp.como('d9900000-0000-0000-0000-000000000001');
select pg_temp.ok('E  nova mensagem do usuário volta para a espera (desde a nova)', (select x->>'prioridade' = 'normal' and (x->>'espera_min')::int = 0 from pg_temp.linha('Moto D') x));
-- visto: D ainda não leu a resposta; depois de abrir a conversa no app, lidas_ate cobre a resposta
select pg_temp.ok('V  resposta ainda não vista', (public.suporte_cabecalho('b9900000-0000-0000-0000-00000000000d')->>'lidas_ate')::bigint = 0);
select pg_temp.como('b9900000-0000-0000-0000-00000000000d'); select count(*) from public.suporte_listar(null, 0);
select pg_temp.como('d9900000-0000-0000-0000-000000000001');
select pg_temp.ok('V  depois que o usuário abre, lidas_ate = id da resposta', (public.suporte_cabecalho('b9900000-0000-0000-0000-00000000000d')->>'lidas_ate')::bigint
  = (select max(id) from public.suporte_msgs where user_id = 'b9900000-0000-0000-0000-00000000000d' and de_admin and tipo = 'texto'));
select pg_temp.ok('H  cabeçalho: telefone, frete e online', (select c->>'telefone' = '11990000002' and jsonb_array_length(c->'fretes') = 1 and c->'fretes'->0->>'papel' = 'pegou'
  and not (c->>'online')::boolean from (select public.suporte_cabecalho('b9900000-0000-0000-0000-00000000000b') c) t));
select pg_temp.ok('H  cabeçalho de quem não tem cadastro: erro', pg_temp.erro('select public.suporte_cabecalho(''d9900000-0000-0000-0000-000000000001'')') = 'Cadastro não encontrado');

select public.suporte_marcar('c9900000-0000-0000-0000-00000000000f', true, null);
select pg_temp.ok('M  fixada vai para o topo', (pg_temp.nomes())[1] = 'Loja Fê' and (select (x->>'fixada')::boolean from pg_temp.linha('Loja Fê') x));
select pg_temp.ok('M  cabeçalho diz quem fixou', public.suporte_cabecalho('c9900000-0000-0000-0000-00000000000f')->>'fixada_por' = 'dono99');
select public.suporte_marcar('c9900000-0000-0000-0000-00000000000f', false, null);
select pg_temp.ok('M  desafixada volta ao lugar', (pg_temp.nomes())[1] = 'Moto A');
select public.suporte_marcar('b9900000-0000-0000-0000-00000000000a', null, true);
select pg_temp.ok('M  resolvida: sai da espera, zera não lidas, motivo "Resolvida"', (select x->>'prioridade' = 'respondida' and x->>'motivo' = 'Resolvida' and (x->>'nao_lidas')::int = 0 from pg_temp.linha('Moto A') x));
select pg_temp.ok('M  resolvida some de "Não respondidas"', not ('Moto A' = any(pg_temp.nomes('nao_respondidas'))));
select public.suporte_marcar('b9900000-0000-0000-0000-00000000000a', null, false);
select pg_temp.ok('M  reabrir volta a esperar desde a 1ª mensagem sem resposta', (select x->>'prioridade' = 'urgente' and (x->>'espera_min')::int = 20 from pg_temp.linha('Moto A') x));
select public.suporte_marcar('b9900000-0000-0000-0000-00000000000a', null, true);
select pg_temp.como('b9900000-0000-0000-0000-00000000000a'); select public.suporte_enviar('Voltei, outra dúvida');
select pg_temp.como('d9900000-0000-0000-0000-000000000001');
select pg_temp.ok('M  resolvida + mensagem nova → volta para a fila', (select x->>'prioridade' = 'normal' and x->>'motivo' = 'Mensagem nova' from pg_temp.linha('Moto A') x));
select pg_temp.ok('M  marcar sem nada para mudar: erro', pg_temp.erro('select public.suporte_marcar(''b9900000-0000-0000-0000-00000000000a'')') = 'Nada para mudar');

-- conversa nova a partir de "Online agora": a 1ª mensagem do admin cria a conversa (suporte_enviar de sempre)
select public.suporte_enviar('Oi! Tudo certo por aí?', 'b9900000-0000-0000-0000-000000000008');
select pg_temp.ok('O  1ª mensagem do admin cria a conversa (respondida, sem espera)', (select (x->>'tem_conversa')::boolean and x->>'prioridade' = 'respondida' from pg_temp.linha('Moto H') x));

-- ------------------------------------------------------------------ funções antigas iguais
select pg_temp.ok('A  suporte_conversas: mesmas colunas', pg_get_function_result('public.suporte_conversas()'::regprocedure)
  = 'TABLE(user_id uuid, nome text, tipo text, status text, telefone text, ultima text, ultima_em timestamp with time zone, ultima_admin boolean, nao_lidas bigint)');
select pg_temp.ok('A  suporte_listar: mesmas colunas', pg_get_function_result('public.suporte_listar(uuid,bigint)'::regprocedure)
  = 'TABLE(id bigint, de_admin boolean, texto text, criado_em timestamp with time zone, tipo text, midia text, atendente text)');
select pg_temp.ok('A  suporte_conversas continua funcionando', (select count(*) from public.suporte_conversas()) = 8);
select pg_temp.ok('A  suporte_nao_lidas continua funcionando', public.suporte_nao_lidas() >= 1);

-- ------------------------------------------------------------------ resultado
do $$
begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DO SUPORTE COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DO SUPORTE PASSARAM';
end $$;
rollback;
