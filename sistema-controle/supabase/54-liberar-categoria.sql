-- 54 · Ao LIBERAR um tipo de veículo (config 'veiculos'), quem é da categoria já passa a receber esse tipo
--  Antes, quem tinha salvado "Ajustes" só recebia os tipos marcados na época; agora os recém-liberados
--  entram automaticamente para quem o veículo atende (moto→moto, carro→carro, utilitário→carro+utilitário, caminhão→utilitário+caminhão).
create or replace function public._tg_liberar_categoria()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare k text;
begin
  if new.chave <> 'veiculos' then return new; end if;
  foreach k in array array['moto','carro','utilitario','caminhao'] loop
    if coalesce((new.valor->>k)::boolean,false) and not coalesce((old.valor->>k)::boolean,false) then
      update public.perfis
         set quer_veiculos = quer_veiculos || k, atualizado_em = now()
       where cardinality(coalesce(quer_veiculos, array[]::text[])) > 0
         and not k = any(quer_veiculos)
         and k = any(public._veic_compat(veiculo));
    end if;
  end loop;
  return new;
end $$;
revoke all on function public._tg_liberar_categoria() from public, anon, authenticated;
drop trigger if exists tg_liberar_categoria on public.config_sistema;
create trigger tg_liberar_categoria after update on public.config_sistema
  for each row when (new.chave = 'veiculos') execute function public._tg_liberar_categoria();
