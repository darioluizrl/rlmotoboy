-- testes/historico-cadastros.sql · histórico de aprovações de Cadastros (102-historico-cadastros.sql)
--
--  Roda no banco ESPELHO (nunca na produção), depois de 84..100 + 102:
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/historico-cadastros.sql
--  Tudo dentro de begin ... rollback, com dados inventados (@teste.invalid). Com alguma FALHA termina com ERRO.
--  Chama as funções de verdade (decidir_cadastro, bloquear_cadastro, cfg_remover…) como dono, admin e a própria pessoa.
\set ON_ERROR_STOP on
set client_min_messages = notice;
begin;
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
begin perform set_config('request.jwt.claims', case when uid is null then '' else json_build_object('sub', uid, 'role', 'authenticated')::text end, false); end $$;
-- última linha do histórico de um cadastro
create function pg_temp.ult(u text) returns public.cadastro_historico language sql as $$
  select h from public.cadastro_historico h where h.user_id = u::uuid order by h.id desc limit 1 $$;
create function pg_temp.n(u text, a text) returns bigint language sql as $$
  select count(*) from public.cadastro_historico h where h.user_id = u::uuid and h.acao = a $$;
select set_config('teste.falhas', '', false);

-- ------------------------------------------------------------------ dados inventados
\set D '''b7000000-0000-0000-0000-0000000000d1'''
\set A '''b7000000-0000-0000-0000-0000000000a1'''
\set A2 '''b7000000-0000-0000-0000-0000000000a2'''
\set M1 '''b7000000-0000-0000-0000-000000000001'''
\set M2 '''b7000000-0000-0000-0000-000000000002'''
\set M3 '''b7000000-0000-0000-0000-000000000003'''
set local session_replication_role = replica;
update public.membros set papel = 'admin' where papel = 'dono';   -- o espelho pode já ter um dono (volta no rollback)
insert into auth.users (id, email, created_at) values
  (:D::uuid, 'dono.hist@teste.invalid', now()), (:A::uuid, 'adm.hist@teste.invalid', now()), (:A2::uuid, 'adm2.hist@teste.invalid', now()),
  (:M1::uuid, 'm1.hist@teste.invalid', now()), (:M2::uuid, 'm2.hist@teste.invalid', now()), (:M3::uuid, 'm3.hist@teste.invalid', now());
insert into public.membros (user_id, email, papel, ativo, permissoes, nome) values
  (:D::uuid, 'dono.hist@teste.invalid', 'dono', true, '{}', 'Dono Hist'),
  (:A::uuid, 'adm.hist@teste.invalid', 'admin', true, '{"ver_ocorrencias":true}', 'Admin Hist'),
  (:A2::uuid, 'adm2.hist@teste.invalid', 'admin', true, '{"ver_ocorrencias":false}', 'Admin Restrito'),
  (:M1::uuid, 'm1.hist@teste.invalid', 'prestador', false, '{}', null),
  (:M2::uuid, 'm2.hist@teste.invalid', 'prestador', false, '{}', null),
  (:M3::uuid, 'm3.hist@teste.invalid', 'contratante', false, '{}', null);
insert into public.convites (codigo, tipo, usos_max) values ('P-HIST', 'prestador', 10);
set local session_replication_role = origin;

-- 1. cadastro criado pela própria pessoa (como o registrar_cadastro faz)
select pg_temp.como(:M1);
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status,
                           envia, recebe, pix_tipo, pix_chave, pix_nome, pix_banco, convite)
values (:M1::uuid, 'm1.hist@teste.invalid', 'prestador', 'pf', 'Moto Hist Um', '00000000701', '11900000701', 'Santo André', 'moto', 'HIS1T01', 'CG',
        current_date + 300, 'pendente', false, true, 'email', 'chave1', 'Titular Teste', 'Banco', 'P-HIST');
select pg_temp.ok('1 cadastro novo vira "cadastro" feito pela própria pessoa, com o convite',
  (pg_temp.ult(:M1)).acao = 'cadastro' and (pg_temp.ult(:M1)).por_papel = 'proprio' and (pg_temp.ult(:M1)).detalhe = 'Convite P-HIST'
  and (pg_temp.ult(:M1)).por_email = 'm1.hist@teste.invalid');
