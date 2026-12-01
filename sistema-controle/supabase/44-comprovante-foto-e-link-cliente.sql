-- 44 · Comprovante de entrega com FOTO + link de rastreio por CLIENTE
-- 1) Foto da entrega (bucket privado "entregas"), guardada no ponto da parada.
-- 2) Link por parada: o cliente final vê SÓ a entrega dele (sem os endereços das outras),
--    com previsão, posição do motoboy enquanto ela não foi feita e a foto do comprovante.

-- segredo do servidor usado para derivar o código de cada parada (ninguém lê pela API)
create table if not exists public.segredos (chave text primary key, valor text not null);
alter table public.segredos enable row level security;
revoke all on public.segredos from anon, authenticated;
insert into public.segredos (chave, valor)
values ('pepper_rastreio', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''))
on conflict (chave) do nothing;

create or replace function public._tok_ponto(p_ver text, p_ponto int)
returns text language sql stable security definer set search_path to 'public' as $$
  select left(encode(sha256(convert_to(p_ver || ':' || p_ponto || ':' || (select valor from public.segredos where chave = 'pepper_rastreio'), 'UTF8')), 'hex'), 32)
$$;

create or replace function public._ponto_de_tok(s public.servicos, p_tok text)
returns int language plpgsql stable security definer set search_path to 'public' as $$
declare k int;
begin
  if s.id is null or s.rastreio_ver is null then return null; end if;
  for k in 1 .. jsonb_array_length(s.paradas) loop
    if public._tok_ponto(s.rastreio_ver, k) = p_tok then return k; end if;
  end loop;
  return null;
end $$;

-- bucket privado das fotos de entrega
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('entregas', 'entregas', false, 8388608, array['image/jpeg','image/png','image/webp','image/heic'])
on conflict (id) do nothing;

drop policy if exists entrega_enviar on storage.objects;
create policy entrega_enviar on storage.objects for insert to authenticated
with check (bucket_id = 'entregas' and exists (
  select 1 from public.servicos s
  where s.id::text = (storage.foldername(objects.name))[1] and s.pego_por = auth.uid() and s.status = 'em_andamento'));

drop policy if exists entrega_ver on storage.objects;
create policy entrega_ver on storage.objects for select to authenticated
using (bucket_id = 'entregas' and (public.is_admin() or exists (
  select 1 from public.servicos s
  where s.id::text = (storage.foldername(objects.name))[1] and (s.criado_por = auth.uid() or s.pego_por = auth.uid()))));

-- registrar a entrega agora aceita a foto (continua aceitando sem, para versões antigas do app)
drop function if exists public.servico_entrega(uuid, integer, text, text);
create or replace function public.servico_entrega(p_id uuid, p_ponto integer, p_nome text, p_rg text, p_foto text default null)
returns text language plpgsql security definer set search_path to 'public' as $$
declare s public.servicos := public._srv_meu(p_id); n int := jsonb_array_length(s.paradas);
        nome text := btrim(coalesce(p_nome,'')); rg text := upper(regexp_replace(coalesce(p_rg,''), '[^0-9A-Za-z]', '', 'g'));
        p jsonb; g int; feitas int; ult boolean;
begin
  if s.status <> 'em_andamento' then raise exception 'Inicie o serviço primeiro'; end if;
  if s.retirada->>'feito_em' is null then raise exception 'Faça a retirada primeiro'; end if;
  if p_ponto < 1 or p_ponto > n then raise exception 'Entrega inválida'; end if;
  if s.paradas->(p_ponto-1)->>'feito_em' is not null then raise exception 'Esta entrega já foi registrada'; end if;
  if length(nome) < 2 or length(nome) > 80 then raise exception 'Digite o nome de quem recebeu'; end if;
  if length(rg) not between 5 and 14 then raise exception 'Digite o RG de quem recebeu'; end if;
  if p_foto is not null then
    if p_foto !~ ('^' || p_id::text || '/[A-Za-z0-9._-]{6,80}$') then raise exception 'Foto inválida'; end if;
    if not exists (select 1 from storage.objects where bucket_id = 'entregas' and name = p_foto) then raise exception 'A foto não chegou. Tire de novo'; end if;
  end if;
  g := coalesce((public._espera_cfg()->>'minutos_gratis')::int, 15);
  p := (s.paradas->(p_ponto-1)) || jsonb_build_object('chegou_em', coalesce(s.paradas->(p_ponto-1)->>'chegou_em', now()::text),
                                                     'feito_em', now(), 'nome', nome, 'rg', rg);
  if p_foto is not null then p := p || jsonb_build_object('foto', p_foto); else p := p || jsonb_build_object('sem_foto', true); end if;
  p := p || jsonb_build_object('espera_min', public._espera_ponto(p, g));
  update public.servicos set paradas = jsonb_set(s.paradas, array[(p_ponto-1)::text], p), atualizado_em = now() where id = p_id;
  select count(*) into feitas from public.servicos x, jsonb_array_elements(x.paradas) e where x.id = p_id and e->>'feito_em' is not null;
  ult := feitas >= n;
  perform public._srv_totais(p_id);
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), '✅ Entrega ' || p_ponto || ' feita. Recebido por: ' || nome || ' (RG final ' || right(rg,3) || ')' || case when p_foto is not null then ' · 📷 com foto' else '' end);
  if ult then
    update public.servicos set status = 'concluido', concluido_em = now(), atualizado_em = now() where id = p_id;
    update public.rastreios set status = 'finalizado', finalizado_em = now()
    where token_ver = (select rastreio_ver from public.servicos where id = p_id);
    insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), '🏁 Serviço concluído.');
  end if;
  return case when ult then 'concluido' else 'ok' end;
