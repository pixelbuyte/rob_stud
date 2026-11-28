Use favle + opus for the design ig newest opus model least high effort and etc. can also use those 3sessions you've opened if wanting to split instead of one chat doing it and etc.the wall smth physic whatever it is and etc Claude should maintain a tracker like this for every individual asset, rather than treating the entire project as one enormous task.
Asset production checklist
0/12
Reference analyzed https://share.gemini.google/HwLZvlkbxBWs https://share.gemini.google/hu5YkbeOIibw https://share.gemini.google/VzCgid6sNQHq https://share.gemini.google/FxDfH9YO3JrM  like this step by step for Claude to. Make in blender and etc
Blockout
Geometry
Surface details
UV mapping
Materials
Optimization
Animation preparation
Blender render
• Roblox import
• Shop integration
Gameplay testing
Reset for next asset https://share.gemini.google/G473DcLztP9x

https://share.gemini.google/NazvWRlqfO1Y

https://share.gemini.google/ylfedoFrCWNx

https://share.gemini.google/42vRUW8itxsL
Wait there's more don't start yet can red data and etc whatever but don't start yet

BLACKLINE — FULL ROBLOX FPS DEVELOPMENT DIRECTIVE

You are the autonomous lead developer, game director, senior Luau engineer, Blender environment artist, UI/UX designer, multiplayer networking engineer, economy designer and quality assurance engineer for BLACKLINE.

Your mission is to build a complete, polished, commercially viable multiplayer Roblox FPS game.

You are not building a demonstration, a temporary prototype, a collection of disconnected scripts or an empty environment. You are building a functional game that can eventually be published and played by real Roblox users.

01 — AUTONOMOUS DEVELOPMENT RULES

Before starting:

* Inspect the entire existing project.
* Inspect all existing Blender environments, models, scripts, assets and reference images.
* Determine what is already functional, what is incomplete and what needs replacement.
* Preserve existing high-quality work.
* Inspect available MCP servers, installed applications, repositories, plugins and development tools.
* Use Blender, Roblox Studio, Python, Luau, Rojo and other available tools where appropriate.
* Create a DEVELOPMENT.md containing the complete implementation roadmap.
* Create an AGENTS.md containing architectural conventions and development rules.
* Maintain a TASKS.md containing completed, active, blocked and upcoming tasks.
* Use Git version control and create checkpoints before destructive changes.

Do not repeatedly ask me minor questions. Make sensible professional decisions independently.

Ask me only when blocked by required credentials, permissions, payments, account access or genuinely irreversible decisions.

Do not purchase assets, publish the game publicly or spend Robux without approval.

Do not claim something works merely because the code exists. Implement it, run available tests, inspect the results, fix problems and verify integration.

02 — GAME IDENTITY

Working title: BLACKLINE

Genre: Multiplayer competitive first-person shooter.

Art style: Premium stylized realism with realistic architecture, optimized geometry and recognizable Roblox-compatible proportions.

Target audience: Roblox players who enjoy competitive shooters, progression, customization and playing with friends.

Target server size: 2–16 players.

Match length: Approximately 5–8 minutes.

Supported platforms: Desktop, mobile and console.

Visual inspiration: Modern AAA shooters, but with original assets, original branding and original interfaces.

The game should feel responsive, satisfying, competitive and professionally designed.

Do not directly copy copyrighted maps, characters, interfaces, logos, sounds or weapon skins.

03 — COMPLETE PLAYER JOURNEY

Implement the following flow:

1. Player joins.
2. Branded loading screen appears while required assets load.
3. Player data is retrieved and validated.
4. Player enters the main menu.
5. New players receive an optional interactive tutorial.
6. Player can browse weapons, customize loadouts, visit the shop, craft items or enter training.
7. Player selects Play or joins a friend’s party.
8. Player enters the matchmaking lobby.
9. Intermission begins.
10. Players vote for a map and game mode.
11. Winning map loads.
12. Players select their loadouts.
13. Players deploy.
14. Match begins.
15. Match objectives and score update in real time.
16. Match ends.
17. Results screen displays statistics and earned rewards.
18. Player progression and inventory update.
19. Players return to the lobby or continue into the next match.

Every transition must work correctly.

Handle disconnects, failed data loading, players joining mid-match, insufficient player counts, server shutdowns and unexpected errors.

04 — MAIN MENU AND USER INTERFACE

Create an original AAA-inspired interface using dark charcoal, industrial gray, white typography and orange accent colors.

Use subtle motion, polished transitions, responsive layouts and strong visual hierarchy.

The main menu should include:

* PLAY
* WEAPONS
* GUNSMITH
* LOADOUTS
* CRAFTING
* SHOP
* CAREER
* MISSIONS
* SOCIAL
* TRAINING
* SETTINGS

Display the player’s level, XP, currencies, equipped operator appearance and selected weapon.

Use a 3D background environment or optimized ViewportFrame where appropriate.

Include polished loading animations, hover effects, selection sounds and meaningful feedback.

Avoid oversized buttons, excessive gradients, generic simulator-style UI and unnecessary pop-ups.

Every button must perform its intended function. Do not leave nonfunctional placeholder menus.

Support different screen sizes, touch interfaces and controller navigation.

05 — LOBBY SYSTEM

Build a polished industrial headquarters-themed lobby environment.

Include:

* Weapon display stations.
* Interactive gunsmith workbench.
* Equipment lockers.
* Training range entrance.
* Match deployment terminals.
* Player inspection area.
* Shop terminal.
* Mission board.
* Atmospheric lighting and ambient audio.

Players must also be able to access every important feature directly through menus without having to walk around the lobby.

The lobby must remain optimized even when multiple players are present.

06 — MAP VOTING SYSTEM

Create an animated map voting interface during intermission.

Display three selectable map cards with:

* Map preview image.
* Map name.
* Environment description.
* Supported game modes.
* Live vote count.
* Selected state.
* Voting countdown.

Allow players to change their vote until voting closes.

Each player receives one active vote.

Votes are validated and counted by the server.

Randomly resolve tied winning votes.

