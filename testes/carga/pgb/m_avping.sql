\set m random(1, :non)
BEGIN;
select set_config('role','anon',true);
select public.avisos_ping((select token from public.carga_ids where tipo='moto' and n=:m), 199990);
END;
