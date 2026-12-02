-- 52: cancelar serviço em qualquer fase antes de concluir (quem enviou ou a equipe) e desistir antes de iniciar (quem pegou)
alter table public.servicos add column if not exists cancelado_por uuid, add column if not exists cancelado_motivo text, add column if not exists cancelado_em timestamptz;

drop function if exists public.servico_cancelar(uuid);
create or replace function public.servico_cancelar(p_id uuid, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare s public.servicos; m text := nullif(left(btrim(coalesce(p_motivo,'')), 300), '');
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null then raise exception 'Serviço não encontrado'; end if;
  if s.criado_por <> auth.uid() and not public.is_admin() then raise exception 'Só quem enviou o serviço (ou a administração) pode cancelar'; end if;
  if s.status not in ('aberto','aceito','em_andamento') then raise exception 'Este serviço já foi concluído ou cancelado'; end if;
  update public.servicos set status='cancelado', cancelado_por=auth.uid(), cancelado_motivo=m, cancelado_em=now(), atualizado_em=now() where id = p_id;
  update public.candidaturas set status='recusada' where servico_id = p_id and status = 'ativa';
  return 'ok';
end $$;
revoke all on function public.servico_cancelar(uuid, text) from public, anon;
grant execute on function public.servico_cancelar(uuid, text) to authenticated;

create or replace function public.servico_desistir_aceito(p_id uuid, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare s public.servicos; m text := nullif(left(btrim(coalesce(p_motivo,'')), 300), '');
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null or s.pego_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status = 'em_andamento' then raise exception 'O serviço já foi iniciado. Fale com quem enviou pelo chat ou com a administração para cancelar.'; end if;
  if s.status <> 'aceito' then raise exception 'Este serviço não está mais com você'; end if;
  update public.candidaturas set status='desistiu' where servico_id = p_id and prestador_id = auth.uid() and status = 'escolhida';
  update public.servicos set status='aberto', pego_por=null, atualizado_em=now() where id = p_id;
  insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), 'Desisti deste serviço.'||coalesce(' Motivo: '||m,''));
  perform public._aviso(s.criado_por, 'desistencia', '⚠️ '||public._nome_de(auth.uid())||' desistiu do serviço #'||s.numero, coalesce(m,'O serviço voltou para a lista e outros motoboys podem se candidatar.'), s.id);
  return 'ok';
end $$;
revoke all on function public.servico_desistir_aceito(uuid, text) from public, anon;
grant execute on function public.servico_desistir_aceito(uuid, text) to authenticated;

-- aviso de cancelamento: para quem pegou e (se foi a equipe) para quem enviou, com o motivo
create or replace function public.tg_aviso_servico() returns trigger language plpgsql security definer set search_path = public as $$
declare quem text;
begin
  if new.status is distinct from old.status then
    if new.status = 'aceito' then perform public._aviso(new.pego_por, 'escolhido', '✅ O serviço #'||new.numero||' é seu!', 'Quem enviou escolheu você. Abra para ver os detalhes.', new.id);
    elsif new.status = 'em_andamento' then perform public._aviso(new.criado_por, 'andamento', '🛵 Serviço #'||new.numero||' em andamento', 'O motoboy saiu para a entrega.', new.id);
    elsif new.status = 'concluido' then perform public._aviso(new.criado_por, 'concluido', '📦 Serviço #'||new.numero||' entregue', 'A entrega foi concluída.', new.id);
    elsif new.status = 'cancelado' then
      quem := case when new.cancelado_por is not null and new.cancelado_por <> new.criado_por then 'A administração cancelou este serviço.' else 'Quem enviou cancelou este serviço.' end;
      if old.pego_por is not null then perform public._aviso(old.pego_por, 'cancelado', '⚠️ Serviço #'||new.numero||' cancelado', quem||coalesce(' Motivo: '||new.cancelado_motivo,''), new.id); end if;
      if new.cancelado_por is not null and new.cancelado_por <> new.criado_por then perform public._aviso(new.criado_por, 'cancelado', '⚠️ Serviço #'||new.numero||' cancelado', quem||coalesce(' Motivo: '||new.cancelado_motivo,''), new.id); end if;
    end if;
  end if;
  if new.pago_em is not null and old.pago_em is null then
    perform public._aviso(new.pego_por, 'pagamento', '💰 Pagamento informado · serviço #'||new.numero, 'Confira e toque em "Recebi o pagamento".', new.id);
  end if;
  return new;
end $$;