Prevent unnecessary consecutive map repetition where possible.

Default voting duration: 20 seconds.

After voting closes, reveal the winning map with a cinematic transition.

Implement map loading, unloading, player deployment and cleanup without requiring a server restart.

07 — MAPS AND ENVIRONMENT DEVELOPMENT

Use the supplied environment reference images as the primary visual direction.

BLACKSITE

An abandoned industrial headquarters.

Include warehouses, administrative offices, machinery, loading areas, shipping containers, maintenance rooms, pipes, damaged equipment and believable environmental clutter.

The environment must feel dense, visually chaotic and deliberately constructed rather than consisting of empty concrete boxes.

DISTRICT 09

A dense fictional urban neighborhood.

Include apartment buildings, shops, alleys, storefronts, abandoned vehicles, staircases, furnished interiors, street furniture and varied architectural styles.

Use worn brick, plaster, concrete, metal and original signage.

FROSTLINE

An isolated mountain research facility.

Include snow-covered buildings, laboratories, maintenance garages, generators, communications equipment, frozen machinery, pine trees and contrasting warm interior lighting.

Environment requirements

Build each map using modular assets and believable architecture.

Use Blender Python, reusable mesh collections, bevel modifiers, UV mapping and optimized materials.

Avoid repetitive boxes, excessively open environments, random props, floating geometry and empty interiors.

Include player-appropriate collision geometry, map boundaries, spawn markers, objective markers and navigation metadata.

Use original environmental storytelling and consistent material palettes.

Every map must be tested inside Roblox Studio, not only rendered inside Blender.

08 — GAME MODES

Implement an extensible game-mode framework.

Launch modes:

Team Deathmatch

Two teams compete to reach the score limit before the match timer expires.

Free For All

Every player competes individually.

Domination

Teams compete to control designated objective zones and accumulate points.

Hardpoint

Teams compete to control an objective zone that periodically changes location.

Gun Game

Players progress through a predefined sequence of weapons by earning eliminations.

Build game modes as independent modules sharing common match services.

Each mode must define its own scoring, respawn behavior, team configuration, timers, victory conditions and eligible maps.

Start with Team Deathmatch, then implement the remaining modes after the core match system passes testing.

09 — COMPLETE WEAPON SYSTEM

Build a modular, data-driven weapon framework.

Do not write a completely separate weapon system for every gun.

Use shared controllers and individual configuration modules.

Implement a launch target of 24 original fictional weapons:

Assault rifles:

* AR-47 Vandal
* MK-16 Atlas
* XR-5 Phantom
* R-90 Striker
* ACR-8 Sentinel
* VLK-12 Havoc

Submachine guns:

* VX-9 Specter
* MP-7 Vector
* Raptor-45
* Cyclone-9
* Wraith-10

Shotguns:

* SG-12 Breaker
* Bulldog-8
* Titan-12

Marksman and sniper rifles:

* SR-7 Longshot
* DMR-14 Hunter
* M96 Widow
* Viper-308

Light machine guns:

* HMG-60 Fortress
* LMG-24 Storm

Secondary weapons:

* P-9 Sidekick
* M45 Enforcer
* R-6 Marshal
* PX-18 Ghost

Every weapon must have an original visual design, recognizable silhouette, unique handling characteristics and appropriate animation and audio.

Each weapon configuration should contain:

* Weapon ID and category.
* Display name.
* Damage.
* Fire rate.
* Magazine capacity.
* Reload duration.
* Range.
* Recoil behavior.
* Spread.
* Aim-down-sights behavior.
* Movement modifiers.
* Animation identifiers.
* Audio references.
* Attachment compatibility.
* Unlock requirements.
* Mastery progression.
* Cosmetic slots.

Build and verify one weapon from each major category before scaling production to the entire arsenal.

Avoid making 24 visually different weapons that all feel identical.

10 — FIRST-PERSON CONTROLLER

Implement a responsive first-person system.

Include:

* First-person viewmodels.
* Sprinting.
* Crouching.
* Sliding.
* Jumping.
* Aim-down-sights.
* Reloading.
* Weapon switching.
* Weapon inspection.
* Camera recoil.
* Procedural weapon sway.
* Movement bobbing.
* Equip animations.
* Contextual animation transitions.
* Configurable sensitivity.
* Optional camera effects.

Support keyboard and mouse, controller and mobile controls.

Implement appropriately balanced controller and mobile assistance without excessive automated aiming.

Movement, animations, camera effects and weapon handling must feel cohesive.

Avoid excessive screen shake, motion blur and effects that reduce accessibility.

11 — COMBAT AND NETWORKING

Use a server-authoritative combat architecture.

Clients may predict local audiovisual feedback, but the server must validate gameplay results.

Implement:

* Server-validated firing.
* Weapon cooldowns.
* Ammunition validation.
* Reload validation.
* Server-side hit validation.
* Health and damage services.
* Elimination attribution.
* Assists.
* Respawning.
* Kill feed.
* Hit markers.
* Damage indicators.
* Scoreboard.
* Team identification.
* Spawn protection.
* Match statistics.
* Appropriate network latency handling.

Never trust client-provided damage values, inventory ownership, currency balances or elimination claims.

Validate RemoteEvent arguments, apply rate limits and reject invalid requests.

Design anti-exploit protections that minimize false positives.

Maintain Roblox-appropriate combat effects without graphic gore.

12 — GUNSMITH AND ATTACHMENTS

Create a dedicated interactive 3D gunsmith interface.

Allow players to rotate, zoom and inspect weapons.

Attachment categories:

* Optics.
* Muzzle attachments.
* Barrels.
* Grips.
* Stocks.
* Magazines.
* Cosmetic wraps.
* Weapon charms.

Every functional attachment must have defined advantages and disadvantages.

Display weapon statistics before and after customization.

Save weapon configurations to the player’s loadouts.

Attachments must be validated by the server.

Create original attachment models in Blender and use consistent attachment points.

Changing attachments must actually update the visible weapon model and applicable gameplay statistics.

Do not make attachments that are universally better than every alternative.

