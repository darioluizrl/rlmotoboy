-- 71 — Quem envia tem que pagar no mesmo dia, até 23:59, senão fica bloqueado
--
-- O bloqueio é CALCULADO, não carimbado: não existe robô virando chavinha às 23:59.
-- Na hora de soltar serviço o sistema confere se sobrou serviço concluído sem o motoboy
-- ter confirmado o recebimento depois do prazo. Assim o bloqueio nunca esquece de cair
-- nem de sair, e some no segundo em que o motoboy confirma.
--
-- Sai do bloqueio de duas maneiras, só:
--   1) o motoboy confirmar que recebeu (servico_recebi, que grava recebido_em);
--   2) um admin liberar aquele serviço (pag_liberar).
-- A empresa marcar "paguei" (pago_em) NÃO desbloqueia por si só — é de propósito.

alter table public.servicos add column if not exists pag_liberado_em timestamptz;
alter table public.servicos add column if not exists pag_liberado_por uuid;

-- Prazo: 23:59:59 do dia da entrega, horário de Brasília. Sem folga e sem rolar para o dia
-- seguinte: serviço imediato ou agendado para o mesmo dia, cedo ou tarde, o que vale é o dia
-- em que a entrega foi concluída. Serviço agendado para outro dia conta pelo dia que rodou.
create or replace function public._pag_prazo(p_ts timestamptz)
 returns timestamptz language sql immutable set search_path to 'public'
as $function$
  select case when p_ts is null then null
         else (((p_ts at time zone 'America/Sao_Paulo')::date + time '23:59:59') at time zone 'America/Sao_Paulo') end
$function$;
revoke all on function public._pag_prazo(timestamptz) from public, anon, authenticated;

-- Serviços de uma empresa que passaram do prazo e ainda não foram confirmados
create or replace function public._pag_vencidos(p_user uuid)
 returns setof public.servicos language sql stable set search_path to 'public'
as $function$
  select s.* from public.servicos s
  where s.criado_por = p_user
    and s.status = 'concluido'
    and s.excluido_em is null
    and s.recebido_em is null
    and s.pag_liberado_em is null
    and s.concluido_em is not null
    and now() > public._pag_prazo(s.concluido_em)
$function$;
revoke all on function public._pag_vencidos(uuid) from public, anon, authenticated;

-- A trava, na hora de soltar
create or replace function public._pag_antes_soltar()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare n int; v numeric; q text;
begin
  select count(*), coalesce(sum(s.valor + coalesce(s.espera_valor,0)),0), string_agg('#'||s.numero, ', ' order by s.numero)
    into n, v, q
  from public._pag_vencidos(new.criado_por) s;
  if coalesce(n,0) > 0 then
    raise exception 'Bloqueado para soltar serviço: % serviço(s) sem o motoboy confirmar o recebimento depois do prazo (23:59 do dia da entrega) — %. Total R$ %. Pague e peça ao motoboy para confirmar no app, ou fale com a administração.',
      n, q, replace(to_char(v,'FM9999990.00'),'.',',');
  end if;
  return new;
end $function$;

drop trigger if exists pag_antes_soltar on public.servicos;
create trigger pag_antes_soltar before insert on public.servicos
  for each row execute function public._pag_antes_soltar();

-- O que a empresa vê: o que está vencido (bloqueia) e o que vence hoje (ainda dá tempo)
create or replace function public.meu_bloqueio_pagamento()
 returns jsonb language sql stable security definer set search_path to 'public'
as $function$
  with venc as (select * from public._pag_vencidos(auth.uid())),
  aberto as (
    select s.* from public.servicos s
    where s.criado_por = auth.uid() and s.status = 'concluido' and s.excluido_em is null
      and s.recebido_em is null and s.pag_liberado_em is null and s.concluido_em is not null
      and now() <= public._pag_prazo(s.concluido_em))
  select jsonb_build_object(
    'bloqueado', (select count(*) from venc) > 0,
    'quantos', (select count(*) from venc),
    'total', (select coalesce(sum(valor + coalesce(espera_valor,0)),0) from venc),
    'vencidos', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,
                   'valor',valor + coalesce(espera_valor,0),'concluido_em',concluido_em,
                   'prazo',public._pag_prazo(concluido_em),'pago_em',pago_em) order by numero),'[]'::jsonb) from venc),
    'a_vencer', (select coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,
                   'valor',valor + coalesce(espera_valor,0),'concluido_em',concluido_em,
                   'prazo',public._pag_prazo(concluido_em),'pago_em',pago_em) order by numero),'[]'::jsonb) from aberto))
