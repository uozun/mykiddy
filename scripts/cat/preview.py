"""確かめ用の絵を描く（Blender の中で動かす）。アプリと同じ「斜め上から見下ろした床」も描ける。"""
import math
import os

import bpy
import numpy as np
from mathutils import Vector

FLOOR_TILT = 0.4  # 頭脳の floorTilt と同じ＝見下ろし角 asin(0.4)＝約24°


def setup(size=384):
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x = sc.render.resolution_y = size
    sc.render.film_transparent = False
    if "PreviewWorld" not in bpy.data.worlds:
        w = bpy.data.worlds.new("PreviewWorld")
        w.use_nodes = True
        w.node_tree.nodes["Background"].inputs[0].default_value = (0.78, 0.8, 0.83, 1)
        sc.world = w
    if "PreviewSun" not in bpy.data.objects:
        sun = bpy.data.objects.new("PreviewSun", bpy.data.lights.new("PreviewSun", "SUN"))
        sun.data.energy = 3
        sun.rotation_euler = (math.radians(40), 0, math.radians(30))
        sc.collection.objects.link(sun)
        cam = bpy.data.objects.new("PreviewCam", bpy.data.cameras.new("PreviewCam"))
        cam.data.type = "ORTHO"
        sc.collection.objects.link(cam)
        sc.camera = cam
        floor = bpy.data.meshes.new("PreviewFloor")
        floor.from_pydata([(-3, -3, 0), (3, -3, 0), (3, 3, 0), (-3, 3, 0)], [], [(0, 1, 2, 3)])
        fo = bpy.data.objects.new("PreviewFloor", floor)
        fm = bpy.data.materials.new("PreviewFloor")
        fm.diffuse_color = (0.6, 0.62, 0.65, 1)
        fm.use_nodes = True
        fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.55, 0.57, 0.6, 1)
        floor.materials.append(fm)
        sc.collection.objects.link(fo)
    return sc.camera


def aim(elev_deg, azim_deg, target=(0, 0, 0.35), scale=1.2):
    """azim 0＝猫の正面から（猫は -Y を向いている）、90＝猫の左から、-90＝右から。elev は水平から上へ。"""
    cam = bpy.context.scene.camera
    e, a = math.radians(elev_deg), math.radians(azim_deg)
    d = Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    cam.location = Vector(target) + d * 4
    cam.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()
    cam.data.ortho_scale = scale


def shot(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def montage(paths, out, cols):
    ims = []
    for f in paths:
        im = bpy.data.images.load(f)
        w, h = im.size
        ims.append(np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4))
        bpy.data.images.remove(im)
    h, w = ims[0].shape[:2]
    rows = (len(ims) + cols - 1) // cols
    M = np.ones((rows * h, cols * w, 4), dtype=np.float32)
    for i, p in enumerate(ims):
        r, c = divmod(i, cols)
        M[(rows - 1 - r) * h:(rows - r) * h, c * w:(c + 1) * w] = p
    o = bpy.data.images.new("montage", cols * w, rows * h, alpha=True)
    o.pixels.foreach_set(M.ravel())
    o.filepath_raw = out
    o.file_format = "PNG"
    o.save()
    bpy.data.images.remove(o)
    for f in paths:
        os.remove(f)
