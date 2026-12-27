-- 91-android-fotos-mapas.sql — fotos menores, miniatura da selfie e consulta do PIX mais econômica.
-- Reaplicável (pode rodar 2×). Aplicar depois de 84 → 87. Não muda regra de negócio, crédito nem confirmação de pagamento.
--
-- 1) recargas_pix.mp_consultado_em: hora da última vez que a função recarga-pix perguntou ao Mercado Pago.
--    A função só pergunta de novo se a recarga está pendente há mais de 60 s E a última pergunta tem mais de 30 s.
--    (Quem confirma o pagamento continua sendo o mp-webhook / _recarga_confirmar, igual a hoje.)
alter table public.recargas_pix add column if not exists mp_consultado_em timestamptz;
comment on column public.recargas_pix.mp_consultado_em is
  'Última consulta da função recarga-pix ao Mercado Pago (limita a 1 consulta a cada 30 s por recarga).';

-- 2) miniatura da selfie (96 px, ~3–5 KB) guardada ao lado da selfie: <caminho da selfie>.mini.jpg
--    As listas de interessados mostram a miniatura num círculo de 28 px em vez de baixar a selfie inteira (~170 KB).
--    Quem vê a miniatura HOJE (sem mudar nada): o próprio motoboy, o dono e o admin com ver_ocorrencias — a regra
--    docs_storage_ver já vale para qualquer arquivo da pasta do usuário. Enviar/apagar: docs_storage_enviar/_apagar.
--
--    ACHADO: a regra selfie_para_quem_envia (migração 23) queria deixar quem soltou o serviço ver a selfie de quem se
--    candidatou, mas ela lê public.documentos dentro da regra e a RLS de documentos só mostra os próprios documentos:
--    para quem soltou ela nunca acha nada, então a foto NÃO aparece hoje para quem soltou (só para dono/admin).
--    E a tela de cadastro diz "Só você e a administração do Soltou, Pegou podem ver" os documentos.
--    Por isso a regra nova abaixo fica DESLIGADA por padrão (= comportamento de hoje). Para mostrar a MINIATURA da
--    selfie a quem soltou (decisão do Dário; trocar também o texto da tela de cadastro):
--      insert into public.config_sistema (chave, valor) values ('fotos', '{"selfie_mini_para_quem_solta": true}')
--      on conflict (chave) do update set valor = public.config_sistema.valor || excluded.valor;
--    A selfie inteira e os documentos continuam como estão em qualquer caso.
--    A chave 'fotos' entra na lista de chaves permitidas de config_sistema (mantendo as que já existem).
do $$
declare def text; ks text[];
begin
  select pg_get_constraintdef(oid) into def from pg_constraint
   where conrelid = 'public.config_sistema'::regclass and conname = 'config_sistema_chave_check';
  if def is not null and def !~ '\mfotos\M' then
    if def ~ '\{' then   -- formato '{a,b,c}'::text[]
      ks := string_to_array(substring(def from '\{([^}]*)\}'), ',');
    else                 -- formato ARRAY['a'::text, 'b'::text]
      select array_agg(m[1]) into ks from regexp_matches(def, '''([a-z_]+)''::text', 'g') m;
    end if;
    ks := ks || array['fotos'];
    execute 'alter table public.config_sistema drop constraint config_sistema_chave_check';
    execute format('alter table public.config_sistema add constraint config_sistema_chave_check check (chave = any (array[%s]::text[]))',
                   (select string_agg(quote_literal(k), ', ') from unnest(ks) k));
  end if;
end $$;

-- função usada pela regra (como cadastro_docs_ok/is_dono): logado precisa poder executar; anon não.
-- Chamada direto, só diz true/false para a miniatura de quem se candidatou a um serviço SEU (e com a opção ligada).
create or replace function public.selfie_mini_visivel(p_nome text)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  -- CASE: só converte a pasta em uuid depois de conferir o formato (o "and" do SQL não garante a ordem)
  select case
    when p_nome !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+\.mini\.jpg$' then false
    when not coalesce((select (c.valor->>'selfie_mini_para_quem_solta')::boolean from public.config_sistema c where c.chave = 'fotos'), false) then false
    else exists (
       select 1
         from public.documentos d
         join public.candidaturas c on c.prestador_id = d.user_id and c.status = any (array['ativa','escolhida'])
         join public.servicos s on s.id = c.servico_id and s.criado_por = auth.uid()
        where d.user_id = split_part(p_nome, '/', 1)::uuid
          and d.tipo = 'selfie'
          and d.caminho = left(p_nome, length(p_nome) - 9)) end;
$function$;
revoke all on function public.selfie_mini_visivel(text) from public, anon;
grant execute on function public.selfie_mini_visivel(text) to authenticated;

drop policy if exists selfie_mini_para_quem_envia on storage.objects;
create policy selfie_mini_para_quem_envia on storage.objects for select to authenticated using (
  bucket_id = 'documentos' and name like '%.mini.jpg' and public.selfie_mini_visivel(name));
