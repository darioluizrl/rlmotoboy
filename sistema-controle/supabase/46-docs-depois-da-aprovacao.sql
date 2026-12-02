-- Cadastro aprovado pelo admin já usa o sistema; documentos e dados que faltam podem ser enviados depois.
create or replace function public.cadastro_docs_ok() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.perfis where user_id = auth.uid() and status in ('pendente','recusado','aprovado'));
$$;
revoke all on function public.cadastro_docs_ok() from public, anon;
grant execute on function public.cadastro_docs_ok() to authenticated;

drop policy if exists documentos_inserir on public.documentos;
create policy documentos_inserir on public.documentos for insert to authenticated
  with check (user_id = (select auth.uid()) and caminho like ((select auth.uid())::text || '/%') and (select public.cadastro_docs_ok()));
drop policy if exists documentos_apagar on public.documentos;
create policy documentos_apagar on public.documentos for delete to authenticated
  using ((user_id = (select auth.uid()) and (select public.cadastro_docs_ok())) or (select public.is_admin()));

drop policy if exists docs_storage_enviar on storage.objects;
create policy docs_storage_enviar on storage.objects for insert to authenticated
  with check (bucket_id = 'documentos' and (storage.foldername(name))[1] = (auth.uid())::text and public.cadastro_docs_ok());
drop policy if exists docs_storage_apagar on storage.objects;
create policy docs_storage_apagar on storage.objects for delete to authenticated
  using (bucket_id = 'documentos' and (((storage.foldername(name))[1] = (auth.uid())::text and public.cadastro_docs_ok()) or public.is_admin()));

-- completa só o que está vazio (não muda status nem sobrescreve o que o admin conferiu)
create or replace function public.completar_cadastro(p_dados jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
declare p public.perfis; d jsonb := coalesce(p_dados,'{}'::jsonb); pl text; cn date;
begin
  select * into p from public.perfis where user_id = auth.uid() for update;
  if p.user_id is null then raise exception 'Cadastro não encontrado'; end if;
  if p.status not in ('aprovado','pendente') then raise exception 'Cadastro indisponível'; end if;
  if nullif(d->>'veiculo','') is not null and d->>'veiculo' not in ('moto','carro','utilitario','caminhao') then raise exception 'Veículo inválido'; end if;
  pl := upper(regexp_replace(coalesce(d->>'placa',''),'[^A-Za-z0-9]','','g'));
  if pl <> '' and length(pl) <> 7 then raise exception 'Placa inválida'; end if;
  cn := nullif(d->>'cnh_validade','')::date;
  update public.perfis set
    cidade = coalesce(nullif(trim(cidade),''), nullif(trim(d->>'cidade'),'')),
    veiculo = case when recebe then coalesce(nullif(veiculo,''), nullif(d->>'veiculo','')) else veiculo end,
    placa = case when recebe then coalesce(nullif(placa,''), nullif(pl,'')) else placa end,
    modelo = case when recebe then coalesce(nullif(trim(modelo),''), nullif(trim(d->>'modelo'),'')) else modelo end,
    cnh_validade = case when recebe then coalesce(cnh_validade, cn) else cnh_validade end,
    atualizado_em = now()
  where user_id = p.user_id;
end $$;
revoke all on function public.completar_cadastro(jsonb) from public, anon;
grant execute on function public.completar_cadastro(jsonb) to authenticated;
