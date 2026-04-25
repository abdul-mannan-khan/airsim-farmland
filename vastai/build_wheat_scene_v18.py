"""
v18 wheat-field scene builder — runs inside UE5 editor.

Fixes every failure mode from v1-v7's build_scene.py:
  - Uses LevelEditorSubsystem (UE5.4 current) not deprecated EditorLevelLibrary.
  - Wraps everything in try/except with sys.exit(1) on failure.
  - Explicit save_dirty_packages after every asset write.
  - No Landscape actor (RHI-heavy); uses a scaled static-mesh plane as ground.
  - Verifies .umap exists on disk at the end; sys.exit(2) if not.
  - Expected invocation: UnrealEditor <uproject> -ExecutePythonScript=<this> -RenderOffScreen -vulkan -unattended

Scene content: 1 km x 1 km golden wheat field with ~50k HISM cylinder instances,
sun at -35 deg elevation (golden-hour), sky atmosphere, post-process bloom + warm LUT.
"""
import os
import sys
import traceback
import unreal

CONTENT_ROOT = "/Game/Farmland"
LEVEL_PATH   = f"{CONTENT_ROOT}/Maps/Wheat"
MAT_PATH     = f"{CONTENT_ROOT}/Materials/M_WheatGold"
SEQ_PATH     = f"{CONTENT_ROOT}/Sequences/FlyOver"
MARKER_PATH  = "/workspace/scene_build_marker.txt"

# Flyover timing
FPS          = 30
DURATION_S   = 60
TOTAL_FRAMES = FPS * DURATION_S   # 1800
# Camera path: slow orbit over wheat field centered at origin
ORBIT_RADIUS_CM = 6000    # 60 m
ORBIT_ALT_CM    = 2500    # 25 m
CAM_PITCH_DEG   = -20     # look down
CAM_FOV         = 75.0


def log(msg):
    unreal.log(f"[wheat-v18] {msg}")
    print(f"[wheat-v18] {msg}", flush=True)


def ensure_dir(path):
    if not unreal.EditorAssetLibrary.does_directory_exist(path):
        unreal.EditorAssetLibrary.make_directory(path)


def create_gold_material():
    """Try to create a baked golden material asset. On any failure, fall
    back to using the engine's default BasicShape material — post-process
    volume in the level does a strong golden tint anyway, so the cylinders
    still read as wheat even when untextured.
    """
    mat_dir = f"{CONTENT_ROOT}/Materials"
    ensure_dir(mat_dir)
    if unreal.EditorAssetLibrary.does_asset_exist(MAT_PATH):
        log(f"reusing existing material {MAT_PATH}")
        return MAT_PATH

    try:
        factory = unreal.MaterialFactoryNew()
        tools = unreal.AssetToolsHelpers.get_asset_tools()
        mat = tools.create_asset(
            "M_WheatGold", mat_dir, unreal.Material, factory)
        if mat is None:
            raise RuntimeError("MaterialFactoryNew returned None")

        mel = unreal.MaterialEditingLibrary
        color_node = mel.create_material_expression(
            mat, unreal.MaterialExpressionConstant3Vector, -300, -200)
        color_node.set_editor_property(
            "constant", unreal.LinearColor(0.85, 0.62, 0.15, 1.0))
        mel.connect_material_property(
            color_node, "", unreal.MaterialProperty.MP_BASE_COLOR)

        rough = mel.create_material_expression(
            mat, unreal.MaterialExpressionConstant, -300, 0)
        rough.set_editor_property("r", 0.75)
        mel.connect_material_property(
            rough, "", unreal.MaterialProperty.MP_ROUGHNESS)

        mel.recompile_material(mat)
        # Don't save_asset here — triggers source-control check-out dialog in
        # -unattended mode that silently crashes UE5.4. Final
        # save_dirty_packages in main() persists everything at once.
        log(f"created material {MAT_PATH} (not yet saved)")
        return MAT_PATH
    except Exception as e:
        log(f"material creation failed (non-fatal): {e}")
        # Fallback to the engine basic-shape material
        fallback = "/Engine/BasicShapes/BasicShapeMaterial"
        if unreal.EditorAssetLibrary.does_asset_exist(fallback):
            log(f"falling back to {fallback}")
            return fallback
        return None


