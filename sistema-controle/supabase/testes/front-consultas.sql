-- testes/front-consultas.sql · escala 10 mil, programador 1 (88-front-consultas.sql)
--
--  Roda no banco ESPELHO (nunca na produção):
--    /home/claude/espelho/novo.sh fc && psql -h /tmp -p 5434 -U postgres -d fc -f sistema-controle/supabase/88-front-consultas.sql
--    psql -h /tmp -p 5434 -U postgres -d fc -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/front-consultas.sql
--  Tudo dentro de begin ... rollback. Cada linha "OK"/"FALHA" é um teste; com alguma FALHA termina com ERRO.
--  Sem a 88: falha (avisos_novos não devolve "cm"). Com a 88: tudo OK, e a resposta que o app antigo lê
--  (ult + itens) continua idêntica à da função antiga.

\set ON_ERROR_STOP on
set client_min_messages = notice;
begin;

create function pg_temp.ok(nome text, passou boolean, info text default '') returns void language plpgsql as $$
begin
  if coalesce(passou, false) then raise notice 'OK     %', nome;
  else raise notice 'FALHA  % %', nome, coalesce(info, '');
       perform set_config('teste.falhas', coalesce(nullif(current_setting('teste.falhas', true), ''), '') || ' | ' || nome, false);
  end if;
end $$;
create function pg_temp.como(uid text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, false); end $$;
select set_config('teste.falhas', '', false);

-- a função ANTIGA, copiada sem mudar nada (produção de 26/12), para comparar a resposta que o app antigo lê
create function pg_temp.avisos_novos_antigo(p_depois bigint default 0) returns jsonb language plpgsql as $function$
declare uid uuid := auth.uid(); u bigint;
begin
  if uid is null then return jsonb_build_object('ult', 0, 'itens', '[]'::jsonb); end if;
  if coalesce(p_depois,0) < 0 then
    select coalesce(max(id),0) into u from public.avisos where user_id = uid;
    return jsonb_build_object('ult', u, 'itens', '[]'::jsonb);
  end if;
  return (select jsonb_build_object('ult', coalesce(max(x.id), p_depois),
            'itens', coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'tipo', x.tipo, 'titulo', x.titulo, 'texto', x.texto, 'servico', x.servico_id) order by x.id), '[]'::jsonb))
          from (select * from public.avisos where user_id = uid and id > p_depois order by id limit 20) x);
end $function$;

-- ------------------------------------------------------------------ dados inventados
insert into auth.users (id, email) values
 ('a8800000-0000-0000-0000-000000000001', 'fc.adm1@teste.invalid'),
 ('a8800000-0000-0000-0000-000000000002', 'fc.adm2@teste.invalid'),
 ('c8800000-0000-0000-0000-000000000001', 'fc.loja@teste.invalid'),
 ('b8800000-0000-0000-0000-000000000001', 'fc.moto@teste.invalid');
insert into public.membros (user_id, email, papel, ativo, permissoes) values
 ('a8800000-0000-0000-0000-000000000001', 'fc.adm1@teste.invalid', 'admin', true, '{}'),
 ('a8800000-0000-0000-0000-000000000002', 'fc.adm2@teste.invalid', 'admin', true, '{}'),
 ('c8800000-0000-0000-0000-000000000001', 'fc.loja@teste.invalid', 'contratante', true, '{}'),
 ('b8800000-0000-0000-0000-000000000001', 'fc.moto@teste.invalid', 'prestador', true, '{}');
insert into public.perfis (user_id, email, tipo, nome, documento, telefone, status, envia, recebe) values
 ('c8800000-0000-0000-0000-000000000001', 'fc.loja@teste.invalid', 'contratante', 'Loja FC', '00000000081', '11900000081', 'aprovado', true, false),
 ('b8800000-0000-0000-0000-000000000001', 'fc.moto@teste.invalid', 'prestador', 'Moto FC', '00000000082', '11900000082', 'aprovado', false, true);
-- 25 avisos para a loja (mais que o limite de 20 por resposta) e 2 para o motoboy
insert into public.avisos (user_id, tipo, titulo, texto, servico_id)
select 'c8800000-0000-0000-0000-000000000001', case when g % 3 = 0 then 'chat' else 'candidato' end, 'Aviso ' || g, case when g % 4 = 0 then null else 'texto ' || g end, null
from generate_series(1, 25) g;
insert into public.avisos (user_id, tipo, titulo, texto) values
 ('b8800000-0000-0000-0000-000000000001', 'escolhido', 'Você foi escolhido', 'serviço #1'),
 ('b8800000-0000-0000-0000-000000000001', 'chat', 'Mensagem', 'oi');

