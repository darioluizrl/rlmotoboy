-- testes/infra.sql — roda no ESPELHO depois da 87 (termina com erro se algo falhar)
-- psql -h /tmp -p 5433 -U postgres -d espelho_infra -v ON_ERROR_STOP=1 -f sistema-controle/supabase/testes/infra.sql
\set ON_ERROR_STOP 1
begin;
-- usuários inventados
insert into auth.users (id, email, created_at, updated_at, last_sign_in_at) values
  ('00000000-0000-0000-0000-0000000000d1', 'dono.teste@teste.invalid', now(), now(), now()),
  ('00000000-0000-0000-0000-0000000000a1', 'adm.teste@teste.invalid', now(), now(), now()),
  ('00000000-0000-0000-0000-0000000000b1', 'moto.teste@teste.invalid', now(), now(), now());
insert into public.membros (user_id, email, papel, ativo) values
  ('00000000-0000-0000-0000-0000000000d1', 'dono.teste@teste.invalid', 'dono', true),
  ('00000000-0000-0000-0000-0000000000a1', 'adm.teste@teste.invalid', 'admin', true),
  ('00000000-0000-0000-0000-0000000000b1', 'moto.teste@teste.invalid', 'prestador', true);

do $$
declare r jsonb; ok boolean;
begin
  -- 1) anon não pode chamar
  if has_function_privilege('anon', 'public.infra_uso()', 'execute') then raise exception 'FALHA: anon executa infra_uso'; end if;
  if not has_function_privilege('authenticated', 'public.infra_uso()', 'execute') then raise exception 'FALHA: authenticated sem execute'; end if;

  -- 2) dono recebe os números
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d1', true);
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}', true);
  r := public.infra_uso();
  if (r->>'banco_mb')::numeric <= 0 then raise exception 'FALHA: banco_mb %', r->>'banco_mb'; end if;
  if (r->>'banco_limite_mb')::int <> 500 or (r->>'arquivos_limite_mb')::int <> 1024 then raise exception 'FALHA: limites'; end if;
  if jsonb_array_length(r->'maiores_tabelas') < 1 then raise exception 'FALHA: maiores_tabelas vazio'; end if;
  if (r->>'conexoes_limite')::int < 1 then raise exception 'FALHA: conexoes_limite'; end if;
  if r::text ~* 'teste\.invalid' then raise exception 'FALHA: infra_uso mostra e-mail'; end if;
  raise notice 'OK dono: %', left(r::text, 160);

  -- 3) admin (não dono) e motoboy são barrados
  foreach ok in array array[true, false] loop
    perform set_config('request.jwt.claim.sub', case when ok then '00000000-0000-0000-0000-0000000000a1' else '00000000-0000-0000-0000-0000000000b1' end, true);
    perform set_config('request.jwt.claims', json_build_object('sub', current_setting('request.jwt.claim.sub'), 'role', 'authenticated')::text, true);
    begin
      r := public.infra_uso();
      raise exception 'FALHA: % chamou infra_uso', case when ok then 'admin' else 'motoboy' end;
    exception when raise_exception then
      if sqlerrm like 'FALHA%' then raise; end if;
    end;
  end loop;
  raise notice 'OK: admin e motoboy barrados';
end $$;
rollback;
\echo 'testes/infra.sql: TODOS OK'
