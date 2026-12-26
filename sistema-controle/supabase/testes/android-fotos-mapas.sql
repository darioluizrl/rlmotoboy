-- testes/android-fotos-mapas.sql — roda no ESPELHO depois da 91 (termina com erro se algo falhar; antes da 91 falha)
-- psql -h /tmp -p 5434 -U postgres -d NOME -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/android-fotos-mapas.sql
\set ON_ERROR_STOP 1
begin;
-- 1) coluna da última consulta ao Mercado Pago
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='recargas_pix' and column_name='mp_consultado_em')
    then raise exception 'FALHA: falta recargas_pix.mp_consultado_em (rode a 91)'; end if;
  if not exists (select 1 from pg_policies where schemaname='storage' and tablename='objects' and policyname='selfie_mini_para_quem_envia')
    then raise exception 'FALHA: falta a regra selfie_mini_para_quem_envia (rode a 91)'; end if;
  raise notice 'OK: coluna e regra existem';
end $$;

-- 2) quem vê a miniatura da selfie: dados inventados (gatilhos desligados só para montar)
set local session_replication_role = replica;
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000f101','solta.f@teste.invalid'),
  ('00000000-0000-0000-0000-00000000f102','moto.f@teste.invalid'),
  ('00000000-0000-0000-0000-00000000f103','outro.f@teste.invalid');
insert into public.perfis (user_id, tipo, nome, documento, telefone, status, envia, recebe) values
  ('00000000-0000-0000-0000-00000000f101','contratante','Solta F','00000000000','0','aprovado',true,false),
  ('00000000-0000-0000-0000-00000000f102','prestador','Moto F','00000000001','0','aprovado',false,true),
  ('00000000-0000-0000-0000-00000000f103','contratante','Outro F','00000000002','0','aprovado',true,false);
insert into public.servicos (id, criado_por, retirada, paradas, km, veiculo, valor) values
  ('00000000-0000-0000-0000-00000000f201', '00000000-0000-0000-0000-00000000f101', '{}', '[]', 5, 'moto', 20);
insert into public.candidaturas (servico_id, prestador_id, status) values
  ('00000000-0000-0000-0000-00000000f201','00000000-0000-0000-0000-00000000f102','ativa');
insert into public.documentos (user_id, tipo, caminho) values
  ('00000000-0000-0000-0000-00000000f102','selfie','00000000-0000-0000-0000-00000000f102/selfie-1.jpg'),
  ('00000000-0000-0000-0000-00000000f102','cnh','00000000-0000-0000-0000-00000000f102/cnh-1.jpg');
insert into storage.objects (bucket_id, name) values
  ('documentos','00000000-0000-0000-0000-00000000f102/selfie-1.jpg'),
  ('documentos','00000000-0000-0000-0000-00000000f102/selfie-1.jpg.mini.jpg'),
  ('documentos','00000000-0000-0000-0000-00000000f102/cnh-1.jpg'),
  ('documentos','00000000-0000-0000-0000-00000000f102/cnh-1.jpg.mini.jpg');   -- miniatura de documento que NÃO é selfie: ninguém de fora vê
set local session_replication_role = origin;

set local role authenticated;
do $$
declare n int; ver text[];
begin
  -- 2a) padrão (sem config 'fotos'): igual a hoje — quem soltou não vê nada da pasta do motoboy
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000f101","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000f101', true);
  select count(*) into n from storage.objects where bucket_id='documentos' and name like '00000000-0000-0000-0000-00000000f102/%';
  if n <> 0 then raise exception 'FALHA: com a regra desligada quem soltou vê % arquivos', n; end if;
  raise notice 'OK padrão: quem soltou não vê (como hoje)';

  -- o próprio motoboy vê os seus 4 (regra docs_storage_ver, inalterada)
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000f102","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000f102', true);
  select count(*) into n from storage.objects where bucket_id='documentos' and name like '00000000-0000-0000-0000-00000000f102/%';
  if n <> 4 then raise exception 'FALHA: o motoboy vê % dos seus 4 arquivos', n; end if;
  raise notice 'OK motoboy vê os próprios (inclusive a miniatura)';
end $$;
reset role;

-- 2b) Dário liga a opção: quem soltou vê SÓ a miniatura da selfie de quem se candidatou
insert into public.config_sistema (chave, valor) values ('fotos', '{"selfie_mini_para_quem_solta": true}')
  on conflict (chave) do update set valor = excluded.valor;
set local role authenticated;
do $$
declare n int; ver text[];
begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000f101","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000f101', true);
  select array_agg(name order by name) into ver from storage.objects where bucket_id='documentos' and name like '00000000-0000-0000-0000-00000000f102/%';
  -- (a selfie inteira continua sem abrir para quem soltou, como hoje na produção: a regra antiga lê documentos sob RLS)
  if ver is distinct from array['00000000-0000-0000-0000-00000000f102/selfie-1.jpg.mini.jpg']
    then raise exception 'FALHA: quem soltou vê %', ver; end if;
  raise notice 'OK ligado, quem soltou: %', ver;

  -- outra empresa sem candidatura: não vê nada
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000f103","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000f103', true);
  select count(*) into n from storage.objects where bucket_id='documentos' and name like '00000000-0000-0000-0000-00000000f102/%';
  if n <> 0 then raise exception 'FALHA: estranho vê % arquivos', n; end if;
  raise notice 'OK estranho não vê';
end $$;
reset role;

-- 3) candidatura desistida: quem soltou deixa de ver a miniatura (igual à selfie)
update public.candidaturas set status='desistiu' where servico_id='00000000-0000-0000-0000-00000000f201';
set local role authenticated;
do $$ declare n int; begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000f101","role":"authenticated"}', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000f101', true);
  select count(*) into n from storage.objects where bucket_id='documentos' and name like '00000000-0000-0000-0000-00000000f102/%';
  if n <> 0 then raise exception 'FALHA: depois de desistir, quem soltou ainda vê % arquivos', n; end if;
  raise notice 'OK sem candidatura ativa não vê';
end $$;
reset role;

-- 4) a regra não deu nada a anon; nome estranho não dá erro
do $$ begin
  if exists (select 1 from pg_policies where policyname='selfie_mini_para_quem_envia' and 'anon' = any(roles)) then raise exception 'FALHA: anon na regra'; end if;
  if has_function_privilege('anon', 'public.selfie_mini_visivel(text)', 'execute') then raise exception 'FALHA: anon executa selfie_mini_visivel'; end if;
  if not has_function_privilege('authenticated', 'public.selfie_mini_visivel(text)', 'execute') then raise exception 'FALHA: authenticated sem execute'; end if;
  if public.selfie_mini_visivel('nao-e-uuid/x.mini.jpg') or public.selfie_mini_visivel('') then raise exception 'FALHA: nome estranho'; end if;
  raise notice 'OK permissões da função';
end $$;
rollback;
\echo 'testes/android-fotos-mapas.sql: TODOS OK'
