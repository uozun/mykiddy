"""骨入れを、同じ名前・同じ曲げ方で絵にして並べる（子猫・マンチカンの骨の揃い方を見る用）。

  /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python scripts/cat/rigcheck.py -- <glb> <out.png> [kitten|munchkin]

3つ目＝GLB を先に通す整え方（kitten・munchkin＝Meshy の子猫の kitten.build・無し＝読み込んだまま）。
  子猫：-- assets/models/kitten-meshy-rigged.glb out.png kitten
曲げは clips.py と同じ「骨組みの軸のまわり・親に対して」（anim.q_arm）＝骨の向き（ロール）に左右されない。
1段＝1つの姿勢、左から「右前から・真横（右）・真上・後ろ」。骨ごとに重みの付いた頂点の数も出す（0＝飾りの骨）。
猫は -Y を向き、上 +Z・左 +X。
"""
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Euler, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# 役目 → 骨（黒猫と子猫で同じ名前）
RIG = {
    "spine": ["Spine_0", "Spine_1", "Spine_2"],
    "neck": ["Spine_3", "Head_0"], "head": ["Head_1"], "jaw": ["Jaw"],
    "tail": ["TailBase", "Tail_0", "Tail_1", "Tail_2", "Tail_3", "Tail_4"],
    "frontR": ["Shoulder_R", "FrontLeg_R_0", "FrontLeg_R_1", "FrontLeg_R_2", "FrontLeg_R_3"],
    "frontL": ["Shoulder_L", "FrontLeg_L_0", "FrontLeg_L_1", "FrontLeg_L_2", "FrontLeg_L_3"],
    "rearR": ["HindLeg_R_0", "HindLeg_R_1", "HindLeg_R_2", "HindLeg_R_3"],
    "earR": ["Ear_R_0", "Ear_R_1"], "earL": ["Ear_L"],
}


def limb(name, upper, lower, wrist=0.0, side=0.0):
    """足の付け根から：肩甲骨(0)はそのまま、上の骨・下の骨を前へ振る角度（度）。wrist＝手首から先を丸める"""
    return [(name, 1, "X", -upper), (name, 1, "Y", side), (name, 2, "X", lower), (name, 3, "X", wrist)]


# 姿勢＝[(役目, 何番目の骨 または "all"＝鎖全体に分けて, 世界の軸, 度)]
POSES = {
    "rest": [],
    # 横払い：右前足を前へ振り上げ、外へ開く（振り袖・脇の伸びを見る）
    "swipe": limb("frontR", 95, 50, 40, 25),
    # 前足を真上近くまで（伸ばしきり）
    "reach-up": limb("frontR", 150, -10, 20),
    # 振り向いて見上げる（首と頭）
    "look": [("neck", "all", "Z", 45), ("head", 0, "Z", 25), ("head", 0, "X", 25)],
    # 背を丸めて、しっぽを横へ巻く
    "curl": [("spine", "all", "X", 25), ("tail", "all", "Z", 160), ("tail", "all", "X", -30),
             ("earR", 0, "Y", -40), ("earL", 0, "Y", 40)],
    # 後ろ足を蹴り上げる・しっぽを立てる
    "kick": [("rearR", 0, "X", 70), ("rearR", 1, "X", -60), ("tail", "all", "X", 100)],
    # あくび（clips の yawn と同じ骨・向き）：あごを開けて、頭を上げる・耳を後ろへ
    "yawn": [("jaw", 0, "X", 28), ("neck", 0, "X", -6), ("head", 0, "X", -15),
             ("earR", 0, "X", 30), ("earL", 0, "X", 30)],
}

argv = sys.argv[sys.argv.index("--") + 1:]
glb, out = argv[:2]
prep = argv[2] if len(argv) > 2 else ""
rig = RIG
if prep in ("kitten", "munchkin"):
    import kitten as prep_mod  # noqa: E402
if prep:
    prep_mod.build(glb, prep)
else:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
rigname = prep or os.path.basename(glb)
arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
if arm.animation_data:
    arm.animation_data.action = None
