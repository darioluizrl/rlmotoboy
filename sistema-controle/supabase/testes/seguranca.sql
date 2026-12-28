-- testes/seguranca.sql · revisão de segurança (84-seguranca.sql)
--
--  Roda no banco ESPELHO (nunca na produção):
--    psql -h /tmp -p 5433 -U postgres -d espelho_seguranca -v ON_ERROR_STOP=1 -f testes/seguranca.sql
--  Tudo acontece dentro de begin ... rollback: não deixa nada gravado e pode rodar quantas vezes quiser.
--  Cada linha "OK" / "FALHA" é um teste. No fim, se houve alguma FALHA, o script termina com ERRO.
--  Sem a 84: as falhas de segurança aparecem como FALHA. Com a 84: tudo OK (falhas fechadas e
--  o uso normal — soltar, candidatar, escolher, chat, iniciar, rastreio, retirada, entrega,
--  créditos, PIX, avisos, Android, suporte, ocorrências — continua funcionando).

\set ON_ERROR_STOP on
set client_min_messages = notice;
begin;

-- ------------------------------------------------------------------ ferramentas do teste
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
  if uid is null then
    perform set_config('request.jwt.claims', '{"role":"anon"}', false);
  else
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false);
  end if;
end $$;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
-- dono, admin SEM ver_ocorrencias, admin COM ver_ocorrencias, loja (solta), moto (pega), estranho
insert into auth.users (id, email) values
 ('d0000000-0000-0000-0000-000000000001', 'dono@teste.invalid'),
 ('a0000000-0000-0000-0000-000000000001', 'adm.sem@teste.invalid'),
 ('a0000000-0000-0000-0000-000000000002', 'adm.com@teste.invalid'),
 ('c0000000-0000-0000-0000-000000000001', 'loja@teste.invalid'),
 ('b0000000-0000-0000-0000-000000000001', 'moto@teste.invalid'),
 ('c0000000-0000-0000-0000-000000000002', 'estranho@teste.invalid');
insert into public.membros (user_id, email, papel, ativo, permissoes) values
 ('d0000000-0000-0000-0000-000000000001', 'dono@teste.invalid', 'dono', true, '{}'),
 ('a0000000-0000-0000-0000-000000000001', 'adm.sem@teste.invalid', 'admin', true, '{"ver_painel":true}'),
 ('a0000000-0000-0000-0000-000000000002', 'adm.com@teste.invalid', 'admin', true, '{"ver_ocorrencias":true}'),
 ('c0000000-0000-0000-0000-000000000001', 'loja@teste.invalid', 'contratante', true, '{}'),
 ('b0000000-0000-0000-0000-000000000001', 'moto@teste.invalid', 'prestador', true, '{}'),
 ('c0000000-0000-0000-0000-000000000002', 'estranho@teste.invalid', 'contratante', true, '{}');
insert into public.perfis (user_id, email, tipo, nome, documento, telefone, status, envia, recebe, veiculo, placa, disponivel, quer_veiculos,
                           pix_tipo, pix_chave, pix_nome, pix_banco) values
 ('c0000000-0000-0000-0000-000000000001', 'loja@teste.invalid', 'contratante', 'Loja Teste', '00000000001', '11900000001', 'aprovado', true, false, null, null, false, null,
  'email', 'loja@teste.invalid', 'Loja Teste Ltda', 'Banco X'),
 ('b0000000-0000-0000-0000-000000000001', 'moto@teste.invalid', 'prestador', 'Moto Teste', '00000000002', '11900000002', 'aprovado', false, true, 'moto', 'ABC1D23', true, '{moto}',
  'email', 'moto@teste.invalid', 'Moto Teste Silva', 'Banco Y'),
 ('c0000000-0000-0000-0000-000000000002', 'estranho@teste.invalid', 'contratante', 'Estranho Teste', '00000000003', '11900000003', 'aprovado', true, false, null, null, false, null,
  'email', 'estranho@teste.invalid', 'Estranho Teste Souza', 'Banco Z');
insert into public.segredos (chave, valor) values ('pepper_rastreio', 'pepper-so-do-teste') on conflict (chave) do update set valor = excluded.valor;
-- cobrança de créditos LIGADA no teste, para provar que a cobrança acontece
update public.config_sistema set valor = valor || '{"cobrar": true, "creditos_envia": 1, "creditos_pega": 1}' where chave = 'creditos';
insert into public.creditos_mov (user_id, tipo, creditos, obs) values
 ('c0000000-0000-0000-0000-000000000001', 'cortesia', 10, 'teste'),
 ('b0000000-0000-0000-0000-000000000001', 'cortesia', 10, 'teste');
