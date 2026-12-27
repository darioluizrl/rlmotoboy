-- 88-front-consultas.sql — escala 10 mil (G12): avisos_novos passa a devolver também "cm", o carimbo do último
-- comunicado aprovado que vale para o usuário. O app novo só chama comunicados_abertos quando esse carimbo muda
-- (e no máximo a cada 5 min como segurança), em vez de a cada 20 s em cada tela.
--
-- Compatível com o app antigo que já está nos celulares: a resposta continua um jsonb com "ult" e "itens"
-- exatamente como antes; só ganha a chave "cm" (o app antigo ignora). Mesma assinatura avisos_novos(bigint)
-- (create or replace: as permissões ficam as mesmas — authenticated e service_role executam, anon não).
-- comunicados_abertos() não muda (o app novo só chama menos).
--
-- "cm" = milissegundos (época) do decidido_em mais recente entre os comunicados aprovados que valem para mim
-- (public._alvo), ou 0 se não há nenhum. Só comunicado_decidir aprova, e ele grava decidido_em = now(), então uma
-- aprovação nova para mim sempre muda o carimbo — mesmo que o comunicado aprovado tenha id menor que outro já aprovado.
-- Reaplicável (rodar 2× não dá erro).

-- índice pequeno (só aprovados) para achar o aprovado mais recente sem varrer a tabela: a busca vai do mais novo
-- para o mais velho e para no primeiro que vale para mim (o "todos" já é o primeiro).
create index if not exists comunicados_aprovados_dec_idx on public.comunicados (decidido_em desc) where status = 'aprovado';
-- fiscal1: índice por destino (e destinatário) para o carimbo não varrer as mensagens diretas dos OUTROS usuários
-- (com 5.000 mensagens diretas aprovadas para outros, a busca "até achar uma minha" custava ~19 ms por chamada no espelho)
create index if not exists comunicados_aprovados_dest_idx on public.comunicados (destino, destino_user, decidido_em desc) where status = 'aprovado';

create or replace function public.avisos_novos(p_depois bigint default 0)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare uid uuid := auth.uid(); u bigint; cm bigint;
begin
  if uid is null then return jsonb_build_object('ult', 0, 'itens', '[]'::jsonb); end if;
  -- = o decidido_em mais recente entre os aprovados em que public._alvo(c, uid) é verdadeiro, sem varrer os dos outros:
  --   'todos' sempre; 'usuario' só o meu; 'envia'/'recebe' conforme o meu perfil (a mesma conta do _alvo)
  select coalesce((extract(epoch from greatest(
      (select max(c.decidido_em) from public.comunicados c where c.status = 'aprovado' and c.destino = 'todos'),
      (select max(c.decidido_em) from public.comunicados c where c.status = 'aprovado' and c.destino = 'usuario' and c.destino_user = uid),
      (select max(c.decidido_em) from public.comunicados c where c.status = 'aprovado' and c.destino = 'envia'
         and exists (select 1 from public.perfis p where p.user_id = uid and coalesce(p.envia, p.tipo = 'contratante'))),
      (select max(c.decidido_em) from public.comunicados c where c.status = 'aprovado' and c.destino = 'recebe'
         and exists (select 1 from public.perfis p where p.user_id = uid and coalesce(p.recebe, p.tipo = 'prestador')))
    )) * 1000)::bigint, 0) into cm;
  if coalesce(p_depois,0) < 0 then
    select coalesce(max(id),0) into u from public.avisos where user_id = uid;
    return jsonb_build_object('ult', u, 'itens', '[]'::jsonb, 'cm', cm);
  end if;
  return (select jsonb_build_object('ult', coalesce(max(x.id), p_depois),
            'itens', coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'tipo', x.tipo, 'titulo', x.titulo, 'texto', x.texto, 'servico', x.servico_id) order by x.id), '[]'::jsonb),
            'cm', cm)
          from (select * from public.avisos where user_id = uid and id > p_depois order by id limit 20) x);
end $function$;

-- permissões iguais às de antes (create or replace mantém; repetido aqui para o caso de banco novo)
revoke all on function public.avisos_novos(bigint) from public, anon;
grant execute on function public.avisos_novos(bigint) to authenticated, service_role;
