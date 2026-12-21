-- Analyse du dispositif en place : objets (collecte, balayage, mobilier) dans un rayon autour d'une position.
-- Lecture seule. Mêmes droits que web_route_geom : les ADMIN voient tout, les autres leur délégation.
-- Les objets refusés sont exclus ; ceux pas encore validés ne sont visibles que des ADMIN, du CESIG et de leur auteur.
CREATE OR REPLACE FUNCTION public.web_analyse_zone(p_token uuid, p_lon double precision, p_lat double precision, p_rayon integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; pt geometry; zone geometry; adm boolean; pend boolean; ray int; res json;
begin
  u := _web_user(p_token);
  if p_lon is null or p_lat is null or p_lon not between -18.0 and -11.0 or p_lat not between 12.0 and 17.0 then
    raise exception 'Position hors du Sénégal ou manquante';
  end if;
  ray := least(greatest(coalesce(p_rayon, 200), 10), 1000);
  adm := u.role in ('ADMIN1','ADMIN2','ADMIN3');
  pend := adm or u.role ilike '%CESIG%';
  pt := ST_SetSRID(ST_MakePoint(p_lon, p_lat), 4326);
  zone := ST_Buffer(pt::geography, ray, 32)::geometry;
  with src as (
    select 'collecte' kind, id, code, name, geom, attributes a, created_by, null::text ftype, null::text cond from collection_routes
     where geom && zone and (adm or project_id = u.project_id)
    union all
    select 'balayage', id, code, name, geom, attributes, created_by, null, null from sweeping_routes
     where geom && zone and (adm or project_id = u.project_id)
    union all
    select 'mobilier', id, code, null, geom, attributes, created_by, furniture_type, condition from urban_furniture
     where geom && zone and (adm or project_id = u.project_id)
  ), ok as (
    select s.*, ST_Distance(geom::geography, pt::geography) d from src s
     where coalesce(a->>'statut','valide') <> 'refuse'
       and (coalesce(a->>'statut','valide') = 'valide' or pend or created_by = u.id)
       and ST_DWithin(geom::geography, pt::geography, ray)
  ), o as (
    select kind, d, id, json_build_object('kind', kind, 'id', id, 'code', code, 'name', name, 'type', ftype, 'etat', cond,
      'distance_m', round(d::numeric, 1),
      'longueur_m', case when kind <> 'mobilier' then round(ST_Length(geom::geography)::numeric, 1) end,
      'longueur_zone_m', case when kind <> 'mobilier' then round(ST_Length(ST_CollectionExtract(ST_Intersection(geom, zone), 2)::geography)::numeric, 1) end,
      'geometry', ST_AsGeoJSON(geom, 6)::json,
      'zone', case when kind <> 'mobilier' then ST_AsGeoJSON(ST_CollectionExtract(ST_Intersection(geom, zone), 2), 6)::json end,
      'infos', coalesce(a,'{}'::jsonb) - 'reperes' - 'client_uuid' - 'import_source' - 'photos') j
    from ok
  )
  select coalesce(json_agg(j order by d, kind, id), '[]'::json) into res from o;
  return json_build_object('rayon_m', ray, 'objets', res);
end $function$;