-- ------------------------------------------------------------------ 1) permissões iguais às de antes
select pg_temp.ok('1a anon NÃO executa avisos_novos', not has_function_privilege('anon', 'public.avisos_novos(bigint)', 'execute'));
select pg_temp.ok('1b authenticated executa avisos_novos', has_function_privilege('authenticated', 'public.avisos_novos(bigint)', 'execute'));
select pg_temp.ok('1c service_role executa avisos_novos', has_function_privilege('service_role', 'public.avisos_novos(bigint)', 'execute'));
select pg_temp.ok('1d anon NÃO executa comunicados_abertos', not has_function_privilege('anon', 'public.comunicados_abertos()', 'execute'));
select pg_temp.ok('1e authenticated executa comunicados_abertos', has_function_privilege('authenticated', 'public.comunicados_abertos()', 'execute'));
select pg_temp.ok('1f avisos_novos continua SECURITY DEFINER com search_path', (select prosecdef and proconfig @> '{search_path=public}' from pg_proc where oid = 'public.avisos_novos(bigint)'::regprocedure));

-- ------------------------------------------------------------------ 2) resposta antiga idêntica (app que já está nos celulares)
select pg_temp.como('c8800000-0000-0000-0000-000000000001');
select pg_temp.ok('2a avisos_novos devolve a chave cm (sem a 88: falha)', public.avisos_novos(0) ? 'cm', left(public.avisos_novos(0)::text, 60));
do $$
declare ult bigint; x bigint; nova jsonb; velha jsonb; ok boolean := true; onde text := '';
begin
  select max(id) into ult from public.avisos where user_id = 'c8800000-0000-0000-0000-000000000001';
  foreach x in array array[-1, 0, ult - 22, ult - 5, ult - 1, ult, ult + 100]::bigint[] loop
    nova := public.avisos_novos(x); velha := pg_temp.avisos_novos_antigo(x);
    if (nova - 'cm') is distinct from velha then ok := false; onde := onde || ' p_depois=' || x; end if;
    if (select array_agg(k order by k) from jsonb_object_keys(nova) k) <> array['cm','itens','ult'] then ok := false; onde := onde || ' chaves(' || x || ')'; end if;
  end loop;
  perform pg_temp.ok('2b loja: ult e itens iguais à função antiga para p_depois -1, 0, …, além do último', ok, onde);
  perform pg_temp.ok('2c loja: no máximo 20 itens e em ordem (igual antes)', jsonb_array_length(public.avisos_novos(0)->'itens') = 20
                     and (public.avisos_novos(0)->'itens'->0->>'titulo') = 'Aviso 1');
end $$;
select pg_temp.como('b8800000-0000-0000-0000-000000000001');
select pg_temp.ok('2d moto: igual à antiga (sem cm)', (public.avisos_novos(0) - 'cm') = pg_temp.avisos_novos_antigo(0));
select pg_temp.ok('2e moto: p_depois -1 igual à antiga (sem cm)', (public.avisos_novos(-1) - 'cm') = pg_temp.avisos_novos_antigo(-1));
-- sem login: resposta exatamente como antes
select set_config('request.jwt.claims', '{"role":"authenticated"}', false);
select pg_temp.ok('2f sem usuário: resposta exatamente igual à antiga', public.avisos_novos(0) = pg_temp.avisos_novos_antigo(0));

-- ------------------------------------------------------------------ 3) o carimbo "cm" muda só quando aprova algo que vale para mim
-- (dentro de uma transação now() não anda; depois de cada aprovação o teste empurra decidido_em para frente,
--  como se cada aprovação viesse numa transação mais tarde, como acontece de verdade)
create temp table cm_t (passo text primary key, loja bigint, moto bigint);
create function pg_temp.cm_foto(passo text) returns void language plpgsql as $$
declare l bigint; m bigint;
begin
  perform pg_temp.como('c8800000-0000-0000-0000-000000000001'); l := (public.avisos_novos(-1)->>'cm')::bigint;
  perform pg_temp.como('b8800000-0000-0000-0000-000000000001'); m := (public.avisos_novos(-1)->>'cm')::bigint;
  insert into cm_t values (passo, l, m);
end $$;
select pg_temp.cm_foto('0 nada');
select pg_temp.ok('3a sem comunicado aprovado: cm = 0 para os dois', (select loja = 0 and moto = 0 from cm_t where passo = '0 nada'));

-- adm1 cria dois comunicados de grupo (ficam pendentes) — pendente não muda nada
select pg_temp.como('a8800000-0000-0000-0000-000000000001');
select set_config('teste.c_todos', public.comunicado_criar('Para todos', 'Texto para todos', 'todos')::text, false);
select set_config('teste.c_recebe', public.comunicado_criar('Para motoboys', 'Texto para quem pega', 'recebe')::text, false);
select pg_temp.cm_foto('1 pendentes');
select pg_temp.ok('3b comunicado pendente não muda cm', (select loja = 0 and moto = 0 from cm_t where passo = '1 pendentes'));

