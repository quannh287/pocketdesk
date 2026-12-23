# Rebuilds docs/brand/pocket.svg as a 3D model: Blender -b --python-exit-code 1 -P scripts/pocket-3d.py
# Writes pocket.blend, pocket.glb, pocket-front.png, pocket-hero.png and pocket-social.png to docs/brand/3d.
from math import cos, hypot, pi, radians, sin, sqrt
from pathlib import Path

import bpy
from mathutils import Vector

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs/brand/3d"
FONT = ROOT / "apps/macos/Sources/FocusDesk/Resources/JetBrainsMono.ttf"

# 100 SVG px = 1 unit; "depth" is the distance from the tile's front face toward the camera.
PHONE_FRONT = 0.75
SCREEN_FRONT = 0.79
POCKET_DEPTH = 1.2
POCKET_PUFF = 0.12
POCKET_WALL = 0.16
POCKET_ROUNDING = 1.3
MOUTH = (512, 480)


def at(x, y, depth):
    return Vector(((x - 512) / 100, -depth, (512 - y) / 100))


def material(name, hex_color, **inputs):
    def linear(i):
        c = int(hex_color[i : i + 2], 16) / 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    color = (linear(0), linear(2), linear(4), 1)
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = color
    for key, value in inputs.items():
        shader.inputs[key.replace("_", " ")].default_value = value
    if inputs.get("Emission_Strength"):
        shader.inputs["Emission Color"].default_value = color
    return mat


def add(name, data, mat):
    data.materials.append(mat)
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    return obj


def slab(name, x, y, w, h, r, back, front, bevel, mat):
    """SVG rounded rect with thickness; the bevel grows a curve, so the outline starts smaller."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions, curve.fill_mode = "2D", "BOTH"
    curve.bevel_depth, curve.bevel_resolution = bevel, 8
    curve.extrude = (front - back) / 2 - bevel
    hw, hh, radius = w / 200 - bevel, h / 200 - bevel, r / 100 - bevel
    points = []
    for quarter, (sx, sy) in enumerate([(1, 1), (-1, 1), (-1, -1), (1, -1)]):
        for step in range(25):
            a = (quarter + step / 24) * pi / 2
            points.append((sx * (hw - radius) + radius * cos(a), sy * (hh - radius) + radius * sin(a)))
    spline = curve.splines.new("POLY")
    spline.points.add(len(points) - 1)
    for p, (px, py) in zip(spline.points, points):
        p.co = (px, py, 0, 1)
    spline.use_cyclic_u = True
    obj = add(name, curve, mat)
    obj.rotation_euler.x = pi / 2
    obj.location = at(x + w / 2, y + h / 2, (back + front) / 2)
    return obj


def tube(name, points, radius, mat):
    """SVG stroke with round caps."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.bevel_depth, curve.bevel_resolution = radius, 8
    spline = curve.splines.new("POLY")
    spline.points.add(len(points) - 1)
    for p, co in zip(spline.points, points):
        p.co = (*co, 1)
    obj = add(name, curve, mat)
    for end in (points[0], points[-1]):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, radius=radius, location=end)
        cap = bpy.context.object
        cap.name = f"{name} cap"
        cap.data.materials.append(mat)
        cap.data.shade_smooth()
        cap.parent = obj
    return obj


def pocket_outline(samples=160):
    """Outer edge of the stroked pocket path without its open top, evenly spaced in SVG px."""
    p0, p1, p2, p3 = (796, 690), (796, 800), (660, 850), (512, 902)
    right = [(816, 480)]
    for i in range(65):
        t, u = i / 64, 1 - i / 64
        x, y = (u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d for a, b, c, d in zip(p0, p1, p2, p3))
        dx, dy = (
            u * u * (b - a) + 2 * u * t * (c - b) + t * t * (d - c) for a, b, c, d in zip(p0, p1, p2, p3)
        )
        n = hypot(dx, dy)
        right.append((x + 20 * dy / n, y - 20 * dx / n))
    right.append((512, 922))
    path = [(1024 - x, y) for x, y in right] + right[-2::-1]

    lengths = [0]
    for a, b in zip(path, path[1:]):
        lengths.append(lengths[-1] + hypot(b[0] - a[0], b[1] - a[1]))
    even, k = [], 0
    for i in range(samples + 1):
        want = lengths[-1] * i / samples
        while k < len(path) - 2 and lengths[k + 1] < want:
            k += 1
        f = (want - lengths[k]) / (lengths[k + 1] - lengths[k])
        even.append(tuple(a + f * (b - a) for a, b in zip(path[k], path[k + 1])))
    return even


OUTLINE = pocket_outline()