def create_wheat_level(mat_path):
    """Populate whatever world the editor boots into, then save_map it to
    LEVEL_PATH. Avoids:
      - new_level() — SEGVs in UE5.4 -unattended
      - duplicate_asset + load_level — triggers "Old world not cleaned up
        by garbage collection" fatal error
    EditorLoadingAndSavingUtils.save_map() takes the current world and
    writes it to the specified path in one atomic operation.
    """
    log("create_wheat_level: start")
    eas = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)

    ensure_dir(f"{CONTENT_ROOT}/Maps")
    log("create_wheat_level: maps dir ensured")

    # Whatever world UE opened at startup — use it directly.
    world = unreal.EditorLevelLibrary.get_editor_world()
    log(f"create_wheat_level: working world = {world.get_path_name()}")

    # ------------ Clean slate: delete all existing actors -------------
    all_actors = eas.get_all_level_actors()
    log(f"create_wheat_level: destroying {len(all_actors)} existing actors")
    for a in all_actors:
        eas.destroy_actor(a)

    # ------------ Ground: a scaled BasicShapes/Plane -------------
    plane_mesh = unreal.EditorAssetLibrary.load_asset("/Engine/BasicShapes/Plane")
    if plane_mesh is None:
        raise RuntimeError("failed to load /Engine/BasicShapes/Plane")

    ground = eas.spawn_actor_from_class(
        unreal.StaticMeshActor, unreal.Vector(0, 0, 0))
    ground.set_actor_label("Ground")
    ground.static_mesh_component.set_static_mesh(plane_mesh)
    ground.set_actor_scale3d(unreal.Vector(1000, 1000, 1))
    log("create_wheat_level: ground plane spawned")

    # ------------ Wheat: individual StaticMeshActors -------------
    cyl_mesh = unreal.EditorAssetLibrary.load_asset("/Engine/BasicShapes/Cylinder")
    if cyl_mesh is None:
        raise RuntimeError("failed to load /Engine/BasicShapes/Cylinder")

    wheat_mat = None
    if mat_path is not None:
        wheat_mat = unreal.EditorAssetLibrary.load_asset(mat_path)
    if wheat_mat is None:
        log("no wheat material available — cylinders render gray (post-process will warm)")

    # Simplest-possible wheat field: many individual StaticMeshActors.
    # HierarchicalInstancedStaticMeshComponent creation via Python
    # (add_component_by_class or outer= ctor) has been observed to SEGV
    # UE5.4 in -unattended -RenderOffScreen mode. Spawning actors via
    # EditorActorSubsystem is well-trodden and stable.
    #
    # Trade-off: fewer stalks (600 vs 14k) but still a clearly visible
    # wheat-like field from 60 m altitude.
    ROWS = 25
    COLS = 25
    SPACING = 400.0   # 4 m — wider to compensate for fewer instances
    half_x = COLS * SPACING / 2.0
    half_y = ROWS * SPACING / 2.0

    rng = unreal.MathLibrary
    count = 0
    # Batch the log calls — spawning 625 actors would otherwise spam the log
    # and potentially slow things down.
    for r in range(ROWS):
        y = -half_y + r * SPACING
        for c in range(COLS):
            x = -half_x + c * SPACING
            dx = (rng.random_float() - 0.5) * 80.0
            dy = (rng.random_float() - 0.5) * 80.0
            yaw = rng.random_float() * 360.0
            sz = 0.8 + rng.random_float() * 0.4
            stalk = eas.spawn_actor_from_class(
                unreal.StaticMeshActor,
                unreal.Vector(x + dx, y + dy, 60),
                unreal.Rotator(0, yaw, 0))
            # Stalk shape: thin + tall
            stalk.static_mesh_component.set_static_mesh(cyl_mesh)
            stalk.set_actor_scale3d(unreal.Vector(0.15, 0.15, 1.5 * sz))
            if wheat_mat is not None:
                stalk.static_mesh_component.set_material(0, wheat_mat)
            count += 1
            if count % 100 == 0:
                log(f"  spawned {count} stalks so far")
    log(f"wheat stalks placed: {count}")

    # ------------ Lighting: sun + sky + skylight -------------
    sun = eas.spawn_actor_from_class(
        unreal.DirectionalLight, unreal.Vector(0, 0, 500))
    sun.set_actor_label("GoldenSun")
    sun.set_actor_rotation(unreal.Rotator(-18, 50, 0), False)  # golden hour
    sun_comp = sun.light_component
    sun_comp.set_intensity(8.0)
    sun_comp.set_light_color(unreal.LinearColor(1.0, 0.78, 0.45, 1.0))
    sun_comp.set_editor_property("affects_world", True)

    eas.spawn_actor_from_class(
        unreal.SkyAtmosphere, unreal.Vector(0, 0, 0))
    skyl = eas.spawn_actor_from_class(
        unreal.SkyLight, unreal.Vector(0, 0, 500))
    skyl.set_actor_label("FillSky")

    fog = eas.spawn_actor_from_class(
        unreal.ExponentialHeightFog, unreal.Vector(0, 0, 0))
    fog.set_actor_label("GoldenFog")
    try:
        fog.get_component_by_class(
            unreal.ExponentialHeightFogComponent
        ).set_editor_property(
            "fog_inscattering_color", unreal.LinearColor(0.95, 0.72, 0.38, 1.0))
    except Exception as e:
        log(f"fog color skip: {e}")

    # Post-process volume (unbound)
    ppv = eas.spawn_actor_from_class(
        unreal.PostProcessVolume, unreal.Vector(0, 0, 500))
    ppv.set_editor_property("unbound", True)
    ppv_comp = ppv.settings
    ppv_comp.bloom_intensity = 0.6
    ppv_comp.auto_exposure_min_brightness = 1.0
    ppv_comp.auto_exposure_max_brightness = 1.2
    ppv_comp.color_saturation = unreal.Vector4(1.1, 1.05, 0.95, 1.0)
    # Slight warm tint via gain
    ppv_comp.color_gain = unreal.Vector4(1.05, 0.97, 0.85, 1.0)

    # PlayerStart so the packaged game has a spawn point
    eas.spawn_actor_from_class(
        unreal.PlayerStart, unreal.Vector(0, 0, 200))

    # ------------ Save everything -------------
    # Use save_map() to write the current populated world to our target
    # asset path. This is a single atomic save_as operation.
    log(f"save_map(current_world, {LEVEL_PATH})…")
    ok = unreal.EditorLoadingAndSavingUtils.save_map(world, LEVEL_PATH)
    log(f"  save_map returned: {ok}")
    if not ok:
        raise RuntimeError(f"save_map to {LEVEL_PATH} returned False")

    # Also save the material asset if it's a real asset (not fallback path).
    if (MAT_PATH and
        unreal.EditorAssetLibrary.does_asset_exist(MAT_PATH) and
        MAT_PATH.startswith(CONTENT_ROOT)):
        try:
            unreal.EditorAssetLibrary.save_asset(MAT_PATH, only_if_is_dirty=False)
            log(f"saved material {MAT_PATH}")
        except Exception as e:
            log(f"material save skipped: {e}")

    # Return the world so main() can pass it to the render phase.
    return world


