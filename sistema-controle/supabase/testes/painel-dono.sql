-- testes/painel-dono.sql · Painel do dono (97-painel-dono.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84 → 93 → 95 → 96 → 97 (a 98 pode ou não estar):
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/painel-dono.sql
--  Tudo dentro de begin ... rollback. Cada linha "OK"/"FALHA" é um teste; com alguma FALHA termina com ERRO.
--  Sem a 97: falha logo (cfg_painel não existe). Com a 97: tudo OK.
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
-- frete simples para a loja soltar (p_extra, nº de paradas, km, agendado_para)
create function pg_temp.frete(p_extra numeric default 0, p_np int default 1, p_km numeric default 2, p_ag timestamptz default null) returns jsonb
language sql as $$
  select jsonb_build_object(
    'retirada', jsonb_build_object('e','Rua Teste A, 100 - Centro','la',-23.5500,'lo',-46.6300),
    'paradas', (select jsonb_agg(jsonb_build_object('e','Rua Teste B, '||g||'00 - Centro','la',-23.5600,'lo',-46.6400,'t','entrega')) from generate_series(1, p_np) g),
    'km', p_km, 'minutos', 10, 'veiculo', 'moto', 'forma_pag', 'pix', 'extra', p_extra, 'agendado_para', p_ag)
$$;
grant execute on all functions in schema pg_temp to public;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
-- dono, admin, motoboy, empresa (loja), 2 cadastros para bloquear, 2 e-mails para convite
insert into auth.users (id, email) values
 ('d9400000-0000-0000-0000-000000000001', 'dono94@teste.invalid'),
 ('a9400000-0000-0000-0000-000000000001', 'adm94@teste.invalid'),
 ('b9400000-0000-0000-0000-000000000001', 'moto94@teste.invalid'),
 ('c9400000-0000-0000-0000-000000000001', 'loja94@teste.invalid'),
 ('e9400000-0000-0000-0000-000000000001', 'alvo1@teste.invalid'),
 ('e9400000-0000-0000-0000-000000000002', 'alvo2@teste.invalid'),
 ('f9400000-0000-0000-0000-000000000001', 'conv1@teste.invalid'),
 ('f9400000-0000-0000-0000-000000000002', 'conv2@teste.invalid');
insert into public.membros (user_id, email, papel, ativo, permissoes) values
 ('d9400000-0000-0000-0000-000000000001', 'dono94@teste.invalid', 'dono', true, '{}'),
 ('a9400000-0000-0000-0000-000000000001', 'adm94@teste.invalid', 'admin', true, '{"ver_painel":true}'),
 ('b9400000-0000-0000-0000-000000000001', 'moto94@teste.invalid', 'prestador', true, '{}'),
 ('c9400000-0000-0000-0000-000000000001', 'loja94@teste.invalid', 'contratante', true, '{}'),
 ('e9400000-0000-0000-0000-000000000001', 'alvo1@teste.invalid', 'contratante', true, '{}'),
 ('e9400000-0000-0000-0000-000000000002', 'alvo2@teste.invalid', 'contratante', true, '{}');
insert into public.perfis (user_id, email, tipo, nome, documento, telefone, status, envia, recebe, veiculo, placa, disponivel, quer_veiculos,
                           pix_tipo, pix_chave, pix_nome, pix_banco) values
 ('c9400000-0000-0000-0000-000000000001', 'loja94@teste.invalid', 'contratante', 'Loja 94', '00000000941', '11900000941', 'aprovado', true, false, null, null, false, null,
  'email', 'loja94@teste.invalid', 'Loja 94 Ltda', 'Banco X'),
 ('b9400000-0000-0000-0000-000000000001', 'moto94@teste.invalid', 'prestador', 'Moto 94', '00000000942', '11900000942', 'aprovado', false, true, 'moto', 'ABC9D41', true, '{moto}',
  'email', 'moto94@teste.invalid', 'Moto 94 Silva', 'Banco Y'),
 ('e9400000-0000-0000-0000-000000000001', 'alvo1@teste.invalid', 'contratante', 'Alvo 1', '00000000943', '11900000943', 'aprovado', true, false, null, null, false, null, null, null, null, null),
 ('e9400000-0000-0000-0000-000000000002', 'alvo2@teste.invalid', 'contratante', 'Alvo 2', '00000000944', '11900000944', 'aprovado', true, false, null, null, false, null, null, null, null, null);
-- cobrança de créditos desligada e permissões do admin ligadas (o teste é das regras novas)
update public.config_sistema set valor = valor || '{"cobrar": false, "taxa_desloc": 17, "recarga_minima": 10}' where chave = 'creditos';
update public.config_sistema set valor = '{"admin_bloquear": true, "admin_excluir": true}' where chave = 'permissoes';
insert into public.localizacoes (user_id, lat, lon) values ('b9400000-0000-0000-0000-000000000001', -23.5500, -46.6300) on conflict do nothing;

select pg_temp.ok('C  carga: 16 parâmetros do contrato', (select count(*) from public.cfg_parametros where chave in (
  'operacao.pausar_fretes','operacao.mensagem_pausa','aviso.faixa_ligada','aviso.faixa_texto','cancelamento.taxa_deslocamento',
  'pagamento.horas_baixa_motoboy','bloqueio.dias_permitidos','convite.dias_validade','frete.extra_maximo','frete.max_paradas',
  'agenda.dias_maximo','viagem.km_minimo','viagem.valor_km','viagem.prazo_hora','alertas.sem_candidato_min','comunicados.dono_publica_direto')) = 16);
select pg_temp.ok('C  padrões = comportamento de hoje', (select jsonb_object_agg(chave, valor) from public.cfg_parametros where chave <> 'cancelamento.taxa_deslocamento' and grupo <> 'suporte'
                                                 and chave not in ('cadastro.exigir_docs_para_pegar', 'viagem.so_moto'))   -- 100: em decisoes-dono.sql
  = '{"operacao.pausar_fretes":false,"operacao.mensagem_pausa":"Novos fretes estão pausados no momento. Tente de novo mais tarde.","aviso.faixa_ligada":false,
      "aviso.faixa_texto":"","pagamento.horas_baixa_motoboy":48,"bloqueio.dias_permitidos":[1,3,7],"convite.dias_validade":30,"frete.extra_maximo":100,
      "frete.max_paradas":20,"agenda.dias_maximo":60,"viagem.km_minimo":90,"viagem.valor_km":1,"viagem.prazo_hora":18,"alertas.sem_candidato_min":10,
      "comunicados.dono_publica_direto":false}'::jsonb,
  (select jsonb_object_agg(chave, valor)::text from public.cfg_parametros));
select pg_temp.ok('C  RLS ligado nas tabelas novas', (select bool_and(relrowsecurity) from pg_class where oid in ('public.cfg_parametros'::regclass, 'public.cfg_historico'::regclass)));

