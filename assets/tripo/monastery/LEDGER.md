# Monastery Tripo ledger

Raw Tripo image_to_model outputs for the Monastery arena (rifle, scope, Bellvine, Roof Gnawer, Cloister Husk).

Generation settings (all five): Tripo HD v3.1 (model_version v3.1-20260211), texture standard, PBR on, face_limit 20000 (scope: 10000).
Export settings (all five): GLB, texture_size 2048, idempotency key `blackline-export-<name>-v1`. Tripo GLBs use EXT_meshopt_compression and put the pivot at bottom-center.

Bounds come from `node tools/lib/glb-bounds.mjs` (glTF space, Y up, meters as exported). Tripo normalizes the longest axis to 1.0, so every model needs a real-world scale in Studio or Blender. Size is X x Y x Z.

| name | task_id | model_id | file | size (bytes) | bounds X x Y x Z | triangles |
|---|---|---|---|---|---|---|
| rifle | 01a25bf2-378d-730c-a46f-f1abc9bc3411 | 01a25bf3-182b-7b03-be23-0572c09a37ee | rifle.glb | 1,952,072 | 0.104 x 0.307 x 1.000 | 19,472 |
| scope | 01a25bf2-3ddc-7088-a83c-fdec21a8678d | 01a25bf3-0a8c-7513-b81a-4179881e194b | scope.glb | 1,114,700 | 0.251 x 0.476 x 1.000 | 9,874 |
| bellvine | 01a25bf2-41ac-7dbf-953f-b3757d219d72 | 01a25bf3-6e76-71d6-a5a7-32e65a470cf3 | bellvine.glb | 1,975,836 | 0.565 x 1.000 x 0.689 | 19,966 |
| roof_gnawer | 01a25bf2-515e-7273-89c7-80233c628df2 | 01a25bf3-b7de-7ce7-975d-1b8ce023f273 | roof_gnawer.glb | 1,586,156 | 1.000 x 0.848 x 0.491 | 19,768 |
| cloister_husk | 01a25bf2-57e0-7ee1-83c1-7a698cfce073 | 01a25bf3-7802-7631-a120-34cb075c4e3c | cloister_husk.glb | 1,718,636 | 0.457 x 1.000 x 0.771 | 19,506 |

Each GLB has one mesh node (`tripo_node_<export task id>`), no transform.

Export task ids: rifle 01a25bf3-a18e-7198-918d-992c30a88b21, scope 01a25bf3-ad67-7869-a16d-5e507e6ccad6, bellvine 01a25bf3-b268-75a3-b73c-9bf903cc86e3, roof_gnawer 01a25bf4-742b-7c5b-ada6-891b2d057488, cloister_husk 01a25bf3-b6a3-77f3-8b8d-1af8c7d0e4a1.

Downloaded 2026-12-09.