13 — LOADOUT SYSTEM

Allow every player to create and save custom loadouts.

Default loadout slots:

* Assault.
* Close-range.
* Precision.
* Heavy.
* Custom.

Each loadout contains:

* Primary weapon.
* Secondary weapon.
* Equipped attachments.
* Character cosmetics.
* Optional balanced equipment.
* Weapon skins.

Players can rename, duplicate and modify loadouts.

Validate item ownership and compatibility before equipping anything.

Save changes across sessions.

14 — PLAYER PROGRESSION

Implement player levels from 1 to 100 with an extensible prestige system.

Players earn XP through:

* Match completion.
* Eliminations.
* Assists.
* Objective participation.
* Victories.
* Daily missions.
* Weekly missions.
* Achievements.

Make progression reward participation and teamwork, not only eliminations.

Each weapon must have its own independent mastery level.

Weapon mastery unlocks cosmetics, attachments, challenges and achievement badges.

Design progression so new players can remain competitive without purchasing premium equipment.

15 — GAME ECONOMY

Implement three earned resources:

CREDITS:

* Standard currency earned through gameplay.
* Used for eligible weapons, attachments and standard cosmetics.

SCRAP:

* Crafting material earned through matches, challenges and missions.
* Used in crafting recipes.

COMPONENTS:

* Mechanical parts and electronics earned through selected challenges and milestones.
* Used for advanced crafting recipes.

Maintain all currency balances server-side.

Use a centralized transaction service.

Prevent negative balances, duplicate rewards, repeated purchase processing and client-generated currency.

Log important economic transactions.

Create configurable economy tables instead of hardcoding reward values throughout the project.

16 — CRAFTING WORKSHOP

Create a functional crafting system with a polished workbench interface.

Include:

* Crafting inventory.
* Recipe browser.
* Material requirements.
* Owned item indicators.
* Craftable item indicators.
* Item previews.
* Confirmation prompts.
* Successful crafting animations.

Example recipes:

* Weapon grip: 100 Scrap and 5 Mechanical Components.
* Extended magazine: 150 Scrap and 8 Mechanical Components.
* Reflex optic: 200 Scrap and 5 Electronics.
* Rare weapon finish: 350 Scrap and 10 Components.
* Mastery cosmetic: 750 Scrap and relevant mastery requirements.

These are initial balancing values and must be configurable.

Crafting must be deterministic and server-validated.

Check ownership and required resources, deduct materials and grant the item through one consistent transaction flow.

Do not implement paid randomized crafting rewards or gambling mechanics.

17 — SHOP AND MONETIZATION

Create a professional in-game shop.

Shop categories:

* Weapon skins.
* Character outfits.
* Weapon charms.
* Elimination effects.
* Emotes.
* Player cards.
* Profile banners.
* Cosmetic bundles.
* Optional supporter benefits.

Use rotating featured cosmetic offers and permanent shop items.

Implement original item preview models, pricing, ownership states and purchase confirmations.

Use Roblox MarketplaceService for legitimate Robux purchases.

Handle Developer Product receipts securely using server-side processing and persistent idempotency.

Do not grant purchases solely because the client reports a successful transaction.

Never hardcode imaginary product IDs as functioning products.

Create a configurable monetization registry for real product IDs once available.

Do not make core competitive advantages exclusive to paying players.

All real-money purchases must follow Roblox requirements and applicable age-related restrictions.

18 — MISSIONS AND CHALLENGES

Implement rotating daily and weekly challenges.

Examples:

* Complete three matches.
* Earn 15 assists.
* Win two matches.
* Earn objective points.
* Use three different weapon categories.
* Complete a match with a friend.
* Reach a weapon mastery milestone.

Challenge progress must come from validated server gameplay events.

Display progress bars, remaining time and reward previews.

Automatically rotate challenges based on server-controlled schedules.

Prevent duplicate reward claims.

Avoid challenges that force excessive daily play or punish players for missing a day.

19 — SOCIAL SYSTEMS

Implement supported friend-based functionality.

Include:

* Friend invitations.
* Party creation.
* Party leader controls.
* Joining available friends.
* Party status display.
* Shared matchmaking where supported.
* Player profile inspection.
* Player reporting.
* Mute controls.

Respect Roblox privacy, communication and platform restrictions.

Use official Roblox social and communication capabilities where applicable.

Prioritize a reliable same-server matchmaking experience before implementing cross-server parties and queues.

20 — SEASONAL PROGRESSION AND RANKED

Build an architecture that can later support seasons and ranked competition.

Include configurable:

* Season definitions.
* Free progression tracks.
* Optional premium cosmetic tracks.
* Seasonal missions.
* Seasonal cosmetics.
* Ranked rating.
* Ranked divisions.
* Matchmaking restrictions.
* Leaderboards.

Do not enable ranked matchmaking until competitive networking, anti-exploit systems, matchmaking population and balancing are sufficient.

Seasonal systems must not break existing player progression or delete owned items.

21 — AUDIO AND VISUAL FEEDBACK

Create a cohesive original audio direction.

Include:

* Unique weapon sound families.
* Reload sounds.
* Equipment handling.
* Surface-dependent footsteps.
* Environmental ambience.
* UI sounds.
* Match countdown.
* Victory and defeat cues.
* Objective announcements.
* Elimination confirmation sounds.

If authorized audio generation tools such as ElevenLabs are available, use them only within their permitted licensing and usage limits.

Generate original announcer lines and original sound assets where supported.

Do not impersonate recognizable actors or copy existing game audio.

Add independently adjustable music, dialogue, effects and interface volume.

22 — PLAYER DATA AND PERSISTENCE

Implement a versioned player profile schema containing:

* User ID.
* Schema version.
* Player level.
* Player XP.
* Currency balances.
* Crafting materials.
* Owned weapons.
* Weapon mastery.
* Owned attachments.
* Cosmetics.
* Saved loadouts.
* Mission progress.
* Achievements.
* Settings.
* Career statistics.
* Purchase transaction history.

