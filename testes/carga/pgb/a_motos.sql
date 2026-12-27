\set a random(1, 2)
BEGIN;
select set_config('role','authenticated',true), set_config('request.jwt.claims', json_build_object('sub',uid,'role','authenticated')::text, true) from public.carga_ids where tipo='adm' and n=:a;
select count(*) from public.adm_motoboys();
END;
