-- testes/tempo-real.sql — roda no ESPELHO depois da 90 (termina com erro na primeira falha)
-- psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/tempo-real.sql
-- Antes da 90 falha (não existem servico_rota/servico_rota_guardar/rastreio_rota e mensagens está na publicação).
\set ON_ERROR_STOP 1
begin;
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000e901', 'loja.tr@teste.invalid'),
  ('00000000-0000-0000-0000-00000000e902', 'outra.tr@teste.invalid');

do $$
declare sid uuid; sid2 uuid; ver text := repeat('ab', 16); ver2 text := repeat('cd', 16); r text; ok boolean; e text;
  -- rota de verdade (polyline precisão 5), 3 pontos em São Paulo
  rota text := '~j`oC~_yzGf^f^f^f^';
begin
  -- 1) permissões
  if to_regclass('public.servico_rota') is null then raise exception 'FALHA: tabela servico_rota não existe'; end if;
  if to_regprocedure('public.servico_rota_guardar(uuid,text)') is null then raise exception 'FALHA: servico_rota_guardar não existe'; end if;
  if to_regprocedure('public.rastreio_rota(text)') is null then raise exception 'FALHA: rastreio_rota não existe'; end if;
  if has_function_privilege('anon', 'public.servico_rota_guardar(uuid,text)', 'execute') then raise exception 'FALHA: anon executa servico_rota_guardar'; end if;
  if not has_function_privilege('authenticated', 'public.servico_rota_guardar(uuid,text)', 'execute') then raise exception 'FALHA: authenticated sem servico_rota_guardar'; end if;
  if not has_function_privilege('anon', 'public.rastreio_rota(text)', 'execute') then raise exception 'FALHA: anon sem rastreio_rota (link do cliente)'; end if;
  if exists (select 1 from pg_proc where oid in ('public.servico_rota_guardar(uuid,text)'::regprocedure, 'public.rastreio_rota(text)'::regprocedure)
             and coalesce(array_to_string(proacl, ','), '') ~ '(^|,)=X') then raise exception 'FALHA: PUBLIC executa função nova'; end if;
  if has_table_privilege('anon', 'public.servico_rota', 'select') or has_table_privilege('authenticated', 'public.servico_rota', 'select')
     or has_table_privilege('authenticated', 'public.servico_rota', 'insert') or has_table_privilege('authenticated', 'public.servico_rota', 'update') then
    raise exception 'FALHA: servico_rota aberta direto para anon/authenticated'; end if;
  if not (select relrowsecurity from pg_class where oid = 'public.servico_rota'::regclass) then raise exception 'FALHA: servico_rota sem RLS'; end if;
  raise notice 'OK permissões';

  -- 2) publicação do tempo real: mensagens fora, docs continua
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'mensagens') then
    raise exception 'FALHA: mensagens ainda na publicação supabase_realtime'; end if;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'docs') then
    raise exception 'FALHA: docs saiu da publicação (o sistema da equipe usa)'; end if;
  raise notice 'OK publicação';

  -- 3) guardar e ler a rota
  insert into public.servicos (criado_por, retirada, paradas, km, veiculo, valor, rastreio_ver)
  values ('00000000-0000-0000-0000-00000000e901', '{"e":"Rua A, 1","la":-23.6,"lo":-46.5}', '[{"e":"Rua B, 2","la":-23.61,"lo":-46.51}]', 3, 'moto', 20, ver)
  returning id into sid;
  insert into public.servicos (criado_por, retirada, paradas, km, veiculo, valor, rastreio_ver)
  values ('00000000-0000-0000-0000-00000000e901', '{"e":"Rua C, 3","la":-23.6,"lo":-46.5}', '[{"e":"Rua D, 4","la":-23.61,"lo":-46.51}]', 3, 'moto', 20, ver2)
  returning id into sid2;

  set local role authenticated;
  -- outra pessoa não grava
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000e902","role":"authenticated"}', true);
  begin perform public.servico_rota_guardar(sid, rota); raise exception 'FALHA: outra pessoa gravou a rota';
  exception when raise_exception then if sqlerrm like 'FALHA%' then raise; end if; end;
  -- quem soltou grava
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000e901","role":"authenticated"}', true);
  if not public.servico_rota_guardar(sid, rota) then raise exception 'FALHA: quem soltou não gravou'; end if;
  -- rota com caractere fora do formato
  begin perform public.servico_rota_guardar(sid, 'abc def<script>'); raise exception 'FALHA: aceitou rota inválida';
  exception when raise_exception then if sqlerrm like 'FALHA%' then raise; end if; end;
  begin perform public.servico_rota_guardar(sid, repeat('?', 6001)); raise exception 'FALHA: aceitou rota grande demais';
  exception when raise_exception then if sqlerrm like 'FALHA%' then raise; end if; end;
  -- tabela não abre direto
  begin perform 1 from public.servico_rota; raise exception 'FALHA: authenticated leu servico_rota direto';
  exception when insufficient_privilege then null; end;

  -- leitura pelo link (anon)
  set local role anon;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  r := public.rastreio_rota(ver);
  if r is distinct from rota then raise exception 'FALHA: rastreio_rota devolveu %', r; end if;
  if public.rastreio_rota(ver2) is not null then raise exception 'FALHA: frete sem rota devolveu algo'; end if;
  if public.rastreio_rota('nao-e-token') is not null then raise exception 'FALHA: token inválido devolveu algo'; end if;
  if public.rastreio_rota(repeat('0', 32)) is not null then raise exception 'FALHA: token inexistente devolveu algo'; end if;
  reset role;
  raise notice 'OK guardar/ler';

  -- 4) frete concluído não regrava; rota com mais de 7 dias é apagada aos poucos
  update public.servico_rota set criado_em = now() - interval '8 days' where servico_id = sid;
  update public.servicos set status = 'concluido' where id = sid;
  set local role authenticated;
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000e901","role":"authenticated"}', true);
  if public.servico_rota_guardar(sid, rota) then raise exception 'FALHA: gravou rota de frete concluído'; end if;
  if not public.servico_rota_guardar(sid2, rota) then raise exception 'FALHA: não gravou o segundo frete'; end if;
  reset role;
  if exists (select 1 from public.servico_rota where servico_id = sid) then raise exception 'FALHA: rota de 8 dias não foi apagada'; end if;
  if not exists (select 1 from public.servico_rota where servico_id = sid2) then raise exception 'FALHA: apagou a rota nova'; end if;
  -- apagar o frete apaga a rota
  delete from public.servicos where id = sid2;
  if exists (select 1 from public.servico_rota where servico_id = sid2) then raise exception 'FALHA: rota ficou sem frete'; end if;
  raise notice 'OK limpeza';

  -- 5) funções que continuam iguais (sem mudança de permissão)
  if not has_function_privilege('anon', 'public.rastreio_ver(text)', 'execute') then raise exception 'FALHA: rastreio_ver'; end if;
  if has_function_privilege('anon', 'public.chat_listar(uuid,bigint)', 'execute') then raise exception 'FALHA: anon executa chat_listar'; end if;
  if has_function_privilege('anon', 'public.servico_mapa(uuid)', 'execute') then raise exception 'FALHA: anon executa servico_mapa'; end if;
end $$;
rollback;
\echo 'testes/tempo-real.sql: TODOS OK'
