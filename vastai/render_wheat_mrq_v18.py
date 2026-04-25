"""
v18 wheat render — simplest-possible approach.

The editor boots with Wheat.umap already loaded (chain passes map as
positional arg). Python:
  1. Spawns a CineCameraActor and pilots it through an orbit.
  2. Sets it as the editor viewport's active view target.
  3. Uses AutomationLibrary.take_high_res_screenshot() which is a core
     editor function — no render targets, no subsystems, no MRQ.
  4. Between frames, yields to the engine via unreal.SystemLibrary.delay.

If take_high_res_screenshot also fails we're out of viable render paths in
-unattended editor mode.

Output: /workspace/frames_v18/HighresScreenshot00001.png, 00002.png, ...
  (that's the name pattern UE uses; post-rename via shell in STAGE 7.)
"""
import math
import os
import sys
import time
import traceback
import unreal


OUT_DIR = "/workspace/frames_v18"
RES_X = 1280
RES_Y = 720
FPS = 30
DURATION_S = 60
TOTAL_FRAMES = FPS * DURATION_S   # 1800

ORBIT_RADIUS = 6000   # cm
ORBIT_ALT = 2500
CAM_PITCH = -20.0


def log(m):
    unreal.log(f"[render] {m}")
    print(f"[render] {m}", flush=True)


def main():
    try:
        os.makedirs(OUT_DIR, exist_ok=True)
        log("starting")

        # UE5 sets HighResShot screenshots path via project config. We can
        # set at runtime via cvar.
        unreal.SystemLibrary.execute_console_command(
            None, f"r.HighResShot.OutputPath {OUT_DIR}")

        world = unreal.EditorLevelLibrary.get_editor_world()
        log(f"world = {world.get_path_name()}")

        # Spawn CineCamera
        eal = unreal.EditorLevelLibrary
        cam = eal.spawn_actor_from_class(
            unreal.CineCameraActor,
            unreal.Vector(ORBIT_RADIUS, 0, ORBIT_ALT))
        cam.set_actor_label("FlyCam")
        cam.set_actor_rotation(unreal.Rotator(CAM_PITCH, 180.0, 0), False)
        log("camera spawned")

        # Make the editor viewport look through this camera.
        # unreal.EditorLevelLibrary has pilot_level_actor in UE5.4+
        try:
            eal.pilot_level_actor(cam)
            log("viewport piloted via editor camera")
        except Exception as e:
            log(f"pilot_level_actor failed: {e}")
            # Fallback: set_level_viewport_camera_info
            try:
                eal.set_level_viewport_camera_info(
                    cam.get_actor_location(), cam.get_actor_rotation())
                log("viewport camera info set (no pilot)")
            except Exception as e2:
                log(f"viewport camera fallback failed: {e2}")

        # Render loop
        log(f"rendering {TOTAL_FRAMES} frames at {FPS} fps")
        last_progress = time.time()
        for i in range(TOTAL_FRAMES):
            t = i / TOTAL_FRAMES
            angle = t * 2.0 * math.pi
            x = ORBIT_RADIUS * math.cos(angle)
            y = ORBIT_RADIUS * math.sin(angle)
            yaw = math.degrees(angle) + 180.0
            cam.set_actor_location(
                unreal.Vector(x, y, ORBIT_ALT), False, False)
            cam.set_actor_rotation(
                unreal.Rotator(CAM_PITCH, yaw, 0), False)
            try:
                eal.set_level_viewport_camera_info(
                    cam.get_actor_location(), cam.get_actor_rotation())
            except Exception:
                pass

            # Take screenshot with specific filename
            fname = f"frame_{i:05d}"
            try:
                taken = unreal.AutomationLibrary.take_high_res_screenshot(
                    RES_X, RES_Y,
                    os.path.join(OUT_DIR, fname + ".png"))
                if i < 3 or (i % 200 == 0):
                    log(f"  frame {i}: taken={taken}")
            except Exception as e:
                log(f"  frame {i}: screenshot exception: {e}")

            # Yield to the engine so it can actually render
            unreal.SystemLibrary.delay(world, 0.01)
            # Don't call time.sleep — it blocks the engine thread

            if time.time() - last_progress > 10:
                on_disk = len([f for f in os.listdir(OUT_DIR) if f.endswith(".png")])
                log(f"  progress: {i+1}/{TOTAL_FRAMES} requested, {on_disk} on disk")
                last_progress = time.time()

        # Final count
        produced = len([f for f in os.listdir(OUT_DIR) if f.endswith(".png")])
        log(f"RENDER DONE — {produced} PNGs on disk (requested {TOTAL_FRAMES})")
        if produced < 30:
            raise RuntimeError(
                f"too few frames produced ({produced}) — render failed")

    except Exception:
        log("RENDER FAILED — traceback:")
        traceback.print_exc()
        sys.stdout.flush()
        sys.stderr.flush()
        os._exit(22)


main()