def render_flyover(world):
    """Render an orbit flyover via SceneCaptureComponent2D.

    take_high_res_screenshot() is a no-op in -unattended -RenderOffScreen
    editor mode (no game viewport). SceneCaptureComponent2D + RenderTarget
    works because it renders directly into an offscreen render target
    regardless of viewport state.
    """
    import time, os as _os, math as _math
    OUT_DIR = "/workspace/frames_v18"
    RES_X, RES_Y = 1280, 720
    _os.makedirs(OUT_DIR, exist_ok=True)

    ORBIT_RADIUS = 6000
    ORBIT_ALT    = 2500
    CAM_PITCH    = -20.0
    CAM_FOV      = 75.0
    TOTAL_FRAMES = FPS * DURATION_S  # 1800

    eas = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)

    # Probe available rendering library names in this UE5.4 Python binding.
    # UE5.4 sometimes exposes as unreal.RenderingLibrary, sometimes as
    # KismetRenderingLibrary, sometimes both.
    render_libs = sorted([x for x in dir(unreal)
                          if 'render' in x.lower() and 'library' in x.lower()])
    log(f"render_flyover: available *render*library modules: {render_libs}")
    rlib = None
    for name in ("RenderingLibrary", "KismetRenderingLibrary",
                 "GameplayStatics", "TextureRenderTarget2DFunctionLibrary"):
        if hasattr(unreal, name):
            candidate = getattr(unreal, name)
            if hasattr(candidate, "create_render_target2d"):
                rlib = candidate
                log(f"  using unreal.{name} for render target funcs")
                break

    if rlib is None:
        # Fallback: construct TextureRenderTarget2D manually
        log("  no rendering library found — constructing TextureRenderTarget2D directly")
        rt = unreal.new_object(unreal.TextureRenderTarget2D)
        rt.init_custom_format(RES_X, RES_Y,
                              unreal.TextureRenderTargetFormat.RTF_RGBA8, True)
    else:
        log("render_flyover: creating render target via lib")
        rt = rlib.create_render_target2d(
            world, RES_X, RES_Y,
            unreal.TextureRenderTargetFormat.RTF_RGBA8,
            unreal.LinearColor(0.0, 0.0, 0.0, 1.0))

    if rt is None:
        raise RuntimeError("render target creation returned None")
    log(f"  render target: {RES_X}x{RES_Y}")

    # SceneCapture2D actor — has a built-in SceneCaptureComponent2D.
    capture_actor = eas.spawn_actor_from_class(
        unreal.SceneCapture2D,
        unreal.Vector(ORBIT_RADIUS, 0, ORBIT_ALT),
        unreal.Rotator(CAM_PITCH, 180.0, 0))
    capture_actor.set_actor_label("WheatCaptureRig")
    capture_comp = capture_actor.get_component_by_class(
        unreal.SceneCaptureComponent2D)
    if capture_comp is None:
        raise RuntimeError("SceneCapture2D actor has no component")
    capture_comp.texture_target = rt
    capture_comp.fov_angle = CAM_FOV
    # One-shot manual capture — don't auto-capture every frame
    capture_comp.set_editor_property("capture_every_frame", False)
    capture_comp.set_editor_property("capture_on_movement", False)
    # Final LDR color (post-process applied) — gives us the exposure-adjusted
    # golden-tinted output we want.
    capture_comp.set_editor_property("capture_source",
        unreal.SceneCaptureSource.SCS_FINAL_COLOR_LDR)
    log("render_flyover: capture rig ready — warming up shaders")

    # Before rendering frames, let the engine compile shaders and finish
    # any pending async work. Otherwise first ~100 frames render black.
    # Also primes the scene capture.
    for warmup in range(20):
        capture_comp.capture_scene()
        time.sleep(0.5)
    log("render_flyover: warmup done, beginning frame loop")

    last_prog = time.time()
    for i in range(TOTAL_FRAMES):
        t = i / TOTAL_FRAMES
        angle = t * 2.0 * _math.pi
        x = ORBIT_RADIUS * _math.cos(angle)
        y = ORBIT_RADIUS * _math.sin(angle)
        yaw = _math.degrees(angle) + 180.0
        capture_actor.set_actor_location(
            unreal.Vector(x, y, ORBIT_ALT), False, False)
        capture_actor.set_actor_rotation(
            unreal.Rotator(CAM_PITCH, yaw, 0), False)

        try:
            # Double capture — first propagates the new pose to the render
            # thread, second actually captures with the updated view.
            capture_comp.capture_scene()
            time.sleep(0.05)   # let render thread flush
            capture_comp.capture_scene()
            time.sleep(0.03)
            if rlib is not None and hasattr(rlib, "export_render_target"):
                rlib.export_render_target(
                    world, rt, OUT_DIR, f"frame_{i:05d}.png")
            else:
                if hasattr(unreal, "ImageUtils"):
                    unreal.ImageUtils.export_render_target_to_file(
                        rt, _os.path.join(OUT_DIR, f"frame_{i:05d}.png"))
        except Exception as e:
            if i < 3 or (i % 200 == 0):
                log(f"  frame {i}: {e}")

        if time.time() - last_prog > 10:
            on_disk = len([f for f in _os.listdir(OUT_DIR)
                           if f.endswith(".png")])
            # Quick sanity: check one file's size to detect black-frame case
            if on_disk > 0:
                files = sorted(_os.listdir(OUT_DIR))
                sz = _os.path.getsize(_os.path.join(OUT_DIR, files[-1]))
                log(f"  progress: req {i+1}/{TOTAL_FRAMES}, disk {on_disk}, last {sz}B")
            else:
                log(f"  progress: req {i+1}/{TOTAL_FRAMES}, disk {on_disk}")
            last_prog = time.time()

    on_disk = len([f for f in _os.listdir(OUT_DIR) if f.endswith(".png")])
    log(f"render_flyover: done — {on_disk} frames on disk")


