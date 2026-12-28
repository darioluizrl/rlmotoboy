-- testes/veiculos.sql — veículos novos e regras por veículo (95 + 96), no banco ESPELHO (nunca na produção)
-- Como rodar: banco espelho novo com 84..93 + 95 + 96, depois
--   psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/veiculos.sql
-- A primeira parte (usuários inventados e ajudantes) é a mesma do fluxo.sql.
-- base do teste do fluxo: ajudantes + usuários inventados (roda como postgres)
\set ON_ERROR_STOP 1
set client_min_messages = warning;
create extension if not exists dblink;
drop schema if exists tst cascade;
create schema tst;
grant usage on schema tst to authenticated, anon;
create table tst.u (nome text primary key, id uuid not null, email text not null);
grant select on tst.u to authenticated, anon;
create table tst.log (n serial, ok boolean, msg text);
grant all on tst.log to authenticated, anon; grant usage on sequence tst.log_n_seq to authenticated, anon;

create function tst.id(p text) returns uuid language sql stable as $$ select id from tst.u where nome = p $$;
-- age como o usuário (nome em tst.u) — o "set role authenticated" fica no script
create function tst.como(p text) returns void language plpgsql as $$
declare u tst.u; begin
  select * into u from tst.u where nome = p;
  if u.id is null then raise exception 'usuario de teste % nao existe', p; end if;
  perform set_config('request.jwt.claims', json_build_object('sub',u.id,'role','authenticated','email',u.email)::text, false);
end $$;
create function tst.ok(c boolean, msg text) returns void language plpgsql as $$
begin
  insert into tst.log(ok,msg) values (coalesce(c,false), msg);
  if not coalesce(c,false) then
    if current_setting('tst.continuar', true) = 'on' then raise warning 'FALHOU: %', msg;
    else raise exception 'FALHOU: %', msg; end if;
  end if;
end $$;
-- roda q e devolve a mensagem de erro (ou null se não deu erro)
create function tst.erro(q text) returns text language plpgsql as $$
begin execute q; return null; exception when others then return sqlerrm; end $$;
-- exige que q dê erro contendo trecho
create function tst.falha(q text, trecho text, msg text) returns void language plpgsql as $$
declare e text := tst.erro(q); begin
  perform tst.ok(e is not null and position(lower(trecho) in lower(e)) > 0, msg || ' [erro: ' || coalesce(e,'nenhum') || ']');
end $$;
create function tst.passa(q text, msg text) returns void language plpgsql as $$
declare e text := tst.erro(q); begin perform tst.ok(e is null, msg || ' [erro: ' || coalesce(e,'nenhum') || ']'); end $$;
grant execute on all functions in schema tst to authenticated, anon;

-- configuração igual à de produção (lida em 24/12/2026, sem a chave do mapa)
insert into public.config_sistema (chave, valor) values
 ('distribuicao','{"por_veiculo":{"moto":{"raio_maximo_km":10,"raio_inicial_km":5},"carro":{"raio_maximo_km":10,"raio_inicial_km":5},"caminhao":{"raio_maximo_km":10,"raio_inicial_km":3},"utilitario":{"raio_maximo_km":10,"raio_inicial_km":3}},"max_candidatos":3,"raio_maximo_km":10,"raio_inicial_km":5,"agendado_minutos":1,"minutos_para_todos":5,"minutos_ate_ampliar":1,"agendado_raio_max_km":100,"agendado_raio_inicial_km":50}'),
 ('espera','{"valor_minuto":0.4,"minutos_gratis":20}'),
 ('creditos','{"cobrar":false,"boas_vindas":0,"creditos_pega":1,"valor_credito":0.5,"creditos_envia":1}'),
 ('veiculos','{"moto":true,"carro":true,"caminhao":false,"utilitario":false}'),
 ('tabela_oficial','{"fator":{"carro":1.8,"caminhao":4,"utilitario":2.5},"carro_tab":{"valor":70,"ate_km":23,"por_km":3,"ponto_extra":5},"faixa1_km":6,"faixa2_km":16,"ponto_extra":2,"faixa1_valor":20,"faixa2_valor":25,"por_km_acima":1.5}')
