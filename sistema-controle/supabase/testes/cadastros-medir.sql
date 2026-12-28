-- testes/cadastros-medir.sql — tempo de adm_cadastros (95) com ~10 mil cadastros, como o PostgREST chamaria (dono no jwt).
-- Banco ESPELHO/teste (nunca a produção). Tudo em begin ... rollback, com dados inventados (@medir.invalid).
--   psql -h /tmp -p 5434 -U postgres -d NOME -f sistema-controle/supabase/testes/cadastros-medir.sql
\set ON_ERROR_STOP 1
\pset tuples_only on
\pset format unaligned
set client_min_messages = notice;
begin;
set local jit = off;
create function pg_temp.medir(nome text, f text) returns text language plpgsql as $f$
declare t0 timestamptz; ms numeric[] := '{}'; s jsonb; i int;
begin
  for i in 1..7 loop
    t0 := clock_timestamp();
    execute format('select public.adm_cadastros(null, null, %L, 50, 0)', f) into s;
    ms := ms || round(extract(epoch from clock_timestamp() - t0) * 1000, 1);
  end loop;
  select array_agg(x order by x) into ms from unnest(ms) x;
  return rpad(nome, 58) || lpad(ms[4]::text, 7) || ' ms  ' || lpad(round(octet_length(s::text) / 1024.0, 1)::text, 6) || ' KB  total ' || (s->>'total');
end $f$;
set local session_replication_role = replica;
insert into auth.users (id, email, created_at)
  select ('e9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'm' || g || '@medir.invalid', now() from generate_series(1, 10001) g;
insert into public.membros (user_id, email, papel, ativo, permissoes, nome)
  values ('e9000000-0000-0000-0000-000000010001', 'm10001@medir.invalid', 'dono', true, '{}', 'Dono Medir') on conflict do nothing;
insert into public.perfis (user_id, email, tipo, pessoa, nome, documento, telefone, cidade, veiculo, placa, modelo, cnh_validade, status, envia, recebe,
                           pix_tipo, pix_chave, pix_nome, pix_banco, criado_em, atualizado_em)
  select ('e9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 'm' || g || '@medir.invalid', case when g % 5 <> 0 then 'prestador' else 'contratante' end,
         case when g % 17 = 0 then 'pj' else 'pf' end, 'Pessoa Medir ' || g, lpad(g::text, 11, '0'), '119' || lpad(g::text, 8, '0'),
         (array['São Paulo', 'Santo André', 'São Bernardo do Campo', 'Diadema', 'Mauá', 'Guarulhos', 'Osasco', 'Campinas', ''])[1 + g % 9],
         case when g % 5 <> 0 then (array['moto', 'moto', 'moto', 'carro', 'utilitario', 'caminhao'])[1 + g % 6] end,
         case when g % 5 <> 0 and g % 23 <> 0 then 'MED' || lpad((g % 10000)::text, 4, '0') end, case when g % 5 <> 0 then 'Modelo' end,
         case when g % 5 <> 0 then current_date + (g % 900) - 100 end,
         (array['aprovado', 'aprovado', 'aprovado', 'pendente', 'recusado', 'bloqueado', 'aprovado'])[1 + g % 7], g % 5 = 0 or g % 11 = 0, g % 5 <> 0,
         'email', case when g % 13 <> 0 then 'chave' || g end, 'Titular', 'Banco', now() - (g % 400 || ' days')::interval - (g || ' seconds')::interval, now()
  from generate_series(1, 10000) g;
insert into public.documentos (user_id, tipo, caminho)
  select ('e9000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, t, g || '/' || t || '.jpg'
  from generate_series(1, 10000) g, unnest(array['selfie', 'cnh', 'crlv']) with ordinality u(t, o) where (g + o) % 4 <> 0;
set local session_replication_role = origin;
analyze public.perfis; analyze public.documentos;
select 'perfis: ' || count(*) from public.perfis;
select set_config('request.jwt.claims', json_build_object('sub', 'e9000000-0000-0000-0000-000000010001', 'role', 'authenticated')::text, false);
set role authenticated;
select pg_temp.medir('sem filtro (texto simples, como o app antigo)', '');
select pg_temp.medir('situação "com pendência" (texto simples)', 'aprovado_pend');
select pg_temp.medir('JSON vazio (site novo, 1ª carga)', '{}');
select pg_temp.medir('JSON: com pendência + falta CNH/PIX + moto + 2 cidades', '{"s":"aprovado_pend","f":["cnh","pix"],"v":["moto"],"c":["São Paulo","Diadema"]}');
select pg_temp.medir('JSON: 30 dias + ordem nome', '{"d":30,"o":"nome"}');
select pg_temp.medir('JSON: mais pendências', '{"o":"pend"}');
reset role;
rollback;
