-- 57 · Taxa de deslocamento de R$ 15,00 quando o serviço é cancelado com o motoboy já no local ou com a carga retirada
--  • vale se: o motoboy marcou "Cheguei" na retirada, já retirou a carga, ou a posição dele está a até 300 m do ponto de retirada
--  • a taxa fica registrada no serviço (taxa_desloc) e os dois lados são avisados (quem enviou paga ao motoboy)
--  • os créditos de quem enviou e de quem pegou são descontados automaticamente (se ainda não tinham sido), exceto isentos
alter table public.servicos add column if not exists taxa_desloc numeric(10,2) not null default 0;

create or replace function public._taxa_desloc_valor() returns numeric language sql stable security definer set search_path to 'public' as $$
  select coalesce((select nullif(valor->>'taxa_desloc','')::numeric from public.config_sistema where chave = 'creditos'), 15);
$$;
revoke all on function public._taxa_desloc_valor() from public, anon, authenticated;

create or replace function public.servico_cancelar(p_id uuid, p_motivo text default null) returns text
language plpgsql security definer set search_path = public as $$
declare s public.servicos; m text := nullif(left(btrim(coalesce(p_motivo,'')), 300), '');
        perto boolean := false; taxa numeric := 0; c jsonb; ce numeric; cp numeric; la float8; lo float8; pl record; res text := 'ok';
begin
  select * into s from public.servicos where id = p_id for update;
  if s.id is null then raise exception 'Serviço não encontrado'; end if;
  if s.criado_por <> auth.uid() and not public.is_admin() then raise exception 'Só quem enviou o serviço (ou a administração) pode cancelar'; end if;
  if s.status not in ('aberto','aceito','em_andamento') then raise exception 'Este serviço já foi concluído ou cancelado'; end if;

  if s.pego_por is not null and s.status in ('aceito','em_andamento') then
    perto := (s.retirada->>'chegou_em') is not null or (s.retirada->>'feito_em') is not null;
    if not perto then
      la := nullif(s.retirada->>'la','')::float8; lo := nullif(s.retirada->>'lo','')::float8;
      select lat, lon, atualizado_em into pl from public.localizacoes where user_id = s.pego_por;
      if la is not null and lo is not null and pl.lat is not null and pl.atualizado_em > now() - interval '10 minutes'
         and public._dist_km(pl.lat, pl.lon, la, lo) <= 0.3 then perto := true; end if;
    end if;
  end if;

  update public.servicos set status='cancelado', cancelado_por=auth.uid(), cancelado_motivo=m, cancelado_em=now(), atualizado_em=now() where id = p_id;
  update public.candidaturas set status='recusada' where servico_id = p_id and status = 'ativa';

  if perto then
    taxa := public._taxa_desloc_valor();
    update public.servicos set taxa_desloc = taxa where id = p_id;
    c := public._cred_cfg(); ce := (c->>'creditos_envia')::numeric; cp := (c->>'creditos_pega')::numeric;
    if coalesce((c->>'cobrar')::boolean,false) then
      if ce > 0 and not public._isento(s.criado_por)
         and not exists (select 1 from public.creditos_mov x where x.servico_id = p_id and x.user_id = s.criado_por and x.tipo = 'debito') then
        insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (s.criado_por, 'debito', -ce, p_id, 'Cancelado com o motoboy no local');
      end if;
      if cp > 0 and not public._isento(s.pego_por)
         and not exists (select 1 from public.creditos_mov x where x.servico_id = p_id and x.user_id = s.pego_por and x.tipo = 'debito') then
        insert into public.creditos_mov (user_id, tipo, creditos, servico_id, obs) values (s.pego_por, 'debito', -cp, p_id, 'Cancelado com o motoboy no local');
      end if;
    end if;
    insert into public.mensagens (servico_id, autor, texto) values (p_id, auth.uid(), 'Serviço cancelado com o motoboy no local ou com a carga retirada: taxa de deslocamento de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a pagar ao motoboy.');
    perform public._aviso(s.pego_por, 'cancelado', '💰 Taxa de deslocamento · serviço #'||s.numero, 'O serviço foi cancelado com você no local. Taxa de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a receber de quem enviou.', p_id);
    perform public._aviso(s.criado_por, 'cancelado', '💰 Taxa de deslocamento · serviço #'||s.numero, 'Cancelado com o motoboy no local ou com a carga retirada: taxa de R$ '||replace(to_char(taxa,'FM999990.00'),'.',',')||' a pagar ao motoboy.', p_id);
    res := 'taxa';
  end if;
  return res;
end $$;
revoke all on function public.servico_cancelar(uuid, text) from public, anon;
grant execute on function public.servico_cancelar(uuid, text) to authenticated;