on conflict (chave) do update set valor = excluded.valor;
insert into public.segredos values ('pepper_rastreio','pepper-de-teste-inventado') on conflict do nothing;

-- usuários inventados
insert into tst.u values
 ('dono',  gen_random_uuid(), 'dono@teste.invalid'),
 ('admin', gen_random_uuid(), 'admin@teste.invalid'),
 ('loja',  gen_random_uuid(), 'loja@teste.invalid'),
 ('loja2', gen_random_uuid(), 'loja2@teste.invalid'),
 ('moto1', gen_random_uuid(), 'moto1@teste.invalid'),
 ('moto2', gen_random_uuid(), 'moto2@teste.invalid'),
 ('moto3', gen_random_uuid(), 'moto3@teste.invalid'),
 ('moto4', gen_random_uuid(), 'moto4@teste.invalid'),
 ('carro1',gen_random_uuid(), 'carro1@teste.invalid'),
 ('fora',  gen_random_uuid(), 'fora@teste.invalid');
insert into auth.users (id, email) select id, email from tst.u;
insert into public.membros (user_id, email, papel, ativo) values
 (tst.id('dono'),'dono@teste.invalid','dono',true), (tst.id('admin'),'admin@teste.invalid','admin',true);
insert into public.convites (codigo, tipo, usos_max) values ('TESTE-LOJA','contratante',10), ('TESTE-MOTO','prestador',10);