-- ================================================================== ACESSO: só o dono
do $$
declare u text; q text; r text; nome text;
begin
  foreach u in array array['a9400000-0000-0000-0000-000000000001','b9400000-0000-0000-0000-000000000001','c9400000-0000-0000-0000-000000000001'] loop
    nome := case left(u,1) when 'a' then 'admin' when 'b' then 'motoboy' else 'empresa' end;
    foreach q in array array['select public.cfg_painel()', $q$select public.cfg_param_salvar('frete.max_paradas', '25')$q$,
                             $q$select public.cfg_param_padrao('frete.max_paradas')$q$, 'select public.cfg_historico_listar()',
                             'select public.cfg_voltar(1)', $q$select public.cfg_salvar('espera', '{"minutos_gratis":5,"valor_minuto":1}')$q$] loop
      perform pg_temp.como(u); set local role authenticated;
      r := pg_temp.erro(q); reset role;
      perform pg_temp.ok(format('A  %s NÃO executa %s', nome, split_part(split_part(q, 'public.', 2), '(', 1)), r ~ 'Apenas o dono', r);
    end loop;
  end loop;
  foreach q in array array['select public.cfg_painel()', $q$select public.cfg_param_salvar('frete.max_paradas', '25')$q$,
                           $q$select public.cfg_param_padrao('frete.max_paradas')$q$, 'select public.cfg_historico_listar()',
                           'select public.cfg_voltar(1)', $q$select public.cfg_salvar('espera', '{"minutos_gratis":5,"valor_minuto":1}')$q$] loop
    perform pg_temp.como(null); set local role anon;
    r := pg_temp.erro(q); reset role;
    perform pg_temp.ok(format('A  anon NÃO executa %s', split_part(split_part(q, 'public.', 2), '(', 1)), r ~ 'permission denied', r);
  end loop;
  -- tabelas novas: ninguém lê direto (nem o dono) — só service_role
  foreach u in array array['d9400000-0000-0000-0000-000000000001','a9400000-0000-0000-0000-000000000001','b9400000-0000-0000-0000-000000000001','c9400000-0000-0000-0000-000000000001'] loop
    perform pg_temp.como(u); set local role authenticated;
    r := coalesce(pg_temp.erro('select count(*) from public.cfg_parametros'), '') || ' / ' || coalesce(pg_temp.erro('select count(*) from public.cfg_historico'), '')
         || ' / ' || coalesce(pg_temp.erro($q$update public.cfg_parametros set valor = '1' where chave = 'frete.max_paradas'$q$), '');
    reset role;
    perform pg_temp.ok('A  ' || u || ' NÃO lê/grava cfg_parametros nem cfg_historico direto', r ~ '^permission denied.* / permission denied.* / permission denied', r);
  end loop;
  perform pg_temp.como(null); set local role anon;
  r := coalesce(pg_temp.erro('select count(*) from public.cfg_parametros'), '') || ' / ' || coalesce(pg_temp.erro('select count(*) from public.cfg_historico'), '');
  reset role;
  perform pg_temp.ok('A  anon NÃO lê cfg_parametros nem cfg_historico', r ~ '^permission denied.* / permission denied', r);
  set local role service_role;
  r := pg_temp.erro('select count(*) from public.cfg_parametros'); reset role;
  perform pg_temp.ok('N  service_role lê cfg_parametros', r is null, r);
  -- funções internas fechadas
  perform pg_temp.como('d9400000-0000-0000-0000-000000000001'); set local role authenticated;
  r := coalesce(pg_temp.erro($q$select public._p('frete.max_paradas', 1)$q$), '') || ' / ' || coalesce(pg_temp.erro($q$select public._cfg_param_gravar('frete.max_paradas','5','salvar',null)$q$), '')
       || ' / ' || coalesce(pg_temp.erro($q$select public._cfg_salvar_int('espera','{"minutos_gratis":5,"valor_minuto":1}','salvar',null)$q$), '');
  reset role;
  perform pg_temp.ok('A  internas (_p, _cfg_param_gravar, _cfg_salvar_int) fechadas até para o dono', r ~ '^permission denied.* / permission denied.* / permission denied', r);
end $$;

-- dono grava o mapa (para o teste de leitura) e lê o painel
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('N  dono salva mapa (pk.)', public.cfg_salvar('mapa', '{"token":"pk.TESTE94"}') = 'ok');
select pg_temp.ok('N  dono lê cfg_painel (parametros, regras, historico_n)',
  (select jsonb_array_length(r->'parametros') >= 16 and r->'regras' ? 'creditos' and r->'regras'->'creditos' ? 'em' and (r->>'historico_n')::int >= 1
     and (r->'parametros'->0) ?& array['chave','grupo','nivel','tipo','valor','padrao','minimo','maximo','unidade','publico','rotulo','ajuda','atualizado_em']
   from (select public.cfg_painel() r) x));
reset role;

-- leitura de config_sistema
set role authenticated; select pg_temp.como('b9400000-0000-0000-0000-000000000001');   -- motoboy
select pg_temp.ok('A  motoboy NÃO lê permissoes nem limpeza', not exists (select 1 from public.config_sistema where chave in ('permissoes','limpeza')));
select pg_temp.ok('N  motoboy lê creditos, tabela_oficial, mapa, espera, distribuicao, veiculos',
  (select count(*) from public.config_sistema where chave in ('creditos','tabela_oficial','mapa','espera','distribuicao','veiculos')) = 6);
select pg_temp.ok('N  motoboy chama cfg_publico (só públicos)', (select r ? 'operacao.pausar_fretes' and r ? 'frete.extra_maximo' and r ? 'bloqueio.dias_permitidos'
  and r ? 'pagamento.horas_baixa_motoboy' and not r ? 'comunicados.dono_publica_direto' and not r ? 'alertas.sem_candidato_min'
  and not r ? 'convite.dias_validade' from (select public.cfg_publico() r) x));
select pg_temp.como('c9400000-0000-0000-0000-000000000001');                          -- empresa
select pg_temp.ok('A  empresa NÃO lê permissoes nem limpeza', not exists (select 1 from public.config_sistema where chave in ('permissoes','limpeza')));
select pg_temp.ok('N  empresa lê tabela_oficial', exists (select 1 from public.config_sistema where chave = 'tabela_oficial'));
select pg_temp.como('a9400000-0000-0000-0000-000000000001');                          -- admin
select pg_temp.ok('N  admin lê permissoes e limpeza', (select count(*) from public.config_sistema where chave in ('permissoes','limpeza')) = 2);
reset role;
set role anon; select pg_temp.como(null);
select pg_temp.ok('N  anon chama cfg_publico', public.cfg_publico() ? 'viagem.valor_km');
select pg_temp.ok('A  anon NÃO lê config_sistema', not exists (select 1 from public.config_sistema));
reset role;
do $$
declare u text; r text;
begin
  foreach u in array array['d9400000-0000-0000-0000-000000000001','a9400000-0000-0000-0000-000000000001','b9400000-0000-0000-0000-000000000001','c9400000-0000-0000-0000-000000000001', null] loop
    perform pg_temp.como(u);
    if u is null then set local role anon; else set local role authenticated; end if;
    r := coalesce(pg_temp.erro($q$update public.config_sistema set valor = valor where chave = 'espera'$q$), 'passou') || ' / '
      || coalesce(pg_temp.erro($q$insert into public.config_sistema (chave, valor) values ('fotos', '{}')$q$), 'passou') || ' / '
      || coalesce(pg_temp.erro($q$delete from public.config_sistema where chave = 'espera'$q$), 'passou');
    reset role;
    perform pg_temp.ok('A  ' || coalesce(u, 'anon') || ' NÃO grava direto em config_sistema', r ~ '^permission denied.* / permission denied.* / permission denied', r);
  end loop;
