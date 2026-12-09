# Ashwater Tripo ledger

Raw Tripo outputs for Ashwater: the Ash Dragon (winged quadruped, rigged + walk clip) and three volcanic plants.

Generation settings (all four): Tripo image_to_model, HD v3.1 (model_version v3.1-20260211), texture standard, PBR on, face_limit 20000.
Export settings: GLB, texture_size 2048 (dragon FBX: texture_packaging embedded, texture_size 2048). Tripo GLBs use EXT_meshopt_compression (dragon also KHR_mesh_quantization) and put the pivot at bottom-center.

Bounds come from `node tools/lib/glb-bounds.mjs` (glTF space, Y up, units as exported). Tripo normalizes the longest axis to 1.0, so every model needs a real-world scale in Studio or Blender. Size is X x Y x Z.

| name | task_id | model_id | file | size (bytes) | bounds X x Y x Z | triangles |
|---|---|---|---|---|---|---|
| ash_dragon (rigged, walk baked) | 01a25ca9-5efd-7460-ac87-74272cf2e3ec | raw 01a25cab-1c62-7eaf-ba87-deb1c060eac1, rigged 01a25cac-2d83-7dc0-8429-ddbbe48211fa | ash_dragon.glb | 1,593,884 | 0.777 x 0.605 x 1.000 | 19,988 |
| ash_dragon (rigged FBX) | same | rigged 01a25cac-2d83-7dc0-8429-ddbbe48211fa | ash_dragon.fbx | 2,537,916 | same mesh | same mesh |
| plant_bellvine_volcanic | 01a25ca9-69b5-7198-b68c-9cfca6a7fb6f | 01a25cab-7526-7ebd-9045-33a1e5b9d460 | plant_bellvine_volcanic.glb | 1,425,108 | 0.880 x 0.984 x 1.000 | 19,424 |
| plant_cinder_pod | 01a25ca9-6dc0-7196-9147-e8d711a30b9d | 01a25cab-8008-71f7-be72-e8fb5272680a | plant_cinder_pod.glb | 1,382,812 | 0.801 x 0.991 x 1.000 | 19,318 |
| plant_claw_cage | 01a25ca9-7449-78a6-8a61-30fc0675546c | 01a25cab-37ff-78cc-b0ee-2daf9ee2775b | plant_claw_cage.glb | 1,488,744 | 0.932 x 0.901 x 1.000 | 19,338 |

Each plant GLB has one mesh node (`tripo_node_<export task id>`), no transform, no skin.

## Ash Dragon rig

- Rig task: 01a25cab-4927-751e-8bc3-cb35fe6aa1ee (`tripo_rig_model`, topology `quadruped`, spec default `tripo`, rig model_version v3.0-20260909, key `blackline-ashdragon-rig-v1`).
- Skeleton: one skin `Armature`, 68 joints (GLB); the FBX matches: 68 bone clusters, 1 skin deformer.
- Orientation in glTF space: head toward +X, tail toward -X, wings span Z (Z = wingspan = 1.000, X = nose-to-tail = 0.777). Tripo labels -Z as Left, +Z as Right.
- Animation baked into the GLB: `preset:quadruped:walk`, 2.567 s, 19 channels (Root translation; Spine_1-3, front-right leg, both hind legs, Tail_0-3 rotation). The FBX has no animation (0 AnimStacks): rig only.
- Retarget task: 01a25cac-9388-78dd-92bb-3bb4bf6314a2 (`preset:quadruped:walk`, key `blackline-ashdragon-anim-walk-v1`). The standalone clip was not downloaded; it is baked into ash_dragon.glb.
- Not available: idle, fly/flap, roar, attack/bite. Tripo has one quadruped preset (walk) and no avian presets, so those clips have to be authored (Blender or Roblox Animation Editor).

Bone map (checked against joint rest positions; Tripo's auto-labels are partly wrong):

| bones | what they actually are | in walk clip |
|---|---|---|
| tripo::Root, Spine_0..Spine_3 | root + spine (hips to shoulders) | Root, Spine_1-3 |
| tripo::Head_0..Head_5 | neck + head (rises from Spine_3) | no |
| bone_15 > tripo::0_Right_Limb_0..2 | front-right leg (+Z) | yes |
| **tripo::Spine_4 > bone_12 > bone_13 > bone_14** | **front-left leg (-Z), mislabeled as Spine_4 + unnamed** | **no: the front-left leg stays still during the walk** |
| tripo::0_Left_Limb_0 (under bone_65) | stray bone at the belly, not a leg | no |
| tripo::1_Left_Limb_0..3 / 1_Right_Limb_0..3 | hind legs (-Z / +Z) | yes |
| bone_40 > bone_41 > bone_42 > tripo::Tail_0..3 | tail (bone_40-42 = base, Tail_0-3 = tip half) | Tail_0-3 only |
| bone_19 > 20 > 21 > {22-23, 24-26, 27-29} | left wing (-Z), 3 finger chains | no |
| bone_30 > 31 > 32 > {33-35, 36-38} | right wing (+Z), 2 finger chains | no |
| bone_39, bone_55..bone_66 | small stray bones at the shoulder / belly | no |

Fix before use: in Blender, rename Spine_4/bone_12-14 to a front-left leg chain and mirror the front-right leg keys onto it (or animate it by hand). Then author the wing flap, idle, roar and bite clips on the wing and neck chains.

## Export tasks

| file | export task | export_id |
|---|---|---|
| ash_dragon.glb | 01a25cad-d7d9-7815-bf4c-e77b433f6d3d (key `blackline-export-ash_dragon-rigged-v1`) | 01a25cad-f477-7ea9-906b-62f167f76d71 |
| ash_dragon.fbx | 01a25cad-ddbc-7cd2-b7a0-bada6f080da1 (key `blackline-export-ash_dragon-fbx-v1`) | 01a25cad-f62b-7ab5-848e-d5434ba05bde |
| plant_bellvine_volcanic.glb | 01a25cac-98d6-7083-a67f-48627a0d6b24 (key `blackline-export-plant_bellvine_volcanic-v1`) | 01a25cac-a916-75a7-bb42-81049dcd039d |
| plant_cinder_pod.glb | 01a25cac-9da5-72a2-948d-fcb2be25e68b (key `blackline-export-plant_cinder_pod-v1`) | 01a25cac-b580-77a5-ba76-eeecca9f7af9 |
| plant_claw_cage.glb | 01a25cac-a223-7e78-a3b2-a824c0e65802 (key `blackline-export-plant_claw_cage-v1`) | 01a25cac-b13b-7dc6-a02e-d3981a1dced6 |

Downloaded 2026-12-09.
