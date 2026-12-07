"""猫の 3D モデルを作り直す入口。

  /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --python scripts/cat/build.py [-- kitten|munchkin]

どの猫か（無ければ kitten）：
  kitten＝子猫（アプリの猫）。入力＝assets/models/kitten-meshy-rigged.glb（Meshy の骨入れ）を kitten.build で決まった骨の形に（黒猫＝今は無い・最初に作った猫の骨の名前と形）
         → 出力の名前は cat（アプリが読む）
  munchkin＝マンチカンの子猫（2匹目）。入力＝assets/models/munchkin-meshy-rigged.glb を kitten.build で → 出力の名前は munchkin
出力（<名前> は上の cat / munchkin）：
      assets/models/<名前>.usdz（骨・皮・全部の動きを1本の時間軸に並べたもの・「Meshy の AI で作った」印つき＝aimark.py）
      assets/models/<名前>-clips.json（どのフレームがどの動きか・歩幅・前足の届く所）
      assets/models/<名前>-eyes-half.png・-eyes-closed.png（寝ている間の目＝まぶたを描き足した色の画像・kitten.CATS に eyes がある猫だけ）
      build/<名前>.blend（焼き付けた後の Blender ファイル＝中を見たい時用・リポジトリには入れない）
      build/<名前>-rig.blend（焼き付ける前＝足の操作用の骨つき。probe.py が読む）
体の数値（足の置き場所・腰を下ろす量など）は clips.BODIES から選ぶ。blend には arm["body"] に猫の名前を残す（ほかの道具が読む）。
"""
import json
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)

import anim  # noqa: E402
import clips  # noqa: E402

BODY = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else "kitten"
SRC, OUT = {
    "kitten": ("assets/models/kitten-meshy-rigged.glb", "cat"),
    "munchkin": ("assets/models/munchkin-meshy-rigged.glb", "munchkin"),
}[BODY]
SRC = os.path.join(ROOT, SRC)
USDZ = os.path.join(ROOT, f"assets/models/{OUT}.usdz")
JSON = os.path.join(ROOT, f"assets/models/{OUT}-clips.json")
BLEND = os.path.join(ROOT, f"build/{OUT}.blend")
RIG = os.path.join(ROOT, f"build/{OUT}-rig.blend")


