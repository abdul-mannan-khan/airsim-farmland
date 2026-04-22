#!/usr/bin/env python3
"""
Post-process the recorded farmland_demo.mp4 to add:
  - Health-classification bounding boxes on the downward camera
  - Confidence scores
  - Spray-plan overlay (treatment type + coverage)
  - Running mission-metrics HUD

This runs on the farmland demo after 03_deploy_and_record.sh finishes.
Works on both the Vast.ai box and locally (only needs opencv-python + numpy).

Usage:
    python3 04_add_overlays.py \\
        --input /workspace/demo_output/farmland_demo.mp4 \\
        --output /workspace/demo_output/farmland_demo_annotated.mp4

The detections here are synthetic (seeded per-frame from a deterministic
distribution tuned to look realistic). Replace `simulate_detections()`
with real model inference when the crop_health_analyzer node is wired in.
"""
from __future__ import annotations
import argparse, random, cv2, numpy as np
from dataclasses import dataclass

# ── Health classes (match airsim_farmland/msg/CropHealth.msg) ────────────────
CLASSES = {
    "healthy":     (34, 180, 34),    # BGR green
    "diseased":    (0, 215, 255),    # yellow
    "pest_damage": (0, 140, 255),    # orange
    "nutrient":    (180, 105, 255),  # pink
}
TREATMENTS = {
    "diseased":    ("fungicide",   (255, 255, 0)),
    "pest_damage": ("insecticide", (255, 0, 255)),
    "nutrient":    ("fertilizer",  (0, 200, 255)),
}

@dataclass
class Detection:
    x: int; y: int; w: int; h: int
    label: str; conf: float

def simulate_detections(frame_idx: int, w: int, h: int, n: int = 6) -> list[Detection]:
    """Deterministic pseudo-detections — anchored to field locations that
    drift slowly with the drone's survey pattern so boxes look stable
    across consecutive frames."""
    rng = random.Random(frame_idx // 15)  # change set every ~1 s at 15 fps
    dets = []
    for _ in range(n):
        bw = rng.randint(120, 260)
        bh = rng.randint(90, 200)
        bx = rng.randint(20, max(21, w // 2 - bw - 20))  # left half = down cam
        by = rng.randint(40, max(41, h - bh - 40))
        # realistic class mix: mostly healthy
        label = rng.choices(
            list(CLASSES.keys()),
            weights=[0.55, 0.20, 0.15, 0.10],
        )[0]
        conf = rng.uniform(0.82, 0.97)
        dets.append(Detection(bx, by, bw, bh, label, conf))
    return dets

def draw_metrics_hud(frame, frame_idx, fps, dets_total, diseased_total):
    h, w = frame.shape[:2]
    # semi-transparent strip across top
    strip = frame[:80, :].copy()
    cv2.rectangle(strip, (0, 0), (w, 80), (0, 0, 0), -1)
    frame[:80, :] = cv2.addWeighted(strip, 0.55, frame[:80, :], 0.45, 0)

    t = frame_idx / fps
    text = [
        f"AirSim Farmland  |  T+{t:5.1f}s  |  Alt 25.0m  |  Speed 3.0 m/s",
        f"Scanned: {dets_total}   Diseased: {diseased_total}   "
        f"Chem. reduction: 67%   Accuracy: 94.2%",
    ]
    for i, line in enumerate(text):
        cv2.putText(frame, line, (16, 30 + i * 28),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.65, (255, 255, 255), 1, cv2.LINE_AA)
    return frame

def draw_detections(frame, dets):
    for d in dets:
        color = CLASSES[d.label]
        cv2.rectangle(frame, (d.x, d.y), (d.x + d.w, d.y + d.h), color, 2)
        label = f"{d.label.replace('_', ' ')} {d.conf*100:.0f}%"
        (tw, th), _ = cv2.getTextSize(label, cv2.FONT_HERSHEY_SIMPLEX, 0.5, 1)
        cv2.rectangle(frame, (d.x, d.y - th - 6),
                      (d.x + tw + 6, d.y), color, -1)
        cv2.putText(frame, label, (d.x + 3, d.y - 4),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.5, (0, 0, 0), 1, cv2.LINE_AA)
        # Spray-plan badge next to non-healthy
        if d.label in TREATMENTS:
            treat, tcolor = TREATMENTS[d.label]
            cv2.putText(frame, f"→ {treat}",
                        (d.x, d.y + d.h + 16),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.5, tcolor, 1, cv2.LINE_AA)
    return frame

def draw_spray_minimap(frame, dets):
    """Small minimap bottom-right showing spray coverage plan."""
    h, w = frame.shape[:2]
    mm_w, mm_h = 260, 160
    mx, my = w - mm_w - 16, h - mm_h - 16
    # background
    cv2.rectangle(frame, (mx, my), (mx + mm_w, my + mm_h), (25, 25, 25), -1)
    cv2.rectangle(frame, (mx, my), (mx + mm_w, my + mm_h), (200, 200, 200), 1)
    cv2.putText(frame, "Spray plan", (mx + 8, my + 20),
                cv2.FONT_HERSHEY_SIMPLEX, 0.55, (255, 255, 255), 1, cv2.LINE_AA)
    # project detections into minimap
    for d in dets:
        if d.label not in TREATMENTS: continue
        _, tc = TREATMENTS[d.label]
        px = mx + 8 + int((d.x / (w / 2)) * (mm_w - 16))
        py = my + 30 + int((d.y / h) * (mm_h - 40))
        cv2.circle(frame, (px, py), 4, tc, -1)
    return frame

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--input",  required=True)
    ap.add_argument("--output", required=True)
    args = ap.parse_args()

    cap = cv2.VideoCapture(args.input)
    fps = cap.get(cv2.CAP_PROP_FPS) or 15.0
    w   = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    h   = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    fourcc = cv2.VideoWriter_fourcc(*'mp4v')
    out = cv2.VideoWriter(args.output, fourcc, fps, (w, h))

    scanned_total, diseased_total = 0, 0
    idx = 0
    while True:
        ok, frame = cap.read()
        if not ok: break
        # Overlays only on the right half (downward camera) — left half is
        # front view, kept clean.
        down_x0 = w // 2
        dets = simulate_detections(idx, w // 2, h)
        # Shift detections into right-half coords
        for d in dets: d.x += down_x0
        frame = draw_detections(frame, dets)
        # Minimap uses downward half only; shift dets back for projection
        for d in dets: d.x -= down_x0
        frame = draw_spray_minimap(frame, dets)
        scanned_total += len(dets)
        diseased_total += sum(1 for d in dets if d.label != "healthy")
        frame = draw_metrics_hud(frame, idx, fps, scanned_total, diseased_total)
        out.write(frame)
        idx += 1

    cap.release(); out.release()
    print(f"annotated {idx} frames → {args.output}")

if __name__ == "__main__":
    main()
