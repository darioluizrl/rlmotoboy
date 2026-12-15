-- Corrige aviso de performance "auth_rls_initplan": a policy de servicos_salvos
-- reavaliava auth.uid() linha a linha. Envolvendo em (select auth.uid()),
-- o Postgres calcula uma vez só por consulta em vez de uma vez por linha.
-- https://supabase.com/docs/guides/database/database-linter?lint=0003_auth_rls_initplan

drop policy if exists servicos_salvos_dono on public.servicos_salvos;
create policy servicos_salvos_dono on public.servicos_salvos for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
