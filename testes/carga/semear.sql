-- Enche um banco ESPELHO (nunca a produção) com dados inventados para teste de carga.
-- Uso: psql -h /tmp -p 5434 -U postgres -d nano -v nm=2000 -v nl=300 -v nab=200 -v nfr=500 -v nhist=50000 -v nav=200000 -v nmsg=100000 -f semear.sql
--   nm = motoboys, nl = quem solta, nab = fretes abertos, nfr = fretes em andamento, nhist = fretes antigos concluídos,
--   nav = avisos, nmsg = mensagens de chat
\set ON_ERROR_STOP 1
set session_replication_role = replica;   -- pula gatilhos só na semeadura
truncate public.candidaturas, public.avisos, public.mensagens, public.disp_tokens, public.localizacoes,
         public.servico_trilha, public.servico_tokens, public.rastreios, public.servicos, public.membros, public.perfis cascade;
delete from auth.users;
drop table if exists public.carga_ids;
create table public.carga_ids (n int, tipo text, uid uuid, token text, primary key (tipo, n));
insert into public.carga_ids select g, 'moto', gen_random_uuid(), md5('m'||g)||md5('mm'||g) from generate_series(1, :nm) g;
insert into public.carga_ids select g, 'loja', gen_random_uuid(), null from generate_series(1, :nl) g;
insert into public.carga_ids select g, 'adm', gen_random_uuid(), null from generate_series(1, 3) g;
insert into auth.users (id, email, email_confirmed_at, created_at, updated_at)
  select uid, tipo||n||'@teste.invalid', now(), now(), now() from public.carga_ids;
-- stub igual ao da Supabase (o 00-stub.sql do espelho não tem o nullif em claim.sub)
create or replace function auth.uid() returns uuid language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.sub', true),''), (nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'sub'))::uuid $$;
create or replace function auth.role() returns text language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claim.role', true),''), (nullif(current_setting('request.jwt.claims', true),'')::jsonb->>'role')) $$;
-- perfis inventados (Grande SP)
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, status, criado_em, atualizado_em,
                           envia, recebe, disponivel, disponivel_em, quer_veiculos, aprovado_em, visto_em)
  select uid, tipo||n||'@teste.invalid', case when tipo='moto' then 'prestador' else 'contratante' end, 'pf', 'Teste '||tipo||' '||n,
         lpad((n + case tipo when 'moto' then 0 when 'loja' then 5000000 else 9000000 end)::text, 11, '0'), '119'||lpad(n::text,8,'0'), 'São Paulo',
         case when tipo='moto' then 'moto' end, case when tipo='moto' then 'TST'||lpad(n::text,4,'0') end, 'aprovado', now(), now(),
         tipo<>'moto', tipo='moto', tipo='moto', now(), case when tipo='moto' then array['moto'] end, now(), now()
  from public.carga_ids;
insert into public.membros (user_id, email, papel, ativo, criado_em, nome, telefone, permissoes)
  select uid, tipo||n||'@teste.invalid', case tipo when 'moto' then 'prestador' when 'loja' then 'contratante' else case when n=1 then 'dono' else 'admin' end end,
         true, now(), 'Teste '||tipo||' '||n, '119'||lpad(n::text,8,'0'), '{}'::jsonb
  from public.carga_ids;
insert into public.localizacoes (user_id, lat, lon, atualizado_em)
  select uid, -23.55 + (random()-0.5)*0.4, -46.63 + (random()-0.5)*0.4, now() - interval '10 seconds' from public.carga_ids where tipo='moto';
insert into public.disp_tokens (token_hash, user_id, criado_em, usado_em)
  select encode(sha256(convert_to(token,'UTF8')),'hex'), uid, now(), now() from public.carga_ids where tipo='moto';