end $$;

-- ================================================================== VALIDAÇÕES (dono)
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('V  fora da faixa: mensagem com rótulo e faixa',
  pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', '31')$q$) = '"Máximo de entregas por frete" precisa ficar entre 1 e 30',
  pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', '31')$q$));
select pg_temp.ok('V  faixa com decimal (0,1 a 20)', pg_temp.erro($q$select public.cfg_param_salvar('viagem.valor_km', '0.05')$q$) = '"Preço da viagem por km" precisa ficar entre 0,1 e 20');
select pg_temp.ok('V  texto onde vai número', pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', '"abc"')$q$) = '"Máximo de entregas por frete" precisa ser um número');
select pg_temp.ok('V  inteiro com decimal', pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', '2.5')$q$) = '"Máximo de entregas por frete" precisa ser um número inteiro');
select pg_temp.ok('V  vazio / nulo', pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', '""')$q$) = 'Preencha "Máximo de entregas por frete"'
  and pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', 'null')$q$) = 'Preencha "Máximo de entregas por frete"'
  and pg_temp.erro($q$select public.cfg_param_salvar('frete.max_paradas', null)$q$) = 'Preencha "Máximo de entregas por frete"');
select pg_temp.ok('V  número em texto com vírgula vira número', public.cfg_param_salvar('viagem.valor_km', '"1,5"') = '1.5'::jsonb);
select pg_temp.ok('V  sim/não', pg_temp.erro($q$select public.cfg_param_salvar('operacao.pausar_fretes', '1')$q$) = '"Pausar novos fretes" é sim ou não');
select pg_temp.ok('V  texto com mínimo 0 aceita vazio', public.cfg_param_salvar('aviso.faixa_texto', '""') = '""'::jsonb);
select pg_temp.ok('V  texto com mínimo 1 recusa vazio', pg_temp.erro($q$select public.cfg_param_salvar('operacao.mensagem_pausa', '"  "')$q$) = 'Preencha "Mensagem da pausa"');
select pg_temp.ok('V  texto longo demais', pg_temp.erro(format('select public.cfg_param_salvar(%L, %L)', 'aviso.faixa_texto', to_jsonb(repeat('x', 201)))) = '"Texto da faixa de aviso" pode ter no máximo 200 letras');
select pg_temp.ok('V  texto: número no lugar', pg_temp.erro($q$select public.cfg_param_salvar('aviso.faixa_texto', '5')$q$) = '"Texto da faixa de aviso" precisa ser um texto');
select pg_temp.ok('V  lista: item fora da faixa', pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '[0,3]')$q$) = 'Cada valor de "Prazos de bloqueio permitidos" precisa ser um número inteiro entre 1 e 90');
select pg_temp.ok('V  lista: item 91 e item decimal', pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '[91]')$q$) like 'Cada valor%'
  and pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '[1.5]')$q$) like 'Cada valor%');
select pg_temp.ok('V  lista: item texto', pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '["a"]')$q$) = 'Cada valor de "Prazos de bloqueio permitidos" precisa ser um número');
select pg_temp.ok('V  lista: vazia e grande demais', pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '[]')$q$) = '"Prazos de bloqueio permitidos" precisa ter de 1 a 5 opções'
  and pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '[1,2,3,4,5,6]')$q$) = '"Prazos de bloqueio permitidos" precisa ter de 1 a 5 opções');
select pg_temp.ok('V  lista: não é lista', pg_temp.erro($q$select public.cfg_param_salvar('bloqueio.dias_permitidos', '3')$q$) = '"Prazos de bloqueio permitidos" precisa ser uma lista de números');
select pg_temp.ok('V  lista: ordena e tira repetidos', public.cfg_param_salvar('bloqueio.dias_permitidos', '[7,2,2,"3"]') = '[2,3,7]'::jsonb);
select pg_temp.ok('V  chave desconhecida', pg_temp.erro($q$select public.cfg_param_salvar('nao.existe', '1')$q$) = 'Configuração desconhecida'
  and pg_temp.erro($q$select public.cfg_param_padrao('nao.existe')$q$) = 'Configuração desconhecida');

-- voltar ao padrão
select public.cfg_param_salvar('frete.max_paradas', '25');
select pg_temp.ok('P  cfg_param_padrao volta ao padrão', public.cfg_param_padrao('frete.max_paradas') = '20'::jsonb
  and public.cfg_param_padrao('bloqueio.dias_permitidos') = '[1,3,7]'::jsonb and public.cfg_param_padrao('viagem.valor_km') = '1'::jsonb);

-- histórico
select public.cfg_param_salvar('frete.max_paradas', '25', 'teste do histórico');
select set_config('teste.h', (public.cfg_historico_listar('frete.max_paradas', 1)->0)::text, false);
select pg_temp.ok('H  histórico grava antes/depois/quem/e-mail/ação/motivo',
  (select h->'antes' = '20' and h->'depois' = '25' and h->>'por' = 'd9400000-0000-0000-0000-000000000001' and h->>'por_email' = 'dono94@teste.invalid'
          and h->>'acao' = 'salvar' and h->>'motivo' = 'teste do histórico' and h->>'origem' = 'cfg_parametros' and h ? 'em' and h ? 'id'
   from (select current_setting('teste.h')::jsonb h) x), current_setting('teste.h'));
select pg_temp.ok('H  cfg_voltar responde ok', public.cfg_voltar((current_setting('teste.h')::jsonb->>'id')::bigint) = 'ok');
select pg_temp.ok('H  cfg_voltar desfaz', (select valor from public.cfg_painel() r, jsonb_to_recordset(r->'parametros') as p(chave text, valor jsonb) where chave = 'frete.max_paradas') = '20'::jsonb);
select pg_temp.ok('H  voltar fica no histórico (ação voltar, motivo "voltar #id")',
  (select h->>'acao' = 'voltar' and h->>'motivo' = 'voltar #' || (current_setting('teste.h')::jsonb->>'id') and h->'depois' = '20'
   from (select public.cfg_historico_listar('frete.max_paradas', 1)->0 h) x));