insert into public.documentos (user_id, tipo, caminho) values (:M1::uuid, 'selfie', 'teste/m1-selfie.jpg');
select pg_temp.ok('1b documento enviado fica no histórico ("Enviou Selfie")',
  (pg_temp.ult(:M1)).acao = 'documento' and (pg_temp.ult(:M1)).detalhe = 'Enviou Selfie');

-- 2. admin aprova sem todos os documentos
select pg_temp.como(:A);
select public.decidir_cadastro(:M1::uuid, true, null);
select pg_temp.ok('2 aprovação grava quem aprovou (nome, e-mail, papel) e o que faltava',
  (pg_temp.ult(:M1)).acao = 'aprovado' and (pg_temp.ult(:M1)).de = 'pendente' and (pg_temp.ult(:M1)).para = 'aprovado'
  and (pg_temp.ult(:M1)).por = :A::uuid and (pg_temp.ult(:M1)).por_nome = 'Admin Hist' and (pg_temp.ult(:M1)).por_email = 'adm.hist@teste.invalid'
  and (pg_temp.ult(:M1)).por_papel = 'admin' and (pg_temp.ult(:M1)).detalhe like 'Sem documentos (faltava: %CNH%Documento do veículo%',
  (pg_temp.ult(:M1)).detalhe);
select pg_temp.ok('2b perfis continua com aprovado_por/aprovado_em como antes',
  (select aprovado_por = :A::uuid and aprovado_em > now() - interval '1 minute' from public.perfis where user_id = :M1::uuid));

-- 3. dono bloqueia por 3 dias e desbloqueia
select pg_temp.como(:D);
select public.bloquear_cadastro(:M1::uuid, 3, 'Sumiu com a entrega');
select pg_temp.ok('3 bloqueio grava motivo e prazo, feito pelo dono',
  (pg_temp.ult(:M1)).acao = 'bloqueado' and (pg_temp.ult(:M1)).por_papel = 'dono' and (pg_temp.ult(:M1)).por_nome = 'Dono Hist'
  and (pg_temp.ult(:M1)).detalhe like 'Sumiu com a entrega · até __/__/____ __:__', (pg_temp.ult(:M1)).detalhe);
select public.desbloquear_cadastro(:M1::uuid);
select pg_temp.ok('3b desbloqueio grava quem desbloqueou e o motivo de antes',
  (pg_temp.ult(:M1)).acao = 'desbloqueado' and (pg_temp.ult(:M1)).por = :D::uuid and (pg_temp.ult(:M1)).detalhe = 'Estava bloqueado: Sumiu com a entrega');
select pg_temp.ok('3c desbloquear NÃO troca quem aprovou (perfis.aprovado_por continua o admin)',
  (select aprovado_por = :A::uuid from public.perfis where user_id = :M1::uuid));

-- 4. bloqueio que vence sozinho
select public.bloquear_cadastro(:M1::uuid, 1, 'Teste de prazo');
set local session_replication_role = replica;
update public.perfis set bloqueado_ate = now() - interval '1 minute' where user_id = :M1::uuid;
set local session_replication_role = origin;
select pg_temp.como(:M1);
select public.expirar_bloqueios();
select pg_temp.ok('4 bloqueio que venceu aparece como "bloqueio_venceu" (sistema)',
  (pg_temp.ult(:M1)).acao = 'bloqueio_venceu' and (pg_temp.ult(:M1)).origem = 'sistema');

-- 5. recusa, a pessoa corrige, admin aprova completo
select pg_temp.como(:M2);
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status,
                           envia, recebe, pix_tipo, pix_chave, pix_nome, pix_banco)
values (:M2::uuid, 'm2.hist@teste.invalid', 'prestador', 'pf', 'Moto Hist Dois', '00000000702', '11900000702', 'São Paulo', 'moto', 'HIS1T02', 'CG',
        current_date + 300, 'pendente', false, true, 'email', 'chave2', 'Titular Teste', 'Banco');
