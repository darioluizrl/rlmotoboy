-- 90-tempo-real.sql — tempo real dentro das cotas (G5, G6, G23) e rota do mapa sem o OSRM de demonstração
-- Reaplicável (pode rodar 2×). Aplica depois da 84→87. Não muda regra de negócio.
--
-- O que muda:
-- 1) Rota desenhada no mapa: antes o app e a página de rastreio pediam a linha da rota ao servidor de
--    DEMONSTRAÇÃO do OSRM (router.project-osrm.org, "1 pedido por segundo, sem uso pesado") a cada abertura
--    de mapa e a cada ~100 m que o motoboy andava. Agora, quando o frete é solto, o app guarda a linha que o
--    Mapbox Directions já devolve (a chamada já é feita para calcular o km), simplificada (até ~150 pontos,
--    formato "polyline" do Google/Mapbox, ~0,5–1 KB) numa tabela pequena à parte. Os mapas leem dali uma vez.
--    Sem rota guardada (fretes antigos): linha reta tracejada, como já acontecia quando o OSRM falhava.
--    - tabela public.servico_rota (fora de public.servicos de propósito: não engorda o "select *" da lista
--      de fretes nem a linha que é atualizada a cada mudança de status)
--    - servico_rota_guardar(p_id, p_rota): só quem soltou, só com o frete aberto/aceito/em andamento
--    - rastreio_rota(p_ver): devolve a linha pelo token de acompanhamento (o mesmo que rastreio_ver usa)
--    - guarda 7 dias: cada gravação apaga até 20 rotas com mais de 7 dias (não precisa de agendador)
-- 2) Chat sem Postgres Changes: o app novo consulta (chat_listar a cada 10 s com o chat aberto). A tabela
--    mensagens sai da publicação supabase_realtime, então o Realtime para de checar a regra de acesso de
--    cada assinante a cada mensagem. App antigo instalado: a assinatura dele não recebe mais nada e ele
--    continua pela consulta que já tem (8 s se o canal der erro, 30 s se o canal ficar "conectado" mudo).
--    A tabela docs continua na publicação (sistema da equipe, poucos usuários) — ver relatório p3-tempo-real.md.

-- 1) rota guardada -------------------------------------------------------------------------------------------
create table if not exists public.servico_rota (
  servico_id uuid primary key references public.servicos(id) on delete cascade,
  pontos     text not null,
  criado_em  timestamptz not null default now(),
  -- polyline (precisão 5): só caracteres de '?' (63) a '~' (126); 6000 letras ≈ 1.000 pontos no máximo
  constraint servico_rota_pontos_ck check (length(pontos) between 4 and 6000 and pontos ~ '^[?-~]+$')
);
create index if not exists servico_rota_criado_em_idx on public.servico_rota (criado_em);
alter table public.servico_rota enable row level security;   -- sem política: só as funções abaixo leem/gravam
revoke all on table public.servico_rota from public, anon, authenticated;
grant all on table public.servico_rota to service_role;

create or replace function public.servico_rota_guardar(p_id uuid, p_rota text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare s public.servicos;
begin
  if p_rota is null or length(p_rota) not between 4 and 6000 or p_rota !~ '^[?-~]+$' then
    raise exception 'Rota inválida'; end if;
  select * into s from public.servicos where id = p_id;
  if s.id is null or s.criado_por is distinct from auth.uid() then raise exception 'Serviço não encontrado'; end if;
  if s.status not in ('aberto','aceito','em_andamento') then return false; end if;
  insert into public.servico_rota (servico_id, pontos) values (p_id, p_rota)
  on conflict (servico_id) do update set pontos = excluded.pontos, criado_em = now();
  -- limpeza aos poucos: a rota só serve para desenhar o mapa; depois de 7 dias o mapa usa linha reta
  delete from public.servico_rota where servico_id in (
    select servico_id from public.servico_rota where criado_em < now() - interval '7 days' order by criado_em limit 20);
  return true;
end $function$;
revoke all on function public.servico_rota_guardar(uuid, text) from public, anon;
grant execute on function public.servico_rota_guardar(uuid, text) to authenticated, service_role;

create or replace function public.rastreio_rota(p_ver text)
returns text
language sql
stable
security definer
set search_path to 'public'
as $function$
  select r.pontos
  from public.servicos s join public.servico_rota r on r.servico_id = s.id
  where p_ver ~ '^[a-f0-9]{32}$' and s.rastreio_ver = p_ver;
$function$;
-- igual a rastreio_ver: quem tem o link de acompanhamento (anon) e o app (authenticated)
revoke all on function public.rastreio_rota(text) from public;
grant execute on function public.rastreio_rota(text) to anon, authenticated, service_role;

-- 2) chat fora da publicação do tempo real -------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication_tables
             where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'mensagens') then
    execute 'alter publication supabase_realtime drop table public.mensagens';
  end if;
end $$;
