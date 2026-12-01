"""Generate the data-driven TITAN documents so they never drift from the JSON. Re-run after any data change.

Writes:
  04_TECHNICAL_DOCUMENTATION/DISTRICT_BREAKDOWN.md
  06_VISUAL_REFERENCES/DISTRICT_DESIGN_REGISTRY.json
  06_VISUAL_REFERENCES/VISUAL_MASTER_INDEX.md
  02_SOURCE_LIBRARY/SOURCE_REGISTER.csv          (merge of sources_*.csv)
  00_MASTER_INDEX/FILE_MANIFEST.json              (every file under titan/, size, kind, generated flag)
"""
import csv
import glob
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "08_BLENDER_SCRIPTS", "titan_lib")))
import titan_world as tw  # noqa: E402

R = tw.TITAN_ROOT
dm = tw.load("district_manifest")
ug = tw.load("underground_network")
tn = tw.load("transportation_network")
ch = tw.load("world_chunks")["chunks"]
stats = json.load(open(os.path.join(tw.WORLD_DATA, "derived", "district_stats.json")))
man = json.load(open(os.path.join(R, "06_VISUAL_REFERENCES", "IMAGE_MANIFEST.json"), encoding="utf-8"))
S = tw.STUDS_PER_M


def studs(x, y, z=0):
    X, Y, Z = tw.to_roblox(x, y, z)
    return f"({X:,.0f}, {Y:,.0f}, {Z:,.0f})"


def images_for(did):
    key = f"_{did}_"
    return [i["file"] for i in man["images"] if key in i["file"] or (did in ("D07", "D09", "D10") and "D07_D09_D10" in i["file"])]


def district_md():
    L = ["# TITAN district breakdown (generated)", "",
         f"Generated {time.strftime('%Y-%m-%d %H:%M')} by `05_WORLD_DATA/tools/gen_docs.py` from `district_manifest.json`, "
         "`derived/district_stats.json`, `world_chunks.json`, `underground_network.json`, `transportation_network.json`. "
         "Do not edit by hand. Coordinates: metres (x east, y north, z up); studs = Roblox (X, Y, Z) with Z = -north.", ""]
    lm_by = {}
    for lm in dm["landmarks"]:
        lm_by.setdefault(lm["district"], []).append(lm)
    for d in dm["districts"]:
        s = stats.get(d["id"], {})
        L += [f"## {d['id']} {d['name']}  ({d['code']})", "",
              f"- **Theme:** {d['theme']}. **Layer:** {d['layer']}. **Density:** {d['density_class']}. **Biome:** {d['biome']}.",
              f"- **Bounds (m):** " + "; ".join(f"x {r[0]}..{r[1]}, y {r[2]}..{r[3]}" for r in d["rects"]) +
              (f" | depth {d['depth_m']}" if d.get("depth_m") else "")]
        if d["layer"] == "surface":
            L += [f"- **Area:** {s.get('area_km2')} km2 ({s.get('land_pct')} % land). **Elevation:** mean {s.get('elev_mean_m')} m, "
                  f"range {s.get('elev_min_m')}..{s.get('elev_max_m')} m (base {d['elevation']['base_m']} m, flatten {d['elevation']['flatten']}).",
                  f"- **Map grid:** {', '.join(s.get('grid_refs', []))}. **Adjacent:** {', '.join(s.get('adjacent', []))}."]
            cs = [c["id"] for c in ch if d["id"] in c["districts"]]
            L.append(f"- **Chunks ({len(cs)}):** {', '.join(cs)}")
        a = d["architecture"]
        L += [f"- **Architecture:** {a.get('style', '')}" + (f" Heights {a['heights_m'][0]}-{a['heights_m'][1]} m." if a.get("heights_m") else ""),
              f"- **Silhouette:** {a.get('silhouette', '-')}",
              f"- **Materials:** {', '.join(a.get('materials', []))}",
              f"- **Palette:** {' '.join(d['palette'])}",
              f"- **Atmosphere / sound:** {d['atmosphere']}",
              f"- **Gameplay:** {', '.join(d['gameplay'].get('roles', []))}. {d['gameplay'].get('notes', '')}",
              f"- **Building quotas:** " + ", ".join(f"{k} {v}" for k, v in d["building_quotas"].items()),
              f"- **Build priority:** {d['build_priority']} (first milestone {d['first_milestone']})"]
        st = [x for x in ug["metro_stations"] if x["district"] == d["id"]]
        if st:
            L.append("- **Metro:** " + "; ".join(f"{x['name']} {x['lines']} at {x['pos_m']} level {x['level']}" for x in st))
        rds = sorted({c for c2 in ch if d["id"] in c2["districts"] for c in c2["roads"]})
        if rds:
            L.append(f"- **Roads touching:** {', '.join(rds)}")
        if lm_by.get(d["id"]):
            L += ["", "| Landmark | Position m (x, y, z) | Roblox studs (X, Y, Z) | Dims m (w, d, h) | Bearing | Tier | Notes |",
                  "|---|---|---|---|---|---|---|"]
            for lm in lm_by[d["id"]]:
                x, y, z = lm["pos_m"]
                L.append(f"| {lm['id']} {lm['name']} | {x}, {y}, {z} | {studs(x, y, z)} | {', '.join(str(v) for v in lm['dims_m'])} | "
                         f"{lm['bearing_deg']} | {lm['access_tier']} | {lm.get('notes', '')} |")
        im = images_for(d["id"])
        if im:
            L.append("")
            L.append("- **Images:** " + ", ".join(f"`{p}`" for p in im))
        L.append("")
    if lm_by.get("CONNECTOR"):
        L += ["## Connector landmarks", "", "| Landmark | Position m | Studs | Dims m | Notes |", "|---|---|---|---|---|"]
        for lm in lm_by["CONNECTOR"]:
            x, y, z = lm["pos_m"]
            L.append(f"| {lm['id']} {lm['name']} | {x}, {y}, {z} | {studs(x, y, z)} | {', '.join(str(v) for v in lm['dims_m'])} | {lm.get('notes', '')} |")
    cz = json.load(open(os.path.join(tw.WORLD_DATA, "derived", "connector_zones.json")))
    L += ["", "## Connector zones (unassigned land, each with a purpose)", "", "| Id | Area km2 | Centroid m | Mean elev m | Borders | Purpose |", "|---|---|---|---|---|---|"]
    for z in cz["zones"]:
        L.append(f"| {z['id']} | {z['area_km2']} | {z['centroid_m']} | {z['elev_mean_m']} | {', '.join(z['borders'])} | {z['suggested_purpose']} |")
    out = os.path.join(R, "04_TECHNICAL_DOCUMENTATION", "DISTRICT_BREAKDOWN.md")
    open(out, "w", encoding="utf-8").write("\n".join(L) + "\n")