insert into public.localizacoes (user_id, lat, lon) values ('b0000000-0000-0000-0000-000000000001', -23.5500, -46.6300);
-- 100: com "Exigir documentos para pegar frete" ligado, quem pega precisa da selfie, CNH e documento do veículo (sem a 100: nada muda)
insert into public.documentos (user_id, tipo, caminho)
select 'b0000000-0000-0000-0000-000000000001', t, 'b0000000-0000-0000-0000-000000000001/' || t || '.jpg' from unnest(array['selfie','cnh','crlv']) t
where to_regprocedure('public._docs_faltando_pegar(uuid)') is not null;

-- ================================================================== FALHA 1: _aviso falso
set role authenticated; select pg_temp.como('c0000000-0000-0000-0000-000000000002');
select pg_temp.ok('F1 logado comum NÃO manda aviso falso com _aviso',
  pg_temp.erro($q$select public._aviso('c0000000-0000-0000-0000-000000000001','pagamento','Administração: pague o PIX','chave falsa',null)$q$) ~ 'permission denied');
select pg_temp.ok('F1 logado comum NÃO usa _nome_de para descobrir nome de qualquer id',
  pg_temp.erro($q$select public._nome_de('b0000000-0000-0000-0000-000000000001')$q$) ~ 'permission denied');
set role anon; select pg_temp.como(null);
select pg_temp.ok('F1 anônimo NÃO chama _aviso',
  pg_temp.erro($q$select public._aviso('c0000000-0000-0000-0000-000000000001','x','x','x',null)$q$) is not null);
reset role;
select pg_temp.ok('F1 nenhum aviso falso gravado',
  not exists (select 1 from public.avisos where titulo like 'Administração: pague%'));
select pg_temp.ok('F1 nenhuma função interna "_" executável por anon/authenticated',
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname like '\_%'
                and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))),
  (select string_agg(p.proname, ',') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like '\_%' and has_function_privilege('authenticated', p.oid, 'execute')));
