# BLACKLINE | Breakwater team handoff

Updated December 13, 2026. Continue on `codex/hq-cosmetics` in `pixelbuyte/rob_stud`. The last confirmed GitHub commit before this checkpoint was `47612e03fc519c9fcd4741ecdddf410c8e030990`. Check local and remote history before syncing. This project uses Rojo. Keep the newer local Studio scripts when reconciling with the branch.

## Latest shop checkpoint

The working Git checkout is local at C:/Users/darkr/.codex/blackline-hq-integration-1213. The OneDrive project folder and Claude's Downloads folder are separate. The Downloads checkpoint needs to be transferred to use on a different machine.

Open BLACKLINE-Shop-Preview.rbxl locally for UI checks, press Play, enter HQ and choose Shop. The preview was built from the local file plus targeted patches, including the results banner. It reloaded in Lune and ten scripts compiled. Lune warned about Terrain.VoxelGridAssetContentMap, so do not use this copy as a map source. The original Studio session was tested in memory with the shop patch. The new preview file still needs a Studio run. Do not replace the local place with the branch wholesale.

Tested on the original local Studio client via HQScreen.openShop("Shop"). All four tabs and portraits changed selection. Review Item opened Armory, B restored Cairn, Escape dismissed the storefront and opened the Roblox menu. Shop heroes are procedural placeholders. The local preview only includes the catalog and UI, not the Breakwater match logic. The branch also offers Sets when FeaturedScreen is present. Next test from the HQ button on two clients, then verify persistence, real rigs, phone layout and the end-of-match overlay.

## Resume here

1. Read AGENTS.md and TEAM_LOG.md. TEAM_PLAN.md was missing from the integration checkout. Only the integration lead should operate Git and Studio. Keep work local to a test place. No publishing, Robux, purchases, new products or changes to `docs/blackline/progress/stats.json`.
2. Recover this checkpoint from the working checkout or the incremental Git bundle. A new account cannot rely on chat history to recover local files. Work from a clean checkout of the confirmed branch base or a descendant. Use the following from a clean branch in an existing clone with that base. Adjust the bundle path if needed.

```powershell
git status --short --branch
git bundle verify "$env:USERPROFILE/Downloads/BLACKLINE-Shop.bundle"
git fetch "$env:USERPROFILE/Downloads/BLACKLINE-Shop.bundle" refs/heads/codex/hq-cosmetics
git log --oneline HEAD..FETCH_HEAD
git merge --ff-only FETCH_HEAD
```

If histories diverged, keep both histories and reconcile on a separate codex branch. Never force push. Check `git status` and push the reviewed checkpoint to `codex/hq-cosmetics` with the team's authenticated Git client.
3. Claude delivered four movement GLBs. BLACKLINE-Companions.html embeds the models. The selector check counted 15 named clips across the four companions. Inspect skinning and animation playback before Studio import.
4. Test the actual rigs in a disposable local copy. The live game has not been updated. The standalone practice place uses procedural stand-ins and practice targets. The HTML viewer embeds GLBs and still renders. Use the Render button to view the artist’s image. Neither replaces testing the integrated place.

## What changed

| Companion | Credits | Suggested Robux only | Skills |
|---|---:|---:|---|
| Aerie | 6,000 | 149 | Ride, vision, lift and slam |
| Buoy | 5,000 | 119 | Scan, rooftop climb, temporary rope ladder |
| Brineback | 6,500 | 169 | Poison aura, forward crystal stomp, close death burst |
| Cairn | 8,500 | 249 | Charge and bite, horn bonus at level 2, automatic or manual violet gaze |

The shop purchases an HQ cosmetic in the Charm slot. Wild companions can be tamed independently in Breakwater. There is one wild instance of each species and one active bond per player. Three lives apply per player per species per match. The third defeat locks that species for that player until round reset. Aerie has one flight per bond and Buoy returns to patrol after its ladder expires. Approach Aerie to hold E for the ride or F for the slam. With Cairn bonded, E toggles automatic/manual gaze and F requests a shot at a nearby eligible target. Manual mode controls the trigger, not free steering.

Active bonding grants 10 XP per 10 seconds up to 90. Level 2 starts at 30, level 3 at 90. The server stores petXP, validates imported XP, and mirrors it in player attributes. Shop B and Escape go back, C opens the cart. Roblox can also open its own menu on Escape. Results have a short banner for level-ups, gold at multiples of five, and reduced-motion support. Robux prices are design proposals only. Starter Pack 3744670184 and Season Premium Pass 3744670194 remain reserved for their original purposes.

## Verification and remaining work

5. Lune compiled 266 Luau files. Run `lune run tools/blackline/hq-smoke.luau` and `lune run tools/blackline/wildlife-smoke.luau`. Both passed including buying and equipping all four with 26,000 test credits, duplicate rejection, level boundaries, cooldowns, flight and cancellation.
6. The isolated Studio playtest passed landing, rope cleanup, 90 XP, manual gaze, damage events and fourth-life rejection. Rerun `node tools/studio/check-companions.mjs` during a single local Play session. The fixture uses a WorldModel, simulated actors and stubbed persistence and damage. Client UI checks verified milestone 5, milestone 10, duplicate suppression and cleanup in an unattached frame. Still needed are a visual check on desktop and phone, two real clients, save/rejoin and cross-round tests. Confirm no lingering anchors, prompts, cooldowns or duplicate debits.
7. The safe local practice generator is `lune run tools/blackline/companion-preview.luau new-preview.rbxl`. It creates a new file and refuses to overwrite. Controls and target damage are simulations. It does not grant currency or save progress. The 3D viewer generator accepts a creature export folder, an extracted @google/model-viewer 4.1.0 package and an HTML output path. It includes only rigged GLBs with named clips.
8. Final rig integration remains. Match PrimaryPart, pivot and facing, remove Aerie's perch for flight, connect skinned clips and verify scale, colors and joints. The current template lookup uses ServerStorage/PortFauna. The current fallback animations use named parts. Do not assume imported bones automatically follow them.
9. Match the supplied stylized roster. For maps use Ember Isle's layout, terrain and asset separation as a reference. The linked Ashwater plan tests one coast road, shipyard, pier, island and bridge route before decorative details. Breakwater is a separate prototype. Check terrain restoration on map swap, existing swimming, drivable cars and breakable scenery before wider testing. Rigged models, concept art and Studio-only data are not in the Git bundle.
10. Keep dragon changes on hold. Four missing modules and related controller/config were recovered to local files. Compare with the current place before merging. The six HQ assets still need Studio import, interaction wiring and verification. Check two-client gestures, banners and repeat purchases. Saved loadouts, pass polish and broader system work remain separate. Outfits, ranked, parties and crafting are deferred.