def main():
    import kitten
    arm, mesh = kitten.build(SRC, BODY)  # Meshy の四足の骨入れ
    clips.use(BODY)
    arm["body"] = BODY
    anim.add_controls(arm)

    table, start = [], 0
    for name, frames, loop, fn in clips.CLIPS:
        for f in range(frames + 1):
            anim.apply(arm, fn(f / frames), start + f)
        table.append({"name": name, "start": start, "frames": frames, "loop": loop})
        start += frames + 1  # 区間の終わり（start+frames）と次の始まりを重ねない
    end = start - 1
    sc = bpy.context.scene
    sc.render.fps = anim.FPS
    sc.frame_start, sc.frame_end = 0, end

    anim.fit_shoulders(arm, 0, end)
    anim.reach_report(arm, table)  # 比＝伸び具合/ずれ＝千分の一の単位
    # 焼き付ける前（足の操作用の骨つき）も残す＝姿勢を1つだけ試す probe.py が読む
    os.makedirs(os.path.dirname(RIG), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=RIG, copy=True)
    anim.bake(arm, 0, end)

    # 前足の届く所（チョンの終わり＝前足を伸ばしきった時の指の付け根・足元の中心から）
    # paw が無い猫は立った時（stand の最初）の前足の先
    paw_clip = next((c for c in table if c["name"] == "paw"), None)
    stand_clip = next(c for c in table if c["name"] == "stand")
    sc.frame_set(paw_clip["start"] + paw_clip["frames"] if paw_clip else stand_clip["start"])
    tip = arm.matrix_world @ arm.pose.bones["FrontLeg_R_3"].head
    left = next((c for c in table if c["name"] == "pawLeft"), None)
    sc.frame_set(left["start"] + left["frames"] if left else stand_clip["start"])
    tip_l = arm.matrix_world @ arm.pose.bones["FrontLeg_L_3"].head
    # しがみつき：両前足の指の付け根の真ん中（カーソルを挟む所）
    cl = next((c for c in table if c["name"] == "cling"), None)
    cling_tip = None
    if cl:
        sc.frame_set(cl["start"])
        cling_tip = (arm.matrix_world @ arm.pose.bones["FrontLeg_L_3"].head + arm.matrix_world @ arm.pose.bones["FrontLeg_R_3"].head) / 2
    # くわえて運ぶ：口先（鼻先とあご先の真ん中＝カーソルをくわえる所）。子猫だけ（carry がある時）
    ca = next((c for c in table if c["name"] == "carry"), None)
    carry_tip = None
    if ca:
        sc.frame_set(ca["start"])
        carry_tip = (arm.matrix_world @ arm.pose.bones["Nose"].head + arm.matrix_world @ arm.pose.bones["Jaw"].tail) / 2
        # くわえて速足で運ぶ（carryTrot）も同じ口先を使う＝最初のフレームの口先の差を出す（clips.CARRY の trot_steady・trot_level でそろえてある）
        ct = next((c for c in table if c["name"] == "carryTrot"), None)
        if ct:
            sc.frame_set(ct["start"])
            m = (arm.matrix_world @ arm.pose.bones["Nose"].head + arm.matrix_world @ arm.pose.bones["Jaw"].tail) / 2
            gap = (m - carry_tip).length * clips.B["scale"]
            print(f"[carry] carryTrot の口先と carryTip の差 {gap:.2f}pt" + (" ⚠️ 1pt 超え＝trot_steady・trot_level を測り直す" if gap > 1 else ""))
    # 拾う・置く（carryPick）の口先の道＝頭脳がこすった割合 u の口先をここから出す（頭を下げる道は直線でない）
    cp = next((c for c in table if c["name"] == "carryPick"), None)
    carry_path = []
    if cp:
        for i in range(clips.CARRY_PATH):
            u = i / (clips.CARRY_PATH - 1)
            sc.frame_set(cp["start"] + round(u * cp["frames"]))
            m = (arm.matrix_world @ arm.pose.bones["Nose"].head + arm.matrix_world @ arm.pose.bones["Jaw"].tail) / 2
            carry_path.append({"forward": round(-m.y, 4), "right": round(-m.x, 4), "up": round(m.z, 4)})
    sc.frame_set(0)
    ys = [v.co.y for v in mesh.data.vertices]
    eyes = None
    if BODY in kitten.CATS:
        eyes = kitten.CATS[BODY].get("eyes")
    if eyes:  # 寝ている間の目（色の画像を差し替える＝アプリが usdz と同じ所から読む）
        import eyelids
        eyelids.write(mesh, eyes, os.path.join(ROOT, f"assets/models/{OUT}"))

    os.makedirs(os.path.dirname(BLEND), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)

    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    mesh.select_set(True)
    bpy.ops.wm.usd_export(
        filepath=USDZ, selected_objects_only=True, export_animation=True,
        export_armatures=True, only_deform_bones=False, export_materials=True,
        generate_preview_surface=True, export_textures_mode="NEW", overwrite_textures=True,
        convert_orientation=True, export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y", export_lights=False, export_cameras=False,
        triangulate_meshes=True,
        # 画面の猫は数百画素＝元の 2048 の画像は要らない（11MB → 小さく）。
        usdz_downscale_size="1024",
    )
    # 書き出しで落ちた「Meshy の AI で作った」印を書き戻す（Meshy 規約）
    import aimark
    aimark.mark(USDZ, SRC)

    info = {
        "body": BODY,
        "fps": anim.FPS,
        "note": "区間は [start, start+frames]。ループする動きは start と start+frames が同じ姿勢。"
                "walk・run は1区間で stride だけ進む（骨組みの長さの単位）。paw はループせず、pawExtension 0〜1 で区間をこする。",
        "bodyLength": round(max(ys) - min(ys), 4),
        "pointsPerUnit": clips.B["scale"],
        "stride": clips.clip_stride(),
        **({"speed": clips.B["speed"]} if clips.B.get("speed") else {}),
        **({"runs": False} if clips.B.get("runs") is False else {}),
        **({"tailMotion": clips.B["tail_motion"]} if clips.B.get("tail_motion") else {}),
        "pawTip": {"forward": round(-tip.y, 4), "right": round(-tip.x, 4),
                   "note": "paw の最後のフレームで、右前足の指の付け根が足元の中心からどれだけ前・右にあるか（Blender で猫は -Y を向き、右は -X）"},
        "pawTipLeft": {"forward": round(-tip_l.y, 4), "right": round(-tip_l.x, 4),
                       "note": "pawLeft の最後のフレームの左前足（right は負＝左）"},
        **({"clingTip": {"forward": round(-cling_tip.y, 4), "right": round(-cling_tip.x, 4),
                         "note": "cling で、両前足の指の付け根の真ん中が足元の中心からどれだけ前・右にあるか（カーソルを挟む所）"}}
           if cling_tip else {}),
        **({"carryTip": {"forward": round(-carry_tip.y, 4), "right": round(-carry_tip.x, 4), "up": round(carry_tip.z, 4),
                         "note": "carry の最初のフレームで、口先（鼻先とあご先の真ん中）が足元の中心からどれだけ前・右・上にあるか"}}
           if carry_tip else {}),
        **({"carryPath": {"points": carry_path,
                          "note": "carryPick（拾う・置く）を u＝0〜1 で等分した所の口先（u＝0 頭を上げてくわえた形・1 頭を床へ下げた形）"}}
           if carry_path else {}),
        **({"dribbleTaps": {"taps": clips.dribble_taps(),
                            "note": "dribble で前足が着く（叩く）瞬間の区間の割合 t と、その指の付け根の位置（足元の中心から・right は負＝左）"}}
           if any(c["name"] == "dribble" for c in table) else {}),
        "clips": table,
    }
    with open(JSON, "w") as f:
        json.dump(info, f, ensure_ascii=False, indent=2)
    print(f"[build] {BODY} → {USDZ} frames=0..{end}  pawTip={info['pawTip']}")


main()
