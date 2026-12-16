"""Liste des communes du Sénégal par région et département, depuis les limites administratives OSM.

Entrée  : extrait OSM .pbf (Geofabrik « senegal-and-gambia »).
Sortie  : DOSSIER/communes.json
  {"v": "AAAA-MM-JJ", "niveaux": {...}, "regions": {"Dakar": {"Dakar": ["Biscuiterie", ...], ...}, ...}}

Chaque limite administrative (relation boundary=administrative) est reconstituée en polygone ;
une commune est rattachée au département et à la région qui contiennent son point intérieur.
Le niveau OSM des communes est détecté : niveau 8 par défaut (le plus fin qui couvre le pays),
avec les communes d'arrondissement (niveau 9) à la place de la ville qui les englobe
(Dakar, Pikine, Guédiawaye, Rufisque…).

Usage : python build_communes.py senegal.osm.pbf DOSSIER
"""
import collections
import datetime
import json
import os
import re
import sys

import osmium
from shapely import wkb
from shapely.strtree import STRtree


def load(src):
    fab = osmium.geom.WKBFactory()
    out = collections.defaultdict(list)          # niveau -> [(nom, polygone)]
    fp = osmium.FileProcessor(src).with_areas().with_filter(osmium.filter.TagFilter(('boundary', 'administrative')))
    for o in fp:
        if not o.is_area():
            continue
        t = o.tags
        if t.get('boundary') != 'administrative' or t.get('admin_level') not in ('2', '4', '5', '6', '7', '8', '9', '10'):
            continue
        # Pays : on ne garde que le Sénégal (l'extrait contient aussi la Gambie)
        name = t.get('name:fr') or t.get('name')
        if not name:
            continue
        try:
            poly = wkb.loads(fab.create_multipolygon(o), hex=True)
        except Exception:
            continue
        if not poly.is_valid:
            poly = poly.buffer(0)
        out[t.get('admin_level')].append((name.strip(), poly))
    return out


PREFIXES = re.compile(r"^(Communauté rurale|Commune d'arrondissement|Commune|Département|Région|Arrondissement)\s+(de la |de l'|du |des |de |d')?", re.I)


def clean(n):
    n = re.sub(r'\s+-\s+', '-', PREFIXES.sub('', n.strip()).strip())
    return n[:1].upper() + n[1:]


def main(src, dst):
    lv = load(src)
    stats = {k: len(v) for k, v in sorted(lv.items(), key=lambda kv: int(kv[0]))}
    print('Limites par niveau OSM :', stats)
    sn = [p for n, p in lv.get('2', []) if n in ('Sénégal', 'Senegal')]
    sn = sn[0] if sn else None

    def index(level):
        items = [(n, p) for n, p in lv.get(level, []) if sn is None or sn.contains(p.representative_point())]
        return items, STRtree([p for _, p in items])

    def parent(items, tree, pt):
        for i in tree.query(pt):
            if items[i][1].contains(pt):
                return items[i][0]
        return None

    for k in sorted(lv, key=int):
        print(f'  niveau {k} :', [n for n, _ in lv[k][:6]])
    regs, treg = index('4')
    # Départements : le niveau (5 ou 6) qui compte le plus de limites au Sénégal (46 départements)
    cands = {k: index(k) for k in ('5', '6')}
    dlev = min(cands, key=lambda k: abs(len(cands[k][0]) - 46))
    deps, tdep = cands[dlev]
    print(f'Régions : niveau 4 ({len(regs)}) ; départements : niveau {dlev} ({len(deps)})')
    l8, _ = index('8')
    l9, _ = index('9')
    # Villes découpées en communes d'arrondissement : on remplace la ville par ses arrondissements
    t9 = STRtree([p for _, p in l9]) if l9 else None
    communes = []
    for n, p in l8:
        inner = [l9[i] for i in t9.query(p)] if t9 is not None else []
        inner = [(m, q) for m, q in inner if p.contains(q.representative_point())]
        communes.extend(inner if len(inner) >= 2 else [(n, p)])

    tree = collections.defaultdict(lambda: collections.defaultdict(set))
    orphelins = 0
    for n, p in communes:
        pt = p.representative_point()
        r, d = parent(regs, treg, pt), parent(deps, tdep, pt)
        if not r or not d:
            orphelins += 1
            continue
        tree[clean(r)][clean(d)].add(clean(n))
    data = {
        'v': datetime.date.today().isoformat(),
        'niveaux': stats,
        'regions': {r: {d: sorted(c, key=str.casefold) for d, c in sorted(ds.items())} for r, ds in sorted(tree.items())},
    }
    os.makedirs(dst, exist_ok=True)
    with open(os.path.join(dst, 'communes.json'), 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, separators=(',', ':'))
    total = sum(len(c) for ds in data['regions'].values() for c in ds.values())
    print(f"{len(data['regions'])} régions, {sum(len(d) for d in data['regions'].values())} départements, {total} communes ({orphelins} sans rattachement)")
    for r, ds in data['regions'].items():
        print(' ', r, {d: len(c) for d, c in ds.items()})


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