def registry():
    reg = {"_meta": {"generated": time.strftime("%Y-%m-%d %H:%M"), "source": "district_manifest.json + derived stats + IMAGE_MANIFEST.json",
                     "purpose": "One record per district: visual identity + where its references live (owner directive 3 s.21)"},
           "districts": []}
    for d in dm["districts"]:
        reg["districts"].append({"id": d["id"], "name": d["name"], "theme": d["theme"], "layer": d["layer"], "rects_m": d["rects"],
                                 "stats": stats.get(d["id"]), "palette": d["palette"], "architecture": d["architecture"],
                                 "atmosphere": d["atmosphere"], "landmarks": d["landmarks"], "images": images_for(d["id"]),
                                 "code_maps": ["06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_CODE_001.png",
                                               "06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_DISTRICT_BOUNDARY_CODE_001.png"],
                                 "package_status": {"top_down_map": "code (master + boundary)", "aerial": "done" if any("AERIAL" in p for p in images_for(d['id'])) else "todo",
                                                    "street_level": "done" if any("GAMEPLAY" in p or "_D" in p for p in images_for(d['id'])) else "todo",
                                                    "kit_sheet": "todo", "day_night": "todo", "weather": "todo", "construction_blueprint": "todo (Blender phase)"}})
    json.dump(reg, open(os.path.join(R, "06_VISUAL_REFERENCES", "DISTRICT_DESIGN_REGISTRY.json"), "w", encoding="utf-8"), indent=1)


