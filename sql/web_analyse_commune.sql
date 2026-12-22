-- Appliqué le 22/12/2026 sur Supabase « sig-sonaged » (migration web_analyse_commune).
-- Analyse du dispositif en place, par commune.
-- Sans p_cle : liste des communes ayant un dispositif visible (délégation, nom, nombre d'éléments).
-- Avec p_project_id et p_cle : tous les objets de la commune (collecte, balayage, mobilier).
-- La commune est celle inscrite sur la fiche de l'objet. La clé ignore accents, casse, espaces et tirets
-- (« Camberene » = « Cambérène ») ; la délégation distingue les homonymes (Médina Gounass).
-- Le type PRC est exclu, comme dans le reste de l'analyse.
-- Lecture seule, mêmes droits et mêmes exclusions que web_analyse_zone.
CREATE OR REPLACE FUNCTION public.web_cle_commune(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select regexp_replace(translate(replace(lower(replace(coalesce(p,''), 'Œ', 'œ')), 'œ', 'oe'), 'àâäáãéèêëíìîïóòôöõúùûüçñÀÂÄÁÃÉÈÊËÍÌÎÏÓÒÔÖÕÚÙÛÜÇÑ', 'aaaaaeeeeiiiiooooouuuucnaaaaaeeeeiiiiooooouuuucn'), '[^a-z]', '', 'g')
$function$;

CREATE OR REPLACE FUNCTION public.web_analyse_commune(p_token uuid, p_project_id integer DEFAULT NULL, p_cle text DEFAULT NULL)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; adm boolean; pend boolean; res json;
begin
  u := _web_user(p_token);
  adm := u.role in ('ADMIN1','ADMIN2','ADMIN3');
  pend := adm or u.role ilike '%CESIG%';
  if p_cle is null then
    with src as (
      select project_id, attributes a, created_by from collection_routes where geom is not null
      union all select project_id, attributes, created_by from sweeping_routes where geom is not null
      union all select project_id, attributes, created_by from urban_furniture where geom is not null and coalesce(furniture_type,'') <> 'PRC'
    ), ok as (
      select project_id, a->>'commune' nom, web_cle_commune(a->>'commune') cle from src
       where (adm or project_id = u.project_id)
         and coalesce(a->>'statut','valide') <> 'refuse'
         and (coalesce(a->>'statut','valide') = 'valide' or pend or created_by = u.id)
    ), g as (
      select project_id, cle, mode() within group (order by nom) nom, count(*) n from ok where cle <> '' group by 1, 2
    )
    select coalesce(json_agg(json_build_object('project_id', g.project_id, 'delegation', p.name, 'cle', g.cle, 'nom', g.nom, 'n', g.n) order by p.name, g.cle), '[]'::json)
      into res from g join projects p on p.id = g.project_id;
    return json_build_object('communes', res);
  end if;
  if p_project_id is null then raise exception 'Délégation manquante'; end if;
  with src as (
    select 'collecte' kind, 1 rg, id, code, name, geom, attributes a, created_by, null::text ftype, null::text cond from collection_routes
     where project_id = p_project_id and (adm or project_id = u.project_id)
    union all
    select 'balayage', 2, id, code, name, geom, attributes, created_by, null, null from sweeping_routes
     where project_id = p_project_id and (adm or project_id = u.project_id)
    union all
    select 'mobilier', 3, id, code, null, geom, attributes, created_by, furniture_type, condition from urban_furniture
     where project_id = p_project_id and coalesce(furniture_type,'') <> 'PRC' and (adm or project_id = u.project_id)
  )
  select coalesce(json_agg(json_build_object('kind', kind, 'id', id, 'code', code, 'name', name, 'type', ftype, 'etat', cond,
      'longueur_m', case when kind <> 'mobilier' then round(ST_Length(geom::geography)::numeric, 1) end,
      'geometry', ST_AsGeoJSON(geom, 6)::json,
      'infos', coalesce(a,'{}'::jsonb) - 'reperes' - 'client_uuid' - 'import_source' - 'photos') order by rg, name, ftype, id), '[]'::json)
    into res from src
   where geom is not null and web_cle_commune(a->>'commune') = p_cle
     and coalesce(a->>'statut','valide') <> 'refuse'
     and (coalesce(a->>'statut','valide') = 'valide' or pend or created_by = u.id);
  return json_build_object('objets', res);
end $function$;
