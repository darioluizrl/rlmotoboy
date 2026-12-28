-- Testes do aviso de frete novo (100-aviso-frete-push.sql). SÓ no banco ESPELHO local (espelho_* ou push_*).
-- Monta 2.000 motoboys de mentira com token de push e confere quem recebe o aviso de um frete.
-- Uso: psql -h /tmp -p 5434 -U postgres -d NOME -f testes/push.sql   (NOME = banco com 84..99 + 100)
\set ON_ERROR_STOP 1
select current_database() ~ '^(espelho|push)' as ok \gset
\if :ok
\else
  \echo 'recusado: só roda em banco espelho_* ou push_*'
  \quit
\endif
set client_min_messages = warning;
begin;
set local session_replication_role = replica;   -- sem gatilhos ao semear
-- dono do frete + 2.000 motoboys (1..1700 moto, 1701..1900 carro, 1901..2000 moto de casos especiais)
create temp table _m as
  select ('30000000-0000-0000-0000-'||lpad(g::text,12,'0'))::uuid id, g n from generate_series(1, 2000) g;
insert into auth.users (id, email) values ('3e000000-0000-0000-0000-000000000001', 'empresa-push@teste.invalid')
  on conflict do nothing;
insert into auth.users (id, email) select id, 'moto-push'||n||'@teste.invalid' from _m on conflict do nothing;
insert into public.membros (user_id, email, papel, nome)
  select id, 'moto-push'||n||'@teste.invalid', 'prestador', 'Moto Push '||n from _m on conflict do nothing;
insert into public.membros (user_id, email, papel, nome)
  values ('3e000000-0000-0000-0000-000000000001', 'empresa-push@teste.invalid', 'contratante', 'Empresa Push') on conflict do nothing;
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, status, envia, recebe, disponivel)
  select id, 'moto-push'||n||'@teste.invalid', 'prestador', 'pf', 'Moto Push '||n, 'DOCP'||n, '1198'||lpad(n::text,7,'0'), 'São Paulo',
         case when n between 1701 and 1900 then 'carro' else 'moto' end, 'aprovado', false, true, n % 3 = 0
  from _m on conflict do nothing;
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, status, envia, recebe)
  values ('3e000000-0000-0000-0000-000000000001', 'empresa-push@teste.invalid', 'contratante', 'pj', 'Empresa Push', 'DOCE1', '11970000001', 'São Paulo', 'aprovado', true, false)
  on conflict do nothing;
-- casos especiais: 1901 não recebe, 1902 bloqueado, 1903 reprovado, 1904 membro inativo, 1905 sem token, 1906 sem posição
update public.perfis set recebe = false, envia = true where user_id = '30000000-0000-0000-0000-000000001901';
update public.perfis set bloqueado_ate = now() + interval '1 day' where user_id = '30000000-0000-0000-0000-000000001902';
update public.perfis set status = 'recusado' where user_id = '30000000-0000-0000-0000-000000001903';
update public.membros set ativo = false where user_id = '30000000-0000-0000-0000-000000001904';
-- posição: motoboy n a n*0.05 km ao norte da retirada (até 100 km), menos o 1906
insert into public.localizacoes (user_id, lat, lon, atualizado_em)
  select id, -23.55 + (n*0.05)/111.2, -46.63, now() - interval '3 days' from _m where n <> 1906
  on conflict (user_id) do update set lat = excluded.lat, lon = excluded.lon;
insert into public.push_tokens (token, user_id)
  select 'tok-push-'||lpad(n::text,6,'0')||repeat('x', 40), id from _m where n <> 1905 on conflict do nothing;
insert into public.servicos (id, criado_por, retirada, paradas, km, valor, veiculo, status)
  values ('3f000000-0000-0000-0000-000000000001', '3e000000-0000-0000-0000-000000000001',
          '{"e":"Retirada teste","la":-23.55,"lo":-46.63}', '[{"e":"Entrega","la":-23.6,"lo":-46.7,"t":"entrega"}]', 8, 25, 'moto', 'aberto')
  on conflict (id) do update set status = 'aberto', push_em = null, veiculo = 'moto';
commit;

create or replace function pg_temp.ok(cond boolean, nome text) returns void language plpgsql as $$
begin if cond then raise notice 'ok   %', nome; else raise exception 'FALHOU: %', nome; end if; end $$;
set client_min_messages = notice;
\set S '\'3f000000-0000-0000-0000-000000000001\'::uuid'

-- guarda a configuração para devolver no fim
create temp table _cfg as select valor from public.config_sistema where chave = 'distribuicao';

-- 1) padrão (todos, sem raio, teto 3000): todas as motos válidas
update public.config_sistema set valor = (valor - 'raio_todos_km') || '{"liberar_para":"todos","push_max":3000}' where chave='distribuicao';
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 1700 + 100 - 5, 'sem raio: 1.795 motos (sem carro, sem os 5 casos barrados)');
select pg_temp.ok(not exists (select 1 from public._push_destinos(:S) d where d.token like 'tok-push-0019%' and d.token similar to 'tok-push-00190[1-5]%'), 'barrados: não recebe, bloqueado, recusado, inativo, sem token');
select pg_temp.ok((select token from public._push_destinos(:S) limit 1) like 'tok-push-000001%', 'o mais perto vem primeiro');
select pg_temp.ok((select token from public._push_destinos(:S) offset 1794 limit 1) like 'tok-push-001906%', 'sem posição vem por último');

