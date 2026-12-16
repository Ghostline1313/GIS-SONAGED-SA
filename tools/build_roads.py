"""Découpe la voirie OpenStreetMap du Sénégal en carreaux pour le calage des tracés de SN Collecte.

Entrée  : extrait OSM .pbf (Geofabrik « senegal-and-gambia »).
Sortie  : DOSSIER/roads/<i>_<j>.json (un carreau de RT degrés, ~2,2 km) + DOSSIER/roads/index.json

Format d'un carreau (compact, entiers en delta) :
  {"w": [[id_voie, [delta id noeud...], [delta lon*1e6...], [delta lat*1e6...]], ...]}
Une voie qui traverse plusieurs carreaux est coupée : chaque carreau ne garde que les tronçons
qui le touchent. Les identifiants de noeuds OSM sont conservés, ce qui reconnecte les carreaux
entre eux dans l'appli (carrefours).

Usage : python build_roads.py senegal.osm.pbf DOSSIER
"""
import collections
import datetime
import json
import math
import os
import sys

import osmium

RT = 0.02
HIGHWAYS = {
    'motorway', 'trunk', 'primary', 'secondary', 'tertiary', 'unclassified', 'residential',
    'living_street', 'service', 'track', 'pedestrian', 'road',
    'motorway_link', 'trunk_link', 'primary_link', 'secondary_link', 'tertiary_link',
}


def cells(a, b):
    """Carreaux touchés par le tronçon a-b (rectangle englobant)."""
    for i in range(math.floor(min(a[0], b[0]) / RT), math.floor(max(a[0], b[0]) / RT) + 1):
        for j in range(math.floor(min(a[1], b[1]) / RT), math.floor(max(a[1], b[1]) / RT) + 1):
            yield f'{i}_{j}'


class Roads(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.tiles = collections.defaultdict(list)
        self.n_ways = 0

    def way(self, w):
        if w.tags.get('highway') not in HIGHWAYS or w.tags.get('area') == 'yes':
            return
        try:
            ids = [n.ref for n in w.nodes]
            pts = [(round(n.lon * 1e6), round(n.lat * 1e6)) for n in w.nodes]
        except osmium.InvalidLocationError:
            return
        if len(ids) < 2:
            return
        self.n_ways += 1
        deg = [(x / 1e6, y / 1e6) for x, y in pts]
        per_tile = collections.defaultdict(list)          # carreau -> indices des tronçons
        for e in range(len(ids) - 1):
            for k in cells(deg[e], deg[e + 1]):
                per_tile[k].append(e)
        for k, edges in per_tile.items():
            run = [edges[0]]
            for e in edges[1:] + [None]:
                if e is not None and e == run[-1] + 1:
                    run.append(e)
                    continue
                s, t = run[0], run[-1] + 2                    # noeuds s .. t-1
                self.tiles[k].append((w.id, ids[s:t], pts[s:t]))
                if e is not None:
                    run = [e]


def delta(v):
    out, prev = [], 0
    for x in v:
        out.append(x - prev)
        prev = x
    return out


def main(src, dst):
    h = Roads()
    h.apply_file(src, locations=True, idx='flex_mem')
    out = os.path.join(dst, 'roads')
    os.makedirs(out, exist_ok=True)
    total = 0
    for k, ways in h.tiles.items():
        data = {'w': [[i, delta(n), delta([p[0] for p in g]), delta([p[1] for p in g])] for i, n, g in ways]}
        txt = json.dumps(data, separators=(',', ':'))
        total += len(txt)
        with open(os.path.join(out, k + '.json'), 'w') as f:
            f.write(txt)
    index = {'v': datetime.date.today().isoformat(), 'rt': RT, 'tiles': sorted(h.tiles)}
    with open(os.path.join(out, 'index.json'), 'w') as f:
        json.dump(index, f, separators=(',', ':'))
    print(f'{h.n_ways} voies, {len(h.tiles)} carreaux, {total / 1e6:.1f} Mo')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
