-- 67 — Liberar alguém como motoboy/motorista ou empresa direto pela tela de usuários
-- ATENÇÃO: substituída pela 74 — hoje o admin só autoriza e a própria pessoa faz o cadastro.
--
-- Antes só dava para liberar quem já tinha criado o acesso como ADMINISTRADOR,
-- FUNCIONÁRIO ou ORÇAMENTOS (cfg_definir_papel, tabela membros). Para virar
-- motoboy ou empresa a pessoa tinha que usar um código de convite e fazer o
-- cadastro ela mesma (registrar_cadastro).
--
-- Esta função faz o mesmo que registrar_cadastro, mas quem preenche é o admin:
--   • não pede código de convite;
--   • valida os mesmos campos obrigatórios (_validar_cadastro): nome, CPF/CNPJ,
--     telefone, PIX completo e, para quem recebe serviço, veículo + placa;
--   • cria o cadastro como "pendente", igual ao cadastro feito pela pessoa, então
--     continua passando pela aprovação normal (decidir_cadastro) e pelos
--     documentos. O admin não pula a conferência, só adianta o preenchimento.
--
-- Trava: só admin/dono; e-mail precisa já ter criado o acesso; quem já é da
-- equipe ou já tem cadastro é recusado (mesma regra do cfg_definir_papel ao
-- contrário); CPF/CNPJ repetido é recusado.

CREATE OR REPLACE FUNCTION public.cfg_liberar_perfil(p_email text, p_tipo text, p_dados jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid; d jsonb := coalesce(p_dados,'{}'::jsonb); em text := lower(trim(p_email));
        env boolean; rec boolean; doc text;
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if p_tipo not in ('contratante','prestador') then raise exception 'Tipo inválido'; end if;

  select id into uid from auth.users where lower(email) = em;
  if uid is null then raise exception 'O e-mail % ainda não criou o acesso no sistema', p_email; end if;

  if exists (select 1 from public.membros where user_id = uid and papel in ('dono','admin','funcionario','orcamento')) then
    raise exception 'Este e-mail já faz parte da equipe do Soltou, Pegou';
  end if;
  if exists (select 1 from public.perfis where user_id = uid) then
    raise exception 'Este e-mail já tem um cadastro';
  end if;

  perform public._validar_cadastro(p_tipo, d);

  doc := regexp_replace(d->>'documento', '\D', '', 'g');
  if exists (select 1 from public.perfis where documento = doc) then
    raise exception 'Já existe um cadastro com este CPF/CNPJ. Fale com o suporte do Soltou, Pegou.';
  end if;

  env := coalesce((d->>'envia')::boolean, p_tipo = 'contratante');
  rec := coalesce((d->>'recebe')::boolean, p_tipo = 'prestador');

  insert into public.perfis (user_id, email, tipo, envia, recebe, pessoa, nome, documento, telefone,
                             cidade, veiculo, placa, modelo, cnh_validade)
  values (uid, em, case when rec then 'prestador' else 'contratante' end, env, rec,
          coalesce(nullif(d->>'pessoa',''),'pf'), trim(d->>'nome'), doc,
          regexp_replace(d->>'telefone', '\D', '', 'g'),
          nullif(trim(d->>'cidade'),''),
          case when rec then d->>'veiculo' end,
          case when rec then upper(regexp_replace(d->>'placa', '[^A-Za-z0-9]', '', 'g')) end,
          case when rec then nullif(trim(d->>'modelo'),'') end,
          case when rec then nullif(d->>'cnh_validade','')::date end);

  insert into public.membros (user_id, email, papel, ativo)
  values (uid, em, case when rec then 'prestador' else 'contratante' end, false)
  on conflict (user_id) do update set papel = excluded.papel, ativo = false, removido_em = null, email = excluded.email;

  perform public._salvar_pix(uid, d);

  return 'ok';
end $function$;

revoke all on function public.cfg_liberar_perfil(text, text, jsonb) from public, anon;
grant execute on function public.cfg_liberar_perfil(text, text, jsonb) to authenticated, service_role;