$function$;
revoke all on function public.meu_bloqueio_pagamento() from public, anon;
grant execute on function public.meu_bloqueio_pagamento() to authenticated, service_role;

-- Admin liberando um serviço travado
create or replace function public.pag_liberar(p_id uuid, p_motivo text default null)
 returns text language plpgsql security definer set search_path to 'public'
as $function$
declare s public.servicos;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  select * into s from public.servicos where id = p_id for update;
  if s.id is null then raise exception 'Serviço não encontrado'; end if;
  if s.pag_liberado_em is not null then return 'ok'; end if;
  update public.servicos set pag_liberado_em = now(), pag_liberado_por = auth.uid(), atualizado_em = now() where id = p_id;
  insert into public.mensagens (servico_id, autor, texto)
  values (p_id, auth.uid(), '🔓 A administração liberou o bloqueio deste serviço'||coalesce(' — '||nullif(trim(p_motivo),''),'')||'.');
  perform public._aviso(s.criado_por, 'pagamento', '🔓 Bloqueio liberado · serviço #'||s.numero,
                        'A administração liberou você para soltar serviço. O pagamento ao motoboy continua pendente.', s.id);
  return 'ok';
end $function$;
revoke all on function public.pag_liberar(uuid, text) from public, anon;
grant execute on function public.pag_liberar(uuid, text) to authenticated, service_role;

-- Quem está bloqueado agora, para a tela do admin
create or replace function public.adm_bloqueios_pagamento()
 returns table(user_id uuid, quem text, telefone text, quantos bigint, total numeric,
               mais_antigo timestamptz, numeros text, ids uuid[])
 language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  return query
    select s.criado_por,
           coalesce(nullif(pe.marca_nome,''), pe.nome), pe.telefone,
           count(*), coalesce(sum(s.valor + coalesce(s.espera_valor,0)),0),
           min(s.concluido_em), string_agg('#'||s.numero, ', ' order by s.numero), array_agg(s.id order by s.numero)
    from public.servicos s
    left join public.perfis pe on pe.user_id = s.criado_por
    where s.status = 'concluido' and s.excluido_em is null and s.recebido_em is null
      and s.pag_liberado_em is null and s.concluido_em is not null
      and now() > public._pag_prazo(s.concluido_em)
    group by s.criado_por, coalesce(nullif(pe.marca_nome,''), pe.nome), pe.telefone
    order by min(s.concluido_em);
end $function$;
revoke all on function public.adm_bloqueios_pagamento() from public, anon;
grant execute on function public.adm_bloqueios_pagamento() to authenticated, service_role;

-- O aviso de "entregue" passa a lembrar o prazo, para o bloqueio não pegar ninguém de surpresa
create or replace function public.tg_aviso_servico()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare quem text;
begin
  if new.status is distinct from old.status then
    if new.status = 'aceito' then perform public._aviso(new.pego_por, 'escolhido', '✅ O serviço #'||new.numero||' é seu!', 'Quem enviou escolheu você. Abra para ver os detalhes.', new.id);
    elsif new.status = 'em_andamento' then perform public._aviso(new.criado_por, 'andamento', '🛵 Serviço #'||new.numero||' em andamento', 'O motoboy saiu para a entrega.', new.id);
    elsif new.status = 'concluido' then perform public._aviso(new.criado_por, 'concluido', '📦 Serviço #'||new.numero||' entregue',
      'Pague hoje até 23:59 e peça ao motoboy para confirmar. Sem a confirmação dele depois do prazo, você fica bloqueado para soltar serviço.', new.id);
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
end $function$;