-- cadastro pelas RPCs do app (registrar_cadastro) e aprovação pelo admin (decidir_cadastro)
set role authenticated;
select tst.como('loja');  select public.registrar_cadastro('teste-loja', '{"pessoa":"pj","nome":"Loja Teste Um","documento":"11222333000181","telefone":"11999990001","cidade":"São Paulo","pix_tipo":"cnpj","pix_chave":"11222333000181","pix_nome":"Loja Teste Um","pix_banco":"Banco Teste"}');
select tst.como('loja2'); select public.registrar_cadastro('TESTE-LOJA', '{"pessoa":"pf","nome":"Loja Teste Dois","documento":"11111111191","telefone":"11999990002","pix_tipo":"email","pix_chave":"loja2@teste.invalid","pix_nome":"Loja Dois","pix_banco":"Banco Teste"}');
select tst.como('moto1'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Moto Um Teste","documento":"22222222292","telefone":"11988880001","veiculo":"moto","placa":"AAA1A11","modelo":"CG 160","pix_tipo":"telefone","pix_chave":"11988880001","pix_nome":"Moto Um","pix_banco":"Banco Teste"}');
select tst.como('moto2'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Moto Dois Teste","documento":"33333333393","telefone":"11988880002","veiculo":"moto","placa":"BBB2B22","pix_tipo":"telefone","pix_chave":"11988880002","pix_nome":"Moto Dois","pix_banco":"Banco Teste"}');
select tst.como('moto3'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Moto Tres Teste","documento":"44444444494","telefone":"11988880003","veiculo":"moto","placa":"CCC3C33","pix_tipo":"telefone","pix_chave":"11988880003","pix_nome":"Moto Tres","pix_banco":"Banco Teste"}');
select tst.como('moto4'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Moto Quatro Teste","documento":"55555555595","telefone":"11988880004","veiculo":"moto","placa":"DDD4D44","pix_tipo":"telefone","pix_chave":"11988880004","pix_nome":"Moto Quatro","pix_banco":"Banco Teste"}');
select tst.como('carro1'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Carro Um Teste","documento":"66666666696","telefone":"11988880005","veiculo":"carro","placa":"EEE5E55","pix_tipo":"telefone","pix_chave":"11988880005","pix_nome":"Carro Um","pix_banco":"Banco Teste"}');
-- antes de aprovar: não solta
select tst.como('loja'); select tst.falha($$select public.servico_soltar('{}')$$, 'aprovado', 'cadastro pendente não solta');
select tst.como('admin');
select public.decidir_cadastro(tst.id(n), true) from unnest(array['loja','loja2','moto1','moto2','moto3','moto4','carro1']) n;
reset role;
-- documento de selfie de mentira não é preciso para o fluxo
-- ======================================================================
-- CICLO + BORDAS (roda depois de base.sql, como postgres; troca de papel aqui dentro)
-- ======================================================================
\set ON_ERROR_STOP 1
set client_min_messages = warning;
\pset tuples_only on
\pset format unaligned
-- ajudantes que rodam como postgres (só testes)
create or replace function tst.sql(q text) returns void language plpgsql security definer as $$ begin execute q; end $$;
create or replace function tst.v(q text) returns text language plpgsql security definer as $$ declare r text; begin execute q into r; return r; end $$;
grant execute on function tst.sql(text), tst.v(text) to authenticated;
-- endereços inventados (São Paulo)
create or replace function tst.p(e text, la float8, lo float8, t text default 'entrega') returns jsonb language sql as $$ select jsonb_build_object('e',e,'la',la,'lo',lo,'t',t) $$;
create or replace function tst.frete(paradas jsonb, extra numeric default 0, veic text default 'moto', fpag text default 'pix', ag timestamptz default null, km numeric default 4.2, enc boolean default null) returns uuid language sql as $$
  select public.servico_soltar(jsonb_build_object('retirada', tst.p('Av Paulista 1000', -23.5614, -46.6559), 'paradas', paradas,
         'km', km, 'minutos', 15, 'veiculo', veic, 'extra', extra, 'forma_pag', fpag, 'agendado_para', ag, 'encaixe', enc)) $$;
create or replace function tst.n_prox(p_lat float8, p_lon float8, p_id uuid) returns int language sql as $$
  select count(*)::int from public.servicos_proximos(p_lat, p_lon) x where x.id = p_id $$;
create or replace function tst.pos(tok text) returns text language plpgsql as $$
begin return public.rastreio_posicao(tok, -23.60, -46.65); exception when others then return 'erro: '||sqlerrm; end $$;
grant execute on all functions in schema tst to authenticated, anon;

-- ======================================================================
-- VEÍCULOS NOVOS E REGRAS POR VEÍCULO (95 + 96)
-- ======================================================================
reset role;
insert into tst.u values ('util1', gen_random_uuid(), 'util1@teste.invalid'), ('medio1', gen_random_uuid(), 'medio1@teste.invalid'),
                         ('furg1', gen_random_uuid(), 'furg1@teste.invalid');
insert into auth.users (id, email) select id, email from tst.u where nome in ('util1','medio1','furg1');

-- A. preços sem nada gravado (padrão do código = tabela do Dário)
select tst.ok(public._preco_tabela(60,1,'utilitario') = 240, 'A1 utilitário leve 60 km, 1 entrega = R$ 240 (exemplo do Dário)');
select tst.ok(public._preco_tabela(60,2,'utilitario') = 250, 'A2 utilitário leve 60 km, 2 entregas = R$ 250');
select tst.ok(public._preco_tabela(20,1,'utilitario') = 150, 'A3 utilitário leve 20 km = R$ 150');
select tst.ok(public._preco_tabela(30.2,1,'utilitario') = 153, 'A4 utilitário leve 30,2 km conta 31 km = R$ 153');
select tst.ok(public._preco_tabela(60,1,'utilitario_medio') = 340, 'A5 médio 60 km = 220 + 30 × 4 = R$ 340');
select tst.ok(public._preco_tabela(60,3,'utilitario_medio') = 390, 'A6 médio 60 km, 3 entregas = 340 + 2 × 25 = R$ 390');
select tst.ok(public._preco_tabela(60,1,'furgao') = 470, 'A7 Iveco/Master 60 km = 320 + 30 × 5 = R$ 470');
select tst.ok(public._preco_tabela(10,2,'furgao') = 345, 'A8 Iveco/Master 10 km, 2 entregas = 320 + 25 = R$ 345');
select tst.ok(public._preco_tabela(10,1,'moto') = 25 and public._preco_tabela(4.2,3,'moto') = 24 and public._preco_tabela(40,1,'moto') = 60, 'A9 moto igual a antes');
select tst.ok(public._preco_tabela(20,1,'carro') = 70 and public._preco_tabela(30,1,'carro') = 90 and public._preco_tabela(30,3,'carro') = 100, 'A10 carro igual a antes (km total × 3, R$ 5 do 3º endereço)');
select tst.ok(public._preco_tabela(10,1,'caminhao') = 100, 'A11 caminhão continua no multiplicador (desligado, a combinar)');
select tst.ok((public.tabela_oficial()->'veic_tab'->'utilitario_medio'->>'nome') = 'Utilitário médio', 'A12 tabela pública mostra nome do médio');
select tst.ok(public.veiculos_liberados() ? 'furgao' and not (public.veiculos_liberados()->>'furgao')::boolean, 'A13 veiculos_liberados tem os novos, desligados');

set role authenticated;
-- B. dono liga os veículos (app antigo, sem as chaves novas, não desliga as novas)
select tst.como('dono');
select tst.ok(public.cfg_salvar('veiculos','{"moto":true,"carro":true,"utilitario":true,"utilitario_medio":true,"furgao":true,"caminhao":false}') = 'ok', 'B1 dono liga utilitário, médio e Iveco/Master');
select tst.ok(public.cfg_salvar('veiculos','{"moto":true,"carro":true,"utilitario":true,"caminhao":false}') = 'ok', 'B2 tela antiga salva só as 4 chaves');
select tst.ok((public.veiculos_liberados()->>'utilitario_medio')::boolean and (public.veiculos_liberados()->>'furgao')::boolean, 'B3 médio e Iveco/Master continuam ligados');
select tst.falha($$select public.cfg_salvar('veiculos','{"moto":false,"carro":false,"utilitario":false,"utilitario_medio":false,"furgao":false,"caminhao":false}')$$, 'pelo menos um', 'B4 desligar todos dá erro');

-- C. cadastro com os veículos novos
select tst.como('util1');  select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Util Um Teste","documento":"77777777797","telefone":"11988880006","veiculo":"utilitario","placa":"FFF6F66","pix_tipo":"telefone","pix_chave":"11988880006","pix_nome":"Util Um","pix_banco":"Banco Teste"}');
select tst.como('medio1'); select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Medio Um Teste","documento":"88888888898","telefone":"11988880007","veiculo":"utilitario_medio","placa":"GGG7G77","pix_tipo":"telefone","pix_chave":"11988880007","pix_nome":"Medio Um","pix_banco":"Banco Teste"}');
select tst.como('furg1');  select public.registrar_cadastro('TESTE-MOTO', '{"nome":"Furgao Um Teste","documento":"99999999909","telefone":"11988880008","veiculo":"furgao","placa":"HHH8H88","pix_tipo":"telefone","pix_chave":"11988880008","pix_nome":"Furgao Um","pix_banco":"Banco Teste"}');
select tst.como('admin'); select public.decidir_cadastro(tst.id(n), true) from unnest(array['util1','medio1','furg1']) n;
reset role;
-- 100: com "Exigir documentos para pegar frete" ligado, quem pega precisa da selfie, CNH e documento do veículo (sem a 100: nada muda)
insert into public.documentos (user_id, tipo, caminho)
select p.user_id, t, p.user_id || '/' || t || '.jpg' from public.perfis p, unnest(array['selfie','cnh','crlv']) t
where p.recebe and to_regprocedure('public._docs_faltando_pegar(uuid)') is not null;
select tst.ok((select veiculo from public.perfis where user_id = tst.id('medio1')) = 'utilitario_medio', 'C1 cadastro do médio gravado');
select tst.ok(public._veic_compat('furgao') = array['utilitario_medio','furgao'] and public._veic_compat('caminhao') = array['furgao','caminhao'], 'C2 Iveco/Master pega médio e Iveco/Master; caminhão pega Iveco/Master e caminhão');
set role authenticated;
select tst.como('moto1'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);
select tst.como('carro1'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);
select tst.como('util1');  select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);
select tst.como('medio1'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);
select tst.como('furg1');  select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);

-- D. soltar: preço gravado no servidor, retorno e ajudante
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua U 1', -23.60,-46.60)), 0, 'utilitario', 'pix', null, 60) as fu \gset
select tst.ok((select valor from public.servicos where id = :'fu') = 240, 'D1 frete de utilitário 60 km gravado com R$ 240');
select tst.frete(jsonb_build_array(tst.p('Rua U 1', -23.60,-46.60), tst.p('Rua U 2', -23.61,-46.61)), 5, 'utilitario_medio', 'pix', null, 60) as fm \gset
select tst.ok((select valor from public.servicos where id = :'fm') = 370, 'D2 médio 60 km 2 entregas + R$ 5 extra = 220 + 120 + 25 + 5 = R$ 370');
select tst.frete(jsonb_build_array(tst.p('Rua U 1', -23.60,-46.60)), 0, 'furgao', 'pix', null, 12) as ff \gset
select tst.ok((select valor from public.servicos where id = :'ff') = 320, 'D3 Iveco/Master 12 km = R$ 320');
select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'carro', 'pix', null, 4.2) as fc \gset
select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'moto', 'pix', null, 4.2) as fmo \gset
select tst.ok((select valor from public.servicos where id = :'fc') = 70 and (select valor from public.servicos where id = :'fmo') = 20, 'D4 carro e moto com o preço de antes');
reset role;
-- retorno (o último endereço é a retirada; km = ida + volta; km_ida = só a ida)
create or replace function tst.ret(veic text, km numeric, km_ida numeric, aj boolean default false, ult jsonb default null) returns uuid language sql as $$
  select public.servico_soltar(jsonb_build_object('retirada', tst.p('Av Paulista 1000', -23.5614, -46.6559),
         'paradas', jsonb_build_array(tst.p('Rua R 1', -23.60,-46.60), coalesce(ult, tst.p('Av Paulista 1000 (retorno à retirada)', -23.5614, -46.6559))),
         'km', km, 'km_ida', km_ida, 'minutos', 30, 'veiculo', veic, 'extra', 0, 'forma_pag', 'pix', 'encaixe', false, 'retorno', true, 'ajudante', aj)) $$;
grant execute on function tst.ret(text,numeric,numeric,boolean,jsonb) to authenticated;
set role authenticated; select tst.como('loja');
select tst.ret('utilitario', 120, 60) as r1 \gset
select tst.ok((select valor from public.servicos where id = :'r1') = 390 and (select retorno from public.servicos where id = :'r1'), 'D5 utilitário 60 km com retorno = 240 + 50% (120, mínimo 150) = R$ 390');
select tst.ret('utilitario', 220, 110) as r2 \gset
select tst.ok((select valor from public.servicos where id = :'r2') = 585, 'D6 utilitário 110 km com retorno = 390 + 50% (195) = R$ 585');
select tst.ret('carro', 60, 30) as r3 \gset
select tst.ok((select valor from public.servicos where id = :'r3') = 160, 'D7 carro 30 km com retorno = 90 + 50% (45, mínimo 70) = R$ 160');
select tst.ret('furgao', 40, 20, true) as r4 \gset
select tst.ok((select valor from public.servicos where id = :'r4') = 710 and (select ajudante from public.servicos where id = :'r4') = 70, 'D8 Iveco/Master 20 km com retorno e ajudante = 320 + 320 + 70 = R$ 710');
select tst.ok((select obs from public.servicos where id = :'r4') like '👷 Precisa de ajudante (R$ 70,00 no valor)%', 'D8b motorista vê na observação que precisa de ajudante');
select tst.ret('moto', 8.4, 4.2) as r5 \gset
select tst.ok((select valor from public.servicos where id = :'r5') = 27, 'D9 moto com retorno igual a antes (km total 9 km = R$ 25 + R$ 2 do ponto extra)');
select tst.falha($$select tst.ret('utilitario', 120, 60, false, tst.p('Outro lugar', -23.70,-46.70))$$, 'último endereço', 'D10 retorno com o último endereço longe da retirada dá erro');
select tst.falha($$select tst.ret('utilitario', 120, 130)$$, 'ida inválida', 'D11 km de ida maior que o total dá erro');
select tst.falha($$select tst.ret('utilitario', 120, null)$$, 'ida inválida', 'D12 retorno sem km de ida dá erro');
select tst.falha($$select public.servico_soltar(jsonb_build_object('retirada', tst.p('Av Paulista 1000', -23.5614, -46.6559), 'paradas', jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 'km', 4.2, 'veiculo', 'moto', 'forma_pag', 'pix', 'ajudante', true))$$, 'Ajudante não', 'D13 moto não tem ajudante');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'caminhao')$$, 'liberado', 'D14 caminhão continua desligado');