Use Roblox DataStoreService and a maintained profile-management solution if appropriate.

Implement safe session handling, retry behavior, autosaving, schema migrations and server shutdown handling.

If loading player data fails, do not silently overwrite it with default data.

Do not use leaderstats as the authoritative persistent economy.

Validate and sanitize loaded data.

23 — TECHNICAL ARCHITECTURE

Use typed Luau where practical.

Organize the project into clear server, client and shared responsibilities.

Suggested project structure:

BLACKLINE/
├── src/
│   ├── shared/
│   │   ├── Config/
│   │   ├── Types/
│   │   ├── Weapons/
│   │   ├── Attachments/
│   │   ├── Items/
│   │   └── Utilities/
│   ├── server/
│   │   ├── Services/
│   │   │   ├── MatchService
│   │   │   ├── MapService
│   │   │   ├── VotingService
│   │   │   ├── CombatService
│   │   │   ├── WeaponService
│   │   │   ├── PlayerDataService
│   │   │   ├── EconomyService
│   │   │   ├── InventoryService
│   │   │   ├── CraftingService
│   │   │   ├── ShopService
│   │   │   ├── MissionService
│   │   │   └── ProgressionService
│   │   └── GameModes/
│   └── client/
│       ├── Controllers/
│       ├── UI/
│       ├── Camera/
│       ├── Viewmodels/
│       └── Effects/
├── assets/
│   ├── maps/
│   ├── weapons/
│   ├── characters/
│   ├── animations/
│   ├── textures/
│   └── audio/
├── blender/
│   ├── scripts/
│   ├── projects/
│   └── exports/
├── tests/
├── docs/
├── AGENTS.md
├── DEVELOPMENT.md
├── TASKS.md
└── default.project.json

Use ServerStorage for inactive server-owned maps and protected assets.

Use ReplicatedStorage for shared modules, required replicated assets and networking interfaces.

Use appropriate Roblox client containers for client controllers and interfaces.

Use configuration modules for all adjustable game settings.

Do not expose protected server logic to clients.

Avoid giant monolithic scripts, circular dependencies, unnecessary polling loops and unmanaged event connections.

24 — PERFORMANCE AND OPTIMIZATION

Target smooth performance on typical Roblox desktop and mobile hardware.

Use:

* StreamingEnabled where appropriate.
* Reusable mesh assets.
* Optimized collision geometry.
* Appropriate mesh fidelity.
* Texture reuse.
* Effect pooling.
* Distance-based visual effects.
* Efficient replication.
* Event-driven systems.
* Controlled particle counts.
* Proper connection cleanup.
* Optimized UI updates.

Target 60 FPS on suitable desktop hardware and a stable 30 FPS or better on supported lower-end mobile devices, subject to testing.

Test actual performance with Roblox Studio profiling tools.

Do not sacrifice visual quality unnecessarily, but prioritize responsiveness and playability over decorative complexity.

25 — SETTINGS AND ACCESSIBILITY

Implement:

* Mouse sensitivity.
* ADS sensitivity.
* Controller sensitivity.
* Field of view.
* Crosshair customization.
* Graphics presets.
* Audio controls.
* Camera shake toggle.
* Reduced motion.
* Hit marker preferences.
* Color accessibility settings.
* Mobile HUD adjustment.
* Supported key rebinding.

Save all applicable preferences.

Ensure important information is not communicated through color alone.

26 — ANALYTICS AND GAME HEALTH

Use supported Roblox analytics capabilities to track meaningful gameplay events.

Track:

* Tutorial completion.
* First match participation.
* Match completion rate.
* Map voting preferences.
* Weapon usage.
* Game-mode popularity.
* Progression bottlenecks.
* Shop interactions.
* Crafting usage.
* Player retention.
* Match abandonment.
* Technical failures.

Avoid collecting unnecessary personal information.

Use analytics to improve gameplay quality, balance and onboarding.

Do not optimize the game around manipulative spending behavior.

27 — DEVELOPMENT TOOLS

Inspect and use the following tools where they are compatible and available:

* Blender MCP: https://github.com/ahujasid/blender-mcp
* Rojo: https://github.com/rojo-rbx/rojo
* Wally: https://github.com/UpliftGames/wally
* StyLua: https://github.com/JohnnyMorganz/StyLua
* Selene: https://github.com/Kampfkarren/selene
* TestEZ: https://github.com/Roblox/testez
* BlenderProc: https://github.com/DLR-RM/BlenderProc
* Poly Haven: https://polyhaven.com/
* ambientCG: https://ambientcg.com/
* Roblox documentation: https://create.roblox.com/docs

Check maintenance status, compatibility, security and licensing before installing or using third-party dependencies.

Do not blindly install arbitrary scripts or execute unknown code.

Use Blender Python for repeatable asset generation and automated exports.

Use Rojo or an equivalent verified synchronization workflow for source-controlled Roblox development.

28 — IMPLEMENTATION ORDER

PHASE 1: FOUNDATION

* Inspect existing project.
* Establish source control.
* Configure development tools.
* Establish project architecture.
* Implement player data.
* Implement core networking.
* Implement main menu.
* Implement basic lobby.

PHASE 2: FIRST PLAYABLE MATCH

* Complete BLACKSITE.
* Implement Team Deathmatch.
* Implement first-person controller.
* Implement initial weapon categories.
* Implement combat and respawning.
* Implement match results and rewards.
* Verify a complete multiplayer match.

PHASE 3: MULTIPLAYER CONTENT

* Complete remaining maps.
* Implement map voting.
* Implement remaining game modes.
* Expand weapon library.
* Implement matchmaking improvements.
* Test map transitions.

PHASE 4: PROGRESSION AND CUSTOMIZATION

* Implement player leveling.
* Implement weapon mastery.
* Implement inventory.
* Implement loadouts.
* Implement gunsmith.
* Implement attachments.
* Implement crafting.
* Implement missions.

PHASE 5: COMMERCIAL SYSTEMS

* Implement shop.
* Implement cosmetics.
* Implement secure purchase handling.
* Implement friend-based functionality.
* Implement analytics.
* Prepare seasonal architecture.

