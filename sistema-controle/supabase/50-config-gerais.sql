-- 50: Configurações gerais (só o dono): raio de busca por tipo de veículo + permissões dos administradores.
-- distribuicao.por_veiculo = {moto:{raio_inicial_km,raio_maximo_km}, carro:{...}, utilitario:{...}, caminhao:{...}}
-- (o que não estiver lá usa o raio geral). permissoes = {admin_bloquear, admin_excluir}.

alter table public.config_sistema drop constraint if exists config_sistema_chave_check;
alter table public.config_sistema add constraint config_sistema_chave_check
  check (chave = any (array['distribuicao','espera','creditos','mapa','veiculos','tabela_oficial','permissoes']));

insert into public.config_sistema (chave, valor)
values ('permissoes', '{"admin_bloquear":true,"admin_excluir":true}'::jsonb)
on conflict (chave) do nothing;

create or replace function public._raio_v(cfg jsonb, veic text, campo text, padrao numeric)
 returns numeric language sql immutable
as $$ select coalesce(nullif(cfg->'por_veiculo'->veic->>campo,'')::numeric, padrao) $$;

create or replace function public._perm_admin(p_chave text)
 returns void language plpgsql security definer set search_path to 'public'
as $$
begin
  if exists (select 1 from public.membros where user_id = auth.uid() and papel = 'dono' and ativo and removido_em is null) then return; end if;
  if not coalesce((select (c.valor->>p_chave)::boolean from public.config_sistema c where c.chave = 'permissoes'), true) then
    raise exception 'O dono desativou essa permissão para administradores'; end if;
end $$;
revoke all on function public._perm_admin(text) from public, anon, authenticated;

create or replace function public._cfg_permissoes(p jsonb)
 returns jsonb language sql immutable
as $$ select jsonb_build_object('admin_bloquear', coalesce((p->>'admin_bloquear')::boolean, true),
                                'admin_excluir',  coalesce((p->>'admin_excluir')::boolean, true)) $$;