insert into public.documentos (user_id, tipo, caminho) values (:M2::uuid, 'selfie', 'teste/m2-s.jpg'), (:M2::uuid, 'cnh', 'teste/m2-c.jpg'), (:M2::uuid, 'crlv', 'teste/m2-v.jpg');
select pg_temp.como(:A);
select public.decidir_cadastro(:M2::uuid, false, 'Foto da CNH ilegível');
select pg_temp.ok('5 recusa grava o motivo e quem recusou',
  (pg_temp.ult(:M2)).acao = 'recusado' and (pg_temp.ult(:M2)).detalhe = 'Foto da CNH ilegível' and (pg_temp.ult(:M2)).por = :A::uuid);
select pg_temp.como(:M2);
update public.perfis set status = 'pendente', motivo = null where user_id = :M2::uuid;   -- o que atualizar_cadastro faz
select pg_temp.ok('5b a pessoa corrigindo vira "reenviado" (voltou para análise)',
  (pg_temp.ult(:M2)).acao = 'reenviado' and (pg_temp.ult(:M2)).por_papel = 'proprio');
select pg_temp.como(:A);
select public.decidir_cadastro(:M2::uuid, true, null);
select pg_temp.ok('5c aprovado completo = "Verificado (cadastro completo)"',
  (pg_temp.ult(:M2)).acao = 'aprovado' and (pg_temp.ult(:M2)).detalhe = 'Verificado (cadastro completo)', (pg_temp.ult(:M2)).detalhe);

-- 6. uso, grátis, remover e restaurar (dono)
select public.adm_uso(:M2::uuid, true, true);
select pg_temp.ok('6 troca de uso fica registrada', (pg_temp.ult(:M2)).acao = 'uso' and (pg_temp.ult(:M2)).detalhe = 'Agora envia e recebe serviços');
select pg_temp.como(:D);
select public.adm_creditos_isentar(:M2::uuid, true);
select pg_temp.ok('6b grátis ligado fica registrado', (pg_temp.ult(:M2)).acao = 'isento');
select public.cfg_remover(:M2::uuid, true);
select pg_temp.ok('6c remover (dono) = "removido"', (pg_temp.ult(:M2)).acao = 'removido' and (pg_temp.ult(:M2)).para = 'bloqueado');
select public.cfg_remover(:M2::uuid, false);
select pg_temp.ok('6d restaurar (dono) = "restaurado"', (pg_temp.ult(:M2)).acao = 'restaurado' and (pg_temp.ult(:M2)).para = 'aprovado');
select public.bloquear_usuario(:M2::uuid);
select pg_temp.ok('6e bloquear do dono sem motivo = "bloqueado · sem prazo"',
  (pg_temp.ult(:M2)).acao = 'bloqueado' and (pg_temp.ult(:M2)).detalhe = 'sem prazo', (pg_temp.ult(:M2)).detalhe);
select public.desbloquear_cadastro(:M2::uuid);

-- 7. pedido de documento (só anota)
select pg_temp.como(:A);
select public.adm_cadastro_hist_pedido(:M1::uuid, 'CNH · Documento do veículo');
select public.adm_cadastro_hist_pedido(:M1::uuid, 'CNH · Documento do veículo');
select pg_temp.ok('7 pedir documento grava 1 linha (toque repetido não duplica)',
  pg_temp.n(:M1, 'pedido_doc') = 1 and (pg_temp.ult(:M1)).detalhe = 'Pediu pelo WhatsApp: CNH · Documento do veículo' and (pg_temp.ult(:M1)).por = :A::uuid);
select pg_temp.como(:M2);
select pg_temp.ok('7b quem não é admin não consegue anotar pedido',
  pg_temp.erro($q$select public.adm_cadastro_hist_pedido('b7000000-0000-0000-0000-000000000001', 'x')$q$) = 'Apenas administradores');