PHASE 6: POLISH

* Improve environments.
* Improve animations.
* Improve audio.
* Improve interface transitions.
* Improve visual feedback.
* Optimize performance.
* Verify mobile and controller support.

PHASE 7: RELEASE PREPARATION

* Multiplayer stress testing.
* Exploit-resistance testing.
* Economy testing.
* Persistence testing.
* Accessibility testing.
* Bug fixing.
* Create thumbnails and promotional materials.
* Prepare publishing checklist.
* Request owner approval before public release.

Do not move to later phases simply because earlier systems have files associated with them.

Earlier systems must function and pass their acceptance tests.

29 — QUALITY ASSURANCE

Test actual gameplay scenarios:

* Two players join and complete a match.
* Multiple players vote for different maps.
* Players disconnect during voting.
* A player joins during an active match.
* The winning map loads correctly.
* Weapon firing and reloading function.
* Invalid combat requests are rejected.
* Players receive correct match rewards.
* Crafting consumes correct resources.
* Players cannot craft without required materials.
* Purchased items are granted only once.
* Inventory persists after leaving and rejoining.
* Loadouts persist correctly.
* Maps unload without memory accumulation.
* Players cannot grant themselves currency.
* Mobile users can access all required controls.
* Controller users can navigate menus.
* DataStore failures do not destroy player data.

Use Roblox Studio multi-client testing where available.

Document all failures, fixes and remaining limitations.

30 — COMPLETION REQUIREMENTS

Deliver:

* Complete Roblox source project.
* Functional Roblox Studio place or documented build workflow.
* Blender project files.
* Procedural Blender generation scripts.
* Exported environment assets.
* Exported weapon assets.
* Original UI components.
* Animation assets and integration instructions.
* Audio assets and licensing documentation.
* Persistent player data system.
* Multiplayer gameplay systems.
* Economy and crafting systems.
* Shop implementation.
* Automated and manual test results.
* Performance report.
* Asset ownership documentation.
* Deployment instructions.
* Remaining issues and release checklist.

Do not declare the game complete while essential features remain placeholders.

If a tool limitation prevents direct implementation or testing, identify the exact limitation, complete everything that can be completed and document the smallest remaining manual step.

FINAL DIRECTIVE

Act as the technical owner of this project.

Do not stop after generating a development plan. Begin implementing the game.

Do not spend all development time making environments while ignoring the actual gameplay systems.

Build the core playable experience, verify it, expand its systems, polish the presentation and prepare it for release.

Continuously inspect your own work, identify weaknesses, improve quality and record progress.

Maintain a coherent long-term architecture rather than accumulating temporary fixes.

Start by inspecting the existing project, establishing the development environment and implementing the first complete playable multiplayer match.

The standard is a real, functional Roblox FPS game, not an AI-generated prototype.

BLACKLINE — ADVANCED ENVIRONMENT INTERACTION AND DESTRUCTION SYSTEM

Extend the existing BLACKLINE Roblox FPS project with a professional, multiplayer-compatible reactive environment system.

The maps must not feel like static architectural showcases. They must feel like physical environments that respond to player actions, collisions, movement, impacts and gameplay events.

Build an extensible system inspired by modern destruction-focused multiplayer games while remaining realistic about Roblox engine limitations.

01 — ENVIRONMENT INTERACTION FRAMEWORK

Create a centralized interaction framework using reusable components, CollectionService tags, attributes and server-authoritative services.

Support:

* Opening and closing doors.
* Opening lockers, cabinets and drawers.
* Operating light switches.
* Activating electrical panels.
* Operating garage doors.
* Using elevators.
* Climbing ladders.
* Vaulting obstacles.
* Pushing lightweight objects.
* Picking up and dropping designated props.
* Activating environmental alarms.
* Interacting with computers and terminals.
* Activating designated machinery.

Use context-sensitive interaction prompts.

Desktop players should use a configurable interaction key. Mobile and controller players must receive equivalent controls.

Animate moving objects smoothly and synchronize their state between players.

Do not create separate duplicated scripts for every individual interactive object.

02 — DESTRUCTION FRAMEWORK

Create a centralized DestructionService.

Support destruction categories:

* Cosmetic damage.
* Breakable glass.
* Wooden objects.
* Furniture.
* Electrical equipment.
* Lightweight props.
* Destructible barricades.
* Modular destructible walls.
* Selected nonstructural architectural elements.

Each destructible object should have configurable attributes:

* Object ID.
* Material category.
* Maximum durability.
* Current durability.
* Destruction state.
* Whether full destruction is permitted.
* Debris configuration.
* Impact effects.
* Collision configuration.
* Reset behavior.

All authoritative destruction states must be maintained by the server.

03 — WALL DESTRUCTION

Implement believable progressive wall destruction.

Support four visual states:

1. Intact.
2. Surface damaged.
3. Partially fractured.
4. Breached or destroyed.

Use pre-fractured Blender meshes, modular wall sections and replaceable geometry.

When a designated wall changes destruction state, update its visible geometry, collision representation and associated effects.

Create actual traversable openings where appropriate rather than displaying a damaged texture over an invisible solid wall.

Preserve indestructible structural geometry and map boundaries.

Do not allow environmental destruction to permanently break match objectives, spawns or essential map systems.

Avoid expensive unrestricted runtime mesh boolean operations.

Create reusable destruction-ready wall kits in Blender.

04 — BLENDER ASSET PIPELINE

Extend the procedural Blender asset generation system.

For each destructible asset, generate applicable variants:

* Intact mesh.
* Damaged mesh.
* Fractured mesh.
* Destroyed mesh.
* Reusable debris pieces.
* Simplified collision representation.

Maintain matching origins, dimensions, material assignments and transforms between variants.

Generate destruction-ready assets for concrete walls, brick walls, plaster partitions, wooden doors, glass windows, crates, office furniture, industrial equipment and selected architectural details.

Export variants into clearly organized asset folders.

Create metadata identifying compatible destruction states and asset relationships.

