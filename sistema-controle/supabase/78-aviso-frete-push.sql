-- 78 · Aviso de frete novo no celular de todos os motoboys (push pelo Firebase)
--
--  Problema: o motoboy só ficava sabendo de um frete se estivesse com o app aberto ou com
--  o "Disponível" ligado. Quem estava com o Disponível desligado nunca era avisado, e os
--  fretes acabavam cancelados sem nenhuma proposta.
--
--  Solução: cada celular com o app guarda aqui o seu endereço de push (token do Firebase).
--  Quando um frete é solto, a função "aviso-frete" (supabase/functions/aviso-frete) manda o
--  aviso para os motoboys aprovados, com veículo compatível, MESMO com o Disponível desligado.
--  O motoboy abre o app, liga o Disponível e manda a proposta como sempre.
--
--  Ordem para ligar: rodar este arquivo, publicar a função aviso-frete com o segredo
--  FCM_SERVICE_ACCOUNT e gerar o APK novo com o segredo GOOGLE_SERVICES_JSON.

-- 1) Endereço de push de cada celular -----------------------------------------
create table if not exists public.push_tokens (
  token         text primary key,
  user_id       uuid not null references auth.users(id) on delete cascade,
  plataforma    text not null default 'android',
  atualizado_em timestamptz not null default now()
);
create index if not exists push_tokens_user on public.push_tokens(user_id);
alter table public.push_tokens enable row level security;   -- sem política: acesso só pelas funções abaixo

-- O app chama depois do login (e de novo quando o Firebase troca o token)
create or replace function public.push_token_salvar(p_token text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entre no app primeiro'; end if;
  if p_token is null or length(p_token) < 20 or length(p_token) > 4096 then raise exception 'Token inválido'; end if;
  insert into public.push_tokens (token, user_id) values (p_token, auth.uid())
  on conflict (token) do update set user_id = excluded.user_id, atualizado_em = now();
end $$;
revoke all on function public.push_token_salvar(text) from public, anon;
grant execute on function public.push_token_salvar(text) to authenticated;

-- O app chama ao sair da conta: o celular para de receber avisos daquela pessoa
create or replace function public.push_token_apagar(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from public.push_tokens where token = p_token and user_id = auth.uid();
$$;
revoke all on function public.push_token_apagar(text) from public, anon;
grant execute on function public.push_token_apagar(text) to authenticated;

-- 2) Cada frete avisa uma vez só -------------------------------------------------
alter table public.servicos add column if not exists push_em timestamptz;

-- Marca o frete como avisado e devolve true só na primeira vez (dois cliques não avisam duas vezes)
create or replace function public._push_marcar(p_servico uuid)
returns boolean language sql security definer set search_path = public as $$
  with m as (
    update public.servicos set push_em = now()
    where id = p_servico and status = 'aberto' and push_em is null
    returning 1)
  select exists(select 1 from m);
$$;
revoke all on function public._push_marcar(uuid) from public, anon, authenticated;   -- só a função aviso-frete

-- 3) Quem recebe o aviso de um frete ---------------------------------------------
--    Motoboy aprovado, que recebe serviços, não bloqueado, membro ativo, com veículo
--    compatível, e que não é quem soltou. NÃO exige o Disponível ligado: o aviso serve
--    justamente para chamar quem está fora.
--    Só vale com a configuração "Quem recebe os fretes" = todos (distribuicao.liberar_para,
--    arquivo 80). Com "só quem está com o Disponível ligado" ninguém recebe push: quem está
--    ligado já recebe o aviso de sempre do app.
create or replace function public._push_destinos(p_servico uuid)
returns table(token text) language sql stable security definer set search_path = public as $$
  select t.token
  from public.servicos s
  join public.perfis p on p.status = 'aprovado' and coalesce(p.recebe, false)
   and (p.bloqueado_ate is null or p.bloqueado_ate < now())
   and p.user_id <> s.criado_por
   and public._quer_veic(p, s.veiculo)
   and case s.veiculo when 'moto' then p.veiculo = 'moto'
                      when 'carro' then p.veiculo in ('carro','utilitario')
                      when 'utilitario' then p.veiculo in ('utilitario','caminhao')
                      else p.veiculo = 'caminhao' end
  join public.membros m on m.user_id = p.user_id and m.ativo and m.removido_em is null
  join public.push_tokens t on t.user_id = p.user_id
  where s.id = p_servico and s.status = 'aberto'
    and coalesce((select c.valor->>'liberar_para' from public.config_sistema c where c.chave = 'distribuicao'), 'todos') = 'todos';
$$;
revoke all on function public._push_destinos(uuid) from public, anon, authenticated;   -- só a função aviso-frete
