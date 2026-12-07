"""動きの1周期で、頭がどれだけ動くかを測る（走り・ドリブルで「頭を振りすぎ」を見る用）。

  /Applications/Blender.app/Contents/MacOS/Blender -b build/cat-rig.blend --python scripts/cat/headcheck.py -- run dribble

TODDLE=0 を付けると、子猫のヨタヨタ（clips.toddle）を除いた値を出す（前後を並べる用）。
動きごとに、鼻先（Nose）の位置（足元からの左右・上下・前後）と、頭の向き（上下・左右）の振れ幅を出す。
本物の猫は走っている間も頭をほとんど動かさない（獲物から目を離さない）。
build/cat-rig.blend は build.py が書く（焼き付ける前）。
"""
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import anim  # noqa: E402
import clips  # noqa: E402

names = sys.argv[sys.argv.index("--") + 1:]
arm = bpy.data.objects["Cat"]
clips.use(arm.get("body", "kitten"))  # どの猫の数値か（build.py が書く）
if arm.animation_data:
    arm.animation_data.action = None
sc = bpy.context.scene
if os.environ.get("TODDLE") == "0":  # 子猫のヨタヨタを除いて比べる
    clips.TODDLE = False
    clips.use(clips.BODY)
table = {n: f for n, _, _, f in clips.CLIPS}
for name in names:
    fn = table[name]
    xs, ys, zs, pitches, yaws = [], [], [], [], []
    steps = 24 * (clips.cycles() if name in clips.GAITS else 1)  # 足の運びは区間に cycles 周期ある
    for k in range(steps):
        anim.apply(arm, fn(k / steps), 0)
        sc.frame_set(0)
        bpy.context.view_layer.update()
        nose = arm.matrix_world @ arm.pose.bones["Nose"].head
        head = arm.matrix_world @ arm.pose.bones["Head_0"].matrix
        fwd = head.col[1].xyz.normalized()  # 骨の向き
        xs.append(nose.x)
        ys.append(nose.y)
        zs.append(nose.z)
        pitches.append(math.degrees(math.asin(max(-1, min(1, fwd.z)))))
        yaws.append(math.degrees(math.atan2(fwd.x, -fwd.y)))

    def span(v, k=1000):
        return f"{(max(v) - min(v)) * k:.0f}"

    print(f"[head] {name:<8} 鼻先の振れ 左右 {span(xs)} 上下 {span(zs)} 前後 {span(ys)}（千分の一）"
          f"  頭の向き 上下 {max(pitches) - min(pitches):.0f}° 左右 {max(yaws) - min(yaws):.0f}°")