select pg_temp.ok('H  padrão fica no histórico (ação padrao)', exists (select 1 from jsonb_array_elements(public.cfg_historico_listar('bloqueio.dias_permitidos')) h where h->>'acao' = 'padrao'));
select public.cfg_param_salvar('frete.max_paradas', '21', 'motivo A'); select public.cfg_param_salvar('viagem.valor_km', '2');
select pg_temp.ok('H  motivo não vaza para a próxima mudança', (select h->'depois' = '2' and h->>'motivo' is null from (select public.cfg_historico_listar('viagem.valor_km', 1)->0 h) x));
select public.cfg_param_padrao('frete.max_paradas');
select public.cfg_param_padrao('viagem.valor_km');
select pg_temp.ok('H  listar: mais novo primeiro, limite e offset', (select (a->0->>'id')::bigint > (a->1->>'id')::bigint from (select public.cfg_historico_listar(null, 2) a) x)
  and jsonb_array_length(public.cfg_historico_listar(null, 1, 1)) = 1 and jsonb_array_length(public.cfg_historico_listar(null, 1000)) <= 200);
-- config_sistema também tem histórico e desfazer
select set_config('teste.esp', (select valor::text from public.config_sistema where chave = 'espera'), false);
select public.cfg_salvar('espera', '{"minutos_gratis": 7, "valor_minuto": 0.9}');
select set_config('teste.he', (public.cfg_historico_listar('espera', 1)->0)::text, false);
select pg_temp.ok('H  config_sistema: histórico de cfg_salvar', (select h->>'origem' = 'config_sistema' and h->'antes' = current_setting('teste.esp')::jsonb
  and h->'depois' = '{"minutos_gratis": 7, "valor_minuto": 0.9}' and h->>'acao' = 'salvar' from (select current_setting('teste.he')::jsonb h) x), current_setting('teste.he'));
select pg_temp.ok('H  config_sistema: cfg_voltar responde ok', public.cfg_voltar((current_setting('teste.he')::jsonb->>'id')::bigint) = 'ok');
select pg_temp.ok('H  config_sistema: cfg_voltar desfaz', (select valor from public.config_sistema where chave = 'espera') = current_setting('teste.esp')::jsonb);
select pg_temp.ok('H  sem valor anterior / id inexistente', pg_temp.erro('select public.cfg_voltar(-1)') = 'Mudança não encontrada no histórico');
reset role; select pg_temp.como(null);                                                  -- "SQL Editor": sem usuário
update public.cfg_parametros set valor = '30' where chave = 'frete.max_paradas';
update public.cfg_parametros set valor = '20' where chave = 'frete.max_paradas';
select pg_temp.ok('H  mudança pelo SQL Editor entra como acao=sql sem autor', (select acao = 'sql' and por is null from public.cfg_historico where chave = 'frete.max_paradas' order by id desc limit 1));
select set_config('teste.hm', (select id from public.cfg_historico where chave = 'mapa' and antes is null order by id desc limit 1)::text, false);
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('H  voltar de inserção não tem "antes"', pg_temp.erro(format('select public.cfg_voltar(%s)', current_setting('teste.hm'))) = 'Não há valor anterior para voltar');

-- ================================================================== cfg_salvar (config_sistema)
reset role;
select set_config('teste.tab', (select valor::text from public.config_sistema where chave = 'tabela_oficial'), false);
select set_config('teste.preco', (select public._preco_tabela(10, 2, 'carro')::text), false);
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('S  creditos: salvar responde ok', public.cfg_salvar('creditos', '{"valor_credito":0.6,"creditos_envia":2,"creditos_pega":1,"cobrar":false,"boas_vindas":0}') = 'ok');
select pg_temp.ok('S  creditos sem taxa_desloc mantém a taxa e a recarga mínima',
  (select valor->>'taxa_desloc' = '17' and valor->>'recarga_minima' = '10' and valor->>'valor_credito' = '0.6' and valor->>'creditos_envia' = '2'
       from public.config_sistema where chave = 'creditos'));
select pg_temp.ok('S  creditos: salvar com vazio/nulo responde ok', public.cfg_salvar('creditos', '{"valor_credito":null,"creditos_envia":"","creditos_pega":3}') = 'ok');
select pg_temp.ok('S  creditos: campo vazio/nulo mantém o valor anterior (app manda null)',
  (select valor->>'valor_credito' = '0.6' and valor->>'creditos_envia' = '2' and valor->>'creditos_pega' = '3' and valor->>'taxa_desloc' = '17'
       and not exists (select 1 from jsonb_each(valor) e where jsonb_typeof(e.value) = 'null') from public.config_sistema where chave = 'creditos'));
select pg_temp.ok('S  creditos: faixa continua valendo', pg_temp.erro($q$select public.cfg_salvar('creditos', '{"valor_credito":0}')$q$) = 'Valores de créditos inválidos'
  and pg_temp.erro($q$select public.cfg_salvar('creditos', '{"valor_credito":"abc"}')$q$) = '"Valor do crédito" precisa ser um número');
reset role;
update public.config_sistema set valor = '{"valor_credito": 0.6}' where chave = 'creditos';     -- gravação direta (SQL) também mescla
select pg_temp.ok('S  gatilho: update de creditos sem os campos mantém taxa_desloc/recarga_minima',
  (select valor->>'taxa_desloc' = '17' and valor->>'recarga_minima' = '10' and valor->>'creditos_pega' = '3' from public.config_sistema where chave = 'creditos'));
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('S  espera: campo faltando/nulo/vazio recusado com mensagem',
  pg_temp.erro($q$select public.cfg_salvar('espera', '{"minutos_gratis":5}')$q$) = 'Preencha "Valor por minuto de espera"'
  and pg_temp.erro($q$select public.cfg_salvar('espera', '{"minutos_gratis":null,"valor_minuto":1}')$q$) = 'Preencha "Minutos grátis de espera"'
  and pg_temp.erro($q$select public.cfg_salvar('espera', '{"minutos_gratis":"","valor_minuto":1}')$q$) = 'Preencha "Minutos grátis de espera"'
  and pg_temp.erro($q$select public.cfg_salvar('espera', '{"minutos_gratis":"x","valor_minuto":1}')$q$) = '"Minutos grátis de espera" precisa ser um número'
  and pg_temp.erro($q$select public.cfg_salvar('espera', '{"minutos_gratis":121,"valor_minuto":1}')$q$) = 'Valores de espera inválidos');
select pg_temp.ok('S  tabela_oficial: campo faltando recusado (não grava nulo)',
  pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial', current_setting('teste.tab')::jsonb - 'por_km_acima')) = 'Preencha "Por km acima da 2ª faixa"'
  and pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial', jsonb_set(current_setting('teste.tab')::jsonb, '{fator,caminhao}', 'null'))) = 'Preencha "Multiplicador do caminhão"'
  and pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial', jsonb_set(current_setting('teste.tab')::jsonb, '{ponto_extra}', '""'))) = 'Preencha "Ponto extra"'
  and (select valor from public.config_sistema where chave = 'tabela_oficial') = current_setting('teste.tab')::jsonb);
