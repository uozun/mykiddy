"""姿勢を1つずつ試して絵にする（作り直し build.py を待たずに、寝姿・座り姿などの形を詰める用）。

  /Applications/Blender.app/Contents/MacOS/Blender -b build/cat-rig.blend --python scripts/cat/probe.py -- out.png "sleep_pose()" "sit_down(0.5)"

引数＝clips.py の中で姿勢を返す式。式ごとに1段、左から「アプリと同じ見下ろし（猫の左前から・右後ろから）・真上・真横」。
しっぽ・頭・足先の骨の高さ（床＝0）も出す＝床に潜っていないかを見る。足の検算 [reach] も式ごとに出す（build と同じ・肩甲骨の合わせ fit_shoulders は無し）。
build/cat-rig.blend は build.py が書く（焼き付ける前）。
PROBE_NEAR=1＝頭と前足のまわりを近くから（左前・正面・右前・真上・真横）＝顔・前足の形を詰める用。
PROBE_NEAR=2＝体全体をアプリと同じ見下ろしで4方向から大きめに（見せる用）。
PROBE_NEAR=3＝顔だけをごく近くから（左前・正面・右前・真横は少し引いて）＝鼻を真ん中に＝口元の皮（あごを開けた時の「ω」の下の伸び）を見る用。
"""
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import anim  # noqa: E402
import clips  # noqa: E402
import preview  # noqa: E402

argv = sys.argv[sys.argv.index("--") + 1:]
out, exprs = argv[0], argv[1:]
arm = bpy.data.objects["Cat"]
clips.use(arm.get("body", "kitten"))  # どの猫の数値か（build.py が書く）
sc = bpy.context.scene
act = arm.animation_data.action if arm.animation_data else None
if act:  # 焼き付け前のキーを捨てて、試す姿勢だけを置く
    arm.animation_data.action = None
app = math.degrees(math.asin(preview.FLOOR_TILT))
NEAR = os.environ.get("PROBE_NEAR")
preview.setup(360 if NEAR else 300)
VIEWS = [(app, 50, 1.5), (app, -130, 1.5), (89, 0, 1.5), (4, 90, 1.5)]
AT = (0, 0, 0.2)
if NEAR == "2":
    VIEWS = [(app, a, 0.95) for a in (40, -40, 140, -140)]
    AT = (0, -0.05, 0.12)
elif NEAR == "3":  # 顔（鼻を真ん中に・姿勢ごとに合わせる）
    VIEWS = [(10, 35, 0.3), (6, 0, 0.3), (10, -35, 0.3), (4, 90, 0.6)]
elif NEAR:  # 頭と前足のまわり（猫は -Y を向いている）
    VIEWS = [(app, 40, 0.8), (8, 0, 0.8), (app, -40, 0.8), (89, 0, 0.8), (4, 90, 0.8)]
    AT = (0, -0.25, 0.06)
paths = []
for i, e in enumerate(exprs):
    pose = eval(e, vars(clips))
    anim.apply(arm, pose, 0)
    sc.frame_set(0)
    bpy.context.view_layer.update()
    names = clips.TAIL + ["Head_0", "Head_2", "Nose", "Spine_2", "Hips"]
    line = "  ".join(f"{n} {(arm.matrix_world @ arm.pose.bones[n].head).z * 1000:.0f}" for n in names)
    tip = arm.matrix_world @ arm.pose.bones["Tail_4"].tail
    nose = arm.matrix_world @ arm.pose.bones["Nose"].head
    print(f"[probe] {e}: {line}  しっぽの先 ({tip.x:.2f},{tip.y:.2f},{tip.z:.2f})  鼻 ({nose.x:.3f},{nose.y:.3f},{nose.z:.3f})")
    anim.reach_report(arm, [{"name": f"probe{i}", "start": 0, "frames": 0}])
    at = (nose.x, nose.y + 0.04, nose.z - 0.02) if NEAR == "3" else AT
    for j, (elev, azim, scale) in enumerate(VIEWS):
        preview.aim(elev, azim, target=at, scale=scale)
        p = f"{out}.{i}.{j}.png"
        preview.shot(p)
        paths.append(p)
preview.montage(paths, out, len(VIEWS))
