# PROJECT TITAN: legal free resources for a commercial Roblox game

- Date: 2026-12-01
- Sources: listed as `LIC-xxx` in `02_SOURCE_LIBRARY/sources_blender_assets.csv`
- This is not legal advice. It summarises the published terms as read on 2026-12-01. Re-check a licence on the asset's own page at download time and record it (section 4).

---

## 1. Why Roblox is a special case

Three things make Roblox different from shipping a normal game binary:

1. **Upload grants a licence to Roblox.** Uploading a mesh or texture makes it a Roblox asset, and you grant Roblox a broad licence over uploaded content.
   - The official Terms of Use page (LIC-024) blocked automated fetching this session (Cloudflare 403).
   - Secondary summaries (LIC-025, LIC-026) describe a worldwide, royalty-free, sublicensable licence. One summary says it includes ML training.
   - Before relying on this, **read the current Roblox Terms of Use yourself.**
2. **Uploaded assets are separately addressable.** Each mesh and texture has its own asset ID, and clients download the meshes and textures to render them.
   - Licences that forbid making the asset available "as a stand-alone file" or in a way that lets third parties "extract or access" it (Sketchfab store licence, LIC-007 §2.2; similar wording in Fab and BlenderKit) carry some residual risk. That risk is the same as in any game engine.
   - Keep third-party assets **private**. Never tick "Distribute on Creator Store", and never publish them as Toolbox models.
3. **AI-training clauses.** Some providers forbid using their content to train AI (Textures.com, LIC-017). If Roblox's terms include ML use of uploaded content, those assets conflict. Treat them as **do not upload**.

The safest material is **CC0 / public domain**. It has no attribution duty, no redistribution limit and no sublicensing conflict.

---

## 2. Resource table

Verdict key:
- **GREEN**: safe for commercial Roblox use as-is.
- **AMBER**: usable with the stated conditions.
- **RED**: do not use in TITAN.

