# KNOWN ISSUES / OPEN QUESTIONS

| Id | Issue | Impact | How to resolve | Owner |
|---|---|---|---|---|
| KI-001 | Importer axis: BLACKLINE contract says Blender (x,y,z) -> Roblox (-x,z,y) (a 180 degree turn); gem docs say (x,z,-y). The PoC wall is symmetric so cannot show it. | Every placed asset could face backwards | Studio test S01 with an asymmetric probe; encode IMPORT_TURN in the placer | main session (Studio) |
| KI-002 | Importer metre factor: gem docs disagree (3.57x vs 3.28x). TITAN exports in studs to sidestep it. | Wrong scale if the importer rescales | S01: measure the PoC wall (expect 14.28 x 11.42 x 0.71 studs) | main session |
| KI-003 | Float precision at the map edge (14,280 studs) and corners (~20,200); community reports jitter from ~10k, earlier when scoped | Scoped combat at the edges | S02 probes; fallback = smaller stud factor for TITAN (D-009) | main session |
| KI-004 | Voxel terrain over 64 km2 may exceed the 100 MB place cap | Terrain approach | S03/S04 measurements (D-015) | main session |
| KI-005 | SLIM requires a published place with Team Create to test | Far-LOD plan | S11 | main session |
| KI-006 | Terrain field is a v0 blockout (IDW + noise); small terraces at district edges, escarpment softer than 170 m in places | Visual only at blockout | Refine in Blender phase 2 (cliff meshes on TF_ASHFALL_ESCARPMENT) | builder |
| KI-007 | AI image #1 (illustrated master map) has wrong labels; #3/#4/#7/#25 show towers resembling real landmarks | Misleading if used for names / shapes | Use TITAN_WORLD_MASTER_LABELLED_001 / CODE_001 for names; model original silhouettes | all |
| KI-008 | Whether glTF extras survive Roblox import as attributes is unverified; Draco support unverified (kept off) | Metadata path | Placement JSON is the metadata path; test extras in S01 | main session |
| KI-009 | `03_GAME_ANALYSIS`: Fortnite, GTA V, Tarkov, Hell Let Loose, Wildlands map sizes not sourced; three official pages known only from search excerpts | Research completeness | Re-fetch before quoting | research |
| KI-010 | Roblox Terms of Use / licence over uploaded content not read directly (bot wall) | Asset licensing | Owner reads the Terms before launch | owner |
