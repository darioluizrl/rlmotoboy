-- testes/fluxo.sql — frete de ponta a ponta no banco ESPELHO (nunca na produção)
-- Ciclo completo (cadastro/aprovação, soltar normal/agendado/várias paradas/retirada no meio/retorno/encaixe,
-- PIX e dinheiro, raio 5→10 km→todos, limite de 3 interessados, escolher, iniciar, cheguei, espera, retirada,
-- entregas, concluir, aumentar valor, pagamento, bloqueio, créditos, cancelar/desistir, ocorrências, avisos,
-- chat, rastreio do cliente) + bordas + corridas com duas conexões (dblink).
-- Como rodar (ver testes/fluxo.sh):
--   cd /home/user/espelho && ./montar.sh espelho_fluxo
--   psql -h /tmp -p 5433 -U postgres -d espelho_fluxo -f sistema-controle/supabase/86-fluxo.sql   (e 84/85 antes, se quiser a pilha)
--   psql -h /tmp -p 5433 -U postgres -d espelho_fluxo -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/fluxo.sql
-- Termina com ERROR na primeira falha. Com PGOPTIONS='-c tst.continuar=on' anota todas e falha no fim.
-- Cria o esquema tst e usuários inventados (@teste.invalid). Banco precisa estar recém-montado.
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
-- 100: com "Exigir documentos para pegar frete" ligado, quem pega precisa da selfie, CNH e documento do veículo.
-- Documentos de mentira para os motoboys/motoristas (sem a 100, ou com a regra desligada, nada muda).
insert into public.documentos (user_id, tipo, caminho)
select p.user_id, t, p.user_id || '/' || t || '.jpg' from public.perfis p, unnest(array['selfie','cnh','crlv']) t
where p.recebe and to_regprocedure('public._docs_faltando_pegar(uuid)') is not null;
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

set role authenticated;
-- motoboys ligam o Disponível e mandam a posição (moto1 0,4 km · moto2 3 km · moto3 7,6 km · moto4 15 km · carro1 0,4 km)
select tst.como('moto1'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);
select tst.como('moto2'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5880,-46.6559);
select tst.como('moto3'); select public.minha_disponibilidade(true), public.minha_posicao(-23.6300,-46.6559);
select tst.como('moto4'); select public.minha_disponibilidade(true), public.minha_posicao(-23.7000,-46.6559);
select tst.como('carro1'); select public.minha_disponibilidade(true), public.minha_posicao(-23.5650,-46.6559);

-- ---------- 1. soltar: validações ----------
select tst.como('loja');
select tst.falha($$select tst.frete('[]'::jsonb)$$, '1 a 20', 'soltar sem entregas');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), -5)$$, 'abaixo da tabela', 'extra negativo');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 101)$$, 'máximo', 'extra acima de 100');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'moto', 'pix', null, -3)$$, 'Distância inválida', 'km negativo');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'moto', 'boleto')$$, 'Forma de pagamento', 'forma de pagamento inválida');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'caminhao')$$, 'liberado', 'veículo não liberado');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)), 0, 'moto', 'pix', now() - interval '1 hour')$$, 'agendamento', 'agendado no passado');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', 50, 10)))$$, 'inválido', 'endereço fora do Brasil');
select tst.falha($$select public.servico_soltar('{"retirada":{"e":"Av Paulista 1000","la":"abc","lo":-46.65},"paradas":[{"e":"Rua X 1","la":-23.5,"lo":-46.6}],"km":3,"veiculo":"moto"}')$$, 'retirada inválido', 'coordenada que não é número dá mensagem em português');
select tst.falha($$select public.servico_soltar('{"retirada":{"e":"Av Paulista 1000","la":-23.56,"lo":-46.65},"paradas":[{"e":"Rua X 1","la":-23.5,"lo":-46.6}],"km":"x","veiculo":"moto"}')$$, 'Distância inválida', 'km que não é número dá mensagem em português');
select tst.como('moto1');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua X 1', -23.5670,-46.69)))$$, 'enviar', 'motoboy (só recebe) não solta');

