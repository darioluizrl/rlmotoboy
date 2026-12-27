\set m random(1, :non)
\set la random(-2360000, -2350000)
\set lo random(-4668000, -4658000)
BEGIN;
select set_config('role','anon',true);
select public.disp_ping((select token from public.carga_ids where tipo='moto' and n=:m), :la/100000.0, :lo/100000.0);
END;
