-- Gera dados INVENTADOS no banco ESPELHO local para medir desempenho em escala.
-- NUNCA rode isto na produção (apaga as tabelas antes de encher).
-- Uso: psql -d espelho_banco -v moto=1000 -v emp=300 -v serv=50000 -v avisos=2000000 -v msgs=200000 -v trilha=0.2 -f banco-carga.sql
--   moto = motoboys, emp = empresas (quem solta), serv = fretes, avisos, msgs = mensagens de chat,
--   trilha = fração dos fretes feitos que tem trilha GPS guardada (0..1; cada trilha ~150 pontos).
-- Usuários de teste fixos (para os testes de tempo):
--   dono  = 00000000-0000-0000-0000-00000000d000   admin = 00000000-0000-0000-0000-00000000a000
--   motoboy n  = 10000000-0000-0000-0000-<n em 12 dígitos>  (token do aparelho = sha256('tok'||n) em hex)
--   empresa n  = 20000000-0000-0000-0000-<n em 12 dígitos>
\set ON_ERROR_STOP 1
select current_database() like 'espelho%' as ok \gset
\if :ok
\else
  \echo 'recusado: só roda em banco espelho_*'
  \quit
\endif
set session_replication_role = replica;  -- sem gatilhos durante a carga (não gera avisos/créditos automáticos)
set synchronous_commit = off;
select setseed(0.42);
truncate public.avisos, public.candidaturas, public.mensagens, public.servico_trilha, public.servico_tokens, public.rastreios,
         public.servicos, public.localizacoes, public.disp_tokens, public.comunicados_lidos, public.comunicados,
         public.creditos_mov, public.documentos, public.perfis, public.membros restart identity cascade;
delete from auth.users;

create temp table _u as
  select '00000000-0000-0000-0000-00000000d000'::uuid id, 'dono' papel, 0 n
  union all select '00000000-0000-0000-0000-00000000a000'::uuid, 'admin', 0
  union all select ('10000000-0000-0000-0000-'||lpad(g::text,12,'0'))::uuid, 'prestador', g from generate_series(1, :moto) g
  union all select ('20000000-0000-0000-0000-'||lpad(g::text,12,'0'))::uuid, 'contratante', g from generate_series(1, :emp) g;

insert into auth.users (id, email) select id, papel||n||'@teste.invalid' from _u;
insert into public.membros (user_id, email, papel, nome, permissoes)
  select id, papel||n||'@teste.invalid', papel, initcap(papel)||' '||n,
         case when papel='admin' then '{"ver_painel":true,"ver_ocorrencias":true,"ver_financeiro":true}'::jsonb else '{}'::jsonb end from _u;
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, status, envia, recebe, disponivel,
                           disponivel_em, pix_tipo, pix_chave, pix_nome, pix_banco, marca_nome, marca_logo, aprovado_em)
  select id, papel||n||'@teste.invalid',
         case when papel='prestador' then 'prestador' else 'contratante' end,
         case when papel='contratante' then 'pj' else 'pf' end,
         'Fulano Teste '||papel||' '||n, 'DOC'||papel||n, '1199'||lpad(n::text,7,'0'), 'São Paulo',
         case when papel='prestador' then (case when random() < 0.85 then 'moto' else 'carro' end) end,
         case when papel='prestador' then 'TST'||lpad(n::text,4,'0') end,
         'aprovado', papel in ('contratante','dono','admin'), papel='prestador',
         papel='prestador' and random() < 0.35, now() - random()*interval '3 hours',
         'aleatoria', md5(id::text), 'Titular Teste '||n, 'Banco Teste',
         case when papel='contratante' then 'Loja Teste '||n end,
         -- 20% das empresas com logo de ~60 KB guardado na própria linha (como o app faz)
         case when papel='contratante' and random() < 0.2 then
           'data:image/png;base64,'||(select string_agg(md5(n::text||x::text), '') from generate_series(1, 1900) x) end,
         now() - interval '200 days'
  from _u;

-- posição atual de cada motoboy (1 linha por pessoa) ao redor de São Paulo
insert into public.localizacoes (user_id, lat, lon, atualizado_em)
  select id, -23.55 + (random()-0.5)*0.3, -46.63 + (random()-0.5)*0.3, now() - random()*interval '40 minutes'
  from _u where papel='prestador';

insert into public.disp_tokens (token_hash, user_id, criado_em)
  select encode(sha256(convert_to(encode(sha256(convert_to('tok'||n,'UTF8')),'hex'),'UTF8')),'hex'), id, now() - interval '1 day'
  from _u where papel='prestador';

-- fretes: espalhados nos últimos 180 dias; os recentes têm abertos/aceitos/em andamento
create temp table _s as
with base as (
  select g, random() r1, random() r2, random() r3,
         now() - (case when g > :serv - least(200, greatest(5, :serv/100)) then random()*interval '30 minutes'
                       else random()*interval '180 days' end) as criado
  from generate_series(1, :serv) g
)
select g, gen_random_uuid() id, criado,
       ('20000000-0000-0000-0000-'||lpad((1 + floor(r1 * :emp))::int::text,12,'0'))::uuid criado_por,
       case when g > :serv - least(200, greatest(5, :serv/100)) then
              (case when r2 < 0.5 then 'aberto' when r2 < 0.75 then 'aceito' else 'em_andamento' end)
            when r2 < 0.08 then 'cancelado' else 'concluido' end status,
       ('10000000-0000-0000-0000-'||lpad((1 + floor(r3 * :moto))::int::text,12,'0'))::uuid moto,
       -23.55 + (random()-0.5)*0.3 la, -46.63 + (random()-0.5)*0.3 lo,
       1 + floor(random()*3)::int np, md5(random()::text) ver, md5(random()::text) tok
