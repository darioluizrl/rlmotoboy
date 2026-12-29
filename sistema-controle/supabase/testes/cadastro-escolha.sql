-- testes/cadastro-escolha.sql · quem se cadastra escolhe: envia, recebe ou os dois (sem mudança no banco)
--
--  Roda no banco ESPELHO (nunca na produção), com as migrações da produção (até a 100):
--    psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/cadastro-escolha.sql
--  Tudo dentro de begin ... rollback, com dados inventados (@teste.invalid). Com alguma FALHA termina com ERRO.
--  Confere o que o app novo faz: convite sem "Para quem" (gravado como o app grava: código S-…, tipo prestador),
--  e o cadastro decide o tipo pela escolha da pessoa, também num convite antigo de empresa. A aprovação não muda.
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
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', uid || '@teste.invalid')::text, false); end $$;
grant execute on all functions in schema pg_temp to authenticated, anon;
select set_config('teste.falhas', '', false);

insert into auth.users (id, email, created_at) values
  ('e5000000-0000-0000-0000-0000000000a1', 'e5000000-0000-0000-0000-0000000000a1@teste.invalid', now()),
  ('e5000000-0000-0000-0000-000000000001', 'e5000000-0000-0000-0000-000000000001@teste.invalid', now()),
  ('e5000000-0000-0000-0000-000000000002', 'e5000000-0000-0000-0000-000000000002@teste.invalid', now()),
  ('e5000000-0000-0000-0000-000000000003', 'e5000000-0000-0000-0000-000000000003@teste.invalid', now()),
  ('e5000000-0000-0000-0000-000000000004', 'e5000000-0000-0000-0000-000000000004@teste.invalid', now()),
  ('e5000000-0000-0000-0000-000000000005', 'e5000000-0000-0000-0000-000000000005@teste.invalid', now());
insert into public.membros (user_id, email, papel, ativo) values
  ('e5000000-0000-0000-0000-0000000000a1', 'e5000000-0000-0000-0000-0000000000a1@teste.invalid', 'admin', true);
-- convite antigo, criado quando ainda havia "Para quem" = empresa
insert into public.convites (codigo, tipo, usos_max) values ('C-ANTIGO', 'contratante', 10);

-- admin cria o convite como o app novo (sem "Para quem")
set role authenticated;
select pg_temp.como('e5000000-0000-0000-0000-0000000000a1');
select pg_temp.ok('admin cria convite sem escolher para quem (S-…, tipo do banco = prestador)',
  pg_temp.erro($$insert into public.convites (codigo, tipo, usos_max, descricao, expira_em) values ('S-TESTE23', 'prestador', 50, 'Grupo teste', now() + interval '30 days')$$) is null);

-- quem abre o link vê o convite válido
set role anon;
select pg_temp.como(null);
select pg_temp.ok('link do convite novo é válido antes de entrar', public.verificar_convite('s-teste23') is not null);
set role authenticated;

-- 1) só envia (empresa, sem veículo)
select pg_temp.como('e5000000-0000-0000-0000-000000000001');
select pg_temp.ok('escolheu Envio serviços: cadastro aceito sem veículo',
  pg_temp.erro($$select public.registrar_cadastro('S-TESTE23', '{"envia":true,"recebe":false,"pessoa":"pj","nome":"Loja Escolha","documento":"11222333000181","telefone":"11999990001","cidade":"Santo André","pix_tipo":"cnpj","pix_chave":"11222333000181","pix_nome":"Loja Escolha","pix_banco":"Banco Teste"}')$$) is null);
-- 2) só recebe
select pg_temp.como('e5000000-0000-0000-0000-000000000002');
select pg_temp.ok('escolheu Recebo serviços: cadastro aceito',
  pg_temp.erro($$select public.registrar_cadastro('S-TESTE23', '{"envia":false,"recebe":true,"pessoa":"pf","nome":"Moto Escolha","documento":"22222222292","telefone":"11988880001","veiculo":"moto","placa":"AAA1A11","modelo":"CG 160","pix_tipo":"telefone","pix_chave":"11988880001","pix_nome":"Moto Escolha","pix_banco":"Banco Teste"}')$$) is null);
