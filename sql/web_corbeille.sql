-- Appliqué le 17/12/2026 sur Supabase « sig-sonaged » (migration web_corbeille_24h).
-- Corbeille SN Collecte : un élément supprimé est déplacé dans web_corbeille (ligne complète en JSON),
-- restaurable 24 h par la personne qui l'a supprimé, puis effacé définitivement
-- (purge à chaque appel de web_delete_item, web_trash_list, web_restore_item).
-- Fonctions : web_delete_item(token, kind, id), web_trash_list(token), web_restore_item(token, trash_id).
-- Droits : un agent supprime ses propres données ; ADMIN1/2/3 peuvent supprimer toute donnée.

create table if not exists public.web_corbeille (
  id bigserial primary key,
  kind text not null check (kind in ('collecte','balayage','mobilier')),
  src_id integer not null, code text, name text,
  row_data jsonb not null, deleted_by integer not null,
  deleted_at timestamptz not null default now()
);
create index if not exists web_corbeille_user_idx on public.web_corbeille (deleted_by, deleted_at desc);
alter table public.web_corbeille enable row level security;
revoke all on public.web_corbeille from anon, authenticated;

CREATE OR REPLACE FUNCTION public._web_corbeille_purge()
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  delete from web_corbeille where deleted_at < now() - interval '24 hours';
$function$
;

CREATE OR REPLACE FUNCTION public.web_delete_item(p_token uuid, p_kind text, p_id integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; r jsonb; owner int; tid bigint;
begin
  u := _web_user(p_token);
  perform _web_corbeille_purge();
  if p_kind = 'collecte' then select to_jsonb(t) into r from collection_routes t where id = p_id;
  elsif p_kind = 'balayage' then select to_jsonb(t) into r from sweeping_routes t where id = p_id;
  elsif p_kind = 'mobilier' then select to_jsonb(t) into r from urban_furniture t where id = p_id;
  else raise exception 'Type invalide'; end if;
  if r is null then raise exception 'Élément introuvable'; end if;
  owner := (r->>'created_by')::int;
  if not (owner = u.id or u.role in ('ADMIN1','ADMIN2','ADMIN3')) then raise exception 'Vous ne pouvez supprimer que vos propres données'; end if;
  insert into web_corbeille(kind, src_id, code, name, row_data, deleted_by)
    values (p_kind, p_id, r->>'code', coalesce(r->>'name', nullif(r->'attributes'->>'emplacement',''), r->>'furniture_type'), r, u.id)
    returning id into tid;
  if p_kind = 'collecte' then delete from collection_routes where id = p_id;
  elsif p_kind = 'balayage' then delete from sweeping_routes where id = p_id;
  else delete from urban_furniture where id = p_id; end if;
  return json_build_object('trash_id', tid);
end $function$
;

CREATE OR REPLACE FUNCTION public.web_restore_item(p_token uuid, p_trash_id bigint)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users; c web_corbeille;
begin
  u := _web_user(p_token);
  perform _web_corbeille_purge();
  select * into c from web_corbeille where id = p_trash_id and deleted_by = u.id;
  if c.id is null then raise exception 'Élément introuvable ou délai de 24 h dépassé'; end if;
  if c.kind = 'collecte' then insert into collection_routes select (jsonb_populate_record(null::collection_routes, c.row_data)).*;
  elsif c.kind = 'balayage' then insert into sweeping_routes select (jsonb_populate_record(null::sweeping_routes, c.row_data)).*;
  else insert into urban_furniture select (jsonb_populate_record(null::urban_furniture, c.row_data)).*; end if;
  delete from web_corbeille where id = c.id;
  return json_build_object('kind', c.kind, 'id', c.src_id);
end $function$
;

CREATE OR REPLACE FUNCTION public.web_trash_list(p_token uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare u users;
begin
  u := _web_user(p_token);
  perform _web_corbeille_purge();
  return coalesce((select json_agg(json_build_object(
      'trash_id', id, 'kind', kind, 'code', code, 'name', name,
      'commune', row_data->'attributes'->>'commune', 'longueur_m', (row_data->'attributes'->>'longueur_m')::numeric,
      'deleted_at', deleted_at, 'expires_at', deleted_at + interval '24 hours') order by deleted_at desc)
    from web_corbeille where deleted_by = u.id), '[]'::json);
end $function$
;

revoke all on function public._web_corbeille_purge() from public, anon, authenticated;
grant execute on function public.web_delete_item(uuid, text, integer) to anon, authenticated;
grant execute on function public.web_trash_list(uuid) to anon, authenticated;
grant execute on function public.web_restore_item(uuid, bigint) to anon, authenticated;