select pg_temp.ok('F1 anônimo executa SÓ as 14 funções públicas (rastreio, convite, tabela, Android; rastreio_rota desde a 90; cfg_publico desde a 97)',
  (select array_agg(distinct p.proname order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosecdef and has_function_privilege('anon', p.oid, 'execute'))
  = array['avisos_ping','cfg_publico','disp_ping','rastreio_abrir','rastreio_cliente','rastreio_finalizar','rastreio_posicao','rastreio_rota','rastreio_varios',
          'rastreio_ver','servico_previsao_publica','tabela_oficial','veiculos_liberados','verificar_convite']::name[],
  (select string_agg(distinct p.proname, ',') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosecdef and has_function_privilege('anon', p.oid, 'execute')));
select pg_temp.ok('F1 funções usadas pelas políticas RLS continuam liberadas para logado',
  has_function_privilege('authenticated', 'public.is_admin()', 'execute') and has_function_privilege('authenticated', 'public.is_dono()', 'execute')
  and has_function_privilege('authenticated', 'public.is_membro()', 'execute') and has_function_privilege('authenticated', 'public.papel_atual()', 'execute')
  and has_function_privilege('authenticated', 'public.tem_permissao(text)', 'execute') and has_function_privilege('authenticated', 'public.cadastro_docs_ok()', 'execute'));

-- ================================================================== FALHA 2: ocorrências/suporte sem a permissão
select pg_temp.ok('F2 versão velha ocorrencias_painel(text,boolean) não existe mais',
  to_regprocedure('public.ocorrencias_painel(text,boolean)') is null);
set role authenticated; select pg_temp.como('a0000000-0000-0000-0000-000000000001');   -- admin SEM ver_ocorrencias
select pg_temp.ok('F2 admin SEM permissão NÃO vê painel de ocorrências (telefone/e-mail de todos)',
  pg_temp.erro($q$select count(*) from public.ocorrencias_painel(null, false, false)$q$) ~ 'permissão');
select pg_temp.ok('F2 admin SEM permissão NÃO cria ocorrência',
  pg_temp.erro($q$select public.ocorrencia_criar('b0000000-0000-0000-0000-000000000001','atraso',-5,'teste sem permissão',null)$q$) is not null);
select pg_temp.ok('F2 admin SEM permissão NÃO escreve no suporte de outra pessoa',
  pg_temp.erro($q$select public.suporte_enviar('oi, aqui é o suporte','b0000000-0000-0000-0000-000000000001')$q$) ~ 'permissão');
select pg_temp.ok('F2 admin SEM permissão NÃO assume conversa do suporte',
  pg_temp.erro($q$select public.suporte_assumir('b0000000-0000-0000-0000-000000000001')$q$) ~ 'permissão');
-- uso normal: admin COM permissão e dono
select pg_temp.como('a0000000-0000-0000-0000-000000000002');                          -- admin COM ver_ocorrencias
select pg_temp.ok('N  admin COM permissão vê o painel de ocorrências',
  pg_temp.erro($q$select count(*) from public.ocorrencias_painel(null, false, false)$q$) is null,
  pg_temp.erro($q$select count(*) from public.ocorrencias_painel(null, false, false)$q$));
select set_config('teste.oc', public.ocorrencia_criar('b0000000-0000-0000-0000-000000000001','atraso',-5,'atraso de teste',null)::text, false);
select pg_temp.ok('N  admin COM permissão cria e desfaz ocorrência',
  pg_temp.erro(format($q$select public.ocorrencia_remover(%L,'teste')$q$, current_setting('teste.oc'))) is null);
select pg_temp.ok('N  admin COM permissão responde o suporte',
  pg_temp.erro($q$select public.suporte_enviar('oi, aqui é o suporte','b0000000-0000-0000-0000-000000000001')$q$) is null);
select pg_temp.como('d0000000-0000-0000-0000-000000000001');                          -- dono
select pg_temp.ok('N  dono vê o painel de ocorrências',
  pg_temp.erro($q$select count(*) from public.ocorrencias_painel('teste', false, false)$q$) is null);
select pg_temp.como('b0000000-0000-0000-0000-000000000001');                          -- motoboy
select pg_temp.ok('N  motoboy escreve e lê o próprio suporte',
  pg_temp.erro($q$select public.suporte_enviar('preciso de ajuda')$q$) is null
  and (select count(*) from public.suporte_listar(null, 0)) >= 2);
select pg_temp.ok('N  motoboy NÃO vê o painel de ocorrências',
  pg_temp.erro($q$select count(*) from public.ocorrencias_painel(null, false, false)$q$) is not null);
reset role;

-- ================================================================== FALHA 3: soltar com campos forjados
set role authenticated; select pg_temp.como('c0000000-0000-0000-0000-000000000001');   -- loja
select set_config('teste.s1', public.servico_soltar(jsonb_build_object(
  'retirada', jsonb_build_object('e','Rua Teste A, 100 - Centro','la',-23.5500,'lo',-46.6300,
                                 'feito_em', now()::text, 'chegou_em', now()::text, 'nome','Forjado', 'espera_min', 999),
  'paradas', jsonb_build_array(jsonb_build_object('e','Rua Teste B, 200 - Centro','la',-23.5600,'lo',-46.6400,'t','entrega',
                                 'feito_em', now()::text, 'foto','outro-frete/foto.jpg', 'nome','Forjado', 'rg','12345', 'espera_min', 999)),
  'km', 2, 'minutos', 10, 'veiculo', 'moto', 'forma_pag', 'pix'))::text, false);
reset role;
select pg_temp.ok('F3 retirada gravada só com e/la/lo (sem feito_em/nome/espera forjados)',
  (select array_agg(k order by k) from public.servicos s, jsonb_object_keys(s.retirada) k where s.id = current_setting('teste.s1')::uuid) = array['e','la','lo'],
  (select s.retirada::text from public.servicos s where s.id = current_setting('teste.s1')::uuid));
select pg_temp.ok('F3 parada gravada só com e/la/lo/t (sem feito_em/foto/rg forjados)',
  (select array_agg(k order by k) from public.servicos s, jsonb_array_elements(s.paradas) e, jsonb_object_keys(e) k where s.id = current_setting('teste.s1')::uuid) = array['e','la','lo','t'],
  (select s.paradas::text from public.servicos s where s.id = current_setting('teste.s1')::uuid));
set role authenticated; select pg_temp.como('c0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  quem soltou cancela o serviço aberto', pg_temp.erro(format($q$select public.servico_cancelar(%L,'teste')$q$, current_setting('teste.s1'))) is null);
reset role;

-- ================================================================== USO NORMAL (de ponta a ponta) + acesso de quem não participa
set role authenticated; select pg_temp.como('c0000000-0000-0000-0000-000000000001');   -- loja solta
select set_config('teste.s2', public.servico_soltar(jsonb_build_object(
  'retirada', jsonb_build_object('e','Rua Teste A, 100 - Centro','la',-23.5500,'lo',-46.6300),
  'paradas', jsonb_build_array(jsonb_build_object('e','Rua Teste B, 200 - Centro','la',-23.5600,'lo',-46.6400,'t','entrega')),
  'km', 2, 'minutos', 10, 'veiculo', 'moto', 'forma_pag', 'pix'))::text, false);
select pg_temp.ok('N  loja solta serviço', current_setting('teste.s2') <> '');
select pg_temp.como('b0000000-0000-0000-0000-000000000001');                          -- moto
select pg_temp.ok('N  motoboy vê o serviço perto', exists (select 1 from public.servicos_proximos(-23.55, -46.63) x where x.id = current_setting('teste.s2')::uuid));
select pg_temp.ok('N  motoboy se candidata', public.servico_candidatar(current_setting('teste.s2')::uuid) = 'ok');
select pg_temp.como('c0000000-0000-0000-0000-000000000002');                          -- estranho
select pg_temp.ok('A  estranho NÃO vê candidatos do serviço dos outros', pg_temp.erro(format($q$select * from public.servico_candidatos(%L)$q$, current_setting('teste.s2'))) is not null);
select pg_temp.ok('A  estranho NÃO escolhe motoboy no serviço dos outros',
  pg_temp.erro(format($q$select public.servico_escolher(%L,'b0000000-0000-0000-0000-000000000001')$q$, current_setting('teste.s2'))) is not null);
select pg_temp.como('c0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  loja vê candidatos e escolhe o motoboy',
  (select count(*) from public.servico_candidatos(current_setting('teste.s2')::uuid)) = 1
  and public.servico_escolher(current_setting('teste.s2')::uuid, 'b0000000-0000-0000-0000-000000000001') = 'ok');
select pg_temp.como('b0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  motoboy manda mensagem no chat', public.chat_enviar(current_setting('teste.s2')::uuid, 'chegando') > 0);
select set_config('teste.tok', public.servico_iniciar(current_setting('teste.s2')::uuid)::text, false);
select pg_temp.ok('N  motoboy inicia (recebe tokens do rastreio)', (current_setting('teste.tok')::jsonb->>'moto') ~ '^[a-f0-9]{32}$');
select pg_temp.como('c0000000-0000-0000-0000-000000000002');
select pg_temp.ok('A  estranho NÃO lê o chat', pg_temp.erro(format($q$select * from public.chat_listar(%L, 0)$q$, current_setting('teste.s2'))) is not null);
select pg_temp.ok('A  estranho NÃO escreve no chat', pg_temp.erro(format($q$select public.chat_enviar(%L, 'oi')$q$, current_setting('teste.s2'))) is not null);
select pg_temp.ok('A  estranho NÃO vê o mapa/telefone do motoboy', pg_temp.erro(format($q$select public.servico_mapa(%L)$q$, current_setting('teste.s2'))) is not null);
select pg_temp.ok('A  estranho NÃO pega links do cliente', pg_temp.erro(format($q$select public.servico_links_clientes(%L)$q$, current_setting('teste.s2'))) is not null);
select pg_temp.ok('A  estranho NÃO vê o serviço na tabela (RLS)', (select count(*) from public.servicos) = 0);
select pg_temp.ok('A  estranho NÃO lê perfis/telefones de outros (RLS)', (select count(*) from public.perfis) = 1);
select pg_temp.ok('A  estranho NÃO lê a tabela de segredos', pg_temp.erro('select count(*) from public.segredos') is not null);
select pg_temp.como('c0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  loja lê o chat e o mapa', (select count(*) from public.chat_listar(current_setting('teste.s2')::uuid, 0)) >= 2
  and public.servico_mapa(current_setting('teste.s2')::uuid) is not null);
select set_config('teste.links', public.servico_links_clientes(current_setting('teste.s2')::uuid)::text, false);
reset role;
set role anon; select pg_temp.como(null);                                               -- página pública de rastreio
select pg_temp.ok('N  rastreio público (anon) abre com o token',
  public.rastreio_ver(current_setting('teste.tok')::jsonb->>'ver') is not null
  and public.servico_previsao_publica(current_setting('teste.tok')::jsonb->>'ver') is not null
  and public.rastreio_posicao(current_setting('teste.tok')::jsonb->>'moto', -23.551, -46.631, 10) = 'ok');
select pg_temp.ok('N  link do cliente (anon) abre com o token da parada',
  public.rastreio_cliente(current_setting('teste.links')::jsonb->>'ver', current_setting('teste.links')::jsonb->'links'->0->>'tok') is not null);
select pg_temp.ok('A  link do cliente com token errado não abre',
  public.rastreio_cliente(current_setting('teste.links')::jsonb->>'ver', repeat('0', 32)) is null);
select pg_temp.ok('A  anon NÃO escreve direto nas tabelas', not has_table_privilege('anon', 'public.servicos', 'insert')
  and not has_table_privilege('anon', 'public.rastreios', 'update') and not has_table_privilege('anon', 'public.avisos', 'insert'));
select pg_temp.ok('A  anon NÃO chama abrir_link (encurtador desligado)', pg_temp.erro($q$select public.abrir_link('abc123')$q$) is not null);
reset role;
set role authenticated; select pg_temp.como('b0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  motoboy registra retirada e entrega (conclui)',
  public.servico_retirada(current_setting('teste.s2')::uuid, 'Fulano Teste', null) = 'ok'
  and public.servico_entrega(current_setting('teste.s2')::uuid, 1, 'Beltrano Teste', '1234567', null) = 'concluido');
select pg_temp.como('c0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  loja vê o PIX do motoboy e informa pagamento',
  (public.servico_pix(current_setting('teste.s2')::uuid)->>'pix_chave') = 'moto@teste.invalid'
  and public.servico_paguei(current_setting('teste.s2')::uuid, null) = 'ok');
select pg_temp.como('c0000000-0000-0000-0000-000000000002');
select pg_temp.ok('A  estranho NÃO vê o PIX/telefone do motoboy', pg_temp.erro(format($q$select public.servico_pix(%L)$q$, current_setting('teste.s2'))) is not null);
select pg_temp.como('b0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  motoboy confirma recebimento', public.servico_recebi(current_setting('teste.s2')::uuid) = 'ok');
reset role;
select pg_temp.ok('N  créditos cobrados na retirada (1 da loja + 1 do motoboy)',
  (select count(*) from public.creditos_mov where servico_id = current_setting('teste.s2')::uuid and tipo = 'debito') = 2);
select pg_temp.ok('N  avisos automáticos continuam saindo (gatilhos usam _aviso por dentro)',
  (select count(*) from public.avisos where user_id = 'c0000000-0000-0000-0000-000000000001' and servico_id = current_setting('teste.s2')::uuid) >= 3);
set role authenticated; select pg_temp.como('c0000000-0000-0000-0000-000000000001');
select pg_temp.ok('N  loja lê os próprios avisos', jsonb_array_length(public.avisos_novos(0)->'itens') >= 3);
select pg_temp.como('b0000000-0000-0000-0000-000000000001');
select set_config('teste.disp', public.disp_token_criar(), false);
reset role;
set role anon; select pg_temp.como(null);                                               -- app Android (sem login, com token)
select pg_temp.ok('N  Android: disp_ping e avisos_ping com token funcionam',
  (public.disp_ping(current_setting('teste.disp'), -23.55, -46.63)->>'ok')::boolean
  and (public.avisos_ping(current_setting('teste.disp'), -1)->>'ok')::boolean);
select pg_temp.ok('A  Android: token errado não funciona', not (public.disp_ping(repeat('a', 64), -23.55, -46.63)->>'ok')::boolean);
select pg_temp.ok('N  anon: tabela oficial, veículos e convite', public.tabela_oficial() is not null and public.veiculos_liberados() is not null
  and pg_temp.erro($q$select public.verificar_convite('NAOEXISTE')$q$) is null);
reset role;

-- ------------------------------------------------------------------ resultado
do $$
begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DE SEGURANÇA COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DE SEGURANÇA PASSARAM';
end $$;
rollback;