-- E. quem vê o quê (todos a 0,4 km da retirada)
select tst.como('util1');
select tst.ok(tst.n_prox(-23.5650,-46.6559,:'fc') = 1 and tst.n_prox(-23.5650,-46.6559,:'fu') = 1 and tst.n_prox(-23.5650,-46.6559,:'fm') = 0, 'E1 utilitário vê carro e utilitário, não médio');
select tst.como('medio1');
select tst.ok(tst.n_prox(-23.5650,-46.6559,:'fu') = 1 and tst.n_prox(-23.5650,-46.6559,:'fm') = 1 and tst.n_prox(-23.5650,-46.6559,:'fc') = 0 and tst.n_prox(-23.5650,-46.6559,:'ff') = 0, 'E2 médio vê utilitário e médio');
select tst.falha(format('select public.servico_candidatar(%L)', :'ff'), 'outro tipo de veículo', 'E3 médio não pega Iveco/Master');
select tst.como('furg1');
select tst.ok(tst.n_prox(-23.5650,-46.6559,:'fm') = 1 and tst.n_prox(-23.5650,-46.6559,:'ff') = 1 and tst.n_prox(-23.5650,-46.6559,:'fu') = 0, 'E4 Iveco/Master vê médio e Iveco/Master');
select tst.passa(format('select public.servico_candidatar(%L)', :'ff'), 'E5 Iveco/Master se candidata ao frete dele');
select tst.como('moto1');
select tst.ok(tst.n_prox(-23.5650,-46.6559,:'fu') = 0 and tst.n_prox(-23.5650,-46.6559,:'fmo') = 1, 'E6 moto continua vendo só moto');
select tst.como('carro1');
select tst.ok(tst.n_prox(-23.5650,-46.6559,:'fc') = 1 and tst.n_prox(-23.5650,-46.6559,:'fu') = 0, 'E7 carro continua vendo só carro');