-- fretes: histórico concluído, abertos e em andamento
create temp table _l as select n, uid from public.carga_ids where tipo='loja';
create temp table _m as select n, uid from public.carga_ids where tipo='moto';
create index on _l(n); create index on _m(n); analyze _l; analyze _m;
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em, concluido_em, forma_pag, valor_inicial)
  overriding system value
  select g, (select uid from _l where n = 1 + g % :nl), 
         jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Rua Teste, '||g||', São Paulo', 'feito_em', now()),
         jsonb_build_array(jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Av Teste, '||g, 'feito_em', now())),
         5 + random()*15, 30, 'moto', 20 + round((random()*30)::numeric,2), 'concluido', (select uid from _m where n = 1 + g % :nm),
         now() - (g||' minutes')::interval, now() - (g||' minutes')::interval, now() - (g||' minutes')::interval, 'pix', 20
  from generate_series(1, :nhist) g;
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, criado_em, atualizado_em, forma_pag, valor_inicial)
  overriding system value
  select :nhist + g, (select uid from _l where n = 1 + g % :nl),
         jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Rua Aberta, '||g||', São Paulo'),
         jsonb_build_array(jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Av Destino, '||g)),
         5 + random()*15, 30, 'moto', 25, 'aberto', now() - ((g % 15)||' minutes')::interval, now(), 'pix', 25
  from generate_series(1, :nab) g;
insert into public.servicos (numero, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em, iniciado_em, forma_pag, valor_inicial, rastreio_ver)
  overriding system value
  select :nhist + :nab + g, (select uid from _l where n = 1 + g % :nl),
         jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Rua Andamento, '||g, 'feito_em', now()),
         jsonb_build_array(jsonb_build_object('la', -23.55+(random()-0.5)*0.3, 'lo', -46.63+(random()-0.5)*0.3, 'e', 'Av Fim, '||g)),
         8, 30, 'moto', 30, 'em_andamento', (select uid from _m where n = g), now() - interval '20 minutes', now(), now() - interval '15 minutes', 'pix', 30, md5('v'||g)
  from generate_series(1, :nfr) g;
insert into public.rastreios (token_moto, token_ver, titulo, status, lat, lon, atualizado_em, iniciado_em, criado_em, origem, destinos, km)
  select md5('t'||g), md5('v'||g), 'Frete teste '||g, 'em_rota', -23.55, -46.63, now() - interval '30 seconds', now() - interval '15 minutes', now(),
         '{}'::jsonb, '[]'::jsonb, 8 from generate_series(1, :nfr) g;
update public.servicos set recebido_em = concluido_em, pago_em = concluido_em where status = 'concluido';
insert into public.servico_tokens (servico_id, token_moto) select s.id, md5('t'||(s.numero - :nhist - :nab)) from public.servicos s where s.status='em_andamento';
insert into public.servico_trilha (servico_id, pontos) select id, '[]'::jsonb from public.servicos where status='em_andamento';
insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
  select s.id, m.uid, 'ativa', 2, now() from (select id, row_number() over () r from public.servicos where status='aberto') s
  join _m m on m.n = 1 + (s.r % :nm);
insert into public.avisos (user_id, tipo, titulo, texto, criado_em)
  select (select uid from public.carga_ids where tipo='moto' and n = 1 + g % :nm), 'servico', 'Aviso teste', 'Texto inventado', now() - (g||' seconds')::interval
  from generate_series(1, :nav) g;
insert into public.mensagens (servico_id, autor, texto)
  select (select id from public.servicos where numero = 1 + g % :nhist), (select uid from _m where n = 1 + g % :nm), 'mensagem inventada '||g
  from generate_series(1, :nmsg) g;
set session_replication_role = origin;
grant select on public.carga_ids to anon, authenticated;
analyze;
select tipo, count(*) from public.carga_ids group by 1;
select status, count(*) from public.servicos group by 1;
select pg_size_pretty(pg_database_size(current_database())) tamanho;
-- mapa dos fretes em andamento para os scripts (f = 1..nfr; motoboy n = f)
drop table if exists public.carga_fretes;
create table public.carga_fretes as
  select (s.numero - :nhist - :nab)::int f, s.id, s.criado_por loja, s.rastreio_ver ver, md5('t'||(s.numero - :nhist - :nab)) tmoto
  from public.servicos s where s.status = 'em_andamento';
alter table public.carga_fretes add primary key (f);
grant select on public.carga_fretes to anon, authenticated;