select pg_temp.ok('S  tabela_oficial: salvar o mesmo valor responde ok', public.cfg_salvar('tabela_oficial', current_setting('teste.tab')::jsonb) = 'ok');
select pg_temp.ok('S  tabela_oficial: valor igual ao de antes', (select valor from public.config_sistema where chave = 'tabela_oficial') = current_setting('teste.tab')::jsonb);
reset role;
select pg_temp.ok('S  tabela_oficial: preço igual ao de antes', public._preco_tabela(10, 2, 'carro')::text = current_setting('teste.preco'));
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('S  tabela_oficial: faixa continua valendo', pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial',
  jsonb_set(current_setting('teste.tab')::jsonb, '{faixa2_km}', '3'))) = 'Valores da tabela inválidos. Confira as faixas e os multiplicadores.');
select pg_temp.ok('S  mapa: precisa de pk., não vazio, até 300',
  pg_temp.erro($q$select public.cfg_salvar('mapa', '{"token":"sk.segredo"}')$q$) like 'O token do Mapbox precisa ser o público%'
  and pg_temp.erro($q$select public.cfg_salvar('mapa', '{"token":""}')$q$) = 'Preencha o token do Mapbox'
  and pg_temp.erro($q$select public.cfg_salvar('mapa', '{}')$q$) = 'Preencha o token do Mapbox'
  and pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'mapa', jsonb_build_object('token', 'pk.' || repeat('a', 298)))) like 'Token do Mapbox longo demais%'
);
select pg_temp.ok('S  mapa: salva sem espaços', public.cfg_salvar('mapa', '{"token":" pk.NOVO "}') = 'ok');
select pg_temp.ok('S  mapa: gravado', (select valor->>'token' from public.config_sistema where chave = 'mapa') = 'pk.NOVO');
select pg_temp.ok('S  limpeza: mínimos 30/30/8 e máximo 3650',
  pg_temp.erro($q$select public.cfg_salvar('limpeza', '{"avisos_dias":29}')$q$) like 'Dias da limpeza inválidos%'
  and pg_temp.erro($q$select public.cfg_salvar('limpeza', '{"trilha_dias":29}')$q$) like 'Dias da limpeza inválidos%'
  and pg_temp.erro($q$select public.cfg_salvar('limpeza', '{"tokens_dias":7}')$q$) like 'Dias da limpeza inválidos%'
  and pg_temp.erro($q$select public.cfg_salvar('limpeza', '{"avisos_dias":3651}')$q$) like 'Dias da limpeza inválidos%'
  and pg_temp.erro($q$select public.cfg_salvar('limpeza', '{"ligada":"talvez"}')$q$) = '"Limpeza automática ligada" é sim ou não');
select pg_temp.ok('S  limpeza: salva (desligada)', public.cfg_salvar('limpeza', '{"ligada":false,"avisos_dias":45,"tokens_dias":8}') = 'ok');
select pg_temp.ok('S  limpeza: mantém o que não veio', (select valor from public.config_sistema where chave = 'limpeza') = '{"ligada":false,"avisos_dias":45,"trilha_dias":90,"tokens_dias":8}'::jsonb);
select pg_temp.ok('S  fotos: bool obrigatório', pg_temp.erro($q$select public.cfg_salvar('fotos', '{}')$q$) like 'Preencha%'
);
select pg_temp.ok('S  fotos: salva', public.cfg_salvar('fotos', '{"selfie_mini_para_quem_solta":true}') = 'ok');
select pg_temp.ok('S  fotos: gravado', (select valor->>'selfie_mini_para_quem_solta' from public.config_sistema where chave = 'fotos') = 'true');
select pg_temp.ok('S  distribuicao_antiga dá erro claro', pg_temp.erro($q$select public.cfg_salvar('distribuicao_antiga', '{}')$q$) like 'A configuração "distribuicao_antiga" não existe mais%');
select pg_temp.ok('S  chave desconhecida', pg_temp.erro($q$select public.cfg_salvar('xyz', '{}')$q$) = 'Configuração desconhecida');
select set_config('teste.dist', (select valor::text from public.config_sistema where chave = 'distribuicao'), false);
select pg_temp.ok('S  distribuicao e veiculos como antes', public.cfg_salvar('distribuicao', current_setting('teste.dist')::jsonb) = 'ok'
  and public.cfg_salvar('veiculos', '{"moto":true,"carro":true}') = 'ok'
  and pg_temp.erro($q$select public.cfg_salvar('veiculos', '{"moto":false}')$q$) = 'Libere pelo menos um tipo de veículo'
  and pg_temp.erro($q$select public.cfg_salvar('permissoes', '{"admin_bloquear":true}')$q$) is null);
reset role;