-- 8. leitura
select pg_temp.como(:A);
select pg_temp.ok('8 admin lê o histórico de um cadastro, mais novo primeiro, com "quem"',
  (select (r->>'total')::int = pg_temp.n(:M1, 'cadastro') + pg_temp.n(:M1, 'documento') + pg_temp.n(:M1, 'aprovado') + pg_temp.n(:M1, 'bloqueado')
          + pg_temp.n(:M1, 'desbloqueado') + pg_temp.n(:M1, 'bloqueio_venceu') + pg_temp.n(:M1, 'pedido_doc')
      and r->'linhas'->0->>'acao' = 'pedido_doc' and r->'linhas'->0->>'quem' = 'Admin Hist'
      and exists (select 1 from jsonb_array_elements(r->'linhas') l where l->>'acao' = 'bloqueio_venceu' and l->>'quem' = 'Sistema')
      and exists (select 1 from jsonb_array_elements(r->'linhas') l where l->>'acao' = 'cadastro' and l->>'quem' = 'A própria pessoa')
      and r->'linhas'->0->>'nome' = 'Moto Hist Um'
   from (select public.adm_cadastro_historico(:M1::uuid) r) x));
select pg_temp.ok('8b sem p_user: últimas ações de todos, com limite',
  (select jsonb_array_length(r->'linhas') = 3 and (r->>'total')::int >= 20 from (select public.adm_cadastro_historico(null, 3, 0) r) x));
select pg_temp.como(:A2);
select pg_temp.ok('8c admin sem "ver_ocorrencias" não vê o histórico dos outros (mesma regra da lista)',
  (select (r->>'total')::int = 0 from (select public.adm_cadastro_historico(:M1::uuid) r) x));
select pg_temp.como(:M1);
select pg_temp.ok('8d motoboy não lê o histórico', pg_temp.erro($q$select public.adm_cadastro_historico(null)$q$) = 'Apenas administradores');
set local role authenticated;
select pg_temp.ok('8e a tabela não abre direto pela API (authenticated)', pg_temp.erro('select count(*) from public.cadastro_historico') like 'permission denied%');
select pg_temp.ok('8f ninguém da API grava direto', pg_temp.erro($q$insert into public.cadastro_historico (user_id, acao) values (gen_random_uuid(), 'aprovado')$q$) like 'permission denied%');
reset role;
set local role anon;
select pg_temp.ok('8g anon não chama a lista', pg_temp.erro('select public.adm_cadastro_historico(null)') like 'permission denied%');
reset role;

-- 9. exclusão: o registro continua
select pg_temp.como(:M3);
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, status, envia, recebe, pix_tipo, pix_chave, pix_nome, pix_banco)
values (:M3::uuid, 'm3.hist@teste.invalid', 'contratante', 'pf', 'Loja Hist Tres', '00000000703', '11900000703', 'São Paulo', 'pendente', true, false, 'email', 'c3', 'Titular Teste', 'Banco');
select pg_temp.como(:D);
select public.excluir_cadastro(:M3::uuid);
select pg_temp.ok('9 cadastro excluído: fica "excluido" com quem excluiu e o nome',
  (pg_temp.ult(:M3)).acao = 'excluido' and (pg_temp.ult(:M3)).por = :D::uuid
  and exists (select 1 from jsonb_array_elements(public.adm_cadastro_historico(null, 200, 0)->'linhas') l
              where l->>'user_id' = :M3 and l->>'acao' = 'excluido' and l->>'nome' = 'Loja Hist Tres'));

-- 10. colunas que não importam não geram linha (disponível, visto_em, PIX…)
select pg_temp.como(:M1);
select count(*) as antes from public.cadastro_historico where user_id = :M1::uuid \gset
update public.perfis set disponivel = true, disponivel_em = now(), visto_em = now(), atualizado_em = now() where user_id = :M1::uuid;
select pg_temp.ok('10 ligar Disponível / visto_em não enche o histórico',
  (select count(*) from public.cadastro_historico where user_id = :M1::uuid) = :antes);

do $$ begin
  if coalesce(current_setting('teste.falhas', true), '') <> '' then
    raise exception 'TESTES DO HISTÓRICO DE CADASTROS COM FALHA:%', current_setting('teste.falhas');
  end if;
  raise notice 'TODOS OS TESTES DO HISTÓRICO DE CADASTROS PASSARAM';
end $$;
rollback;
