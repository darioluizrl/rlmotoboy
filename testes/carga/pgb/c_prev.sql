\set f random(1, :nfr)
BEGIN;
select set_config('role','anon',true);
select length(public.servico_previsao_publica((select ver from public.carga_fretes where f=:f))::text);
END;