| Resource | URL | Licence | Attribution | Commercial | Roblox-upload concerns | Relevance to TITAN | Verdict | Src |
|---|---|---|---|---|---|---|---|---|
| **Poly Haven** (HDRIs, textures, models) | https://polyhaven.com/license | **CC0** | Not required (appreciated) | Yes, "any purpose, including commercial" | None for assets. The site ToS forbids scraping; the **public API** is free for any use, needs a unique User-Agent, and requires a visible credit only if you use the *live API in your product* (not for the assets) | High: PBR ground, plaster, brick, concrete, metal; props | **GREEN** | LIC-001, LIC-002 |
| **ambientCG** (materials, HDRIs, models) | https://docs.ambientcg.com/license/ | **CC0 1.0** | Not required; suggested credit text given | Yes | None | High: tiling PBR sets for atlases and terrain colormaps | **GREEN** | LIC-003 |
| **Kenney** (game kits, incl. Prototype Kit) | https://kenney.nl/support ; https://kenney.nl/assets/prototype-kit | **CC0** | Not required. Don't use the Kenney logo on its own | Yes | None | Medium: greybox and prototype pieces, UI, placeholder props (stylised) | **GREEN** | LIC-004, LIC-005 |
| **OpenGameArt** | https://opengameart.org/content/faq | Per asset: CC0, CC-BY 3/4, CC-BY-SA, OGA-BY, GPL 2/3 and others | Per licence. The FAQ asks for credits in the game | Yes, if you follow each licence | The FAQ warns that GPL, LGPL, CC-BY-SA and CC-BY conflicted with Apple App Store terms and suggests asking the artist. A closed platform like Roblox carries the same risk. **CC0 only** for TITAN; GPL/SA assets **RED** | Low–medium: mostly 2D and audio, some low-poly 3D | **GREEN (CC0 only)** / RED (GPL, SA) | LIC-014 |
| **BlenderKit / "Blendkit"** (rebranded on its own licence page) | https://www.blenderkit.com/docs/licenses/ | Two licences: **Royalty Free** and **CC0**. "Everything you download is available for commercial use" | RF: no author credit needed | Yes | RF forbids "re-sale of the asset in the same form (e.g. ... part of assetpack or game level on a marketplace)". A shipped game is fine. Never put RF assets in Creator Store models or kits. Prefer the **CC0 filter** | High: large Blender-native library; Free plan limits *which* assets you can download, not their licence | **GREEN (CC0)** / **AMBER (RF)** | LIC-006 |
| **Sketchfab** (downloadable models) | https://sketchfab.com/licenses | Free downloads carry the author's **CC** licence (CC0, CC-BY, CC-BY-SA, CC-BY-NC, CC-BY-ND). Purchases use the store licence, **but the Sketchfab Store has closed and sales moved to Fab** | CC-BY requires credit (in-game credits screen) | CC0 / CC-BY yes; NC no | The store licence forbids stand-alone availability and the "promotion of ... weapons or explosives" (check this if TITAN has firearms marketing). CC-BY-SA forces share-alike: RED. CC-BY-NC and CC-BY-ND: RED. Epic stated that CC0/SA/NC/ND models could not migrate to Fab and might lose downloads later; the 2026 status is unconfirmed | Medium: huge variety, very uneven quality and topology; most need retopology for the 20k cap | **AMBER** (CC0, CC-BY with credits) / RED (NC, ND, SA, Editorial) | LIC-007, LIC-008, LIC-011 |
| **Fab** (Epic marketplace, free and paid) | https://www.fab.com/eula | **Fab Standard License** (Personal / Professional tiers, same rights) or **CC-BY**. Some migrated listings may still show the **legacy UE Marketplace License** | Standard: not required. CC-BY: required | Yes, "usage is not limited to Unreal Engine" | Standard: no "resell or redistribute ... on a standalone basis". Keep assets private and inside the game. **Check each listing's licence line:** the legacy UE Marketplace licence is flagged per listing, and historically it was Unreal-only (verify before use). Personal tier covers buyers under $100k gross revenue in the last 12 months | High: Megascans, kits, vegetation | **AMBER** | LIC-009, LIC-010 |
| **Quixel Megascans** | https://quixel.com/ (browse via Fab) | Distributed on Fab under the Fab Standard License. **5 Nov 2026: "We're making the full Quixel Megascans library free on Fab"**, and Quixel asset terms were updated to allow AI training | Not required (Fab Standard) | Yes, any engine (Fab Standard) | Same as Fab. Scans are very dense (up to millions of tris), so plan decimation and baking to fit 20k tris per mesh and 1024 px. Assets claimed before Fab under the old Unreal-only Epic Content License must be **re-downloaded from Fab** to fall under the Standard licence (2024–25 Epic forum statements; re-verify) | High: rocks, cliffs, ground, vegetation (bake to stylised or optimise) | **AMBER** (confirm each item shows "Standard" on Fab) | LIC-012, LIC-013, LIC-023 |
| **Blender Extensions** (add-ons, themes) | https://extensions.blender.org/about/ ; https://extensions.blender.org/terms-of-service/ | Add-ons must be **GPL-3.0-or-later**. Bundled binary assets (images, fonts and similar) must be **CC0** | Code: GPL terms apply only if you redistribute the add-on | Yes | **Tool output** (meshes you generate) isn't the add-on, so the GPL doesn't flow into the game. Bundled assets are CC0. Don't ship add-on code in the game | High: tooling | **GREEN** (as tools) | LIC-015, LIC-016 |
| **Textures.com** | https://www.textures.com/terms-of-use | Proprietary. Free/Indie use is capped at **$150k annual revenue or funding** unless you buy premium credits | Bundled 3D model docs need a credit line (Regular Photos only) | Yes, within limits | "Our Content may never be used to train AI". Special Content (PBR materials, 3D scans, atlas scans, foliage, HDR) "may not be bundled with" models and can't be distributed as stand-alone assets. A Roblox upload is arguably both: it conflicts with Roblox's ML clause and with the separately downloadable asset | Medium | **RED** (Special Content, anything uploaded as a texture) / AMBER at most for Regular Photos (avoid) | LIC-017 |
| **Sverchok** (GitHub) | https://github.com/nortikin/sverchok | **GPL-3.0** | n/a | Yes, as a tool | Output geometry is yours; don't ship the code. Actively maintained (last push 2026-12-01). Check the Blender 5.2 compatibility of the current master before adopting | Medium: parametric node toolkit (facades, roads), overlaps with GN | **GREEN** (tool) | LIC-018 |
| **Buildify** (Pavel Oliva, GN building library) | https://paveloliva.gumroad.com/l/buildify | Pay-what-you-want ($0+). **No licence text found** on the product page | Unknown | Not stated | The page says "Make sure to use Blender version 3.2", and no newer release was found (2022 release). The demo kits are Megascans (Unreal-only at that time) and are not included. Unclear licence plus untested on 5.2 | Medium: concept is a good reference for TITAN's own GN facade system | **AMBER/RED**: use only as a study reference, or get written permission | LIC-019, LIC-020 |
| **SceneCity** (Arnaud Couturier) | https://couturier-arnaud.gumroad.com/l/scenecity | Paid ($39 at access). **Standard:** "any purpose, including commercially, royalty-free, except selling / redistributing the included assets by themselves or in your own products (games are ok)". An "Asset redistribution" licence also exists | Not required | Yes (games explicitly OK) | Paid, and needs 12 GB RAM; the latest public release found is 1.x with v2 "in development". Roads and city layout are useful, but its Megascans integration ties into Megascans licensing | Medium: road networks and city blocks | **AMBER** (paid; confirm the 5.2 compatibility first) | LIC-021 |
| **Roblox Blender plugin** | https://github.com/Roblox/roblox-blender-plugin | **MIT** | n/a | Yes | Uses Open Cloud to upload from Blender. Last push 2026-04-20; check 5.2 compatibility | Medium: could skip the GUI importer (the project hit GUI import stalls) | **GREEN** (tool) | BLD-060 |
| **Blender itself** | https://www.blender.org/about/license/ | GPL (program) | n/a | Yes | Blender's licence page could not be fetched this session (403). The common understanding that output you create is yours and not GPL-bound must be **re-verified on that page** | Core tool | **GREEN** (re-verify statement) | LIC-022 |
| **Khronos glTF-Blender-IO** | https://github.com/KhronosGroup/glTF-Blender-IO | **Apache-2.0** | n/a | Yes | Tool only (bundled with Blender) | Core exporter | **GREEN** | BLD-043 |