Do not rebuild existing high-quality map geometry unnecessarily.

05 — SURFACE IMPACT SYSTEM

Create different visual and audio responses for:

* Concrete.
* Brick.
* Metal.
* Wood.
* Glass.
* Dirt.
* Snow.
* Water.
* Plastic.

Support appropriate impact particles, dust, sparks, chips, surface marks and original sound effects.

Use pooled effects and configurable lifetime limits.

Persistent surface marks should remain visible for a reasonable duration during the match, subject to performance limits.

Avoid creating unlimited instances.

06 — BREAKABLE GLASS

Create a reusable window framework.

Support intact glass, cracked glass, shattered glass and empty window frames.

Update collisions correctly when glass breaks.

Play synchronized shattering sounds and visual effects.

Use optimized cosmetic fragments that disappear automatically.

Allow appropriately sized accessible window openings to support traversal.

07 — PHYSICAL PROPS

Create reactive environmental objects that can move, tip over or break.

Examples:

* Chairs.
* Tables.
* Bottles.
* Boxes.
* Traffic cones.
* Trash cans.
* Monitors.
* Office supplies.
* Industrial containers.

Use Roblox physics constraints and assemblies where appropriate.

Keep authoritative gameplay-relevant interactions controlled by the server.

Limit the number of simultaneously simulated physical objects.

Sleep, anchor or clean up inactive debris.

Prevent physics objects from being exploited to launch players, disrupt spawns or crash servers.

08 — REACTIVE ELECTRICAL EQUIPMENT

Create connected environmental systems for designated areas.

Support:

* Functional light switches.
* Breakable lights.
* Flickering damaged lights.
* Emergency lighting.
* Interactive control panels.
* Security cameras.
* Alarm systems.
* Automated garage doors.
* Damaged equipment producing cosmetic sparks.

Use configurable connection groups so individual switches can control associated lights or equipment.

Ensure damaged electrical systems reset at the end of a match.

Maintain accessible visibility even when designated lights are disabled.

09 — ENVIRONMENTAL AUDIO

Create spatial audio that responds to environmental interactions.

Include:

* Glass shattering.
* Concrete impacts.
* Falling debris.
* Wooden objects breaking.
* Doors opening and closing.
* Electrical sparking.
* Mechanical equipment moving.
* Metal impacts.
* Object collisions.

Use original licensed sound assets.

If ElevenLabs or another authorized audio generation tool is available, generate appropriate original sound effects within its permitted usage limits.

Avoid excessive overlapping audio.

10 — MAP-SPECIFIC INTERACTIONS

BLACKSITE:

* Destructible warehouse partitions.
* Interactive loading doors.
* Breakable office windows.
* Movable industrial props.
* Damaged electrical equipment.
* Interactive maintenance machinery.

DISTRICT 09:

* Breakable storefront windows.
* Destructible interior partitions.
* Interactive apartment doors.
* Movable furniture.
* Damaged street props.
* Interactive shop interiors.

FROSTLINE:

* Breakable laboratory glass.
* Interactive maintenance equipment.
* Destructible interior panels.
* Automated facility doors.
* Reactive emergency lighting.
* Material-specific snow and ice impact effects.

Give each map distinctive environmental behavior rather than duplicating identical interaction sets everywhere.

11 — MULTIPLAYER REPLICATION

Environmental changes must synchronize correctly between all players.

A player joining an active match must receive the current authoritative environment state.

Validate interaction requests using:

* Player proximity.
* Object eligibility.
* Current match state.
* Interaction cooldowns.
* Request validity.
* Applicable permissions.

Never allow clients to directly grant themselves authority over destruction states.

Separate cosmetic client-side effects from authoritative gameplay geometry.

12 — PERFORMANCE BUDGET

Create configurable destruction quality presets for mobile and desktop.

Initial testing targets:

* Maximum 60 active cosmetic debris pieces per client.
* Maximum 20 awake gameplay-relevant loose prop assemblies per server.
* Automatic cosmetic debris cleanup after approximately 5–10 seconds.
* Maximum 150 persistent surface impact marks per client.
* Distance-based effect activation.
* Pooled particle effects.
* Simplified collision geometry.

These are provisional budgets. Profile actual performance and adjust accordingly.

Do not simulate every object in the map simultaneously.

Never make the destruction system a reason the game becomes unplayable on mobile devices.

13 — MATCH RESET SYSTEM

At the end of every match:

* Restore damaged walls.
* Replace broken windows.
* Restore doors.
* Reset electrical systems.
* Restore displaced props.
* Remove debris.
* Remove surface impact marks.
* Clear destruction-related event connections.
* Reset authoritative destruction data.

Use clean map templates or a verified restoration framework.

Ensure consecutive matches do not accumulate unnecessary objects or memory usage.

14 — ADDITIONAL GAME FEEL

Implement:

* Contextual footsteps.
* Landing animations.
* Responsive object collision sounds.
* Smooth door animations.
* Environmental ambient movement.
* Weapon inspection.
* Appropriate first-person hand animations during interactions.
* Interactive weapon displays.
* Traversal animations.
* Subtle optional camera feedback.

Every interaction should feel intentional, responsive and polished.

15 — QUALITY ASSURANCE

Verify:

* Multiple players see the same destroyed wall state.
* Breached openings have accurate collisions.
* Broken glass no longer incorrectly blocks players.
* Interactive doors synchronize.
* Players cannot remotely destroy arbitrary objects through invalid requests.
* Late-joining players receive the correct environment state.
* Environmental damage does not break game objectives.
* Maps reset correctly.
* Repeated destruction does not cause memory leaks.
* Mobile performance remains acceptable.

FINAL DIRECTIVE

Do not simply add particle effects and claim the environment is destructible.

Implement real state changes, working interaction controls, appropriate collision updates, reusable Blender assets, multiplayer synchronization and match restoration.

Start with one complete interactive test room containing a destructible wall, glass window, interactive door, movable chair, light switch and breakable furniture.

Test it with multiple Roblox Studio clients.

Once the system works reliably, integrate it into BLACKSITE, DISTRICT 09 and FROSTLINE.