-- ================================================================== REGRAS LIGADAS
-- taxa de deslocamento
select pg_temp.ok('R  taxa: carga leu creditos.taxa_desloc? (padrão 15 no espelho sem taxa_desloc)', public._taxa_desloc_valor() = (select (valor #>> '{}')::numeric from public.cfg_parametros where chave = 'cancelamento.taxa_deslocamento'));
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('cancelamento.taxa_deslocamento', '20');
reset role;
select pg_temp.ok('R  taxa 20 → _taxa_desloc_valor() = 20', public._taxa_desloc_valor() = 20);
-- 96: servico_cancelar usa a taxa própria do veículo (veic_tab.taxa_cancel) e o parâmetro só para quem não tem (moto)
do $$
declare v text; sid uuid; r jsonb := '{}';
begin
  foreach v in array array['moto','carro'] loop
    perform pg_temp.como('c9400000-0000-0000-0000-000000000001'); set local role authenticated;
    sid := public.servico_soltar(pg_temp.frete() || jsonb_build_object('veiculo', v));
    reset role;
    update public.servicos set status = 'aceito', pego_por = 'b9400000-0000-0000-0000-000000000001',
           retirada = retirada || jsonb_build_object('chegou_em', now()) where id = sid;
    perform pg_temp.como('c9400000-0000-0000-0000-000000000001'); set local role authenticated;
    r := r || jsonb_build_object(v, public.servico_cancelar(sid, 'teste da taxa'));
    reset role;
    r := r || jsonb_build_object(v || '_taxa', (select taxa_desloc from public.servicos where id = sid));
  end loop;
  perform set_config('teste.canc', r::text, false);
end $$;
select pg_temp.ok('R  cancelar com o motoboy no local: moto paga o parâmetro (20); carro a taxa própria da tabela (30)',
  (select r->>'moto' = 'taxa' and (r->>'moto_taxa')::numeric = 20 and r->>'carro' = 'taxa'
          and (r->>'carro_taxa')::numeric = (public._veic_padrao()->'carro'->>'taxa_cancel')::numeric
   from (select current_setting('teste.canc')::jsonb r) x), current_setting('teste.canc'));
delete from public.cfg_parametros where chave = 'cancelamento.taxa_deslocamento';
select pg_temp.ok('R  sem o parâmetro: volta a ler creditos.taxa_desloc (17)', public._taxa_desloc_valor() = 17);

-- horas para dar baixa
set role authenticated; select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select set_config('teste.sb', public.servico_soltar(pg_temp.frete())::text, false);
reset role;
update public.servicos set status = 'concluido', pego_por = 'b9400000-0000-0000-0000-000000000001', concluido_em = now() - interval '30 hours',
       iniciado_em = now() - interval '31 hours' where id = current_setting('teste.sb')::uuid;
select pg_temp.ok('R  horas_baixa 48 (padrão): concluído há 30 h não bloqueia', public._baixas_pendentes('b9400000-0000-0000-0000-000000000001') = 0);
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('pagamento.horas_baixa_motoboy', '24');
reset role;
select pg_temp.ok('R  horas_baixa 24: concluído há 30 h bloqueia', public._baixas_pendentes('b9400000-0000-0000-0000-000000000001') = 1);
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_padrao('pagamento.horas_baixa_motoboy');
reset role;
update public.servicos set recebido_em = now() where id = current_setting('teste.sb')::uuid;

-- bloqueio: dias permitidos
set role authenticated; select pg_temp.como('a9400000-0000-0000-0000-000000000001');   -- admin
select pg_temp.ok('R  bloqueio padrão: 4 dias recusado com "1, 3 ou 7"', pg_temp.erro($q$select public.bloquear_cadastro('e9400000-0000-0000-0000-000000000001', 4, 'teste')$q$) = 'Prazo inválido (1, 3 ou 7 dias)');
select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('bloqueio.dias_permitidos', '[2]');
select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  dias_permitidos [2]: 1 recusado com "(2 dias)"', pg_temp.erro($q$select public.bloquear_cadastro('e9400000-0000-0000-0000-000000000001', 1, 'teste')$q$) = 'Prazo inválido (2 dias)');
select pg_temp.ok('R  dias_permitidos [2]: 2 aceito', public.bloquear_cadastro('e9400000-0000-0000-0000-000000000001', 2, 'teste de bloqueio') = 'ok');
select pg_temp.ok('R  bloqueio sem prazo continua possível', public.bloquear_cadastro('e9400000-0000-0000-0000-000000000002', null, 'teste sem prazo') = 'ok');
reset role;
select pg_temp.ok('R  bloqueado_ate = 2 dias', (select bloqueado_ate between now() + interval '2 days' - interval '1 minute' and now() + interval '2 days' + interval '1 minute'
  from public.perfis where user_id = 'e9400000-0000-0000-0000-000000000001'));
select pg_temp.ok('R  lista de 3 itens no texto ("2, 5 ou 9")', public._lista_ou(array[2,5,9]) = '2, 5 ou 9' and public._lista_ou(array[2,5]) = '2 ou 5');

-- convite
set role authenticated; select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select set_config('teste.cv1', public.cfg_liberar_perfil('conv1@teste.invalid', 'prestador'), false);
select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('convite.dias_validade', '10');
select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select set_config('teste.cv2', public.cfg_liberar_perfil('conv2@teste.invalid', 'contratante'), false);
reset role;
select pg_temp.ok('R  convite padrão 30 dias', (select expira_em between now() + interval '30 days' - interval '1 minute' and now() + interval '30 days' + interval '1 minute' from public.convites where codigo = current_setting('teste.cv1')));
select pg_temp.ok('R  convite 10 dias', (select expira_em between now() + interval '10 days' - interval '1 minute' and now() + interval '10 days' + interval '1 minute' from public.convites where codigo = current_setting('teste.cv2')));

-- soltar: extra máximo, paradas, agenda, viagem
set role authenticated; select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  padrão: extra 101 recusado "R$ 100"', pg_temp.erro('select public.servico_soltar(pg_temp.frete(101))') = 'O extra pode ser de no máximo R$ 100');
select pg_temp.ok('R  padrão: 21 entregas recusado "de 1 a 20"', pg_temp.erro('select public.servico_soltar(pg_temp.frete(0, 21))') = 'Informe de 1 a 20 entregas');
select pg_temp.ok('R  padrão: agendar daqui a 61 dias recusado, 59 aceito', pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 1, 2, now() + interval '61 days'))$q$) = 'Data do agendamento inválida'
  and pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 1, 2, now() + interval '59 days'))$q$) is null);
select set_config('teste.v1', public.servico_soltar(pg_temp.frete(0, 1, 95))::text, false);
select pg_temp.ok('R  padrão: 95 km 1 entrega = viagem R$ 95,00, prazo 18h', (select viagem and valor = 95.00 and valor::text = '95.00'
  and extract(hour from prazo_ate at time zone 'America/Sao_Paulo') = 18 from public.servicos where id = current_setting('teste.v1')::uuid));
select pg_temp.ok('R  padrão: viagem com 2 entregas encaixe recusada "acima de 90 km"', pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 2, 95) || '{"encaixe":true}')$q$) = 'Viagem (acima de 90 km) com mais de uma entrega não pode ser encaixe');
select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('frete.extra_maximo', '50'), public.cfg_param_salvar('frete.max_paradas', '2'), public.cfg_param_salvar('agenda.dias_maximo', '1'),
       public.cfg_param_salvar('viagem.km_minimo', '100'), public.cfg_param_salvar('viagem.valor_km', '2'), public.cfg_param_salvar('viagem.prazo_hora', '20');
select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  extra_maximo 50: extra 60 recusado "R$ 50"', pg_temp.erro('select public.servico_soltar(pg_temp.frete(60))') = 'O extra pode ser de no máximo R$ 50');
select pg_temp.ok('R  extra_maximo 50: extra 50 aceito', pg_temp.erro('select public.servico_soltar(pg_temp.frete(50))') is null);
select pg_temp.ok('R  max_paradas 2: 3 entregas recusado "de 1 a 2"', pg_temp.erro('select public.servico_soltar(pg_temp.frete(0, 3))') = 'Informe de 1 a 2 entregas'
  and pg_temp.erro('select public.servico_soltar(pg_temp.frete(0, 2))') is null);
select pg_temp.ok('R  agenda 1 dia: daqui a 2 dias recusado', pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 1, 2, now() + interval '2 days'))$q$) = 'Data do agendamento inválida');
select set_config('teste.v2', public.servico_soltar(pg_temp.frete(0, 1, 95))::text, false);
select pg_temp.ok('R  km_minimo 100: 95 km não é viagem', (select not viagem from public.servicos where id = current_setting('teste.v2')::uuid));
select set_config('teste.v3', public.servico_soltar(pg_temp.frete(0, 1, 120))::text, false);
select pg_temp.ok('R  valor_km 2 e prazo 20h: 120 km = R$ 240, prazo 20h', (select viagem and valor = 240 and extract(hour from prazo_ate at time zone 'America/Sao_Paulo') = 20
  from public.servicos where id = current_setting('teste.v3')::uuid));