def visual_index():
    L = ["# VISUAL MASTER INDEX", "", f"Generated {time.strftime('%Y-%m-%d %H:%M')} by `05_WORLD_DATA/tools/gen_docs.py`. "
         f"Higgsfield spend for this set: **{man['spent']} credits** (cap {man['budget_cap']}; balance {man['balance_before']} -> {man['balance_after']}).", "",
         "**Rule:** the world data and the code-drawn maps are authoritative. AI images show look and feel; where they disagree with "
         "the data, the data wins (review notes say where).", "", "## Code-drawn technical maps (0 credits, exact)", "",
         "| File (.svg + .png) | Purpose |", "|---|---|"]
    purposes = {"TITAN_WORLD_MASTER_CODE_001": "IMAGE 001 master map: relief, districts, roads, rail, metro, 79 numbered landmarks, grid, legend",
                "TITAN_WORLD_REFERENCE_FOR_AI_001(_crop)": "Text-free reference fed to the image model (geography lock)",
                "TITAN_DISTRICT_BOUNDARY_CODE_001": "IMAGE 006 district boundary blueprint",
                "TITAN_ELEVATION_CODE_001": "IMAGE 005 terrain + 50 m contours",
                "TITAN_TRANSPORT_CODE_001": "IMAGE 007 transport network with ids",
                "TITAN_UNDERGROUND_CODE_001": "IMAGE 008 underground blueprint",
                "TITAN_CHUNK_GRID_CODE_001": "IMAGE 010 streaming/chunk map with budget tiers and precision rings",
                "TITAN_ACCESSIBILITY_CODE_001": "IMAGE 009 building accessibility map",
                "TITAN_GAMEPLAY_CODE_001": "IMAGE 011 gameplay overview: play areas per mode"}
    for f in man["code_maps"]:
        L.append(f"| `06_VISUAL_REFERENCES/{f}` | {purposes.get(f.split('/')[-1], '')} |")
    L += ["| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_LABELLED_001` | IMAGE 002 labelled satellite: AI satellite + code labels |",
          "| `06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_RELIEF_BASE_001.png` | Raster relief base (1024 px) |",
          "| `06_VISUAL_REFERENCES/CONTACT_SHEET_001` | Review contact sheet of the concept images |", "",
          "## AI images (Higgsfield)", "", "| # | File | Model (requested / backend) | Cr | Review | Notes |", "|---|---|---|---|---|---|"]
    for i in man["images"]:
        L.append(f"| {i['n']} | `{i['file']}` | {i['requested_model']} / {i['reported_backend']} | {i['cost_credits']} | {i['review']} | {i.get('review_notes', '')} |")
    L += ["", "## Not yet produced (next production queue)", "",
          "Per-district packages beyond the hero set (top-down district maps at 1:2,500 by code; day/night pairs; per-building "
          "front/side/top/section sheets; vehicle sheets; interaction sheets; 17-stage world-assembly sequence). These should be "
          "produced from Blender renders of the real blockout once Milestone C/D exist (zero credits, guaranteed consistent), "
          "with AI images only for mood. See `00_MASTER_INDEX/TASK_QUEUE.json` tasks T-IMG-*."]
    open(os.path.join(R, "06_VISUAL_REFERENCES", "VISUAL_MASTER_INDEX.md"), "w", encoding="utf-8").write("\n".join(L) + "\n")


def sources():
    rows, header = [], None
    for f in sorted(glob.glob(os.path.join(R, "02_SOURCE_LIBRARY", "sources_*.csv"))):
        with open(f, encoding="utf-8", newline="") as fh:
            rd = csv.reader(fh)
            h = next(rd)
            header = header or h
            for r in rd:
                if r and any(r):
                    rows.append(r + [os.path.basename(f)])
    with open(os.path.join(R, "02_SOURCE_LIBRARY", "SOURCE_REGISTER.csv"), "w", encoding="utf-8", newline="") as fh:
        wr = csv.writer(fh)
        wr.writerow(header + ["origin_file"])
        wr.writerows(rows)
    return len(rows)


def file_manifest():
    files = []
    gen_markers = ("derived", "world_chunks.json", "_CODE_", "REFERENCE_FOR_AI", "RELIEF_BASE", "LABELLED", "CONTACT_SHEET",
                   "DISTRICT_BREAKDOWN", "DISTRICT_DESIGN_REGISTRY", "VISUAL_MASTER_INDEX", "SOURCE_REGISTER", "FILE_MANIFEST")
    for root, _, fs in os.walk(R):
        for f in fs:
            p = os.path.join(root, f)
            rel = os.path.relpath(p, R).replace("\\", "/")
            if "__pycache__" in rel:
                continue
            files.append({"path": rel, "bytes": os.path.getsize(p), "ext": os.path.splitext(f)[1],
                          "generated": any(m in rel for m in gen_markers),
                          "ai_image": rel.startswith("06_VISUAL_REFERENCES") and rel.endswith(".png") and not any(m in rel for m in gen_markers)
                          and "owner_examples" not in rel})
    files.sort(key=lambda x: x["path"])
    json.dump({"generated": time.strftime("%Y-%m-%d %H:%M"), "root": "rob_stud/titan", "count": len(files), "files": files},
              open(os.path.join(R, "00_MASTER_INDEX", "FILE_MANIFEST.json"), "w", encoding="utf-8"), indent=1)
    return len(files)


if __name__ == "__main__":
    district_md()
    registry()
    visual_index()
    n = sources()
    m = file_manifest()
    print("sources:", n, "files:", m)
