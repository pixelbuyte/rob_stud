"""Derive the generated TITAN world files from the canonical JSON (DECISIONS.md D-005).

Outputs (never hand-edit):
  05_WORLD_DATA/derived/heightmap_513.r16 (+ .json)   uint16 heights, row 0 = north
  05_WORLD_DATA/derived/watermask_513.u8              0 land, 1 sea, 2 lake, 3 river/canal, 4 flood zone
  05_WORLD_DATA/derived/district_stats.json            area, land %, grid refs, adjacency, elevation per district
  05_WORLD_DATA/derived/connector_zones.json           unassigned land clusters with suggested purposes
  05_WORLD_DATA/derived/validation_report.json         every check with PASS/FAIL
  05_WORLD_DATA/world_chunks.json                      256 build chunks with stats and budgets

Usage:  py tools/derive_world.py            (about 1-2 minutes, pure Python)
"""
import json
import math
import os
import struct
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.normpath(os.path.join(HERE, "..", "..", "08_BLENDER_SCRIPTS", "titan_lib")))
import titan_world as tw  # noqa: E402

WD = tw.WORLD_DATA
DER = os.path.join(WD, "derived")
os.makedirs(DER, exist_ok=True)
N = 513
SP = 8000.0 / (N - 1)


def sample_world():
    T = tw.terrain()
    heights = [[0.0] * N for _ in range(N)]
    water = bytearray(N * N)
    t0 = time.time()
    for r in range(N):
        y = tw.HALF - r * SP
        for c in range(N):
            x = -tw.HALF + c * SP
            z = T.elevation(x, y)
            heights[r][c] = z
            code = 0
            if T.is_sea(x, y):
                code = 1
            elif T.lake_at(x, y) is not None:
                code = 2
            else:
                rv = T.river_at(x, y)
                if rv is not None and rv[1] <= rv[0]["width_m"] / 2:
                    code = 3
                else:
                    for fz in T.wc.get("flood_zones", []):
                        if tw.point_in_poly(x, y, fz["polygon"]):
                            code = 4
                            break
            water[r * N + c] = code
        if r % 64 == 0:
            print(f"  row {r}/{N}  {time.time() - t0:.0f}s", flush=True)
    return heights, water


def write_heightmap(heights, water):
    lo = min(min(row) for row in heights)
    hi = max(max(row) for row in heights)
    buf = bytearray()
    for row in heights:
        for z in row:
            buf += struct.pack("<H", int(round((z - lo) / (hi - lo) * 65535)))
    path = os.path.join(DER, "heightmap_513.r16")
    with open(path, "wb") as f:
        f.write(buf)
    with open(path + ".json", "w") as f:
        json.dump({"size": N, "spacing_m": SP, "min_m": lo, "max_m": hi, "row0": "north (y=+4000)",
                   "col0": "west (x=-4000)", "encoding": "uint16 LE, z = min + v/65535*(max-min)"}, f, indent=1)
    with open(os.path.join(DER, "watermask_513.u8"), "wb") as f:
        f.write(bytes(water))
    return lo, hi


def rc(x, y):
    c = int(round((x + tw.HALF) / SP))
    r = int(round((tw.HALF - y) / SP))
    return min(max(r, 0), N - 1), min(max(c, 0), N - 1)