-- F. espera e taxa de cancelamento por veículo
reset role;
select tst.ok((public._espera_cfg('utilitario')->>'minutos_gratis')::int = 30 and (public._espera_cfg('utilitario')->>'valor_minuto')::numeric = 0.5, 'F1 espera do utilitário: 30 min e R$ 0,50');
select tst.ok((public._espera_cfg('furgao')->>'minutos_gratis')::int = 30, 'F2 espera do Iveco/Master: 30 min');
select tst.ok((public._espera_cfg('carro')->>'minutos_gratis')::int = 20 and (public._espera_cfg('carro')->>'valor_minuto')::numeric = 0.4, 'F3 espera do carro: 20 min e R$ 0,40');
select tst.ok(public._espera_cfg('moto') = public._espera_cfg(), 'F4 moto usa a espera geral (igual a antes)');
-- espera calculada: chegou há 50 min no utilitário = 20 min além dos 30 grátis = R$ 10,00
update public.servicos set status = 'em_andamento', pego_por = tst.id('util1'), iniciado_em = now() - interval '2 hours',
       retirada = retirada || jsonb_build_object('chegou_em', (now() - interval '49 minutes 30 seconds')::text) where id = :'fu';
set role authenticated; select tst.como('util1');
select public.servico_retirada(:'fu', 'Fulano');
reset role;
select tst.ok((select espera_min from public.servicos where id = :'fu') = 20 and (select espera_valor from public.servicos where id = :'fu') = 10, 'F5 utilitário: 50 min de espera = 20 min cobrados × R$ 0,50 = R$ 10');
-- cancelamento com o motorista no local
update public.servicos set status = 'aceito', pego_por = tst.id('medio1'), retirada = retirada || jsonb_build_object('chegou_em', now()::text) where id = :'fm';
update public.servicos set status = 'aceito', pego_por = tst.id('moto1'), retirada = retirada || jsonb_build_object('chegou_em', now()::text) where id = :'fmo';
update public.servicos set status = 'aceito', pego_por = tst.id('carro1'), retirada = retirada || jsonb_build_object('chegou_em', now()::text) where id = :'fc';
set role authenticated; select tst.como('loja');
select public.servico_cancelar(:'fm'), public.servico_cancelar(:'fmo'), public.servico_cancelar(:'fc');
reset role;
select tst.ok((select taxa_desloc from public.servicos where id = :'fm') = 50, 'F6 cancelamento do médio no local = R$ 50');
select tst.ok((select taxa_desloc from public.servicos where id = :'fc') = 30, 'F7 cancelamento do carro no local = R$ 30');
select tst.ok((select taxa_desloc from public.servicos where id = :'fmo') = 15, 'F8 cancelamento da moto continua R$ 15');

