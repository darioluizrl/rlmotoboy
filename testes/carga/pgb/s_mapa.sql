\set f random(1, :nfr)
BEGIN;
select set_config('role','authenticated',true), set_config('request.jwt.claims', json_build_object('sub',loja,'role','authenticated')::text, true) from public.carga_fretes where f=:f;
select length(public.servico_mapa((select id from public.carga_fretes where f=:f))::text);
END;