select pg_temp.ok('R  km_minimo 100 aparece na mensagem', pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 2, 120) || '{"encaixe":true}')$q$) = 'Viagem (acima de 100 km) com mais de uma entrega não pode ser encaixe');
-- aumentar valor
select set_config('teste.a1', public.servico_soltar(pg_temp.frete(0))::text, false);
select set_config('teste.a1v', (select valor::text from public.servicos where id = current_setting('teste.a1')::uuid), false);
select pg_temp.ok('R  aumentar: extra_maximo 50 recusa +60 com "R$ 50,00"', pg_temp.erro(format('select public.servico_aumentar(%L, %s)', current_setting('teste.a1'), current_setting('teste.a1v')::numeric + 60))
  like 'O máximo acima da tabela é R$ 50,00 — %');
select pg_temp.ok('R  aumentar: +50 aceito', pg_temp.erro(format('select public.servico_aumentar(%L, %s)', current_setting('teste.a1'), current_setting('teste.a1v')::numeric + 50)) is null);
select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_padrao('frete.extra_maximo');
select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select set_config('teste.a2', public.servico_soltar(pg_temp.frete(0))::text, false);
select pg_temp.ok('R  aumentar padrão: +101 recusa com "R$ 100,00"', pg_temp.erro(format('select public.servico_aumentar(%L, %s)', current_setting('teste.a2'),
  (select valor from public.servicos where id = current_setting('teste.a2')::uuid) + 101)) like 'O máximo acima da tabela é R$ 100,00 — %');
reset role;
select pg_temp.ok('R  extra_maximo nunca passa de 100 (CHECK da tabela)', (select maximo from public.cfg_parametros where chave = 'frete.extra_maximo') = 100);

-- pausa de fretes
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('operacao.mensagem_pausa', '"Pausado para manutenção do teste."'), public.cfg_param_salvar('operacao.pausar_fretes', 'true');
select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  pausa: soltar recusado com a mensagem da pausa', pg_temp.erro('select public.servico_soltar(pg_temp.frete())') = 'Pausado para manutenção do teste.',
  pg_temp.erro('select public.servico_soltar(pg_temp.frete())'));
reset role;
select pg_temp.ok('R  pausa: bloqueia também insert direto (SQL/dono)', pg_temp.erro($q$insert into public.servicos (criado_por, retirada, paradas, km, veiculo, valor)
  values ('c9400000-0000-0000-0000-000000000001', '{"e":"Rua X, 1","la":-23.55,"lo":-46.63}', '[]', 2, 'moto', 20)$q$) = 'Pausado para manutenção do teste.');
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('operacao.pausar_fretes', 'false');
select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  pausa desligada: soltar volta a funcionar', pg_temp.erro('select public.servico_soltar(pg_temp.frete())') is null);
reset role;

-- painel: minutos sem candidato
set role authenticated; select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select set_config('teste.p1', public.servico_soltar(pg_temp.frete())::text, false);
reset role;
update public.servicos set criado_em = now() - interval '15 minutes' where id = current_setting('teste.p1')::uuid;
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('R  painel padrão 10 min: aberto há 15 min está em "parados"', exists (select 1 from jsonb_array_elements(public.adm_painel(null, null)->'parados') x where x->>'id' = current_setting('teste.p1')));
select public.cfg_param_salvar('alertas.sem_candidato_min', '20');
select pg_temp.ok('R  sem_candidato_min 20: aberto há 15 min NÃO está em "parados"', not exists (select 1 from jsonb_array_elements(public.adm_painel(null, null)->'parados') x where x->>'id' = current_setting('teste.p1')));

-- comunicados
select set_config('teste.co1', public.comunicado_criar('Teste 94', 'Para todos (padrão)', 'todos')::text, false);
select public.cfg_param_salvar('comunicados.dono_publica_direto', 'true');
select set_config('teste.co2', public.comunicado_criar('Teste 94', 'Para todos (direto)', 'todos')::text, false);
select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select set_config('teste.co3', public.comunicado_criar('Teste 94', 'Admin para todos', 'todos')::text, false);
reset role;
select pg_temp.ok('R  comunicado do dono: padrão = pendente', (select status from public.comunicados where id = current_setting('teste.co1')::bigint) = 'pendente');
select pg_temp.ok('R  dono_publica_direto: comunicado do dono sai aprovado', (select status = 'aprovado' and decidido_em is not null from public.comunicados where id = current_setting('teste.co2')::bigint));
select pg_temp.ok('R  dono_publica_direto não vale para admin (continua pendente)', (select status from public.comunicados where id = current_setting('teste.co3')::bigint) = 'pendente');

-- ================================================================== 95/96 continuam valendo depois da 97
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('96 veiculos: dono liga utilitário médio e Iveco/Master',
  public.cfg_salvar('veiculos', '{"moto":true,"carro":true,"utilitario":false,"utilitario_medio":true,"furgao":true,"caminhao":false}') = 'ok');
select pg_temp.ok('96 veiculos: tela antiga salva só as 4 chaves', public.cfg_salvar('veiculos', '{"moto":true,"carro":true,"utilitario":true,"caminhao":false}') = 'ok');
select pg_temp.ok('96 veiculos: tela antiga não desliga os novos',
  (select valor = '{"moto":true,"carro":true,"utilitario":true,"utilitario_medio":true,"furgao":true,"caminhao":false}'::jsonb
       from public.config_sistema where chave = 'veiculos'),
  (select valor::text from public.config_sistema where chave = 'veiculos'));
select pg_temp.ok('96 veiculos: valor que não é sim/não dá mensagem com o nome do veículo; desligar todos continua recusado',
  pg_temp.erro($q$select public.cfg_salvar('veiculos', '{"moto":true,"furgao":"talvez"}')$q$) = '"Iveco, Master baú" é sim ou não'
  and pg_temp.erro($q$select public.cfg_salvar('veiculos', '{"moto":false,"carro":false,"utilitario":false,"utilitario_medio":false,"furgao":false,"caminhao":false}')$q$)
      = 'Libere pelo menos um tipo de veículo');
select pg_temp.ok('95 tabela_oficial: grava veic_tab (furgão até 30 km = R$ 300) pelo cfg_salvar da 97',
  public.cfg_salvar('tabela_oficial', current_setting('teste.tab')::jsonb
    || '{"veic_tab":{"furgao":{"ate_km":30,"valor":300,"por_km":5,"ponto_extra":25}}}') = 'ok');