-- 3) os dois
select pg_temp.como('e5000000-0000-0000-0000-000000000003');
select pg_temp.ok('escolheu Os dois: cadastro aceito',
  pg_temp.erro($$select public.registrar_cadastro('S-TESTE23', '{"envia":true,"recebe":true,"pessoa":"pf","nome":"Ambos Escolha","documento":"33333333393","telefone":"11988880002","veiculo":"moto","placa":"BBB2B22","pix_tipo":"telefone","pix_chave":"11988880002","pix_nome":"Ambos Escolha","pix_banco":"Banco Teste"}')$$) is null);
-- 4) nenhuma escolha
select pg_temp.como('e5000000-0000-0000-0000-000000000004');
select pg_temp.ok('sem escolher nada: recusado com aviso',
  coalesce(pg_temp.erro($$select public.registrar_cadastro('S-TESTE23', '{"envia":false,"recebe":false,"pessoa":"pf","nome":"Sem Escolha","documento":"44444444494","telefone":"11988880003","pix_tipo":"telefone","pix_chave":"11988880003","pix_nome":"Sem Escolha","pix_banco":"Banco Teste"}')$$), '') like 'Marque se você envia%');
-- 5) convite antigo de empresa, pessoa escolhe receber
select pg_temp.como('e5000000-0000-0000-0000-000000000005');
select pg_temp.ok('convite antigo de empresa: vale a escolha da pessoa (recebe)',
  pg_temp.erro($$select public.registrar_cadastro('C-ANTIGO', '{"envia":false,"recebe":true,"pessoa":"pf","nome":"Moto Convite Antigo","documento":"55555555595","telefone":"11988880004","veiculo":"moto","placa":"DDD4D44","pix_tipo":"telefone","pix_chave":"11988880004","pix_nome":"Moto Antigo","pix_banco":"Banco Teste"}')$$) is null);
reset role;

select pg_temp.ok('Envio serviços → empresa, envia sim, recebe não, sem veículo, pendente',
  exists (select 1 from public.perfis where nome = 'Loja Escolha' and tipo = 'contratante' and envia and not recebe and veiculo is null and status = 'pendente'));
select pg_temp.ok('Recebo serviços → motoboy, recebe sim, envia não, com veículo, pendente',
  exists (select 1 from public.perfis where nome = 'Moto Escolha' and tipo = 'prestador' and recebe and not envia and veiculo = 'moto' and status = 'pendente'));
select pg_temp.ok('Os dois → envia e recebe, pendente',
  exists (select 1 from public.perfis where nome = 'Ambos Escolha' and envia and recebe and status = 'pendente'));
select pg_temp.ok('convite antigo de empresa → motoboy pela escolha',
  exists (select 1 from public.perfis where nome = 'Moto Convite Antigo' and tipo = 'prestador' and recebe and not envia));
select pg_temp.ok('ninguém entra ativo antes da aprovação',
  not exists (select 1 from public.membros m join public.perfis p using (user_id) where p.nome like '%Escolha%' and m.ativo));
select pg_temp.ok('papel na equipe segue a escolha (empresa / prestador)',
  (select string_agg(m.papel, ',' order by p.nome) from public.membros m join public.perfis p using (user_id) where p.nome like '%Escolha')
  = 'prestador,contratante,prestador');
select pg_temp.ok('convite novo contou 3 usos (a tentativa sem escolha não conta)', (select usos from public.convites where codigo = 'S-TESTE23') = 3);

-- aprovação continua igual
select set_config('teste.loja', user_id::text, false) from public.perfis where nome = 'Loja Escolha';
set role authenticated;
select pg_temp.como('e5000000-0000-0000-0000-0000000000a1');
select coalesce(pg_temp.erro($$select public.decidir_cadastro(current_setting('teste.loja')::uuid, true, null)$$), '') as erro_aprovar \gset
select pg_temp.ok('admin aprova como antes', :'erro_aprovar' = '', :'erro_aprovar');
reset role;
select pg_temp.ok('aprovado fica aprovado e ativo',
  exists (select 1 from public.perfis p join public.membros m using (user_id) where p.nome = 'Loja Escolha' and p.status = 'aprovado' and m.ativo));

do $$ begin
  if current_setting('teste.falhas', true) <> '' then raise exception 'FALHAS:%', current_setting('teste.falhas', true); end if;
  raise notice 'TODOS OS TESTES PASSARAM';
end $$;
rollback;
