-- 51: avisos (notificações) para mensagens e eventos do serviço
-- Quem recebe: chat do serviço (a outra parte), suporte (usuário <-> equipe), candidato novo (quem enviou),
-- escolhido / cancelado / pagamento informado (quem pega), em andamento / entregue (quem enviou).
create table if not exists public.avisos (
  id bigserial primary key,
  user_id uuid not null,
  tipo text not null,
  titulo text not null,
  texto text,
  servico_id uuid,
  criado_em timestamptz not null default now()
);
create index if not exists avisos_user_id_idx on public.avisos (user_id, id);
alter table public.avisos enable row level security;   -- sem policy: só pelas funções abaixo

create or replace function public._nome_de(p_uid uuid) returns text language sql stable security definer set search_path = public as $$
  select coalesce((select coalesce(nullif(pe.marca_nome,''), pe.nome) from public.perfis pe where pe.user_id = p_uid),
                  (select coalesce(nullif(m.nome,''), split_part(m.email,'@',1)) from public.membros m where m.user_id = p_uid),
                  'Alguém') $$;

create or replace function public._aviso(p_user uuid, p_tipo text, p_titulo text, p_texto text, p_serv uuid) returns void
language sql security definer set search_path = public as $$
  insert into public.avisos (user_id, tipo, titulo, texto, servico_id)
  select p_user, p_tipo, p_titulo, left(coalesce(p_texto,''), 200), p_serv where p_user is not null $$;

create or replace function public.tg_aviso_chat() returns trigger language plpgsql security definer set search_path = public as $$
declare s public.servicos; nome text;
begin
  select * into s from public.servicos where id = new.servico_id; if s.id is null then return new; end if;
  nome := public._nome_de(new.autor);
  if new.autor = s.criado_por then perform public._aviso(s.pego_por, 'chat', '💬 '||nome||' · serviço #'||s.numero, new.texto, s.id);
  elsif new.autor = s.pego_por then perform public._aviso(s.criado_por, 'chat', '💬 '||nome||' · serviço #'||s.numero, new.texto, s.id);
  else perform public._aviso(s.criado_por, 'chat', '💬 '||nome||' · serviço #'||s.numero, new.texto, s.id);
       perform public._aviso(s.pego_por, 'chat', '💬 '||nome||' · serviço #'||s.numero, new.texto, s.id); end if;
  return new;
end $$;
drop trigger if exists tg_aviso_chat on public.mensagens;
create trigger tg_aviso_chat after insert on public.mensagens for each row execute function public.tg_aviso_chat();

create or replace function public.tg_aviso_suporte() returns trigger language plpgsql security definer set search_path = public as $$
declare a record;
begin
  if new.de_admin then perform public._aviso(new.user_id, 'suporte', '💬 Suporte Soltou, Pegou', new.texto, null);
  else
    for a in select user_id from public.membros where ativo and removido_em is null and papel in ('dono','admin') and user_id <> new.autor loop
      perform public._aviso(a.user_id, 'suporte', '💬 Suporte · '||public._nome_de(new.user_id), new.texto, null);
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists tg_aviso_suporte on public.suporte_msgs;
create trigger tg_aviso_suporte after insert on public.suporte_msgs for each row execute function public.tg_aviso_suporte();

create or replace function public.tg_aviso_candidatura() returns trigger language plpgsql security definer set search_path = public as $$
declare s public.servicos;
begin
  if new.status <> 'ativa' then return new; end if;
  select * into s from public.servicos where id = new.servico_id;
  if s.id is not null then perform public._aviso(s.criado_por, 'candidato', '🙋 '||public._nome_de(new.prestador_id)||' quer fazer o serviço', 'Serviço #'||s.numero||' · toque para escolher quem vai.', s.id); end if;
  return new;
end $$;
drop trigger if exists tg_aviso_candidatura on public.candidaturas;
create trigger tg_aviso_candidatura after insert on public.candidaturas for each row execute function public.tg_aviso_candidatura();

create or replace function public.tg_aviso_servico() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    if new.status = 'aceito' then perform public._aviso(new.pego_por, 'escolhido', '✅ O serviço #'||new.numero||' é seu!', 'Quem enviou escolheu você. Abra para ver os detalhes.', new.id);
    elsif new.status = 'em_andamento' then perform public._aviso(new.criado_por, 'andamento', '🛵 Serviço #'||new.numero||' em andamento', 'O motoboy saiu para a entrega.', new.id);
    elsif new.status = 'concluido' then perform public._aviso(new.criado_por, 'concluido', '📦 Serviço #'||new.numero||' entregue', 'A entrega foi concluída.', new.id);
    elsif new.status = 'cancelado' and old.pego_por is not null then perform public._aviso(old.pego_por, 'cancelado', '⚠️ Serviço #'||new.numero||' cancelado', 'Quem enviou cancelou este serviço.', new.id);
    end if;
  end if;
  if new.pago_em is not null and old.pago_em is null then
    perform public._aviso(new.pego_por, 'pagamento', '💰 Pagamento informado · serviço #'||new.numero, 'Confira e toque em "Recebi o pagamento".', new.id);
  end if;
  return new;
end $$;
drop trigger if exists tg_aviso_servico on public.servicos;
create trigger tg_aviso_servico after update on public.servicos for each row execute function public.tg_aviso_servico();

-- leitura (app aberto): p_depois < 0 só devolve o último id (marca de partida)
create or replace function public.avisos_novos(p_depois bigint default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); u bigint;
begin
  if uid is null then return jsonb_build_object('ult', 0, 'itens', '[]'::jsonb); end if;
  if coalesce(p_depois,0) < 0 then
    select coalesce(max(id),0) into u from public.avisos where user_id = uid;
    return jsonb_build_object('ult', u, 'itens', '[]'::jsonb);
  end if;
  return (select jsonb_build_object('ult', coalesce(max(x.id), p_depois),
            'itens', coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'tipo', x.tipo, 'titulo', x.titulo, 'texto', x.texto, 'servico', x.servico_id) order by x.id), '[]'::jsonb))
          from (select * from public.avisos where user_id = uid and id > p_depois order by id limit 20) x);
end $$;
revoke all on function public.avisos_novos(bigint) from public, anon;
grant execute on function public.avisos_novos(bigint) to authenticated;

-- leitura pelo serviço do Android (token de disponibilidade, sem login)
create or replace function public.avisos_ping(p_token text, p_depois bigint default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid; u bigint;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then return jsonb_build_object('ok', false); end if;
  select user_id into uid from public.disp_tokens where token_hash = encode(sha256(convert_to(p_token,'UTF8')),'hex') and criado_em > now() - interval '7 days';
  if uid is null then return jsonb_build_object('ok', false); end if;
  if coalesce(p_depois,0) < 0 then
    select coalesce(max(id),0) into u from public.avisos where user_id = uid;
    return jsonb_build_object('ok', true, 'ult', u, 'itens', '[]'::jsonb);
  end if;
  return (select jsonb_build_object('ok', true, 'ult', coalesce(max(x.id), p_depois),
            'itens', coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'tipo', x.tipo, 'titulo', x.titulo, 'texto', x.texto) order by x.id), '[]'::jsonb))
          from (select * from public.avisos where user_id = uid and id > p_depois order by id limit 20) x);
end $$;
grant execute on function public.avisos_ping(text, bigint) to anon, authenticated;
