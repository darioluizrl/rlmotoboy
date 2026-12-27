-- testes/admin-semear.sql — completa o banco ESPELHO de escala (depois de testes/carga/semear.sql) com o que as telas
-- do admin leem: documentos, convites, créditos, suporte, comunicados lidos e fretes que viram ocorrência.
-- Só dados inventados (@teste.invalid). Nunca rode na produção.
--   psql -h /tmp -p 5434 -U postgres -d NOME -f sistema-controle/supabase/testes/admin-semear.sql
\set ON_ERROR_STOP 1
set session_replication_role = replica;
truncate public.documentos, public.creditos_mov, public.suporte_msgs, public.comunicados_lidos, public.ocorrencias;
delete from public.comunicados;
-- convites (20) e 70% dos cadastros entraram por um deles
insert into public.convites (codigo, tipo, descricao, usos_max, usos, ativo, criado_em)
  select 'CV-TESTE' || lpad(g::text, 3, '0'), case when g % 2 = 0 then 'prestador' else 'contratante' end, 'Convite inventado ' || g, 1000, 0, true, now() - (g || ' days')::interval
  from generate_series(1, 20) g on conflict do nothing;
update public.perfis set convite = 'CV-TESTE' || lpad((1 + abs(hashtext(user_id::text)) % 20)::text, 3, '0') where abs(hashtext(user_id::text)) % 10 < 7;
-- situação dos cadastros: 5% em análise, 2% recusados, 1% bloqueados; 3% sem PIX; 20% das empresas com logo de ~60 KB
update public.perfis set status = 'pendente' where abs(hashtext('s' || user_id::text)) % 100 < 5;
update public.perfis set status = 'recusado', motivo = 'foto ilegível' where abs(hashtext('s' || user_id::text)) % 100 between 5 and 6;
update public.perfis set status = 'bloqueado', bloqueio_motivo = 'teste' where abs(hashtext('s' || user_id::text)) % 100 = 7;
update public.perfis set pix_tipo = 'aleatoria', pix_chave = md5(user_id::text), pix_nome = nome, pix_banco = 'Banco Teste', modelo = case when recebe then 'Moto Teste' end,
       cnh_validade = case when recebe then current_date + 400 end
  where abs(hashtext('p' || user_id::text)) % 100 >= 3;
update public.perfis set marca_nome = 'Marca ' || nome, marca_logo = 'data:image/png;base64,' || repeat('A', 60000)
  where envia and abs(hashtext('l' || user_id::text)) % 100 < 20;
update public.perfis set envia = true where recebe and abs(hashtext('e' || user_id::text)) % 100 < 5;   -- 5% dos motoboys também soltam
update public.perfis set veiculo = 'carro', placa = 'CAR' || right(placa, 4) where recebe and abs(hashtext('v' || user_id::text)) % 100 < 10;
-- documentos: quem pega 3, quem solta 2; 10% sem a selfie
insert into public.documentos (user_id, tipo, caminho, criado_em)
  select p.user_id, t, p.user_id || '/' || t || '.jpg', now() - interval '30 days'
  from public.perfis p cross join lateral unnest(case when p.recebe then array['selfie','cnh','crlv'] else array['selfie','cnh'] end) t
  where not (t = 'selfie' and abs(hashtext('d' || p.user_id::text)) % 100 < 10);
-- créditos: cada cadastro aprovado tem 1 recarga e ~10 débitos
insert into public.creditos_mov (user_id, tipo, creditos, valor, criado_em)
  select user_id, 'recarga', 20, 15, now() - interval '20 days' from public.perfis where status = 'aprovado';
insert into public.creditos_mov (user_id, tipo, creditos, criado_em)
  select p.user_id, 'debito', -1, now() - (g || ' hours')::interval from public.perfis p cross join generate_series(1, 10) g where p.status = 'aprovado';
update public.perfis set isento = true where abs(hashtext('i' || user_id::text)) % 100 < 4;
-- suporte: 3.000 pessoas já falaram com o suporte, ~70 mensagens por conversa ao longo da história (210 mil), 40 com mensagem não lida
insert into public.suporte_msgs (user_id, autor, de_admin, texto, criado_em, lida)
  select c.uid, c.uid, (g % 2 = 0), 'mensagem de suporte inventada ' || g, now() - ((c.n * 7 + g * 600) || ' seconds')::interval, true
  from (select uid, n from public.carga_ids where tipo in ('moto','loja') and n <= 1500) c cross join generate_series(1, 70) g;
update public.suporte_msgs set lida = false where not de_admin and user_id in (select uid from public.carga_ids where tipo = 'moto' and n <= 40)
  and id in (select max(id) from public.suporte_msgs where not de_admin group by user_id);
-- comunicados: 80 (os 60 mais novos aparecem), 10 pendentes; os "todos" lidos por 80% da base
insert into public.comunicados (titulo, texto, criado_por, criado_em, status, destino, destino_user, decidido_por, decidido_em)
  select 'Comunicado ' || g, 'Texto inventado ' || g, (select uid from public.carga_ids where tipo = 'adm' and n = 1 + g % 2), now() - ((80 - g) || ' hours')::interval,
         case when g > 70 then 'pendente' else 'aprovado' end,
         (array['todos','envia','recebe','usuario'])[1 + g % 4], case when g % 4 = 3 then (select uid from public.carga_ids where tipo = 'moto' and n = g) end,
         case when g <= 70 then (select uid from public.carga_ids where tipo = 'adm' and n = 2 + g % 2) end, case when g <= 70 then now() end
  from generate_series(1, 80) g;
insert into public.comunicados_lidos (comunicado_id, user_id, lido_em)
  select c.id, p.user_id, c.criado_em + interval '1 hour' from public.comunicados c join public.perfis p
    on (c.destino = 'todos' or (c.destino = 'envia' and p.envia) or (c.destino = 'recebe' and p.recebe) or (c.destino = 'usuario' and p.user_id = c.destino_user))
  where c.status = 'aprovado' and abs(hashtext(c.id || p.user_id::text)) % 100 < 80;
-- fretes que viram ocorrência: 3.000 concluídos sem baixa (vencidos) e 2.000 entregues depois do prazo
update public.servicos set recebido_em = null, pago_em = null where status = 'concluido' and numero % 50 = 7;
update public.servicos set prazo_ate = concluido_em - interval '10 minutes' where status = 'concluido' and numero % 75 = 11;
set session_replication_role = origin;
analyze;
select (select count(*) from public.documentos) docs, (select count(*) from public.creditos_mov) cred, (select count(*) from public.suporte_msgs) sup,
       (select count(*) from public.comunicados_lidos) lidos, (select count(*) from public.servicos where status='concluido' and recebido_em is null) sem_baixa,
       pg_size_pretty(pg_database_size(current_database())) tamanho;