def pocket_depth(r, reach):
    """Depth at fraction r of the ray from the mouth's middle to the outline, `reach` px long."""
    t = min((1 - r) * reach / 100 / POCKET_ROUNDING, 1)
    return POCKET_DEPTH * sqrt(max(0, 1 - (1 - t) ** 2)) + POCKET_PUFF * (1 - r * r)


def pocket_depth_at(x, y):
    dx, dy = x - MOUTH[0], y - MOUTH[1]
    for a, b in zip(OUTLINE, OUTLINE[1:]):
        ax, ay, ex, ey = a[0] - MOUTH[0], a[1] - MOUTH[1], b[0] - a[0], b[1] - a[1]
        det = ex * dy - ey * dx
        if abs(det) < 1e-9:
            continue
        ray, edge = (ex * ay - ey * ax) / det, (dx * ay - dy * ax) / det
        if ray > 0 and -1e-6 <= edge <= 1 + 1e-6:
            return pocket_depth(1 / ray, ray * hypot(dx, dy))
    raise ValueError(f"({x}, {y}) is outside the pocket")


def build_pocket(fabric):
    rings = 48
    verts, faces = [at(*MOUTH, pocket_depth(0, 300))], []
    for ring in range(1, rings + 1):
        r = 1 - (1 - ring / rings) ** 2
        for x, y in OUTLINE:
            dx, dy = x - MOUTH[0], y - MOUTH[1]
            # The seam sinks into the tile so no gap shows along it.
            verts.append(at(MOUTH[0] + r * dx, MOUTH[1] + r * dy, pocket_depth(r, hypot(dx, dy)) - 0.03))
    n = len(OUTLINE)
    for i in range(n - 1):
        faces.append((0, 1 + i, 2 + i))
        for ring in range(rings - 1):
            a, b = 1 + ring * n + i, 1 + (ring + 1) * n + i
            faces.append((a, b, b + 1, a + 1))
    mesh = bpy.data.meshes.new("Pocket")
    mesh.from_pydata(verts, [], faces)
    if sum(p.normal.y * p.area for p in mesh.polygons) > 0:
        mesh.flip_normals()
    mesh.shade_smooth()
    wall = add("Pocket", mesh, fabric).modifiers.new("Wall", "SOLIDIFY")
    wall.thickness, wall.offset = POCKET_WALL, -1


def build():
    moss = material("Moss tile", "A7C080", Roughness=0.55)
    cream = material("Cream shell", "FBF6E6", Roughness=0.35, Coat_Weight=0.3)
    glass = material("Screen", "1E2326", Roughness=0.2)
    track = material("Ring track", "4B5A4C", Roughness=0.5)
    glow = material("Ring progress", "A7C080", Roughness=0.4, Emission_Strength=0.35)
    fabric = material("Pocket fabric", "2E4A3C", Roughness=0.8, Sheen_Weight=0.1)
    thread = material("Thread", "A7C080", Roughness=0.7)

    slab("Tile", 0, 0, 1024, 1024, 230, -1.3, 0, 0.22, moss)
    slab("Phone", 332, 128, 360, 600, 92, 0.05, PHONE_FRONT, 0.14, cream)
    slab("Screen", 368, 164, 288, 560, 60, PHONE_FRONT - 0.06, SCREEN_FRONT, 0.02, glass)

    def dial(angle, depth):
        return at(512 + 92 * sin(angle), 330 - 92 * cos(angle), depth)

    bpy.ops.mesh.primitive_torus_add(
        major_radius=0.92, minor_radius=0.19, major_segments=128, minor_segments=32,
        location=at(512, 330, SCREEN_FRONT), rotation=(pi / 2, 0, 0),
    )
    ring = bpy.context.object
    ring.name = "Ring track"
    ring.data.materials.append(track)
    ring.data.shade_smooth()
    tube("Ring progress", [dial(radians(270) * i / 96, SCREEN_FRONT + 0.05) for i in range(97)], 0.2, glow)

    build_pocket(fabric)
    hem = []
    for i in range(-48, 49):
        r = 1 - (1 - abs(i) / 48) ** 2
        side = 1 if i > 0 else -1
        hem.append(at(512 + side * r * 295, 488, pocket_depth(r, 304) - POCKET_WALL / 2))
    tube("Pocket hem", hem, 0.11, fabric)

    # The SVG dash pattern cuts the eighth stitch short; eight even stitches fill the same line.
    gap = (524 - 8 * 36) / 7
    for i in range(8):
        start = 250 + i * (36 + gap)
        xs = [start + 36 * k / 12 for k in range(13)]
        tube(f"Stitch {i + 1}", [at(x, 572, pocket_depth_at(x, 572)) for x in xs], 0.08, thread)


