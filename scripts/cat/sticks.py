"""動きを骨の棒で描く（ひじ・ひざの向き、足の運びを見る用＝黒い猫の絵では関節が読めない）。

  /Applications/Blender.app/Contents/MacOS/Blender -b build/cat.blend --python scripts/cat/sticks.py -- out.png walk 8

上の段＝横（猫は右向き）、下の段＝前（後ろから見た左右）。前足は濃い青（左）・赤（右）、後ろ足は水色（左）・橙（右）。点＝関節。
build/cat.blend は build.py が書く（焼き付けた後）。
"""
import json
import os
import sys

import bpy
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
argv = sys.argv[sys.argv.index("--") + 1:]
OUT, clipname, n = argv[0], argv[1], int(argv[2])
info = json.load(open(os.path.join(ROOT, "assets/models/cat-clips.json")))
c = next(c for c in info["clips"] if c["name"] == clipname)
arm = bpy.data.objects["Cat"]; sc = bpy.context.scene
W, H = 420, 300
S = 420.0
CH = {"spine": ["Hips","Spine_0","Spine_1","Spine_2","Spine_3","Head_0"],
      "FL": ["Shoulder_L","FrontLeg_L_0","FrontLeg_L_1","FrontLeg_L_2","FrontLeg_L_3"],
      "FR": ["Shoulder_R","FrontLeg_R_0","FrontLeg_R_1","FrontLeg_R_2","FrontLeg_R_3"],
      "HL": ["HindLeg_L_0","HindLeg_L_1","HindLeg_L_2","HindLeg_L_3"],
      "HR": ["HindLeg_R_0","HindLeg_R_1","HindLeg_R_2","HindLeg_R_3"]}
COL = {"spine": (0,0,0), "FL": (0.1,0.3,1), "HL": (0.1,0.6,1), "FR": (1,0.15,0.1), "HR": (1,0.5,0.1)}
def line(img, p, q, col, w=2):
    k = int(max(abs(q[0]-p[0]), abs(q[1]-p[1]))) + 1
    for t in np.linspace(0, 1, k*2):
        x = int(p[0] + (q[0]-p[0])*t); y = int(p[1] + (q[1]-p[1])*t)
        img[max(y-w,0):y+w, max(x-w,0):x+w, :3] = col
def panel(view):
    img = np.ones((H, W, 4), np.float32); img[..., :3] = 0.95
    img[int(H*0.12)-1:int(H*0.12)+1, :, :3] = 0.6  # 床
    for name, bones in CH.items():
        pts = []
        for b in bones:
            pb = arm.pose.bones[b]
            pts.append(arm.matrix_world @ pb.head)
        pts.append(arm.matrix_world @ arm.pose.bones[bones[-1]].tail)
        def proj(v):
            if view == "side": return (W*0.42 + (-v.y)*S, H*0.12 + v.z*S)
            return (W*0.5 + (-v.x)*S*1.6 + (0 if name=="spine" else 0), H*0.12 + v.z*S)
        P = [proj(v) for v in pts]
        if view == "front" and name == "spine": continue
        for p, q in zip(P, P[1:]): line(img, p, q, COL[name])
        for p in P[1:-1]: line(img, p, p, (0,0,0), 3)
    return img
rows = []
for view in ("side", "front"):
    row = []
    for i in range(n):
        f = c["start"] + (round(c["frames"]*i/n) if c["loop"] else round(c["frames"]*i/max(n-1,1)))
        sc.frame_set(f); row.append(panel(view))
    rows.append(np.concatenate(row, axis=1))
M = np.concatenate(rows[::-1], axis=0)
o = bpy.data.images.new("s", M.shape[1], M.shape[0], alpha=True)
o.pixels.foreach_set(M.ravel()); o.filepath_raw = OUT; o.file_format = "PNG"; o.save()