-- G. multa por atraso do pagamento (23:59 do dia da entrega)
update public.servicos set status = 'concluido', pego_por = tst.id('furg1'), concluido_em = now() - interval '2 days', espera_valor = 0 where id = :'ff';
update public.servicos set status = 'concluido', pego_por = tst.id('util1'), concluido_em = now() - interval '2 days' where id = :'fu';
update public.servicos set status = 'concluido', pego_por = tst.id('moto1'), concluido_em = now() - interval '2 days' where id = :'r5';
update public.servicos set status = 'concluido', pego_por = tst.id('util1'), concluido_em = now() - interval '2 days',
       pago_em = now() - interval '2 days' + interval '1 minute' where id = :'r1';
set role authenticated; select tst.como('loja');
select tst.ok((public.servico_pix(:'ff')->>'multa')::numeric = 50 and (public.servico_pix(:'ff')->>'valor')::numeric = 370, 'G1 Iveco/Master atrasado: PIX = 320 + R$ 50 de multa');
select tst.ok((public.servico_pix(:'fu')->>'multa')::numeric = 30 and (public.servico_pix(:'fu')->>'valor')::numeric = 280, 'G2 utilitário atrasado: 240 + 10 de espera + R$ 30 de multa');
select tst.ok((public.servico_pix(:'r5')->>'multa')::numeric = 0, 'G3 moto sem multa (igual a antes)');
select tst.ok((public.servico_pix(:'r1')->>'multa')::numeric = 0, 'G4 pago antes das 23:59 não tem multa, mesmo confirmado depois');
select tst.ok((public.meu_bloqueio_pagamento()->>'bloqueado')::boolean and (public.meu_bloqueio_pagamento()->>'total')::numeric = 370 + 280 + 27 + 390, 'G5 bloqueio soma as multas (o pago no prazo entra sem multa)');
select tst.como('furg1'); select public.servico_recebi(:'ff');
reset role;
select tst.ok((select multa_atraso from public.servicos where id = :'ff') = 50, 'G6 ao confirmar o recebimento, a multa fica gravada');

