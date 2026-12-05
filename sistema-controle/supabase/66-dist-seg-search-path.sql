-- 66 — Trava o search_path de _dist_seg
--
-- O linter de segurança do Supabase aponta "Function Search Path Mutable":
-- uma função sem search_path fixo pode, em tese, resolver um nome para um
-- objeto plantado em outro schema. _dist_seg só usa operadores e funções
-- nativas (sqrt, power, greatest, least), que vivem em pg_catalog e continuam
-- acessíveis mesmo com o search_path vazio — então o resultado não muda.
--
-- Conferido depois de aplicar (todos bateram):
--   _dist_seg(0,1, 0,0, 2,0) = 1   perpendicular ao meio do segmento
--   _dist_seg(3,0, 0,0, 2,0) = 1   depois do fim do segmento
--   _dist_seg(-2,0, 0,0, 2,0) = 2  antes do início do segmento
--   _dist_seg(3,4, 0,0, 0,0) = 5   segmento degenerado (vira distância a um ponto)
--   _dist_seg(1,0, 0,0, 2,0) = 0   em cima do segmento

CREATE OR REPLACE FUNCTION public._dist_seg(px double precision, py double precision, x1 double precision, y1 double precision, x2 double precision, y2 double precision)
 RETURNS double precision
 LANGUAGE sql
 IMMUTABLE
 SET search_path = ''
AS $function$
  select sqrt(power(px - (x1 + t*(x2-x1)), 2) + power(py - (y1 + t*(y2-y1)), 2))
  from (select case when (x2-x1)^2+(y2-y1)^2 = 0 then 0
          else greatest(0, least(1, ((px-x1)*(x2-x1)+(py-y1)*(y2-y1)) / ((x2-x1)^2+(y2-y1)^2))) end as t) q
$function$;
