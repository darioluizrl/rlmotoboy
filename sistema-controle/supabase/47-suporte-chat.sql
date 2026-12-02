-- Chat direto com a administração (fora de qualquer serviço). Aplicado como migration "suporte_chat_administracao".
create table if not exists public.suporte_msgs(
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  autor uuid not null, de_admin boolean not null default false,
  texto text not null check (length(texto) between 1 and 1000),
  criado_em timestamptz not null default now(), lida boolean not null default false);
create index if not exists suporte_msgs_user_idx on public.suporte_msgs(user_id, id);
alter table public.suporte_msgs enable row level security;
revoke all on public.suporte_msgs from anon, authenticated;
-- funções: suporte_enviar(texto, user), suporte_listar(user, depois), suporte_conversas(), suporte_nao_lidas()
-- (SECURITY DEFINER; só authenticated; usuário só enxerga a própria conversa, admin enxerga todas; limite 30 msgs/10 min)
-- Definições completas: ver a migration aplicada no projeto (supabase list_migrations).