-- ---------- 2. ciclo normal (PIX, 1 entrega) ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua dos Pinheiros 500', -23.5670, -46.6900)), 2) as s1 \gset
select tst.ok(tst.v(format('select valor from public.servicos where id=%L', :'s1'))::numeric = 22, 'valor = tabela (20) + extra 2');
-- extra com centavos: o banco arredonda para baixo (regra do servico_soltar); o app precisa mostrar o mesmo
select tst.frete(jsonb_build_array(tst.p('Rua dos Pinheiros 501', -23.5670, -46.6900)), 2.5) as s1b \gset
select tst.ok(tst.v(format('select valor from public.servicos where id=%L', :'s1b'))::numeric = 22, 'extra 2,50 vira 2 (o app precisa arredondar igual)');
select public.servico_cancelar(:'s1b', 'teste');
-- quem vê: raio inicial 5 km, veículo compatível
select tst.como('moto1'); select tst.ok(tst.n_prox(-23.5650,-46.6559, :'s1') = 1, 'moto1 (0,4 km) vê');
select tst.como('moto2'); select tst.ok(tst.n_prox(-23.5880,-46.6559, :'s1') = 1, 'moto2 (3 km) vê');
select tst.como('moto3'); select tst.ok(tst.n_prox(-23.6300,-46.6559, :'s1') = 0, 'moto3 (7,6 km) não vê no 1º minuto');
select tst.como('moto4'); select tst.ok(tst.n_prox(-23.7000,-46.6559, :'s1') = 0, 'moto4 (15 km) não vê');
select tst.como('carro1'); select tst.ok(tst.n_prox(-23.5650,-46.6559, :'s1') = 0, 'carro não vê frete de moto');
-- moto3 não pode se candidatar de longe no 1º minuto
select tst.como('moto3'); select tst.falha(format('select public.servico_candidatar(%L)', :'s1'), 'longe', 'moto3 longe não se candidata');
-- passa 2 min: raio 10 km
select tst.sql(format('update public.servicos set criado_em = now() - interval ''2 minutes'' where id=%L', :'s1'));
select tst.como('moto3'); select tst.ok(tst.n_prox(-23.6300,-46.6559, :'s1') = 1, 'moto3 vê depois de 1 min (10 km)');
select tst.como('moto4'); select tst.ok(tst.n_prox(-23.7000,-46.6559, :'s1') = 0, 'moto4 ainda não vê com 2 min');
-- Disponível desligado: não vê
select tst.como('moto4'); select public.minha_disponibilidade(false);
select tst.falha($$select * from public.servicos_proximos(-23.7000,-46.6559)$$, 'Disponível', 'Disponível desligado não recebe');
select public.minha_disponibilidade(true), public.minha_posicao(-23.7000,-46.6559);
-- candidaturas (limite 3)
select tst.como('moto1'); select tst.ok(public.servico_candidatar(:'s1') = 'ok', 'moto1 candidata');
select tst.ok(public.servico_candidatar(:'s1') = 'ja', 'moto1 candidata 2x = já');
select tst.como('moto2'); select tst.ok(public.servico_candidatar(:'s1') = 'ok', 'moto2 candidata');
select tst.como('moto3'); select tst.ok(public.servico_candidatar(:'s1') = 'ok', 'moto3 candidata');
select tst.sql(format('update public.servicos set criado_em = now() - interval ''6 minutes'' where id=%L', :'s1'));
select tst.como('moto4'); select tst.ok(tst.n_prox(-23.7000,-46.6559, :'s1') = 0, 'com 3 interessados, o 4º não vê');
select tst.falha(format('select public.servico_candidatar(%L)', :'s1'), 'candidatos', 'moto4 não passa do limite de 3');
select tst.como('moto3'); select tst.ok(tst.n_prox(-23.6300,-46.6559, :'s1') = 1, 'interessado continua vendo o seu');
select tst.ok((select candidatos from public.servicos_proximos(-23.6300,-46.6559) x where x.id = :'s1') = 3, 'contagem = 3');
select tst.como('moto2'); select public.servico_desistir(:'s1');
select tst.falha(format('select public.servico_desistir(%L)', :'s1'), 'não tem candidatura', 'desistir 2x');
select tst.como('moto4'); select tst.ok(tst.n_prox(-23.7000,-46.6559, :'s1') = 1, 'vaga abriu: moto4 (aberto para todos em 5 min) vê');
select tst.ok(public.servico_candidatar(:'s1') = 'ok', 'moto4 candidata na vaga');
select tst.como('loja');
select tst.ok((select count(*) from public.servico_candidatos(:'s1')) = 3, 'loja vê 3 interessados ativos');
select tst.como('loja2'); select tst.falha(format('select public.servico_candidatos(%L)', :'s1'), 'não encontrado', 'outra loja não vê interessados');
select tst.falha(format('select public.servico_escolher(%L,%L)', :'s1', tst.id('moto1')), 'não encontrado', 'outra loja não escolhe');
select tst.falha(format('select public.servico_cancelar(%L)', :'s1'), 'Só quem enviou', 'outra loja não cancela');
select tst.falha(format('select public.servico_aumentar(%L, 50)', :'s1'), 'não encontrado', 'outra loja não aumenta');
-- aumentar valor
select tst.como('loja');
select tst.falha(format('select public.servico_aumentar(%L, 22)', :'s1'), 'maior', 'aumentar para o mesmo valor');
select tst.falha(format('select public.servico_aumentar(%L, -10)', :'s1'), 'maior', 'aumentar negativo');
select tst.falha(format('select public.servico_aumentar(%L, null)', :'s1'), 'maior', 'aumentar nulo');
select tst.falha(format('select public.servico_aumentar(%L, 170)', :'s1'), 'R$', 'aumentar muito acima da tabela dá mensagem clara (não erro técnico)');
select tst.ok(public.servico_aumentar(:'s1', 30) = 30, 'aumenta para 30');
select tst.ok(tst.v(format('select count(*) from public.avisos where servico_id=%L and tipo=''aumento''', :'s1'))::int = 3, 'os 3 interessados recebem aviso de aumento');
select tst.ok(tst.v(format('select (valor_inicial = 22 and extra_frete = 10 and aumentos = 1)::text from public.servicos where id=%L', :'s1')) = 'true', 'guarda valor inicial, extra e aumentos');
-- escolher
select tst.falha(format('select public.servico_escolher(%L,%L)', :'s1', tst.id('moto2')), 'desistiu', 'escolher quem desistiu');
select tst.falha(format('select public.servico_escolher(%L,%L)', :'s1', tst.id('carro1')), 'desistiu', 'escolher quem nunca se candidatou');
select tst.ok(public.servico_escolher(:'s1', tst.id('moto1')) = 'ok', 'loja escolhe moto1');
select tst.falha(format('select public.servico_escolher(%L,%L)', :'s1', tst.id('moto3')), 'já tem alguém', 'escolher 2x');
select tst.falha(format('select public.servico_aumentar(%L, 40)', :'s1'), 'só pode subir', 'aumentar depois de escolher');
select tst.ok(tst.v(format('select string_agg(status, '','' order by status) from public.candidaturas where servico_id=%L', :'s1')) = 'desistiu,escolhida,recusada,recusada', 'candidaturas: escolhida + recusadas');
select tst.como('moto2'); select tst.falha(format('select public.servico_candidatar(%L)', :'s1'), 'não está mais aberto', 'candidatar em frete já escolhido');
-- motoboy errado não mexe
select tst.como('moto3');
select tst.falha(format('select public.servico_iniciar(%L)', :'s1'), 'não encontrado', 'outro motoboy não inicia');
select tst.falha(format('select public.servico_chegou(%L, 0)', :'s1'), 'não encontrado', 'outro motoboy não marca chegada');
select tst.falha(format('select public.servico_entrega(%L, 1, ''Fulano'', ''123456'')', :'s1'), 'não encontrado', 'outro motoboy não conclui');
select tst.falha(format('select public.servico_desistir_aceito(%L)', :'s1'), 'não encontrado', 'outro motoboy não desiste pelo escolhido');
-- antes de iniciar
select tst.como('moto1');
select tst.falha(format('select public.servico_chegou(%L, 0)', :'s1'), 'Inicie', 'cheguei antes de iniciar');
select tst.falha(format('select public.servico_retirada(%L, ''Fulano'')', :'s1'), 'Inicie', 'retirada antes de iniciar');
select tst.falha(format('select public.servico_entrega(%L, 1, ''Fulano'', ''123456'')', :'s1'), 'Inicie', 'concluir sem iniciar');
select tst.ok(public.servico_meu_rastreio(:'s1') is not null, 'rastreio existe desde o aceito');
-- iniciar
select (public.servico_iniciar(:'s1'))->>'moto' as moto1tok \gset
select tst.ok((public.servico_iniciar(:'s1'))->>'moto' = :'moto1tok', 'iniciar 2x devolve o mesmo link');
select tst.falha(format('select public.servico_entrega(%L, 1, ''Fulano'', ''123456'')', :'s1'), 'retirada primeiro', 'entrega antes da retirada');
select tst.falha(format('select public.servico_chegou(%L, 1)', :'s1'), 'retirada primeiro', 'chegada na entrega antes da retirada');
select tst.falha(format('select public.servico_chegou(%L, 5)', :'s1'), 'inválido', 'ponto inexistente');
select tst.falha(format('select public.servico_chegou(%L, 0, ''outro-servico/foto.jpg'')', :'s1'), 'Foto inválida', 'foto de outro serviço');
select public.servico_chegou(:'s1', 0, null, null);
select public.servico_chegou(:'s1', 0, null, null);
select tst.ok(tst.v(format('select count(*) from public.mensagens where servico_id=%L and texto like ''%%chegou no local da retirada%%''', :'s1'))::int = 1, 'cheguei 2x = 1 mensagem');
-- espera: chegou há 29,5 min (minuto começado conta), 20 grátis -> 10 min x 0,40 = 4,00
select tst.sql(format($q$update public.servicos set retirada = retirada || jsonb_build_object('chegou_em', now() - interval '29 minutes 30 seconds') where id=%L$q$, :'s1'));
select tst.falha(format('select public.servico_retirada(%L, ''F'')', :'s1'), 'nome', 'retirada sem nome');
select public.servico_retirada(:'s1', 'Fulano da Loja', null);
select tst.falha(format('select public.servico_retirada(%L, ''Fulano'')', :'s1'), 'já foi registrada', 'retirada 2x');
select tst.ok(tst.v(format('select espera_min||''/''||espera_valor from public.servicos where id=%L', :'s1')) = '10/4.00', 'espera 10 min = R$ 4,00');
select public.servico_chegou(:'s1', 1, null, 'portão fechado, número não bate');
select tst.ok(tst.v(format('select count(*) from public.mensagens where servico_id=%L and texto like ''%%Confirmado manualmente%%''', :'s1'))::int = 1, 'chegada manual registra o motivo');
select tst.falha(format('select public.servico_entrega(%L, 1, ''Cliente'', ''12'')', :'s1'), 'RG', 'entrega com RG curto');
select tst.ok(public.servico_entrega(:'s1', 1, 'Cliente Final', '12.345.678-9', null) = 'concluido', 'última entrega conclui');
select tst.falha(format('select public.servico_entrega(%L, 1, ''Cliente'', ''123456'')', :'s1'), 'Inicie', 'concluir 2x');
select tst.ok(tst.v(format('select r.status from public.rastreios r join public.servicos s on s.rastreio_ver=r.token_ver where s.id=%L', :'s1')) = 'finalizado', 'rastreio finalizado ao concluir');
select tst.ok(public.rastreio_posicao(:'moto1tok', -23.56, -46.65) = 'finalizado', 'posição depois de concluir não grava');
-- depois de concluído
select tst.como('loja');
select tst.falha(format('select public.servico_cancelar(%L)', :'s1'), 'concluído ou cancelado', 'cancelar depois de concluído');
select tst.falha(format('select public.servico_excluir(%L)', :'s1'), 'cancelados', 'excluir concluído');
-- pagamento
select tst.ok((public.servico_pix(:'s1'))->>'valor' = '34.00', 'PIX: frete 30 + espera 4 = 34');
select tst.como('loja2'); select tst.falha(format('select public.servico_paguei(%L, null)', :'s1'), 'não encontrado', 'outra loja não marca pago');
select tst.como('moto2'); select tst.falha(format('select public.servico_recebi(%L)', :'s1'), 'não encontrado', 'outro motoboy não confirma recebido');
select tst.falha(format('select public.servico_nao_recebi(%L, ''x'')', :'s1'), 'não encontrado', 'outro motoboy não reclama');
select tst.como('loja');
select tst.falha(format('select public.servico_paguei(%L, ''outro/comprovante.jpg'')', :'s1'), 'Comprovante inválido', 'comprovante de outro serviço');
select public.servico_paguei(:'s1', :'s1' || '/comprovante.jpg');
select public.servico_paguei(:'s1', null);
select tst.ok(tst.v(format('select pag_comprovante from public.servicos where id=%L', :'s1')) = :'s1' || '/comprovante.jpg', 'marcar pago 2x não apaga o comprovante');
select tst.ok(tst.v(format('select count(*) from public.avisos where servico_id=%L and tipo=''pagamento''', :'s1'))::int = 1, 'aviso de pagamento ao motoboy 1x só');
select tst.como('moto1');
select public.servico_nao_recebi(:'s1', 'não caiu ainda');
select tst.ok(public.servico_recebi(:'s1') = 'ok', 'motoboy confirma recebido');
select tst.ok(public.servico_recebi(:'s1') = 'ok', 'recebido 2x não quebra');
select tst.falha(format('select public.servico_nao_recebi(%L, ''x'')', :'s1'), 'já confirmou', 'não recebi depois de recebido');
select tst.como('loja'); select tst.falha(format('select public.servico_paguei(%L, null)', :'s1'), 'já foi confirmado', 'marcar pago depois de recebido');
-- avisos e chat
select tst.ok(tst.v(format($q$select string_agg(distinct tipo, ',' order by tipo) from public.avisos where servico_id=%L and user_id=%L$q$, :'s1', tst.id('loja'))) like '%andamento%concluido%', 'loja recebe andamento e concluído');
select tst.ok(tst.v(format($q$select count(*) from public.avisos where servico_id=%L and user_id=%L and tipo='escolhido'$q$, :'s1', tst.id('moto1')))::int = 1, 'moto1 recebe aviso de escolhido');
select tst.como('moto3'); select tst.falha(format('select * from public.chat_listar(%L)', :'s1'), 'não encontrada', 'outro motoboy não lê o chat');
select tst.falha(format('select public.chat_enviar(%L, ''oi'')', :'s1'), 'não encontrada', 'outro motoboy não escreve no chat');
select tst.como('moto1'); select tst.falha(format('select public.chat_enviar(%L, ''   '')', :'s1'), 'vazia', 'mensagem vazia');
select tst.ok(public.chat_enviar(:'s1', 'obrigado!') > 0, 'chat depois de concluído funciona');
-- rastreio do cliente
select tst.como('loja');
select (public.servico_links_clientes(:'s1'))->>'ver' as ver1, (public.servico_links_clientes(:'s1'))->'links'->0->>'tok' as tok1 \gset
reset role; set role anon; select set_config('request.jwt.claims', '{"role":"anon"}', false);
select tst.ok((public.rastreio_cliente(:'ver1', :'tok1'))->>'servico_status' = 'concluido', 'cliente vê concluído pelo link');
select tst.ok(public.rastreio_cliente(:'ver1', repeat('0',32)) is null, 'token errado não mostra nada');
reset role; set role authenticated;
select tst.como('moto1'); select tst.falha(format('select public.servico_links_clientes(%L)', :'s1'), 'não encontrado', 'motoboy não pega links do cliente');

