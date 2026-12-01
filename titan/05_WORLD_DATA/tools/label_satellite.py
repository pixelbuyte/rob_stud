"""Overlay the authoritative grid, district labels, landmarks and legend (from the world data) onto the AI satellite
image TITAN_WORLD_SATELLITE_001.png, which was generated from the code reference map and shares its framing.
Output: 06_VISUAL_REFERENCES/00_MASTER_WORLD/TITAN_WORLD_MASTER_LABELLED_001.svg/.png (zero credits).
Why: the AI master map (TITAN_WORLD_MASTER_AI_001) placed many labels wrongly; labels must come from data.
"""
import base64
import os

import draw_maps as dmx  # noqa: E402  (same folder; reuses projection, styles and data)

SAT = os.path.join(dmx.VR, "01_SATELLITE_MAPS", "TITAN_WORLD_SATELLITE_001.png")


def main():
    s = dmx.Svg("PROJECT TITAN: ZERO FRONTIER - Labelled Satellite Master Map v1.0",
                "AI satellite image (Higgsfield, generated from the code reference map) + authoritative labels, grid and "
                "landmarks drawn by code from 05_WORLD_DATA | labels are data, not AI text")
    s.header()
    b64 = base64.b64encode(open(SAT, "rb").read()).decode()
    s.add(f'<image x="{dmx.OX}" y="{dmx.OY}" width="{dmx.MAP}" height="{dmx.MAP}" preserveAspectRatio="none" '
          f'href="data:image/png;base64,{b64}"/>')
    dmx.draw_district_outlines(s, labels=False, width=1.0, colour="#ffffff")
    dmx.draw_landmarks(s)
    for d in dmx.SURF:
        r = max(d["rects"], key=lambda r: (r[1] - r[0]) * (r[3] - r[2]))
        cx, cy = dmx.P((r[0] + r[1]) / 2, (r[2] + r[3]) / 2)
        s.add(f'<text x="{cx}" y="{cy - 12}" class="lbl">{d["id"]} {dmx.esc(d["name"])}</text>')
    s.grid()
    s.frame()
    s.scale_north()
    y = s.legend([(dmx.legend_line("#ffffff", 1.2, "7,3"), "District boundary (data)"),
                  (dmx.legend_dot("#c0392b"), "Landmark (index below)")], y=dmx.OY)
    lms = dmx.numbered_landmarks()
    col_w = (dmx.W - (dmx.OX + dmx.MAP + 38)) // 2
    half = (len(lms) + 1) // 2
    for i, lm in enumerate(lms):
        cx = dmx.OX + dmx.MAP + 38 + (i // half) * col_w
        cy = y + 20 + (i % half) * 14.6
        s.add(f'<text x="{cx}" y="{cy}" font-size="10.5" fill="#222">{i + 1:>2}. {dmx.esc(lm["name"][:28])} ({lm["district"]})</text>')
    out = s.save("00_MASTER_WORLD/TITAN_WORLD_MASTER_LABELLED_001")
    png = dmx.try_png(out)
    print("wrote", out, "+ png" if png else "")


if __name__ == "__main__":
    main()