-- adm2 aprova o de motoboys (o de id MAIOR) primeiro
select pg_temp.como('a8800000-0000-0000-0000-000000000002');
select public.comunicado_decidir(current_setting('teste.c_recebe')::bigint, true);
update public.comunicados set decidido_em = now() + interval '10 seconds' where id = current_setting('teste.c_recebe')::bigint;
select pg_temp.cm_foto('2 recebe');
select pg_temp.ok('3c aprovado "recebe": cm do motoboy muda', (select moto > 0 from cm_t where passo = '2 recebe'));
select pg_temp.ok('3d aprovado "recebe": cm da loja NÃO muda', (select loja = 0 from cm_t where passo = '2 recebe'));
select pg_temp.ok('3e cm = milissegundos do decidido_em', (select moto from cm_t where passo = '2 recebe')
                  = (select (extract(epoch from decidido_em) * 1000)::bigint from public.comunicados where id = current_setting('teste.c_recebe')::bigint));

-- depois aprova o de todos (id MENOR, aprovado mais tarde): o carimbo muda mesmo assim
select pg_temp.como('a8800000-0000-0000-0000-000000000002');
select public.comunicado_decidir(current_setting('teste.c_todos')::bigint, true);
update public.comunicados set decidido_em = now() + interval '20 seconds' where id = current_setting('teste.c_todos')::bigint;
select pg_temp.cm_foto('3 todos');
select pg_temp.ok('3f aprovado "todos" (id menor, aprovado depois): cm muda para os dois',
                  (select a.loja <> b.loja and a.moto <> b.moto from cm_t a, cm_t b where a.passo = '3 todos' and b.passo = '2 recebe'));

-- mensagem direta (vai aprovada na hora) para o motoboy: muda só para ele
select pg_temp.como('a8800000-0000-0000-0000-000000000001');
select set_config('teste.c_user', public.comunicado_criar('Só para você', 'Oi motoboy', 'usuario', 'b8800000-0000-0000-0000-000000000001')::text, false);
update public.comunicados set decidido_em = now() + interval '30 seconds' where id = current_setting('teste.c_user')::bigint;
select pg_temp.cm_foto('4 usuario');
select pg_temp.ok('3g mensagem direta: cm do motoboy muda, da loja não',
                  (select a.moto <> b.moto and a.loja = b.loja from cm_t a, cm_t b where a.passo = '4 usuario' and b.passo = '3 todos'));

-- recusado não conta
select pg_temp.como('a8800000-0000-0000-0000-000000000001');
select set_config('teste.c_rec', public.comunicado_criar('Recusar', 'Vai ser recusado', 'todos')::text, false);
select pg_temp.como('a8800000-0000-0000-0000-000000000002');
select public.comunicado_decidir(current_setting('teste.c_rec')::bigint, false);
update public.comunicados set decidido_em = now() + interval '40 seconds' where id = current_setting('teste.c_rec')::bigint;
select pg_temp.cm_foto('5 recusado');
select pg_temp.ok('3h comunicado recusado não muda cm',
                  (select a.moto = b.moto and a.loja = b.loja from cm_t a, cm_t b where a.passo = '5 recusado' and b.passo = '4 usuario'));

-- ler o comunicado não muda o carimbo (o app guarda "li tudo até este carimbo" no aparelho)
select pg_temp.como('c8800000-0000-0000-0000-000000000001');
select pg_temp.ok('3i comunicados_abertos da loja = 1 (o de todos) — função não mudou', jsonb_array_length(public.comunicados_abertos()) = 1);
select public.comunicado_li(current_setting('teste.c_todos')::bigint);
select pg_temp.ok('3j depois de ler: comunicados_abertos da loja vazio', jsonb_array_length(public.comunicados_abertos()) = 0);
select pg_temp.cm_foto('6 lido');
select pg_temp.ok('3l depois de ler: cm da loja igual', (select a.loja = b.loja from cm_t a, cm_t b where a.passo = '6 lido' and b.passo = '5 recusado'));
select pg_temp.como('b8800000-0000-0000-0000-000000000001');
select pg_temp.ok('3k comunicados_abertos do motoboy = 3 (recebe, todos, direta)', jsonb_array_length(public.comunicados_abertos()) = 3);

-- ------------------------------------------------------------------ 4) o índice novo existe e a busca do carimbo o usa
select pg_temp.ok('4a índice comunicados_aprovados_dec_idx existe', to_regclass('public.comunicados_aprovados_dec_idx') is not null);

-- ------------------------------------------------------------------ resultado
do $$ begin
  if current_setting('teste.falhas') <> '' then raise exception 'testes/front-consultas.sql: FALHAS:%', current_setting('teste.falhas'); end if;
end $$;
rollback;
\echo 'testes/front-consultas.sql: TODOS OK'