-- ---------- 3. agendado (dinheiro): todos da categoria veem, o 1º que pega fica ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua Augusta 200', -23.5530, -46.6570)), 0, 'moto', 'dinheiro', now() + interval '3 hours') as s2 \gset
select tst.ok(tst.v(format('select forma_pag from public.servicos where id=%L', :'s2')) = 'dinheiro', 'forma dinheiro gravada');
select tst.como('moto4'); select tst.ok(tst.n_prox(-23.7000,-46.6559, :'s2') = 1, 'agendado: moto4 a 15 km vê');
select tst.ok(public.servico_candidatar(:'s2') = 'aceito', 'agendado: 1º que pega fica com ele');
select tst.ok(tst.v(format('select status||''/''||(pego_por=%L) from public.servicos where id=%L', tst.id('moto4'), :'s2')) = 'aceito/true', 'agendado aceito por moto4');
select tst.ok(public.servico_meu_rastreio(:'s2') is not null, 'agendado: rastreio existe desde o aceito (igual ao escolhido)');
select tst.ok(tst.v(format('select agendado from public.rastreios r join public.servicos s on s.rastreio_ver=r.token_ver where s.id=%L', :'s2')) = to_char((now() + interval '3 hours') at time zone 'America/Sao_Paulo', 'DD/MM/YYYY "às" HH24:MI'), 'hora do agendamento no fuso de São Paulo');
select tst.como('moto1'); select tst.falha(format('select public.servico_candidatar(%L)', :'s2'), 'não está mais aberto', 'agendado já pego');
-- motoboy desiste do agendado antes de iniciar: volta para a lista, ocorrência -10 uma vez
select tst.como('moto4');
select coalesce((public.servico_meu_rastreio(:'s2'))->>'moto', '') as moto4tok \gset
select public.servico_desistir_aceito(:'s2', 'pneu furado');
select tst.falha(format('select public.servico_desistir_aceito(%L)', :'s2'), 'não encontrado', 'desistir 2x');
select tst.ok(tst.v(format('select status||''/''||coalesce(pego_por::text,''-'') from public.servicos where id=%L', :'s2')) = 'aberto/-', 'volta para aberto sem motoboy');
select tst.ok(tst.v(format($q$select count(*) from public.ocorrencias where servico_id=%L and user_id=%L and tipo='cancelou'$q$, :'s2', tst.id('moto4')))::int = 1, 'ocorrência -10 de desistência');
select tst.ok(tst.pos(:'moto4tok') <> 'ok', 'link do motoboy que desistiu para de gravar posição');
-- outro pega e inicia
select tst.como('moto1'); select tst.ok(public.servico_candidatar(:'s2') = 'aceito', 'moto1 pega o agendado');
select tst.ok((public.servico_iniciar(:'s2'))->>'moto' is distinct from :'moto4tok', 'novo motoboy recebe link de rastreio novo');
select tst.ok(tst.pos(:'moto4tok') <> 'ok', 'link antigo continua sem gravar');
select tst.ok(tst.v(format('select coalesce(jsonb_array_length(pontos),0) from public.servico_trilha where servico_id=%L', :'s2'))::int = 0 or tst.v(format('select count(*) from public.servico_trilha where servico_id=%L', :'s2'))::int = 0, 'trilha do motoboy anterior foi apagada');
select tst.como('loja');
select tst.ok(not exists (select 1 from public.chat_listar(:'s2') m where m.papel = 'rl'), 'mensagem do motoboy que desistiu não aparece como "Suporte"');
-- cancelar em andamento com o motoboy longe: sem taxa, rastreio finalizado
select tst.ok(public.servico_cancelar(:'s2', 'cliente desistiu') = 'ok', 'cancela em andamento (motoboy longe) sem taxa');
select tst.ok(tst.v(format('select r.status from public.rastreios r join public.servicos s on s.rastreio_ver=r.token_ver where s.id=%L', :'s2')) = 'finalizado', 'rastreio finalizado ao cancelar');
select tst.falha(format('select public.servico_cancelar(%L)', :'s2'), 'concluído ou cancelado', 'cancelar 2x');
select tst.como('moto1');
select tst.falha(format('select public.servico_chegou(%L, 0)', :'s2'), 'Inicie', 'motoboy não age em frete cancelado');
select tst.falha(format('select public.chat_enviar(%L, ''oi'')', :'s2'), 'cancelado', 'chat fechado no cancelado');
select tst.como('loja'); select tst.ok(public.servico_excluir(:'s2') = 'ok', 'exclui cancelado');

