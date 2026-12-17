-- 80 · Configuração "Quem recebe os fretes"
--  distribuicao.liberar_para:
--    'todos'       -> o aviso de frete novo (push, arquivo 78) vai para todos os motoboys
--                     aprovados da categoria, mesmo com o Disponível desligado.
--    'disponiveis' -> só quem está com o Disponível ligado fica sabendo (como era antes do push).
--  Para mandar proposta o motoboy continua precisando ligar o Disponível nos dois casos.
--  O dono/admin troca em Configurações > Raio de busca. Começa em 'todos'.

-- 1) salvar a configuração: aceita e guarda liberar_para (mantém o valor antigo se não vier)
do $$
declare d text := pg_get_functiondef('public._cfg_distribuicao(jsonb)'::regprocedure);
begin
  d := replace(d, $a$ax numeric;$a$, $b$ax numeric; lp text;$b$);
  d := replace(d, $a$raise exception 'Valores dos serviços agendados inválidos'; end if;$a$,
    $b$raise exception 'Valores dos serviços agendados inválidos'; end if;
  lp := coalesce(p->>'liberar_para', old->>'liberar_para', 'todos');
  if lp not in ('todos','disponiveis') then raise exception 'Opção inválida em "Quem recebe os fretes"'; end if;$b$);
  d := replace(d, $a$'agendado_raio_max_km', ax, 'por_veiculo', pv)$a$,
    $b$'agendado_raio_max_km', ax, 'por_veiculo', pv, 'liberar_para', lp)$b$);
  if position('liberar_para' in d) = 0 or position('''liberar_para'', lp' in d) = 0 or position('lp text' in d) = 0
    then raise exception '_cfg_distribuicao não foi atualizada'; end if;
  execute d;
end $$;

-- 2) valor inicial
update public.config_sistema set valor = valor || '{"liberar_para":"todos"}'::jsonb
where chave = 'distribuicao' and not (valor ? 'liberar_para');