-- H. tela da tabela (dono)
set role authenticated; select tst.como('dono');
select tst.ok(public.cfg_salvar('tabela_oficial', (public.tabela_oficial() - 'veic_tab') || jsonb_build_object('veic_tab', jsonb_build_object(
   'utilitario', jsonb_build_object('ate_km',30,'valor',160,'por_km',3,'ponto_extra',10,'espera_min',30,'espera_valor',0.5,'taxa_cancel',40,'multa_atraso',30,'retorno_pct',50,'ajudante',70)))) = 'ok', 'H1 dono muda o utilitário para R$ 160');
select tst.ok(tst.v($q$select public._preco_tabela(60,1,'utilitario') = 250 and public._preco_tabela(60,1,'utilitario_medio') = 340$q$)::boolean, 'H2 utilitário muda, médio continua');
select tst.ok(public.cfg_salvar('tabela_oficial', public.tabela_oficial() - 'veic_tab') = 'ok' and tst.v($q$select public._preco_tabela(60,1,'utilitario')$q$)::numeric = 250, 'H3 tela antiga (sem veic_tab) não apaga o que o dono gravou');
select tst.falha($$select public.cfg_salvar('tabela_oficial', public.tabela_oficial() || '{"veic_tab":{"furgao":{"ate_km":30,"valor":0,"por_km":5,"ponto_extra":25}}}')$$, 'inválido', 'H4 valor zero recusado');
select tst.falha($$select public.cfg_salvar('tabela_oficial', public.tabela_oficial() || '{"veic_tab":{"furgao":{"ate_km":30,"valor":320}}}')$$, 'Preencha', 'H5 tabela sem km e parada recusada');
select tst.falha($$select public.cfg_salvar('tabela_oficial', public.tabela_oficial() || '{"veic_tab":{"moto":{"ate_km":30,"valor":320,"por_km":5,"ponto_extra":25}}}')$$, 'sem tabela própria', 'H6 moto não entra nesta tabela');
select tst.falha($$select public.cfg_salvar('tabela_oficial', public.tabela_oficial() || '{"veic_tab":{"carro":{"ate_km":30,"valor":320,"por_km":5,"ponto_extra":25}}}')$$, 'não é por esta tabela', 'H7 carro continua com a tabela dele');
select tst.ok(public.cfg_salvar('tabela_oficial', public.tabela_oficial() || '{"veic_tab":{"carro":{"espera_min":25,"espera_valor":0.4,"taxa_cancel":30,"multa_atraso":20,"retorno_pct":50,"ajudante":70}}}') = 'ok'
   and tst.v($q$select (public._espera_cfg('carro')->>'minutos_gratis')::int = 25 and public._preco_tabela(20,1,'carro') = 70$q$)::boolean, 'H8 dono muda a espera do carro; preço do carro igual');
select tst.ok((public.tabela_oficial()->'veic_tab'->'furgao'->>'valor')::numeric = 320 and (public.tabela_oficial()->'veic_tab'->'utilitario'->>'valor')::numeric = 160, 'H9 os outros veículos ficam como estavam');
select tst.como('admin');
select tst.falha($$select public.cfg_salvar('tabela_oficial', public.tabela_oficial())$$, 'dono', 'H10 admin não muda a tabela');
reset role;

select format('verificações: %s ok, %s falharam', count(*) filter (where ok), count(*) filter (where not ok)) from tst.log;
do $$ begin if exists (select 1 from tst.log where not ok) then raise exception 'veiculos.sql: FALHOU'; end if; raise notice 'veiculos.sql: TUDO OK'; end $$;