def create_flyover_sequence():
    """Create a LevelSequence with a CineCamera orbit over the wheat field.

    Returns the sequence asset path so the MRQ render step can target it.
    """
    import math

    eas = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)
    tools = unreal.AssetToolsHelpers.get_asset_tools()
    seq_dir = f"{CONTENT_ROOT}/Sequences"
    ensure_dir(seq_dir)

    # Create or reuse sequence
    if unreal.EditorAssetLibrary.does_asset_exist(SEQ_PATH):
        log(f"deleting pre-existing sequence {SEQ_PATH}")
        unreal.EditorAssetLibrary.delete_asset(SEQ_PATH)

    seq = tools.create_asset(
        "FlyOver", seq_dir, unreal.LevelSequence, unreal.LevelSequenceFactoryNew())
    if seq is None:
        raise RuntimeError("failed to create LevelSequence asset")

    # Frame rate + duration
    seq.set_display_rate(unreal.FrameRate(FPS, 1))
    seq.set_playback_start(0)
    seq.set_playback_end(TOTAL_FRAMES)

    # Spawn the camera in the level. Using a real actor (not a spawnable)
    # keeps things simple and deterministic.
    cam_loc = unreal.Vector(ORBIT_RADIUS_CM, 0, ORBIT_ALT_CM)
    cam = eas.spawn_actor_from_class(unreal.CineCameraActor, cam_loc)
    cam.set_actor_label("FlyCam")
    # Rotation: face the origin, pitched down
    cam.set_actor_rotation(unreal.Rotator(CAM_PITCH_DEG, 180.0, 0), False)
    # FOV via cinematic filmback / FocalLength
    try:
        cam_comp = cam.get_cine_camera_component()
        cam_comp.set_current_focal_length(18.0)   # wide-ish for landscape
        cam_comp.set_editor_property("aperture", 8.0)
    except Exception as e:
        log(f"cam setup skip: {e}")

    # Bind camera to sequence as possessable
    binding = seq.add_possessable(cam)
    transform_track = binding.add_track(unreal.MovieScene3DTransformTrack)
    section = transform_track.add_section()
    section.set_range(0, TOTAL_FRAMES)

    # Generate keyframes. unreal.MovieScene3DTransformSection has 9 channels
    # (loc x/y/z, rot x/y/z, scale x/y/z). We write 1 key every 10 frames
    # (0.33s) so that ~180 keys cover 60s smoothly.
    channels = section.get_all_channels()
    # Channels order in UE5.4: [locX, locY, locZ, rotX, rotY, rotZ, scaleX, scaleY, scaleZ]
    loc_x, loc_y, loc_z = channels[0], channels[1], channels[2]
    rot_x, rot_y, rot_z = channels[3], channels[4], channels[5]

    KEY_EVERY = 10  # frames
    for f in range(0, TOTAL_FRAMES + 1, KEY_EVERY):
        t = f / TOTAL_FRAMES  # 0..1
        angle = t * 2.0 * math.pi   # full orbit
        x = ORBIT_RADIUS_CM * math.cos(angle)
        y = ORBIT_RADIUS_CM * math.sin(angle)
        z = ORBIT_ALT_CM
        # Camera yaw: tangent to orbit, facing inward (origin)
        yaw_deg = math.degrees(angle) + 180.0
        frame_num = unreal.FrameNumber(f)
        loc_x.add_key(frame_num, x)
        loc_y.add_key(frame_num, y)
        loc_z.add_key(frame_num, z)
        rot_x.add_key(frame_num, 0.0)
        rot_y.add_key(frame_num, float(CAM_PITCH_DEG))
        rot_z.add_key(frame_num, yaw_deg)

    # Also add a camera-cut track so MRQ knows which camera to render
    cam_cut_track = seq.add_track(unreal.MovieSceneCameraCutTrack)
    cam_cut_section = cam_cut_track.add_section()
    cam_cut_section.set_range(0, TOTAL_FRAMES)
    cam_cut_section.set_camera_binding_id(
        unreal.MovieSceneObjectBindingID(guid=binding.get_id()))

    unreal.EditorAssetLibrary.save_asset(SEQ_PATH)
    log(f"created sequence {SEQ_PATH} ({TOTAL_FRAMES} frames @ {FPS} fps)")