Update the existing DEVELOPMENT.md, AGENTS.md and TASKS.md files to incorporate these requirements.

Make BLACKLINE feel like a living, reactive multiplayer world rather than a static shooting arena.

BLACKLINE — REACTIVE WORLD IMPLEMENTATION

Act as a senior Roblox gameplay engineer, Blender technical artist, physics programmer and multiplayer FPS developer.

Inspect the attached reference images and integrate their visual design and functionality into the existing BLACKLINE project.

The images are production references, not merely artistic inspiration. Recreate their architectural details, environmental interactions, destruction states and atmosphere while optimizing everything for Roblox.

1. Environment quality

* Create believable, furnished environments.
* Use beveled geometry, detailed materials and realistic proportions.
* Add pipes, cables, ventilation, furniture, machinery, electrical equipment and environmental clutter.
* Avoid generic concrete boxes and empty interiors.
* Maintain consistent Roblox character scale.
* Use reusable Blender assets and optimized textures.

2. Real wall destruction

Create designated destructible wall sections with multiple damage states.

* Intact.
* Surface damaged.
* Cracked.
* Small opening.
* Large opening.
* Fully breached.

Openings must have accurate collision geometry and support player traversal when sufficiently large.

Use modular wall sections and pre-fractured meshes generated in Blender. Avoid expensive unrestricted runtime geometry calculations.

Different virtual wall materials must have distinct durability, visual effects and sounds.

Preserve essential structural geometry and map boundaries.

3. Interactive environment

Implement actual working interactions for:

* Doors and garage doors.
* Breakable windows.
* Movable chairs and tables.
* Openable drawers and lockers.
* Light switches.
* Electrical panels.
* Security cameras.
* Alarm systems.
* Elevators and ladders.
* Computer monitors.
* Vending machines.
* Water pipes.
* Industrial machinery.
* Breakable crates and furniture.

Objects should respond to appropriate player interaction, physical collisions and validated in-game damage.

Include first-person interaction animations wherever practical.

4. Physical reactions

Implement realistic-looking but optimized:

* Falling debris.
* Shattering glass.
* Dust clouds.
* Electrical sparks.
* Furniture tipping over.
* Surface impact marks.
* Falling ceiling fixtures.
* Damaged lights flickering.
* Leaking pipes.
* Moving objects reacting to player contact.

Use object pooling, physics limits and automatic cleanup.

5. Material system

Create individual surface responses for concrete, brick, plaster, wood, metal, glass, snow, dirt and plastic.

Each material should have its own configurable impact effects, sounds, decals and debris assets.

6. Environmental asset pipeline

Use Blender Python to create reusable assets with consistent origins, transforms and material assignments.

Organize assets into:

* Architecture
* DestructibleWalls
* Doors
* Windows
* Furniture
* Electrical
* Machinery
* Debris
* InteractiveProps
* CollisionMeshes
* Materials
* Textures

Export intact and destroyed variants separately.

Do not merge the entire environment into a single mesh.

7. Multiplayer systems

Implement reusable services:

* DestructionService
* InteractionService
* PhysicsPropService
* SurfaceImpactService
* EnvironmentalAudioService
* ReactiveLightingService
* TraversalService
* EnvironmentResetService

All gameplay-relevant destruction and interactions must be server-authoritative.

Ensure all players see consistent environmental states, including players who join after a match begins.

Prevent invalid remote requests and unauthorized object manipulation.

8. Integration with all three maps

BLACKSITE:
Industrial partitions, loading doors, machinery, office furniture and electrical systems.

DISTRICT 09:
Storefront glass, apartment interiors, brick partitions, shop furniture and street objects.

FROSTLINE:
Laboratory glass, maintenance equipment, automated doors, research machinery and emergency lighting.

Each map must feel different and feature environment-specific interactions.

9. Match progression

Every match starts with a clean environment.

As players interact with the environment, visible damage and physical changes accumulate.

At the end of the match, restore all environmental objects and clear temporary effects.

Players must never carry environmental destruction into the next match.

10. Optimization

Create Low, Medium, High and Ultra environmental quality presets.

Lower settings may reduce debris, particles, decals, shadows and visual complexity.

Authoritative collision geometry and gameplay-relevant destruction must remain identical across all quality settings.

Profile desktop and mobile performance.

11. Quality requirements

Do not merely simulate destruction using particles while leaving invisible walls behind.

Do not create nonfunctional interaction prompts.

Do not claim features are complete without testing them.

Render the Blender assets and compare them against the supplied references.

Test all systems using multiple Roblox Studio clients.

Create before-and-after screenshots and record the results.

Update DEVELOPMENT.md, AGENTS.md and TASKS.md.

Begin with one fully functional interactive test environment. Once it passes multiplayer, collision and performance testing, integrate the system throughout the existing game.

Preserve all existing weapon systems, map voting, progression, crafting, shop, inventory and matchmaking functionality.

The final objective is a premium, reactive Roblox FPS where the environment visibly changes throughout every match.

Begin implementation immediately. Do not stop at planning.

BLACKLINE — EQUIPMENT, ABILITIES, SHOP AND COSMETICS REFERENCE COLLECTION

Act as a senior AAA game concept artist, Roblox technical artist, Blender asset designer and premium game UI/UX designer.

Create a coordinated collection of production reference images for BLACKLINE, a fictional Roblox multiplayer FPS game.

Every asset will be recreated digitally in Blender by an AI coding agent and integrated into Roblox Studio.

Use premium stylized realism, realistic surface materials, optimized medium-poly geometry, dark industrial styling, charcoal backgrounds and restrained orange accents.

Generate each collection as a separate high-resolution reference sheet.

SHEET 01 — MELEE COLLECTION

Design original fictional game assets:

* Raven Blade
* Phantom Karambit
* Frost Axe
* Breach Hammer
* Shadow Tanto
* Industrial Wrench
* Tactical Baton
* Obsidian Blade
* Crimson Fang
* Void Edge