reset role;
select pg_temp.ok('95 tabela_oficial: preço do furgão segue a tabela salva (60 km = 300 + 30 × 5 = 450)', public._preco_tabela(60, 1, 'furgao') = 450,
  public._preco_tabela(60, 1, 'furgao')::text);
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select pg_temp.ok('95 tabela_oficial: tela antiga (sem veic_tab) não apaga o que foi salvo',
  public.cfg_salvar('tabela_oficial', current_setting('teste.tab')::jsonb) = 'ok');
select pg_temp.ok('95 tabela_oficial: veic_tab do furgão continua lá',
  (select valor->'veic_tab'->'furgao'->>'valor' = '300' from public.config_sistema where chave = 'tabela_oficial'));
select pg_temp.ok('95 tabela_oficial: veic_tab inválido continua recusado (mensagem da 95)',
  pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial', current_setting('teste.tab')::jsonb
    || '{"veic_tab":{"moto":{"ate_km":30,"valor":300,"por_km":5,"ponto_extra":25}}}')) like 'Veículo sem tabela própria%');
select pg_temp.ok('95 tabela_oficial: campo vazio continua recusado com "Preencha" (97)',
  pg_temp.erro(format('select public.cfg_salvar(%L, %L)', 'tabela_oficial', jsonb_set(current_setting('teste.tab')::jsonb, '{faixa1_km}', '""'))) = 'Preencha "1ª faixa (km)"');
-- soltar com retorno e ajudante (96) depois da 97: carro tem retorno_pct 50 e ajudante 70 no padrão
select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select set_config('teste.rt', public.servico_soltar(pg_temp.frete(0, 1, 10) || jsonb_build_object('veiculo', 'carro', 'retorno', true, 'ajudante', true, 'km_ida', 5,
  'paradas', jsonb_build_array(jsonb_build_object('e','Rua Teste B, 100 - Centro','la',-23.5600,'lo',-46.6400,'t','entrega'),
                               jsonb_build_object('e','Rua Teste A, 100 - Centro','la',-23.5500,'lo',-46.6300,'t','entrega'))))::text, false);
reset role;
select pg_temp.ok('96 soltar com retorno + ajudante: valor = ida + retorno (50%, mínimo do carro) + ajudante 70; obs com o ajudante',
  (select s.retorno and s.ajudante = 70 and s.obs like '👷 Precisa de ajudante (R$ 70,00 no valor)%'
          and s.valor = b.ida + public._retorno_valor('carro', b.ida) + 70
   from public.servicos s, (select public._preco_tabela(greatest(5, public._km_reta(jsonb_build_object('retirada', jsonb_build_object('la',-23.55,'lo',-46.63),
          'paradas', jsonb_build_array(jsonb_build_object('la',-23.56,'lo',-46.64))))), 1, 'carro') ida) b
   where s.id = current_setting('teste.rt')::uuid),
  (select row(valor, retorno, ajudante, obs)::text from public.servicos where id = current_setting('teste.rt')::uuid));
set role authenticated; select pg_temp.como('c9400000-0000-0000-0000-000000000001');
select pg_temp.ok('96 soltar: ajudante na moto continua recusado; retorno sem voltar à retirada continua recusado',
  pg_temp.erro($q$select public.servico_soltar(pg_temp.frete() || '{"ajudante":true}')$q$) = 'Ajudante não está disponível para esse veículo'
  and pg_temp.erro($q$select public.servico_soltar(pg_temp.frete(0, 2, 10) || '{"veiculo":"carro","retorno":true,"km_ida":5}')$q$) = 'No retorno, o último endereço precisa ser o da retirada');
reset role;
-- textos de "48 horas" seguem pagamento.horas_baixa_motoboy (servico_candidatar da 96, servicos_proximos, minha_disponibilidade)
update public.servicos set status = 'concluido', pego_por = 'b9400000-0000-0000-0000-000000000001', concluido_em = now() - interval '30 hours',
       iniciado_em = now() - interval '31 hours', recebido_em = null where id = current_setting('teste.sb')::uuid;
set role authenticated; select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_salvar('pagamento.horas_baixa_motoboy', '24');
select pg_temp.como('b9400000-0000-0000-0000-000000000001');
select pg_temp.ok('17 horas_baixa 24: aviso do motoboy diz "mais de 24 horas" (servicos_proximos, minha_disponibilidade, servico_candidatar)',
  pg_temp.erro('select count(*) from public.servicos_proximos(-23.55, -46.63)') like 'Você tem serviço concluído há mais de 24 horas sem baixa%'
  and pg_temp.erro('select public.minha_disponibilidade(true)') like 'Você tem serviço concluído há mais de 24 horas sem baixa%'
  and pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.p1'))) like 'Você tem serviço concluído há mais de 24 horas sem baixa%',
  pg_temp.erro(format('select public.servico_candidatar(%L)', current_setting('teste.p1'))));
select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select pg_temp.ok('17 horas_baixa 24: alerta do admin (adm_alertas_pagamento) mostra o frete concluído há 30 h como sem baixa',
  exists (select 1 from public.adm_alertas_pagamento() a where a.id = current_setting('teste.sb')::uuid and a.tipo = 'sem_baixa'));
select pg_temp.como('d9400000-0000-0000-0000-000000000001');
select public.cfg_param_padrao('pagamento.horas_baixa_motoboy');
select pg_temp.como('a9400000-0000-0000-0000-000000000001');
select pg_temp.ok('17 horas_baixa 48 (padrão): concluído há 30 h não aparece no alerta do admin (igual a antes)',
  not exists (select 1 from public.adm_alertas_pagamento() a where a.id = current_setting('teste.sb')::uuid));
reset role;
update public.servicos set concluido_em = now() - interval '50 hours' where id = current_setting('teste.sb')::uuid;
set role authenticated; select pg_temp.como('b9400000-0000-0000-0000-000000000001');
select pg_temp.ok('17 horas_baixa 48 (padrão): mensagem igual à de antes ("mais de 48 horas")',
  pg_temp.erro('select public.minha_disponibilidade(true)') = 'Você tem serviço concluído há mais de 48 horas sem baixa do pagamento. Toque em "Recebi o pagamento" ou "Não recebi" para voltar a receber serviços.');
reset role;
update public.servicos set recebido_em = now() where id = current_setting('teste.sb')::uuid;

-- leitura interna robusta: valor de tipo errado gravado à mão = padrão do chamador
update public.cfg_parametros set valor = '"lixo"' where chave in ('frete.max_paradas', 'operacao.pausar_fretes', 'bloqueio.dias_permitidos');
select pg_temp.ok('R  valor estragado no SQL → regra usa o padrão', public._p('frete.max_paradas', 20) = 20 and public._pb('operacao.pausar_fretes', false) = false
  and public._pl('bloqueio.dias_permitidos', array[1,3,7]) = array[1,3,7] and public._p('nao.existe', 7) = 7);

-- ------------------------------------------------------------------ resultado
do $$
begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DO PAINEL DO DONO COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DO PAINEL DO DONO PASSARAM';
end $$;
rollback;