from base;

insert into public.servicos (id, criado_por, retirada, paradas, km, minutos, veiculo, valor, status, pego_por, criado_em, atualizado_em,
                             rastreio_ver, iniciado_em, concluido_em, pago_em, recebido_em, forma_pag, aceita_encaixe)
overriding system value
select s.id, s.criado_por,
       jsonb_build_object('e','Rua Teste '||s.g||', São Paulo','la',s.la,'lo',s.lo,
                          'feito_em', case when s.status in ('em_andamento','concluido') then s.criado + interval '20 minutes' end),
       (select jsonb_agg(jsonb_build_object('e','Av Teste '||s.g||'-'||k,'la',s.la+(random()-0.5)*0.1,'lo',s.lo+(random()-0.5)*0.1,
                          'feito_em', case when s.status='concluido' then s.criado + interval '50 minutes' end)) from generate_series(1,s.np) k),
       round((3 + random()*20)::numeric,1), 30, case when random() < 0.9 then 'moto' else 'carro' end,
       round((20 + random()*40)::numeric,2), s.status,
       case when s.status in ('aceito','em_andamento','concluido') then s.moto end,
       s.criado, s.criado + interval '1 hour',
       case when s.status <> 'aberto' then s.ver end,
       case when s.status in ('em_andamento','concluido') then s.criado + interval '20 minutes' end,
       case when s.status = 'concluido' then s.criado + interval '55 minutes' end,
       case when s.status = 'concluido' then s.criado + interval '2 hours' end,
       case when s.status = 'concluido' and s.criado < now() - interval '2 days' then s.criado + interval '3 hours' end,
       'pix', random() < 0.3
from _s s;

insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
select s.id, s.moto, case when s.status = 'aberto' then 'ativa' when s.status = 'cancelado' then 'recusada' else 'escolhida' end, 2.5, s.criado + interval '1 minute'
from _s s;
insert into public.candidaturas (servico_id, prestador_id, status, distancia_km, criado_em)
select s.id, ('10000000-0000-0000-0000-'||lpad((1 + ((floor(random()* :moto)::int + 1) % :moto))::text,12,'0'))::uuid,
       case when s.status = 'aberto' then 'ativa' else 'recusada' end, 4.0, s.criado + interval '2 minutes'
from _s s where random() < 0.6
on conflict do nothing;

insert into public.rastreios (token_moto, token_ver, titulo, origem, destinos, km, status, lat, lon, atualizado_em, iniciado_em, finalizado_em, criado_em)
select s.tok, s.ver, 'Serviço '||s.g, jsonb_build_object('la',s.la,'lo',s.lo), '[]'::jsonb, 10,
       case s.status when 'concluido' then 'finalizado' when 'em_andamento' then 'em_rota' else 'aguardando' end,
       s.la, s.lo, s.criado + interval '50 minutes', s.criado + interval '20 minutes',
       case when s.status='concluido' then s.criado + interval '55 minutes' end, s.criado
from _s s where s.status <> 'aberto';
insert into public.servico_tokens (servico_id, token_moto) select s.id, s.tok from _s s where s.status <> 'aberto';

-- trilha GPS: 150 pontos [lat, lon, epoch] por frete feito (fração :trilha), mais as em andamento
insert into public.servico_trilha (servico_id, pontos)
select s.id, (select jsonb_agg(jsonb_build_array(round((s.la + k*0.0003)::numeric,5), round((s.lo + k*0.0002)::numeric,5),
                                                  extract(epoch from s.criado)::bigint + k*10) order by k)
              from generate_series(1,150) k)
from _s s where s.status = 'em_andamento' or (s.status = 'concluido' and random() < :trilha);

-- chat: :msgs mensagens nos fretes que tiveram motoboy
insert into public.mensagens (servico_id, autor, texto, criado_em)
select s.id, case when random() < 0.5 then s.criado_por else s.moto end,
       'Mensagem de teste número '||x.m||' sobre a retirada e a entrega', s.criado + (x.m % 50) * interval '1 minute'
from (select m, 1 + (m % greatest(1, (select count(*) from _s where status <> 'aberto' and status <> 'cancelado')))::int k from generate_series(1, :msgs) m) x
join (select row_number() over () rn, * from _s where status <> 'aberto' and status <> 'cancelado') s on s.rn = x.k;

-- avisos: :avisos espalhados entre todos os usuários (o app não apaga avisos antigos)
insert into public.avisos (user_id, tipo, titulo, texto, servico_id, criado_em)
select u.id, 'chat', '💬 Aviso de teste '||g, 'Texto do aviso de teste '||g, null, now() - (( :avisos - g) * interval '5 seconds')
from generate_series(1, :avisos) g
join (select row_number() over () rn, id from _u) u on u.rn = 1 + (g % (select count(*) from _u));

insert into public.comunicados (titulo, texto, criado_por, status, destino, decidido_por, criado_em)
select 'Comunicado '||g, 'Texto do comunicado de teste '||g, '00000000-0000-0000-0000-00000000a000',
       case when g % 5 = 0 then 'pendente' else 'aprovado' end, (array['todos','envia','recebe','todos'])[1 + g % 4],
       case when g % 5 = 0 then null else '00000000-0000-0000-0000-00000000d000'::uuid end, now() - g * interval '1 day'
from generate_series(1, 30) g;

reset session_replication_role;
analyze;
select (select count(*) from public.perfis) perfis, (select count(*) from public.servicos) servicos,
       (select count(*) from public.servicos where status='aberto') abertos,
       (select count(*) from public.avisos) avisos, (select count(*) from public.mensagens) mensagens,
       (select count(*) from public.servico_trilha) trilhas, pg_size_pretty(pg_database_size(current_database())) tamanho;