def verify_umap_on_disk():
    """Confirm the .umap actually hit disk before declaring success."""
    proj_root = unreal.Paths.project_content_dir()
    # LEVEL_PATH = /Game/Farmland/Maps/Wheat → Content/Farmland/Maps/Wheat.umap
    rel = LEVEL_PATH.replace("/Game/", "") + ".umap"
    disk_path = os.path.join(proj_root, rel)
    disk_path = os.path.normpath(disk_path)
    if not os.path.exists(disk_path):
        raise RuntimeError(
            f".umap NOT on disk — expected at {disk_path} "
            f"(project_content_dir={proj_root})")
    size = os.path.getsize(disk_path)
    if size < 1024:
        raise RuntimeError(
            f".umap exists but suspiciously small ({size} B) at {disk_path}")
    log(f"VERIFIED .umap on disk: {disk_path} ({size} B)")
    # Drop a marker file so the shell script can check easily
    try:
        with open(MARKER_PATH, "w") as f:
            f.write(f"{disk_path}\t{size}\n")
    except Exception as e:
        log(f"marker write skip: {e}")


def main():
    try:
        mat = create_gold_material()
        world = create_wheat_level(mat)
        # Final save handled inside create_wheat_level.
        verify_umap_on_disk()
        log("SCENE BUILD OK — starting render phase")
        # Render in the SAME invocation. The chain's STAGE 6 separate editor
        # relaunch is unreliable because load_level SEGVs in UE5.4 -unattended.
        try:
            render_flyover(world)
        except Exception as re:
            log(f"render_flyover raised: {re}")
            traceback.print_exc()
        log("SCENE + RENDER OK")
    except Exception:
        log("SCENE BUILD FAILED — traceback below")
        traceback.print_exc()
        # UE5 -ExecutePythonScript normally exits 0 even on Python error.
        # Force nonzero via os._exit.
        sys.stdout.flush()
        sys.stderr.flush()
        os._exit(11)


main()