create or replace function public._cfg_distribuicao(p jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare old jsonb; pv jsonb := '{}'::jsonb; k text; ri numeric; rm numeric; am int; ai numeric; ax numeric;
begin
  select c.valor into old from public.config_sistema c where c.chave = 'distribuicao'; old := coalesce(old, '{}'::jsonb);
  if coalesce((p->>'raio_inicial_km')::numeric,-1) not between 0.5 and 50
     or coalesce((p->>'raio_maximo_km')::numeric,-1) not between 0.5 and 100
     or (p->>'raio_maximo_km')::numeric < (p->>'raio_inicial_km')::numeric
     or coalesce((p->>'minutos_ate_ampliar')::int,-1) not between 1 and 120
     or coalesce((p->>'minutos_para_todos')::int,10) not between 1 and 240
     or coalesce((p->>'minutos_para_todos')::int,10) < (p->>'minutos_ate_ampliar')::int
     or coalesce((p->>'max_candidatos')::int,-1) not between 1 and 20 then
    raise exception 'Valores de distribuição inválidos'; end if;
  foreach k in array array['moto','carro','utilitario','caminhao'] loop
    if p->'por_veiculo'->k is not null then
      ri := (p->'por_veiculo'->k->>'raio_inicial_km')::numeric; rm := (p->'por_veiculo'->k->>'raio_maximo_km')::numeric;
      if coalesce(ri,-1) not between 0.5 and 50 or coalesce(rm,-1) not between 0.5 and 100 or rm < ri then
        raise exception 'Raio inválido para %', k; end if;
      pv := pv || jsonb_build_object(k, jsonb_build_object('raio_inicial_km', ri, 'raio_maximo_km', rm));
    elsif old->'por_veiculo'->k is not null then
      pv := pv || jsonb_build_object(k, old->'por_veiculo'->k);
    end if;
  end loop;
  am := coalesce((p->>'agendado_minutos')::int, (old->>'agendado_minutos')::int, 2);
  ai := coalesce((p->>'agendado_raio_inicial_km')::numeric, (old->>'agendado_raio_inicial_km')::numeric, 50);
  ax := coalesce((p->>'agendado_raio_max_km')::numeric, (old->>'agendado_raio_max_km')::numeric, 100);
  if am not between 1 and 60 or ai not between 1 and 200 or ax not between 1 and 500 or ax < ai then
    raise exception 'Valores dos serviços agendados inválidos'; end if;
  return jsonb_build_object('raio_inicial_km', (p->>'raio_inicial_km')::numeric, 'minutos_ate_ampliar', (p->>'minutos_ate_ampliar')::int,
                            'raio_maximo_km', (p->>'raio_maximo_km')::numeric, 'minutos_para_todos', coalesce((p->>'minutos_para_todos')::int, 10),
                            'max_candidatos', (p->>'max_candidatos')::int, 'agendado_minutos', am,
                            'agendado_raio_inicial_km', ai, 'agendado_raio_max_km', ax, 'por_veiculo', pv);
end $$;
revoke all on function public._cfg_distribuicao(jsonb) from public, anon, authenticated;

-- aplica as mudanças nas funções existentes (troca de trechos, com conferência)
do $$
declare d text; n text;
begin
  d := pg_get_functiondef('public.cfg_salvar(text,jsonb)'::regprocedure);
  n := replace(d, E'  if p_chave = ''distribuicao'' then',
    E'  if p_chave = ''distribuicao'' then\n    v := public._cfg_distribuicao(p_valor);\n  elsif p_chave = ''permissoes'' then\n    v := public._cfg_permissoes(p_valor);\n  elsif p_chave = ''distribuicao_antiga'' then');
  if n = d then raise exception 'ajuste de cfg_salvar não aplicou'; end if; execute n;

  d := pg_get_functiondef('public.servicos_proximos(double precision,double precision)'::regprocedure);
  n := replace(d, 'else (dd.d <= r0 or (s.criado_em <= t_amp and dd.d <= rmax) or s.criado_em <= t_todos) end)',
    'else (dd.d <= public._raio_v(cfg, s.veiculo, ''raio_inicial_km'', r0) or (s.criado_em <= t_amp and dd.d <= public._raio_v(cfg, s.veiculo, ''raio_maximo_km'', rmax)) or s.criado_em <= t_todos) end)');
  if n = d then raise exception 'ajuste de servicos_proximos não aplicou'; end if; execute n;

  d := pg_get_functiondef('public.servico_candidatar(uuid)'::regprocedure);
  n := replace(d, 'rmax := coalesce((cfg->>''raio_maximo_km'')::numeric, 10);',
    'rmax := public._raio_v(cfg, s.veiculo, ''raio_maximo_km'', coalesce((cfg->>''raio_maximo_km'')::numeric, 10));');
  if n = d then raise exception 'ajuste de servico_candidatar não aplicou'; end if; execute n;

  d := pg_get_functiondef('public.bloquear_cadastro(uuid,integer,text)'::regprocedure);
  n := replace(d, 'perform public._alvo_cadastro(p_user);', E'perform public._alvo_cadastro(p_user);\n  perform public._perm_admin(''admin_bloquear'');');
  if n = d then raise exception 'ajuste de bloquear_cadastro não aplicou'; end if; execute n;

  d := pg_get_functiondef('public.desbloquear_cadastro(uuid)'::regprocedure);
  n := replace(d, 'perform public._alvo_cadastro(p_user);', E'perform public._alvo_cadastro(p_user);\n  perform public._perm_admin(''admin_bloquear'');');
  if n = d then raise exception 'ajuste de desbloquear_cadastro não aplicou'; end if; execute n;

  d := pg_get_functiondef('public.excluir_cadastro(uuid)'::regprocedure);
  n := replace(d, 'perform public._alvo_cadastro(p_user);', E'perform public._alvo_cadastro(p_user);\n  perform public._perm_admin(''admin_excluir'');');
  if n = d then raise exception 'ajuste de excluir_cadastro não aplicou'; end if; execute n;
end $$;
