"""走りで頭（鼻先）の高さと前後を一定に保つための、首（Spine_3）と頭（Head_0）の打ち消しを解く（確かめ・作り直し用）。

  /Applications/Blender.app/Contents/MacOS/Blender -b build/cat-rig.blend --python scripts/cat/headfit.py -- run

1周期を 24 コマに分け、コマごとに「首をあと何度下げれば、鼻先の高さが平均に来るか」を二分法で探し、
それを cos・sin（1倍・2倍）で表した係数を出す＝clips.py の BODIES のその猫の run_steady に貼る（解く時はそれを 0 にしてから）。頭の向きは首の分だけ逆に回して水平に保つ。
"""
import math
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import anim  # noqa: E402
import clips  # noqa: E402

name = sys.argv[sys.argv.index("--") + 1]
arm = bpy.data.objects["Cat"]
clips.TODDLE = False  # 子猫のヨタヨタ（頭をわざと揺らす分）を除いた体で解く
clips.use(arm.get("body", "kitten"))  # どの猫の数値か（build.py が書く）
if arm.animation_data:
    arm.animation_data.action = None
sc = bpy.context.scene
fn = {n: f for n, _, _, f in clips.CLIPS}[name]
N = 24


def nose_z(t, extra):
    p = fn(t)
    p.r("Spine_3", x=extra)
    p.r("Head_0", x=-extra)
    anim.apply(arm, p, 0)
    sc.frame_set(0)
    bpy.context.view_layer.update()
    return (arm.matrix_world @ arm.pose.bones["Nose"].head).z


base = [nose_z(k / N, 0.0) for k in range(N)]
goal = sum(base) / N
need = []
for k in range(N):
    lo, hi = -40.0, 40.0  # ＋＝首を下げる＝鼻先が下がる
    for _ in range(30):
        mid = (lo + hi) / 2
        if nose_z(k / N, mid) > goal:
            lo = mid
        else:
            hi = mid
    need.append((lo + hi) / 2)
coef = []
for h in (1, 2):
    c = sum(n * math.cos(clips.TAU * h * k / N) for k, n in enumerate(need)) * 2 / N
    s = sum(n * math.sin(clips.TAU * h * k / N) for k, n in enumerate(need)) * 2 / N
    coef.append((round(c, 2), round(s, 2)))
mean = round(sum(need) / N, 2)
after = [nose_z(k / N, mean + sum(c * math.cos(clips.TAU * h * k / N) + s * math.sin(clips.TAU * h * k / N)
                                   for h, (c, s) in zip((1, 2), coef))) for k in range(N)]
print(f"[headfit] {name}: 首の打ち消し（度）＝ {mean} + cos/sin 1倍 {coef[0]}・2倍 {coef[1]}")
print(f"[headfit] 鼻先の上下の振れ {(max(base) - min(base)) * 1000:.0f} → {(max(after) - min(after)) * 1000:.0f}（千分の一）")
