-- Appliqué le 21/12/2026 sur Supabase « sig-sonaged » (migration web_plus_proche).
-- Éléments les plus proches d'une position : p_kind = collecte | balayage | mobilier, p_type = type de mobilier (PRN, PP…).
-- Lecture seule, mêmes droits et mêmes exclusions que web_analyse_zone.
CREATE OR REPLACE FUNCTION public.web_plus_proche(p_token uuid, p_lon double precision, p_lat double precision, p_kind text, p_type text DEFAULT NULL, p_limit integer DEFAULT 5)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; pt geometry; adm boolean; pend boolean; res json;
begin
  u := _web_user(p_token);
  if p_lon is null or p_lat is null or p_lon not between -18.0 and -11.0 or p_lat not between 12.0 and 17.0 then
    raise exception 'Position hors du Sénégal ou manquante';
  end if;
  if p_kind is null or p_kind not in ('collecte','balayage','mobilier') then raise exception 'Type invalide'; end if;
  adm := u.role in ('ADMIN1','ADMIN2','ADMIN3');
  pend := adm or u.role ilike '%CESIG%';
  pt := ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326);
  with src as (
    select id, code, name, geom, attributes a, created_by, project_id, null::text ftype, null::text cond from collection_routes where p_kind = 'collecte'
    union all
    select id, code, name, geom, attributes, created_by, project_id, null, null from sweeping_routes where p_kind = 'balayage'
    union all
    select id, code, null, geom, attributes, created_by, project_id, furniture_type, condition from urban_furniture
     where p_kind = 'mobilier' and (p_type is null or lower(furniture_type) = lower(p_type))
  ), pre as (
    select * from src
     where geom is not null and (adm or project_id = u.project_id)
       and coalesce(a->>'statut','valide') <> 'refuse'
       and (coalesce(a->>'statut','valide') = 'valide' or pend or created_by = u.id)
     order by geom <-> pt limit 40
  ), o as (
    select *, ST_Distance(geom::geography, pt::geography) d from pre order by d, id limit least(greatest(coalesce(p_limit, 5), 1), 10)
  )
  select coalesce(json_agg(json_build_object('kind', p_kind, 'id', id, 'code', code, 'name', name, 'type', ftype, 'etat', cond,
      'distance_m', round(d::numeric, 1),
      'longueur_m', case when p_kind <> 'mobilier' then round(ST_Length(geom::geography)::numeric, 1) end,
      'geometry', ST_AsGeoJSON(geom, 6)::json,
      'infos', coalesce(a,'{}'::jsonb) - 'reperes' - 'client_uuid' - 'import_source' - 'photos') order by d, id), '[]'::json) into res from o;
  return res;
end $function$;
