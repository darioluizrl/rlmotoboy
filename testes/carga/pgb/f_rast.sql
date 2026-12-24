\set f random(1, :nfr)
\set la random(-2360000, -2350000)
\set lo random(-4668000, -4658000)
BEGIN;
select set_config('role','anon',true);
select public.rastreio_posicao((select tmoto from public.carga_fretes where f=:f), :la/100000.0, :lo/100000.0, 12);
END;
