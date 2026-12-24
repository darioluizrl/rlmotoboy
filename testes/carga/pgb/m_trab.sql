\set m random(1, :non)
BEGIN;
select set_config('search_path','public',true), set_config('role','authenticated',true), set_config('request.jwt.claims', json_build_object('sub',uid,'role','authenticated')::text, true) from public.carga_ids where tipo='moto' and n=:m;
select count(*) from public.meus_trabalhos();
END;
