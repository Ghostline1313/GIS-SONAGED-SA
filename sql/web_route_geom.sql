-- Appliqué le 17/12/2026 sur Supabase « sig-sonaged » (migration web_route_geom_infos).
-- Ajoute name, code et infos (attributs sans reperes, client_uuid, import_source, photos)
-- pour la fiche d'informations au clic dans SN Collecte.
CREATE OR REPLACE FUNCTION public.web_route_geom(p_token uuid, p_kind text, p_id integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; g geometry; pid int; a jsonb; nm text; cd text;
begin
  u := _web_user(p_token);
  if p_kind = 'collecte' then select geom, project_id, attributes, name, code into g, pid, a, nm, cd from collection_routes where id = p_id;
  elsif p_kind = 'balayage' then select geom, project_id, attributes, name, code into g, pid, a, nm, cd from sweeping_routes where id = p_id;
  elsif p_kind = 'mobilier' then select geom, project_id, attributes, furniture_type, code into g, pid, a, nm, cd from urban_furniture where id = p_id;
  else raise exception 'Type invalide'; end if;
  if g is null then return null; end if;
  if not (u.role in ('ADMIN1','ADMIN2','ADMIN3') or pid = u.project_id) then raise exception 'Accès refusé'; end if;
  return json_build_object('geometry', ST_AsGeoJSON(g, 7)::json, 'reperes', coalesce(a->'reperes','[]'::jsonb),
    'name', nm, 'code', cd, 'infos', coalesce(a,'{}'::jsonb) - 'reperes' - 'client_uuid' - 'import_source' - 'photos');
end $function$;