meshes = [o for o in bpy.data.objects if o.type == "MESH"]
body = max(meshes, key=lambda m: len(m.data.polygons))
for m in meshes:
    if m is not body:
        m.hide_render = True
print(f"[rig] {rigname}: 面 {len(body.data.polygons)}・骨 {len(arm.data.bones)}")

# 骨ごとの重みの付いた頂点の数（0.1 を超える物）
idx = {g.index: g.name for g in body.vertex_groups}
cnt = {n: 0 for n in idx.values()}
for v in body.data.vertices:
    for g in v.groups:
        if g.weight > 0.1:
            cnt[idx[g.group]] += 1
for b in arm.data.bones:
    print(f"[weights] {b.name:28s} {cnt.get(b.name, 0):6d}")
missing = [n for chain in rig.values() for n in chain if n not in arm.pose.bones]
if missing:
    sys.exit(f"表の骨が無い: {missing}")

sc = bpy.context.scene
sc.render.engine = "BLENDER_EEVEE"
SIZE = 360
sc.render.resolution_x = sc.render.resolution_y = SIZE
sc.render.film_transparent = False
w = bpy.data.worlds.new("W")
w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (0.8, 0.82, 0.85, 1)
sc.world = w
sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sun.data.energy = 3
sun.rotation_euler = (math.radians(40), 0, math.radians(30))
sc.collection.objects.link(sun)
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
cam.data.type = "ORTHO"
sc.collection.objects.link(cam)
sc.camera = cam

pts = [body.matrix_world @ Vector(c) for c in body.bound_box]
lo = Vector([min(p[i] for p in pts) for i in range(3)])
hi = Vector([max(p[i] for p in pts) for i in range(3)])
ctr, size = (lo + hi) / 2, max(hi - lo)
cam.data.ortho_scale = size * 1.6
VIEWS = [(-35, 20), (-90, 5), (0, 89), (180, 15)]  # (方位＝0 が正面, 仰角)


def shoot(path, az, el):
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.cos(e) * math.sin(a), -math.cos(e) * math.cos(a), math.sin(e)))
    cam.location = ctr + d * size * 3
    cam.rotation_euler = (ctr - cam.location).to_track_quat("-Z", "Y").to_euler()
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    img = bpy.data.images.load(path)
    px = np.array(img.pixels[:]).reshape(SIZE, SIZE, 4)
    bpy.data.images.remove(img)
    return px


def turn(name, axis, deg):
    """骨組みの軸のまわり・親に対して（anim.q_arm と同じ）。"""
    pb = arm.pose.bones[name]
    pb.rotation_mode = "QUATERNION"
    R = arm.data.bones[name].matrix_local.to_quaternion()
    e = [0.0, 0.0, 0.0]
    e["XYZ".index(axis)] = math.radians(deg)
    q = Euler(e, "XYZ").to_quaternion()
    pb.rotation_quaternion = R.inverted() @ q @ R @ pb.rotation_quaternion
    bpy.context.view_layer.update()


def apply(pose):
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.location = (0, 0, 0)
    bpy.context.view_layer.update()
    for role, which, axis, deg in pose:
        chain = rig[role]
        if not chain:
            continue
        if which == "all":
            for n in chain:
                turn(n, axis, deg / len(chain))
        elif which < len(chain):
            turn(chain[which], axis, deg)


rows = []
tmp = out + ".tmp.png"
for name, pose in POSES.items():
    apply(pose)
    rows.append(np.concatenate([shoot(tmp, az, el) for az, el in VIEWS], axis=1))
    print(f"[pose] {name}")
sheet = np.concatenate(rows[::-1], axis=0)  # pixels は下の行から
img = bpy.data.images.new("sheet", sheet.shape[1], sheet.shape[0])
img.pixels = sheet.ravel()
img.filepath_raw = out
img.file_format = "PNG"
img.save()
import os  # noqa: E402

os.remove(tmp)
print(f"[rig] 書いた {out}（段＝{'・'.join(POSES)}）")
