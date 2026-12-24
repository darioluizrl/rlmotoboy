-- 87-infra.sql — painel de limites do plano grátis (só leitura, só o dono)
-- Reaplicável. Não muda nenhuma regra nem dado: só cria uma função que LÊ tamanhos e contagens.
-- Para que serve: o plano grátis da Supabase trava em 500 MB de banco, 1 GB de arquivos,
-- 60 conexões diretas e 200 conexões de tempo real. Hoje não há onde o Dário veja isso
-- sem abrir o painel da Supabase. Uso no SQL Editor ou pelo app:  select public.infra_uso();
-- Não mostra nenhum dado pessoal: só nomes de tabelas, contagens e tamanhos.

create or replace function public.infra_uso()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare r jsonb;
begin
  if not public.is_dono() then raise exception 'Apenas o dono'; end if;
  select jsonb_build_object(
    'medido_em', now(),
    'banco_mb', round(pg_database_size(current_database()) / 1048576.0, 1),
    'banco_limite_mb', 500,
    'maiores_tabelas', (select coalesce(jsonb_agg(t order by t->>'mb' desc), '[]'::jsonb) from (
        select jsonb_build_object('tabela', n.nspname || '.' || c.relname,
                                  'mb', round(pg_total_relation_size(c.oid) / 1048576.0, 2),
                                  'indices_mb', round(pg_indexes_size(c.oid) / 1048576.0, 2),
                                  'linhas', greatest(c.reltuples, 0)::bigint) t
        from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where c.relkind = 'r' and n.nspname in ('public', 'auth', 'storage')
        order by pg_total_relation_size(c.oid) desc limit 8) x),
    'arquivos', (select coalesce(jsonb_agg(jsonb_build_object('pasta', bucket_id, 'arquivos', n, 'mb', mb) order by mb desc), '[]'::jsonb) from (
        select bucket_id, count(*) n, round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0, 1) mb
        from storage.objects group by bucket_id) b),
    'arquivos_total_mb', (select round(coalesce(sum((metadata->>'size')::bigint), 0) / 1048576.0, 1) from storage.objects),
    'arquivos_limite_mb', 1024,
    'conexoes', (select count(*) from pg_stat_activity),
    'conexoes_limite', current_setting('max_connections')::int,
    'fretes_ultimos_30_dias', (select count(*) from public.servicos where criado_em > now() - interval '30 days'),
    'usuarios_entraram_30_dias', (select count(*) from auth.users where last_sign_in_at > now() - interval '30 days')
  ) into r;
  return r;
end $function$;

revoke all on function public.infra_uso() from public, anon;
grant execute on function public.infra_uso() to authenticated;