end $$;
revoke execute on function public.servico_entrega(uuid, integer, text, text, text) from public, anon;
grant execute on function public.servico_entrega(uuid, integer, text, text, text) to authenticated;

-- quem soltou o serviço (ou admin) pega o código de cada parada para mandar ao cliente
create or replace function public.servico_links_clientes(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare s public.servicos; r jsonb := '[]'::jsonb; i int;
begin
  select * into s from public.servicos where id = p_id;
  if s.id is null or (s.criado_por is distinct from auth.uid() and not coalesce(public.is_admin(), false)) then
    raise exception 'Serviço não encontrado';
  end if;
  if s.rastreio_ver is null then return jsonb_build_object('ver', null, 'links', '[]'::jsonb); end if;
  for i in 1 .. jsonb_array_length(s.paradas) loop
    r := r || jsonb_build_object('ponto', i, 'tok', public._tok_ponto(s.rastreio_ver, i),
                                 'e', s.paradas->(i-1)->>'e', 'feito_em', s.paradas->(i-1)->>'feito_em');
  end loop;
  return jsonb_build_object('ver', s.rastreio_ver, 'links', r);
end $$;
revoke execute on function public.servico_links_clientes(uuid) from public, anon;
grant execute on function public.servico_links_clientes(uuid) to authenticated;

-- página pública do cliente: só a parada dele (sem RG, sem as outras paradas)
create or replace function public.rastreio_cliente(p_ver text, p_tok text)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare s public.servicos; i int; n int; j int; antes int := 0; pt jsonb; rs public.rastreios; marca text; ent text; prev jsonb; feito boolean;
begin
  if coalesce(p_ver,'') !~ '^[a-f0-9]{32}$' or coalesce(p_tok,'') !~ '^[a-f0-9]{32}$' then return null; end if;
  select * into s from public.servicos where rastreio_ver = p_ver;
  if s.id is null then return null; end if;
  i := public._ponto_de_tok(s, p_tok);
  if i is null then return null; end if;
  n := jsonb_array_length(s.paradas);
  pt := s.paradas->(i-1);
  feito := pt->>'feito_em' is not null;
  for j in 1 .. i-1 loop if s.paradas->(j-1)->>'feito_em' is null then antes := antes + 1; end if; end loop;
  select * into rs from public.rastreios where token_ver = p_ver;
  select coalesce(nullif(marca_nome,''), nome) into marca from public.perfis where user_id = s.criado_por;
  select split_part(nome, ' ', 1) into ent from public.perfis where user_id = s.pego_por;
  prev := public._previsao(s)->'entregas'->(i-1);
  return jsonb_build_object(
    'marca', marca, 'numero', s.numero, 'veiculo', s.veiculo, 'ponto', i, 'total', n,
    'endereco', pt->>'e', 'la', pt->'la', 'lo', pt->'lo',
    'servico_status', s.status, 'retirada_feita', (s.retirada->>'feito_em') is not null,
    'chegou_em', pt->>'chegou_em', 'feito_em', pt->>'feito_em',
    'recebido_por', case when feito then split_part(coalesce(pt->>'nome',''), ' ', 1) end,
    'tem_foto', (pt->>'foto') is not null,
    'antes', antes, 'prev', prev->>'prev', 'entregador', ent,
    'lat', case when s.status = 'em_andamento' and not feito then rs.lat end,
    'lon', case when s.status = 'em_andamento' and not feito then rs.lon end,
    'atualizado_em', rs.atualizado_em, 'agora', now());
end $$;
revoke execute on function public.rastreio_cliente(text, text) from public;
grant execute on function public.rastreio_cliente(text, text) to anon, authenticated;

-- caminho da foto (só a função de borda, com a chave de serviço, chama isto)
create or replace function public.rastreio_cliente_foto(p_ver text, p_tok text)
returns text language plpgsql stable security definer set search_path to 'public' as $$
declare s public.servicos; i int;
begin
  if coalesce(p_ver,'') !~ '^[a-f0-9]{32}$' or coalesce(p_tok,'') !~ '^[a-f0-9]{32}$' then return null; end if;
  select * into s from public.servicos where rastreio_ver = p_ver;
  i := public._ponto_de_tok(s, p_tok);
  if i is null then return null; end if;
  return s.paradas->(i-1)->>'foto';
end $$;
revoke execute on function public.rastreio_cliente_foto(text, text) from public, anon, authenticated;
grant execute on function public.rastreio_cliente_foto(text, text) to service_role;

-- funções internas não ficam expostas pela API
revoke execute on function public._tok_ponto(text, int) from public, anon, authenticated;
revoke execute on function public._ponto_de_tok(public.servicos, text) from public, anon, authenticated;