-- 2) raio de "todos" = 10 km: só até 10 km (n*0,05 ≤ 10 → n ≤ 200)
update public.config_sistema set valor = valor || '{"raio_todos_km":10}' where chave='distribuicao';
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 200, 'raio 10 km: 200 motos');
select pg_temp.ok((select max(dist_km) from public._push_destinos(:S)) <= 10, 'ninguém além de 10 km');

-- 3) teto de 500 avisos (sem raio)
update public.config_sistema set valor = (valor - 'raio_todos_km') || '{"push_max":500}' where chave='distribuicao';
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 500, 'teto 500');
select pg_temp.ok((select max(dist_km) from public._push_destinos(:S)) <= 25.1, 'teto pega os 500 mais perto');

-- 4) "Só quem está com o Disponível ligado": ninguém recebe push
update public.config_sistema set valor = valor || '{"liberar_para":"disponiveis","push_max":3000}' where chave='distribuicao';
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 0, 'disponiveis: nenhum push');
update public.config_sistema set valor = valor || '{"liberar_para":"todos"}' where chave='distribuicao';

-- 5) frete de carro: carro + utilitário (veículos liberados hoje: moto e carro)
update public.servicos set veiculo = 'carro' where id = :S;
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 200, 'frete de carro: só os 200 carros');
update public.servicos set veiculo = 'moto' where id = :S;

-- 6) frete fechado não avisa; avisa uma vez só
update public.servicos set status = 'cancelado' where id = :S;
select pg_temp.ok((select count(*) from public._push_destinos(:S)) = 0, 'frete cancelado: ninguém');
select pg_temp.ok(not public._push_marcar(:S), 'frete cancelado: não marca');
update public.servicos set status = 'aberto', push_em = null where id = :S;
select pg_temp.ok(public._push_marcar(:S), '1ª marcação');
select pg_temp.ok(not public._push_marcar(:S), '2ª marcação recusada');

-- 7) configuração: guarda liberar_para e push_max mesmo quando a tela não manda; recusa valor errado
select pg_temp.ok((public._cfg_distribuicao((select valor from public.config_sistema where chave='distribuicao') - 'liberar_para' - 'push_max'))->>'liberar_para' = 'todos', 'liberar_para fica quando não vem');
select pg_temp.ok((public._cfg_distribuicao((select valor from public.config_sistema where chave='distribuicao') || '{"liberar_para":"disponiveis"}'))->>'liberar_para' = 'disponiveis', 'liberar_para muda quando vem');
do $$ begin perform public._cfg_distribuicao((select valor from public.config_sistema where chave='distribuicao') || '{"liberar_para":"x"}');
  raise exception 'FALHOU: aceitou liberar_para errado'; exception when raise_exception then
  if sqlerrm like 'FALHOU%' then raise; end if; raise notice 'ok   recusa liberar_para errado'; end $$;

-- 8) permissões: o app (authenticated) só salva/apaga o próprio token
select pg_temp.ok(not has_function_privilege('authenticated', 'public._push_destinos(uuid)', 'execute'), 'app não lê destinos');
select pg_temp.ok(not has_function_privilege('authenticated', 'public._push_marcar(uuid)', 'execute'), 'app não marca');
select pg_temp.ok(not has_function_privilege('authenticated', 'public._push_tokens_apagar(text[])', 'execute'), 'app não apaga tokens dos outros');
select pg_temp.ok(not has_table_privilege('authenticated', 'public.push_tokens', 'select'), 'app não lê a tabela de tokens');
select pg_temp.ok(has_function_privilege('authenticated', 'public.push_token_salvar(text)', 'execute'), 'app salva o próprio token');
select pg_temp.ok(not has_function_privilege('anon', 'public.push_token_salvar(text)', 'execute'), 'sem login não salva');

-- 9) tempo: 2.000 destinatários
\timing on
select count(*) as destinos_2000 from public._push_destinos(:S);
\timing off

-- limpa tudo
update public.config_sistema set valor = (select valor from _cfg) where chave = 'distribuicao';
begin;
set local session_replication_role = replica;
delete from public.servicos where id = :S;
delete from public.push_tokens where user_id in (select id from _m);
delete from public.localizacoes where user_id in (select id from _m);
delete from public.perfis where user_id in (select id from _m) or user_id = '3e000000-0000-0000-0000-000000000001';
delete from public.membros where user_id in (select id from _m) or user_id = '3e000000-0000-0000-0000-000000000001';
delete from auth.users where id in (select id from _m) or id = '3e000000-0000-0000-0000-000000000001';
commit;
\echo 'push.sql: TODOS OK'