def check():
    for y in range(490, 700, 10):
        for x in (332, 512, 692):
            room = pocket_depth_at(x, y) - POCKET_WALL - SCREEN_FRONT
            assert room > 0, f"phone pokes through the pocket at ({x}, {y}): {room:.2f}"


def light(name, position, size, watts):
    data = bpy.data.lights.new(name, "AREA")
    data.size, data.energy = size, watts
    obj = bpy.data.objects.new(name, data)
    obj.location = position
    obj.rotation_euler = (-Vector(position)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(obj)


def camera(name, position):
    obj = bpy.data.objects.new(name, bpy.data.cameras.new(name))
    obj.location = position
    obj.rotation_euler = (Vector((0, 0.65, 0)) - obj.location).to_track_quat("-Z", "Y").to_euler()
    bpy.context.collection.objects.link(obj)
    return obj


def social_card(scene, cam):
    """1280x640 card, GitHub's social preview size: text on the left, the model on the right."""
    scene.render.resolution_x, scene.render.resolution_y = 1280, 640
    cam.data.lens, cam.data.shift_x = 45, -0.24

    def pin(obj, x, y, distance):
        width = distance * cam.data.sensor_width / cam.data.lens
        px = width / 1280
        obj.parent = cam
        obj.location = ((x - 640) * px + cam.data.shift_x * width, (320 - y) * px, -distance)
        # Only the camera sees the card, so it neither lights nor shades the model.
        obj.visible_shadow = obj.visible_diffuse = obj.visible_glossy = obj.visible_transmission = False
        return px

    def flat(name, hex_color):
        return material(name, hex_color, Base_Color=(0, 0, 0, 1), Specular_IOR_Level=0, Emission_Strength=1)

    font = bpy.data.fonts.load(str(FONT))
    for body, x, y, size, color in (
        ("PocketDesk", 80, 318, 88, "ECE7DE"),
        ("The desktop app you drive\nfrom your phone.", 82, 380, 30, "8E8A82"),
    ):
        text = bpy.data.curves.new(body.split()[0], "FONT")
        text.body, text.font = body, font
        text.space_line = 1.1
        text.size = size * pin(add(text.name, text, flat(text.name, color)), x, y, 20)

    bpy.ops.mesh.primitive_plane_add(size=300)
    backdrop = bpy.context.object
    backdrop.data.materials.append(flat("Backdrop", "0F1013"))
    pin(backdrop, 640, 320, 60)
    scene.camera = cam
    scene.render.filepath = str(OUT / "pocket-social.png")
    bpy.ops.render.render(write_still=True)


def use_gpu(scene):
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        for device in prefs.devices:
            device.use = True
        scene.cycles.device = "GPU"
    except (KeyError, TypeError) as error:
        print(f"no Metal device, rendering on the CPU: {error}")


def main():
    check()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    OUT.mkdir(parents=True, exist_ok=True)
    build()

    scene = bpy.context.scene
    scene.world = bpy.data.worlds.new("Studio")
    scene.world.use_nodes = True
    background = next(n for n in scene.world.node_tree.nodes if n.type == "BACKGROUND")
    background.inputs["Color"].default_value = (1, 1, 1, 1)
    background.inputs["Strength"].default_value = 0.35
    light("Key", (-6, -9, 8), 5, 1000)
    light("Fill", (9, -9, 1), 8, 350)
    light("Rim", (4, 3, 10), 4, 500)

    front = camera("Front", (0, -30, 0))
    front.data.type, front.data.ortho_scale = "ORTHO", 11.4
    yaw, pitch, distance = radians(-28), radians(20), 33
    hero = camera("Hero", (
        distance * sin(yaw) * cos(pitch), -distance * cos(yaw) * cos(pitch), distance * sin(pitch),
    ))
    hero.data.lens = 85

    scene.render.engine = "CYCLES"
    use_gpu(scene)
    scene.cycles.samples = 192
    scene.cycles.use_denoising = True
    scene.render.film_transparent = True
    scene.render.resolution_x = scene.render.resolution_y = 1024
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    # AgX, the default, washes out the brand colors.
    scene.view_settings.view_transform = "Standard"

    scene.camera = hero
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT / "pocket.blend"))
    bpy.ops.export_scene.gltf(filepath=str(OUT / "pocket.glb"), export_format="GLB", export_apply=True)
    for cam in (front, hero):
        scene.camera = cam
        scene.render.filepath = str(OUT / f"pocket-{cam.name.lower()}.png")
        bpy.ops.render.render(write_still=True)
    social_card(scene, hero)


main()