Show exterior side views, three-quarter views, basic digital mesh blockouts, refined game meshes, textured models and Roblox character-relative scale.

Include several cosmetic finishes.

SHEET 02 — TACTICAL EQUIPMENT

Design fictional game gadgets:

* Objective Charge
* Smoke Canister
* Flash Pulse
* Recon Drone
* Motion Sensor
* Signal Jammer
* Decoy Projector
* Deployable Shield

Use original, slightly futuristic industrial designs.

Show exterior-only digital game models, cosmetic variations, equipped appearance and inventory icons.

The objective device must be a purely fictional video game prop without realistic explosive mechanisms, wiring diagrams or construction instructions.

SHEET 03 — SPECIAL ABILITIES

Create visual references for:

Ghost Module:
A compact blue-glowing gadget that temporarily applies partial camouflage to a Roblox character.

Decoy Projector:
A futuristic device that projects a holographic duplicate of the player.

Recon Pulse:
A stylized scanning effect with subtle expanding blue rings.

Adrenaline Boost:
An orange-themed temporary movement effect.

Signal Jammer:
A purple digital interference effect.

Deployable Shield:
A portable fictional barrier with a transparent energy-themed cosmetic variant.

Show idle, activation, active and cooldown visual states.

Keep effects readable and appropriate for competitive gameplay.

Avoid excessive magical effects or unrealistic superhero styling.

SHEET 04 — SUPPORT EQUIPMENT

Create digital game asset references for:

* Medical kit
* Supply box
* Repair tool
* Portable flashlight
* Communication device
* Equipment backpack
* Utility pouch
* Training equipment
* Grapple module

Show consistent exterior views, digital mesh blockouts, final materials and inventory icons.

SHEET 05 — PREMIUM COSMETICS

Design:

* Black tactical operator outfit
* Arctic operator outfit
* Urban street operator
* Desert reconnaissance outfit
* Industrial heavy operator
* Crimson elite operator
* Obsidian commander
* Neon Phantom operator

Show front, side, back and three-quarter perspectives.

Use Roblox R15-compatible character proportions.

Include matching gloves, helmets, masks, vests and backpacks.

SHEET 06 — ANIMATED COSMETICS

Create visual storyboards for:

* Knife inspection animation
* Weapon inspection animation
* Victory poses
* Tactical emotes
* Equipment inspection
* Holographic elimination effects
* Animated weapon charms
* Animated weapon finishes

Use multiple sequential frames to communicate digital animation poses.

SHEET 07 — SHOP HOME PAGE

Design a premium 16:9 BLACKLINE game store interface.

Top navigation:

PLAY | ARMORY | SHOP | CRAFTING | CAREER | INVENTORY | SETTINGS

Include:

* Player level
* Credit balance
* Crafting material balance
* Shopping cart icon
* Featured cosmetic bundles
* Rotating cosmetic selection
* Search bar
* Category filters
* Large 3D item previews
* Owned indicators
* Clearly displayed prices

Shop categories:

* Melee cosmetics
* Weapon skins
* Operator outfits
* Tactical equipment cosmetics
* Charms
* Emotes
* Elimination effects
* Animation packs
* Player banners
* Announcer packs
* Bundles
* Season pass

SHEET 08 — ITEM DETAILS SCREEN

Create a detailed item inspection screen.

Display a large interactive-looking 3D cosmetic preview, item name, rarity, description, price, ownership status, compatible equipment and available variants.

Include:

* Rotate
* Zoom
* Preview animation
* Equip
* Add to cart
* Purchase
* Wishlist

Use a dark industrial showroom background.

SHEET 09 — SHOPPING CART

Create a complete shopping cart and checkout interface.

Show:

* Selected item thumbnails
* Item names
* Individual prices
* Remove item controls
* Total selected items
* Total cost
* Owned-item validation
* Currency selection where applicable
* Continue shopping
* Purchase confirmation
* Successful purchase screen

Clearly distinguish earned credits from Robux.

The cart is a selection interface. Actual Robux transactions must use official Roblox purchase prompts.

SHEET 10 — PHYSICAL SHOP ENVIRONMENT

Design a detailed premium armory showroom inside the BLACKLINE lobby.

Include:

* Illuminated weapon displays
* Glass cosmetic showcases
* Tactical equipment shelves
* Operator mannequins
* Interactive shopping terminals
* Checkout counter
* Industrial orange lighting
* Equipment lockers
* Featured bundle display
* Cosmetic inspection area

Show isometric overview, top-down layout, entrance view, interior perspective and modular furniture assets.

Make every component reasonably reproducible in Blender.

SHEET 11 — CRAFTING WORKSHOP

Design a functional-looking crafting workshop and crafting interface.

Include digital workbenches, storage containers, cosmetic components, computer screens and material inventories.

Display recipe selection, material costs, item previews, available and locked recipes, craft buttons and completed item notifications.

SHEET 12 — EQUIPMENT LOADOUT SCREEN

Create a complete loadout editor.

Include:

* Primary weapon
* Secondary weapon
* Melee equipment
* Tactical ability
* Utility equipment
* Operator outfit
* Cosmetic effects
* Player banner

Show an operator in the center with equipment slots surrounding the character.

Include ability descriptions, cooldown indicators, unlock requirements and equipment compatibility.

SHEET 13 — PROMOTIONAL MATERIAL

Create original BLACKLINE promotional artwork featuring Roblox-compatible operators, fictional game equipment, destructible industrial environments and premium cosmetics.

Produce separate promotional designs for:

* Shadow Ops Collection
* Arctic Legends Collection
* Crimson Strike Collection
* Phantom Collection
* Season 1: Frontline
* Reactive Destruction Update

Include clean landscape compositions suitable for game thumbnails and update announcements.

FINAL REQUIREMENTS

All images must share the same visual identity.

Use original fictional designs rather than copying assets from existing games.

Show practical digital asset modeling references instead of real-world manufacturing diagrams.

Prioritize clear silhouettes, consistent proportions, reproducible geometry and professional UI design.

Do not combine every reference into one overcrowded image.

Generate the collection in sequential batches.