---

## 3. Flags: not allowed or risky for a commercial Roblox game

1. **Any CC-BY-NC asset** (Sketchfab, OpenGameArt and others): non-commercial only. TITAN is commercial. **RED.**
2. **CC-BY-ND**: no derivatives, yet every asset will be decimated, retextured and re-UVed. **RED.**
3. **CC-BY-SA and GPL art**: share-alike/copyleft would have to apply to the derived assets on a closed platform. **RED.**
4. **Sketchfab "Editorial"** licences: no commercial use. **RED.**
5. **Textures.com Special Content and AI clause**: it conflicts with uploading to a platform whose terms reportedly allow ML use. **RED.**
6. **Fab listings still under the legacy UE Marketplace License**: historically Unreal Engine only. **RED unless the listing says Standard or CC-BY.**
7. **Pre-Fab Megascans downloads** (Bridge / Quixel.com era): covered by the old Epic Content License (Unreal-only). **Re-acquire on Fab** before use.
8. **Buildify**: no licence text published. Don't redistribute its .blend or node groups inside TITAN deliverables without permission.
9. **Third-party assets in public Roblox Creator Store / Toolbox models**: this breaks the "no standalone redistribution" clauses (BlenderKit RF, Fab Standard, Sketchfab store, SceneCity Standard). Keep the place's models private.
10. **Logos and trademarks** in scans (signage, brand decals in photo textures) are not covered by CC0 copyright waivers. Remove them.

---

## 4. Recommendation

**Tier 1: default sources (CC0, no paperwork):**
- **Poly Haven** and **ambientCG** for all tiling PBR materials and HDRI references.
- **Kenney** for greybox and prototype pieces.
- **BlenderKit with the CC0 filter**.
- **OpenGameArt CC0 only**.

Bake or atlas these into TITAN's own 1024 px module atlases (BLENDER_PIPELINE_RESEARCH.md §10). Atlasing also means the uploaded texture is a TITAN derivative, not the raw source file.

**Tier 2: allowed with a ledger entry:**
- **Fab Standard / Megascans** (free again since 2026-11-05) for rocks, cliffs and vegetation. Confirm "Standard" on each listing and keep the assets private.
- **BlenderKit Royalty Free**.
- **Sketchfab CC-BY**, with a credits screen.
- **SceneCity**, as a paid tool whose assets are explicitly OK in games.

**Tools (GPL/MIT/Apache, output is ours):** Blender, the glTF exporter, Sverchok, Blender Extensions, the Roblox Blender plugin.

**Avoid:** Textures.com, NC/ND/SA/Editorial assets, legacy UE Marketplace or pre-Fab Megascans files, and Buildify (until its licence is clarified).

**Process (make it enforceable):**
1. Every third-party ID in Blender gets `asset_mark()` plus `asset_data.license`, `asset_data.copyright`, `asset_data.author` and `asset_data.description` (source URL). The 5.2 API has these fields (BLD-020).
2. The export validator (BLENDER_PIPELINE_RESEARCH.md §15) refuses to export any object whose material images or linked IDs lack a licence value in the allow-list {`CC0-1.0`, `Fab-Standard`, `BlenderKit-RF`, `CC-BY-4.0`, `CC-BY-3.0`, `TITAN-original`}.
3. Keep `07_ASSET_DATABASE/asset_licences.csv` (asset id, source URL, licence, attribution text, download date, Roblox asset ids). The credits screen is generated from the CC-BY rows.
4. Before launch, read the current Roblox Terms of Use (user-content licence and IP sections) and get a legal review for any Tier 2 asset.