-- ---------- 3b. desistência depois de escolhido (o rastreio já existe desde o aceito) ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua Desiste 1', -23.5670,-46.6900))) as d1 \gset
select tst.sql(format('update public.localizacoes set lat=-23.5650, lon=-46.6559, atualizado_em=now() where user_id=%L', tst.id('moto3')));
select tst.como('moto3'); select public.servico_candidatar(:'d1');
select tst.como('moto2'); select public.servico_candidatar(:'d1');
select tst.como('loja'); select public.servico_escolher(:'d1', tst.id('moto3'));
select public.servico_links_clientes(:'d1')->>'ver' as dver \gset
select tst.como('moto3');
select (public.servico_meu_rastreio(:'d1'))->>'moto' as moto3tok \gset
select tst.ok(tst.pos(:'moto3tok') = 'ok', 'link do motoboy escolhido grava posição');
select tst.ok(public.chat_enviar(:'d1', 'estou indo') > 0, 'motoboy escreve no chat');
select public.servico_desistir_aceito(:'d1', 'moto quebrou');
select tst.ok(tst.pos(:'moto3tok') <> 'ok', 'link do motoboy que desistiu para de gravar posição (escolhido)');
select tst.como('loja');
select tst.ok(public.servico_links_clientes(:'d1')->>'ver' is null or public.servico_links_clientes(:'d1')->>'ver' = :'dver', 'links do cliente: ou somem ou continuam os mesmos');
select tst.como('moto2'); select public.servico_candidatar(:'d1');
select tst.como('loja'); select public.servico_escolher(:'d1', tst.id('moto2'));
select tst.ok(not exists (select 1 from public.chat_listar(:'d1') m where m.papel = 'rl'), 'chat: motoboy anterior não aparece como "Suporte"');
select tst.como('moto2');
select tst.ok((public.servico_meu_rastreio(:'d1'))->>'moto' <> :'moto3tok', 'novo escolhido tem link próprio');
select tst.ok(tst.v(format('select coalesce(max(jsonb_array_length(pontos)),0) from public.servico_trilha where servico_id=%L', :'d1'))::int = 0, 'trilha do motoboy anterior não fica no frete');
select tst.como('loja'); select public.servico_cancelar(:'d1');

