\set m random(:nfr + 1, :non)
\set la random(-2360000, -2350000)
\set lo random(-4668000, -4658000)
BEGIN;
select set_config('search_path','public',true), set_config('role','authenticated',true), set_config('request.jwt.claims', json_build_object('sub',uid,'role','authenticated')::text, true) from public.carga_ids where tipo='moto' and n=:m;
select count(*) from public.servicos_proximos(:la/100000.0, :lo/100000.0);
END;