def main():
    t0 = time.time()
    dm = tw.load("district_manifest")
    tn = tw.load("transportation_network")
    ug = tw.load("underground_network")
    print("sampling terrain field ...")
    heights, water = sample_world()
    lo, hi = write_heightmap(heights, water)
    print(f"heightmap {lo:.1f}..{hi:.1f} m")

    checks = []

    def check(name, ok, detail=""):
        checks.append({"check": name, "result": "PASS" if ok else "FAIL", "detail": detail})

    surf = [d for d in dm["districts"] if d["layer"] == "surface"]
    # ---- overlaps
    bad = []
    rects = [(d["id"], r) for d in surf for r in d["rects"]]
    for i in range(len(rects)):
        for j in range(i + 1, len(rects)):
            a, b = rects[i][1], rects[j][1]
            if rects[i][0] != rects[j][0] and a[0] < b[1] and b[0] < a[1] and a[2] < b[3] and b[2] < a[3]:
                bad.append(f"{rects[i][0]} x {rects[j][0]}")
    check("surface districts do not overlap", not bad, "; ".join(bad))
    ids = [d["id"] for d in dm["districts"]]
    check("35 districts with unique ids", len(ids) == 35 and len(set(ids)) == 35, f"{len(ids)} districts")
    # ---- landmarks inside their district
    bad = []
    dmap = {d["id"]: d for d in dm["districts"]}
    for lm in dm["landmarks"]:
        if lm["district"] == "CONNECTOR":
            continue
        d = dmap[lm["district"]]
        x, y = lm["pos_m"][0], lm["pos_m"][1]
        if not any(tw.rect_contains(r, x, y) for r in d["rects"]):
            bad.append(lm["id"])
    check("landmarks lie inside their district", not bad, ", ".join(bad))
    lm_ids = [lm["id"] for lm in dm["landmarks"]]
    check("landmark ids unique", len(lm_ids) == len(set(lm_ids)), f"{len(lm_ids)} landmarks")
    check("at least 30 major points of interest", len(lm_ids) >= 30, f"{len(lm_ids)}")
    # ---- landmark referenced by districts exist
    missing = [l for d in dm["districts"] for l in d["landmarks"] if l not in lm_ids]
    check("district landmark references resolve", not missing, ", ".join(missing))
    # ---- landmarks on land (not sea) unless water feature
    T = tw.terrain()
    wet = [lm["id"] for lm in dm["landmarks"] if T.is_sea(lm["pos_m"][0], lm["pos_m"][1])
           and lm["type"] not in ("suspension bridge", "marina", "pier", "cargo ship", "dry dock", "quay cranes", "causeway bridge")]
    check("land landmarks are not in the sea", not wet, ", ".join(wet))
    # ---- roads within bounds
    oob = [r["id"] for r in tn["roads"] for p in r["polyline_m"] if abs(p[0]) > 4000 or abs(p[1]) > 4000]
    check("roads inside world bounds", not oob, ", ".join(sorted(set(oob))))
    # ---- metro stations inside named district (surface footprint check for underground uses host district)
    bad = []
    for st in ug["metro_stations"]:
        d = dmap[st["district"]]
        if not any(tw.rect_contains(r, st["pos_m"][0], st["pos_m"][1]) for r in d["rects"]):
            bad.append(st["id"])
    check("metro stations lie under their host district", not bad, ", ".join(bad))
    # ---- metro line station positions match polyline vertices
    smap = {s["id"]: s for s in ug["metro_stations"]}
    bad = []
    for ln in ug["metro_lines"]:
        verts = [tuple(v) for v in ln["polyline_m"]]
        for sid in ln["stations"]:
            if tuple(smap[sid]["pos_m"]) not in verts:
                bad.append(f"{ln['id']}:{sid}")
    check("metro stations sit on their line polylines", not bad, ", ".join(bad))
    # ---- elevation sanity: urban districts below 200 m and on land
    bad = []
    for d in surf:
        if d["density_class"] in ("urban_core", "urban"):
            for r in d["rects"]:
                cx, cy = (r[0] + r[1]) / 2, (r[2] + r[3]) / 2
                z = T.elevation(cx, cy)
                if z < -0.5 or z > 200:
                    bad.append(f"{d['id']} centre z={z:.1f}")
    check("urban district centres on land below 200 m", not bad, "; ".join(bad))
    # ---- reservoir rim higher than surface at dam abutments
    zl = T.elevation(-480, 2550)
    zr = T.elevation(260, 2550)
    check("dam abutments above reservoir surface (285 m)", zl > 285 and zr > 285, f"west {zl:.1f}, east {zr:.1f}")

    # ---- district stats
    cell = 100.0
    nc = int(8000 / cell)
    owner = [[None] * nc for _ in range(nc)]
    stats = {d["id"]: {"cells": 0, "land": 0, "zsum": 0.0, "zmin": 1e9, "zmax": -1e9, "grid": set(), "adj": set()}
             for d in surf}
    for j in range(nc):
        y = tw.HALF - (j + 0.5) * cell
        for i in range(nc):
            x = -tw.HALF + (i + 0.5) * cell
            d = tw.district_at(x, y)
            r, c = rc(x, y)
            z = heights[r][c]
            is_land = water[r * N + c] in (0, 4)
            if d is not None:
                owner[j][i] = d["id"]
                s = stats[d["id"]]
                s["cells"] += 1
                s["land"] += 1 if is_land else 0
                s["zsum"] += z
                s["zmin"] = min(s["zmin"], z)
                s["zmax"] = max(s["zmax"], z)
                s["grid"].add(tw.grid_ref(x, y))
            else:
                owner[j][i] = "_LAND" if is_land else "_WATER"
    for j in range(nc):
        for i in range(nc):
            a = owner[j][i]
            if a is None or a.startswith("_"):
                continue
            for dj, di in ((0, 1), (1, 0)):
                jj, ii = j + dj, i + di
                if jj < nc and ii < nc:
                    b = owner[jj][ii]
                    if b and not b.startswith("_") and b != a:
                        stats[a]["adj"].add(b)
                        stats[b]["adj"].add(a)
    dstats = {}
    for d in surf:
        s = stats[d["id"]]
        dstats[d["id"]] = {"name": d["name"], "area_km2": round(s["cells"] * cell * cell / 1e6, 3),
                           "land_pct": round(100 * s["land"] / max(1, s["cells"]), 1),
                           "elev_mean_m": round(s["zsum"] / max(1, s["cells"]), 1),
                           "elev_min_m": round(s["zmin"], 1), "elev_max_m": round(s["zmax"], 1),
                           "grid_refs": sorted(s["grid"]), "adjacent": sorted(s["adj"])}
    for d in dm["districts"]:
        if d["layer"] != "surface":
            r = d["rects"][0]
            dstats[d["id"]] = {"name": d["name"], "layer": d["layer"], "footprint_km2": round((r[1] - r[0]) * (r[3] - r[2]) / 1e6, 3),
                               "depth_m": d["depth_m"]}
    with open(os.path.join(DER, "district_stats.json"), "w") as f:
        json.dump(dstats, f, indent=1)

    # ---- connector zones: flood fill unassigned land cells
    seen = [[False] * nc for _ in range(nc)]
    zones = []
    for j in range(nc):
        for i in range(nc):
            if owner[j][i] != "_LAND" or seen[j][i]:
                continue
            stack = [(j, i)]
            seen[j][i] = True
            cells = []
            while stack:
                a, b = stack.pop()
                cells.append((a, b))
                for da, db in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    aa, bb = a + da, b + db
                    if 0 <= aa < nc and 0 <= bb < nc and not seen[aa][bb] and owner[aa][bb] == "_LAND":
                        seen[aa][bb] = True
                        stack.append((aa, bb))
            xs = [-tw.HALF + (c + 0.5) * cell for _, c in cells]
            ys = [tw.HALF - (r + 0.5) * cell for r, _ in cells]
            zs = [heights[rc(x, y)[0]][rc(x, y)[1]] for x, y in zip(xs, ys)]
            neigh = set()
            for a, b in cells:
                for da, db in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    aa, bb = a + da, b + db
                    if 0 <= aa < nc and 0 <= bb < nc and owner[aa][bb] and not owner[aa][bb].startswith("_"):
                        neigh.add(owner[aa][bb])
            zones.append({"cells": len(cells), "area_km2": round(len(cells) * 0.01, 2),
                          "bbox_m": [min(xs) - 50, max(xs) + 50, min(ys) - 50, max(ys) + 50],
                          "centroid_m": [round(sum(xs) / len(xs)), round(sum(ys) / len(ys))],
                          "elev_mean_m": round(sum(zs) / len(zs), 1), "elev_max_m": round(max(zs), 1),
                          "borders": sorted(neigh)})
    zones.sort(key=lambda z: -z["cells"])
    for k, z in enumerate(zones, 1):
        z["id"] = f"CZ{k:02d}"
        e = z["elev_mean_m"]
        if e > 500:
            z["suggested_purpose"] = "mountain trails, hut, radio relay, viewpoint; no buildings beyond A-tier huts"
        elif e > 150:
            z["suggested_purpose"] = "upland forest/scrub, trails, campsite, quarry track, wind turbines"
        elif z["area_km2"] < 0.2:
            z["suggested_purpose"] = "road verge / pocket park / gas station / bus stop"
        else:
            z["suggested_purpose"] = "coastal hills or greenbelt: trails, viewpoint, farm track, picnic area, utility site"
    with open(os.path.join(DER, "connector_zones.json"), "w") as f:
        json.dump({"cell_m": cell, "zones": zones}, f, indent=1)
    total_conn = sum(z["area_km2"] for z in zones)
    check("connector zones listed (no unexplained empty land)", True, f"{len(zones)} zones, {total_conn:.2f} km2")

    # ---- chunks
    chunks = []
    roads_pts = []
    for rd in tn["roads"]:
        pts = rd["polyline_m"]
        for a, b in zip(pts, pts[1:]):
            L = math.hypot(b[0] - a[0], b[1] - a[1])
            n = max(1, int(L / 50))
            for k in range(n + 1):
                t = k / n
                roads_pts.append((rd["id"], a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
    rail_pts = []
    for rl in tn["rail_lines"]:
        pts = rl["polyline_m"]
        for a, b in zip(pts, pts[1:]):
            L = math.hypot(b[0] - a[0], b[1] - a[1])
            n = max(1, int(L / 50))
            for k in range(n + 1):
                t = k / n
                rail_pts.append((rl["id"], a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
    density_rank = {"urban_core": 5, "urban": 4, "industrial": 3, "infrastructure": 3, "suburban": 2, "rural": 1, "wild": 0}
    budget_by_rank = {5: "T5_core", 4: "T4_urban", 3: "T3_industrial", 2: "T2_suburban", 1: "T1_rural", 0: "T0_wild"}
    for row in range(tw.NCHUNK):
        for col in range(tw.NCHUNK):
            x0, x1, y0, y1 = tw.chunk_bounds(col, row)
            zs, wcount, dcount = [], {}, {}
            for jj in range(11):
                for ii in range(11):
                    x = x0 + (ii + 0.5) * (x1 - x0) / 11
                    y = y0 + (jj + 0.5) * (y1 - y0) / 11
                    r, c = rc(x, y)
                    zs.append(heights[r][c])
                    wv = water[r * N + c]
                    wcount[wv] = wcount.get(wv, 0) + 1
                    d = tw.district_at(x, y)
                    key = d["id"] if d else ("SEA" if wv == 1 else "CONNECTOR")
                    dcount[key] = dcount.get(key, 0) + 1
            n = 121
            ds = sorted(dcount.items(), key=lambda kv: -kv[1])
            dom = ds[0][0]
            ranks = [density_rank.get(dmap[k]["density_class"], 0) for k, _ in ds if k in dmap]
            rank = max(ranks) if ranks else 0
            land_pct = round(100 * (wcount.get(0, 0) + wcount.get(4, 0)) / n, 1)
            if land_pct < 5:
                rank = 0
            lms = [lm["id"] for lm in dm["landmarks"] if x0 <= lm["pos_m"][0] < x1 and y0 <= lm["pos_m"][1] < y1]
            rds = sorted({rid for rid, x, y in roads_pts if x0 <= x < x1 and y0 <= y < y1})
            rls = sorted({rid for rid, x, y in rail_pts if x0 <= x < x1 and y0 <= y < y1})
            mss = [s["id"] for s in ug["metro_stations"] if x0 <= s["pos_m"][0] < x1 and y0 <= s["pos_m"][1] < y1]
            prio = min([dmap[k]["build_priority"] for k, _ in ds if k in dmap] or [9])
            cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
            chunks.append({
                "id": tw.chunk_id(col, row), "col": col, "row": row, "grid_ref": tw.grid_ref(cx, cy),
                "bounds_m": [x0, x1, y0, y1], "centre_m": [cx, cy],
                "centre_studs_xz": [round(cx * tw.STUDS_PER_M, 1), round(-cy * tw.STUDS_PER_M, 1)],
                "distance_from_origin_studs": round(math.hypot(cx, cy) * tw.STUDS_PER_M),
                "elev_m": {"min": round(min(zs), 1), "max": round(max(zs), 1), "mean": round(sum(zs) / n, 1)},
                "land_pct": land_pct, "sea_pct": round(100 * wcount.get(1, 0) / n, 1),
                "districts": {k: round(100 * v / n, 1) for k, v in ds}, "dominant": dom,
                "density_rank": rank, "budget_tier": budget_by_rank[rank], "build_priority": prio,
                "landmarks": lms, "roads": rds, "rail": rls, "metro_stations": mss,
                "blender_file": f"09_BLENDER_PROJECTS/chunks/{tw.chunk_id(col, row)}.blend",
                "roblox_model": f"Workspace.TitanWorld.Chunks.{tw.chunk_id(col, row)}",
                "precision_zone": ("core" if math.hypot(cx, cy) * tw.STUDS_PER_M <= 8000 else
                                   "outer" if math.hypot(cx, cy) * tw.STUDS_PER_M <= 14280 else "corner")})
    with open(os.path.join(WD, "world_chunks.json"), "w") as f:
        json.dump({"_meta": {"file": "world_chunks.json", "derived": True, "generator": "tools/derive_world.py",
                             "chunk_m": 500, "count": len(chunks),
                             "budget_tiers": "see lod_config.json budget_tiers",
                             "precision_zone": "core <= 8,000 studs from origin (long-range combat OK); outer <= 14,280; "
                                               "corner beyond (see ROBLOX_LARGE_WORLD_CONSTRAINTS.md s.3)"},
                   "chunks": chunks}, f, indent=1)
    tiers = {}
    for c in chunks:
        tiers[c["budget_tier"]] = tiers.get(c["budget_tier"], 0) + 1
    check("256 chunks derived", len(chunks) == 256, json.dumps(tiers))
    core = [lm for lm in dm["landmarks"] if math.hypot(lm["pos_m"][0], lm["pos_m"][1]) * tw.STUDS_PER_M > 8000
            and dmap.get(lm["district"], {}).get("density_class") in ("urban_core",)]
    check("urban-core landmarks inside the 8,000-stud precision core", not core, ", ".join(l["id"] for l in core))

    rep = {"generated": time.strftime("%Y-%m-%d %H:%M"), "runtime_s": round(time.time() - t0, 1),
           "heightmap_range_m": [round(lo, 1), round(hi, 1)], "checks": checks,
           "summary": f"{sum(c['result'] == 'PASS' for c in checks)}/{len(checks)} PASS"}
    with open(os.path.join(DER, "validation_report.json"), "w") as f:
        json.dump(rep, f, indent=1)
    for c in checks:
        print(f"[{c['result']}] {c['check']}  {c['detail'][:160]}")
    print(rep["summary"], f"in {rep['runtime_s']} s")


if __name__ == "__main__":
    main()