-- ---------- 4. várias paradas + retirada no meio + com retorno ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(
   tst.p('Rua Entrega A 10', -23.5650,-46.6700),
   tst.p('Loja Parceira B 20', -23.5700,-46.6800, 'retirada'),
   tst.p('Rua Entrega C 30', -23.5800,-46.6900),
   tst.p('Av Paulista 1000 (retorno à retirada)', -23.5614,-46.6559)), 0, 'moto', 'pix', null, 9) as s3 \gset
select tst.ok(tst.v(format('select valor from public.servicos where id=%L', :'s3'))::numeric = 25 + 2*3, 'tabela 9 km (25) + 3 pontos extras (2 cada)');
select tst.como('moto2'); select public.servico_candidatar(:'s3');
select tst.como('loja'); select public.servico_escolher(:'s3', tst.id('moto2'));
select tst.como('moto2'); select public.servico_iniciar(:'s3'); select public.servico_retirada(:'s3', 'Fulano', null);
select tst.falha(format('select public.servico_entrega(%L, 0, ''X'', ''1234567'')', :'s3'), 'inválida', 'entrega ponto 0');
select tst.falha(format('select public.servico_entrega(%L, 9, ''X'', ''1234567'')', :'s3'), 'inválida', 'entrega ponto 9');
select tst.ok(public.servico_entrega(:'s3', 2, 'Beltrano Parceiro', '', null) = 'ok', 'retirada no meio aceita sem RG');
select tst.falha(format('select public.servico_entrega(%L, 2, ''Beltrano'', '''')', :'s3'), 'já foi registrada', 'parada 2x');
select tst.ok(public.servico_entrega(:'s3', 1, 'Cliente A', '1234567', null) = 'ok', 'entrega A');
select tst.ok(public.servico_entrega(:'s3', 3, 'Cliente C', '1234567', null) = 'ok', 'entrega C');
select tst.ok(public.servico_entrega(:'s3', 4, 'Recepção', '1234567', null) = 'concluido', 'retorno conclui');

-- ---------- 5. encaixe: só pega outro se os dois aceitam encaixe e vão no mesmo sentido ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua Sul 1', -23.6000,-46.6559)), 0, 'moto', 'pix', null, 5, true) as e1 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Sul 2', -23.6100,-46.6559)), 0, 'moto', 'pix', null, 5, true) as e2 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Norte 3', -23.5200,-46.6559)), 0, 'moto', 'pix', null, 5, true) as e3 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Sul 4', -23.6050,-46.6559)), 0, 'moto', 'pix', null, 5, false) as e4 \gset
select tst.como('moto1'); select public.servico_candidatar(:'e1');
select tst.como('loja'); select public.servico_escolher(:'e1', tst.id('moto1'));
select tst.como('moto1'); select public.servico_iniciar(:'e1');
select tst.ok(public.servico_candidatar(:'e2') = 'ok', 'encaixe no mesmo sentido: pode');
select tst.falha(format('select public.servico_candidatar(%L)', :'e3'), 'encaixe', 'encaixe no sentido contrário: não pode');
select tst.falha(format('select public.servico_candidatar(%L)', :'e4'), 'encaixe', 'frete sem encaixe: não pode');
select tst.ok(tst.n_prox(-23.5650,-46.6559, :'e4') = 0, 'ocupado não vê frete sem encaixe');
-- motoboy que se candidatou livre e depois foi escolhido em outro (sem encaixe): não pode ser escolhido no segundo
select tst.como('moto3'); select public.minha_posicao(-23.5650,-46.6559);
select tst.como('loja2');
select tst.frete(jsonb_build_array(tst.p('Rua Leste 5', -23.5650,-46.6400))) as f1 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Oeste 6', -23.5650,-46.6800))) as f2 \gset
select tst.como('moto3'); select public.servico_candidatar(:'f1'), public.servico_candidatar(:'f2');
select tst.como('loja2'); select public.servico_escolher(:'f1', tst.id('moto3'));
select tst.falha(format('select public.servico_escolher(%L,%L)', :'f2', tst.id('moto3')), 'outro serviço', 'não escolhe motoboy já ocupado em frete sem encaixe');
select public.servico_cancelar(:'f2'); select public.servico_cancelar(:'f1');
select tst.como('loja'); select public.servico_cancelar(x) from unnest(array[:'e1',:'e2',:'e3',:'e4']::uuid[]) x;

-- ---------- 6. cancelar com o motoboy no local: taxa de deslocamento ----------
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua Taxa 1', -23.5670,-46.6900))) as s4 \gset
select tst.como('moto2'); select public.servico_candidatar(:'s4');
select tst.como('loja'); select public.servico_escolher(:'s4', tst.id('moto2'));
select tst.sql(format('update public.localizacoes set lat=-23.5616, lon=-46.6560, atualizado_em=now() where user_id=%L', tst.id('moto2')));
select tst.como('loja'); select tst.ok(public.servico_cancelar(:'s4') = 'taxa', 'motoboy a 30 m: cancela com taxa');
select tst.ok(tst.v(format('select taxa_desloc from public.servicos where id=%L', :'s4'))::numeric = 15, 'taxa R$ 15');
select tst.ok(tst.v(format('select count(*) from public.creditos_mov where servico_id=%L', :'s4'))::int = 0, 'cobrança de créditos desligada: nada lançado');
-- admin cancela frete aberto: loja recebe aviso
select tst.frete(jsonb_build_array(tst.p('Rua Admin 1', -23.5670,-46.6900))) as s5 \gset
select tst.como('moto1'); select public.servico_candidatar(:'s5');
select tst.como('admin'); select public.servico_cancelar(:'s5', 'duplicado');
select tst.ok(tst.v(format($q$select count(*) from public.avisos where servico_id=%L and user_id=%L and tipo='cancelado'$q$, :'s5', tst.id('loja')))::int = 1, 'admin cancela: loja avisada');
select tst.ok(tst.v(format('select status from public.candidaturas where servico_id=%L', :'s5')) = 'recusada', 'cancelado: candidaturas recusadas');
select tst.como('moto2'); select tst.falha(format('select public.servico_candidatar(%L)', :'s5'), 'não está mais aberto', 'candidatar em frete cancelado');
-- desligar o Disponível tira as candidaturas
select tst.como('loja'); select tst.frete(jsonb_build_array(tst.p('Rua Disp 1', -23.5670,-46.6900))) as s6 \gset
select tst.como('moto2'); select public.servico_candidatar(:'s6'); select public.minha_disponibilidade(false);
select tst.ok(tst.v(format('select status from public.candidaturas where servico_id=%L', :'s6')) = 'desistiu', 'desligar Disponível retira o interesse');
select public.minha_disponibilidade(true), public.minha_posicao(-23.5880,-46.6559);
select tst.como('loja'); select public.servico_cancelar(:'s6');

-- ---------- 7. bloqueio por pagamento (23:59 de São Paulo) e baixa de 48 h ----------
select tst.ok(tst.v($q$select public._pag_prazo('2026-12-25 02:30:00+00') = '2026-12-24 23:59:59-03'$q$)::boolean, 'entrega 23:30 de SP vence 23:59 do mesmo dia em SP');
select tst.ok(tst.v($q$select public._pag_prazo('2026-12-24 03:30:00+00') = '2026-12-24 23:59:59-03'$q$)::boolean, 'entrega 00:30 de SP vence no mesmo dia');
select tst.como('loja2');
select tst.frete(jsonb_build_array(tst.p('Rua Pag 1', -23.5670,-46.6900))) as s7 \gset
select tst.como('moto3'); select public.servico_candidatar(:'s7');
select tst.como('loja2'); select public.servico_escolher(:'s7', tst.id('moto3'));
select tst.como('moto3'); select public.servico_iniciar(:'s7'); select public.servico_retirada(:'s7', 'Fulano'); select public.servico_entrega(:'s7', 1, 'Cliente', '1234567');
select tst.sql(format($q$update public.servicos set concluido_em = now() - interval '50 hours' where id=%L$q$, :'s7'));
select tst.como('loja2');
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua Pag 2', -23.5670,-46.6900)))$$, 'Bloqueado', 'loja bloqueada por pagamento vencido');
select tst.ok((public.meu_bloqueio_pagamento())->>'bloqueado' = 'true', 'tela de bloqueio mostra bloqueado');
select tst.como('moto3');
select tst.falha($$select * from public.servicos_proximos(-23.6300,-46.6559)$$, '48 horas', 'motoboy sem dar baixa em 48 h não recebe');
select tst.como('admin');
select tst.ok(public.ocorrencias_sincronizar() >= 1, 'sincronizar ocorrências');
select public.ocorrencias_sincronizar();
select tst.ok(tst.v(format($q$select count(*) from public.ocorrencias where servico_id=%L and tipo='pagamento'$q$, :'s7'))::int = 1, 'ocorrência de pagamento não duplica');
select public.pag_liberar(:'s7', 'combinado');
select tst.como('loja2'); select tst.frete(jsonb_build_array(tst.p('Rua Pag 3', -23.5670,-46.6900))) as s8 \gset
select public.servico_cancelar(:'s8');
select tst.como('moto3'); select public.servico_nao_recebi(:'s7', 'não pagou');
select tst.ok((select count(*) from public.servicos_proximos(-23.6300,-46.6559)) >= 0, '"não recebi" destrava o motoboy');

-- ---------- 8. créditos com cobrança ligada (simulação: hoje está desligada) ----------
select tst.sql($q$update public.config_sistema set valor = valor || '{"cobrar":true}' where chave='creditos'$q$);
select tst.sql(format($q$insert into public.creditos_mov (user_id,tipo,creditos) values (%L,'recarga',2),(%L,'recarga',5)$q$, tst.id('loja'), tst.id('moto1')));
select tst.como('loja');
select tst.frete(jsonb_build_array(tst.p('Rua Cred 1', -23.5670,-46.6900))) as c1 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Cred 2', -23.5670,-46.6900))) as c2 \gset
select tst.falha($$select tst.frete(jsonb_build_array(tst.p('Rua Cred 3', -23.5670,-46.6900)))$$, 'Sem saldo', 'saldo 2 reserva 2 fretes; o 3º não sai');
select tst.como('moto1'); select public.servico_candidatar(:'c1');
select tst.como('loja'); select public.servico_escolher(:'c1', tst.id('moto1'));
select tst.como('moto1'); select public.servico_iniciar(:'c1'); select public.servico_retirada(:'c1', 'Fulano');
select tst.ok(tst.v(format($q$select count(*) from public.creditos_mov where servico_id=%L and tipo='debito'$q$, :'c1'))::int = 2, 'retirada debita 1 de cada lado');
select tst.como('loja'); select public.servico_cancelar(:'c1');
select tst.ok(tst.v(format($q$select count(*) from public.creditos_mov where servico_id=%L$q$, :'c1'))::int = 2, 'cancelar depois da retirada: sem débito em dobro nem estorno');
select public.servico_cancelar(:'c2');
select tst.ok(tst.v(format($q$select count(*) from public.creditos_mov where servico_id=%L$q$, :'c2'))::int = 0, 'cancelar antes da retirada: nada lançado');
select tst.sql($q$update public.config_sistema set valor = valor || '{"cobrar":false}' where chave='creditos'$q$);

-- ---------- 8b. relatório do motoboy: uma versão só de meu_relatorio (o app chama sem argumentos) ----------
select tst.ok(tst.v($q$select count(*) from pg_proc where proname = 'meu_relatorio' and pronamespace = 'public'::regnamespace$q$)::int = 1, 'meu_relatorio tem uma versão só (senão o PostgREST responde 300 "ambíguo")');
reset role;
create or replace function tst.relat() returns jsonb language plpgsql as $$
begin return public.meu_relatorio(); exception when others then return '[]'::jsonb; end $$;
grant execute on function tst.relat() to authenticated;
set role authenticated;
select tst.como('moto1');
select tst.ok(exists (select 1 from jsonb_array_elements(tst.relat()) x where x->>'id' = :'s1' and x->>'tipo' = 'servico'), 'relatório do moto1 traz o frete concluído');
select tst.como('moto2');
select tst.ok(exists (select 1 from jsonb_array_elements(tst.relat()) x where x->>'id' = :'s4' and x->>'tipo' = 'taxa'), 'relatório do moto2 traz a taxa de deslocamento');

-- ---------- 9. corridas (duas conexões ao mesmo tempo) ----------
reset role;
-- corridas: duas conexões ao mesmo tempo (dblink), rodando como postgres
create or replace function tst.con(c text, quem text) returns void language plpgsql as $$
declare u tst.u; begin
  select * into u from tst.u where nome = quem;
  if c = any(coalesce(dblink_get_connections(), '{}')) then perform dblink_disconnect(c); end if;
  perform dblink_connect(c, format('dbname=%s host=/tmp port=5433 user=postgres', current_database()));
  perform dblink_exec(c, 'set role authenticated');
  perform * from dblink(c, format('select set_config(%L, %L, false)', 'request.jwt.claims', json_build_object('sub',u.id,'role','authenticated','email',u.email)::text)) as t(v text);
end $$;
-- roda q na conexão c e devolve o resultado (texto) ou 'ERRO: ...'
create or replace function tst.r(c text, q text) returns text language plpgsql as $$
declare x text; begin
  select v into x from dblink(c, q) as t(v text); return x;
exception when others then return 'ERRO: ' || sqlerrm; end $$;
create or replace function tst.espera(c text) returns text language plpgsql as $$
declare x text; begin
  select v into x from dblink_get_result(c) as t(v text);
  perform * from dblink_get_result(c) as t(v text);
  return x;
exception when others then return 'ERRO: ' || coalesce(nullif(dblink_error_message(c),'OK'), sqlerrm); end $$;

-- prepara: loja solta R1 e R2, motoboys se candidatam
select set_config('request.jwt.claims', json_build_object('sub',tst.id('loja'),'role','authenticated')::text, false);
set role authenticated;
select tst.frete(jsonb_build_array(tst.p('Rua Corrida 1', -23.5670,-46.6900))) as r1 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Corrida 2', -23.5670,-46.6900))) as r2 \gset
select tst.frete(jsonb_build_array(tst.p('Rua Corrida 3', -23.5670,-46.6900))) as r3 \gset
select tst.como('moto1'); select public.servico_candidatar(:'r1'), public.servico_candidatar(:'r2');
select tst.como('moto2'); select public.servico_candidatar(:'r1'), public.servico_candidatar(:'r2'), public.servico_candidatar(:'r3');
select tst.como('moto3'); select public.minha_posicao(-23.5650,-46.6559);
reset role;

-- C1: loja escolhe moto1 enquanto moto1 desiste (desistência ainda sem commit)
select tst.con('B','moto1'), tst.con('A','loja');
select dblink_exec('B', 'begin');
select tst.r('B', format('select public.servico_desistir(%L)', :'r1'));
select dblink_send_query('A', format('select public.servico_escolher(%L,%L)', :'r1', tst.id('moto1')));
select pg_sleep(0.7);
select dblink_exec('B', 'commit');
select tst.espera('A') as c1 \gset
select tst.ok(not exists (select 1 from public.servicos s join public.candidaturas c on c.servico_id = s.id and c.prestador_id = s.pego_por
                          where s.id = :'r1' and c.status <> 'escolhida')
              and not exists (select 1 from public.servicos s where s.id = :'r1' and s.pego_por is not null
                              and not exists (select 1 from public.candidaturas c where c.servico_id=s.id and c.prestador_id=s.pego_por and c.status='escolhida')),
  'C1 escolher x desistir ao mesmo tempo: frete não fica com motoboy que desistiu [escolher respondeu: ' || :'c1' || ']');
select tst.r('A', format('select public.servico_cancelar(%L)', :'r1'));

-- C2: escolher moto2 em R2 enquanto moto2 desliga o Disponível
select tst.con('B','moto2');
select dblink_exec('B', 'begin');
select tst.r('B', 'select public.minha_disponibilidade(false)::text');
select dblink_send_query('A', format('select public.servico_escolher(%L,%L)', :'r2', tst.id('moto2')));
select pg_sleep(0.7);
select dblink_exec('B', 'commit');
select tst.espera('A') as c2 \gset
select tst.ok(not exists (select 1 from public.servicos s where s.id = :'r2' and s.pego_por is not null
                          and not exists (select 1 from public.candidaturas c where c.servico_id=s.id and c.prestador_id=s.pego_por and c.status='escolhida')),
  'C2 escolher x desligar Disponível: frete não fica preso [escolher respondeu: ' || :'c2' || ']');
select tst.r('A', format('select public.servico_cancelar(%L)', :'r2'));
select tst.r('B', 'select public.minha_disponibilidade(true)::text'), tst.r('B', 'select public.minha_posicao(-23.5880,-46.6559)::text');

-- C3: dois motoboys disputam a última vaga (R3 já tem moto2 desistido -> põe 2 ativos e disputa a 3ª)
select tst.con('C','moto3'), tst.con('D','moto4'), tst.con('E','moto1'), tst.con('F','moto2');
select tst.r('E', format('select public.servico_candidatar(%L)', :'r3'));
select tst.r('F', format('select public.servico_candidatar(%L)', :'r3'));
select tst.r('D', 'select public.minha_posicao(-23.5650,-46.6559)::text');
select dblink_exec('C', 'begin');
select tst.r('C', format('select public.servico_candidatar(%L)', :'r3'));
select dblink_send_query('D', format('select public.servico_candidatar(%L)', :'r3'));
select pg_sleep(0.5);
select dblink_exec('C', 'commit');
select tst.espera('D') as c3 \gset
select tst.ok((select count(*) from public.candidaturas where servico_id = :'r3' and status = 'ativa') = 3,
  'C3 última vaga ao mesmo tempo: continua 3 interessados [o 4º respondeu: ' || :'c3' || ']');

-- C4: dois cliques em "entrega feita" ao mesmo tempo
select tst.r('A', format('select public.servico_escolher(%L,%L)', :'r3', tst.id('moto3')));
select tst.r('C', format('select public.servico_iniciar(%L)::text', :'r3'));
select tst.r('C', format('select public.servico_retirada(%L, %L)', :'r3', 'Fulano'));
select tst.con('C2','moto3');
select dblink_exec('C', 'begin');
select tst.r('C', format('select public.servico_entrega(%L, 1, %L, %L)', :'r3', 'Cliente', '1234567'));
select dblink_send_query('C2', format('select public.servico_entrega(%L, 1, %L, %L)', :'r3', 'Cliente', '1234567'));
select pg_sleep(0.5);
select dblink_exec('C', 'commit');
select tst.espera('C2') as c4 \gset
select tst.ok((select count(*) from public.mensagens where servico_id = :'r3' and texto like '✅ Entrega 1 feita%') = 1
          and (select count(*) from public.mensagens where servico_id = :'r3' and texto like '🏁%') = 1,
  'C4 dois cliques em entrega: 1 registro só [2º clique: ' || :'c4' || ']');

-- C5: loja cancela enquanto o motoboy inicia
select set_config('request.jwt.claims', json_build_object('sub',tst.id('loja'),'role','authenticated')::text, false);
set role authenticated;
select tst.frete(jsonb_build_array(tst.p('Rua Corrida 5', -23.5670,-46.6900))) as r5 \gset
select tst.como('moto1'); select public.servico_candidatar(:'r5');
select tst.como('loja'); select public.servico_escolher(:'r5', tst.id('moto1'));
reset role;
select dblink_exec('A', 'begin');
select tst.r('A', format('select public.servico_cancelar(%L)', :'r5'));
select dblink_send_query('E', format('select public.servico_iniciar(%L)::text', :'r5'));
select pg_sleep(0.5);
select dblink_exec('A', 'commit');
select tst.espera('E') as c5 \gset
select tst.ok((select status from public.servicos where id = :'r5') = 'cancelado' and :'c5' like 'ERRO%',
  'C5 cancelar x iniciar: fica cancelado e o iniciar avisa [iniciar respondeu: ' || :'c5' || ']');

-- C6: duas empresas escolhem o mesmo motoboy (fretes sem encaixe) ao mesmo tempo
select set_config('request.jwt.claims', json_build_object('sub',tst.id('loja'),'role','authenticated')::text, false);
set role authenticated;
select tst.frete(jsonb_build_array(tst.p('Rua Corrida 6', -23.5670,-46.6900))) as r6 \gset
select tst.como('loja2'); select tst.frete(jsonb_build_array(tst.p('Rua Corrida 7', -23.5670,-46.6900))) as r7 \gset
reset role;
update public.localizacoes set lat=-23.5650, lon=-46.6559, atualizado_em=now() where user_id=tst.id('moto4');
set role authenticated;
select tst.como('moto4'); select public.servico_candidatar(:'r6'), public.servico_candidatar(:'r7');
reset role;
select tst.con('L2','loja2');
select dblink_exec('A', 'begin');
select tst.r('A', format('select public.servico_escolher(%L,%L)', :'r6', tst.id('moto4')));
select dblink_send_query('L2', format('select public.servico_escolher(%L,%L)', :'r7', tst.id('moto4')));
select pg_sleep(0.7);
select dblink_exec('A', 'commit');
select tst.espera('L2') as c6 \gset
select tst.ok((select count(*) from public.servicos where pego_por = tst.id('moto4') and status in ('aceito','em_andamento')) = 1,
  'C6 duas empresas escolhem o mesmo motoboy ao mesmo tempo: ele fica com um frete só [2ª respondeu: ' || :'c6' || ']');

select dblink_disconnect(x) from unnest(dblink_get_connections()) x;

select 'verificações: ' || count(*) filter (where ok) || ' ok, ' || count(*) filter (where not ok) || ' falharam' from tst.log;
do $$ begin if exists (select 1 from tst.log where not ok) then raise exception 'HÁ FALHAS: %', (select string_agg(msg, E'\n') from tst.log where not ok); end if; end $$;
select 'TUDO OK';
